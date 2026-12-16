# Testing

## Automated tests (run before every commit)

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\SystemManagement\App\Tests\Run-Tests.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\SystemManagement\App\Tests\Smoke-Dashboard.ps1"
```

- `Run-Tests.ps1` runs the Pester 3.4.0 suite (in-box with Windows; nothing is installed). It uses Windows PowerShell 5.1, the runtime the app uses. It sets `LOCALAPPDATA` to a temporary folder, so it never touches real logs, settings or archives, and it never uses D:. In archive tests, C: itself is registered as the "external" drive inside a temporary folder.
- `Smoke-Dashboard.ps1` opens the real dashboard against real data, read-only views only. It exercises:
  - F1 help on every page;
  - the project and archive views, every report view, all three comparisons;
  - handbook search and rendered help text;
  - all KPI tiles, chart data and the attention list.

  It then closes itself. Add `-Screenshots <folder>` to save a PNG of every page in the light and dark themes, and review them after UI changes. RichTextBox content (Help text) does not appear in these screenshots; the smoke output checks it instead.

v1.19.2 result: **535 tests passed; smoke test passed** (17 December 2026). The smoke test now also opens every page at six window sizes, from 1440x920 down to 1093x574 (Full HD at 175% scaling), and fails if a list gets too little room (`LAYOUT` lines).

v1.19.0 result: **535 tests passed; smoke test passed** (16 December 2026). New: `Tests\AppUpdate.Tests.ps1` (version comparison, odd answers, offline) and `APPVERSION` in the smoke test (the notice on Home appears and disappears). The real check against GitHub also ran.

v1.18.0 result: **531 tests passed; smoke test passed, also as a fresh install** (16 December 2026). New: `Tests\Setup.Tests.ps1` builds the package and runs the real setup program in a throw-away folder with letters outside the code page: install, start, update, update while in use, refusal of a Git copy, uninstall. The real App Installer download and its signature check ran; the requirements window ran with a fake installer, both succeeding and failing. **Not run:** any other PC, Windows 10, ARM, a PC without winget (the final `Add-AppxPackage`), an administrator prompt from a standard account, SmartScreen and Smart App Control.

v1.17.1 result: **507 tests passed; smoke test passed** (16 December 2026). New in the smoke test: `PROBLEMFOCUS` (the list is filled again with the focus in it and an Open row first); it failed before the fix and passes after it. The owner ran the first real fix (a dead PATH folder): *Fixed*, with an undo record. **Not run:** the administrator prompt of this page.

v1.17.0 result: **507 tests passed; smoke test passed** (16 December 2026). New: `Tests\Problems.Tests.ps1` (the catalog is complete and unique, PATH cleaning keeps everything that is not dead, undo and its refusal, refused ids and rights, services with fakes, dead shortcuts, cache folders, hidden problems). The worker `Fix-Problems.ps1` also ran end to end, with a fix and its undo, against a throw-away registry key. Real machine (read-only): 174 checks in about 10 s, 10 problems found, none that could not be checked. **Not run:** any fix on the real settings of this PC, the administrator prompt of this page, and the repairs that call a Windows tool (printer queue, network reset, Store, disk check).

v1.16.2 result: **480 tests passed; smoke test passed** (16 December 2026). The smoke test now writes two results to a new Activity page and reads the text back (`FIRSTRESULT`); it failed before the fix and passes after it. **Not run:** a real update with 1.16.2.

v1.16.1 result: **480 tests passed; smoke test passed** (15 December 2026). New: `Tests\UnknownVersion.Tests.ps1` (version from the program file, untrusted files ignored, retry with the current folder against a fake winget and a temporary uninstall entry). Real machine (read-only): Battle.net is listed as 2.54.1.18107 and can no longer be ticked. The owner ran real updates from the Updates page and turned Tailscale off on the Startup page; both worked. **Not run:** a real update that needs the install folder.

v1.16.0 result: **473 tests passed; smoke test passed** (15 December 2026). New: `Tests\StartupSystem.Tests.ps1` (protection rules, off and on with a fake service, delayed start, refusals, Store apps, policy entries, failed sources, no stop or delete code). Real machine (read-only): 118 entries in about 1 s, 21 of them shown, including RemoteMouseService. **Not run:** turning a real service off and on with the administrator prompt.

v1.15.0 result: **460 tests passed; smoke test passed** (15 December 2026). New: `Tests\Updates.Tests.ps1` (parsers, failed sources, batches with an uncommitted lockfile, Python conflicts, check timing, `Update-Selected.ps1` end to end with fake tools). Real machine (read-only): the automatic check started by itself in the running app and listed 23 rows in 6 s, and the confirmation for 20 ticked items was opened and cancelled. **Not run:** a real update from the Updates page, and a real sign-in with Start with Windows on.

v1.14.0 result: **442 tests passed; smoke test passed, also with `-FreshInstall`** (11 December 2026). New: `Tests\FileIndex.Tests.ps1` (build, query syntax, save/load, carry-forward of unreadable folders, overlay, watcher, the elevated script's guards, no delete code on the page). The smoke test searches through the real page. With `-FreshInstall` it also builds the real C: index into the temporary profile (8 s, 499,463 items) and finds a new file live. Real machine: `Build-FileIndex.ps1` run without elevation into a scratch folder (3.6 s, 28 MB). **Index protected folders too...** was run by the owner with the real UAC prompt. It took 3.3 s and indexed 545,207 items, against 499,463 without administrator rights. Unreadable folders went from 103 to 8. Real-machine checks of the 1.13.0 actions, run through their engines:
- `Update-Programs.ps1 -Ids astral-sh.uv` updated uv from 0.13.12 to 0.13.14. The result was Succeeded, verified by reading the version back, with an install record. Running it again was Refused ("No longer in the update list"), and nothing ran.
- `Startup-Action.ps1 -Entry 'User|Run|iVCam'` turned the entry off and then on. Both changes were verified by reading them back, and the live list agreed.
- `Clean-Junk.ps1 -Action Clean` without the Recycle Bin removed 5,859 temporary files (1,027 MB), with none skipped. A new preview then found 0 files.

v1.13.1 result: **415 tests passed; smoke test passed** (11 December 2026). New: `winget list` parsing, the already-installed outcome of Install-Tracked against a fake winget (the iVCam case), and `Check-Installed.ps1`. Real machine (read-only): the check reported `e2eSoft.iVCam` installed at 7.4.0 with no newer version, and `VideoLAN.VLC` as not installed. **Not run:** clicking Install for an installed program in the running dashboard, and the Update / Uninstall buttons of the "Already installed" window.

v1.13.0 result: **407 tests passed; smoke test passed** (11 December 2026). New: search parsing and `Search-Apps.ps1` against a fake winget, multi-entry `Startup-Action.ps1` refusals, the duplicate group filter, and source rules for the new actions; the smoke test builds the startup spec from this PC's live list (7 entries, read-only), opens a search result window with fake rows (Install enabled on a good row, disabled on a shortened ID) and checks that no clean-up runs without its preview. Real-machine (read-only): `Search-Apps.ps1` against the real winget for "firefox" parsed 338 rows, all with installable IDs. **Not run:** turning a real startup entry off and on from the result, a real install from search, and real clean-ups through the new tick lists (the clean-up engines are unchanged apart from the duplicate group filter; the confirmation windows were not clicked by automation).

v1.12.0 result: **392 tests passed; smoke test passed** (5 December 2026). New: result actions and the winget update path against a fake winget (see CHANGELOG), the results window with a fake action spec, and Back navigation. Real-machine: the upgrade-list parser and the installed-version read-back were run against this PC's real winget (read-only: 4 updates found; Battle.net marked Unknown and left out of Update all; uv 0.13.12 and the VC++ redistributable read back correctly). The results window with tick list and buttons was captured from the screen and checked. **Not run yet: a real update of one program.** The plan asks to update a harmless one (for example `astral-sh.uv` or `GitHub.cli`) after the owner confirms; record the outcome here when done. Not clicked by automation: the update confirmation window itself and the open actions (they only start Windows tools).

v1.11.1 result: **359 tests passed; smoke test passed** (5 December 2026). New: result-page parsing of nested systeminfo output, right-aligned table columns, status chips and the winget summary line; worker output kept whole (no 120-column wrapping) and decoded in its own code page. Real-machine: every read-only, non-administrator Scripts entry (17) was run through the real worker and turned into a page, and none fell back to loose text. The systeminfo, memory status, optimization advisor and winget pages were rendered in the app's own browser engine (the WebBrowser control, captured from the screen) and checked visually. Not run: clicking through the running dashboard by hand, and the administrator scripts (their 512-character output width was checked with the same command shape without elevation).

v1.11.0 result: **346 tests passed; smoke test passed** (5 December 2026). New: retention (newest 10 of each kind) and the friendly result page converter; the smoke test renders a result page in the real embedded browser (4 table rows read back) and the real retention run trimmed this PC's logs (Dashboard 81 to 12 items, install records 12 to 10, storage checks 20 to 11 including the baseline). The page look was checked in a browser screenshot (dark theme); the embedded Windows browser cannot be screenshotted by the smoke test. Not run: a long real task finishing with the new Activity page being watched by a person.

v1.10.1 result: **326 tests passed; smoke test passed** (5 December 2026). New: winget exit-code handling, the install-folder retry (Battle.net case) against a fake winget, CLIXML text, and a whole-app edge-case suite (empty, null, hostile and extreme input; every script parses; BOM/ASCII rule). Real-machine: preview of the Battle.net install command only. Not run: a real Battle.net install (it needs Blizzard's installer and a Windows permission prompt).

v1.9.0 result: **271 tests passed; smoke test passed** (4 December 2026). New: startup manager (fake registry, folder shortcuts, refusal of unknown names, admin refusal, no-delete source check), speed test against a local HTTP server and with unreachable URLs, RSSI mapping and the WLAN API read. Real-machine: the WLAN API read (RSSI -47 dBm, channel 48, 5 GHz, link 1201 Mbps) and a real speed test. Not run: turning a real startup entry off and on (only fakes; the real list was read), the live graph being watched while the signal moves.

v1.8.1 result: **258 tests passed; smoke test passed** (4 December 2026), including the new results window (text and an HTML report; the embedded browser was checked separately by loading a local file and reading its text, because screenshots cannot capture it). Real-machine runs: all read-only scripts without administrator rights, the Wi-Fi actions (Location off on this PC), and the hidden-elevation wrapper (run without elevation: it correctly writes OK or FAIL and the output file). Not run: an actual UAC elevation, and the administrator scripts themselves.

v1.8.0 result: **255 tests passed; smoke test passed** (4 December 2026). New: signal sample window, Optimize group, the advisor run end to end. The live graph was exercised against the real Windows block (Location off: it stops cleanly with a message) and with synthetic samples; it has not been watched against a live Wi-Fi signal. The advisor was run on the real PC (read-only); the other Optimize scripts were not run.

v1.7.0 result: **251 tests passed; smoke test passed** (4 December 2026). New: script catalog (unique ids, forbidden-command check, refusal of unknown ids and unelevated admin scripts, one read-only script run end to end), Wi-Fi parsers with English and Swedish sample output, channel advice, profile security rules, ping statistics, subnet-sweep limits. Not tested by automation: the administrator scripts themselves (SFC, DISM, chkdsk, restore point, energy report, adapter restart, network reset), the confirmation dialogs, and the Wi-Fi actions against real Wi-Fi data (on the development PC Windows blocked `netsh wlan` until Location services were turned on; the parsers are tested with sample output only).

v1.6.0 result: **223 tests passed in 1.6.1; smoke test passed** (3 December 2026). Real-machine read-only checks: dev storage report, dev cache preview (uv, npm, pnpm), system health check, duplicate scan of the personal folders, package scan (0.2 s, 164 rows; this PC has no pipx, pip --user or conda, so those places are covered by tests only). Update and Uninstall were tested only with fake tools (a real pip, uv, npm or pnpm was never run against real packages). Not clicked by automation: the Update and Uninstall buttons, Who uses it, Measure size and Check online (the online lookup was only tested with a fake fetcher, never against the real internet). Not run on the real machine: the real cache clean-up commands and moving real duplicates to the Recycle Bin (covered by tests with fake tools and a stubbed recycler).
Fresh-install check: `Tests\Smoke-Dashboard.ps1 -FreshInstall` runs the dashboard against an empty temporary LOCALAPPDATA, as on a new PC. The smoke test also restores your Settings.json afterwards, so test runs never change your preferences.


v1.5.0 result: **95/95 tests passed; smoke test passed in both themes** (3 December 2026). Real-machine checks for 1.5.0: junk preview against the real Temp folder (read-only); junk clean in a sandbox with a redirected Temp folder; folder browsing against the real 60,400-folder storage check. The interactive confirmation windows and a real clean-up of the real Temp folder and Recycle Bin were not exercised by automation.

v1.4.0 result: **75/75 tests passed; smoke test passed in both themes** (2 December 2026).

## Real-machine checks done for v1.4.0 (2 December 2026)

| Check | Result |
|---|---|
| Scan → preflight → archive a throw-away project (Git repo with uncommitted file, `.env`, npm deps) to the registered Seagate | Verified, 37 files; `.git`, `.env` and uncommitted file all archived; C: untouched |
| Remove local copy while `cmd.exe` has its working folder inside the project | **Refused**, every file intact, no `.pcc-deleting` folder left |
| Remove with the wrong confirmation name | Refused |
| Remove local copy (nothing open) | Archive and local files re-hashed, then removed |
| Verify archive | 37/37 SHA-256 match |
| Restore to C: | Byte-identical, same `git status` as before archiving |
| Restore again | Refused (target exists) |
| Quick audit (C: only) | Completed in 34 s, scope recorded as Local |
| Desktop shortcut via `PC Control Center.exe` (1.4.1) | Only visible new window is the dashboard; 0 console or terminal windows (checked by enumerating windows during start-up). Failing start: error dialog and log shown |
| Dashboard with the registered drive unreachable (simulated: copied data, drive letter changed) | Starts normally; D: offline; external projects greyed "Drive offline (last scan)"; wrong-letter hint shown |

The test project and its archive were deleted afterwards. Physically unplugging the drive during an operation has not been tested; the code path is covered by the identity checks before every step.

## Coverage

| Area | Tests |
|---|---|
| Fixed bug #1 (JSON arrays) | one-element and multi-element snapshot arrays, invalid rows |
| Fixed bugs #2-#4 (CLIXML, exit code, completion) | real worker processes: success, Write-Host capture, progress-only stderr suppressed, thrown errors kept, non-terminating errors kept, missing marker = Unverified, non-zero exit = Failed |
| Cancellation | worker and child processes stopped, reported as Cancelled |
| Offline external drive | identity accept/reject (wrong GUID, wrong serial, missing volume), offline drive omitted from snapshots (not zero), no run folders on an offline drive |
| Path validation | traversal, sibling prefixes, UNC, junction ancestors |
| Project analysis | type detection, source vs dependency split, credential detection, links not followed, Git porcelain parsing, real Git repository |
| Archive | byte-identical copy, timestamps, read-only attribute, empty folders, manifest on C: and D:, integrity verification |
| Removal guards | wrong confirmation, source changed, archive tampered, folder in use by a process, same-size/same-time content change, case-only rename, excluded folder changed, junction target survives |
| Restore | from archive, no overwrite, archive differs from manifest, external copy, refuses staging and recorded-archive folders |
| Folder index (1.5.0) | drive roots, parent grouping, case-insensitive lookup, header-driven columns, empty index for a missing file |
| Storage check retention (1.5.0) | newest 10 and the baseline kept, named checks kept, fresh unfinished checks kept, non-check folders ignored, refuses paths outside the folder |
| Junk clean-up (1.5.0) | only the user Temp folder allowed, preview deletes nothing, age limit, read-only files, files in use skipped, junctions neither followed nor removed |
| Grid sorting (1.5.0) | size labels sort by their numeric tag, numbers sort numerically, text falls back |
| Find files (1.14.0) | every query filter, sort and row limit, junctions not followed, save/load and damaged files, background jobs, carry-forward of unreadable folders, live overlay and real watcher events, elevated script guards |
| Preflight blockers | unregistered or mismatched drive, links in non-excluded dependencies, dot/space names, destination path length |

## Manual checks still required

Each release should be checked by hand on the real machine:

1. With D: **disconnected**: start the dashboard. It must open normally, with no errors. The D: card says offline, and Projects shows external projects greyed *Drive offline (last scan)*. A quick audit (C: only) completes.
2. With D: connected: **Register external drive**, then **Scan projects**.
3. Archive a small throw-away project from `C:\Development\ActiveProjects`. Check the preflight, the SUCCEEDED result and the Archives view.
4. Open a terminal inside that project, then try **Remove local copy**. It must refuse. Close the terminal and retry; it must succeed.
5. **Copy / restore to C:**, then **Restore dependencies**.
6. Disconnect D: during a long operation (optional, with a throw-away project). The task must fail clearly, and C: must be unchanged.

Not yet automated: the confirmation dialogs themselves (they are UI-only), winget installs, and Optimize-Windows.
