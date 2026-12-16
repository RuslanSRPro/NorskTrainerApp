"""Reads the export of 1147_audit_export_v1.sql (CSV or JSON in Downloads) and prints a SHORT summary.
python3 audit_read_v1.py [file] [--card LEMMA]   (no file: the newest export in the folder given by AUDIT_DIR or ~/mnt/Downloads)
--card prints everything about one card. --before FILE adds what changed in the cards since an earlier export."""
import csv, glob, json, os, sys, collections
csv.field_size_limit(10**9)
def load(path):
    raw = open(path, encoding='utf-8-sig').read()
    for attempt in (lambda: json.loads(raw), lambda: list(csv.DictReader(raw.splitlines(True)))):
        try: d = attempt(); break
        except ValueError: continue
    while not (isinstance(d, dict) and 'cards' in d):
        d = d[0] if isinstance(d, list) else d.get('export', d.get('result')) if isinstance(d, dict) else json.loads(d)
    return d
def newest():
    fs = []
    for f in glob.glob(os.path.join(os.environ.get('AUDIT_DIR', os.path.expanduser('~/mnt/Downloads')), '*')):
        if f.lower().endswith(('.csv', '.json')) and os.path.getsize(f) < 5e7:
            with open(f, encoding='utf-8-sig', errors='ignore') as h:
                if h.read(12).lstrip('"').startswith('export'): fs.append(f)
    if not fs: sys.exit('no export found')
    return max(fs, key=os.path.getmtime)
args = sys.argv[1:]; opt = {}
for k in ('--card', '--before'):
    if k in args: i = args.index(k); opt[k] = args[i + 1]; del args[i:i + 2]
d = load(args[0] if args else newest()); name = {c['id']: c['lemma'] for c in d['cards'] or []}
tr = lambda c: ' | '.join(f"{t[0]}:{t[1]}[{t[2][:3]}{t[3]}{'*' if t[5] else ''}]" for t in c['tr'] or [] if t[3] == 1)
if '--card' in opt:
    for c in d['cards']:
        if c['lemma'] == opt['--card']:
            print(json.dumps([c] + [x for x in (d['items'] or []) + (d['verdicts'] or []) if x['id'] == c['id']], ensure_ascii=False, indent=0))
    sys.exit()
print('JOB', d['job']['id'], d['job']['status'], d['job']['created_at'][:16])
print('CHAINS', '; '.join(f'{k}={n}' for k, n in sorted((d['chains'] or {}).items()) if 'ai_fallback' in k or not ' done/' in k))
u = collections.Counter(); tok = collections.Counter()
for x in d['usage'] or []: k = f'{x[1]}/{x[3] or "-"}/{x[4]}'; u[k] += 1; tok[k] += (x[6] or 0) + (x[7] or 0)
print('AI', '; '.join(f'{k}={n} ({tok[k]} tok)' for k, n in u.most_common()))
v = d['verdicts'] or []; dup = [k for k, n in collections.Counter(x['key'] for x in v).items() if n > 1]
live = [name.get(x['id']) for x in v if x['status'] in ('open', 'reviewed')]
reused = [name.get(x['id']) for x in v if 'reused' in (x['note'] or '') or 'opened again' in (x['note'] or '')]
print(f"LOOPS high={sum(n for k, n in u.items() if '/high/' in k)} verdicts={len(v)} max_attempts={max([i['attempts'] for i in d['items'] or []] or [0])} "
      f"max_waits={max([i['waits'] for i in d['items'] or []] or [0])} duplicate_rows={len(dup)} live={live} reused={reused}")
print('NOT OK:')
for i in d['items'] or []:
    if i['status'] != 'done' and 'ai_fallback' in i['chain']:
        print(f" - {name.get(i['id'])}: {i['status']}/{i['code']} a{i['attempts']} w{i['waits']} :: {(i['reason'] or '')[:220]}")
print('CARDS WITHOUT UK/EN/EXAMPLE:')
for c in d['cards'] or []:
    lang = {t[0] for t in c['tr'] or []}; miss = [x for x in ('uk', 'en') if x not in lang] + ([] if c['ex'] else ['example'])
    if miss: print(f" - {c['lemma']} ({c['pos']}): {','.join(miss)}")
print('WRITTEN IN THIS JOB:')
for c in d['cards'] or []:
    if any(t[5] for t in c['tr'] or []):
        e = next((x for x in c['ex'] or [] if x[0] == 'ai_fallback'), None)
        print(f" - {c['lemma']}: {tr(c)}" + (f" :: {e[1]} => {e[2]}" if e else ''))
if '--before' in opt:
    b = {c['id']: tr(c) for c in load(opt['--before'])['cards']}; print('CHANGED:')
    for c in d['cards']:
        if c['id'] in b and b[c['id']].replace('*', '') != tr(c).replace('*', ''): print(f" - {c['lemma']}: {b[c['id']]}  ->  {tr(c)}")
