// Own stored definition rows travel with the card help bundle. No popup requests.
import { useCardHelp, getCachedCardHelp, loadCardHelp, invalidateAllCardHelp } from './cardHelp';
import { pickDefinitionBlocks, pickDefinitionHint, type DefinitionBlocks, type DefinitionHint, type DefinitionRow } from './definitionText';
export const loadDefinitionRows = loadCardHelp;
export const invalidateAllDefinitionRows = invalidateAllCardHelp;
export function getCachedDefinitionRows(id?: string | null): DefinitionRow[] | null | undefined {
  const help = getCachedCardHelp(id);
  return help === undefined ? undefined : help?.definitionRows ?? null;
}
export function useDefinitionHint(id: string | null | undefined, appLang: string, enabled: boolean): DefinitionHint | null {
  const help = useCardHelp(id);
  return enabled ? pickDefinitionHint(help?.definitionRows ?? [], appLang) : null;
}
export function useDefinitionBlocks(id: string | null | undefined, appLang: string, enabled: boolean): DefinitionBlocks | null {
  const help = useCardHelp(id);
  return enabled ? pickDefinitionBlocks(help?.definitionRows ?? [], appLang) : null;
}
