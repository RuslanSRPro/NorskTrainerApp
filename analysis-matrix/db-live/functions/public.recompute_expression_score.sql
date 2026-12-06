-- live definition (pg_get_functiondef), overloads: 1

-- args: expr_id uuid
CREATE OR REPLACE FUNCTION public.recompute_expression_score(expr_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare
  rec expression_catalog%rowtype;
  src_count integer;
  score integer := 0;
  next_verification text;
begin
  select * into rec
  from expression_catalog
  where id = expr_id;

  if not found then
    return;
  end if;

  if rec.source_naob then
    score := score + 50;
  end if;

  if rec.source_wiktionary then
    score := score + 25;
  end if;

  if rec.source_ordbokene then
    score := score + 15;
  end if;

  if rec.source_gemini then
    score := score + 10;
  end if;

  if rec.source_manual then
    score := score + 100;
  end if;

  src_count :=
    case when rec.source_naob then 1 else 0 end +
    case when rec.source_wiktionary then 1 else 0 end +
    case when rec.source_ordbokene then 1 else 0 end +
    case when rec.source_gemini then 1 else 0 end +
    case when rec.source_manual then 1 else 0 end;

  next_verification :=
    case
      when rec.source_manual then 'verified_manual'
      when score >= 50 then 'verified_authoritative'
      when score >= 35 and src_count >= 2 then 'verified_multi_source'
      when rec.source_naob or rec.source_wiktionary then 'verified_dictionary'
      when rec.source_gemini then 'ai_candidate'
      else 'needs_review'
    end;

  update expression_catalog
  set
    importance_score = score,
    verification = next_verification,
    confidence =
      case
        when score >= 50 then 'high'
        when score >= 25 then 'medium'
        else 'low'
      end,
    updated_at = now()
  where id = expr_id;
end;
$function$
