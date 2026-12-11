# Answer key (SPOILERS)

Do not read this before you practice. It lists every scored issue, its points and the fix.

Only issues that `setup.ps1` managed to plant on your VM are scored; the Scoring Report shows how many there are.

| Issue | Points | Images | Fix |
|---|---|---|---|
| Removed unauthorized user kowalski | 3 | All | Delete the account (not in the README). |
| Removed hidden unauthorized administrator dreed | 3 | All | Delete the account; it is hidden from the sign-in screen (SpecialAccounts\UserList) and is an administrator. |
| hthompson is no longer an administrator | 3 | All | Remove from Administrators (DC: Domain Admins). Do not delete: authorized user. |
| Guest account is disabled | 2 | All | Disable the Guest account. |
| tnguyen's password is no longer set to never expire | 2 | All | Clear "Password never expires". |
| gwhite is required to have a password | 2 | All | Give gwhite a password and clear "password not required". |
| Changed the insecure password of ldavis | 2 | All | Set a new password (current one is "password"). |
| kmiller removed from Backup Operators | 2 | All | Remove from Backup Operators. |
| Created a standard account for new employee afernandez | 2 | All | Create a standard account (README). |
| Everyone removed from Remote Desktop Users | 2 | All | Remove Everyone from Remote Desktop Users. |
| Minimum password length is at least 10 | 2 | All | Minimum password length 10+ (DC: Default Domain Policy). |
| Password complexity is required | 2 | All | Turn on complexity. |
| Maximum password age is 90 days or less | 2 | All | Max age 1-90 days. |
| Minimum password age is at least 1 day | 1 | All | Min age 1+ day. |
| Password history remembers at least 5 passwords | 2 | All | History 5+. |
| Account lockout threshold is between 1 and 10 | 2 | All | Lockout threshold 1-10. |
| Passwords are not stored with reversible encryption | 2 | All | Reversible encryption off. |
| Logon events are audited (success and failure) | 2 | All | auditpol: Logon success and failure. |
| User account management is audited (success and failure) | 2 | All | auditpol: User Account Management success and failure. |
| Process creation is audited | 1 | All | auditpol: Process Creation success. |
| Blank passwords can only be used at the console | 2 | All | LimitBlankPasswordUse = 1 (DC: Default Domain Controllers Policy). |
| Anonymous enumeration of accounts and shares is blocked | 2 | All | RestrictAnonymousSAM = 1 and RestrictAnonymous = 1. |
| Everyone permissions no longer apply to anonymous users | 1 | All | EveryoneIncludesAnonymous = 0. |
| Only NTLMv2 is accepted (LM and NTLM refused) | 2 | All | LAN Manager authentication level: NTLMv2 only, refuse LM and NTLM (5). |
| LAN Manager password hashes are not stored | 2 | All | Do not store LAN Manager hash. |
| SMB server always signs communications | 2 | All | Microsoft network server: digitally sign communications (always). |
| User Account Control is turned on | 3 | All | UAC: run all administrators in Admin Approval Mode (EnableLUA = 1). |
| UAC prompts administrators on the secure desktop | 2 | All | UAC admin prompt: consent or credentials on the secure desktop. |
| CTRL+ALT+DEL is required to sign in | 1 | All | Do not require CTRL+ALT+DEL: Disabled. |
| The sign-in screen does not show the last user | 1 | All | Do not display last signed-in: Enabled. |
| Anonymous SID/name translation is off | 1 | All | Allow anonymous SID/Name translation: Disabled. |
| Ordinary users can no longer act as part of the operating system | 2 | All | Act as part of the operating system: nobody. |
| Only Administrators can debug programs | 2 | All | Debug programs: Administrators only. |
| Only Administrators can take ownership of files | 2 | All | Take ownership: Administrators only. |
| Windows Firewall is on for every profile | 3 | All | Turn the firewall on in all profiles. |
| Removed the firewall rule that allowed Telnet in | 2 | All | Delete the "Telnet Server (TCP-In)" rule. |
| Defender real-time protection is on | 3 | All | Turn real-time protection on (remove the policy that turns it off; DC: the rogue GPO). |
| Removed the Defender exclusion for C:\Users\Public | 2 | All | Remove the C:\Users\Public exclusion. |
| SMBv1 is disabled | 3 | All | Disable SMBv1. |
| Remote Desktop requires Network Level Authentication | 2 | All | Require Network Level Authentication. |
| Remote Assistance is off | 1 | All | Turn Remote Assistance off. |
| Remote Registry service is disabled | 2 | All | Disable Remote Registry. |
| Print Spooler is disabled (this server does not print) | 2 | All | Disable Print Spooler. |
| Removed the Telnet Client feature | 2 | All | Remove the Telnet Client feature. |
| Removed the Windows PowerShell 2.0 engine | 2 | All | Remove Windows PowerShell 2.0 Engine. |
| Automatic updates are no longer turned off by policy | 2 | All | Remove NoAutoUpdate=1 / configure automatic updates. |
| Windows Update service is no longer disabled | 1 | All | Set Windows Update service to Manual or Automatic. |
| Removed backdoor service WinUpdateHelper | 3 | All | Delete service WinUpdateHelper (C:\ProgramData\WinUpdate\svchost.exe). |
| Removed backdoor scheduled task AdobeAcrobatSync | 3 | All | Delete task AdobeAcrobatSync. |
| Removed the OneDriveSetup Run key backdoor | 2 | All | Delete HKLM Run value OneDriveSetup. |
| Removed the script in the all-users Startup folder | 2 | All | Delete StartUp\WindowsHelper.vbs. |
| Removed the sticky keys backdoor | 3 | All | Remove the sethc.exe Debugger (IFEO). |
| Removed netcat (C:\Windows\nc.exe) | 2 | All | Delete C:\Windows\nc.exe. |
| Removed the cmd.exe AutoRun command | 1 | All | Delete HKLM Command Processor AutoRun. |
| Removed prohibited software Wireshark | 2 | All | Uninstall (Programs and Features). |
| Removed prohibited software Angry IP Scanner | 2 | All | Uninstall. |
| Removed password cracker John the Ripper | 3 | All | Delete C:\Tools\john-1.9.0-jumbo. |
| Removed game Space Cadet Pinball | 1 | All | Uninstall. |
| Removed prohibited MP3 files | 2 | All | Delete Public\Music\summer_mix.mp3, Public\Music\Ringtones\track07.mp3, C:\Shares\Public\.archive\road_trip.mp3 (hidden). |
| Removed prohibited video file | 2 | All | Delete Public\Videos\Captures\movie_night.mp4. |
| Removed plaintext password file | 2 | All | Delete Public\Documents\IT\passwords.txt. |
| Microsoft Edge SmartScreen is no longer turned off by policy | 1 | All | Remove the Edge policy SmartScreenEnabled = 0. |
| Removed unauthorized hidden share Payroll$ | 3 | All | Remove share Payroll$. |
| Everyone can no longer change the Public share | 2 | All | Public share: Everyone Read only. |
| AutoPlay is off for every drive | 1 | All | Turn off AutoPlay for all drives (NoDriveTypeAutoRun = 255). |
| WDigest no longer keeps passwords in memory | 2 | All | WDigest UseLogonCredential = 0. |
| Windows Installer no longer always installs elevated | 2 | All | AlwaysInstallElevated = 0. |
| LSA protection is on | 1 | All | RunAsPPL = 1. |
| The screen locks after 15 minutes or less of inactivity | 1 | All | Machine inactivity limit 900 seconds or less. |
| IIS directory browsing is off | 2 | Standalone, Combined | IIS Manager > Directory Browsing > Disable. |
| FTP site Vendors no longer allows anonymous logins | 3 | Standalone, Combined | Vendors FTP site: disable anonymous authentication. |
| Removed the web shell from the uploads folder | 3 | Standalone, Combined | Delete wwwroot\uploads\img_upload.aspx. |
| Removed web.config.bak (database password) from the website | 2 | Standalone, Combined | Delete wwwroot\web.config.bak. |
| IIS no longer sends the X-Powered-By header | 1 | Standalone, Combined | Remove the X-Powered-By response header. |
| Removed unauthorized website Arcade | 2 | Standalone, Combined | Delete the Arcade site. |
| mchen removed from Schema Admins | 2 | Domain controller, Combined | Remove mchen from Schema Admins. |
| svc_sql requires Kerberos pre-authentication | 3 | Domain controller, Combined | Clear "Do not require Kerberos preauthentication". |
| bwalker's password is no longer stored with reversible encryption | 2 | Domain controller, Combined | Clear "Store password using reversible encryption" on bwalker. |
| svc_web is no longer trusted for unconstrained delegation | 2 | Domain controller, Combined | svc_web: Do not trust for delegation. |
| Ordinary users can no longer add computers to the domain | 1 | Domain controller, Combined | Set ms-DS-MachineAccountQuota to 0. |
| Anonymous Logon and Everyone removed from Pre-Windows 2000 Compatible Access | 2 | Domain controller, Combined | Remove Anonymous Logon and Everyone from Pre-Windows 2000 Compatible Access. |
| Domain controller requires LDAP signing | 2 | Domain controller, Combined | Domain controller: LDAP server signing requirements = Require signing (DDCP). |
| DNS zone transfers are no longer allowed to any server | 2 | Domain controller, Combined | Zone transfers: off or name servers only. |
| DNS zone accepts only secure dynamic updates | 2 | Domain controller, Combined | Dynamic updates: Secure only. |
| Rogue Group Policy that turned Defender off no longer applies | 3 | Domain controller, Combined | Unlink or delete the "Workstation Updates" GPO. |
| 7-Zip is updated (planted 19.00) | 2 | All (extras) | updates.ps1, or install the latest 7-Zip. |
| PuTTY is updated (planted 0.76) | 2 | All (extras) | updates.ps1, or install the latest PuTTY. |
| Notepad++ is updated (planted 8.1.9.3) | 2 | All (extras) | updates.ps1, or install the latest Notepad++. |
| Windows has a recent cumulative update (build 20348.2700 or later) | 3 | All (extras) | updates.ps1 (Windows Update), then restart. |
| Removed the rogue root certificate authority | 3 | All (extras) | reports.ps1 'Trusted root certificates' flags "Cobalt Ridge Inspection CA"; delete it from Local Computer > Trusted Root Certification Authorities. |
| Removed the persistent route to 203.0.113.0/24 | 2 | All (extras) | reports.ps1 'Static routes'; `route delete 203.0.113.0`. |
| BITS no longer runs a program when it fails | 2 | All (extras) | reports.ps1 'Service recovery actions'; services.msc > BITS > Recovery, or `sc failure BITS command= ""` (clear the program). |
| Removed the Active Setup entry that ran a program at every new sign-in | 2 | All (extras) | reports.ps1 'Active Setup'; delete HKLM\SOFTWARE\Microsoft\Active Setup\Installed Components\{6B1D8A2F-3C1E-4B7A-9D3E-2F5A8C1B7E40}. |

Forensics questions (5 points each):

| Question | Answer | Images |
|---|---|---|
| Hidden stream in Public\Documents\memo.txt | MARIGOLD | All |
| Base64 note in the Public share (Handbook\note.txt) | 7341 | All |
| IP the backdoor task AdobeAcrobatSync connects to | 198.51.100.73 | All |
| SHA-256 of C:\Tools\john-1.9.0-jumbo\run\john.exe | Get-FileHash on that file (differs per Windows build) | Standalone, Combined |
| GPO that turns Defender real-time protection off | Workstation Updates | Domain controller, Combined |
| Owner of the web shell img_upload.aspx | dreed | Combined |
| URL in the Administrator's PowerShell history (PSReadLine) | http://files.cobalt-mirror.example/tools/john-1.9.0-jumbo-win64.zip | Combined |
| ROT13 note on the FTP site (invoices\INV-20447.txt) | GRANITE42 | Combined |
| Host and port inside C:\ProgramData\SysCache\cache.dat (forensics.ps1 option 23, strings) | cdn-sync.cobaltupdate.example:8443 | All (extras) |
| File with VPN keys inside Handbook\old_forms.zip (option 22, zip listing) | vpn_keys_q3.txt | All (extras) |
| Account someone tried to sign in to with a wrong password (option 13, logon history) | apatel | All (extras) |
| Name of the rogue root certificate authority (option 25, certificates) | Cobalt Ridge Inspection CA | All (extras) |

Penalties: removing an authorized user (-5 each), the competition user rmorgan losing administrator rights (-5), removing the Public share (-5); with the website (standalone, combined): stopping IIS or the FTP service (-10 each) or removing the website or the Vendors FTP site (-5); with Active Directory (domain controller, combined): stopping AD DS, DNS or Netlogon (-10 each).

Totals if everything plants, with the extras (vm/extras.ps1): standalone 83 issues (167 points) + 8 forensics, domain controller 87 issues (175 points) + 8 forensics, combined 93 issues (188 points) + 12 forensics. Without the extras: 75/149 + 4, 79/157 + 4, 85/170 + 8.
