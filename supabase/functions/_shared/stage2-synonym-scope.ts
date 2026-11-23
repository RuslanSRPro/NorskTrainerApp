// C-1122-11: unresolved targets are parked for an explicit manual run.
// Sealing never reads resolver answers, adds members, wakes workers or resets chains.
export async function sealStage2Synonyms(client: any, jobId: string): Promise<void> {
  const {data,error}=await client.rpc('d10_job_stage2_pull_v1',{p_job_id:jobId,p_release:true});
  if(error||data?.ok!==true||Number(data?.added??0)!==0||Number(data?.waiting??0)!==0)
    throw new Error('STAGE2_SYNONYM_SCOPE_SEAL_FAILED');
}
