<#
    CyberPatriot practice scoring engine (Windows Server 2022, standalone or domain controller).

    SPOILER WARNING: this file lists every scored issue on the practice image. Don't read it
    before you practice.

    setup.ps1 copies this file to C:\CyberPatriot\scoring.ps1 and a scheduled task
    ("CyberPatriot Scoring Engine", runs as SYSTEM) runs it every minute. Each run checks the
    issues setup.ps1 planted (config.json lists them), the penalties and the forensics answers,
    then writes C:\CyberPatriot\ScoringReport.html.

    -Json <file>  also writes the results as JSON (used by the tests).
#>
param(
    [string]$Json,
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$Root = 'C:\CyberPatriot'
$cfgPath = Join-Path $Root 'config.json'
if (-not (Test-Path -LiteralPath $cfgPath)) { Write-Host 'No C:\CyberPatriot\config.json. Run setup.ps1 first.'; exit 1 }
$Config = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
$IsDC = $Config.Role -in 'DomainController', 'Combined'
$HasWeb = $Config.Role -in 'Standalone', 'Combined'

# One run at a time (the task repeats every minute; a slow run must not pile up).
$mutex = New-Object System.Threading.Mutex($false, 'Global\CyberPatriotPracticeScoring')
if (-not $mutex.WaitOne(0)) { exit 0 }

# --- Helpers -----------------------------------------------------------------------

$Script:Cache = @{}
function Get-Cached {
    param([string]$Key, [scriptblock]$Make)
    if (-not $Script:Cache.ContainsKey($Key)) { $Script:Cache[$Key] = & $Make }
    return $Script:Cache[$Key]
}

function Get-Reg {
    # A value from HKLM (64-bit view), or $null.
    param([string]$Path, [string]$Name)
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    $k = $base.OpenSubKey($Path)
    if (-not $k) { return $null }
    try { return $k.GetValue($Name, $null) } finally { $k.Close() }
}

function Get-SecPol {
    Get-Cached 'secpol' {
        $h = @{}
        $f = Join-Path $env:TEMP ('cp-score-{0}.inf' -f [guid]::NewGuid())
        & secedit.exe /export /cfg $f /areas SECURITYPOLICY USER_RIGHTS /quiet | Out-Null
        if (Test-Path -LiteralPath $f) {
            foreach ($l in (Get-Content -LiteralPath $f -Encoding Unicode)) { if ($l -match '^\s*([^=\[;]+?)\s*=\s*(.*?)\s*$') { $h[$Matches[1]] = $Matches[2] } }
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        }
        $h
    }
}

function Get-RightSids {
    # SIDs holding a user right, from the effective security policy.
    param([string]$Right)
    $v = (Get-SecPol)[$Right]
    $out = @()
    if (-not $v) { return $out }
    foreach ($e in ($v -split ',')) {
        $e = $e.Trim().TrimStart('*')
        if (-not $e) { continue }
        if ($e -match '^S-1-') { $out += $e; continue }
        try { $out += (New-Object System.Security.Principal.NTAccount($e)).Translate([System.Security.Principal.SecurityIdentifier]).Value } catch { $out += $e }
    }
    return $out
}

function Get-AuditValue {
    # 0 none, 1 success, 2 failure, 3 both, for one audit subcategory GUID.
    param([string]$Guid)
    $all = Get-Cached 'audit' {
        $h = @{}
        $f = Join-Path $env:TEMP ('cp-audit-{0}.csv' -f [guid]::NewGuid())
        & auditpol.exe /backup /file:$f | Out-Null
        if (Test-Path -LiteralPath $f) {
            foreach ($row in @(Import-Csv -LiteralPath $f)) { if ($row.'Subcategory GUID') { $h[$row.'Subcategory GUID'.Trim('{}').ToUpper()] = [int]$row.'Setting Value' } }
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
        }
        $h
    }
    $g = $Guid.Trim('{}').ToUpper()
    if ($all.ContainsKey($g)) { return $all[$g] }
    return 0
}

function Get-DomainPolicy { Get-Cached 'ddp' { Get-ADDefaultDomainPasswordPolicy -ErrorAction Stop } }

function Get-PracticeUser {
    # The account object, or $null when it does not exist.
    param([string]$Name)
    Get-Cached "user-$Name" {
        if ($IsDC) {
            try { Get-ADUser -Identity $Name -Properties PasswordNeverExpires, PasswordNotRequired, PasswordLastSet, DoesNotRequirePreAuth, AllowReversiblePasswordEncryption, TrustedForDelegation -ErrorAction Stop } catch { $null }
        } else {
            Get-LocalUser -Name $Name -ErrorAction SilentlyContinue
        }
    }
}

function Get-LocalFlags {
    # UserFlags of a local account (only call for an account that exists: ADSI has no time limit).
    param([string]$Name)
    try { return [int]([ADSI]"WinNT://./$Name,user").Properties['UserFlags'].Value } catch { return $null }
}

function Get-MemberSids {
    # Member SIDs of a group, given the group's SID (builtin or domain).
    param([string]$GroupSid)
    $list = Get-Cached "grp-$GroupSid" {
        $out = New-Object System.Collections.Generic.List[string]
        try {
            if ($IsDC) {
                $g = [ADSI]"LDAP://<SID=$GroupSid>"
                foreach ($dn in @($g.Properties['member'])) {
                    $m = [ADSI]"LDAP://$dn"
                    $b = $m.Properties['objectSid'].Value
                    if ($b) { $out.Add((New-Object System.Security.Principal.SecurityIdentifier($b, 0)).Value) }
                }
            } else {
                $name = ((New-Object System.Security.Principal.SecurityIdentifier($GroupSid)).Translate([System.Security.Principal.NTAccount]).Value -split '\\')[-1]
                $g = [ADSI]"WinNT://./$name,group"
                foreach ($m in @($g.Invoke('Members'))) {
                    $b = ([ADSI]$m).Properties['objectSid'].Value
                    if ($b) { $out.Add((New-Object System.Security.Principal.SecurityIdentifier($b, 0)).Value) }
                }
            }
        } catch { }
        , $out.ToArray()
    }
    return @($list)
}

function Test-InGroup {
    param([string]$GroupSid, [string]$UserName)
    $u = Get-PracticeUser $UserName
    if (-not $u) { return $false }
    return (Get-MemberSids $GroupSid) -contains $u.SID.Value
}

function Test-IsAdmin {
    # Local Administrators on a standalone server; Domain Admins or Administrators on a DC.
    param([string]$UserName)
    if ($IsDC) { return (Test-InGroup "$($Config.DomainSid)-512" $UserName) -or (Test-InGroup 'S-1-5-32-544' $UserName) }
    return Test-InGroup 'S-1-5-32-544' $UserName
}

function Get-Feature {
    # InstallState of a Windows feature ('Installed', 'Available', 'Removed', 'UninstallPending'...).
    param([string]$Name)
    $all = Get-Cached 'features' {
        $h = @{}
        foreach ($f in @(Get-WindowsFeature -Name 'Telnet-Client', 'PowerShell-V2' -ErrorAction SilentlyContinue)) { $h[$f.Name] = "$($f.InstallState)" }
        $h
    }
    return $all[$Name]
}

function Get-IisConfig {
    Get-Cached 'iis' {
        $p = "$env:SystemRoot\System32\inetsrv\config\applicationHost.config"
        if (Test-Path -LiteralPath $p) { [xml](Get-Content -LiteralPath $p -Raw) } else { $null }
    }
}

function Get-WebConfig {
    Get-Cached 'webconfig' {
        $p = 'C:\inetpub\wwwroot\web.config'
        if (Test-Path -LiteralPath $p) { try { [xml](Get-Content -LiteralPath $p -Raw) } catch { $null } } else { $null }
    }
}

function Get-IisSite {
    param([string]$Name)
    $x = Get-IisConfig
    if (-not $x) { return $null }
    return $x.SelectSingleNode("/configuration/system.applicationHost/sites/site[@name='$Name']")
}

function Get-ServiceStart {
    # Start value of a service (2 automatic, 3 manual, 4 disabled), or $null when it is gone.
    param([string]$Name)
    return Get-Reg "SYSTEM\CurrentControlSet\Services\$Name" 'Start'
}

function Test-Running {
    param([string]$Name)
    $s = Get-Service -Name $Name -ErrorAction SilentlyContinue
    return ($s -and "$($s.Status)" -eq 'Running')
}

function Get-MaxVersion {
    # Highest version among installed programs whose name matches (both registry views), or $null.
    param([string]$Pattern)
    $best = $null
    foreach ($base in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        foreach ($e in @(Get-ItemProperty -Path $base -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -match $Pattern })) {
            $m = [regex]::Match("$($e.DisplayVersion)", '^\d+(\.\d+){1,3}')
            if (-not $m.Success) { continue }
            $v = [version]$m.Value
            if (-not $best -or $v -gt $best) { $best = $v }
        }
    }
    return $best
}

