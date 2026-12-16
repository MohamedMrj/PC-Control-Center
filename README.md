# PC Control Center

Storage, software and project management for Windows 10 (1809 or newer) and Windows 11. It has a native Windows Forms dashboard over PowerShell 5.1 engines. There is no service, no web server, no Node/Python dependency and no database.

**Version:** 1.19.0. **New users:** [Docs/Setup-Guide.html](Docs/Setup-Guide.html). **User guide:** [Docs/Handbook.md](Docs/Handbook.md), also in the app's **Help** tab (F1).

## Run
On the first start, a short setup window asks a few questions (all optional, all changeable in Settings). It appears only on a fresh install.


Double-click **`PC Control Center.exe`**, or use the desktop shortcut (Settings → **Create desktop shortcut** creates or updates it). `Launch Dashboard.cmd` does the same thing. The external drive D: is optional.

`PC Control Center.exe` is a 100 KB launcher built on this PC from `Launcher\Launcher.cs`. It is a Windows program, not a console one, so no terminal window appears. It starts Windows PowerShell 5.1 hidden and shows an error dialog (logged to `Logs\Dashboard\Launcher-last-error.txt`) if the dashboard fails to start. It is a build output and is not in Git. To rebuild it after a fresh copy or a launcher change:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\SystemManagement\App\Launcher\Build-Launcher.ps1"
```

The build uses the C# compiler that ships with the .NET Framework in Windows. Nothing is downloaded or installed.

## Layout

```
%LOCALAPPDATA%\SystemManagement\
  App\                         <- this repository (application code + docs + tests)
    Dashboard.ps1              UI
    Engine\                    engines (see ARCHITECTURE.md)
    Docs\Handbook.md           PC Management Handbook (shown in Help)
    Tests\                     Pester 3.4 tests + UI smoke test
  PC-Control-Center-v1.2.0\    previous release, kept untouched as a fallback
  Logs\  Archives\  Configuration\  Inventory\   user data (never in Git)
```

## Dependencies

None to install. The app uses components that ship with Windows 11 (Windows PowerShell 5.1, .NET Framework 4.x, Windows Forms, Pester 3.4.0 for tests). Optional tools are used only if present: git, winget, uv, npm/pnpm, code, wsl. Nothing is installed globally, and no environment variable or PATH entry is changed, except by the explicit **Development → Set offline-safe C: paths** button and by the fixes you confirm on the **Fix problems** page.

## Storage it uses

- Application: about 0.3 MB of code in `App\`.
- Audits: `Logs\Audits`, about 8 MB per full audit. Settings → **Tidy old storage checks** keeps the 10 newest, the first and named ones.
- Archive records: `Archives\`, one small manifest plus one file list per archived project.
- Project scan cache: `Logs\Projects\ProjectIndex.json`.
- File name index for Find files: `Logs\Index\FileIndex.bin`, about 28 MB for half a million files and folders (names, sizes and dates only). It is created the first time you open Find files and can be deleted at any time; it is rebuilt on the next visit. While Find files has been used, the app takes about 150 MB more memory.

## Remove or recreate

- **Remove the application only:** delete `App\`. Your logs, archive records and configuration stay in the sibling folders. Delete `Archives\` only if you no longer need to verify or restore archives.
- **Remove everything:** delete `%LOCALAPPDATA%\SystemManagement` after copying anything you want to keep. Archived projects on D: are ordinary folders and remain usable.
- **Recreate:** clone or copy `App\` back (it is a Git repository; `git log` shows every change) and run `Launch Dashboard.cmd`.
- **Fall back to 1.2.0:** run `PC-Control-Center-v1.2.0\Launch Dashboard.cmd`. It reads the same logs. It ignores 1.3.0 additions (Archives, Settings.json).

## Sharing with other people

Run `powershell -ExecutionPolicy Bypass -File New-SharePackage.ps1`. It creates the folder `PC Control Center <version>` on the Desktop with:

- `PC-Control-Center-Setup-<version>.exe`: give people this file. It installs to `%LOCALAPPDATA%\SystemManagement\App` for their account; a newer one updates it.
- `PC-Control-Center-Portable-<version>.zip`: the same app without an installer. Unzip it anywhere and open `PC Control Center.exe`.
- `Setup-Guide.html`: send it along.

None of your logs, archive records, settings or history is included, and the build stops if it finds your user name, computer name or registered drive. To offer your own configuration profile to everyone, save it in Settings and put the file in `Profiles\` before building.

Publish the three files as a GitHub release with the tag `v<version>` (for example `v1.19.0`) and mark it as the latest. Installed copies from 1.19.0 on then tell their users about it; other tag formats are ignored.

The files are not signed, so Windows SmartScreen warns on first use and Smart App Control blocks them where it is on. A code-signing certificate is the only real fix.

## License

[PolyForm Strict 1.0.0](LICENSE). You may use the app for free for personal and other noncommercial purposes. You may not sell it, change it or pass on copies; share the [download page](https://github.com/MohamedMrj/PC-Control-Center/releases/latest) instead. It comes without warranty. This short summary does not replace the license text.

The source code is public so that you can see what the app does, but this is not an open source license.

## Documentation

[ARCHITECTURE.md](ARCHITECTURE.md) · [SAFETY.md](SAFETY.md) · [TESTING.md](TESTING.md) · [ROADMAP.md](ROADMAP.md) · [CHANGELOG.md](CHANGELOG.md)

When functionality changes, update the matching section of `Docs/Handbook.md` in the same commit.
