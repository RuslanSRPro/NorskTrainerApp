-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_function text, p_max_depth integer
CREATE OR REPLACE FUNCTION public.runtime_hot_path_isolation_audit_v1(p_root_function text, p_max_depth integer DEFAULT 48)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with recursive procdefs as (
  select p.oid,p.proname,p.prosrc from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
), walk as (
  select p.oid,p.proname,p.prosrc,0 depth,array[p.oid]::oid[] path
  from procdefs p where p.proname=p_root_function
  union all
  select c.oid,c.proname,c.prosrc,w.depth+1,w.path||c.oid
  from walk w
  cross join lateral regexp_matches(w.prosrc,'public\\.([A-Za-z_][A-Za-z0-9_]*)\\s*\\(','g') m
  join procdefs c on c.proname=m[1]
  where w.depth<greatest(1,least(coalesce(p_max_depth,48),96)) and not c.oid=any(w.path)
), reach as (
  select distinct oid,proname,prosrc,min(depth) over(partition by oid) depth from walk
), fh as (
  select distinct r.proname function_name,f.ref_name,f.category,f.reason
  from reach r join public.grammar_runtime_hot_path_forbidden_refs_v1 f on f.ref_kind='function' and f.ref_name=r.proname
), rh as (
  select distinct r.proname function_name,f.ref_name,f.category,f.reason
  from reach r join public.grammar_runtime_hot_path_forbidden_refs_v1 f on f.ref_kind='relation' and position(f.ref_name in r.prosrc)>0
)
select jsonb_build_object(
 'version','runtime-hot-path-isolation-audit-v1','root_function',p_root_function,
 'root_found',exists(select 1 from reach where proname=p_root_function),
 'reachable_function_count',(select count(*) from reach),
 'reachable_functions',(select coalesce(jsonb_agg(jsonb_build_object('function',proname,'depth',depth) order by depth,proname),'[]'::jsonb) from reach),
 'forbidden_function_hits',(select coalesce(jsonb_agg(jsonb_build_object('function',function_name,'forbidden_ref',ref_name,'category',category,'reason',reason) order by function_name,ref_name),'[]'::jsonb) from fh),
 'forbidden_relation_hits',(select coalesce(jsonb_agg(jsonb_build_object('function',function_name,'forbidden_ref',ref_name,'category',category,'reason',reason) order by function_name,ref_name),'[]'::jsonb) from rh),
 'forbidden_function_hit_count',(select count(*) from fh),
 'forbidden_relation_hit_count',(select count(*) from rh),
 'pass',exists(select 1 from reach where proname=p_root_function) and not exists(select 1 from fh) and not exists(select 1 from rh)
);
$function$
