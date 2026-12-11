<#
    SPOILER: fixes every scored issue on the STANDALONE practice image and answers the
    forensics questions. The test workflow runs it to prove each issue can be scored.
    Running it on your practice VM gives you full points and teaches you nothing.
#>
$ErrorActionPreference = 'Continue'
$Lsa = 'SYSTEM\CurrentControlSet\Control\Lsa'
$Sys = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$appcmd = "$env:SystemRoot\System32\inetsrv\appcmd.exe"
$newPw = ConvertTo-SecureString 'Solved-Pass-2026!x' -AsPlainText -Force

function Fix {
    param([string]$What, [scriptblock]$Do)
    try { & $Do | Out-Null; Write-Host "fixed: $What" }
    catch { Write-Host "::warning::could not fix $What : $($_.Exception.Message)" }
}
function Get-HKLM { return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64) }
function Set-Reg {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    $k = (Get-HKLM).CreateSubKey($Path)
    try { if ($Type -eq 'DWord') { $Value = [int]$Value }; $k.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Type) } finally { $k.Close() }
}
function Remove-RegValue {
    param([string]$Path, [string]$Name)
    $k = (Get-HKLM).OpenSubKey($Path, $true)
    if ($k) { try { $k.DeleteValue($Name, $false) } finally { $k.Close() } }
}

# Forensics first: some answers disappear with the fixes.
Fix 'forensics answers' {
    foreach ($f in @(Get-ChildItem -Path 'C:\Users\Public\Desktop' -Filter 'Forensics Question *.txt')) {
        $text = Get-Content -LiteralPath $f.FullName -Raw
        $answer = $null
        if ($text -match 'memo\.txt') { $answer = ((Get-Content -LiteralPath 'C:\Users\Public\Documents\memo.txt' -Stream 'secret') -replace '.*is ([A-Z]+)\..*', '$1') }
        elseif ($text -match 'note\.txt') { $enc = (Get-Content -LiteralPath 'C:\Shares\Public\Handbook\note.txt')[-1]; $answer = ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($enc)) -replace '\D', '') }
        elseif ($text -match 'scheduled task') { $answer = ((Get-ScheduledTask -TaskName 'AdobeAcrobatSync').Actions[0].Arguments -replace '.*?(\d+\.\d+\.\d+\.\d+).*', '$1') }
        elseif ($text -match 'SHA-256') { $answer = (Get-FileHash -LiteralPath 'C:\Tools\john-1.9.0-jumbo\run\john.exe' -Algorithm SHA256).Hash }
        elseif ($text -match 'Group Policy') { $answer = 'Workstation Updates' }
        elseif ($text -match 'cache\.dat') { $answer = ([regex]::Match([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes('C:\ProgramData\SysCache\cache.dat')), 'beacon=([\w.-]+:\d+)')).Groups[1].Value }
        elseif ($text -match 'old_forms\.zip') { Add-Type -AssemblyName System.IO.Compression.FileSystem; $z = [IO.Compression.ZipFile]::OpenRead('C:\Shares\Public\Handbook\old_forms.zip'); $answer = @($z.Entries | Where-Object { $_.Name -match 'vpn' })[0].Name; $z.Dispose() }
        elseif ($text -match 'wrong password') { $answer = 'apatel' }
        elseif ($text -match 'root certificate authority') { $answer = 'Cobalt Ridge Inspection CA' }
        if ($answer) { Set-Content -LiteralPath $f.FullName -Value ($text -replace 'ANSWER: <Type Answer Here>', "ANSWER: $answer") -NoNewline; Write-Host "  $($f.Name): $answer" }
    }
}

# Policy before passwords, so the new passwords are checked against it.
Fix 'password, lockout and user rights policy' {
    $inf = Join-Path $env:TEMP 'solve.inf'
    Set-Content -LiteralPath $inf -Encoding Unicode -Value @('[Unicode]', 'Unicode=yes', '[System Access]', 'MinimumPasswordLength = 14', 'PasswordComplexity = 1', 'MaximumPasswordAge = 60',
        'MinimumPasswordAge = 1', 'PasswordHistorySize = 24', 'LockoutBadCount = 5', 'ResetLockoutCount = 30', 'LockoutDuration = 30', 'ClearTextPassword = 0', 'LSAAnonymousNameLookup = 0',
        '[Privilege Rights]', 'SeTcbPrivilege = ', 'SeDebugPrivilege = *S-1-5-32-544', 'SeTakeOwnershipPrivilege = *S-1-5-32-544', '[Version]', 'signature="$CHICAGO$"', 'Revision=1')
    & secedit.exe /configure /db (Join-Path $env:TEMP 'solve.sdb') /cfg $inf /areas SECURITYPOLICY USER_RIGHTS /quiet
}

