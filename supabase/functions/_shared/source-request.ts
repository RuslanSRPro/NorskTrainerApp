// Request-local deadline and shared outgoing NAOB quota. No global deadline state.
import { AsyncLocalStorage } from 'node:async_hooks';
export class SourceDeferred extends Error {
  constructor(public reason: 'time_budget' | 'source_quota', public retryAt: string | null = null) {
    super(`SOURCE_DEFERRED:${reason}:${retryAt ?? ''}`); this.name='SourceDeferred';
  }
}
export type SourceHttpSnapshot={url:string;status:number;headers:[string,string][];text:string;fetched_at:string};
type Checkpoint={load:()=>Promise<SourceHttpSnapshot[]>;save:(rows:SourceHttpSnapshot[])=>Promise<void>};
type Context = { memo?:Map<string,SourceHttpSnapshot>; deadline: number; deferred?: SourceDeferred; cleanup?: Array<(error:SourceDeferred)=>Promise<void>> };
const scope = new AsyncLocalStorage<Context>();
export function sourceRemainingMs(): number { return (scope.getStore()?.deadline ?? Infinity)-Date.now(); }
export function throwIfSourceDeferred(): void { const d=scope.getStore()?.deferred; if(d)throw d; }
function defer(reason:'time_budget'|'source_quota',retryAt:string|null=null): never {
  const error=new SourceDeferred(reason,retryAt); const context=scope.getStore(); if(context)context.deferred=error; throw error;
}
export async function withSourceDeadline<T>(deadline:number,fn:()=>Promise<T>,checkpoint?:Checkpoint):Promise<T> {
  const prior=checkpoint?await checkpoint.load():[];
  const context:Context={deadline,...(checkpoint?{memo:new Map(prior.map(row=>[row.url,row]))}:{})};
  return await scope.run(context,async()=>{
    try{const result=await fn();throwIfSourceDeferred();return result;}
    catch(error){
      if((context.deferred||isSourceDeferred(error))&&checkpoint&&context.memo?.size)await checkpoint.save([...context.memo.values()]);
      throw error;
    }
  });
}
export function onSourceDeferred(fn:(error:SourceDeferred)=>Promise<void>):void { const context=scope.getStore();if(context)(context.cleanup??=[]).push(fn); }
export function isSourceDeferred(error:unknown):error is SourceDeferred {return error instanceof SourceDeferred;}
export function requestDeadline(value:unknown,maxMs=30000):number {
  const parsed=typeof value==='string'?Date.parse(value):Number(value);
  return Number.isFinite(parsed)&&parsed>0?Math.min(parsed,Date.now()+maxMs):Date.now()+maxMs;
}
const rawFetch=globalThis.fetch.bind(globalThis);
async function reserve(cooldown=0):Promise<any> {
  const url=Deno.env.get('SUPABASE_URL'),key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if(!url||!key)throw new Error('SOURCE_QUOTA_ENV_MISSING');
  const ms=Math.min(3000,sourceRemainingMs()-1500);if(ms<250)defer('time_budget');
  const response=await rawFetch(`${url}/rest/v1/rpc/d10_naob_request_slot_v1`,{
    method:'POST',headers:{apikey:key,Authorization:`Bearer ${key}`,'Content-Type':'application/json'},
    body:JSON.stringify({p_cooldown_seconds:cooldown}),signal:AbortSignal.timeout(ms),
  });
  if(!response.ok)throw new Error(`SOURCE_QUOTA_UNAVAILABLE:${response.status}`);
  return await response.json();
}
export function createSourceFetch(fetchImpl:typeof fetch=rawFetch,slot:typeof reserve=reserve):typeof fetch {
 return (async(input:RequestInfo|URL,init:RequestInit={})=>{
  let url=typeof input==='string'?input:input instanceof URL?input.href:input.url;
  const isNaob=(u:string)=>{const h=new URL(u).hostname.toLowerCase();return h==='naob.no'||h.endsWith('.naob.no');};
  throwIfSourceDeferred();
  const internal=new URL(url).pathname.startsWith('/functions/v1/');
  if(!isNaob(url)&&!Number.isFinite(scope.getStore()?.deadline)&&!internal)return await fetchImpl(input,init);
  for(let redirects=0;redirects<6;redirects++){
   const naob=isNaob(url);
   const cached=naob?scope.getStore()?.memo?.get(url):null;
   if(cached){const copy=new Response(cached.text,{status:cached.status,headers:cached.headers});Object.defineProperty(copy,'url',{value:cached.url});return copy;}
 const remaining=sourceRemainingMs()-1800;
   if(remaining<1000)defer('time_budget');
   if(naob){const token=await slot();if(!token.allowed)defer('source_quota',token.retry_at??new Date(Date.now()+Number(token.retry_after_ms??2000)).toISOString());}
   const controller=new AbortController();
   const timeout=Math.min(naob||!internal?12000:120000,sourceRemainingMs()-1800);if(timeout<250)defer('time_budget');
   const timer=setTimeout(()=>controller.abort(),timeout);
   try{
    const signal=init.signal?AbortSignal.any([init.signal,controller.signal]):controller.signal;
    const headers=new Headers(init.headers ?? (input instanceof Request ? input.headers : undefined));
    const inherited=scope.getStore()?.deadline;
    if(internal&&Number.isFinite(inherited))headers.set('x-source-deadline-at',String(inherited));
    const response=await fetchImpl(redirects===0 && input instanceof Request ? input : url,{...init,headers,signal,...(naob?{redirect:'manual' as RequestRedirect}:{})});
    if(naob&&[301,302,303,307,308].includes(response.status)&&response.headers.get('location')){
      const next=new URL(response.headers.get('location')!,url);await response.body?.cancel();
      if(!isNaob(next.href))throw new Error('NAOB_REDIRECT_OUTSIDE_SOURCE');url=next.href;continue;
    }
    if(naob&&response.status===429){
      const header=response.headers.get('retry-after');const n=Number(header);
      const seconds=header?(Number.isFinite(n)?Math.max(1,n):Math.max(1,Math.ceil((Date.parse(header)-Date.now())/1000))):60;
      const token=await slot(Number.isFinite(seconds)?Math.min(seconds,3600):60);await response.body?.cancel();
      defer('source_quota',token.retry_at??new Date(Date.now()+60000).toISOString());
    }
    // Keep the deadline active until the body is consumed, not only headers.
    const bytes=await response.arrayBuffer();
    if(internal&&response.headers.get('content-type')?.includes('json')){
      let nested:any=null;try{nested=JSON.parse(new TextDecoder().decode(bytes));}catch{/* ordinary body */}
      if(nested?.source_deferred===true)defer(nested.reason==='time_budget'?'time_budget':'source_quota',nested.retry_at??null);
    }
    const copy=new Response([204,205,304].includes(response.status)?null:bytes,{status:response.status,statusText:response.statusText,headers:response.headers});
    Object.defineProperty(copy,'url',{value:response.url||url});
    Object.defineProperty(copy,'redirected',{value:response.redirected||redirects>0});
    if(naob&&scope.getStore()?.memo&&(response.ok||response.status===404)){
      const text=new TextDecoder().decode(bytes);
      const snapshot={url,status:response.status,headers:[...response.headers.entries()] as [string,string][],text,fetched_at:new Date().toISOString()};
      scope.getStore()!.memo!.set(url,snapshot);
    }
    return copy;
   }catch(error){
    if(controller.signal.aborted&&sourceRemainingMs()<2500)defer('time_budget');throw error;
   }finally{clearTimeout(timer);}
  }
  throw new Error('NAOB_TOO_MANY_REDIRECTS');
 }) as typeof fetch;
}
export const sourceFetch=createSourceFetch();

// Worker envelope: a deferred source is a checkpoint, never an empty/negative proof.
export function sourceHandler(handler:(request:Request)=>Promise<Response>) {
 return async(request:Request):Promise<Response>=>{
  let deadline=Number(request.headers.get('x-source-deadline-at'))||Infinity;
  if(request.headers.get('content-type')?.includes('json')){
    try { const body=await request.clone().json(); if(body?.deadline_at)deadline=Math.min(deadline,Date.parse(body.deadline_at)||Infinity); } catch {/* normal handler validates body */}
  }
  return await scope.run({deadline},async()=>{
    let response:Response|undefined;
    try{response=await handler(request);}catch(error){if(!scope.getStore()?.deferred)throw error;}
    const deferred=scope.getStore()?.deferred;
    if(deferred){
      for(const cleanup of scope.getStore()?.cleanup??[])await cleanup(deferred);
      const headers=new Headers(response?.headers);headers.set('Content-Type','application/json');headers.set('Access-Control-Allow-Origin','*');
      return Response.json({ok:true,source_deferred:true,reason:deferred.reason,retry_at:deferred.retryAt},{headers});
    }
    return response!;
  });
 };
}
