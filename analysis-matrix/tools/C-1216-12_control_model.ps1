# C-1216-12: контроль на 30 случайных выражениях. В базу ничего не пишет, вердикты на экран не выводит.
# Ключ берётся из SecretStore и не печатается.
param([string]$ProjectRoot = 'C:\Users\subbo\NorskTrainerApp')
$ErrorActionPreference = 'Stop'
$envText = [System.IO.File]::ReadAllText((Join-Path $ProjectRoot '.env.local'), [System.Text.Encoding]::UTF8)
if ($envText -notmatch '(?m)^\s*EXPO_PUBLIC_SUPABASE_URL\s*=\s*["'']?([^"''\s]+)') { throw 'EXPO_PUBLIC_SUPABASE_URL not found in .env.local' }
$url = $Matches[1].TrimEnd('/') + '/functions/v1/ai-review-experiment'
$key = (Get-Secret -Name SupabaseServiceKey -AsPlainText).Trim()
$headers = @{ apikey = $key }
if (-not $key.StartsWith('sb_secret_')) { $headers['Authorization'] = "Bearer $key" }
$cases = @'
[
 {
  "id": "r01",
  "group": "random",
  "input": {
   "lemma": "dele av",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"90e2abb1-402f-4cbd-8afa-0009c0436742\", \"lemma\": \"dele av\", \"pos\": \"expression\", \"definitions\": [\"skille i to eller flere stykker\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"dele_1\", \"anchor_id\": \"52854820\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "розділяти на дві або більше частини"
    ],
    "translation_en": [
     "divide into two or more pieces"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r02",
  "group": "random",
  "input": {
   "lemma": "sette deig",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"b2243d52-64fc-4409-9009-53d67420998d\", \"lemma\": \"sette deig\", \"pos\": \"expression\", \"definitions\": [\"blande sammen en deig (til baking)\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"sette_3\", \"anchor_id\": \"53054458\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "замісити тісто"
    ],
    "translation_en": [
     "mix dough"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r03",
  "group": "random",
  "input": {
   "lemma": "få (av moren)",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"53ad6d18-50b1-42e3-95aa-f27709e86011\", \"lemma\": \"få (av moren)\", \"pos\": \"expression\", \"definitions\": [\"[om barn] bli diet\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"få_1\", \"anchor_id\": \"53308434\", \"context\": \"om barn\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "бути на грудному вигодовуванні"
    ],
    "translation_en": [
     "to be breastfed"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r04",
  "group": "random",
  "input": {
   "lemma": "fra [annen|tredje] hånd",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"da0d93fc-8fdc-4a75-89af-465e5c83396a\", \"lemma\": \"fra [annen|tredje] hånd\", \"pos\": \"expression\", \"definitions\": [\"gjennom mellommann (en eller flere); indirekte\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"hånd\", \"anchor_id\": \"52930044\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "з чужих слів"
    ],
    "translation_en": [
     "secondhand"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r05",
  "group": "random",
  "input": {
   "lemma": "spare på skillingen og la daleren gå",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"eed84e1a-724e-4d12-9419-4966a744d878\", \"lemma\": \"spare på skillingen og la daleren gå\", \"pos\": \"expression\", \"definitions\": [\"være knipen i det små, men rundhåndet i det store\"], \"examples\": [], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"104971\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "заощаджувати на дрібницях, але щедро витрачати на великі речі"
    ],
    "translation_en": [
     "to be penny-wise but pound-foolish"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r06",
  "group": "random",
  "input": {
   "lemma": "fare ille med",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"bef2970b-d675-4964-bc0f-00c91272e74d\", \"lemma\": \"fare ille med\", \"pos\": \"expression\", \"definitions\": [\"behandle brutalt\"], \"examples\": [\"livet har fart ille med henne\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"112609\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "жорстоко поводитися з"
    ],
    "translation_en": [
     "treat brutally"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r07",
  "group": "random",
  "input": {
   "lemma": "stå elg",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"594f02e3-514b-4538-8356-0ed8aa1b8b98\", \"lemma\": \"stå elg\", \"pos\": \"expression\", \"definitions\": [\"[dialektalt] holde seg rolig på ett sted; ikke bevege seg mer enn nødvendig\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"elg\", \"anchor_id\": \"52867003\", \"context\": \"dialektalt\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "стояти нерухомо"
    ],
    "translation_en": [
     "to stay still"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r08",
  "group": "random",
  "input": {
   "lemma": "for sant (og visst)",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"1451be36-7157-4ce6-be09-92454ffb797c\", \"lemma\": \"for sant (og visst)\", \"pos\": \"expression\", \"definitions\": [\"[nå sjelden] med sikkerhet; for visst; så sannelig\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"sann_1\", \"anchor_id\": \"53049781\", \"context\": \"nå sjelden\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "безперечно"
    ],
    "translation_en": [
     "certainly"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r09",
  "group": "random",
  "input": {
   "lemma": "gå ut på",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"f2e2c9a5-962b-4503-add2-442336d71540\", \"lemma\": \"gå ut på\", \"pos\": \"expression\", \"definitions\": [\"dreie seg om\"], \"examples\": [], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"102512\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "полягати в"
    ],
    "translation_en": [
     "be about"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r10",
  "group": "random",
  "input": {
   "lemma": "indre [høyre|venstre]",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"892795e0-7d4e-49ad-93ad-9a7092a9d15c\", \"lemma\": \"indre [høyre|venstre]\", \"pos\": \"expression\", \"definitions\": [\"[idrett , fotball , i eldre spillesystem] (plass for) angrepsspiller mellom senterforward og ytreløper\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"indre_2\", \"anchor_id\": \"52933089\", \"context\": \"idrett , fotball , i eldre spillesystem\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "внутрішній правий або лівий нападник"
    ],
    "translation_en": [
     "inside-right or inside-left forward"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r11",
  "group": "random",
  "input": {
   "lemma": "se seg [råd|i stand] til",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"41460504-baea-454e-9894-bf8e163c164b\", \"lemma\": \"se seg [råd|i stand] til\", \"pos\": \"expression\", \"definitions\": [\"kunne eller ha anledning til å gjøre noe\"], \"examples\": [\"hun så seg ikke i stand til å gå på jobb\", \"i år ser vi oss råd til å dra på ferie\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"127936\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "мати змогу"
    ],
    "translation_en": [
     "to be able to afford"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r12",
  "group": "random",
  "input": {
   "lemma": "med begge hender",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"adc7c243-7f05-48e5-a687-cd20858f4d7d\", \"lemma\": \"med begge hender\", \"pos\": \"expression\", \"definitions\": [\"[overført , muntlig] i stort omfang\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"hånd\", \"anchor_id\": \"61912087\", \"context\": \"overført , muntlig\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "у великому обсязі"
    ],
    "translation_en": [
     "in large quantities"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r13",
  "group": "random",
  "input": {
   "lemma": "sammensatt frukt",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"8341758a-8ae8-4aaf-97d7-c876a2ad66b9\", \"lemma\": \"sammensatt frukt\", \"pos\": \"expression\", \"definitions\": [\"[overført] frukt dannet av flere fruktknuter bundet sammen til en enhet\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"frukt\", \"anchor_id\": \"58677302\", \"context\": \"overført\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "збірний плід"
    ],
    "translation_en": [
     "aggregate fruit"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r14",
  "group": "random",
  "input": {
   "lemma": "holde masken",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"86cb1c6a-130a-4c50-a580-395ff02deb0c\", \"lemma\": \"holde masken\", \"pos\": \"expression\", \"definitions\": [\"motstå trang til å la ansiktsuttrykket røpe følelser\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"maske_3\", \"anchor_id\": \"59294062\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "не видавати своїх почуттів"
    ],
    "translation_en": [
     "keep one’s feelings from showing"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r15",
  "group": "random",
  "input": {
   "lemma": "sette noe på noen",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"8a031df6-a9fa-4094-89db-de209a589227\", \"lemma\": \"sette noe på noen\", \"pos\": \"expression\", \"definitions\": [\"[muntlig] skrive noe på en annens konto som gjeldspost\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"sette_3\", \"anchor_id\": \"53054462\", \"context\": \"muntlig\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "записати щось на чийсь рахунок"
    ],
    "translation_en": [
     "to charge something to someone's account"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r16",
  "group": "random",
  "input": {
   "lemma": "på andre hender",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"15bd3b9e-f6c2-4ce4-801d-bc0520bbcae1\", \"lemma\": \"på andre hender\", \"pos\": \"expression\", \"definitions\": [\"hos andre eiere\"], \"examples\": [\"aksjene havnet på andre hender\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"116447\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "у чужих руках"
    ],
    "translation_en": [
     "in other hands"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r17",
  "group": "random",
  "input": {
   "lemma": "sitte igjen",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"a0318630-4bf2-4641-a0d0-2cf8e1aa8675\", \"lemma\": \"sitte igjen\", \"pos\": \"expression\", \"definitions\": [\"måtte bli igjen på skolen etter skoletid som straff\"], \"examples\": [], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"104914\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "залишатися після уроків (як покарання)"
    ],
    "translation_en": [
     "stay after school (as punishment)"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r18",
  "group": "random",
  "input": {
   "lemma": "ri (på) to hester samtidig",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"8f03e493-fb84-4217-bbe4-e8cc94f03de9\", \"lemma\": \"ri (på) to hester samtidig\", \"pos\": \"expression\", \"definitions\": [\"forsøke å gjøre to ting (eller handle ut fra to tenkemåter) som er i konflikt med hverandre, på samme tid\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"hest\", \"anchor_id\": \"61954371\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "намагатися всидіти на двох стільцях"
    ],
    "translation_en": [
     "try to have it both ways"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r19",
  "group": "random",
  "input": {
   "lemma": "vare ad",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"de0bab43-3ab9-485c-a0e1-89091f7fb8f6\", \"lemma\": \"vare ad\", \"pos\": \"expression\", \"definitions\": [\"[foreldet eller arkaiserende] advare\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"vare_2\", \"anchor_id\": \"58153903\", \"context\": \"foreldet eller arkaiserende\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "попередити"
    ],
    "translation_en": [
     "warn"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r20",
  "group": "random",
  "input": {
   "lemma": "ligge på egg",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"59fb426f-34a6-4b72-beca-eae6b72b7c71\", \"lemma\": \"ligge på egg\", \"pos\": \"expression\", \"definitions\": [\"ruge\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"egg_2\", \"anchor_id\": \"53303005\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "насиджувати яйця"
    ],
    "translation_en": [
     "brood"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r21",
  "group": "random",
  "input": {
   "lemma": "bryte opp",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"cee831f8-ad9f-438c-842f-ff2e2526cf30\", \"lemma\": \"bryte opp\", \"pos\": \"expression\", \"definitions\": [\"åpne med makt\"], \"examples\": [\"bryte opp en dør\", \"han brøt opp fra hjembygda\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"101205\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "зламати (двері, замок); покинути (місце, країну)"
    ],
    "translation_en": [
     "break open (door, lock); leave (place, country)"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r22",
  "group": "random",
  "input": {
   "lemma": "ha i sitt brød",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"8f08f541-4b3f-4b8d-a29c-344fc4431d08\", \"lemma\": \"ha i sitt brød\", \"pos\": \"expression\", \"definitions\": [\"være arbeidsgiver for\"], \"examples\": [], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"110689\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "давати роботу"
    ],
    "translation_en": [
     "employ"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r23",
  "group": "random",
  "input": {
   "lemma": "av respekt for",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"c10391d0-4b19-4261-a9a9-9097b2811fb0\", \"lemma\": \"av respekt for\", \"pos\": \"expression\", \"definitions\": [\"for å vise hensyn til\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"respekt\", \"anchor_id\": \"59915536\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "з поваги до"
    ],
    "translation_en": [
     "out of respect for"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r24",
  "group": "random",
  "input": {
   "lemma": "vri sine hender",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"c19e9731-2260-4574-8c04-45890f086e88\", \"lemma\": \"vri sine hender\", \"pos\": \"expression\", \"definitions\": [\"være bekymret, fortvilet\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"vri_3\", \"anchor_id\": \"53161412\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "заламувати руки"
    ],
    "translation_en": [
     "wring one's hands"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r25",
  "group": "random",
  "input": {
   "lemma": "brenne seg inn",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"7d9d090f-6cf4-4ee7-ab02-6127c8ada42c\", \"lemma\": \"brenne seg inn\", \"pos\": \"expression\", \"definitions\": [\"gjøre dypt og varig inntrykk\"], \"examples\": [\"synet av de døde brente seg inn i henne\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"101152\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "закарбуватися в пам’яті"
    ],
    "translation_en": [
     "make a lasting impression"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r26",
  "group": "random",
  "input": {
   "lemma": "sette seg noe fore",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"03ea87d2-1994-493f-9559-636c589f8c5c\", \"lemma\": \"sette seg noe fore\", \"pos\": \"expression\", \"definitions\": [\"bestemme seg for å gjøre (noe)\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"fore_1\", \"anchor_id\": \"52884511\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "вирішити щось зробити"
    ],
    "translation_en": [
     "resolve to do something"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r27",
  "group": "random",
  "input": {
   "lemma": "si noe [til|for] godt",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"98eae41b-d366-4e83-85c9-468dea138122\", \"lemma\": \"si noe [til|for] godt\", \"pos\": \"expression\", \"definitions\": [\"[muntlig , bare i spørsmål] si noe (generelt); fortelle noe (generelt)\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"god\", \"anchor_id\": \"53468627\", \"context\": \"muntlig , bare i spørsmål\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "сказати щось"
    ],
    "translation_en": [
     "say something"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r28",
  "group": "random",
  "input": {
   "lemma": "dø ut",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"0d938fbe-e673-436c-a352-862cfa4cd8a3\", \"lemma\": \"dø ut\", \"pos\": \"expression\", \"definitions\": [\"bli borte; forsvinne\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"dø\", \"anchor_id\": \"52862591\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "зникнути"
    ],
    "translation_en": [
     "die out"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r29",
  "group": "random",
  "input": {
   "lemma": "beherske seg",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"f08ff4d4-c75d-4ace-abc1-4953fdaa1042\", \"lemma\": \"beherske seg\", \"pos\": \"expression\", \"definitions\": [\"kontrollere sine følelser, sin trang eller lignende; legge bånd på seg; styre seg\"], \"examples\": [\"hun fikk lyst til å rope, men behersket seg\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"100884\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "стримувати себе"
    ],
    "translation_en": [
     "control oneself"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 },
 {
  "id": "r30",
  "group": "random",
  "input": {
   "lemma": "holde stille",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"bdb48ca0-eac6-4496-a74c-d372ed5aabda\", \"lemma\": \"holde stille\", \"pos\": \"expression\", \"definitions\": [\"sørge for at ikke beveger seg\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"holde\", \"anchor_id\": \"59294534\", \"context\": null}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "залишатися нерухомим"
    ],
    "translation_en": [
     "remain still"
    ],
    "example_nb": "",
    "example_translation_ua": "",
    "example_highlights_nb": [],
    "example_highlights_uk": [],
    "notes_ua": "",
    "sense_refs": []
   }
  }
 }
]
'@
$all = @()
$ids = @(($cases | ConvertFrom-Json) | ForEach-Object { $_.id })
foreach ($repeat in 1, 2) { for ($i = 0; $i -lt $ids.Count; $i += 6) {
  $only = '["' + (($ids[$i..([Math]::Min($i + 5, $ids.Count - 1))]) -join '","') + '"]'
  $body = '{"variant":"luna-low","only":' + $only + ',"repeats":1,"batch_size":3,"first_repeat":' + $repeat + ',"cases":' + $cases + '}'
  $r = Invoke-WebRequest -Uri $url -Method Post -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([System.Text.Encoding]::UTF8.GetBytes($body)) -UseBasicParsing -TimeoutSec 170
  $ms = New-Object System.IO.MemoryStream
  $r.RawContentStream.Position = 0; $r.RawContentStream.CopyTo($ms)
  $all += ([System.Text.Encoding]::UTF8.GetString($ms.ToArray()) | ConvertFrom-Json).results
} }
$key = $null; $headers = $null
$failed = @($all | Where-Object { "$($_.decision)".StartsWith('CALL_FAILED') }).Count
$out = Join-Path $env:USERPROFILE 'Downloads\C-1216-12_control_model.json'
[System.IO.File]::WriteAllText($out, ($all | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
"Saved: $(@($all).Count) answers, failed calls: $failed. The verdicts are not shown on purpose."
