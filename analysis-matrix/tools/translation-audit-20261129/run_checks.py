from pathlib import Path
import subprocess, json, re, hashlib, os

HERE = Path(__file__).resolve().parent
ROOT = Path(r'C:/Users/subbo/NorskTrainerApp')
env = dict(os.environ, DENO_DIR=str(Path.home() / 'Documents/Codex/2026-10-12/new-chat/.deno-cache'), NO_COLOR='1')
results = []
node = r'C:/Program Files/WindowsApps/OpenAI.CodexPrimaryRuntime.v26-1123-915-0_26.1123.915.0_x64__3k8sg7r9htsxt/dependencies/node/bin/node.exe'
for suite in json.loads((HERE / 'suites.json').read_text(encoding='utf-8')):
    command = ['deno', 'test', '--cached-only', '--no-lock', '--no-check', '--allow-env', '--allow-read',
               '--import-map', str(HERE / 'import-map.json'), suite['path']]
    engine = 'Deno'
    if suite['suite'] in ('expression-quality.test.mts', 'lexin-check-english.test.mts'):
        engine = 'Node, fetch preload'
        command = [node, '--experimental-transform-types', '--import', (HERE/'bound-fetch.mjs').as_uri(), '--test', suite['path']]
    try:
        run = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, timeout=25)
        output = run.stdout.decode('utf-8', 'replace') + run.stderr.decode('utf-8', 'replace')
        totals = re.search(r'(\d+) passed \| (\d+) failed', output)
        if engine.startswith('Node'):
            passed = re.search(r'pass (\d+)', output)
            failed = re.search(r'fail (\d+)', output)
            totals = re.match(r'(\d+)/(\d+)', f'{passed[1]}/{failed[1]}') if passed and failed else None
        status = ('passed' if int(totals[1]) else 'script_completed') if run.returncode == 0 and totals else 'failed' if totals else 'not_executed'
        result = {**suite, 'engine': engine, 'status': status, 'exit_code': run.returncode,
                  'passed': int(totals[1]) if totals else 0, 'failed': int(totals[2]) if totals else 0}
    except subprocess.TimeoutExpired:
        output = 'Suite exceeded 25 seconds; stopped without a result.'
        result = {**suite, 'status': 'not_executed', 'passed': 0, 'failed': 0}
    result['sha256'] = hashlib.sha256(Path(suite['path']).read_bytes()).hexdigest()
    (HERE / (suite['suite'] + '.log')).write_text(output, encoding='utf-8')
    results.append(result)
    (HERE / 'results.json').write_text(json.dumps(results, ensure_ascii=False, indent=2), encoding='utf-8')
    print(f"{suite['suite']}: {result['status']} ({result['passed']} / {result['failed']})", flush=True)

production = [ROOT/'supabase/functions/ai-enrichment-worker/index.ts', ROOT/'supabase/functions/ai-enrichment-worker/pos-sense-guard.ts',
              ROOT/'supabase/functions/ai-enrichment-worker/expression-quality.ts', ROOT/'supabase/functions/ai-enrichment-worker/source-cascade.ts']
(HERE/'code-fingerprints.json').write_text(json.dumps({str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in production}, indent=2), encoding='utf-8')
print(json.dumps({'suites': len(results), 'passed': sum(x['passed'] for x in results),
                  'failed': sum(x['failed'] for x in results), 'not_executed': sum(x['status']=='not_executed' for x in results)}))
