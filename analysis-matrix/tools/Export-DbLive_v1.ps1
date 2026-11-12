# Export-DbLive_v1.ps1 - splits the CSV of query 465 into analysis-matrix/db-live.
# Read only for the database (no keys used). Writes only inside analysis-matrix\db-live. Deletes nothing.
param(
  [string]$ProjectRoot = "C:\Users\subbo\NorskTrainerApp",
  [string]$CsvPath = ""
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$dl = Join-Path $env:USERPROFILE 'Downloads'

if (-not $CsvPath) {
  $c = Get-ChildItem -LiteralPath $dl -Filter *.csv | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $c) { throw "No CSV found in Downloads. Run query 465 and download the result as CSV." }
  $CsvPath = $c.FullName
}
Write-Host "CSV: $CsvPath"
$rows = @(Import-Csv -LiteralPath $CsvPath -Encoding UTF8)
$need = @('kind','schema_name','obj_name','args','body')
$have = @($rows[0].PSObject.Properties.Name)
foreach ($h in $need) { if ($have -notcontains $h) { throw "Wrong CSV (column '$h' missing). Is this the result of query 465?" } }

# integrity check against the meta row
$meta = $rows | Where-Object { $_.kind -eq 'meta' } | Select-Object -First 1
if (-not $meta) { throw "Meta row missing - the export is truncated. Set the row limit to 'No limit' and export again." }
$expected = $meta.args | ConvertFrom-Json
$data = @($rows | Where-Object { $_.kind -ne 'meta' })
$bad = @()
foreach ($p in $expected.PSObject.Properties) {
  $got = @($data | Where-Object { $_.kind -eq $p.Name }).Count
  if ($got -ne [int]$p.Value) { $bad += "$($p.Name): expected $($p.Value), got $got" }
}
if ($bad.Count -gt 0) { throw ("Export incomplete: " + ($bad -join '; ') + ". Set 'No limit' and export again.") }

$out = Join-Path $ProjectRoot 'analysis-matrix\db-live'
$fdir = Join-Path $out 'functions'
New-Item -ItemType Directory -Force -Path $fdir | Out-Null
function LF([string]$t) { return ($t -replace "`r`n", "`n") }

# functions: one file per schema.name, overloads sorted by args
$funcs = $data | Where-Object { $_.kind -eq 'function' } | Group-Object { $_.schema_name + '.' + $_.obj_name }
$written = New-Object System.Collections.Generic.HashSet[string]
foreach ($g in $funcs) {
  $safe = ($g.Name -replace '[^\w\.\-]', '_')
  $items = $g.Group | Sort-Object args
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("-- live definition (pg_get_functiondef), overloads: $($items.Count)`n")
  foreach ($it in $items) { [void]$sb.Append("`n-- args: $($it.args)`n"); [void]$sb.Append((LF $it.body).TrimEnd()); [void]$sb.Append("`n") }
  [System.IO.File]::WriteAllText((Join-Path $fdir "$safe.sql"), $sb.ToString(), $utf8)
  [void]$written.Add("$safe.sql")
}

function Save-Kind($kind, $file, $cols) {
  $sel = $data | Where-Object { $_.kind -eq $kind } | ForEach-Object {
    $o = [ordered]@{}; foreach ($k in $cols.Keys) { $o[$cols[$k]] = (LF $_.$k) }; [pscustomobject]$o }
  $lines = @($sel | ConvertTo-Csv -NoTypeInformation)
  [System.IO.File]::WriteAllText((Join-Path $out $file), (($lines -join "`n") + "`n"), $utf8)
  return @($sel).Count
}
$nCron = Save-Kind 'cron' 'cron.csv' ([ordered]@{obj_name='jobname'; args='schedule'; body='command'})
$nIdx  = Save-Kind 'index' 'indexes.csv' ([ordered]@{schema_name='schema'; obj_name='table'; args='index'; body='definition'})
$nTrg  = Save-Kind 'trigger' 'triggers.csv' ([ordered]@{schema_name='schema'; obj_name='table'; args='trigger'; body='definition'})

# functions never created in a migration file (live only)
$migDir = Join-Path $ProjectRoot 'supabase\migrations'
$inMig = New-Object System.Collections.Generic.HashSet[string]
$rx = [regex]'(?i)\bfunction\s+(?:if\s+not\s+exists\s+)?(?:"?(\w+)"?\s*\.\s*)?"?(\w+)"?\s*\('
foreach ($m in Get-ChildItem -LiteralPath $migDir -Filter *.sql) {
  $t = [System.IO.File]::ReadAllText($m.FullName, [System.Text.Encoding]::UTF8)
  foreach ($x in $rx.Matches($t)) {
    $s = if ($x.Groups[1].Success) { $x.Groups[1].Value.ToLower() } else { 'public' }
    [void]$inMig.Add("$s." + $x.Groups[2].Value.ToLower())
  }
}
$liveOnly = @($funcs | Where-Object { -not $inMig.Contains($_.Name.ToLower()) } |
  ForEach-Object { [pscustomobject]@{ function = $_.Name; overloads = $_.Count } })
$lo = @($liveOnly | ConvertTo-Csv -NoTypeInformation)
[System.IO.File]::WriteAllText((Join-Path $out 'live-only.csv'), (($lo -join "`n") + "`n"), $utf8)

# files in functions/ that are no longer in the database (reported, not deleted)
$stale = @(Get-ChildItem -LiteralPath $fdir -Filter *.sql | Where-Object { -not $written.Contains($_.Name) } | ForEach-Object Name)

$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
$rep = @(
  "# db-live export", "",
  "- exported: $stamp (query 465, script Export-DbLive_v1.ps1)",
  "- functions: $($funcs.Count) names, $(@($data | Where-Object { $_.kind -eq 'function' }).Count) overloads",
  "- live only (no CREATE in supabase/migrations): $($liveOnly.Count) -> live-only.csv",
  "- cron jobs: $nCron, indexes: $nIdx, triggers: $nTrg",
  "- files in functions/ not in the database any more: $($stale.Count)"
) + ($stale | ForEach-Object { "  - $_" })
[System.IO.File]::WriteAllText((Join-Path $out 'EXPORT.md'), (($rep -join "`n") + "`n"), $utf8)

Write-Host ""
$rep | ForEach-Object { Write-Host $_ }
Write-Host ""
Write-Host "Done. Files in $out"
