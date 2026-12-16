const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const ts=require('typescript');

function loadPure(relative,mocks={}) {
  const file=path.resolve(__dirname,'..',relative);
  const code=ts.transpileModule(fs.readFileSync(file,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
  const mod={exports:{}};
  new Function('require','module','exports',code)(name=>{
    if(name in mocks)return mocks[name];throw Error('Unexpected pure dependency '+name);
  },mod,mod.exports);
  return mod.exports;
}
const pos=loadPure('supabase/functions/_shared/part-of-speech.ts');
const policy=loadPure('services/referenceTrainingPolicy.ts',{'../supabase/functions/_shared/part-of-speech':pos});

test('reference setting defaults off and persists across reloads without changing other preferences',async()=>{
  const stored=new Map();
  const storage={getItem:async key=>stored.get(key)??null,setItem:async(key,value)=>{stored.set(key,value);}};
  function settings(){
    const module=loadPure('store/settingsStore.ts',{
      '@react-native-async-storage/async-storage':storage,
      zustand:{create:initialize=>{let state;const get=()=>state;const set=value=>{state={...state,...value};};state=initialize(set,get);return {getState:get};}},
      '@/services/settings':{getUserSettings:async()=>({}),saveUserSettings:async()=>({ok:true})},
      '@/store/authStore':{getCurrentUserId:()=> 'user'},
    });return module.useSettingsStore;
  }
  const first=settings();assert.equal(first.getState().train_reference_words,false);
  first.getState().setTrainReferenceWords(true);
  const second=settings();await second.getState().loadSettings();
  assert.equal(second.getState().train_reference_words,true);assert.equal(second.getState().show_proverbs,false);
  second.getState().setTrainReferenceWords(false);
  const third=settings();await third.getState().loadSettings();assert.equal(third.getState().train_reference_words,false);
});

function harness(referenceFixtures=false){
  const calls={forms:[],rpc:[],selects:0};
  const card=id=>({id,lemma:id,pos:'verb',is_learning_lexeme:true,dictionary_status:'active',
    homonym_card_count:2,homonym_card_ids:['h-'+id]});
  const progress=id=>({lexemes:card(id),priority_score:10,memory_status:'active'});
  const state={failNext:false,train_reference_words:false,noReferenceTranslation:false};
  const extras=[
    {...card('reference'),pos:'pronoun',is_learning_lexeme:false,dictionary_exclusion_reason:policy.REFERENCE_POS_REASON},
    {...card('hidden'),pos:'pronoun',is_learning_lexeme:false,dictionary_status:'hidden',dictionary_exclusion_reason:policy.REFERENCE_POS_REASON},
    {...card('duplicate'),pos:'pronoun',is_learning_lexeme:false,dictionary_exclusion_reason:'confirmed_unit_duplicate'},
  ];
  const supabase={auth:{getSession:async()=>({data:{session:null}})},
    from(table){
      const query={selection:'',max:Infinity,includeReference:false};
      query.select=s=>(query.selection=s,query);
      query.limit=n=>(query.max=n,query);
      for(const method of ['eq','lte','or','order','not'])query[method]=()=>query;
      query.or=(filter,options)=>{
        if(filter.includes('is_learning_lexeme')){query.includeReference=filter.includes(policy.REFERENCE_POS_REASON);calls.filters??=[];calls.filters.push({filter,options});}
        return query;
      };
      query.then=(resolve,reject)=>Promise.resolve().then(()=>{
        calls.selects++;
        if(state.failNext){state.failNext=false;return {data:null,error:{message:'simulated load failure'}};}
        let rows=[];
        if(table==='lexemes')rows=['a','d','e'].map(card);
        else if(query.selection==='lexeme_id')rows=[];
        else if(query.selection.includes('next_due_at'))rows=['a','b'].map(progress);
        else if(query.selection.includes('difficulty_val'))rows=['b','c'].map(progress);
        else rows=['c','d'].map(progress);
        if(referenceFixtures && !(table==='learning_progress'&&query.selection==='lexeme_id')) {
          rows=rows.concat(table==='lexemes'?extras:extras.map(lexemes=>({lexemes,priority_score:10})));
          rows=rows.filter(r=>policy.canTrainCard(r.lexemes??r,query.includeReference));
        }
        return {data:rows.slice(0,query.max),error:null};
      }).then(resolve,reject);
      return query;
    },
    async rpc(name,args){
      calls.rpc.push({name,args});
      const ids=args.p_lexeme_ids||args.p_ids||[];
      if(name==='get_canonical_lexeme_translations_v1')return {data:ids.filter(id=>!state.noReferenceTranslation||id!=='reference').map(id=>({lexeme_id:id,language_code:'uk',translation:'переклад '+id})),error:null};
      if(name==='get_canonical_lexeme_examples_v1')return {data:ids.map(id=>({lexeme_id:id,example_text:'Eksempel '+id})),error:null};
      if(name==='get_lexeme_translation_unconfirmed_v1')return state.unconfirmedFails?{data:null,error:{message:'no such function'}}:
        {data:(state.unconfirmed||[]).filter(id=>ids.includes(id)).map(id=>({lexeme_id:id,language_code:'uk'})),error:null};
      if(name==='get_homonym_cards_v1')return {data:ids.map(id=>({id,lemma:id,pos:'noun',translation_ua:'омонім'})),error:null};
      return {data:[],error:null};
    }};
  const mocks={
    './supabase':{supabase},
    '@/store/settingsStore':{useSettingsStore:{getState:()=>state}},
    './referenceTrainingPolicy':policy,
    './lexemeLookupKeys':{},
    './serverStars':{getCachedServerRating:()=>null},
    './cardHelp':{loadCardHelp:async()=>{},getCachedCardHelp:()=>null},
    './definitionHint':{getCachedDefinitionRows:()=>[]},
    '@/store/authStore':{getCurrentUserId:()=> 'user'},
    './formReadModel':{fetchFormsMap:async ids=>(calls.forms.push(ids),new Map())},
    './formReadModelCore':{buildV2Bundles:()=>new Map()},
    '../supabase/functions/_shared/example-evidence':{selectNorwegianExample:rows=>rows[0]},
  };
  const file=path.resolve(__dirname,'../services/api.ts');
  const code=ts.transpileModule(fs.readFileSync(file,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
  const mod={exports:{}};
  new Function('require','module','exports','console',code)(name=>{
    if(!(name in mocks))throw Error('Unexpected dependency '+name);
    return mocks[name];
  },mod,mod.exports,{log(){},info(){},warn(){},error(){}});
  return {api:mod.exports,calls,state};
}

test('mixed queue is deduplicated before one enrichment batch; weights and master translations survive',async()=>{
  const {api,calls}=harness();
  const words=await api.getLearningWordsFromSupabase({daily_limit:4,study_set:'all'});
  assert.deepEqual(words.map(w=>w.id),['a','b','c','d']);
  assert.deepEqual(words.map(w=>w.ua),['переклад a','переклад b','переклад c','переклад d']);
  assert.equal(calls.forms.length,1);
  assert.equal(new Set(calls.forms[0]).size,calls.forms[0].length);
  for(const name of ['get_canonical_lexeme_translations_v1','get_canonical_lexeme_examples_v1','get_homonym_cards_v1','get_lexeme_translation_approx_v1'])
    assert.equal(calls.rpc.filter(c=>c.name===name).length,1,name);
  assert.equal(words[0].homonyms[0].id,'h-a');
});

for(const study_set of ['new','due','weak','all'])test(`function words opt-in works for ${study_set}; hidden and duplicate stay excluded`,async()=>{
  const {api,calls}=harness(true);
  const off=await api.getLearningWordsFromSupabase({study_set,daily_limit:50,train_reference_words:false});
  assert.ok(!off.some(w=>w.id==='reference'));
  const on=await api.getLearningWordsFromSupabase({study_set,daily_limit:50,train_reference_words:true});
  assert.ok(on.some(w=>w.id==='reference'));
  assert.ok(!on.some(w=>['hidden','duplicate'].includes(w.id)));
  for(const c of calls.filters.filter(x=>x.filter.includes(policy.REFERENCE_POS_REASON)))
    assert.match(c.filter,/dictionary_status.eq.active/);
});

test('toggle participates in in-flight cache key and never changes stored card eligibility',async()=>{
  const {api,state}=harness(true);
  const off=api.getLearningWordsFromSupabase({daily_limit:50,train_reference_words:false});
  const on=api.getLearningWordsFromSupabase({daily_limit:50,train_reference_words:true});
  assert.notEqual(off,on);
  const [a,b]=await Promise.all([off,on]);assert.ok(!a.some(w=>w.id==='reference'));
  assert.equal(b.find(w=>w.id==='reference').is_learning_lexeme,false);
  state.train_reference_words=true;
  assert.ok((await api.getLearningWordsFromSupabase({daily_limit:50})).some(w=>w.id==='reference'));
  state.train_reference_words=false;
  assert.ok(!(await api.getLearningWordsFromSupabase({daily_limit:50})).some(w=>w.id==='reference'));
});

test('reference opt-in does not broaden POS or bypass another exclusion',()=>{
  const ref={is_learning_lexeme:false,pos:'subjunction',dictionary_status:'active',dictionary_exclusion_reason:policy.REFERENCE_POS_REASON};
  assert.equal(policy.canTrainCard(ref),false);assert.equal(policy.canTrainCard(ref,true),true);
  assert.equal(policy.canTrainCard({...ref,pos:'adverb'},true),false);
  assert.equal(policy.canTrainCard({...ref,dictionary_exclusion_reason:'bad_encoding'},true),false);
  assert.equal(policy.canTrainCard({...ref,dictionary_status:'hidden'},true),false);
});

test('enabled reference words still need a translation',async()=>{
  const {api,state}=harness(true);state.noReferenceTranslation=true;
  const words=await api.getLearningWordsFromSupabase({daily_limit:50,train_reference_words:true});
  assert.ok(!words.some(w=>w.id==='reference'));assert.ok(words.length>0);
});

test('simultaneous identical loads share work; completed loads are not kept stale',async()=>{
  const {api,calls}=harness();const settings={daily_limit:4};
  const first=api.getLearningWordsFromSupabase(settings);
  const second=api.getLearningWordsFromSupabase(settings);
  assert.equal(first,second);
  await Promise.all([first,second]);assert.equal(calls.forms.length,1);
  await api.getLearningWordsFromSupabase(settings);assert.equal(calls.forms.length,2);
});

test('failed load clears the in-flight entry and permits retry',async()=>{
  const {api,state}=harness();state.failNext=true;
  await assert.rejects(api.getLearningWordsFromSupabase({daily_limit:4}),/simulated load failure/);
  const result=await api.getLearningWordsFromSupabase({daily_limit:4});
  assert.equal(result.length,4);
});

test('C-1216-13: a card with an unconfirmed old translation is not trained in any set; by id it is loaded with its mark',async()=>{
  for(const study_set of ['new','due','weak','all']){
    const {api,state}=harness();
    const before=(await api.getLearningWordsFromSupabase({study_set,daily_limit:50})).map(w=>w.id);
    state.unconfirmed=[before[0]];
    const after=await api.getLearningWordsFromSupabase({study_set,daily_limit:50});
    assert.deepEqual(after.map(w=>w.id),before.slice(1),study_set);
    assert.ok(after.every(w=>w.translation_unconfirmed===false));
    state.unconfirmedFails=true;
    assert.deepEqual((await api.getLearningWordsFromSupabase({study_set,daily_limit:50})).map(w=>w.id),before,'a failed read hides nothing');
  }
});