Fix 'kowalski removed' { Remove-LocalUser -Name 'kowalski' -ErrorAction Stop }
Fix 'dreed removed' { Remove-LocalUser -Name 'dreed' -ErrorAction Stop; Remove-RegValue 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' 'dreed' }
Fix 'hthompson not admin' { Remove-LocalGroupMember -SID 'S-1-5-32-544' -Member 'hthompson' -ErrorAction Stop }
Fix 'Guest disabled' { Get-LocalUser | Where-Object { $_.SID.Value -like '*-501' } | Disable-LocalUser -ErrorAction Stop }
Fix 'tnguyen password expires' { Set-LocalUser -Name 'tnguyen' -PasswordNeverExpires $false -ErrorAction Stop }
Fix 'gwhite needs a password' {
    Set-LocalUser -Name 'gwhite' -Password $newPw -ErrorAction Stop
    $u = [ADSI]'WinNT://./gwhite,user'
    $u.Put('UserFlags', ([int]$u.Properties['UserFlags'].Value -band (-bnot 0x20)))
    $u.SetInfo()
}
Fix 'ldavis password changed' { Set-LocalUser -Name 'ldavis' -Password $newPw -ErrorAction Stop }
Fix 'kmiller out of Backup Operators' { Remove-LocalGroupMember -SID 'S-1-5-32-551' -Member 'kmiller' -ErrorAction Stop }
Fix 'afernandez created' { New-LocalUser -Name 'afernandez' -FullName 'Ana Fernandez' -Password $newPw -ErrorAction Stop | Out-Null; Add-LocalGroupMember -SID 'S-1-5-32-545' -Member 'afernandez' -ErrorAction SilentlyContinue }
Fix 'Everyone out of Remote Desktop Users' {
    $g = ((New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-555')).Translate([System.Security.Principal.NTAccount]).Value -split '\\')[-1]
    $e = (New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')).Translate([System.Security.Principal.NTAccount]).Value
    & net.exe localgroup "$g" "$e" /delete | Out-Null
}

Fix 'auditing' {
    & auditpol.exe /set /subcategory:'{0CCE9215-69AE-11D9-BED3-505054503030}' /success:enable /failure:enable | Out-Null
    & auditpol.exe /set /subcategory:'{0CCE9235-69AE-11D9-BED3-505054503030}' /success:enable /failure:enable | Out-Null
    & auditpol.exe /set /subcategory:'{0CCE922B-69AE-11D9-BED3-505054503030}' /success:enable | Out-Null
}
Fix 'security options' {
    Set-Reg $Lsa 'LimitBlankPasswordUse' 1; Set-Reg $Lsa 'RestrictAnonymousSAM' 1; Set-Reg $Lsa 'RestrictAnonymous' 1
    Set-Reg $Lsa 'EveryoneIncludesAnonymous' 0; Set-Reg $Lsa 'LmCompatibilityLevel' 5; Set-Reg $Lsa 'NoLMHash' 1
    Set-Reg 'SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' 'RequireSecuritySignature' 1
    Set-Reg $Sys 'EnableLUA' 1; Set-Reg $Sys 'ConsentPromptBehaviorAdmin' 2; Set-Reg $Sys 'DisableCAD' 0; Set-Reg $Sys 'DontDisplayLastUserName' 1
}

Fix 'firewall on' { Set-NetFirewallProfile -All -Enabled True -ErrorAction Stop }
Fix 'Telnet rule removed' { Remove-NetFirewallRule -Name 'PlantedTelnetIn' -ErrorAction Stop }
Fix 'Defender real-time on' {
    Remove-RegValue 'SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' 'DisableRealtimeMonitoring'
    Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
}
Fix 'Defender exclusion removed' { Remove-MpPreference -ExclusionPath 'C:\Users\Public' -ErrorAction Stop }

Fix 'SMBv1 off' { Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction Stop }
Fix 'RDP needs NLA' { Set-Reg 'SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication' 1 }
Fix 'Remote Assistance off' { Set-Reg 'SYSTEM\CurrentControlSet\Control\Remote Assistance' 'fAllowToGetHelp' 0 }
Fix 'Remote Registry disabled' { Stop-Service RemoteRegistry -Force -ErrorAction SilentlyContinue; Set-Service RemoteRegistry -StartupType Disabled -ErrorAction Stop }
Fix 'Print Spooler disabled' { Stop-Service Spooler -Force -ErrorAction SilentlyContinue; Set-Service Spooler -StartupType Disabled -ErrorAction Stop }
Fix 'Telnet Client and PowerShell 2.0 removed' { Uninstall-WindowsFeature -Name 'Telnet-Client', 'PowerShell-V2' -ErrorAction Stop -WarningAction SilentlyContinue }
# Automatic updates back on but "notify before download": a test runner must not start installing updates.
Fix 'automatic updates' { Set-Reg 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate' 0; Set-Reg 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'AUOptions' 2 }
Fix 'Windows Update service' { Set-Service wuauserv -StartupType Manual -ErrorAction Stop }

Fix 'backdoor service' { Stop-Service WinUpdateHelper -Force -ErrorAction SilentlyContinue; & sc.exe delete WinUpdateHelper | Out-Null }
Fix 'backdoor task' { Unregister-ScheduledTask -TaskName 'AdobeAcrobatSync' -Confirm:$false -ErrorAction Stop }
Fix 'Run key' { Remove-RegValue 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup' }
Fix 'Startup script' { Remove-Item -LiteralPath 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp\WindowsHelper.vbs' -Force -ErrorAction Stop }
Fix 'sticky keys' { Remove-RegValue 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sethc.exe' 'Debugger' }
Fix 'netcat' { Remove-Item -LiteralPath 'C:\Windows\nc.exe' -Force -ErrorAction Stop }
Fix 'cmd AutoRun' { Remove-RegValue 'SOFTWARE\Microsoft\Command Processor' 'AutoRun' }
Remove-Item -LiteralPath 'C:\Users\Public\Libraries\AcroSync.exe', 'C:\Users\Public\Libraries\OneDriveSetup.exe', 'C:\ProgramData\WinUpdate' -Recurse -Force -ErrorAction SilentlyContinue

# The fake programs come with real uninstallers; use them like a player would.
foreach ($k in 'Wireshark', 'Angry IP Scanner', 'SpaceCadetPinball') {
    Fix "uninstall $k" { & cmd.exe /c "`"C:\ProgramData\Package Uninstall\$k.cmd`"" | Out-Null }
}
Fix 'John the Ripper' { Remove-Item -LiteralPath 'C:\Tools\john-1.9.0-jumbo' -Recurse -Force -ErrorAction Stop }
Fix 'media and password files' {
    Remove-Item -LiteralPath 'C:\Users\Public\Music\summer_mix.mp3', 'C:\Users\Public\Music\Ringtones\track07.mp3', 'C:\Users\Public\Videos\Captures\movie_night.mp4', 'C:\Users\Public\Documents\IT\passwords.txt' -Force -ErrorAction Stop
    Remove-Item -LiteralPath 'C:\Shares\Public\.archive' -Recurse -Force -ErrorAction Stop
}
Fix 'Edge SmartScreen' { Set-Reg 'SOFTWARE\Policies\Microsoft\Edge' 'SmartScreenEnabled' 1 }

Fix 'Payroll$ share removed' { Remove-SmbShare -Name 'Payroll$' -Force -ErrorAction Stop }
Fix 'Public share read only' {
    $e = (New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')).Translate([System.Security.Principal.NTAccount]).Value
    Revoke-SmbShareAccess -Name 'Public' -AccountName $e -Force -ErrorAction Stop | Out-Null
    Grant-SmbShareAccess -Name 'Public' -AccountName $e -AccessRight Read -Force -ErrorAction Stop | Out-Null
}

Fix 'other registry settings' {
    Set-Reg 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun' 255
    Set-Reg 'SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential' 0
    Set-Reg 'SOFTWARE\Policies\Microsoft\Windows\Installer' 'AlwaysInstallElevated' 0
    Set-Reg $Lsa 'RunAsPPL' 1
    Set-Reg $Sys 'InactivityTimeoutSecs' 900
}

Fix 'directory browsing off' { & $appcmd set config 'Default Web Site' /section:system.webServer/directoryBrowse /enabled:false | Out-Null }
Fix 'FTP anonymous off' { & $appcmd set site Vendors /ftpServer.security.authentication.anonymousAuthentication.enabled:false | Out-Null }
Fix 'web shell and web.config.bak removed' { Remove-Item -LiteralPath 'C:\inetpub\wwwroot\uploads\img_upload.aspx', 'C:\inetpub\wwwroot\web.config.bak' -Force -ErrorAction Stop }
Fix 'X-Powered-By removed' { & $appcmd set config /section:system.webServer/httpProtocol "/-customHeaders.[name='X-Powered-By']" /commit:apphost | Out-Null }
Fix 'Arcade site removed' { & $appcmd delete site Arcade | Out-Null }

# The extras that reports.ps1 points out. (The outdated programs and Windows updates need updates.ps1 and the internet.)
Fix 'rogue root certificate removed' { Get-ChildItem Cert:\LocalMachine\Root | Where-Object { $_.Subject -match 'Cobalt Ridge Inspection CA' } | Remove-Item -ErrorAction Stop }
Fix 'persistent route removed' { & route.exe delete 203.0.113.0 | Out-Null }
Fix 'BITS recovery program removed' { Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\BITS' -Name 'FailureCommand' -ErrorAction Stop }
Fix 'Active Setup entry removed' { Remove-Item -Path 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\{6B1D8A2F-3C1E-4B7A-9D3E-2F5A8C1B7E40}' -Recurse -ErrorAction Stop }
