<#
    Test helper: runs the scoring engine once and checks the result for one stage.
      Before   just built: at least 45 issues planted, nothing fixed, no penalties
      After    tests/solve.ps1 ran: every planted issue and forensics answer scores, no penalties
      Penalty  IIS stopped: the critical-service penalty shows
#>
param([ValidateSet('Before', 'After', 'Penalty')][string]$Stage)

$out = "C:\CyberPatriot\test-$Stage.json"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\CyberPatriot\scoring.ps1' -Json $out
if (-not (Test-Path -LiteralPath $out)) { Write-Host '::error::the scoring engine wrote no results'; exit 1 }
$r = Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
$cfg = Get-Content -LiteralPath 'C:\CyberPatriot\config.json' -Raw | ConvertFrom-Json
$fails = 0
function Fail { param([string]$Text) Write-Host "::error::$Text"; $Script:fails++ }

Write-Host "Score $($r.Score) of $($r.Possible); planted $(@($r.Planted).Count); found $(@($r.Found).Count); missing $(@($r.Missing).Count); penalties $(@($r.Penalties).Count); forensics $(@($r.Forensics).Count) of $(@($cfg.Forensics).Count)"
$notPlanted = @($r.AllIds | Where-Object { @($r.Planted) -notcontains $_ })
Write-Host "Not planted on this machine (other role, or could not plant): $($notPlanted -join ', ')"
foreach ($e in @($r.Errors)) { Write-Host "::warning::check error: $e" }

switch ($Stage) {
    'Before' {
        if (@($r.Planted).Count -lt 45) { Fail "only $(@($r.Planted).Count) issues planted (want at least 45)" }
        if (@($r.Found).Count) { Fail "already fixed at the start: $(@($r.Found) -join ', ')" }
        if (@($r.Penalties).Count) { Fail "penalties at the start: $(@($r.Penalties) -join ', ')" }
        if (@($r.Forensics).Count) { Fail 'forensics answered at the start' }
        if (@($cfg.Forensics).Count -lt 3) { Fail "only $(@($cfg.Forensics).Count) forensics questions" }
    }
    'After' {
        # The solver does not run updates.ps1 (it needs the internet and an hour), so these stay open.
        $needUpdates = 'sw-7zip-update', 'sw-putty-update', 'sw-npp-update', 'upd-windows-cu'
        foreach ($m in @($r.Missing | Where-Object { $needUpdates -notcontains $_ })) { Fail "not scored after the fix: $m" }
        if (@($r.Penalties).Count) { Fail "penalties after fixing: $(@($r.Penalties) -join ', ')" }
        if (@($r.Forensics).Count -ne @($cfg.Forensics).Count) { Fail "forensics scored $(@($r.Forensics).Count) of $(@($cfg.Forensics).Count)" }
        if (-not (Test-Path -LiteralPath 'C:\CyberPatriot\ScoringReport.html')) { Fail 'no ScoringReport.html' }
    }
    'Penalty' {
        if (@($r.Penalties) -notcontains 'pen-w3svc') { Fail 'stopping IIS did not give the critical-service penalty' }
    }
}
if ($fails) { Write-Host "::error::$Stage : $fails check(s) failed"; exit 1 }
Write-Host "$Stage : all checks passed" -ForegroundColor Green
