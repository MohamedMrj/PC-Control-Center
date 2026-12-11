# Pester 3.4 syntax. Find files (Engine\FileIndex.ps1): build, search syntax, save/load, carry-forward of
# folders a scan cannot read, live changes (overlay and watcher) and the elevated build script's guards.
# Everything runs on a small tree under TestDrive; the real index in Logs\Index is never touched.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'
$app = Split-Path -Parent $PSScriptRoot
. "$engine\Common.ps1"
. "$engine\FileIndex.ps1"

function New-TestTree([string]$base) {
    foreach ($d in @('Docs\Tax', 'Docs\Old', 'Media', 'Code\src', 'Locked\Inner')) { New-Item -ItemType Directory -Path (Join-Path $base $d) -Force | Out-Null }
    [IO.File]::WriteAllBytes((Join-Path $base 'Docs\Tax\tax return 2024.pdf'), (New-Object byte[] 2048))
    [IO.File]::WriteAllBytes((Join-Path $base 'Docs\Tax\receipt.PDF'), (New-Object byte[] 10))
    [IO.File]::WriteAllBytes((Join-Path $base 'Docs\Old\report1.docx'), (New-Object byte[] 100))
    [IO.File]::WriteAllBytes((Join-Path $base 'Docs\Old\report_backup.docx'), (New-Object byte[] 100))
    [IO.File]::WriteAllBytes((Join-Path $base 'Media\holiday.mp4'), (New-Object byte[] (3MB)))
    [IO.File]::WriteAllBytes((Join-Path $base 'Media\photo.jpg'), (New-Object byte[] 500))
    [IO.File]::WriteAllBytes((Join-Path $base 'Code\src\main.py'), (New-Object byte[] 30))
    [IO.File]::WriteAllBytes((Join-Path $base 'Locked\Inner\secret-plan.txt'), (New-Object byte[] 5))
    [IO.File]::WriteAllBytes((Join-Path $base 'Locked\notes.txt'), (New-Object byte[] 5))
    $old = Join-Path $base 'Docs\Old\report1.docx'; (Get-Item -LiteralPath $old).LastWriteTime = (Get-Date).AddYears(-3)
}
function Get-Names($res) { @($res.Table.Rows | ForEach-Object { [string]$_['Name'] }) }

