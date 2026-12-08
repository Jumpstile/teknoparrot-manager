#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')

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
    # A line that starts with "[" is written as it is; any other line is stamped as written in run "run-1".
    function Write-RefusalLog {
        param($Fixture, [string[]]$Lines)
        $stamped = foreach ($line in $Lines) { if ($line.StartsWith('[')) { $line } else { '[2026-12-01 10:00:00] [RunId=run-1] ' + $line } }
        Write-SupportText (Join-Path $Fixture.Script 'TeknoParrot-Manager.log') (($stamped -join "`r`n") + "`r`n")
    }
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

Describe 'Support package: what AutoSync, the game list and TeknoParrot say about a refused ZIP' {
    BeforeAll {
        function New-DatIndexFor {
            param([string]$Code, [string[]]$Names)
            $first = [pscustomobject]@{ ProfileCode = $Code; Executable = 'game.exec'; OriginalName = $Names[0]; Alternates = (New-Object System.Collections.Generic.List[object]) }
            foreach ($other in @($Names | Select-Object -Skip 1)) { [void]$first.Alternates.Add([pscustomobject]@{ ProfileCode = $Code; Executable = 'game.exec'; OriginalName = $other }) }
            return @{ (Get-NormalizedGameKey $Names[0]) = $first }
        }
        function Get-EvidenceJson {
            param($Package, [string]$ZipFolderLike, [string]$File)
            $entry = @(Get-SupportZipEntries $Package | Where-Object { $_ -like ('metadata/games/' + $ZipFolderLike + '/' + $File) })[0]
            $entry | Should -Not -BeNullOrEmpty
            return ((Get-SupportZipText $Package $entry) | ConvertFrom-Json)
        }
    }

    It 'holds the list entry, the log lines, the saved AutoSync record, the version list and the last Rebuild for a ZIP that shares a profile with another ZIP' {
        # Who it protects: the Minecraft Dungeons Arcade tester (#644): 3.07 and 5.00 share one TeknoParrot profile, and the reply needs to name both versions.
        $f = New-SupportFixture
        $zips = Join-Path $f.Root 'Zips'
        New-TestZip (Join-Path $zips 'Minecraft Dungeons Arcade (3.07).zip') @{ 'gamedump.exec' = 10 }
        New-TestZip (Join-Path $zips 'Minecraft Dungeons Arcade (5.00).zip') @{ 'pm/g7/minecraft/gamedump.exec' = 20 }
        $dat = New-DatIndexFor 'Minecraft' @('Minecraft Dungeons Arcade (3.07)', 'Minecraft Dungeons Arcade (5.00)')
        Write-SupportText (Join-Path $f.Games 'TeknoParrot-Manager.syncstate.json') ('{"Minecraft Dungeons Arcade (3.07)":{"NasSize":10,"LocalPath":"' + ((Join-Path $f.Games 'Minecraft Dungeons Arcade (3.07)') -replace '\\', '\\') + '"},"Minecraft Dungeons Arcade (5.00)":{"NasSize":20,"NasLastModified":"2026-12-06T10:00:00Z"}}')
        Write-SupportText (Join-Path $f.Tp 'Metadata\Minecraft.json') '{"game_name":"Minecraft Dungeons Arcade","supported_versions":["3.07","5.00"]}'
        Write-RefusalLog $f @(
            "[2026-12-05 09:00:00] [RunId=run-0] Rebuild: Minecraft Dungeons Arcade finished with FAILED (AMBIGUOUS_EXTRACTION_ROOT). Old folder kept at: not kept. DAT check: ok.",
            "[2026-12-06 09:00:00] [RunId=run-0] AutoSync: 'Minecraft Dungeons Arcade (5.00)' counted as already extracted; no ZIP work. Folder used: C:\Users\Someone\Games\Minecraft Dungeons Arcade (3.07) (verify existing folder)",
            "AutoSync: refused unproven extraction root for 'Minecraft Dungeons Arcade (5.00)': no existing folder or profile identity confirms the extraction root"
        )
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games -ZipFolders @($zips) -DatIndex $dat -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $folder = 'zip-Minecraft Dungeons Arcade (5.00)'
        (Get-SupportZipText $r.PackagePath ('metadata/games/' + $folder + '/zip-layout.txt')) | Should -Match 'pm\\g7\\minecraft\\gamedump\.exec'
        $datEntry = Get-EvidenceJson $r.PackagePath $folder 'dat-entry.json'
        $datEntry.ProfileCode | Should -Be 'Minecraft'
        $datEntry.OriginalName | Should -Be 'Minecraft Dungeons Arcade (5.00)'
        @($datEntry.Alternates | ForEach-Object { $_.OriginalName }) | Should -Be @('Minecraft Dungeons Arcade (3.07)')
        $lines = Get-EvidenceJson $r.PackagePath $folder 'autosync-log-lines.json'
        @($lines.Lines).Count | Should -Be 2
        ($lines.Lines -join "`n") | Should -Match 'Folder used: <user-profile>'
        ($lines.Lines -join "`n") | Should -Not -Match 'Someone'
        $lines.Note | Should -BeNullOrEmpty
        (Get-EvidenceJson $r.PackagePath $folder 'syncstate-entry.json').Entry.NasSize | Should -Be 20
        @((Get-EvidenceJson $r.PackagePath $folder 'supported-versions.json').SupportedVersions) | Should -Be @('3.07', '5.00')
        $rebuild = (Get-SupportZipText $r.PackagePath 'metadata/last-rebuild.json') | ConvertFrom-Json
        ($rebuild.Lines -join "`n") | Should -Match 'finished with FAILED \(AMBIGUOUS_EXTRACTION_ROOT\)'
    }

    It 'says in one plain line what is missing and still builds the package when no source is there' {
        # Who it protects: a tester with no game list loaded, no AutoSync record, no TeknoParrot Metadata file and no Rebuild; the package must say so, not fail.
        $f = New-SupportFixture
        $zips = Join-Path $f.Root 'Zips'
        New-TestZip (Join-Path $zips 'Some Game.zip') @{ 'Some.exe' = 1 }
        Write-RefusalLog $f @("AutoSync: refused 'Some Game' -- not in the published selection manifest.")
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games -ZipFolders @($zips) -DatIndex @{}
        $r.Succeeded | Should -BeTrue
        $folder = 'zip-Some Game'
        (Get-EvidenceJson $r.PackagePath $folder 'dat-entry.json').Note | Should -Match 'No game list \(DAT\) was loaded'
        (Get-EvidenceJson $r.PackagePath $folder 'syncstate-entry.json').Note | Should -Match 'no AutoSync record file'
        (Get-EvidenceJson $r.PackagePath $folder 'supported-versions.json').Note | Should -Match 'no profile code'
        (Get-EvidenceJson $r.PackagePath $folder 'autosync-log-lines.json').Note | Should -Match 'no "already extracted" line'
        ((Get-SupportZipText $r.PackagePath 'metadata/last-rebuild.json') | ConvertFrom-Json).Note | Should -Match 'no Rebuild line'
    }

    It 'names a missing TeknoParrot Metadata file and a game list that has no entry for the ZIP' {
        $f = New-SupportFixture
        $zips = Join-Path $f.Root 'Zips'
        New-TestZip (Join-Path $zips 'Other Game.zip') @{ 'Other.exe' = 1 }
        Write-RefusalLog $f @("AutoSync: refused 'Other Game' -- not in the published selection manifest.")
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games -ZipFolders @($zips) -DatIndex (New-DatIndexFor 'Unrelated' @('Unrelated Game (1.0)'))
        (Get-EvidenceJson $r.PackagePath 'zip-Other Game' 'dat-entry.json').Note | Should -Match 'no entry that matches'
        $matched = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games -ZipFolders @($zips) -DatIndex (New-DatIndexFor 'OtherCode' @('Other Game'))
        (Get-EvidenceJson $matched.PackagePath 'zip-Other Game' 'supported-versions.json').Note | Should -Match 'no Metadata file'
    }
}

