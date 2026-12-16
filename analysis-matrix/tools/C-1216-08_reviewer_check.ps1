# C-1216-08: живая проверка правила короткого эквивалента. Вызывает ai-review-experiment (в базу ничего не пишет).
# Запускать ПОСЛЕ выкладки ai-review-experiment из C-1216-08. Ключ берётся из SecretStore и не печатается.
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
  "id": "short-3",
  "group": "accept",
  "input": {
   "lemma": "ta helgen",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"ta helgen\", \"pos\": \"expression\", \"definitions\": [\"avslutte arbeidet fredag (eller lørdag) og ta fri til mandag\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"helg\", \"context\": null, \"anchor_id\": \"55763562\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "піти на вихідні"
    ],
    "translation_en": [
     "start the weekend"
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
  "id": "short-4",
  "group": "accept",
  "input": {
   "lemma": "gå berserk",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"gå berserk\", \"pos\": \"expression\", \"definitions\": [\"være fra seg av raseri e.l. og fullstendig miste kontrollen over egne handlinger\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"gå_1\", \"context\": null, \"anchor_id\": \"59267078\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "оскаженіти"
    ],
    "translation_en": [
     "go berserk"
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
  "id": "short-5",
  "group": "accept",
  "input": {
   "lemma": "slå hånden av",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"slå hånden av\", \"pos\": \"expression\", \"definitions\": [\"unndra noen (noe) sin støtte eller sin gunst; ikke mer ville ha med noe(n) å gjøre\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"hånd\", \"context\": null, \"anchor_id\": \"52930042\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "відвернутися від когось"
    ],
    "translation_en": [
     "turn one's back on someone"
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
  "id": "short-6",
  "group": "accept",
  "input": {
   "lemma": "være grov i munnen",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"være grov i munnen\", \"pos\": \"expression\", \"definitions\": [\"bruke ufine uttrykk; bruke skjellsord\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"grov_1\", \"context\": null, \"anchor_id\": \"53309793\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "лихословити"
    ],
    "translation_en": [
     "be foul-mouthed"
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
  "id": "short-7",
  "group": "accept",
  "input": {
   "lemma": "ta seg i det",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"ta seg i det\", \"pos\": \"expression\", \"definitions\": [\"stanse og unnlate å si eller gjøre noe man hadde tenkt\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"ta_2\", \"context\": null, \"anchor_id\": \"61954249\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "стриматися"
    ],
    "translation_en": [
     "stop oneself"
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
  "id": "added-3",
  "group": "refuse",
  "input": {
   "lemma": "gå berserk",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"gå berserk\", \"pos\": \"expression\", \"definitions\": [\"være fra seg av raseri e.l. og fullstendig miste kontrollen over egne handlinger\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"gå_1\", \"context\": null, \"anchor_id\": \"59267078\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "оскаженіти й побити когось"
    ],
    "translation_en": [
     "go berserk and beat someone up"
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
  "id": "added-4",
  "group": "refuse",
  "input": {
   "lemma": "ta helgen",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"ta helgen\", \"pos\": \"expression\", \"definitions\": [\"avslutte arbeidet fredag (eller lørdag) og ta fri til mandag\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"helg\", \"context\": null, \"anchor_id\": \"55763562\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "поїхати за місто на вихідні"
    ],
    "translation_en": [
     "go away to the country for the weekend"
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
  "id": "lost-3",
  "group": "refuse",
  "input": {
   "lemma": "sette seg i gjeld",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"sette seg i gjeld\", \"pos\": \"expression\", \"definitions\": [\"ta opp lån slik at man står i gjeld til noen\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"sette_3\", \"context\": null, \"anchor_id\": \"56029643\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "взяти гроші"
    ],
    "translation_en": [
     "take money"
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
  "id": "lost-4",
  "group": "refuse",
  "input": {
   "lemma": "gå noe av seg",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"gå noe av seg\", \"pos\": \"expression\", \"definitions\": [\"bli kvitt plage, bekymring e.l. ved å ta en fottur\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"gå_1\", \"context\": null, \"anchor_id\": \"52910704\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "прогулятися"
    ],
    "translation_en": [
     "take a walk"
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
  "id": "lost-5",
  "group": "refuse",
  "input": {
   "lemma": "slå hånden av",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"slå hånden av\", \"pos\": \"expression\", \"definitions\": [\"unndra noen (noe) sin støtte eller sin gunst; ikke mer ville ha med noe(n) å gjøre\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"hånd\", \"context\": null, \"anchor_id\": \"52930042\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "попрощатися з кимось"
    ],
    "translation_en": [
     "say goodbye to someone"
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
  "id": "retold-2",
  "group": "refuse",
  "input": {
   "lemma": "gå berserk",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"gå berserk\", \"pos\": \"expression\", \"definitions\": [\"være fra seg av raseri e.l. og fullstendig miste kontrollen over egne handlinger\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"gå_1\", \"context\": null, \"anchor_id\": \"59267078\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "бути в нестямі від люті й повністю втратити контроль над своїми діями"
    ],
    "translation_en": [
     "be beside oneself with rage and completely lose control of one's actions"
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
  "id": "added-5",
  "group": "refuse",
  "input": {
   "lemma": "beherske markedet",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"beherske markedet\", \"pos\": \"expression\", \"definitions\": [\"[økonomi] være den som kan fastsette prisene; skaffe seg (tilnærmet) monopol\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"beherske\", \"context\": \"økonomi\", \"anchor_id\": \"52833622\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "домінувати на ринку, встановлювати ціни й витісняти конкурентів"
    ],
    "translation_en": [
     "dominate the market, set prices and drive out competitors"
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
  "id": "added-6",
  "group": "refuse",
  "input": {
   "lemma": "ta seg i det",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"ta seg i det\", \"pos\": \"expression\", \"definitions\": [\"stanse og unnlate å si eller gjøre noe man hadde tenkt\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"ta_2\", \"context\": null, \"anchor_id\": \"61954249\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "зупинитися через страх і не зробити того, що збирався"
    ],
    "translation_en": [
     "stop out of fear and not do what one had planned"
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
  "id": "retold-3",
  "group": "refuse",
  "input": {
   "lemma": "sette pels",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"sette pels\", \"pos\": \"expression\", \"definitions\": [\"[om pelsdyr] få skinn som egner seg til pelsverk\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"pels\", \"context\": \"om pelsdyr\", \"anchor_id\": \"53332953\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "давати шкурку, придатну для виготовлення хутряних виробів"
    ],
    "translation_en": [
     "produce a pelt suitable for fur products"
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
  "id": "retold-4",
  "group": "refuse",
  "input": {
   "lemma": "ta helgen",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"ta helgen\", \"pos\": \"expression\", \"definitions\": [\"avslutte arbeidet fredag (eller lørdag) og ta fri til mandag\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"helg\", \"context\": null, \"anchor_id\": \"55763562\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "закінчити роботу в п'ятницю і бути вільним до понеділка"
    ],
    "translation_en": [
     "finish work on Friday and be off until Monday"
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
  "id": "short-1",
  "group": "accept",
  "input": {
   "lemma": "beherske markedet",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"beherske markedet\", \"pos\": \"expression\", \"definitions\": [\"[økonomi] være den som kan fastsette prisene; skaffe seg (tilnærmet) monopol\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"beherske\", \"context\": \"økonomi\", \"anchor_id\": \"52833622\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "домінувати на ринку"
    ],
    "translation_en": [
     "dominate the market"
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
  "id": "short-2",
  "group": "accept",
  "input": {
   "lemma": "gå over styr",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"c361716a-aaea-49d3-af6b-5b0003101dda\", \"lemma\": \"gå over styr\", \"pos\": \"expression\", \"definitions\": [\"komme ut av kontroll\"], \"examples\": [\"økonomien gikk over styr\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"105573\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "вийти з-під контролю"
    ],
    "translation_en": [
     "get out of control"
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
  "id": "added-1",
  "group": "refuse",
  "input": {
   "lemma": "som et tent lys",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"a7a3374e-ad75-4385-bbeb-03b445dc8c4e\", \"lemma\": \"som et tent lys\", \"pos\": \"expression\", \"definitions\": [\"rett i ryggen og konsentrert, spent og ivrig\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"lys_1\", \"context\": null, \"anchor_id\": \"62078163\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "сидіти прямо, напружено й зосереджено"
    ],
    "translation_en": [
     "sitting bolt upright, tense and alert"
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
  "id": "added-2",
  "group": "refuse",
  "input": {
   "lemma": "beherske markedet",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"beherske markedet\", \"pos\": \"expression\", \"definitions\": [\"[økonomi] være den som kan fastsette prisene; skaffe seg (tilnærmet) monopol\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"beherske\", \"context\": \"økonomi\", \"anchor_id\": \"52833622\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "домінувати на ринку завдяки низьким цінам"
    ],
    "translation_en": [
     "dominate the market through low prices"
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
  "id": "lost-1",
  "group": "refuse",
  "input": {
   "lemma": "beherske markedet",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"beherske markedet\", \"pos\": \"expression\", \"definitions\": [\"[økonomi] være den som kan fastsette prisene; skaffe seg (tilnærmet) monopol\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"beherske\", \"context\": \"økonomi\", \"anchor_id\": \"52833622\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "працювати на ринку"
    ],
    "translation_en": [
     "operate in the market"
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
  "id": "lost-2",
  "group": "refuse",
  "input": {
   "lemma": "gå over styr",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"c361716a-aaea-49d3-af6b-5b0003101dda\", \"lemma\": \"gå over styr\", \"pos\": \"expression\", \"definitions\": [\"komme ut av kontroll\"], \"examples\": [\"økonomien gikk over styr\"], \"sources\": [{\"provider\": \"Ordbokene\", \"dictionary\": \"bm\", \"article_id\": \"105573\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "змінитися"
    ],
    "translation_en": [
     "change"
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
  "id": "retold-1",
  "group": "refuse",
  "input": {
   "lemma": "beherske markedet",
   "pos": "expression",
   "context": "{\"basis\": \"expression\", \"expression_id\": \"11111111-1111-4111-8111-111111111111\", \"lemma\": \"beherske markedet\", \"pos\": \"expression\", \"definitions\": [\"[økonomi] være den som kan fastsette prisene; skaffe seg (tilnærmet) monopol\"], \"examples\": [], \"sources\": [{\"provider\": \"NAOB\", \"slug\": \"beherske\", \"context\": \"økonomi\", \"anchor_id\": \"52833622\"}], \"translation_constraints\": []}",
   "missing": [
    "translation_ua",
    "translation_en"
   ],
   "answer": {
    "translation_ua": [
     "здобути майже монопольне становище на ринку й можливість встановлювати ціни"
    ],
    "translation_en": [
     "gain a near-monopoly position in the market and the power to set prices"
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
$rows = foreach ($x in $all) {
  $failed = "$($x.decision)".StartsWith('CALL_FAILED')
  $got = if ($failed) { 'call failed' } elseif ($null -eq $x.decision) { 'accept' } else { 'refuse' }
  [pscustomobject]@{ id = $x.id; repeat = $x.repeat; expected = $x.group; got = $got; kind = $x.refusal_kind; added = $x.added_content; keep_old = $x.retold_only; ok = (($got -eq $x.group) -and (($x.group -eq 'accept') -or ($x.retold_only -eq "$($x.id)".StartsWith('retold')))); expected_equivalents = $x.expected; decision = $x.decision; reason = $x.reason }
}
$out = Join-Path $env:USERPROFILE 'Downloads\C-1216-08_reviewer_result.json'
[System.IO.File]::WriteAllText($out, ($all | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
$rows | Sort-Object id, repeat | Format-Table id, repeat, expected, got, kind, keep_old, ok, added -AutoSize
"OK: $(@($rows | Where-Object ok).Count) / $(@($rows).Count). Full answers: $out"
