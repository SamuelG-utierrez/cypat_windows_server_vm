<#
    SPOILER: plants scored issues and holds forensics answers. Run it, don't read it.

    Adds issues that need the toolkit's other tools, not only harden.ps1:
      updates.ps1    outdated 7-Zip, PuTTY and Notepad++, and Windows without its updates
      reports.ps1    a rogue root certificate, a persistent network route, a service recovery
                     action that runs a program, and an Active Setup entry
      forensics.ps1  four more forensics questions (strings in a file, a zip listing,
                     logon history, certificates)

    setup.ps1 runs this during a build. On an image built before it existed: copy this file and
    the new scoring.ps1 into the VM (the same folder), run this in Windows PowerShell opened as
    Administrator, then take a new snapshot. It needs internet access for the old installers;
    anything it cannot plant is left out of the score.
        powershell -ExecutionPolicy Bypass -File .\extras.ps1
#>
param([switch]$FromSetup)

$ErrorActionPreference = 'Continue'
$Root = 'C:\CyberPatriot'
$cfgFile = Join-Path $Root 'config.json'
if (-not (Test-Path -LiteralPath $cfgFile)) { Write-Host "$cfgFile is missing: build the practice image first." -ForegroundColor Red; exit 1 }
$cfg = Get-Content -LiteralPath $cfgFile -Raw | ConvertFrom-Json
$IsDC = $cfg.Role -in 'DomainController', 'Combined'
$ids = @('sw-7zip-update', 'sw-putty-update', 'sw-npp-update', 'upd-windows-cu', 'cert-rogue-ca', 'net-route', 'svc-recovery', 'bd-activesetup')
if (@($cfg.Planted | Where-Object { $ids -contains $_ }).Count -or (Test-Path -LiteralPath 'C:\ProgramData\SysCache\cache.dat')) {
    Write-Host 'The extra issues are already on this image.' -ForegroundColor Yellow; exit 0
}

# Standalone: bring in the newer scoring engine that knows these checks.
if (-not $FromSetup) {
    $newScoring = Join-Path $PSScriptRoot 'scoring.ps1'
    if (-not (Test-Path -LiteralPath $newScoring)) { Write-Host 'Put the new scoring.ps1 next to this file first (it scores the new issues).' -ForegroundColor Red; exit 1 }
    Copy-Item -LiteralPath $newScoring -Destination (Join-Path $Root 'scoring.ps1') -Force
}

$new = New-Object System.Collections.Generic.List[string]
function Plant {
    param([string]$Id, [string]$What, [scriptblock]$Do)
    try {
        & $Do | Out-Null
        $new.Add($Id)
        Write-Host "  [ok]      $What" -ForegroundColor Green
    } catch { Write-Host "  [skipped] $What : $($_.Exception.Message)" -ForegroundColor Yellow }
}

$tmp = Join-Path $env:TEMP 'cp-extras'
[void][IO.Directory]::CreateDirectory($tmp)
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Get-Installer {
    param([string]$Url, [string]$File)
    $p = Join-Path $tmp $File
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $Url -OutFile $p -UseBasicParsing -TimeoutSec 600 -ErrorAction Stop
    return $p
}
function Invoke-Installer {
    param([string]$File, [string]$Arguments)
    $x = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru -ErrorAction Stop
    if ($x.ExitCode -notin 0, 3010) { throw "installer exited with $($x.ExitCode)" }
}

Write-Host ''
Write-Host '== Outdated programs (updates.ps1)' -ForegroundColor Cyan
Plant 'sw-7zip-update' '7-Zip 19.00' {
    $f = Get-Installer 'https://www.7-zip.org/a/7z1900-x64.msi' '7z1900-x64.msi'
    Invoke-Installer 'msiexec.exe' "/i `"$f`" /qn /norestart"
}
Plant 'sw-putty-update' 'PuTTY 0.76' {
    $f = Get-Installer 'https://the.earth.li/~sgtatham/putty/0.76/w64/putty-64bit-0.76-installer.msi' 'putty-0.76.msi'
    Invoke-Installer 'msiexec.exe' "/i `"$f`" /qn /norestart"
}
Plant 'sw-npp-update' 'Notepad++ 8.1.9.3' {
    $f = Get-Installer 'https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.1.9.3/npp.8.1.9.3.Installer.x64.exe' 'npp-8.1.9.3.exe'
    Invoke-Installer $f '/S'
}
# Windows itself: the evaluation ISO is from 2021; any 2024 or later cumulative update fixes it.
Plant 'upd-windows-cu' 'Windows without its cumulative updates' {
    $ubr = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name UBR).UBR
    if ($ubr -ge 2700) { throw "already updated (build 20348.$ubr)" }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
