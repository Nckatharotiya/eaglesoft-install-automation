# Eaglesoft install automation (UI automation, not silent install)

A PowerShell script plus a `.bat` launcher that installs Patterson Eaglesoft on a
fresh Windows workstation by driving the normal installer windows for you:
launcher, prerequisites (if shown), OS warning, license key entry, Install, Finish.

**Read this first, because the name matters:**

- This is **not** a silent or unattended MSI install, and it is not Patterson's
  `ESSilentInstall`. The real installer runs on screen and the script clicks it.
- It needs a **real logged-in, unlocked desktop**. Session 0 and most RMM
  "run as SYSTEM" jobs cannot see the installer windows, so the script refuses
  to run there instead of hanging.
- **Fresh installs only.** If Eaglesoft is already in Programs and Features it
  stops. Repair, upgrade and uninstall screens are different, and blind clicks
  there can damage a working install.
- Tested by the author on **EaglesoftSetup 21.00.18**. Other versions may use
  different window titles or button text, and the script matches those exactly.
  Test on one PC first.
- It does **not** configure your database/server connection, printers, imaging,
  or log in to Eaglesoft. After it finishes, reboot and do a real login yourself.

You need your own valid Eaglesoft license and your own copy of the setup file.
No installer, license key, or office path is included here. Not affiliated with
or supported by Patterson.

## Use it

1. Put `Run-Eaglesoft-Install.bat` and `Install-Eaglesoft.ps1` in the same folder.
2. Edit the two variables at the top of the `.bat`:

   ```bat
   set "EAGLESOFT_SETUP_PATH=\\YourServer\Share\EaglesoftSetup_21.00.18.exe"
   set "EAGLESOFT_LICENSE_KEY="
   ```

   Leave the key blank and you will be prompted with hidden input. That is the
   recommended way. A key typed into the `.bat` is plain text, so never share,
   email or commit that file afterwards. The key is never written to the log and
   never passed on a command line.

3. Log in to the PC with an account that is a local administrator **and** can read
   the setup share. Entering a different admin's credentials at the UAC prompt can
   lose access to the network share.
4. Run the `.bat`, read the warning, type `YES`.
5. Do not touch the mouse or keyboard, lock the screen, or switch users until it
   finishes. UI automation breaks if focus moves.

Optional: `REBOOT_AFTER_INSTALL=1` in the `.bat` clicks Yes if the installer asks
to reboot. The default is `0`, no reboot.

Check the setup without installing anything:

```powershell
$env:EAGLESOFT_SETUP_PATH = '\\YourServer\Share\EaglesoftSetup_21.00.18.exe'
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install-Eaglesoft.ps1 -DryRun
```

## What it checks

Before installing: the path is a readable `.exe`, the session is interactive,
you are an administrator, Eaglesoft is not already installed, and no Eaglesoft or
setup process is running. It does not kill processes.

After installing: Eaglesoft is present in Programs and Features, and the PC does
not look like a server / single-user install (Patterson server services or a local
`C:\Eaglesoft\Data\PattersonPM.db`). That second check matters: this script does
not choose the install type, it accepts the screen the installer presents, so a
wrong-type install is reported loudly with exit code `2` instead of passing quietly.

Logs go to `C:\ProgramData\Eaglesoft-Install-Automation\Logs\`.

Exit codes: `0` installed, `1` failed or refused, `2` installed but wrong type.

## If it stops on a step

Each step waits for one exact window and then times out with the step number in the
log. That usually means your version shows a different screen, a screen this script
expects never appeared, or focus was taken away. Do not just re-run it over a
half-finished install: check Programs and Features and the installer logs first,
and finish or remove that install properly.

Issues and pull requests welcome, especially window titles from other versions.
Please remove office names, server names, paths and keys from anything you paste.
