<#
.SYNOPSIS
    One command on your Windows PC: builds a complete CyberPatriot practice VM in VMware Workstation.

.DESCRIPTION
    1. Uses the Windows Server 2022 evaluation ISO you give it (-IsoPath), or downloads Microsoft's
       free 180-day evaluation ISO (about 5 GB) into your Downloads folder.
    2. Creates the VM (2 CPUs, 4 GB memory, 60 GB disk, NAT network) in Documents\Virtual Machines.
    3. Installs Windows Server 2022 Standard (Desktop Experience) with no questions asked.
    4. Installs VMware Tools and runs setup.ps1 inside the VM, which plants the vulnerabilities and
       adds the README, forensics questions and scoring engine.
    5. Powers the VM off, takes out the build disc (it holds the answers) and takes a snapshot
       named "Practice - clean". Revert to it whenever you want a fresh image.

    Needs VMware Workstation Pro 17 or newer (free for personal use) on Windows. Takes 30 to 60 minutes;
    the domain controller and combined images restart once part-way through. You can watch it in VMware.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\build-vm.ps1
    (the combined image: domain controller plus website and FTP site; -Role Standalone or
    -Role DomainController builds just one half)

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\build-vm.ps1 -Role DomainController -IsoPath D:\ISO\server2022.iso
#>
[CmdletBinding()]
param(
    [ValidateSet('Combined', 'Standalone', 'DomainController')][string]$Role = 'Combined',
    [string]$IsoPath,
    [string]$VmFolder,
    [ValidateRange(2048, 65536)][int]$MemoryMB = 4096,
    [ValidateRange(1, 16)][int]$Cpus = 2,
    [ValidateRange(40, 500)][int]$DiskGB = 60
)

$ErrorActionPreference = 'Stop'
# Full paths: a relative path written into the .vmx would be read from the VM folder instead.
if ($IsoPath) { $IsoPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($IsoPath) }
if ($VmFolder) { $VmFolder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($VmFolder) }
$IsoUrl = 'https://go.microsoft.com/fwlink/p/?LinkID=2195280&clcid=0x409&culture=en-us&country=US'
$name = "CyberPatriot Practice - $Role"
if (-not $VmFolder) {
    $VmFolder = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "Virtual Machines\$name"
    # A Documents folder synced by OneDrive would try to upload the 20-60 GB disk.
    if ($VmFolder -match '\\OneDrive') { $VmFolder = Join-Path ([Environment]::GetFolderPath('UserProfile')) "Virtual Machines\$name" }
}
$vmx = Join-Path $VmFolder "$name.vmx"
$buildDir = Join-Path $VmFolder 'build'

function Say { param([string]$Text, [string]$Color = 'Cyan') Write-Host $Text -ForegroundColor $Color }
# VMware reads .vmx files as plain UTF-8; Windows PowerShell's -Encoding UTF8 would add a byte-order mark.
function Write-Vmx { param([string[]]$Lines) [IO.File]::WriteAllLines($vmx, $Lines, (New-Object System.Text.UTF8Encoding($false))) }

# --- VMware --------------------------------------------------------------------------------

$vmwareDir = @("${env:ProgramFiles(x86)}\VMware\VMware Workstation", "$env:ProgramFiles\VMware\VMware Workstation") | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'vmrun.exe') } | Select-Object -First 1
if (-not $vmwareDir) { Say 'VMware Workstation was not found. Install VMware Workstation Pro 17 or newer (free for personal use) and run this again.' Red; exit 1 }
$vmrun = Join-Path $vmwareDir 'vmrun.exe'
$vdisk = Join-Path $vmwareDir 'vmware-vdiskmanager.exe'
$toolsIso = Join-Path $vmwareDir 'windows.iso'
if (-not (Test-Path -LiteralPath $toolsIso)) {
    # Newer releases may keep the Tools discs in a subfolder.
    $toolsIso = Get-ChildItem -LiteralPath $vmwareDir -Filter 'windows.iso' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $toolsIso) { $toolsIso = $null; Say 'VMware Tools disc (windows.iso) not found: the VM is built without Tools, and you take the snapshot yourself at the end.' Yellow }
if (Test-Path -LiteralPath $vmx) { Say "A VM already exists at $VmFolder. Delete it in VMware (Manage > Delete from Disk) or use -VmFolder." Red; exit 1 }
foreach ($f in 'setup.ps1', 'scoring.ps1', 'vm\bootstrap.ps1', 'vm\extras.ps1') {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $f))) { Say "$f is missing. Keep build-vm.ps1 in the downloaded repository folder." Red; exit 1 }
}

