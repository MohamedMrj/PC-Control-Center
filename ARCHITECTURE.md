# Architecture

## Principles

- Native and lightweight: Windows PowerShell 5.1 and Windows Forms. No Electron, web server, Node or Python runtime, database or resident service.
- Long operations run in a **child powershell.exe worker**, so the UI never blocks. The UI polls the worker's output every 1.2 s.
- Engines are plain scripts with functions, so they can be tested without the UI.
- User data lives outside the repository: `Logs\`, `Archives\`, `Configuration\`, `Inventory\` under `%LOCALAPPDATA%\SystemManagement`.

## Components

| File | Role |
|---|---|
| `Dashboard.ps1` | UI: shell (sidebar, page header, status bar), pages, Home dashboard, dialogs, task runner, Help viewer |
| `Engine\UiKit.ps1` | Light/dark palettes, theme application by control role (`Control.Name`: primary, danger, nav, card, muted...), cards, KPI tiles, GDI+ charts (donut, bars, stacked bars, line) |
| `Engine\Common.ps1` | Settings, volume identity (Win32), drive snapshots, path validation, JSON helpers, app inventory, folder index of a storage check (compiled `PCC.FolderIndex`), storage-check retention (`Get-AuditPrunePlan`, `Remove-AuditRuns`) |
| `Engine\Worker.ps1` | Worker script wrapper, completion marker, stderr/CLIXML filtering, outcome rules, cancellation |
| `Engine\Projects.ps1` | Project discovery, type/Git/size analysis, verified archive, guarded removal, verified restore |
| `Engine\Project-Manager.ps1` | CLI entry for project actions (used by the worker; usable from a terminal) |
| `Engine\Junk.ps1`, `Engine\Clean-Junk.ps1` | Everyday junk: current user's Temp folder (age limit, links never followed, files in use skipped) and the Recycle Bin. `Clean-Junk.ps1` is the worker entry point (Preview / Clean) |
| `Engine\Packages.ps1`, `Engine\List-Packages.ps1` | Read-only package inventory (dist-info, package.json, extension and NuGet folders, pipx, pip --user, conda), version comparison, usage list, on-demand sizes; never runs a package tool, no network code |
| `Engine\PackageActions.ps1`, `Engine\Package-Action.ps1` | Update/uninstall one package through uv, pipx, pnpm or npm: plan (read-only), run, verify by re-reading folders. Never deletes files itself; the worker re-validates everything |
| `Engine\PackagesOnline.ps1` | Optional single-package version lookup (pypi.org / registry.npmjs.org); only used by the Check online button after confirmation |
| `Engine\Scripts.ps1`, `Engine\Run-Script.ps1` | Fixed catalog of Scripts-page tools (id, group, risk, admin flag, description, command, body). `Run-Script.ps1` runs one entry by exact id, in the background worker or, for administrator scripts, in an elevated console with a transcript in `Logs\Scripts` |
| `Engine\Wifi.ps1`, `Engine\Wifi-Action.ps1` | Read-only Wi-Fi analysis: `netsh wlan` parsers (English and Swedish), channel congestion and advice, profile security rules, ping statistics, subnet sweep list. `Wifi-Action.ps1` is the worker entry point and writes `WifiResult.json` (title, verdict, columns, rows) for the page grid |
| `Engine\Check-Installed.ps1` | Worker entry run before every install (1.13.1): read-only `winget list --id <ID> --exact` (`Get-WingetInstalledInfo`), writes `Installed.json`. The dashboard then confirms the install, or shows "Already installed" with Update / Show in list / Uninstall |
| `Engine\Search-Apps.ps1` | Worker entry for Apps, Search: read-only `winget search` in the winget source, writes `SearchResults.json` with exact ids for the result's Install... and Details |
| `Engine\StartupManager.ps1`, `Engine\Startup-Action.ps1` | Startup entries (Run keys, Startup folders) and their StartupApproved flag. `Startup-Action.ps1` turns one entry (`-Scope -Kind -Name`) or several (`-Entry 'Scope|Kind|Name',...`) off or on and verifies each |
| `Engine\StartupSystem.ps1` | The other ways to start with the PC (1.16.0): services, startup and sign-in tasks (Task Scheduler COM), Store app startup tasks, policy Run entries. `Get-StartupReport` combines all sources and names the ones that failed. `Get-ServiceProtection` decides which services are view only; `Set-ServiceStartupState` switches Automatic and Manual. Services set to Manual are remembered in `HKLM\SOFTWARE\PC Control Center\StartupServices`, so they stay listed as Off |
| `Engine\AutoStart.ps1` | Start with Windows: the app's own entry in the user's Run key (`Test-AutoStart`, `Set-AutoStart`) |
| `Engine\FileIndex.ps1` | Find files (1.14.0), compiled C# in namespace `PCC`: `FileSearchIndex` (build with FindFirstFileEx, carry-forward of unreadable folders, binary save/load, in-memory search with the query syntax), `IndexJob` (background build or load), `IndexOverlay` (live changes, thread-safe) and `IndexWatcher` (FileSystemWatcher per root). `Get-FileIndexPath`, `Get-FileIndexRoots` |
| `Engine\Build-FileIndex.ps1` | Separate-process index build, used elevated by **Index protected folders too...**: drive roots only, output only `Logs\Index\FileIndex.bin` |
| `Engine\Help.ps1` | Parses `Docs\Handbook.md` into sections and commands; maps tabs to topics |
| `Engine\Audit-PC.ps1` | Read-only storage audit (full, or `-LocalOnly` for C: only) |
| `Engine\Cleanup-PC.ps1` | Guarded deletion of one regeneratable dependency folder |
| `Engine\Install-Tracked.ps1` | Winget install/uninstall/upgrade with before/after snapshots. `-Action upgrade` reads the installed version before and after and writes the outcome (`Get-UpgradeOutcome`) |
| `Engine\Winget.ps1` | Plain-language winget exit codes; language-independent table parser (`ConvertFrom-WingetTables`: columns from the header row above the dash rule); `Get-WingetUpgrades` (rows with Id, Version, Available, Section Normal/Explicit/Pinned, Unknown, InAll, Selectable, Note); `Get-WingetInstalledVersion` |
| `Engine\Update-Programs.ps1` | Worker entry for Update selected / Update all: re-reads the update list, refuses ids that left it, runs ids one at a time through Install-Tracked, writes `UpdateResult.json` |
| `Engine\Problems.ps1`, `Engine\ProblemCatalog.ps1`, `Engine\ProblemSet.ps1`, `Engine\Check-Problems.ps1`, `Engine\Fix-Problems.ps1` | Fix problems page (1.17.0). `Problems.ps1`: facts cache, undo records, PATH and file helpers, scan and fix runner. `ProblemCatalog.ps1`: the fixed list of problems. `ProblemSet.ps1` loads both and what they need. The last two are the worker entry points (check only; fix or undo) |
| `Engine\Updates.ps1`, `Engine\Check-Updates.ps1`, `Engine\Update-Selected.ps1` | Updates page (1.15.0): combined list of winget and package updates (`Get-AllUpdates`, cached in `Logs\Checks\Updates.json`), the quiet check's worker entry, and the worker entry that applies chosen ids. Batches per place: `Get-PackageBatchPlan` / `Invoke-PackageBatchUpdate` in `PackageActions.ps1` |
| `Engine\Optimize-Windows.ps1` | One-time Windows debloat/privacy script (elevated, hidden; output shown in the app) |
| `Engine\AppUpdate.ps1` | Is there a newer release of the app itself? Run by `Check-Updates.ps1`, saved in `Logs\Checks\AppVersion.json` |
| `Engine\Profiles.ps1`, `Profiles\*.json` | Configuration profiles (1.18.0): checked, portable settings only; offered in the welcome window, saved and loaded in Settings |
| `Engine\Requirements.ps1`, `Engine\Install-Requirement.ps1` | Start-up check for App Installer (winget) and its installation after consent: register, or download from Microsoft, check the signature, `Add-AppxPackage` |
| `Engine\ShellLink.cs` | Unicode `.lnk` files, used by the app and the setup program |
| `Launcher\Setup.cs`, `New-SharePackage.ps1` | The one-file setup program (the app is embedded as `payload.zip`) and the build of everything that is shared |
| `Import-History.ps1` | Copies v1.0/1.1 history from `D:\SystemManagement` |
| `Launcher\Launcher.cs`, `Launcher\Build-Launcher.ps1` | Build `PC Control Center.exe`, a Windows-subsystem launcher with no console window. It starts powershell.exe with CreateNoWindow and reports a failed start with a dialog and a log. Build output, not committed |

## Results you can act on (1.12.0)

```
engine writes rows + stable ids to the task folder (Upgrades.json, SystemHealth.json, Leftovers.json ...)
Start-Task(..., showResult, resultActions)          resultActions: param($taskFolder) -> spec or $null
timer on success -> spec = & resultActions $folder -> Show-ResultViewer title text html verdict tone spec
                                                    -> Set-ActivityResult (Activity: "Actions for this result...")
