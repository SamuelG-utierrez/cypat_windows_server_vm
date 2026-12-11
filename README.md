# CyberPatriot Windows Server practice VM

Builds a state/semifinal-level CyberPatriot practice image of **Windows Server 2022** in VMware. You get a README on the desktop, forensics questions and a Scoring Report that updates every minute, the same way a competition image works.

| Image | Scored issues | Forensics questions | What it is |
|---|---|---|---|
| `Combined` (default) | 85 | 8 | Both in one: the domain controller for `cobaltridge.local` also runs the company website and the vendors FTP site. Every issue from both images, with the shared ones once |
| `Standalone` | 75 | 4 | Web and file server: IIS website, IIS FTP site for vendors, SMB shares, local users |
| `DomainController` | 79 | 4 | Active Directory domain controller with DNS and Group Policy |

Both images also have penalties for breaking critical services or removing authorized users. If a single issue can't be planted on your VM, it is left out of the score rather than counted as free points.

> **Spoilers:** `setup.ps1`, `scoring.ps1`, `tests/solve.ps1` and everything in `spoilers/` give the answers away. Build the VM without reading them.

## One command (recommended)

On your Windows PC with **VMware Workstation Pro 17 or newer** (free for personal use; 26H1 works too):

1. Download this repository from GitHub (**Code > Download ZIP**) and extract it.
2. Open PowerShell in the extracted folder and run one of these:

```bash
powershell -ExecutionPolicy Bypass -File .\build-vm.ps1
```

That builds the combined image. Add `-Role Standalone` or `-Role DomainController` to build just one half instead.

That's it. The script:

1. downloads Microsoft's free 180-day Windows Server 2022 evaluation ISO (about 5 GB) to your Downloads folder, unless you pass `-IsoPath <file>`
2. creates the VM in `Documents\Virtual Machines\CyberPatriot Practice - <Role>` (2 CPUs, 4 GB memory, 60 GB disk, NAT network)
3. installs Windows Server 2022 Standard (Desktop Experience) with no questions asked, then VMware Tools
4. builds the practice image inside the VM (the combined and domain controller images restart once part-way through)
5. powers the VM off, takes out the build disc (it holds the answers) and takes a snapshot named **Practice - clean**, then starts the VM

It takes 30 to 60 minutes; you can watch it in VMware. Passwords are saved in `build-info.txt` next to the VM.

## Practicing

- The VM signs in as the competition user **rmorgan** (password `C0balt-Ridge!2026`, also in the README on the desktop).
- Read **CyberPatriot README** on the desktop, answer the **Forensics Question** files, then secure the server.
- **Scoring Report** on the desktop refreshes every minute.
- To start over, revert to the **Practice - clean** snapshot (VM > Snapshot > Revert to Snapshot).
- The evaluation license lasts 180 days. Rebuilding gives you a new one.

### Issues for the other tools

Besides what `harden.ps1` fixes, the image has issues that need the toolkit's other tools: outdated programs and a missing Windows update (`updates.ps1`), things only the reports point out (`reports.ps1`), and forensics questions that the forensics menu answers (`forensics.ps1`). New builds include them.

To add them to an image you built before they existed:

1. Revert to **Practice - clean** and start the VM (it needs internet access for the old installers).
2. Copy `vm\extras.ps1` and the new `scoring.ps1` from this repository into one folder in the VM, for example `C:\extras`.
3. In **Windows PowerShell (Admin)** in the VM:

   ```powershell
   powershell -ExecutionPolicy Bypass -File C:\extras\extras.ps1
   ```

   It installs the old programs, plants the rest, adds four forensics questions, updates the scoring and deletes itself (it holds answers).
4. Check the **Scoring Report** still says 0 points, shut the VM down, delete the old **Practice - clean** snapshot and take a new one with the same name.

## Without build-vm.ps1

If you already have a Windows Server 2022 VM (fresh install, Desktop Experience, signed in as Administrator):

1. Copy `setup.ps1` and `scoring.ps1` into the VM, in the same folder (for example `C:\Setup`).
2. Open PowerShell **as Administrator** in the VM and run:

```bash
powershell -ExecutionPolicy Bypass -File C:\Setup\setup.ps1 -Role Combined
```

3. Type `BUILD` when asked. The combined and domain controller images also ask for the Administrator password, because they restart once and sign back in by themselves.
4. When the VM restarts and signs in as rmorgan, delete `C:\Setup` (the answers are in it) and take a snapshot.

## Notes

- Only run `setup.ps1` inside a throwaway VM. It makes the machine deliberately insecure. Keep the VM on NAT or host-only networking.
- The scoring engine lives in `C:\CyberPatriot` and runs as the scheduled task **CyberPatriot Scoring Engine**. Deleting either ends scoring, just like on a real image.
- The README's user list can be pasted straight into `users.txt` for the hardening toolkit's `-UsersFile`.

## Testing

The **Test the practice image** workflow (Actions tab, run by hand only) builds the standalone image on a GitHub Windows runner. It checks that the image starts at 0 points with at least 45 issues and no penalties. Then it runs the spoiler solver and checks that every issue and forensics answer scores, and that stopping IIS gives the penalty. The combined and domain controller images restart part-way through, which a GitHub runner can't do, so they are tested in VMware only.