# --- Windows Server 2022 ISO ---------------------------------------------------------------

if (-not $IsoPath) { $IsoPath = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\WindowsServer2022Eval.iso' }
if (-not (Test-Path -LiteralPath $IsoPath)) {
    Say "Downloading the Windows Server 2022 evaluation ISO (about 5 GB) to $IsoPath ..."
    try { Start-BitsTransfer -Source $IsoUrl -Destination $IsoPath -DisplayName 'Windows Server 2022 evaluation ISO' -ErrorAction Stop }
    catch {
        Say "The download failed: $($_.Exception.Message)" Red
        Say 'Download "ISO downloads 64-bit edition" from https://www.microsoft.com/en-us/evalcenter/download-windows-server-2022 and run again with -IsoPath <file>.' Yellow
        exit 1
    }
}
if ((Get-Item -LiteralPath $IsoPath).Length -lt 3GB) { Say "$IsoPath is too small to be the Windows Server ISO. Delete it and run again." Red; exit 1 }

# --- Build disc: answer file, bootstrap, setup and scoring scripts ---------------------------

Say "Creating the VM in $VmFolder"
[void][IO.Directory]::CreateDirectory($buildDir)
$chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'.ToCharArray()
$adminPw = 'Cp!' + (-join (1..12 | ForEach-Object { $chars | Get-Random })) + '7a'
$computer = @{ Combined = 'CRL-SRV01'; Standalone = 'CRL-WEB01'; DomainController = 'CRL-DC01' }[$Role]

$discDir = Join-Path $buildDir 'disc'
[void][IO.Directory]::CreateDirectory($discDir)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'setup.ps1'), (Join-Path $PSScriptRoot 'scoring.ps1') -Destination $discDir -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'vm\bootstrap.ps1') -Destination (Join-Path $discDir 'cp-bootstrap.ps1') -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'vm\extras.ps1') -Destination (Join-Path $discDir 'extras.ps1') -Force
[ordered]@{ Role = $Role; AdminPassword = $adminPw } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $discDir 'cp-config.json') -Encoding ASCII

$xmlPw = [Security.SecurityElement]::Escape($adminPw)
$unattend = @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
      <InputLocale>en-US</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID>
          <WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
            <CreatePartition wcm:action="add"><Order>1</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter><Active>true</Active></ModifyPartition>
          </ModifyPartitions>
        </Disk>
      </DiskConfiguration>
      <ImageInstall>
        <OSImage>
          <!-- Image 2 on the evaluation ISO: Windows Server 2022 Standard Evaluation (Desktop Experience) -->
          <InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>2</Value></MetaData></InstallFrom>
          <InstallTo><DiskID>0</DiskID><PartitionID>1</PartitionID></InstallTo>
        </OSImage>
      </ImageInstall>
      <UserData>
        <AcceptEula>true</AcceptEula>
        <FullName>Cobalt Ridge IT</FullName>
        <Organization>Cobalt Ridge Logistics</Organization>
      </UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>{{COMPUTER}}</ComputerName>
      <TimeZone>Pacific Standard Time</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <UserAccounts>
        <AdministratorPassword><Value>{{PASSWORD}}</Value><PlainText>true</PlainText></AdministratorPassword>
      </UserAccounts>
      <AutoLogon>
        <Enabled>true</Enabled>
        <Username>Administrator</Username>
        <Password><Value>{{PASSWORD}}</Value><PlainText>true</PlainText></Password>
        <LogonCount>5</LogonCount>
      </AutoLogon>
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <SkipMachineOOBE>true</SkipMachineOOBE>
      </OOBE>
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Description>Build the CyberPatriot practice image</Description>
          <CommandLine>cmd /c for %d in (D E F G H I J K) do @if exist %d:\cp-bootstrap.ps1 start "CyberPatriot setup" powershell -NoProfile -ExecutionPolicy Bypass -File %d:\cp-bootstrap.ps1</CommandLine>
        </SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
'@
$unattend = $unattend.Replace('{{COMPUTER}}', $computer).Replace('{{PASSWORD}}', $xmlPw)
[IO.File]::WriteAllText((Join-Path $discDir 'autounattend.xml'), $unattend, (New-Object System.Text.UTF8Encoding($false)))