spec = @{ Hint; Columns; Rows=@(@{Id; Values; Checked; Selectable; InAll}); Actions=@(@{Text; Kind; Needs; Run; Close}) }
   Kind  change (orange) | danger (red) | open (neutral)      Needs  selection | one | all | none
viewer: page (inert HTML) + DataGridView with a Pick checkbox column + buttons in the bottom bar
click change -> window closes -> Run(ids): confirmation (exact commands) -> ONE worker task -> engine re-validates
```

1.13.0 adds three sources of action specs. Apps search runs `Engine\Search-Apps.ps1`, which writes `SearchResults.json` (`ConvertFrom-WingetSearchText`, columns by position from the header). The Startup programs builder (`Get-StartupActionSpec`) reads the live list with `Get-StartupEntries` when the result opens, so the rows show the current state; the catalog script itself stays read-only. The clean-up previews (junk, dev caches, duplicates) call `Show-ActionResult` from their success handler and keep the preview in `$script:junkPlan`, `$script:devCachePlan` or `$script:dupScan` until it is used once. Chosen duplicate groups are written to `ChosenGroups.txt` next to the scan result (`-HashesFile`), because hundreds of ids do not fit on a command line.

`ResultView.ps1` stays a pure text-to-HTML renderer; actions never read display text. Catalog scripts save rows with `Save-CatalogResult` (Run-Script passes `-ResultFolder`); `$script:resultActionBuilders` in the dashboard maps a catalog id to its builder. Open actions go through `Open-WindowsTool`, a fixed list.

## Find files (1.14.0)

```
first visit: IndexJob.StartLoad(FileIndex.bin) --done--> search at once --> StartBuild(roots, loaded index) if older than 10 min
             (no file: StartBuild(roots, null))                                  (folders it cannot read: copied from the loaded index)
