# Decode-speed probe for an OpenAI-compatible chat endpoint.
#
# One warmup generation (excluded), then three 256-token generations with fixed
# sampling. Decode speed is read from the response's own timings, so the number
# covers the generation window only.
#
#   $env:OPENAI_API_KEY = '...'                      # omit if the server has no key
#   $BASE_URL = "<your server's OpenAI-compatible base URL>"
#   ./bench-openai-tps.ps1 -BaseUrl "$BASE_URL/v1/chat/completions" -Model <model name>
#
# Any OpenAI-compatible server works. Keep it bound to loopback unless you have
# put authentication in front of it.
#
# PowerShell 5.1 sends a string body as latin-1, which mangles non-ASCII prompts,
# so the body is posted as UTF-8 bytes.

param(
  [Parameter(Mandatory = $true)][string]$BaseUrl,
  [Parameter(Mandatory = $true)][string]$Model,
  [string]$OutDir = './out',
  [int]$Tokens = 256,
  [string]$Reasoning = 'none'
)

chcp 65001 > $null
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$hdr = @{ 'Content-Type' = 'application/json; charset=utf-8' }
if ($env:OPENAI_API_KEY) { $hdr['Authorization'] = 'Bearer ' + $env:OPENAI_API_KEY }

$prompts = @(
  '富士山のふもとにある小さな町の一日を、朝から夜まで順に描写してください。',
  'Pythonで辞書のリストをキーで安定ソートする方法を、理由と注意点つきで説明してください。',
  '明治時代の新聞記事の文体で、新しい鉄道の開通を報じる短い記事を書いてください。'
)

function Invoke-Gen([string]$Prompt, [int]$MaxTokens, [string]$Tag) {
  $json = @{
    model             = $Model
    messages          = @(@{ role = 'user'; content = $Prompt })
    max_tokens        = $MaxTokens
    temperature       = 0
    top_p             = 1
    seed              = 42
    reasoning_effort  = $Reasoning
    stream            = $false
  } | ConvertTo-Json -Depth 6
  $bytes = [Text.Encoding]::UTF8.GetBytes($json)
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $r = Invoke-RestMethod -Uri $BaseUrl -Method Post -Headers $hdr -Body $bytes -TimeoutSec 900
  $sw.Stop()
  Set-Content -Path (Join-Path $OutDir "$Tag.response.json") -Value ($r | ConvertTo-Json -Depth 10) -Encoding UTF8
  $t = $r.timings
  $row = [ordered]@{
    tag           = $Tag
    generated     = if ($t) { $t.predicted_n } else { $r.usage.completion_tokens }
    decode_ms     = if ($t) { $t.predicted_ms } else { $null }
    finish_reason = $r.choices[0].finish_reason
    wall_s        = [math]::Round($sw.Elapsed.TotalSeconds, 3)
    wall_tok_s    = [math]::Round(($r.usage.completion_tokens / $sw.Elapsed.TotalSeconds), 2)
  }
  if ($t -and $t.predicted_n -and $t.predicted_ms) {
    $row['tok_s'] = [math]::Round(($t.predicted_n * 1000.0 / $t.predicted_ms), 2)
  }
  Set-Content -Path (Join-Path $OutDir "$Tag.json") -Value ($row | ConvertTo-Json) -Encoding UTF8
  Write-Host ("{0}: {1} tokens, {2} ms, {3} tok/s ({4})" -f $Tag, $row.generated, $row.decode_ms, $row.tok_s, $row.finish_reason)
  return $row
}

Write-Host 'warmup (excluded)'
Invoke-Gen '起動確認です。一文だけ返してください。' 64 'warmup' | Out-Null

$rows = @()
for ($i = 0; $i -lt 3; $i++) { $rows += Invoke-Gen $prompts[$i] $Tokens ("sample{0}" -f ($i + 1)) }

$rates = @($rows | ForEach-Object { [double]$_.tok_s })
$gen = ($rows | Measure-Object -Property generated -Sum).Sum
$ms = ($rows | Measure-Object -Property decode_ms -Sum).Sum
$sorted = $rates | Sort-Object
$summary = [ordered]@{
  samples = $rates
  median  = $sorted[[int][math]::Floor($rates.Count / 2)]
  mean    = [math]::Round((($rates | Measure-Object -Average).Average), 2)
  pooled  = [math]::Round(($gen * 1000.0 / $ms), 2)
}
$summary | ConvertTo-Json | Set-Content (Join-Path $OutDir 'summary.json') -Encoding UTF8
Write-Host '---'
$summary | ConvertTo-Json
