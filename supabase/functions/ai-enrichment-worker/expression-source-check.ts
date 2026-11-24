// C-1122-12: filter by this expression's indexed item IDs before reading large evidence.
// Avoid a PostgREST embedded join over the whole source-check history.
export async function latestExpressionCheck(client: any, expressionId: string): Promise<any | undefined> {
  const items = await client.from('lexeme_processing_items').select('id').eq('expression_id', expressionId).limit(201);
  if (items.error) throw new Error('AI_EXPRESSION_SOURCE_ITEMS_READ_FAILED: ' + items.error.message);
  if ((items.data?.length ?? 0) > 200) throw new Error('AI_EXPRESSION_SOURCE_HISTORY_LIMIT: explicit job scope required');
  if (!items.data?.length) return undefined;
  // C-1123-18 (query 687: this read spilled ~4.4 GB of sort data to disk): the latest check is chosen on light
  // columns only (id; sort by last_checked_at, limit 1), then that one row is read with its large evidence.
  // Same choice and same errors as before; only the sort no longer carries the evidence of up to 200 checks.
  const latest = await client.from('lexeme_source_checks')
    .select('id')
    .in('item_id', items.data.map((r: any) => r.id)).eq('source', 'Ordbokene')
    .order('last_checked_at', {ascending:false,nullsFirst:false}).limit(1);
  if (latest.error) throw new Error('AI_EXPRESSION_SOURCE_CHECK_READ_FAILED: ' + latest.error.message);
  const id = latest.data?.[0]?.id;
  if (!id) return undefined;
  const checks = await client.from('lexeme_source_checks')
    .select('status,found,quality,error_message,error_code,registered_entry,whole_unit_match,component_match,usage_match,evidence')
    .eq('id', id).limit(1);
  if (checks.error) throw new Error('AI_EXPRESSION_SOURCE_CHECK_READ_FAILED: ' + checks.error.message);
  return checks.data?.[0];
}