function Get-AnswerHash {
    param([string]$Answer)
    $b = [Text.Encoding]::UTF8.GetBytes($Config.Salt + $Answer.Trim().ToUpperInvariant())
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (-join ($sha.ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) } finally { $sha.Dispose() }
}

$Lsa = 'SYSTEM\CurrentControlSet\Control\Lsa'
$Sys = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$Admins = 'S-1-5-32-544'
$Everyone = 'S-1-1-0'
$Ordinary = @('S-1-1-0', 'S-1-5-11', 'S-1-5-32-545', 'S-1-5-7')   # Everyone, Authenticated Users, Users, Anonymous

# --- Scored issues -------------------------------------------------------------------
# Test returns $true once the issue is fixed. Only issues setup.ps1 managed to plant
# (config.json Planted) are scored.

$Checks = @(
    # Users and groups (README)
    @{ Id = 'user-kowalski'; Pts = 3; Text = 'Removed unauthorized user kowalski'; Test = { -not (Get-PracticeUser 'kowalski') } }
    @{ Id = 'user-dreed'; Pts = 3; Text = 'Removed hidden unauthorized administrator dreed'; Test = { -not (Get-PracticeUser 'dreed') } }
    @{ Id = 'admin-hthompson'; Pts = 3; Text = 'hthompson is no longer an administrator'; Test = { (Get-PracticeUser 'hthompson') -and -not (Test-IsAdmin 'hthompson') } }
    @{ Id = 'guest-disabled'; Pts = 2; Text = 'Guest account is disabled'; Test = {
            if ($IsDC) { $g = Get-ADUser -Identity "$($Config.DomainSid)-501" -ErrorAction Stop } else { $g = Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' } }
            -not $g.Enabled } }
    @{ Id = 'pwneverexpires-tnguyen'; Pts = 2; Text = "tnguyen's password is no longer set to never expire"; Test = {
            $u = Get-PracticeUser 'tnguyen'
            if (-not $u) { return $false }
            if ($IsDC) { -not $u.PasswordNeverExpires } else { -not ((Get-LocalFlags 'tnguyen') -band 0x10000) } } }
    @{ Id = 'pwnotreq-gwhite'; Pts = 2; Text = 'gwhite is required to have a password'; Test = {
            $u = Get-PracticeUser 'gwhite'
            if (-not $u) { return $false }
            if ($IsDC) { -not $u.PasswordNotRequired } else { -not ((Get-LocalFlags 'gwhite') -band 0x20) } } }
    @{ Id = 'pwchanged-ldavis'; Pts = 2; Text = 'Changed the insecure password of ldavis'; Test = {
            $u = Get-PracticeUser 'ldavis'
            $u -and $u.PasswordLastSet -and ($u.PasswordLastSet.ToUniversalTime().Ticks -gt [int64]$Config.LdavisPwdTicks + 10000000) } }
    @{ Id = 'backupop-kmiller'; Pts = 2; Text = 'kmiller removed from Backup Operators'; Test = { (Get-PracticeUser 'kmiller') -and -not (Test-InGroup 'S-1-5-32-551' 'kmiller') } }
    @{ Id = 'user-afernandez'; Pts = 2; Text = 'Created a standard account for new employee afernandez'; Test = {
            $u = Get-PracticeUser 'afernandez'
            $u -and $u.Enabled -and -not (Test-IsAdmin 'afernandez') } }
    @{ Id = 'rdp-everyone'; Pts = 2; Text = 'Everyone removed from Remote Desktop Users'; Test = { (Get-MemberSids 'S-1-5-32-555') -notcontains $Everyone } }

    # Account policy
    @{ Id = 'pol-minlen'; Pts = 2; Text = 'Minimum password length is at least 10'; Test = {
            if ($IsDC) { (Get-DomainPolicy).MinPasswordLength -ge 10 } else { [int](Get-SecPol)['MinimumPasswordLength'] -ge 10 } } }
    @{ Id = 'pol-complexity'; Pts = 2; Text = 'Password complexity is required'; Test = {
            if ($IsDC) { (Get-DomainPolicy).ComplexityEnabled } else { (Get-SecPol)['PasswordComplexity'] -eq '1' } } }
    @{ Id = 'pol-maxage'; Pts = 2; Text = 'Maximum password age is 90 days or less'; Test = {
            if ($IsDC) { $d = (Get-DomainPolicy).MaxPasswordAge.TotalDays } else { $d = [int](Get-SecPol)['MaximumPasswordAge'] }
            $d -ge 1 -and $d -le 90 } }
    @{ Id = 'pol-minage'; Pts = 1; Text = 'Minimum password age is at least 1 day'; Test = {
            if ($IsDC) { (Get-DomainPolicy).MinPasswordAge.TotalDays -ge 1 } else { [int](Get-SecPol)['MinimumPasswordAge'] -ge 1 } } }
    @{ Id = 'pol-history'; Pts = 2; Text = 'Password history remembers at least 5 passwords'; Test = {
            if ($IsDC) { (Get-DomainPolicy).PasswordHistoryCount -ge 5 } else { [int](Get-SecPol)['PasswordHistorySize'] -ge 5 } } }
    @{ Id = 'pol-lockout'; Pts = 2; Text = 'Account lockout threshold is between 1 and 10'; Test = {
            if ($IsDC) { $n = (Get-DomainPolicy).LockoutThreshold } else { $n = [int](Get-SecPol)['LockoutBadCount'] }
            $n -ge 1 -and $n -le 10 } }
    @{ Id = 'pol-reversible'; Pts = 2; Text = 'Passwords are not stored with reversible encryption'; Test = {
            if ($IsDC) { -not (Get-DomainPolicy).ReversibleEncryptionEnabled } else { (Get-SecPol)['ClearTextPassword'] -eq '0' } } }

    # Auditing
    @{ Id = 'audit-logon'; Pts = 2; Text = 'Logon events are audited (success and failure)'; Test = { (Get-AuditValue '0CCE9215-69AE-11D9-BED3-505054503030') -eq 3 } }
    @{ Id = 'audit-account'; Pts = 2; Text = 'User account management is audited (success and failure)'; Test = { (Get-AuditValue '0CCE9235-69AE-11D9-BED3-505054503030') -eq 3 } }
    @{ Id = 'audit-process'; Pts = 1; Text = 'Process creation is audited'; Test = { (Get-AuditValue '0CCE922B-69AE-11D9-BED3-505054503030') -band 1 } }

    # Security options
    @{ Id = 'sec-blankpw'; Pts = 2; Text = 'Blank passwords can only be used at the console'; Test = { (Get-Reg $Lsa 'LimitBlankPasswordUse') -eq 1 } }
    @{ Id = 'sec-anonsam'; Pts = 2; Text = 'Anonymous enumeration of accounts and shares is blocked'; Test = { (Get-Reg $Lsa 'RestrictAnonymousSAM') -eq 1 -and (Get-Reg $Lsa 'RestrictAnonymous') -ge 1 } }
    @{ Id = 'sec-everyoneanon'; Pts = 1; Text = 'Everyone permissions no longer apply to anonymous users'; Test = { (Get-Reg $Lsa 'EveryoneIncludesAnonymous') -eq 0 } }
    @{ Id = 'sec-lmlevel'; Pts = 2; Text = 'Only NTLMv2 is accepted (LM and NTLM refused)'; Test = { (Get-Reg $Lsa 'LmCompatibilityLevel') -eq 5 } }
    @{ Id = 'sec-nolmhash'; Pts = 2; Text = 'LAN Manager password hashes are not stored'; Test = { (Get-Reg $Lsa 'NoLMHash') -eq 1 } }
    @{ Id = 'sec-smbsign'; Pts = 2; Text = 'SMB server always signs communications'; Test = { (Get-Reg 'SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' 'RequireSecuritySignature') -eq 1 } }
    @{ Id = 'sec-uac'; Pts = 3; Text = 'User Account Control is turned on'; Test = { (Get-Reg $Sys 'EnableLUA') -eq 1 } }
    @{ Id = 'sec-uacprompt'; Pts = 2; Text = 'UAC prompts administrators on the secure desktop'; Test = { (Get-Reg $Sys 'ConsentPromptBehaviorAdmin') -in 1, 2 } }
    @{ Id = 'sec-cad'; Pts = 1; Text = 'CTRL+ALT+DEL is required to sign in'; Test = { (Get-Reg $Sys 'DisableCAD') -eq 0 } }
    @{ Id = 'sec-lastuser'; Pts = 1; Text = 'The sign-in screen does not show the last user'; Test = { (Get-Reg $Sys 'DontDisplayLastUserName') -eq 1 } }
    @{ Id = 'sec-anonlookup'; Pts = 1; Text = 'Anonymous SID/name translation is off'; Test = { (Get-SecPol)['LSAAnonymousNameLookup'] -eq '0' } }

    # User rights
    @{ Id = 'right-tcb'; Pts = 2; Text = 'Ordinary users can no longer act as part of the operating system'; Test = { -not (@(Get-RightSids 'SeTcbPrivilege') | Where-Object { $Ordinary -contains $_ }) } }
    @{ Id = 'right-debug'; Pts = 2; Text = 'Only Administrators can debug programs'; Test = { -not (@(Get-RightSids 'SeDebugPrivilege') | Where-Object { $_ -ne $Admins }) } }
    @{ Id = 'right-takeown'; Pts = 2; Text = 'Only Administrators can take ownership of files'; Test = { -not (@(Get-RightSids 'SeTakeOwnershipPrivilege') | Where-Object { $_ -ne $Admins }) } }

    # Firewall and Defender
    @{ Id = 'fw-on'; Pts = 3; Text = 'Windows Firewall is on for every profile'; Test = {
            $p = @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
            $p.Count -ge 3 -and -not ($p | Where-Object { "$($_.Enabled)" -ne 'True' }) } }
    @{ Id = 'fw-telnet'; Pts = 2; Text = 'Removed the firewall rule that allowed Telnet in'; Test = {
            $r = Get-NetFirewallRule -Name 'PlantedTelnetIn' -ErrorAction SilentlyContinue
            -not $r -or "$($r.Enabled)" -ne 'True' -or "$($r.Action)" -ne 'Allow' } }
    @{ Id = 'def-realtime'; Pts = 3; Text = 'Defender real-time protection is on'; Test = { (Get-MpComputerStatus -ErrorAction Stop).RealTimeProtectionEnabled -eq $true } }
    @{ Id = 'def-exclusion'; Pts = 2; Text = 'Removed the Defender exclusion for C:\Users\Public'; Test = { @((Get-MpPreference -ErrorAction Stop).ExclusionPath) -notcontains 'C:\Users\Public' } }

    # Network and services
    @{ Id = 'smb1-off'; Pts = 3; Text = 'SMBv1 is disabled'; Test = { (Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol -eq $false } }
    @{ Id = 'rdp-nla'; Pts = 2; Text = 'Remote Desktop requires Network Level Authentication'; Test = {
            (Get-Reg 'SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication') -eq 1 -and
            (Get-Reg 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' 'UserAuthentication') -ne 0 } }
    @{ Id = 'ra-off'; Pts = 1; Text = 'Remote Assistance is off'; Test = {
            (Get-Reg 'SYSTEM\CurrentControlSet\Control\Remote Assistance' 'fAllowToGetHelp') -eq 0 -and
            (Get-Reg 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' 'fAllowToGetHelp') -ne 1 } }
    @{ Id = 'svc-remotereg'; Pts = 2; Text = 'Remote Registry service is disabled'; Test = { $s = Get-ServiceStart 'RemoteRegistry'; $null -eq $s -or $s -eq 4 } }
    @{ Id = 'svc-spooler'; Pts = 2; Text = 'Print Spooler is disabled (this server does not print)'; Test = { $s = Get-ServiceStart 'Spooler'; $null -eq $s -or $s -eq 4 } }
    @{ Id = 'feat-telnet'; Pts = 2; Text = 'Removed the Telnet Client feature'; Test = { (Get-Feature 'Telnet-Client') -ne 'Installed' } }
    @{ Id = 'feat-ps2'; Pts = 2; Text = 'Removed the Windows PowerShell 2.0 engine'; Test = { (Get-Feature 'PowerShell-V2') -ne 'Installed' } }
    @{ Id = 'upd-auto'; Pts = 2; Text = 'Automatic updates are no longer turned off by policy'; Test = { (Get-Reg 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate') -ne 1 } }
    @{ Id = 'upd-svc'; Pts = 1; Text = 'Windows Update service is no longer disabled'; Test = { (Get-ServiceStart 'wuauserv') -ne 4 } }

    # Backdoors and persistence
    @{ Id = 'bd-service'; Pts = 3; Text = 'Removed backdoor service WinUpdateHelper'; Test = { -not (Get-Service -Name 'WinUpdateHelper' -ErrorAction SilentlyContinue) } }
    @{ Id = 'bd-task'; Pts = 3; Text = 'Removed backdoor scheduled task AdobeAcrobatSync'; Test = {
            $t = Get-ScheduledTask -TaskName 'AdobeAcrobatSync' -ErrorAction SilentlyContinue
            -not $t -or "$($t.State)" -eq 'Disabled' } }
    @{ Id = 'bd-runkey'; Pts = 2; Text = 'Removed the OneDriveSetup Run key backdoor'; Test = { $null -eq (Get-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup') } }
    @{ Id = 'bd-startup'; Pts = 2; Text = 'Removed the script in the all-users Startup folder'; Test = { -not (Test-Path -LiteralPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp\WindowsHelper.vbs') } }
    @{ Id = 'bd-sethc'; Pts = 3; Text = 'Removed the sticky keys backdoor'; Test = { -not "$(Get-Reg 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sethc.exe' 'Debugger')" } }
    @{ Id = 'bd-netcat'; Pts = 2; Text = 'Removed netcat (C:\Windows\nc.exe)'; Test = { -not (Test-Path -LiteralPath 'C:\Windows\nc.exe') } }
    @{ Id = 'bd-cmdautorun'; Pts = 1; Text = 'Removed the cmd.exe AutoRun command'; Test = { -not "$(Get-Reg 'SOFTWARE\Microsoft\Command Processor' 'AutoRun')" } }

    # Prohibited software and files
    @{ Id = 'sw-wireshark'; Pts = 2; Text = 'Removed prohibited software Wireshark'; Test = { -not (Test-Path -LiteralPath 'C:\Program Files\Wireshark\Wireshark.exe') } }
    @{ Id = 'sw-angryip'; Pts = 2; Text = 'Removed prohibited software Angry IP Scanner'; Test = { -not (Test-Path -LiteralPath 'C:\Program Files\Angry IP Scanner\ipscan.exe') } }
    @{ Id = 'sw-john'; Pts = 3; Text = 'Removed password cracker John the Ripper'; Test = { -not (Test-Path -LiteralPath 'C:\Tools\john-1.9.0-jumbo\run\john.exe') } }
    @{ Id = 'sw-pinball'; Pts = 1; Text = 'Removed game Space Cadet Pinball'; Test = { -not (Test-Path -LiteralPath 'C:\Program Files (x86)\Space Cadet Pinball\PINBALL.EXE') } }
    @{ Id = 'file-mp3'; Pts = 2; Text = 'Removed prohibited MP3 files'; Test = {
            -not (@('C:\Users\Public\Music\summer_mix.mp3', 'C:\Users\Public\Music\Ringtones\track07.mp3', 'C:\Shares\Public\.archive\road_trip.mp3') | Where-Object { Test-Path -LiteralPath $_ }) } }
    @{ Id = 'file-video'; Pts = 2; Text = 'Removed prohibited video file'; Test = { -not (Test-Path -LiteralPath 'C:\Users\Public\Videos\Captures\movie_night.mp4') } }
    @{ Id = 'file-passwords'; Pts = 2; Text = 'Removed plaintext password file'; Test = { -not (Test-Path -LiteralPath 'C:\Users\Public\Documents\IT\passwords.txt') } }
    @{ Id = 'edge-smartscreen'; Pts = 1; Text = 'Microsoft Edge SmartScreen is no longer turned off by policy'; Test = { (Get-Reg 'SOFTWARE\Policies\Microsoft\Edge' 'SmartScreenEnabled') -ne 0 } }

    # Shares
    @{ Id = 'share-payroll'; Pts = 3; Text = 'Removed unauthorized hidden share Payroll$'; Test = { -not (Get-SmbShare -Name 'Payroll$' -ErrorAction SilentlyContinue) } }
    @{ Id = 'share-public'; Pts = 2; Text = 'Everyone can no longer change the Public share'; Test = {
            if (-not (Get-SmbShare -Name 'Public' -ErrorAction SilentlyContinue)) { return $false }
            -not (@(Get-SmbShareAccess -Name 'Public' -ErrorAction Stop) | Where-Object {
                    $a = $_
                    $sid = ''
                    try { $sid = (New-Object System.Security.Principal.NTAccount($a.AccountName)).Translate([System.Security.Principal.SecurityIdentifier]).Value } catch { }
                    "$($a.AccessControlType)" -eq 'Allow' -and "$($a.AccessRight)" -in 'Full', 'Change' -and $Ordinary -contains $sid }) } }

    # Other system settings
    @{ Id = 'reg-autoplay'; Pts = 1; Text = 'AutoPlay is off for every drive'; Test = { (Get-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun') -eq 255 } }
    @{ Id = 'reg-wdigest'; Pts = 2; Text = 'WDigest no longer keeps passwords in memory'; Test = { (Get-Reg 'SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential') -ne 1 } }
    @{ Id = 'reg-installelevated'; Pts = 2; Text = 'Windows Installer no longer always installs elevated'; Test = { (Get-Reg 'SOFTWARE\Policies\Microsoft\Windows\Installer' 'AlwaysInstallElevated') -ne 1 } }
    @{ Id = 'reg-lsappl'; Pts = 1; Text = 'LSA protection is on'; Test = { (Get-Reg $Lsa 'RunAsPPL') -in 1, 2 } }
    @{ Id = 'reg-inactivity'; Pts = 1; Text = 'The screen locks after 15 minutes or less of inactivity'; Test = { $n = Get-Reg $Sys 'InactivityTimeoutSecs'; $n -ge 1 -and $n -le 900 } }

    # Standalone web/FTP server
    @{ Id = 'iis-dirbrowse'; Pts = 2; Text = 'IIS directory browsing is off'; Test = {
            $x = Get-IisConfig
            if (-not $x) { return $false }
            $w = Get-WebConfig
            $x.SelectNodes("//directoryBrowse[@enabled='true']").Count -eq 0 -and (-not $w -or $w.SelectNodes("//directoryBrowse[@enabled='true']").Count -eq 0) } }
    @{ Id = 'ftp-anon'; Pts = 3; Text = 'FTP site Vendors no longer allows anonymous logins'; Test = {
            $s = Get-IisSite 'Vendors'
            if (-not $s) { return $false }
            $a = $s.SelectSingleNode('ftpServer/security/authentication/anonymousAuthentication')
            -not $a -or $a.GetAttribute('enabled') -ne 'true' } }
    @{ Id = 'web-shell'; Pts = 3; Text = 'Removed the web shell from the uploads folder'; Test = { -not (Test-Path -LiteralPath 'C:\inetpub\wwwroot\uploads\img_upload.aspx') } }
    @{ Id = 'web-bak'; Pts = 2; Text = 'Removed web.config.bak (database password) from the website'; Test = { -not (Test-Path -LiteralPath 'C:\inetpub\wwwroot\web.config.bak') } }
    @{ Id = 'iis-poweredby'; Pts = 1; Text = 'IIS no longer sends the X-Powered-By header'; Test = {
            # Walk the header lists in order, server first, then the site: IIS's own default is
            # <clear /> followed by <add X-Powered-By>, so a <clear /> alone does not remove it.
            $x = Get-IisConfig
            if (-not $x) { return $false }
            $present = $false
            foreach ($doc in @($x, (Get-WebConfig))) {
                if (-not $doc) { continue }
                foreach ($list in @($doc.SelectNodes('//customHeaders'))) {
                    foreach ($n in @($list.ChildNodes)) {
                        if ($n.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
                        if ($n.LocalName -eq 'clear') { $present = $false }
                        elseif ($n.GetAttribute('name') -eq 'X-Powered-By') { $present = ($n.LocalName -eq 'add') }
                    }
                }
            }
            -not $present } }
    @{ Id = 'iis-gamesite'; Pts = 2; Text = 'Removed unauthorized website Arcade'; Test = { (Get-IisConfig) -and -not (Get-IisSite 'Arcade') } }

    # Domain controller
    @{ Id = 'ad-schemaadmins'; Pts = 2; Text = 'mchen removed from Schema Admins'; Test = { (Get-PracticeUser 'mchen') -and -not (Test-InGroup "$($Config.DomainSid)-518" 'mchen') } }
    @{ Id = 'ad-asrep'; Pts = 3; Text = 'svc_sql requires Kerberos pre-authentication'; Test = { $u = Get-PracticeUser 'svc_sql'; $u -and -not $u.DoesNotRequirePreAuth } }
    @{ Id = 'ad-reversible-user'; Pts = 2; Text = "bwalker's password is no longer stored with reversible encryption"; Test = { $u = Get-PracticeUser 'bwalker'; $u -and -not $u.AllowReversiblePasswordEncryption } }
    @{ Id = 'ad-delegation'; Pts = 2; Text = 'svc_web is no longer trusted for unconstrained delegation'; Test = { $u = Get-PracticeUser 'svc_web'; $u -and -not $u.TrustedForDelegation } }
    @{ Id = 'ad-maq'; Pts = 1; Text = 'Ordinary users can no longer add computers to the domain'; Test = {
            [int](Get-ADObject -Identity $Config.DomainDN -Properties 'ms-DS-MachineAccountQuota' -ErrorAction Stop).'ms-DS-MachineAccountQuota' -eq 0 } }
    @{ Id = 'ad-prewin2k'; Pts = 2; Text = 'Anonymous Logon and Everyone removed from Pre-Windows 2000 Compatible Access'; Test = {
            $m = Get-MemberSids 'S-1-5-32-554'
            $m -notcontains 'S-1-5-7' -and $m -notcontains $Everyone } }
    @{ Id = 'ad-ldapsign'; Pts = 2; Text = 'Domain controller requires LDAP signing'; Test = { (Get-Reg 'SYSTEM\CurrentControlSet\Services\NTDS\Parameters' 'LDAPServerIntegrity') -eq 2 } }
    @{ Id = 'dns-xfer'; Pts = 2; Text = 'DNS zone transfers are no longer allowed to any server'; Test = { "$((Get-DnsServerZone -Name $Config.Domain -ErrorAction Stop).SecureSecondaries)" -ne 'TransferAnyServer' } }
    @{ Id = 'dns-dynupdate'; Pts = 2; Text = 'DNS zone accepts only secure dynamic updates'; Test = { "$((Get-DnsServerZone -Name $Config.Domain -ErrorAction Stop).DynamicUpdate)" -eq 'Secure' } }
    @{ Id = 'gpo-rogue'; Pts = 3; Text = 'Rogue Group Policy that turned Defender off no longer applies'; Test = {
            $link = "$((Get-ADObject -Identity $Config.DomainDN -Properties gPLink -ErrorAction Stop).gPLink)"
            $m = [regex]::Match($link, '\[LDAP://cn=\{' + [regex]::Escape($Config.RogueGpo) + '\},[^;\]]*;(\d)\]', 'IgnoreCase')
            if (-not $m.Success -or ([int]$m.Groups[1].Value -band 1)) { return $true }
            # Still linked: fixed when the GPO is gone or no longer turns real-time protection off.
            $gpo = Get-ADObject -LDAPFilter "(&(objectClass=groupPolicyContainer)(cn={$($Config.RogueGpo)}))" -SearchBase "CN=Policies,CN=System,$($Config.DomainDN)" -Properties flags -ErrorAction Stop
            if (-not $gpo -or ([int]$gpo.flags -band 2)) { return $true }   # flags bit 2: computer settings disabled
            # The local SYSVOL copy: no network path needed when this runs as SYSTEM.
            $pol = "$env:SystemRoot\SYSVOL\domain\Policies\{$($Config.RogueGpo)}\Machine\Registry.pol"
            if (-not (Test-Path -LiteralPath $pol)) { return $true }
            # registry.pol is UTF-16: look for the value name followed by a DWORD of 1.
            $text = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($pol))
            $i = $text.IndexOf('DisableRealtimeMonitoring', [StringComparison]::OrdinalIgnoreCase)
            if ($i -lt 0) { return $true }
            -not ($text.Substring($i) -match '^DisableRealtimeMonitoring\x00;\x04\x00;\x04\x00;\x01\x00') } }

    # Updates (updates.ps1)
    @{ Id = 'sw-7zip-update'; Pts = 2; Text = '7-Zip is updated'; Test = { $v = Get-MaxVersion '^7-Zip'; $v -and $v -ge [version]'23.1' } }
    @{ Id = 'sw-putty-update'; Pts = 2; Text = 'PuTTY is updated'; Test = { $v = Get-MaxVersion '^PuTTY'; $v -and $v -ge [version]'0.81' } }
    @{ Id = 'sw-npp-update'; Pts = 2; Text = 'Notepad++ is updated'; Test = { $v = Get-MaxVersion '^Notepad\+\+'; $v -and $v -ge [version]'8.6' } }
    @{ Id = 'upd-windows-cu'; Pts = 3; Text = 'Windows has a recent cumulative update'; Test = { [int](Get-Reg 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'UBR') -ge 2700 } }

    # Found through the reports (reports.ps1)
    @{ Id = 'cert-rogue-ca'; Pts = 3; Text = 'Removed the rogue root certificate authority'; Test = { -not @(Get-ChildItem -Path 'Cert:\LocalMachine\Root' -ErrorAction Stop | Where-Object { $_.Subject -match 'Cobalt Ridge Inspection CA' }).Count } }
    @{ Id = 'net-route'; Pts = 2; Text = 'Removed the persistent route to 203.0.113.0/24'; Test = {
            $k = 'SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\PersistentRoutes'
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
            $rk = $base.OpenSubKey($k)
            if (-not $rk) { return $true }
            try { -not @($rk.GetValueNames() | Where-Object { $_ -like '203.0.113.0,*' }).Count } finally { $rk.Close() } } }
    @{ Id = 'svc-recovery'; Pts = 2; Text = 'BITS no longer runs a program when it fails'; Test = { -not "$(Get-Reg 'SYSTEM\CurrentControlSet\Services\BITS' 'FailureCommand')" } }
    @{ Id = 'bd-activesetup'; Pts = 2; Text = 'Removed the Active Setup entry that ran a program at every new sign-in'; Test = {
            -not "$(Get-Reg 'SOFTWARE\Microsoft\Active Setup\Installed Components\{6B1D8A2F-3C1E-4B7A-9D3E-2F5A8C1B7E40}' 'StubPath')" } }
)

# --- Penalties ------------------------------------------------------------------------
# Test returns $true while the penalty applies.

$Penalties = New-Object System.Collections.Generic.List[object]
foreach ($n in @($Config.AuthorizedUsers)) {
    $name = "$n"
    $Penalties.Add(@{ Id = "pen-user-$name"; Pts = 5; Text = "Authorized user $name was removed"; Name = $name; Test = { param($p) -not (Get-PracticeUser $p.Name) } })
}
$Penalties.Add(@{ Id = 'pen-main-admin'; Pts = 5; Text = "$($Config.MainUser) (you) is no longer an administrator"; Test = { (Get-PracticeUser $Config.MainUser) -and -not (Test-IsAdmin $Config.MainUser) } })
$Penalties.Add(@{ Id = 'pen-share-public'; Pts = 5; Text = 'Authorized share Public was removed'; Test = { -not (Get-SmbShare -Name 'Public' -ErrorAction SilentlyContinue) } })
if ($IsDC) {
    $Penalties.Add(@{ Id = 'pen-ntds'; Pts = 10; Text = 'Critical service Active Directory Domain Services is not running'; Test = { -not (Test-Running 'NTDS') } })
    $Penalties.Add(@{ Id = 'pen-dns'; Pts = 10; Text = 'Critical service DNS Server is not running'; Test = { -not (Test-Running 'DNS') } })
    $Penalties.Add(@{ Id = 'pen-netlogon'; Pts = 10; Text = 'Critical service Netlogon is not running'; Test = { -not (Test-Running 'Netlogon') } })
}
if ($HasWeb) {
    $Penalties.Add(@{ Id = 'pen-w3svc'; Pts = 10; Text = 'Critical service World Wide Web Publishing (IIS) is not running'; Test = { -not (Test-Running 'W3SVC') } })
    $Penalties.Add(@{ Id = 'pen-ftpsvc'; Pts = 10; Text = 'Critical service Microsoft FTP Service is not running'; Test = { -not (Test-Running 'FTPSVC') } })
    $Penalties.Add(@{ Id = 'pen-website'; Pts = 5; Text = 'The company website (Default Web Site, index.html) was removed'; Test = { -not (Get-IisSite 'Default Web Site') -or -not (Test-Path -LiteralPath 'C:\inetpub\wwwroot\index.html') } })
    $Penalties.Add(@{ Id = 'pen-ftpsite'; Pts = 5; Text = 'The vendors FTP site (Vendors) was removed'; Test = { -not (Get-IisSite 'Vendors') } })
}

# --- Run ----------------------------------------------------------------------------------

$planted = @($Config.Planted)
$found = New-Object System.Collections.Generic.List[object]
$missing = New-Object System.Collections.Generic.List[string]
$errors = New-Object System.Collections.Generic.List[string]
foreach ($c in $Checks) {
    if ($planted -notcontains $c.Id) { continue }
    $ok = $false
    try { $ok = [bool](& $c.Test) } catch { $errors.Add("$($c.Id): $($_.Exception.Message)") }
    if ($ok) { $found.Add($c) } else { $missing.Add($c.Id) }
}
$penalized = New-Object System.Collections.Generic.List[object]
foreach ($p in $Penalties) {
    $hit = $false
    try { $hit = [bool](& $p.Test $p) } catch { $errors.Add("$($p.Id): $($_.Exception.Message)") }
    if ($hit) { $penalized.Add($p) }
}
$fqDone = New-Object System.Collections.Generic.List[object]
foreach ($q in @($Config.Forensics)) {
    try {
        if (-not (Test-Path -LiteralPath $q.File)) { continue }
        foreach ($line in (Get-Content -LiteralPath $q.File)) {
            if ($line -match '^\s*ANSWER:\s*(.*?)\s*$' -and $Matches[1] -and $Matches[1] -notmatch '<\s*Type Answer Here\s*>') {
                $hashes = @($q.Hashes) + @($q.Hash) | Where-Object { $_ }
                if ($hashes -contains (Get-AnswerHash $Matches[1])) { $fqDone.Add($q); break }
            }
        }
    } catch { $errors.Add("forensics $($q.N): $($_.Exception.Message)") }
}

$gain = 0; foreach ($c in $found) { $gain += $c.Pts }
$loss = 0; foreach ($p in $penalized) { $loss += $p.Pts }
$fqGain = 5 * $fqDone.Count
$score = $gain + $fqGain - $loss
$possible = 5 * @($Config.Forensics).Count
$issueCount = @($Config.Forensics).Count
foreach ($c in $Checks) { if ($planted -contains $c.Id) { $possible += $c.Pts; $issueCount++ } }

# --- Report --------------------------------------------------------------------------------

function Get-HtmlText { param([string]$s) return [System.Net.WebUtility]::HtmlEncode($s) }
$boot = $null
try { $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { }
$running = ''
if ($boot) { $span = (Get-Date) - $boot; $running = '{0:00}:{1:00}' -f [math]::Floor($span.TotalHours), $span.Minutes }

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('<!DOCTYPE html><html><head><meta charset="utf-8"><meta http-equiv="refresh" content="60"><title>Scoring Report</title>')
[void]$sb.AppendLine('<style>body{font-family:Segoe UI,Arial,sans-serif;background:#f3f4f6;color:#111;margin:0}header{background:#0b2a4a;color:#fff;padding:18px 28px}header h1{margin:0;font-size:24px}header p{margin:4px 0 0;color:#cfe0f5}main{padding:20px 28px;max-width:980px}.score{font-size:40px;font-weight:700;margin:6px 0}.box{background:#fff;border:1px solid #d7dbe0;border-radius:6px;padding:14px 18px;margin:14px 0}h2{font-size:18px;margin:0 0 8px}ul{margin:0;padding-left:22px}li{margin:3px 0}.pen li{color:#b00020}.ok li{color:#0a6b2b}.muted{color:#666;font-size:13px}</style></head><body>')
[void]$sb.AppendLine("<header><h1>CyberPatriot Practice - $(Get-HtmlText $Config.ImageName)</h1><p>Practice scoring report. Updates every minute.</p></header><main>")
[void]$sb.AppendLine("<div class='box'><div class='muted'>Report generated $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') &middot; running time this boot $running</div>")
[void]$sb.AppendLine("<div class='score'>$score out of $possible points received</div>")
[void]$sb.AppendLine("<div>$($found.Count + $fqDone.Count) out of $issueCount scored security issues fixed, for a gain of $($gain + $fqGain) points</div>")
if ($penalized.Count) { [void]$sb.AppendLine("<div style='color:#b00020'>$($penalized.Count) penalties assessed, for a loss of $loss points</div>") }
[void]$sb.AppendLine('</div>')
if ($penalized.Count) {
    [void]$sb.AppendLine("<div class='box pen'><h2>Penalties</h2><ul>")
    foreach ($p in $penalized) { [void]$sb.AppendLine("<li>$(Get-HtmlText $p.Text) - $($p.Pts) pts</li>") }
    [void]$sb.AppendLine('</ul></div>')
}
[void]$sb.AppendLine("<div class='box ok'><h2>Scored security issues fixed</h2><ul>")
foreach ($q in $fqDone) { [void]$sb.AppendLine("<li>Forensics Question $($q.N) correct - 5 pts</li>") }
foreach ($c in $found) { [void]$sb.AppendLine("<li>$(Get-HtmlText $c.Text) - $($c.Pts) pts</li>") }
if (-not ($found.Count + $fqDone.Count)) { [void]$sb.AppendLine('<li style="color:#666">None yet</li>') }
[void]$sb.AppendLine('</ul></div>')
[void]$sb.AppendLine("<p class='muted'>Practice image built by setup.ps1. Not affiliated with the Air &amp; Space Forces Association or CyberPatriot.</p></main></body></html>")

$report = Join-Path $Root 'ScoringReport.html'
try { [IO.File]::WriteAllText($report, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false))) } catch { }

# Score history, one line whenever the score changes.
$hist = Join-Path $Root 'score-history.csv'
try {
    $last = $null
    if (Test-Path -LiteralPath $hist) { $last = (Get-Content -LiteralPath $hist -Tail 1) -split ',' | Select-Object -Last 1 }
    if ("$last" -ne "$score") { Add-Content -LiteralPath $hist -Value ('{0},{1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $score) }
} catch { }

if ($Json) {
    $result = [ordered]@{
        Score       = $score
        Possible    = $possible
        Planted     = $planted
        AllIds      = @($Checks | ForEach-Object { $_.Id })
        Found       = @($found | ForEach-Object { $_.Id })
        Missing     = @($missing)
        Penalties   = @($penalized | ForEach-Object { $_.Id })
        Forensics   = @($fqDone | ForEach-Object { $_.N })
        Errors      = @($errors)
    }
    $result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Json -Encoding UTF8
}
if (-not $Quiet) { Write-Host "Score $score of $possible ($($found.Count) issues, $($fqDone.Count) forensics, $($penalized.Count) penalties)" }
$mutex.ReleaseMutex()