Write-Host '== Things only the reports point out (reports.ps1)' -ForegroundColor Cyan
$caName = 'Cobalt Ridge Inspection CA'
Plant 'cert-rogue-ca' "root certificate '$caName'" {
    $ca = @{ Subject = "CN=$caName, O=Cobalt Ridge Logistics"; KeyUsage = 'CertSign', 'CRLSign', 'DigitalSignature'; CertStoreLocation = 'Cert:\LocalMachine\My'; NotAfter = (Get-Date).AddYears(5); ErrorAction = 'Stop' }
    try { $c = New-SelfSignedCertificate @ca -TextExtension @('2.5.29.19={critical}{text}ca=1') }
    catch { $c = New-SelfSignedCertificate @ca }   # trusted as a root either way
    $cer = Join-Path $env:TEMP 'cp-ca.cer'
    Export-Certificate -Cert $c -FilePath $cer -Type CERT -ErrorAction Stop | Out-Null
    Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\Root' -ErrorAction Stop | Out-Null
    Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($c.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $cer -Force -ErrorAction SilentlyContinue
}
Plant 'net-route' 'persistent route for 203.0.113.0/24' {
    $gw = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric)[0].NextHop
    if (-not $gw -or $gw -eq '0.0.0.0') { throw 'no default gateway' }
    $out = & route.exe -p add 203.0.113.0 mask 255.255.255.0 $gw 2>&1
    if ($LASTEXITCODE) { throw "route: $out" }
}
Plant 'svc-recovery' 'BITS runs a program when it fails' {
    $out = & sc.exe failure BITS reset= 86400 actions= run/60000/run/60000/run/60000 command= C:\Users\Public\Libraries\OneDriveSetup.exe 2>&1
    if ($LASTEXITCODE) { throw "sc: $out" }
}
Plant 'bd-activesetup' 'Active Setup entry that runs a program at every new sign-in' {
    $k = 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\{6B1D8A2F-3C1E-4B7A-9D3E-2F5A8C1B7E40}'
    New-Item -Path $k -Force -ErrorAction Stop | Out-Null
    Set-ItemProperty -Path $k -Name '(default)' -Value 'Microsoft Office Sync Helper'
    Set-ItemProperty -Path $k -Name 'StubPath' -Value '"C:\Users\Public\Libraries\AcroSync.exe" /setup'
    Set-ItemProperty -Path $k -Name 'Version' -Value '1,0,0,0'
    New-ItemProperty -Path $k -Name 'IsInstalled' -Value 1 -PropertyType DWord -Force | Out-Null
}

