# sync-market-data.ps1 -- StockScreener MVP
# Yahoo Finance (prix tous tickers) + FMP (fondamentaux NVDA/AMD/TSM/PLTR)
# Usage: .\sync-market-data.ps1 [-QuoteOnly]
param([switch]$QuoteOnly)
$ErrorActionPreference = "Stop"

# -- Credentials from .env
$envFile  = Join-Path $PSScriptRoot "..\..\..\.env"
$env_vars = @{}
Get-Content $envFile | Where-Object { $_ -match "^\s*[^#].*=.+" } | ForEach-Object {
  $p = $_ -split "=", 2; $env_vars[$p[0].Trim()] = $p[1].Trim()
}
$FMP_KEY    = $env_vars["FINANCE_API_KEY"]
$SB_URL     = $env_vars["SUPABASE_URL"]
$SB_SVC_KEY = $env_vars["SUPABASE_SERVICE_ROLE_KEY"]
$SB_TOKEN   = $env_vars["SUPABASE_ACCESS_TOKEN"]
$SB_REF     = $env_vars["SUPABASE_PROJECT_REF"]
if (-not $SB_URL -or -not $SB_SVC_KEY) { Write-Error "Missing Supabase credentials in .env"; exit 1 }

# -- Ticker universe
$FMP_TICKERS = @("NVDA","AMD","TSM","PLTR")

$TICKER_META = [ordered]@{
  "NVDA"   = @{ currency="USD"; yf="NVDA"     }
  "000660" = @{ currency="KRW"; yf="000660.KS"}
  "NOW"    = @{ currency="USD"; yf="NOW"      }
  "IREN"   = @{ currency="USD"; yf="IREN"     }
  "TSM"    = @{ currency="USD"; yf="TSM"      }
  "PLTR"   = @{ currency="USD"; yf="PLTR"     }
  "ANET"   = @{ currency="USD"; yf="ANET"     }
  "MRVL"   = @{ currency="USD"; yf="MRVL"     }
  "NET"    = @{ currency="USD"; yf="NET"      }
  "AMD"    = @{ currency="USD"; yf="AMD"      }
  "AVGO"   = @{ currency="USD"; yf="AVGO"     }
  "CRWD"   = @{ currency="USD"; yf="CRWD"     }
}

$MOCK_FUND = @{
  "000660" = @{ pe_ratio=12.7;  rev_growth_pct=94.8;  net_margin_pct=31.2 }
  "NOW"    = @{ pe_ratio=92.1;  rev_growth_pct=24.3;  net_margin_pct=12.6 }
  "IREN"   = @{ pe_ratio=$null; rev_growth_pct=218.7; net_margin_pct=-4.2 }
  "ANET"   = @{ pe_ratio=42.8;  rev_growth_pct=17.8;  net_margin_pct=35.4 }
  "MRVL"   = @{ pe_ratio=38.2;  rev_growth_pct=44.3;  net_margin_pct=14.8 }
  "NET"    = @{ pe_ratio=138.7; rev_growth_pct=28.4;  net_margin_pct=3.1  }
  "AVGO"   = @{ pe_ratio=64.2;  rev_growth_pct=43.2;  net_margin_pct=28.6 }
  "CRWD"   = @{ pe_ratio=78.2;  rev_growth_pct=32.6;  net_margin_pct=8.4  }
}

# -- Helpers
function Get-YahooPrice([string]$Symbol) {
  $url = "https://query1.finance.yahoo.com/v8/finance/chart/" + $Symbol + "?interval=1d&range=2d"
  try {
    $r    = Invoke-RestMethod $url -TimeoutSec 15 -Headers @{ "User-Agent" = "Mozilla/5.0" }
    $m    = $r.chart.result[0].meta
    $cur  = [double]$m.regularMarketPrice
    $prev = if ($m.chartPreviousClose) { [double]$m.chartPreviousClose } else { 0 }
    return @{
      price         = [math]::Round($cur, 4)
      change_1d_pct = if ($prev -ne 0) { [math]::Round((($cur - $prev) / $prev) * 100, 4) } else { $null }
      market_cap_b  = if ($m.marketCap) { [math]::Round([double]$m.marketCap / 1e9, 4) } else { $null }
      week_52_high  = $m.fiftyTwoWeekHigh
      week_52_low   = $m.fiftyTwoWeekLow
      volume        = if ($m.regularMarketVolume) { [long]$m.regularMarketVolume } else { $null }
    }
  } catch {
    Write-Warning ("Yahoo error " + $Symbol + ": " + $_)
    return $null
  }
}

function Get-FmpFundamentals([string]$Ticker) {
  $base = "https://financialmodelingprep.com/stable"
  $res  = @{ pe_ratio=$null; net_margin_pct=$null; rev_growth_pct=$null }
  try {
    $r = Invoke-RestMethod ($base + "/ratios-ttm?symbol=" + $Ticker + "&apikey=" + $FMP_KEY) -TimeoutSec 15
    if ($r) {
      $res.pe_ratio       = if ($r.priceToEarningsRatioTTM)  { [math]::Round([double]$r.priceToEarningsRatioTTM, 2) }  else { $null }
      $res.net_margin_pct = if ($r.netProfitMarginTTM)        { [math]::Round([double]$r.netProfitMarginTTM * 100, 2) } else { $null }
    }
  } catch { Write-Warning ("FMP ratios error " + $Ticker + ": " + $_) }
  Start-Sleep -Milliseconds 300
  try {
    $inc = Invoke-RestMethod ($base + "/income-statement?symbol=" + $Ticker + "&period=annual&limit=2&apikey=" + $FMP_KEY) -TimeoutSec 15
    if ($inc -and $inc.Count -ge 2 -and [double]$inc[1].revenue -ne 0) {
      $res.rev_growth_pct = [math]::Round((([double]$inc[0].revenue - [double]$inc[1].revenue) / [double]$inc[1].revenue) * 100, 2)
    }
  } catch { Write-Warning ("FMP income error " + $Ticker + ": " + $_) }
  return $res
}