# ISO image from the disc folder with Windows' own IMAPI2 (no extra tools).
if (-not ('CpIsoWriter' -as [type])) {
    Add-Type -TypeDefinition @'
public static class CpIsoWriter {
    public static void Write(string path, object stream, int blockSize, int totalBlocks) {
        var input = (System.Runtime.InteropServices.ComTypes.IStream)stream;
        byte[] buffer = new byte[blockSize];
        System.IntPtr read = System.Runtime.InteropServices.Marshal.AllocHGlobal(4);
        try {
            using (var output = System.IO.File.Create(path)) {
                while (totalBlocks-- > 0) {
                    input.Read(buffer, blockSize, read);
                    output.Write(buffer, 0, System.Runtime.InteropServices.Marshal.ReadInt32(read));
                }
            }
        } finally { System.Runtime.InteropServices.Marshal.FreeHGlobal(read); }
    }
}
'@
}
$discIso = Join-Path $buildDir 'cp-build.iso'
$fsi = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
$fsi.FileSystemsToCreate = 3   # ISO 9660 + Joliet
$fsi.VolumeName = 'CPBUILD'
$fsi.Root.AddTree($discDir, $false)
$img = $fsi.CreateResultImage()
[CpIsoWriter]::Write($discIso, $img.ImageStream, $img.BlockSize, $img.TotalBlocks)
[void][Runtime.InteropServices.Marshal]::ReleaseComObject($fsi)
Remove-Item -LiteralPath $discDir -Recurse -Force

# --- Disk and VM settings -----------------------------------------------------------------

$disk = Join-Path $VmFolder 'disk.vmdk'
# A disk left by an earlier run that stopped before the .vmx was written.
if (Test-Path -LiteralPath $disk) { Remove-Item -LiteralPath $disk -Force }
& $vdisk -c -s "${DiskGB}GB" -a lsilogic -t 0 $disk | Out-Null
if ($LASTEXITCODE) { Say "vmware-vdiskmanager could not create the disk (exit $LASTEXITCODE)." Red; exit 1 }

