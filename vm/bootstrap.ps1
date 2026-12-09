<#
    Runs inside the new VM at its first sign-in (build-vm.ps1 puts it on the build disc and
    autounattend.xml starts it). Installs VMware Tools, then runs setup.ps1 with the role and
    Administrator password from cp-config.json. You never run this yourself.
#>
$ErrorActionPreference = 'Continue'
$cd = Split-Path -Parent $PSCommandPath
$log = 'C:\CyberPatriot\bootstrap.log'
[void][IO.Directory]::CreateDirectory('C:\CyberPatriot\setup')
Start-Transcript -Path $log -Append | Out-Null
$cfg = Get-Content -LiteralPath (Join-Path $cd 'cp-config.json') -Raw | ConvertFrom-Json

# The setup files go where setup.ps1 deletes them when it finishes (they hold the answers).
Copy-Item -LiteralPath (Join-Path $cd 'setup.ps1'), (Join-Path $cd 'scoring.ps1') -Destination 'C:\CyberPatriot\setup' -Force

# The answer file holds the Administrator password; it is not needed any more.
Remove-Item -LiteralPath 'C:\Windows\Panther\unattend.xml', 'C:\Windows\Panther\Unattend\unattend.xml' -Force -ErrorAction SilentlyContinue

# VMware Tools: copy and paste, drag and drop, and lets build-vm.ps1 see when setup is done.
$tools = Get-PSDrive -PSProvider FileSystem | ForEach-Object { Join-Path $_.Root 'setup64.exe' } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ($tools) {
    Write-Host 'Installing VMware Tools...'
    Start-Process -FilePath $tools -ArgumentList '/S /v "/qn REBOOT=R"' -Wait
} else { Write-Host 'No VMware Tools disc found; skipping.' }

Write-Host "Building the $($cfg.Role) practice image. Leave this window alone; the VM restarts by itself when it is done."
Stop-Transcript | Out-Null
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\CyberPatriot\setup\setup.ps1' -Role $cfg.Role -Yes -AdminPassword $cfg.AdminPassword