Write-Host ''
Write-Host '== Forensics questions (forensics.ps1)' -ForegroundColor Cyan
$salt = "$($cfg.Salt)"
function Get-AnswerHash {
    param([string]$Answer)
    $b = [Text.Encoding]::UTF8.GetBytes($salt + $Answer.Trim().ToUpperInvariant())
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) } finally { $sha.Dispose() }
}
$forensics = New-Object System.Collections.Generic.List[object]
foreach ($q in @($cfg.Forensics)) { $forensics.Add($q) }
$oldQuestions = $forensics.Count
$desk = 'C:\Users\Public\Desktop'
function Add-Question {
    param([string]$Question, [string]$Examples, [string[]]$Answers)
    $n = 1
    foreach ($q in $forensics) { if ([int]$q.N -ge $n) { $n = [int]$q.N + 1 } }
    $file = Join-Path $desk "Forensics Question $n.txt"
    Set-Content -LiteralPath $file -Value @("Forensics Question $n", '', $Question, '', 'EXAMPLES:', $Examples, '', 'ANSWER: <Type Answer Here>')
    & icacls.exe $file /grant '*S-1-5-11:M' | Out-Null
    $q = New-Object System.Collections.Specialized.OrderedDictionary
    $q['N'] = $n
    $q['File'] = $file
    $q['Hashes'] = @($Answers | ForEach-Object { Get-AnswerHash $_ })
    $forensics.Add($q)
    Write-Host "  [ok]      Forensics Question $n" -ForegroundColor Green
}
try {
    # A "cache" file that is really a beacon: random bytes with its call-home address inside.
    [void][IO.Directory]::CreateDirectory('C:\ProgramData\SysCache')
    $bytes = New-Object byte[] 65536
    (New-Object System.Random 4127).NextBytes($bytes)
    $bytes[0] = 0x4D; $bytes[1] = 0x5A
    $s = [Text.Encoding]::ASCII.GetBytes('cfg;beacon=cdn-sync.cobaltupdate.example:8443;interval=300;jitter=20')
    [Array]::Copy($s, 0, $bytes, 30011, $s.Length)
    [IO.File]::WriteAllBytes('C:\ProgramData\SysCache\cache.dat', $bytes)
    Add-Question 'The file C:\ProgramData\SysCache\cache.dat is not really a cache. Something inside it says where it connects to. What host and port? Answer as host:port.' 'example.com:80' @('cdn-sync.cobaltupdate.example:8443')
} catch { Write-Host "  [skipped] question about cache.dat: $($_.Exception.Message)" -ForegroundColor Yellow }
try {
    $zipDir = Join-Path $env:TEMP 'cp-forms'
    [void][IO.Directory]::CreateDirectory($zipDir)
    Set-Content -LiteralPath (Join-Path $zipDir 'form_timeoff.txt') -Value 'Time off request form (2019 version).'
    Set-Content -LiteralPath (Join-Path $zipDir 'form_expense.txt') -Value 'Expense report form (2019 version).'
    Set-Content -LiteralPath (Join-Path $zipDir 'vpn_keys_q3.txt') -Value 'vpn-gw01 preshared key: 8f3c-22aa-91be-0d4e'
    [void][IO.Directory]::CreateDirectory('C:\Shares\Public\Handbook')
    Compress-Archive -Path (Join-Path $zipDir '*') -DestinationPath 'C:\Shares\Public\Handbook\old_forms.zip' -Force -ErrorAction Stop
    Remove-Item -LiteralPath $zipDir -Recurse -Force
    Add-Question 'The Public share has an old archive, Handbook\old_forms.zip. One file inside it holds VPN keys and should never have been shared. What is that file''s name?' 'notes.txt' @('vpn_keys_q3.txt')
} catch { Write-Host "  [skipped] question about old_forms.zip: $($_.Exception.Message)" -ForegroundColor Yellow }
try {
    # Failed sign-ins against an administrator, recorded with logon auditing on just for this.
    $logon = '{0CCE9215-69AE-11D9-BED3-505054503030}'
    $before = "$(& auditpol.exe /get /subcategory:$logon /r)"
    & auditpol.exe /set /subcategory:$logon /failure:enable | Out-Null
    $who = "$env:COMPUTERNAME\apatel"
    if ($IsDC) { $who = "apatel@$($cfg.Domain)" }
    $bad = New-Object System.Management.Automation.PSCredential($who, (ConvertTo-SecureString 'Wrong-Guess-2019!' -AsPlainText -Force))
    foreach ($i in 1..6) { try { Start-Process -FilePath 'cmd.exe' -ArgumentList '/c exit' -Credential $bad -WindowStyle Hidden -ErrorAction Stop } catch { } }
    if ($before -notmatch 'Failure') { & auditpol.exe /set /subcategory:$logon /failure:disable | Out-Null }
    Start-Sleep -Seconds 2
    $seen = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625; StartTime = (Get-Date).AddMinutes(-5) } -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'apatel' }).Count
    if (-not $seen) { throw 'no failed sign-ins were recorded' }
    $answers = @('apatel')
    if ($IsDC) { $answers += @('COBALTRIDGE\apatel', "apatel@$($cfg.Domain)") } else { $answers += "$env:COMPUTERNAME\apatel" }
    Add-Question 'Someone kept trying to sign in to this server with a wrong password. Which user account were they trying to get into?' 'jsmith' $answers
} catch { Write-Host "  [skipped] question about failed sign-ins: $($_.Exception.Message)" -ForegroundColor Yellow }
if ($new.Contains('cert-rogue-ca')) {
    Add-Question 'This server now trusts a root certificate authority that the company never set up. What is the name (CN) of that certificate authority?' 'Contoso Root CA' @($caName, "CN=$caName")
}

# Save: the new issues and questions go into config.json next to the old ones.
$cfg.Planted = @(@($cfg.Planted) + @($new))
$cfg.Forensics = @($forensics)
$cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfgFile -Encoding UTF8

if (-not $FromSetup) {
    # Start-of-image check for the new issues only: anything already fixed here is dropped.
    $base = Join-Path $Root 'baseline-extras.json'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scoring.ps1') -Json $base -Quiet
    if (Test-Path -LiteralPath $base) {
        $b = Get-Content -LiteralPath $base -Raw | ConvertFrom-Json
        $drop = @(@($b.Found) + @(@($b.Errors) | ForEach-Object { ($_ -split ':')[0] }) | Where-Object { $new -contains $_ })
        foreach ($d in $drop) { Write-Host "  [dropped] $d (already fixed or not checkable here)" -ForegroundColor Yellow }
        $cfg = Get-Content -LiteralPath $cfgFile -Raw | ConvertFrom-Json
        $cfg.Planted = @($cfg.Planted | Where-Object { $drop -notcontains $_ })
        $cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfgFile -Encoding UTF8
        Remove-Item -LiteralPath $base -Force
    }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scoring.ps1')
    $kept = @((Get-Content -LiteralPath $cfgFile -Raw | ConvertFrom-Json).Planted | Where-Object { $new -contains $_ }).Count
    Write-Host "Added $kept scored issues and $($forensics.Count - $oldQuestions) forensics questions. Take a new snapshot now." -ForegroundColor Green
    # This file holds forensics answers: do not leave it on the image.
    if ($PSCommandPath) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue }
}