build done:  overlay.ClearBefore(job.StartedUtc); IndexWatcher started once per set of roots; search again
typing:      200 ms debounce -> index.Search(query, kind, sort, 1000, overlay) -> DataTable bound to the grid
poll 700 ms: finished jobs | reload after the elevated build | overlay.RebuildRequested (new or moved folder:
             10 min; Stale after a watcher overflow: 2 min) | new live events re-run the open search (max every 5 s)
```

- **Memory layout.** Parallel lists hold Names, Parents (parent index; parents always come before their children), Flags (Dir, Root, Carried, Link), Sizes and Times. Folder paths are computed once (`PrepareSearch`), so a file's path is its folder path plus its name. Half a million entries take about 130 MB. During a rebuild the old index stays searchable, so there are briefly two.
- **Search.** One linear pass over the names with AND terms, which stays under 250 ms for 500,000 names. Rows beyond `max` are counted but not returned. The sort covers every match, so the grid's column headings drive the sort box instead of sorting the 1,000 rows shown.
- **Overlay.** It keeps `added` (path to entry), `shadowed` (an index entry replaced by a newer one) and `deleted` (paths; a deleted folder hides everything under it). Watcher events arrive on pool threads, so every access holds a lock. `ClearBefore` drops what a finished rebuild already contains, but keeps a rebuild request made after that rebuild started.
- **Elevation.** The dashboard never elevates itself. `Start-ElevatedTask` runs `Build-FileIndex.ps1`, and when it succeeds the page reloads the file. A normal refresh that is running when the button is pressed is cancelled, and no automatic refresh starts while the elevated task runs, so the administrator scan is not overwritten.

## Updates (1.15.0)

```
$updPoll (1.5 s) -> Step-UpdateCheck -> Test-UpdateCheckDue (start: >30 min old; open: every 3 h; failed: 30 min later)
                 -> Start-WorkerProcess Check-Updates.ps1 in Logs\Checks\UpdateCheck   (NOT $script:task: buttons stay usable)
                 -> Read-UpdatesCache -> Show-Updates, Refresh-Home
Update selected  -> confirmation -> ids to Logs\Checks\ChosenUpdates.json -> Start-Task Update-Selected.ps1
                 -> UpdateResult.json -> Show-UpdateSummary; Request-UpdateRecheck looks again when the task ends
