#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Support package: the saved registration action list' {
    It 'holds TeknoParrot-Manager-RegistrationItems.txt as tpm-16 and keeps every older tpm number where it was' {
        # Who it protects: the tester whose ACTION REQUIRED list (#436) was never in the package; and the developer who reads tpm-01..tpm-15 by number.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'Logs\TeknoParrot-Manager.log') 'CURRENT-LOG-LINE'
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-controls.txt') 'CONTROLS-REPORT'
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-ActionItems.txt') 'ACTION-ITEMS-REPORT'
        Write-SupportText (Join-Path $f.Script 'Logs\TeknoParrot-Manager.previous.log') 'PREVIOUS-LOG-LINE'
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-RegistrationItems.txt') 'REGISTRATION-ITEMS-REPORT'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-16-TeknoParrot-Manager-RegistrationItems.txt') | Should -Match 'REGISTRATION-ITEMS-REPORT'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match 'CURRENT-LOG-LINE'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-02-TeknoParrot-Manager-controls.txt') | Should -Match 'CONTROLS-REPORT'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-03-TeknoParrot-Manager-ActionItems.txt') | Should -Match 'ACTION-ITEMS-REPORT'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-15-TeknoParrot-Manager.previous.log.txt') | Should -Match 'PREVIOUS-LOG-LINE'
        (Get-SupportZipText $r.PackagePath 'README.txt') | Should -Match 'tpm-15 is the previous log'
    }
}

