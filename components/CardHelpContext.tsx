import { useEffect,useState } from 'react';
import { Text,View } from 'react-native';
import { supabase } from '@/services/supabase';
import { levelInfo } from '@/components/LevelBadge';

type HelpContext={analysis?:{started_at:string;kind:string}|null;
  expression_source?:'NAOB'|'Ordbøkene'|null;
  // C-1117-32: every source that confirmed the expression (server rating), not only the catalog type
  expression_sources?:string[]|null;
  alternatives?:Array<{uk?:string;en?:string;definition_nb:string;article_id:number;sense_path?:string}>;
  // C-1119-07: frequency and display level (C-1119-05)
  frequency?:{band:string;band_frequency?:string|null;zipf?:number|null;zipf_by_source?:Record<string,number>;
    adjustments?:string[];cefr_kelly?:string|null;homograph_shared?:boolean;check_needed?:boolean}|null};
export function CardHelpContext({entityId,lang,enabled,styles}:{
  entityId?:string|null;lang:string;enabled:boolean;styles:any;
}) {
  const [value,setValue]=useState<HelpContext|null>(null);
  const [failed,setFailed]=useState(false);
  useEffect(()=>{
    setValue(null);setFailed(false);
    if(!enabled||!entityId||!/^[0-9a-f-]{36}$/i.test(entityId))return;
    let alive=true;
    void supabase.rpc('get_card_help_context_v1',{p_lexeme_id:entityId}).then(({data,error})=>{
      if(!alive)return;if(error){setFailed(true);return;}setValue(data as HelpContext);
    },()=>{if(alive)setFailed(true);});
    return()=>{alive=false;};
  },[entityId,enabled]);
  if(!value&&!failed)return null;
  const tr=(ua:string,en:string,no:string)=>lang==='ua'?ua:lang==='no'?no:en;
  const date=value?.analysis?.started_at?new Date(value.analysis.started_at):null;
  return <>
    <View style={styles.definitionBox}>
      <Text style={styles.sectionTitle}>{tr('Останній запуск аналізу','Last analysis started','Siste analysestart')}</Text>
      <Text style={styles.definitionItem}>{date&&!Number.isNaN(date.getTime())
        ?date.toLocaleString(lang==='ua'?'uk-UA':lang==='no'?'nb-NO':'en-GB',{year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit'})
        :failed?tr('Не вдалося завантажити','Could not load','Kunne ikke laste'):tr('Немає збереженої дати','No recorded date','Ingen lagret dato')}
        {value?.analysis?.kind==='synonym_candidate'?tr(' · фоновий аналіз',' · background analysis',' · bakgrunnsanalyse'):''}</Text>
    </View>
    {(()=>{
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
      const f=value?.frequency;if(!f)return null;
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
  </>;
}