$lines = @(
    '.encoding = "UTF-8"'
    'config.version = "8"'
    'virtualHW.version = "19"'
    "displayName = `"$name`""
    'guestOS = "windows2019srvnext-64"'
    'firmware = "bios"'
    'pciBridge0.present = "TRUE"'
    'pciBridge4.present = "TRUE"'
    'pciBridge4.virtualDev = "pcieRootPort"'
    'pciBridge4.functions = "8"'
    'pciBridge5.present = "TRUE"'
    'pciBridge5.virtualDev = "pcieRootPort"'
    'pciBridge5.functions = "8"'
    'pciBridge6.present = "TRUE"'
    'pciBridge6.virtualDev = "pcieRootPort"'
    'pciBridge6.functions = "8"'
    'pciBridge7.present = "TRUE"'
    'pciBridge7.virtualDev = "pcieRootPort"'
    'pciBridge7.functions = "8"'
    'vmci0.present = "TRUE"'
    'hpet0.present = "TRUE"'
    'bios.bootOrder = "hdd,cdrom"'
    "memsize = `"$MemoryMB`""
    "numvcpus = `"$Cpus`""
    'scsi0.present = "TRUE"'
    'scsi0.virtualDev = "lsisas1068"'
    'scsi0:0.present = "TRUE"'
    'scsi0:0.fileName = "disk.vmdk"'
    'sata0.present = "TRUE"'
    'sata0:0.present = "TRUE"'
    'sata0:0.deviceType = "cdrom-image"'
    "sata0:0.fileName = `"$IsoPath`""
    'sata0:1.present = "TRUE"'
    'sata0:1.deviceType = "cdrom-image"'
    "sata0:1.fileName = `"$discIso`""
    'ethernet0.present = "TRUE"'
    'ethernet0.connectionType = "nat"'
    'ethernet0.virtualDev = "e1000e"'
    'ethernet0.addressType = "generated"'
    'usb.present = "TRUE"'
    'ehci.present = "TRUE"'
    'sound.present = "FALSE"'
    'tools.syncTime = "TRUE"'
    'isolation.tools.copy.disable = "FALSE"'
    'isolation.tools.paste.disable = "FALSE"'
    'isolation.tools.dnd.disable = "FALSE"'
)
if ($toolsIso) { $lines += @('sata0:2.present = "TRUE"', 'sata0:2.deviceType = "cdrom-image"', "sata0:2.fileName = `"$toolsIso`"") }
Write-Vmx $lines

$info = @(
    "$name",
    "Built $(Get-Date -Format 'yyyy-MM-dd HH:mm')",
    '',
    "Competition user (signs in by itself): rmorgan  password: C0balt-Ridge!2026",
    "Built-in Administrator password: $adminPw",
    '',
    'Revert to the snapshot "Practice - clean" whenever you want a fresh image.'
)
Set-Content -LiteralPath (Join-Path $VmFolder 'build-info.txt') -Value $info

# --- Install and build ---------------------------------------------------------------------

Say 'Starting the VM. Windows installs by itself, then the practice image builds (30-60 minutes).'
& $vmrun -T ws start $vmx gui | Out-Null
if ($LASTEXITCODE) { Say 'vmrun could not start the VM. Open the .vmx in VMware Workstation and power it on; it builds by itself.' Red; exit 1 }

if (-not $toolsIso) {
    Say 'Without VMware Tools this script cannot tell when the build is done.' Yellow
    Say 'When the VM signs in as rmorgan and the desktop shows the README and Scoring Report, shut it down,' Yellow
    Say 'remove the CD/DVD drives in VM > Settings, and take a snapshot named "Practice - clean".' Yellow
    exit 0
}

Say 'Waiting for the build to finish (Ctrl+C stops waiting; the VM keeps building)...'
$start = Get-Date
$state = ''
# 'ready' too: a fast restart can report the sign-in before this loop's next look.
while ("$state" -notmatch 'built|ready') {
    if (((Get-Date) - $start).TotalMinutes -gt 150) { Say 'Still not done after 150 minutes. Look at the VM; when it is finished, take the snapshot yourself.' Yellow; exit 1 }
    Start-Sleep -Seconds 60
    $state = & $vmrun -T ws readVariable $vmx guestVar cpstate
    Write-Host ('  {0:N0} min' -f ((Get-Date) - $start).TotalMinutes)
}
Say 'Built. Waiting for the VM to restart and sign in as rmorgan...'
# rmorgan's first sign-in reports "ready" once the desktop is up. A snapshot taken earlier
# could freeze a half-created profile, so wait for it (up to 20 minutes, then go on anyway).
$t = Get-Date
do {
    Start-Sleep -Seconds 20
    $state = & $vmrun -T ws readVariable $vmx guestVar cpstate
} until ("$state" -match 'ready' -or ((Get-Date) - $t).TotalMinutes -gt 20)
if ("$state" -notmatch 'ready') { Say 'rmorgan did not report signing in within 20 minutes; shutting down anyway.' Yellow }
Start-Sleep -Seconds 30   # let the sign-in finish its first-run work

Say 'Shutting down to take the clean snapshot...'
# A clean shutdown needs VMware Tools running in the VM; keep asking. Power off hard only as a last resort.
$t = Get-Date
while ((& $vmrun list) -match [regex]::Escape($vmx)) {
    $mins = ((Get-Date) - $t).TotalMinutes
    if ($mins -gt 15) { Say 'The VM would not shut down cleanly; powering it off.' Yellow; & $vmrun -T ws stop $vmx hard | Out-Null }
    else { & $vmrun -T ws stop $vmx soft | Out-Null }
    Start-Sleep -Seconds 30
}
# Take out the build disc (it holds setup.ps1, the answers) and the other discs.
$cfg = Get-Content -LiteralPath $vmx -Encoding UTF8 | Where-Object { $_ -notmatch '^sata0:[0-2]\.' }
$cfg += @('sata0:0.present = "TRUE"', 'sata0:0.deviceType = "cdrom-raw"', 'sata0:0.startConnected = "FALSE"', 'sata0:0.autodetect = "TRUE"', 'sata0:0.fileName = "auto detect"')
Write-Vmx $cfg
Remove-Item -LiteralPath $buildDir -Recurse -Force -ErrorAction SilentlyContinue

& $vmrun -T ws snapshot $vmx 'Practice - clean' | Out-Null
if ($LASTEXITCODE) { Say 'Could not take the snapshot; take it in VMware (VM > Snapshot > Take Snapshot).' Yellow }
else { Say 'Snapshot "Practice - clean" taken.' Green }
& $vmrun -T ws start $vmx gui | Out-Null
Say "Done. The VM is starting. Details are in $(Join-Path $VmFolder 'build-info.txt')." Green
