import { useState } from 'react';
import { Text,View } from 'react-native';
import { useCardHelp, hasCardHelpFailed } from '@/services/cardHelp';
import { levelInfo } from '@/components/LevelBadge';

// C-1123-31 (agreed 25.11.2026): part='main' - last analysis and sources (under the definition);
// part='frequency' - the frequency box, at the very bottom of the help (under the verification). No part: both.
export function CardHelpContext({entityId,lang,enabled,styles,part}:{
  entityId?:string|null;lang:string;enabled:boolean;styles:any;part?:'main'|'frequency';
}) {
  const [expandedId, setExpandedId] = useState<string | null>(null);
  const help=useCardHelp(entityId);
  const value=help?.context??null;
  const failed=hasCardHelpFailed(entityId);
  if(!enabled)return null;
  if(!value&&!failed)return null;
  const tr=(ua:string,en:string,no:string)=>lang==='ua'?ua:lang==='no'?no:en;
  const hasLastAnalysis = value != null && 'last_analysis_at' in value;
  const stamp = hasLastAnalysis ? value?.last_analysis_at : value?.analysis?.started_at;
  const date = stamp ? new Date(stamp) : null;
  const showMain=part!=='frequency',showFrequency=part!=='main';
  if(!showMain&&!value)return null;
  return <>
    {showMain?<View style={styles.definitionBox}>
      <Text style={styles.sectionTitle}>{hasLastAnalysis ? tr('Останній аналіз','Last analysis','Siste analyse') : tr('Останній запуск аналізу','Last analysis started','Siste analysestart')}</Text>
      <Text style={styles.definitionItem}>{date&&!Number.isNaN(date.getTime())
        ?date.toLocaleString(lang==='ua'?'uk-UA':lang==='no'?'nb-NO':'en-GB',{year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit'})
        :failed?tr('Не вдалося завантажити','Could not load','Kunne ikke laste'):tr('Немає збереженої дати','No recorded date','Ingen lagret dato')}</Text>
    </View>:null}
    {showMain&&(()=>{
      // C-1117-32: all confirming sources when the server gives them, else the catalog type as before
      const list=Array.isArray(value?.expression_sources)&&value!.expression_sources!.length
        ?value!.expression_sources!:value?.expression_source?[value.expression_source]:[];
      return list.length?<View style={styles.definitionBox}>
        <Text style={styles.sectionTitle}>{list.length>1?tr('Джерела виразу','Expression sources','Uttrykkets kilder'):tr('Джерело виразу','Expression source','Uttrykkets kilde')}</Text>
        <Text style={styles.definitionItem}>{list.join(', ')}</Text>
      </View>:null;
    })()}
    {(()=>{
      // C-1119-07 (agreed 19.11.2026): frequency under the stars; the top of the card shows only the level code
      const f=value?.frequency;if(!f||!showFrequency)return null;
      const num=(x:unknown)=>typeof x==='number'||typeof x==='string'?Number(x).toLocaleString(lang==='ua'?'uk-UA':lang==='no'?'nb-NO':'en-GB',{minimumFractionDigits:2,maximumFractionDigits:2}):'';
      const names:Record<string,[string,string,string]>={nb_ngram_avis:['газети NB','NB newspapers','NB-aviser'],
        sprakbanken_v1:['Språkbanken','Språkbanken','Språkbanken'],opensubtitles_2018:['субтитри','subtitles','undertekster']};
      const bySource=Object.entries(f.zipf_by_source??{}).map(([k,v])=>`${names[k]?tr(...names[k]):k} ${num(v)}`).join(' · ');
      const info=f.homograph_shared?null:levelInfo(f.band,lang);
      const adj=(f.adjustments??[]).map(a=>a==='lexin_up'?tr('Lexin: на рівень простіше','Lexin: one level easier','Lexin: ett nivå lettere')
        :a==='restrictive_down'?tr('позначки словника: на рівень складніше','dictionary labels: one level harder','ordbokmerker: ett nivå vanskeligere')
        :a==='manual'?tr('рівень задав учитель','level set by the teacher','nivå satt av læreren')
        :a==='pos_shared'?tr('частота спільна з іншою частиною мови (те саме написання)','frequency shared with another part of speech (same spelling)','frekvensen deles med en annen ordklasse (samme skrivemåte)'):null).filter(Boolean);
      return <View style={styles.definitionBox}>
        <Text style={styles.sectionTitle}>{tr('Частотність','Frequency','Frekvens')}</Text>
        <Text style={styles.definitionItem}>{f.homograph_shared
          ?tr('Частота спільна з омонімом, рівень не визначено','Frequency shared with the homograph, level not set','Frekvensen deles med homografen, nivå ikke satt')
          :info?`${info.code} · ${info.word} (${f.band})`:tr('Рівень не визначено','Level not set','Nivå ikke satt')}</Text>
        {f.zipf!=null||bySource?<Text style={styles.definitionItem}>{`Zipf ${num(f.zipf)}${bySource?` — ${bySource}`:''}`}</Text>:null}
        {f.cefr_kelly||adj.length?<Text style={styles.definitionItem}>{[f.cefr_kelly?`Kelly: ${f.cefr_kelly}`:null,...adj].filter(Boolean).join(' · ')}</Text>:null}
        {f.check_needed?<Text style={styles.definitionItem}>{tr('Джерела розходяться — варто перевірити','Sources disagree — worth checking','Kildene spriker — bør sjekkes')}</Text>:null}
      </View>;
    })()}
    {showFrequency && value?.translation_help?.length ? <View style={styles.definitionBox}>
      <Text style={styles.sectionTitle}>{tr('Підстава перекладу','Translation basis','Oversettelsesgrunnlag')}</Text>
      {value.translation_help.map(row => {
        const ai = row.source === 'ai_fallback';
        const source = ai ? tr('ШІ','AI','KI') : row.source === 'lexin' ? 'Lexin' :
          row.source === 'manual_verified' ? tr('Перевірено вручну','Manually verified','Manuelt kontrollert') : row.source;
        const basis = row.gloss || (row.step === 'none' ? tr('≈ Лема й частина мови','≈ Lemma and part of speech','≈ Oppslagsord og ordklasse') :
          ai && !row.provider ? tr('Підставу не записано','Basis unavailable','Grunnlag ikke registrert') : null);
        return <View key={row.lang}>
          <Text style={styles.definitionItem}>{row.lang.toUpperCase()} · {row.value}</Text>
          <Text style={styles.definitionItem}>{[source,row.provider,basis,row.sense || row.entry].filter(Boolean).join(' · ')}</Text>
          {expandedId === entityId && row.others?.length ? <Text style={styles.definitionItem}>{row.others.join(' · ')}</Text> : null}
        </View>;
      })}
      {value.translation_help.some(r => r.others?.length) ? <Text accessibilityRole="button" style={styles.definitionItem}
        onPress={() => setExpandedId(expandedId === entityId ? null : entityId ?? null)}>
        {expandedId === entityId ? tr('Згорнути','Show less','Vis mindre') : tr('Інші переклади Lexin','Other Lexin translations','Andre Lexin-oversettelser')}
      </Text> : null}
    </View> : null}
  </>;
}
