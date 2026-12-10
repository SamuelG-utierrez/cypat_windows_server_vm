<#
    SPOILER: holds the forensics answers. Run it, don't read it.

    One-off repair for a practice image whose setup stopped while saving the scoring settings
    (C:\CyberPatriot\config.json, error "Argument types do not match"). Everything else was
    planted, so this rebuilds config.json from the image itself: the scored issues, the
    forensics questions on the desktop (with new answer hashes), then runs the same start-of-image
    check setup.ps1 does, so the Scoring Report starts at zero.

    Run inside the VM, in Windows PowerShell opened as Administrator:
        powershell -ExecutionPolicy Bypass -File .\repair-config.ps1
#>
$ErrorActionPreference = 'Stop'
$Root = 'C:\CyberPatriot'
$scoring = Join-Path $Root 'scoring.ps1'
$cfgFile = Join-Path $Root 'config.json'
if (-not (Test-Path -LiteralPath $scoring)) { Write-Host "$scoring is missing; this image needs a rebuild." -ForegroundColor Red; exit 1 }
if (Test-Path -LiteralPath $cfgFile) { Write-Host "$cfgFile already exists; nothing to repair." -ForegroundColor Yellow; exit 0 }

$isDC = (Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4
$hasWeb = Test-Path -LiteralPath "$env:SystemRoot\System32\inetsrv\appcmd.exe"
$role = 'Standalone'
if ($isDC -and $hasWeb) { $role = 'Combined' } elseif ($isDC) { $role = 'DomainController' }
$imageName = 'Windows Server 2022 - Web/File Server'
if ($role -eq 'Combined') { $imageName = 'Windows Server 2022 - Domain Controller and Web Server' } elseif ($role -eq 'DomainController') { $imageName = 'Windows Server 2022 - Domain Controller' }

$authorized = @('rmorgan', 'jlee', 'apatel', 'tnguyen', 'kmiller', 'gwhite', 'ldavis', 'bwalker', 'mchen', 'hthompson')
$domainDN = $null
$domainSid = $null
$rogue = ''
if ($isDC) {
    $authorized += @('svc_sql', 'svc_web')
    Import-Module ActiveDirectory
    $d = Get-ADDomain
    $domainDN = $d.DistinguishedName
    $domainSid = $d.DomainSID.Value
    try { $rogue = (Get-GPO -Name 'Workstation Updates' -ErrorAction Stop).Id.ToString() } catch { }
    $ld = (Get-ADUser -Identity 'ldavis' -Properties PasswordLastSet).PasswordLastSet
} else {
    $ld = (Get-LocalUser -Name 'ldavis').PasswordLastSet
}
$ticks = ''
if ($ld) { $ticks = [string]$ld.ToUniversalTime().Ticks }

# Forensics: the questions on the desktop, matched to their answers by what they ask.
$salt = [guid]::NewGuid().ToString('N')
function Get-AnswerHash {
    param([string]$Answer)
    $b = [Text.Encoding]::UTF8.GetBytes($salt + $Answer.Trim().ToUpperInvariant())
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) } finally { $sha.Dispose() }
}
$forensics = @()
foreach ($f in @(Get-ChildItem -LiteralPath 'C:\Users\Public\Desktop' -Filter 'Forensics Question *.txt' -ErrorAction SilentlyContinue)) {
    $text = [IO.File]::ReadAllText($f.FullName)
    $n = [int]([regex]::Match($f.BaseName, '\d+').Value)
    $answers = @()
    if ($text -match 'memo\.txt') { $answers = @('MARIGOLD') }
    elseif ($text -match 'Handbook\\note\.txt') { $answers = @('7341') }
    elseif ($text -match 'scheduled task') { $answers = @('198.51.100.73') }
    elseif ($text -match 'Group Policy object') { $answers = @('Workstation Updates') }
    elseif ($text -match 'SHA-256') { $answers = @((Get-FileHash -LiteralPath 'C:\Tools\john-1.9.0-jumbo\run\john.exe' -Algorithm SHA256).Hash) }
    elseif ($text -match 'owns the web shell') { $answers = @('dreed', 'COBALTRIDGE\dreed') }
    elseif ($text -match 'downloaded a password cracker') { $answers = @('http://files.cobalt-mirror.example/tools/john-1.9.0-jumbo-win64.zip', 'files.cobalt-mirror.example/tools/john-1.9.0-jumbo-win64.zip') }
    elseif ($text -match 'scrambled note') { $answers = @('GRANITE42') }
    if (-not $answers.Count) { Write-Host "  [skipped] $($f.Name): question not recognized" -ForegroundColor Yellow; continue }
    $q = New-Object System.Collections.Specialized.OrderedDictionary
    $q['N'] = $n
    $q['File'] = $f.FullName
    $q['Hashes'] = @($answers | ForEach-Object { Get-AnswerHash $_ })
    $forensics += $q
    Write-Host "  [ok]      Forensics Question $n" -ForegroundColor Green
}
$forensics = @($forensics | Sort-Object { $_['N'] })

# Every scored issue the engine knows; the start-of-image check below drops what is not on this image.
$ids = @([regex]::Matches([IO.File]::ReadAllText($scoring), "@\{ Id = '([a-z0-9-]+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notlike 'pen-*' } | Select-Object -Unique)

function Save-Config {
    param([string[]]$Planted)
    $c = New-Object System.Collections.Specialized.OrderedDictionary
    $c['Role'] = $role
    $c['ImageName'] = $imageName
    $c['Domain'] = 'cobaltridge.local'
    $c['DomainDN'] = $domainDN
    $c['DomainSid'] = $domainSid
    $c['MainUser'] = 'rmorgan'
    $c['AuthorizedUsers'] = @($authorized)
    $c['Planted'] = @($Planted)
    $c['Forensics'] = @($forensics)
    $c['Salt'] = $salt
    $c['LdavisPwdTicks'] = $ticks
    $c['RogueGpo'] = $rogue
    $c['SetupTime'] = (Get-Date).ToUniversalTime().ToString('o')
    $c | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfgFile -Encoding UTF8
}
Save-Config $ids

# Start-of-image check: anything already fixed (or not checkable) is dropped, so the image starts at zero.
$base = Join-Path $Root 'baseline.json'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $scoring -Json $base -Quiet
if (Test-Path -LiteralPath $base) {
    $b = Get-Content -LiteralPath $base -Raw | ConvertFrom-Json
    $drop = @(@($b.Found) + @(@($b.Errors) | ForEach-Object { ($_ -split ':')[0] }))
    foreach ($p in @($b.Penalties)) { Write-Host "  [warning] penalty at the start: $p" -ForegroundColor Yellow }
    $ids = @($ids | Where-Object { $drop -notcontains $_ })
    Save-Config $ids
    Remove-Item -LiteralPath $base -Force
}
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $scoring
Write-Host "Repaired: $($ids.Count) scored issues and $($forensics.Count) forensics questions. Open the Scoring Report on the desktop." -ForegroundColor Green
# This file holds the forensics answers: do not leave it on the image.
if ($PSCommandPath) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue }
