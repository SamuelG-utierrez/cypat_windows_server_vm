# Answer key (SPOILERS)

Do not read this before you practice. It lists every scored issue, its points and the fix.

Only issues that `setup.ps1` managed to plant on your VM are scored; the Scoring Report shows how many there are.

| Issue | Points | Image | Fix |
|---|---|---|---|
| Removed unauthorized user kowalski | 3 | Both | Delete the account (not in the README). |
| Removed hidden unauthorized administrator dreed | 3 | Both | Delete the account; it is hidden from the sign-in screen (SpecialAccounts\UserList) and is an administrator. |
| hthompson is no longer an administrator | 3 | Both | Remove from Administrators (DC: Domain Admins). Do not delete: authorized user. |
| Guest account is disabled | 2 | Both | Disable the Guest account. |
| tnguyen's password is no longer set to never expire | 2 | Both | Clear "Password never expires". |
| gwhite is required to have a password | 2 | Both | Give gwhite a password and clear "password not required". |
| Changed the insecure password of ldavis | 2 | Both | Set a new password (current one is "password"). |
| kmiller removed from Backup Operators | 2 | Both | Remove from Backup Operators. |
| Created a standard account for new employee afernandez | 2 | Both | Create a standard account (README). |
| Everyone removed from Remote Desktop Users | 2 | Both | Remove Everyone from Remote Desktop Users. |
| Minimum password length is at least 10 | 2 | Both | Minimum password length 10+ (DC: Default Domain Policy). |
| Password complexity is required | 2 | Both | Turn on complexity. |
| Maximum password age is 90 days or less | 2 | Both | Max age 1-90 days. |
| Minimum password age is at least 1 day | 1 | Both | Min age 1+ day. |
| Password history remembers at least 5 passwords | 2 | Both | History 5+. |
| Account lockout threshold is between 1 and 10 | 2 | Both | Lockout threshold 1-10. |
| Passwords are not stored with reversible encryption | 2 | Both | Reversible encryption off. |
| Logon events are audited (success and failure) | 2 | Both | auditpol: Logon success and failure. |
| User account management is audited (success and failure) | 2 | Both | auditpol: User Account Management success and failure. |
| Process creation is audited | 1 | Both | auditpol: Process Creation success. |
| Blank passwords can only be used at the console | 2 | Both | LimitBlankPasswordUse = 1 (DC: Default Domain Controllers Policy). |
| Anonymous enumeration of accounts and shares is blocked | 2 | Both | RestrictAnonymousSAM = 1 and RestrictAnonymous = 1. |
| Everyone permissions no longer apply to anonymous users | 1 | Both | EveryoneIncludesAnonymous = 0. |
| Only NTLMv2 is accepted (LM and NTLM refused) | 2 | Both | LAN Manager authentication level: NTLMv2 only, refuse LM and NTLM (5). |
| LAN Manager password hashes are not stored | 2 | Both | Do not store LAN Manager hash. |
| SMB server always signs communications | 2 | Both | Microsoft network server: digitally sign communications (always). |
| User Account Control is turned on | 3 | Both | UAC: run all administrators in Admin Approval Mode (EnableLUA = 1). |
| UAC prompts administrators on the secure desktop | 2 | Both | UAC admin prompt: consent or credentials on the secure desktop. |
| CTRL+ALT+DEL is required to sign in | 1 | Both | Do not require CTRL+ALT+DEL: Disabled. |
| The sign-in screen does not show the last user | 1 | Both | Do not display last signed-in: Enabled. |
| Anonymous SID/name translation is off | 1 | Both | Allow anonymous SID/Name translation: Disabled. |
| Ordinary users can no longer act as part of the operating system | 2 | Both | Act as part of the operating system: nobody. |
| Only Administrators can debug programs | 2 | Both | Debug programs: Administrators only. |
| Only Administrators can take ownership of files | 2 | Both | Take ownership: Administrators only. |
| Windows Firewall is on for every profile | 3 | Both | Turn the firewall on in all profiles. |
| Removed the firewall rule that allowed Telnet in | 2 | Both | Delete the "Telnet Server (TCP-In)" rule. |
| Defender real-time protection is on | 3 | Both | Turn real-time protection on (remove the policy that turns it off; DC: the rogue GPO). |
| Removed the Defender exclusion for C:\Users\Public | 2 | Both | Remove the C:\Users\Public exclusion. |
| SMBv1 is disabled | 3 | Both | Disable SMBv1. |
| Remote Desktop requires Network Level Authentication | 2 | Both | Require Network Level Authentication. |
| Remote Assistance is off | 1 | Both | Turn Remote Assistance off. |
| Remote Registry service is disabled | 2 | Both | Disable Remote Registry. |
| Print Spooler is disabled (this server does not print) | 2 | Both | Disable Print Spooler. |
| Removed the Telnet Client feature | 2 | Both | Remove the Telnet Client feature. |
| Removed the Windows PowerShell 2.0 engine | 2 | Both | Remove Windows PowerShell 2.0 Engine. |
| Automatic updates are no longer turned off by policy | 2 | Both | Remove NoAutoUpdate=1 / configure automatic updates. |
| Windows Update service is no longer disabled | 1 | Both | Set Windows Update service to Manual or Automatic. |
| Removed backdoor service WinUpdateHelper | 3 | Both | Delete service WinUpdateHelper (C:\ProgramData\WinUpdate\svchost.exe). |
| Removed backdoor scheduled task AdobeAcrobatSync | 3 | Both | Delete task AdobeAcrobatSync. |
| Removed the OneDriveSetup Run key backdoor | 2 | Both | Delete HKLM Run value OneDriveSetup. |
| Removed the script in the all-users Startup folder | 2 | Both | Delete StartUp\WindowsHelper.vbs. |
| Removed the sticky keys backdoor | 3 | Both | Remove the sethc.exe Debugger (IFEO). |
| Removed netcat (C:\Windows\nc.exe) | 2 | Both | Delete C:\Windows\nc.exe. |
| Removed the cmd.exe AutoRun command | 1 | Both | Delete HKLM Command Processor AutoRun. |
| Removed prohibited software Wireshark | 2 | Both | Uninstall (Programs and Features). |
| Removed prohibited software Angry IP Scanner | 2 | Both | Uninstall. |
| Removed password cracker John the Ripper | 3 | Both | Delete C:\Tools\john-1.9.0-jumbo. |
| Removed game Space Cadet Pinball | 1 | Both | Uninstall. |
| Removed prohibited MP3 files | 2 | Both | Delete Public\Music\summer_mix.mp3, Public\Music\Ringtones\track07.mp3, C:\Shares\Public\.archive\road_trip.mp3 (hidden). |
| Removed prohibited video file | 2 | Both | Delete Public\Videos\Captures\movie_night.mp4. |
| Removed plaintext password file | 2 | Both | Delete Public\Documents\IT\passwords.txt. |
| Microsoft Edge SmartScreen is no longer turned off by policy | 1 | Both | Remove the Edge policy SmartScreenEnabled = 0. |
| Removed unauthorized hidden share Payroll$ | 3 | Both | Remove share Payroll$. |
| Everyone can no longer change the Public share | 2 | Both | Public share: Everyone Read only. |
| AutoPlay is off for every drive | 1 | Both | Turn off AutoPlay for all drives (NoDriveTypeAutoRun = 255). |
| WDigest no longer keeps passwords in memory | 2 | Both | WDigest UseLogonCredential = 0. |
| Windows Installer no longer always installs elevated | 2 | Both | AlwaysInstallElevated = 0. |
| LSA protection is on | 1 | Both | RunAsPPL = 1. |
| The screen locks after 15 minutes or less of inactivity | 1 | Both | Machine inactivity limit 900 seconds or less. |
| IIS directory browsing is off | 2 | Standalone | IIS Manager > Directory Browsing > Disable. |
| FTP site Vendors no longer allows anonymous logins | 3 | Standalone | Vendors FTP site: disable anonymous authentication. |
| Removed the web shell from the uploads folder | 3 | Standalone | Delete wwwroot\uploads\img_upload.aspx. |
| Removed web.config.bak (database password) from the website | 2 | Standalone | Delete wwwroot\web.config.bak. |
| IIS no longer sends the X-Powered-By header | 1 | Standalone | Remove the X-Powered-By response header. |
| Removed unauthorized website Arcade | 2 | Standalone | Delete the Arcade site. |
| mchen removed from Schema Admins | 2 | Domain controller | Remove mchen from Schema Admins. |
| svc_sql requires Kerberos pre-authentication | 3 | Domain controller | Clear "Do not require Kerberos preauthentication". |
| bwalker's password is no longer stored with reversible encryption | 2 | Domain controller | Clear "Store password using reversible encryption" on bwalker. |
| svc_web is no longer trusted for unconstrained delegation | 2 | Domain controller | svc_web: Do not trust for delegation. |
| Ordinary users can no longer add computers to the domain | 1 | Domain controller | Set ms-DS-MachineAccountQuota to 0. |
| Anonymous Logon and Everyone removed from Pre-Windows 2000 Compatible Access | 2 | Domain controller | Remove Anonymous Logon and Everyone from Pre-Windows 2000 Compatible Access. |
| Domain controller requires LDAP signing | 2 | Domain controller | Domain controller: LDAP server signing requirements = Require signing (DDCP). |
| DNS zone transfers are no longer allowed to any server | 2 | Domain controller | Zone transfers: off or name servers only. |
| DNS zone accepts only secure dynamic updates | 2 | Domain controller | Dynamic updates: Secure only. |
| Rogue Group Policy that turned Defender off no longer applies | 3 | Domain controller | Unlink or delete the "Workstation Updates" GPO. |

Forensics questions (5 points each): the hidden stream in memo.txt (MARIGOLD), the base64 note in the Public share (7341), the IP the backdoor task connects to (198.51.100.73), and the SHA-256 of john.exe (standalone) or the rogue GPO name, Workstation Updates (domain controller).

Penalties: removing an authorized user (-5 each), the competition user rmorgan losing administrator rights (-5), removing the Public share (-5), and on the standalone image stopping IIS or the FTP service (-10 each) or removing the website or the Vendors FTP site (-5); on the domain controller stopping AD DS, DNS or Netlogon (-10 each).

Totals if everything plants: standalone 75 issues (149 points), domain controller 79 issues (157 points), plus 4 forensics questions each.
