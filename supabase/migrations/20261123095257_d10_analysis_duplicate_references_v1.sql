SET lock_timeout='5s'; SET statement_timeout='10s';
DROP TRIGGER IF EXISTS d10_analysis_canonical_id_v1 ON public.lexeme_processing_items;
CREATE TRIGGER d10_analysis_canonical_id_v1 BEFORE INSERT OR UPDATE OF lexeme_id ON public.lexeme_processing_items
 FOR EACH ROW EXECUTE FUNCTION private.d10_history_canonical_id_trg_v1();
DROP TRIGGER IF EXISTS d10_analysis_canonical_id_v1 ON public.lexeme_source_checks;
CREATE TRIGGER d10_analysis_canonical_id_v1 BEFORE INSERT OR UPDATE OF lexeme_id ON public.lexeme_source_checks
 FOR EACH ROW EXECUTE FUNCTION private.d10_history_canonical_id_trg_v1();