```

A check never starts while a task runs, and a check that was running when an update starts is dropped, because its answer would be out of date. npm's `wanted` is the newest version package.json allows; pnpm's `wanted` is only the lockfile version, so pnpm is asked with `--compatible` and its `latest` is used. `npm outdated` exits with 1 when it finds something. Read `Invoke-DevTool`'s `Out` for JSON, because `Text` also contains stderr.

## Fix problems (1.17.0)

```
$updPoll -> Step-ProblemCheck (last check >24 h ago) -> Start-WorkerProcess Check-Problems.ps1   (read-only, NOT $script:task)
         -> Logs\Checks\Problems.json -> Show-Problems, Refresh-Home
Fix      -> confirmation -> Fix-Problems.ps1 -Key 'id|target',... as the user -> then one elevated run for the administrator ones
         -> FixResult.json per run -> Complete-ProblemRun -> new check
Undo     -> the same two steps with -Undo 'User|record',...
```

- **One catalog entry = `New-Problem`** with `Find` (returns findings, reads only) and `Fix` (gets one finding). `Mode` is `auto` (as the user), `admin` or `open`. To add a problem, add one entry; the page, confirmation, worker and tests pick it up.
- **Keys are `id|target`.** The worker runs `Find` again and acts only on a target that `Find` returns now, so a key can never point a fix at something else.
- **`Find` that does not apply calls `Skip-Check`** (shown as *Not on this PC*). An error is shown as *Could not check*, never as fine.
- **Undo records** are in the registry: `HKCU\Software\PC Control Center\Fixes` and, for administrator fixes, the same key in HKLM, where only administrators can write. Change settings through `Set-FixReg`, `Set-FixService` or `Set-PathText`, which write the record first.

## Navigation history

`$tabs.SelectedIndexChanged` pushes the previous page onto `$script:navHistory` (max 20, no repeats). `Go-Back` (header button, Alt+Left, the mouse back button through the `PCC.BackButtonFilter` message filter) opens the newest reachable entry; `Test-PageReachable` skips advanced pages in simple mode. Tasks remember `OriginTab`, and Activity's **Back to <page>** returns there.

## Simple and advanced mode

Pages are grouped in the sidebar by `Build-Nav`. Entries marked advanced (History, Developer, Dev tools, System, Activity) are hidden by `Set-AdvancedMode` unless `ShowAdvanced` is true in Settings.json. Page and tab names (`TabPage.Text`) stay the same in both modes, because Help topics, F1 and the smoke test use them. Only the sidebar entries are hidden.

## UI shell

Pages are `TabPage`s in a `TabControl` whose tab strip is hidden. The control is placed inside a host panel and offset by its `DisplayRectangle`, so its border is never visible. The sidebar buttons select pages, and `Update-Nav` sets the active item, icons and page title. Charts are double-buffered panels that redraw from `Tag.Data` (`Set-ChartData`). Data for Home comes from live drive identity, completed audits (the Folders.csv of the latest audit is cached), the project index, cleanup candidates and archive records. `Apply-AppTheme` re-themes everything at runtime, and the choice is stored as `Theme` in Settings.json.

## Task flow

```
UI button -> Start-Task(label, command, onSuccess)
          -> New-RunFolder Logs\Dashboard\Task-*      (Output.txt, Errors.txt)
          -> Start-WorkerProcess: powershell.exe -EncodedCommand <wrapper>
               wrapper: try { & { command } 6>&1 ; code=0 } catch { stderr } finally { WorkerExitCode.txt }
UI timer  -> Read-TaskLog / Read-TaskErrors (drops progress-only CLIXML, keeps everything else)
          -> on exit: Get-WorkerOutcome(exitCode, marker, cancelled) = Succeeded | Failed | Cancelled | Unverified
          -> onSuccess(taskFolder) only when Succeeded (e.g. read Preflight.json, show confirmation)