Describe 'FileIndex: build and search' {
    $base = Join-Path $TestDrive 'tree'; New-TestTree $base
    $ix = [PCC.FileSearchIndex]::Build([string[]]@($base), $null, $null, $null)
    It 'lists every file and folder once, with the root itself hidden from results' {
        $ix.Count | Should Be 18   # the root, 8 folders and 9 files
        $ix.Unreadable | Should Be 0
        (Get-Names ($ix.Search($base.Split('\')[-1], 0, 'name', 100, $null))) -contains 'tree' | Should Be $false
    }
    It 'matches every word, in any order, ignoring case' {
        Get-Names ($ix.Search('2024 TAX', 0, 'name', 100, $null)) | Should Be 'tax return 2024.pdf'
    }
    It 'treats "quoted words" as one phrase' {
        @(Get-Names ($ix.Search('"tax return"', 0, 'name', 100, $null))).Count | Should Be 1
        @(Get-Names ($ix.Search('"return tax"', 0, 'name', 100, $null))).Count | Should Be 0
    }
    It 'supports * and ? wildcards on the whole name' {
        @(Get-Names ($ix.Search('*.pdf', 0, 'name', 100, $null))) | Sort-Object | Should Be @('receipt.PDF', 'tax return 2024.pdf')
        Get-Names ($ix.Search('report?.docx', 0, 'name', 100, $null)) | Should Be 'report1.docx'
    }
    It 'filters on extension, size and modified date' {
        @(Get-Names ($ix.Search('ext:jpg;mp4', 0, 'name', 100, $null))) | Should Be @('holiday.mp4', 'photo.jpg')
        Get-Names ($ix.Search('size:>1MB', 0, 'name', 100, $null)) | Should Be 'holiday.mp4'
        @(Get-Names ($ix.Search('size:<=10 file:', 0, 'name', 100, $null))) | Sort-Object | Should Be @('notes.txt', 'receipt.PDF', 'secret-plan.txt')
        @(Get-Names ($ix.Search('report modified:30d', 0, 'name', 100, $null))) | Should Be 'report_backup.docx'
    }
    It 'filters on folder (in:) and full path (a word with a backslash)' {
        @(Get-Names ($ix.Search('in:Tax', 0, 'name', 100, $null))) | Should Be @('receipt.PDF', 'tax return 2024.pdf')
        Get-Names ($ix.Search('src\main', 0, 'name', 100, $null)) | Should Be 'main.py'
    }
    It 'leaves out names with !word' {
        Get-Names ($ix.Search('report !backup', 0, 'name', 100, $null)) | Should Be 'report1.docx'
    }
    It 'shows files only or folders only' {
        Get-Names ($ix.Search('Old', 2, 'name', 100, $null)) | Should Be 'Old'
        @(Get-Names ($ix.Search('o', 1, 'name', 100, $null))) -contains 'Docs' | Should Be $false
        Get-Names ($ix.Search('folder: tax', 0, 'name', 100, $null)) | Should Be 'Tax'
    }
    It 'returns full paths, folders, sizes (-1 for folders) and sorts largest first' {
        $r = $ix.Search('ext:mp4;jpg', 0, 'size', 100, $null)
        $r.Table.Rows[0]['Name'] | Should Be 'holiday.mp4'
        $r.Table.Rows[0]['Size'] | Should Be (3MB)
        $r.Table.Rows[0]['Path'] | Should Be (Join-Path $base 'Media\holiday.mp4')
        $r.Table.Rows[0]['Folder'] | Should Be (Join-Path $base 'Media')
        $ix.Search('Media', 2, 'name', 10, $null).Table.Rows[0]['Size'] | Should Be -1
    }
    It 'counts all matches but returns at most max rows' {
        $r = $ix.Search('e', 0, 'name', 3, $null)
        $r.Table.Rows.Count | Should Be 3
        $r.Total | Should BeGreaterThan 3
    }
    It 'reports a bad filter as a plain message instead of throwing' {
        $r = $ix.Search('size:>lots', 0, 'name', 10, $null)
        $r.Error | Should Match 'size: needs a number'
        $ix.Search('modified:soon', 0, 'name', 10, $null).Error | Should Match 'modified:'
        $ix.Search('', 0, 'name', 10, $null).Total | Should Be 0
    }
    It 'does not follow folder links (junctions), so nothing is listed twice' {
        $link = Join-Path $base 'Media\LinkToDocs'
        cmd /c mklink /J "$link" "$(Join-Path $base 'Docs')" | Out-Null
        $ix2 = [PCC.FileSearchIndex]::Build([string[]]@($base), $null, $null, $null)
        @(Get-Names ($ix2.Search('receipt', 0, 'name', 100, $null))).Count | Should Be 1
        Get-Names ($ix2.Search('LinkToDocs', 0, 'name', 100, $null)) | Should Be 'LinkToDocs'
        cmd /c rmdir "$link" | Out-Null
    }
}

Describe 'FileIndex: save and load' {
    $base = Join-Path $TestDrive 'tree'; New-TestTree $base
    $ix = [PCC.FileSearchIndex]::Build([string[]]@($base), $null, $null, $null)
    $file = Join-Path $TestDrive 'Index\FileIndex.bin'
    It 'round-trips every entry and the header' {
        $ix.Elevated = $true; $ix.Save($file)
        Test-Path -LiteralPath "$file.tmp" | Should Be $false
        $back = [PCC.FileSearchIndex]::Load($file)
        $back.Count | Should Be $ix.Count
        $back.Elevated | Should Be $true
        $back.Roots | Should Be $ix.Roots
        $back.BuiltUtc | Should Be $ix.BuiltUtc
        @(Get-Names ($back.Search('*.pdf', 0, 'name', 100, $null))).Count | Should Be 2
    }
    It 'refuses a file that is not an index' {
        $bad = Join-Path $TestDrive 'bad.bin'; Set-Content -LiteralPath $bad -Value 'hello' -Encoding ASCII
        { [PCC.FileSearchIndex]::Load($bad) } | Should Throw
    }
    It 'builds and saves in the background with IndexJob, then loads with IndexJob' {
        $out = Join-Path $TestDrive 'Job\FileIndex.bin'
        $j = [PCC.IndexJob]::StartBuild([string[]]@($base), $null, $out)
        $sw = [Diagnostics.Stopwatch]::StartNew(); while (-not $j.Done -and $sw.ElapsedMilliseconds -lt 20000) { Start-Sleep -Milliseconds 50 }
        $j.Error | Should BeNullOrEmpty
        $j.Result.Count | Should Be $ix.Count
        Test-Path -LiteralPath $out | Should Be $true
        $l = [PCC.IndexJob]::StartLoad($out)
        $sw.Restart(); while (-not $l.Done -and $sw.ElapsedMilliseconds -lt 20000) { Start-Sleep -Milliseconds 50 }
        $l.IsLoad | Should Be $true
        $l.Result.Count | Should Be $ix.Count
    }
    It 'reports a missing file as a job error, not a crash' {
        $l = [PCC.IndexJob]::StartLoad((Join-Path $TestDrive 'nope.bin'))
        $sw = [Diagnostics.Stopwatch]::StartNew(); while (-not $l.Done -and $sw.ElapsedMilliseconds -lt 10000) { Start-Sleep -Milliseconds 50 }
        $l.Error | Should Not BeNullOrEmpty
        $l.Result | Should BeNullOrEmpty
    }
}

Describe 'FileIndex: folders a scan cannot read' {
    $base = Join-Path $TestDrive 'tree'; New-TestTree $base
    $locked = Join-Path $base 'Locked'
    $full = [PCC.FileSearchIndex]::Build([string[]]@($base), $null, $null, $null)
    It 'counts an unreadable folder and lists nothing inside it without a previous index' {
        $ix = [PCC.FileSearchIndex]::Build([string[]]@($base), $null, $null, [string[]]@($locked))
        $ix.Unreadable | Should Be 1
        $ix.UnreadablePaths | Should Be $locked
        $ix.Carried | Should Be 0
        @(Get-Names ($ix.Search('secret', 0, 'name', 10, $null))).Count | Should Be 0
        Get-Names ($ix.Search('Locked', 0, 'name', 10, $null)) | Should Be 'Locked'
    }
    It 'keeps the contents from the previous index (for example an administrator scan)' {
        $ix = [PCC.FileSearchIndex]::Build([string[]]@($base), $full, $null, [string[]]@($locked))
        $ix.Carried | Should Be 3   # Inner, Inner\secret-plan.txt, notes.txt
        $ix.Count | Should Be $full.Count
        $r = $ix.Search('secret', 0, 'name', 10, $null)
        $r.Table.Rows[0]['Path'] | Should Be (Join-Path $locked 'Inner\secret-plan.txt')
        # and once more: carried entries survive a second refresh
        $ix2 = [PCC.FileSearchIndex]::Build([string[]]@($base), $ix, $null, [string[]]@($locked))
        @(Get-Names ($ix2.Search('secret', 0, 'name', 10, $null))).Count | Should Be 1
    }
}

Describe 'FileIndex: live changes' {
    $base = Join-Path $TestDrive 'tree'; New-TestTree $base
    $ix = [PCC.FileSearchIndex]::Build([string[]]@($base), $null, $null, $null)
    It 'shows a new file, hides a deleted one and hides everything in a deleted folder' {
        $ov = New-Object PCC.IndexOverlay
        $new = Join-Path $base 'Media\new-song.mp3'; [IO.File]::WriteAllBytes($new, (New-Object byte[] 64))
        $ov.Upsert($new, $false)
        Get-Names ($ix.Search('new-song', 0, 'name', 10, $ov)) | Should Be 'new-song.mp3'
        $gone = Join-Path $base 'Media\photo.jpg'; Remove-Item -LiteralPath $gone; $ov.Delete($gone)
        @(Get-Names ($ix.Search('photo', 0, 'name', 10, $ov))).Count | Should Be 0
        $ov.Delete((Join-Path $base 'Docs'))
        @(Get-Names ($ix.Search('*.pdf', 0, 'name', 10, $ov))).Count | Should Be 0
        @(Get-Names ($ix.Search('*.pdf', 0, 'name', 10, $null))).Count | Should Be 2
    }
    It 'updates the size of a changed file without listing it twice' {
        $ov = New-Object PCC.IndexOverlay
        $f = Join-Path $base 'Code\src\main.py'; [IO.File]::WriteAllBytes($f, (New-Object byte[] 4096))
        $ov.Upsert($f, $true)
        $r = $ix.Search('main.py', 0, 'name', 10, $ov)
        $r.Total | Should Be 1
        $r.Table.Rows[0]['Size'] | Should Be 4096
    }
    It 'asks for a rebuild for a new folder, and keeps a request made after a rebuild started' {
        $ov = New-Object PCC.IndexOverlay
        $d = Join-Path $base 'Fresh'; New-Item -ItemType Directory -Path $d | Out-Null
        $started = [DateTime]::UtcNow; Start-Sleep -Milliseconds 20
        $ov.Upsert($d, $false)
        $ov.RebuildRequested | Should Be $true
        $ov.ClearBefore($started)
        $ov.RebuildRequested | Should Be $true
        $ov.Count | Should BeGreaterThan 0
        $ov.ClearBefore([DateTime]::UtcNow.AddSeconds(1))
        $ov.RebuildRequested | Should Be $false
        $ov.Count | Should Be 0
    }
    It 'follows real changes on disk through the watcher' {
        $ov = New-Object PCC.IndexOverlay
        $w = [PCC.IndexWatcher]::new([string[]]@($base), $ov)
        try {
            $w.Count | Should Be 1
            [IO.File]::WriteAllBytes((Join-Path $base 'Docs\watched-file.txt'), (New-Object byte[] 8))
            $sw = [Diagnostics.Stopwatch]::StartNew()
            while ($sw.ElapsedMilliseconds -lt 5000 -and @(Get-Names ($ix.Search('watched-file', 0, 'name', 10, $ov))).Count -eq 0) { Start-Sleep -Milliseconds 50 }
            Get-Names ($ix.Search('watched-file', 0, 'name', 10, $ov)) | Should Be 'watched-file.txt'
        } finally { $w.Dispose() }
    }
}

Describe 'FileIndex: elevated build script and paths' {
    $script = Join-Path $engine 'Build-FileIndex.ps1'
    It 'stores the index under Logs\Index' { Get-FileIndexPath | Should Match '\\SystemManagement\\Logs\\Index\\FileIndex\.bin$' }
    It 'indexes the system drive' { @(Get-FileIndexRoots)[0] | Should Be ($env:SystemDrive.TrimEnd('\')) }
    It 'refuses to write anywhere but Logs\Index\FileIndex.bin' {
        { & $script -OutFile (Join-Path $TestDrive 'evil.bin') -Roots 'C:' 6>$null } | Should Throw 'Logs\Index\FileIndex.bin'
    }
    It 'refuses roots that are not drive roots' {
        { & $script -OutFile (Join-Path $TestDrive 'Logs\Index\FileIndex.bin') -Roots 'C:\Windows' 6>$null } | Should Throw 'Not a drive root'
        { & $script -OutFile (Join-Path $TestDrive 'Logs\Index\FileIndex.bin') -Roots 'C:', 'x; calc' 6>$null } | Should Throw 'Not a drive root'
    }
    It 'keeps the Find files page free of anything that deletes, moves or renames' {
        $src = [IO.File]::ReadAllText((Join-Path $app 'Dashboard.ps1'))
        $a = $src.IndexOf('# Find files: instant search'); $b = $src.IndexOf('# Software', $a)
        $a | Should BeGreaterThan 0
        $page = $src.Substring($a, $b - $a)
        $page | Should Not Match 'Remove-Item|Move-Item|Rename-Item|\.Delete\(|File\]::Move|Directory\]::Move'
    }
}
