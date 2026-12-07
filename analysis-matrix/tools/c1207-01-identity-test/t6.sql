\set ON_ERROR_STOP 1
CREATE TABLE IF NOT EXISTS public.lexeme_processing_jobs(id uuid PRIMARY KEY);
INSERT INTO public.lexeme_processing_jobs VALUES ('00000000-0000-0000-0000-0000000000f1') ON CONFLICT DO NOTHING;
SELECT public.d10_naob_proof_progress_get_v1('00000000-0000-0000-0000-0000000000f1','gå som på egg') AS empty_first;
SELECT public.d10_naob_proof_progress_put_v1('00000000-0000-0000-0000-0000000000f1',' Gå som på egg ',ARRAY['egg_2','egg_1']);
SELECT public.d10_naob_proof_progress_put_v1('00000000-0000-0000-0000-0000000000f1','gå som på egg',ARRAY['egg_3']);
SELECT public.d10_naob_proof_progress_get_v1('00000000-0000-0000-0000-0000000000f1','gå som på egg') AS merged;