```

Engines that return objects must report progress with `Write-Host` (information stream, merged by `6>&1`), never `Write-Output`. Pipeline output would end up in the return value.

## External drive identity

`Configuration\Settings.json` → `ExternalDrive {Letter, Label, VolumeGuid, SerialNumber}`. `Get-VolumeIdentity` uses `GetVolumeNameForVolumeMountPoint` and `GetVolumeInformation` (about 30 ms, against about 1.3 s for `Get-Volume`). `Test-ExternalDrive` requires both GUID and serial to match once the drive is registered, and is cached for 5 s for UI refreshes. Destructive and archive paths always re-check uncached (`-NoCache`, `Assert-ArchiveVolume`). Until the drive is registered, the v1.2 label+size rule is used for read-only features, and archiving is refused.

## Project archive design

```
Preflight (read-only) -> Archive: Get-TreeListing -> Copy-TreeVerified to <ArchiveRoot>\.pcc-staging-<id>
                         (hash while copying, write-through + flush, re-read and re-hash every file,
                          count check) -> source unchanged? -> Files.tsv written -> rename to final name
                      -> record: Archives\<id>\Manifest.json + Files.tsv (mirror: <ArchiveRoot>\.pcc-manifests\<id>)
Remove local copy     -> re-hash archive vs manifest -> rename C: folder to .pcc-deleting-<id> (in-use check)
                         -> re-hash local files vs manifest (+ excluded folders unchanged since archiving)
                         -> on any mismatch rename back; else Remove-TreeNoFollow
Restore               -> archive vs manifest listing -> Copy-TreeVerified (hash must equal manifest) -> rename
```

`Files.tsv` holds one line per entry: `F<TAB>length<TAB>utcTicks<TAB>sha256<TAB>relpath` or `D<TAB><TAB><TAB><TAB>relpath`. Windows names cannot contain tabs. JSON is not used for the file list, because ConvertTo-Json is very slow on 100k+ objects in PS 5.1.

## Windows PowerShell 5.1 pitfalls (do not reintroduce)

1. `ConvertFrom-Json` may return an array as one object: enumerate with `foreach` (`Read-SnapshotRows`, `ConvertFrom-JsonArray`).
2. Redirected progress/information streams arrive as CLIXML on stderr: filter progress-only CLIXML and keep everything else (`Read-TaskErrors`).
3. `Process.ExitCode` is sometimes unavailable: use the explicit completion marker.
4. `@($obj.GenericListProperty)` and enumerating nested hashtable keys inside compiled functions can throw *"Argument types do not match"*: use `.ToArray()` and lists of records.
5. StrictMode 2 is active (set by Common.ps1): `$null.Prop` throws, so use `Get-ErrorText` for exceptions. `(Measure-Object -Sum).Sum` on empty input throws, so use `Get-Sum`.
6. Native stderr with `$ErrorActionPreference='Stop'` raises NativeCommandError: run git via `Invoke-NativeCapture`.
7. BOM-less scripts are read as ANSI: keep `.ps1` files ASCII-only, and read the handbook explicitly as UTF-8.
8. Parsing numbers from grid cells: use InvariantCulture. The user's culture uses a decimal comma.
9. Under StrictMode, `$hashtable.MissingKey` throws: read optional fields with `Opt`.
10. `Sort-Object X` on hashtables does nothing, and the sort is unstable, so the order gets scrambled: use `Sort-Object { $_.X }`.
11. `Control.DrawToBitmap` does not render RichTextBox content (relevant for screenshot tests).
12. A hidden worker console is 120 columns wide, and PowerShell hard-wraps longer lines when stdout is redirected to a file. `New-WorkerScript` widens the buffer to 512 columns. Keep `Out-File -Width 512` in the elevated path for the same reason.
13. The worker's `Output.txt` and `Errors.txt` are written in the console code page (OEM, for example 850), not ANSI. Read them with `Read-TaskLog` / `Read-TaskErrors` (they use the `OutputCodePage.txt` the worker records), never with `Get-Content`.
14. Windows PowerShell's `Format-Table` dashes are only as long as the header, and number columns are right-aligned, so a value can start left of its dashes. `Get-ResultColumnBounds` finds the real boundary in the blank gap between dash runs.
15. PowerShell resolves variables dynamically: an event handler (the task timer, a click) that runs while a modal window is open sees that window's function locals first. A parameter named `$status` in the results window once hid the status-bar label from the timer ("The property 'Text' cannot be found"). The timer and helpers use `$script:status`; do not give dialog functions parameters or locals named after script-level controls (a test checks `$status`).
16. `'a|b'.Split([char]'|', 3)` does not limit the parts to 3: PowerShell binds `Split(params char[])` and reads 3 as a second separator character. Use `.Split([char[]]@('|'), 3)` (a test checks `Startup-Action.ps1`).