Describe 'Support package: the file list of a game ZIP AutoSync refused' {
    BeforeAll {
        function New-TestZip {
            param([string]$Path, [hashtable]$Entries)
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
            $stream = [System.IO.File]::Create($Path)
            $archive = New-Object System.IO.Compression.ZipArchive($stream, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $Entries.Keys) {
                    $entryStream = $archive.CreateEntry($name).Open()
                    try { $bytes = New-Object byte[] ([int]$Entries[$name]); $entryStream.Write($bytes, 0, $bytes.Length) } finally { $entryStream.Dispose() }
                }
            } finally { $archive.Dispose(); $stream.Dispose() }
        }
        function Write-RefusalLog {
            param($Fixture, [string[]]$Lines)
            $stamped = foreach ($line in $Lines) { '[2026-12-01 10:00:00] [RunId=run-1] ' + $line }
            Write-SupportText (Join-Path $Fixture.Script 'TeknoParrot-Manager.log') (($stamped -join "`r`n") + "`r`n")
        }
    }

    It 'gives a refused game zip-layout.txt with every path and size, and an extracted game none' {
        # Who it protects: a tester whose game was refused before any folder existed (#644); the file list shows where the game program sits in the ZIP.
        $f = New-SupportFixture
        $zips = Join-Path $f.Root 'Zips'
        New-TestZip (Join-Path $zips 'Minecraft Dungeons Arcade (5.00).zip') @{ 'pm/g7/minecraft/gamedump.exec' = 1234; 'pm/g7/minecraft/data/level.pak' = 55 }
        New-TestZip (Join-Path $zips 'Good Game (1.0).zip') @{ 'Good.exe' = 10 }
        Write-RefusalLog $f @(
            "AutoSync: refused unproven extraction root for 'Minecraft Dungeons Arcade (5.00)': no existing folder or profile identity confirms the extraction root",
            "AutoSync: transaction Good Game (1.0) (new)"
        )
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ZipFolders @($zips) -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $layouts = @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/zip-*/zip-layout.txt' })
        $layouts.Count | Should -Be 1
        $layouts[0] | Should -BeLike '*Minecraft Dungeons Arcade (5.00)*'
        $text = Get-SupportZipText $r.PackagePath $layouts[0]
        $text | Should -Match '(?m)^\s+1234  pm\\g7\\minecraft\\gamedump\.exec\r?$'
        $text | Should -Match '(?m)^\s+55  pm\\g7\\minecraft\\data\\level\.pak\r?$'
        $text | Should -Not -Match 'Good'
    }

    It 'keeps the list under 64 KB, says how many files it left out, and removes the user name from paths' {
        # Who it protects: a tester with a huge ZIP (the package must stay attachable) who must not post a Windows user name in public.
        $f = New-SupportFixture
        $zips = Join-Path $f.Root 'Zips'
        $entries = @{ 'Aaa/TesterAnna/game.exe' = 7 }
        foreach ($index in 1..3000) { $entries[('Data/Level{0:D4}/a-rather-long-folder-name-for-testing/file{0:D4}.bin' -f $index)] = 1 }
        New-TestZip (Join-Path $zips 'Big Game.zip') $entries
        Write-RefusalLog $f @("AutoSync: could not finish 'Big Game' (STAGING_FAILED, step Extract): the disk is full")
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ZipFolders @($zips) -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $layout = @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/zip-*/zip-layout.txt' })[0]
        $text = Get-SupportZipText $r.PackagePath $layout
        [System.Text.Encoding]::UTF8.GetByteCount($text) | Should -BeLessOrEqual 65536
        $text | Should -Match 'Files in this ZIP: 3001\.'
        $text | Should -Match '\(\d+ more files are not listed because this list is limited to 64 KB\.\)'
        $text | Should -Match '<user>'
        $text | Should -Not -Match 'TesterAnna'
    }

    It 'takes refused ZIPs from the newest ledger operation that has one and never lists an extracted ZIP' {
        # Who it protects: the developer who must not chase a ZIP that was fixed in a later run.
        $unit = { param($folder, $state, $reason, $extraction) [ordered]@{ Folder = $folder; State = $state; Reason = $reason; Extraction = $extraction } }
        $projection = [pscustomobject]@{ Ledger = [ordered]@{ Operations = @(
            [ordered]@{ StartedUtc = '2026-12-01T10:00:00Z'; Units = @((& $unit 'Old Refusal' 'SKIPPED' 'UNPROVEN_EXTRACTION_ROOT' 'REFUSED')) }
            [ordered]@{ StartedUtc = '2026-12-02T10:00:00Z'; Units = @(
                (& $unit 'New Refusal' 'SKIPPED' 'ARCHIVE_DAT_MISMATCH' 'REFUSED'),
                (& $unit 'Unpack Failed' 'FAILED_BEFORE_WRITE' 'EXTRACTION_STAGING_FAILED' 'FAILED'),
                (& $unit 'Fine Game' 'SKIPPED' 'UP_TO_DATE_NOT_REGISTERED_THIS_RUN' 'NO_OP')) }
            [ordered]@{ StartedUtc = '2026-12-03T10:00:00Z'; Units = @((& $unit 'Fine Game' 'SKIPPED' 'UP_TO_DATE_NOT_REGISTERED_THIS_RUN' 'NO_OP')) }
        ) } }
        @(Get-TpmSupportRefusedZipNames -LedgerProjection $projection) | Should -Be @('New Refusal', 'Unpack Failed')
    }

    It 'writes one plain line instead of a list when the ZIP cannot be found or opened' {
        # Who it protects: the tester whose ZIP folder moved; the package must still say why there is no list, and must not fail.
        $f = New-SupportFixture
        $zips = Join-Path $f.Root 'Zips'
        [void][System.IO.Directory]::CreateDirectory($zips)
        [System.IO.File]::WriteAllText((Join-Path $zips 'Broken Game.zip'), 'this is not a zip file')
        Write-RefusalLog $f @("AutoSync: refused 'Missing Game' -- not in the published selection manifest.", "AutoSync: refused 'Broken Game' -- not in the published selection manifest.")
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ZipFolders @($zips) -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        (Get-SupportZipText $r.PackagePath (@($entries | Where-Object { $_ -like 'metadata/games/zip-Missing Game/zip-layout.txt' })[0])) | Should -Match 'was not found in the ZIP folders saved in TeknoParrot Manager'
        (Get-SupportZipText $r.PackagePath (@($entries | Where-Object { $_ -like 'metadata/games/zip-Broken Game/zip-layout.txt' })[0])) | Should -Match 'could not be read'
    }
}