Describe 'Support package: saved profile elements that the TeknoParrot profile does not have' {
    It 'lists an element missing from the shipped profile (at most 20 names) and leaves a matching profile out' {
        # Who it protects: the tester whose profile is valid XML but has a shape TeknoParrot cannot load (#513); today it reads "healthy".
        $f = New-SupportFixture
        $gameProfiles = Join-Path $f.Tp 'GameProfiles'
        Write-SupportText (Join-Path $gameProfiles 'ZZ_Odd.xml') '<GameProfile><GamePath /><ConfigValues /></GameProfile>'
        Write-SupportText (Join-Path $gameProfiles 'ZZ_Many.xml') '<GameProfile><GamePath /></GameProfile>'
        Write-SupportText (Join-Path $gameProfiles 'ZZ_Same.xml') '<GameProfile><GamePath /><ConfigValues /></GameProfile>'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Odd.xml') '<GameProfile><GamePath>x</GamePath><ConfigValues /><StrayElement>1</StrayElement><Stray2 /></GameProfile>'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Many.xml') ('<GameProfile><GamePath />' + ((1..25 | ForEach-Object { '<Extra{0:D2}>1</Extra{0:D2}>' -f $_ }) -join '') + '</GameProfile>')
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Same.xml') '<GameProfile><GamePath>y</GamePath><ConfigValues /></GameProfile>'
        $health = Get-TpmSupportUserProfileHealth -Directory $f.Profiles -GameProfilesDir $gameProfiles
        $health.Summary.Healthy | Should -Be 3
        $health.Summary.ShapeChecked | Should -Be 3
        @($health.ShapeDifferences).Count | Should -Be 2
        $odd = @($health.ShapeDifferences | Where-Object { $_.Code -eq 'ZZ_Odd' })[0]
        @($odd.ElementsNotInShippedProfile) | Should -Be @('StrayElement', 'Stray2')
        $many = @($health.ShapeDifferences | Where-Object { $_.Code -eq 'ZZ_Many' })[0]
        @($many.ElementsNotInShippedProfile).Count | Should -Be 20
        $many.TotalNotInShippedProfile | Should -Be 25
    }

    It 'reaches userprofiles-health.json in the package, and says nothing was compared when there is no TeknoParrot profile folder' {
        # Who it protects: the developer reading the package; "no differences" must never be shown when nothing was compared.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Tp 'GameProfiles\ZZ_Odd.xml') '<GameProfile><GamePath /></GameProfile>'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Odd.xml') '<GameProfile><GamePath>x</GamePath><StrayElement>1</StrayElement></GameProfile>'
        $with = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $json = (Get-SupportZipText $with.PackagePath 'metadata/userprofiles-health.json') | ConvertFrom-Json
        @($json.ShapeDifferences)[0].ElementsNotInShippedProfile | Should -Be 'StrayElement'
        $without = Get-TpmSupportUserProfileHealth -Directory $f.Profiles
        $without.Summary.ShapeChecked | Should -Be 0
        @($without.ShapeDifferences).Count | Should -Be 0
    }
}