function Upsert-Supabase([array]$Rows) {
  $allKeys = ($Rows | ForEach-Object { $_.Keys } | Sort-Object -Unique)
  $norm = $Rows | ForEach-Object {
    $src = $_; $obj = [ordered]@{}
    foreach ($k in $allKeys) { $obj[$k] = if ($src.ContainsKey($k)) { $src[$k] } else { $null } }
    $obj
  }
  $body = ($norm | ConvertTo-Json -Depth 5 -Compress)
  if ($body[0] -ne '[') { $body = "[" + $body + "]" }
  $h = @{
    "Authorization" = "Bearer " + $SB_SVC_KEY
    "apikey"        = $SB_SVC_KEY
    "Content-Type"  = "application/json"
    "Prefer"        = "resolution=merge-duplicates"
  }
  try {
    Invoke-RestMethod ($SB_URL + "/rest/v1/market_data_cache") -Method POST -Headers $h -Body $body | Out-Null
    return $true
  } catch {
    Write-Warning ("Supabase error: " + $_)
    return $false
  }
}

# -- Main
$mode = if ($QuoteOnly) { "QuoteOnly" } else { "Full" }
Write-Host ""
Write-Host ("[StockScreener] Sync start: " + (Get-Date -Format "HH:mm:ss") + " | Mode: " + $mode) -ForegroundColor Cyan
Write-Host ""

$results = [System.Collections.ArrayList]@()
$cntOk = 0; $cntErr = 0

foreach ($ticker in $TICKER_META.Keys) {
  $meta  = $TICKER_META[$ticker]
  $yfSym = $meta.yf

  Write-Host ("  [" + $ticker + "]") -NoNewline

  $quote = Get-YahooPrice -Symbol $yfSym
  if (-not $quote) { $cntErr++; Write-Host " FAIL Yahoo" -ForegroundColor Red; continue }

  Write-Host (" " + $quote.price + " " + $meta.currency) -NoNewline -ForegroundColor Green

  $pe = $null; $margin = $null; $revGr = $null; $src = "yf+mock"

  if (-not $QuoteOnly) {
    if ($FMP_TICKERS -contains $ticker) {
      Start-Sleep -Milliseconds 300
      $f = Get-FmpFundamentals -Ticker $ticker
      $pe = $f.pe_ratio; $margin = $f.net_margin_pct; $revGr = $f.rev_growth_pct
      $src = "yf+fmp"
      Write-Host (" pe=" + $pe + " margin=" + $margin + "% rev=" + $revGr + "%") -NoNewline -ForegroundColor Yellow
    } elseif ($MOCK_FUND.ContainsKey($ticker)) {
      $mf = $MOCK_FUND[$ticker]
      $pe = $mf.pe_ratio; $margin = $mf.net_margin_pct; $revGr = $mf.rev_growth_pct
      $src = "yf+mock"
      Write-Host " [mock-fund]" -NoNewline -ForegroundColor DarkYellow
    }
  }

  [void]$results.Add(@{
    ticker         = $ticker
    price          = $quote.price
    change_1d_pct  = $quote.change_1d_pct
    market_cap_b   = $quote.market_cap_b
    volume         = $quote.volume
    week_52_high   = $quote.week_52_high
    week_52_low    = $quote.week_52_low
    pe_ratio       = $pe
    net_margin_pct = $margin
    rev_growth_pct = $revGr
    currency       = $meta.currency
    source         = $src
    fetched_at     = (Get-Date).ToUniversalTime().ToString("o")
  })
  $cntOk++
  Write-Host ""
  Start-Sleep -Milliseconds 200
}

# -- Upsert
Write-Host ""
Write-Host ("[Supabase] Sending " + $results.Count + " rows...") -NoNewline
$sent = Upsert-Supabase -Rows $results.ToArray()
if ($sent) { Write-Host " OK" -ForegroundColor Green } else { Write-Host " FAIL" -ForegroundColor Red }

# -- Verify via Management API
if ($sent -and $SB_TOKEN -and $SB_REF) {
  try {
    $q = Invoke-RestMethod ("https://api.supabase.com/v1/projects/" + $SB_REF + "/database/query") `
      -Method POST `
      -Headers @{ "Authorization" = "Bearer " + $SB_TOKEN; "Content-Type" = "application/json" } `
      -Body '{"query":"select ticker, round(price::numeric,2) as price, round(change_1d_pct::numeric,2) as chg_pct, source from market_data_cache order by market_cap_b desc nulls last;"}'
    Write-Host ""
    Write-Host "[Supabase market_data_cache]" -ForegroundColor Cyan
    $q | Format-Table ticker, price, chg_pct, source -AutoSize
  } catch { Write-Warning "Verify query failed" }
}

Write-Host ("[Done] OK=" + $cntOk + " | Err=" + $cntErr + " | " + (Get-Date -Format "HH:mm:ss"))
Write-Host ""
