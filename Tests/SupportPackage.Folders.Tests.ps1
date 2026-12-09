#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')

    function New-TextFiles {
        param([string]$Root, [hashtable]$Files)
        foreach ($name in $Files.Keys) { Write-SupportText (Join-Path $Root $name) ('x' * [int]$Files[$name]) }
    }
}

Describe 'Support package: look-alike game folders' {
    It 'compares two folders by file names and sizes and lists the first differences' {
        # Who it protects: the tester whose AutoSync refused a folder that looks like another copy of the game (#637).
        $a = Join-Path $TestDrive ('cmp-' + [guid]::NewGuid().ToString('N') + '\A')
        $b = Join-Path $TestDrive ('cmp-' + [guid]::NewGuid().ToString('N') + '\B')
        New-TextFiles $a @{ 'game.exe' = 10; 'data\same.bin' = 5; 'data\a-only.bin' = 3 }
        New-TextFiles $b @{ 'game.exe' = 12; 'data\same.bin' = 5; 'extra.txt' = 1 }
        $result = Compare-TpmSupportFolders -FolderA $a -FolderB $b
        $result.SameFileList | Should -BeFalse
        $result.CountA | Should -Be 3
        $result.CountB | Should -Be 3
        $result.SizeA | Should -Be 18
        $result.DiffCount | Should -Be 3
        @($result.FirstDiffs) -join '|' | Should -Match 'size differs: game\.exe \(10 and 12 bytes\)'
        (Compare-TpmSupportFolders -FolderA $a -FolderB $a).SameFileList | Should -BeTrue
        (Compare-TpmSupportFolders -FolderA $a -FolderB $b -MaximumDifferences 1).FirstDiffs.Count | Should -Be 1
    }

    It 'reads only refusals that name two folders, newest 20' {
        $dir = Join-Path $TestDrive ('pairs-' + [guid]::NewGuid().ToString('N'))
        $lines = @("[2026-12-01 10:00:00] AutoSync: refused 'Old Game' -- not in the published selection manifest.")
        $lines += foreach ($index in 1..25) { "[2026-12-01 10:00:00] AutoSync: refused 'Game$index' at step Verify -- conflict; stored='D:\Games\A$index' resolved='D:\Games\B$index'" }
        Write-SupportText (Join-Path $dir 'tpm-01.txt') (($lines -join "`r`n") + "`r`n")
        $records = New-Object System.Collections.Generic.List[object]
        [void]$records.Add([pscustomobject]@{ Source = 'TPM:TeknoParrot-Manager.log'; Status = 'Collected'; Destination = 'tpm-01.txt' })
        $pairs = @(Get-TpmSupportRefusedFolderPairs -Records $records -DiagnosticsDirectory $dir)
        $pairs.Count | Should -Be 20
        $pairs[0].Name | Should -Be 'Game6'
        $pairs[-1].ResolvedShown | Should -Be 'D:\Games\B25'
    }

    It 'compares the real folders for a refusal and says plainly when they cannot be matched' {
        $root = Join-Path $TestDrive ('games-' + [guid]::NewGuid().ToString('N'))
        $stage = Join-Path $TestDrive ('stage-' + [guid]::NewGuid().ToString('N'))
        New-TextFiles (Join-Path $root 'Pack\Game A') @{ 'game.exe' = 10 }
        New-TextFiles (Join-Path $root 'Pack\Game B') @{ 'game.exe' = 11 }
        $folderA = Join-Path $root 'Pack\Game A'
        $folderB = Join-Path $root 'Pack\Game B'
        $state = [ordered]@{ 'Pack Game' = [ordered]@{ LocalPath = $folderA } } | ConvertTo-Json
        Write-SupportText (Join-Path $root 'TeknoParrot-Manager.syncstate.json') $state
        $diag = Join-Path $stage 'diagnostics'
        $log = @("[t] AutoSync: refused 'Pack Game' at step Verify -- conflict; stored='$folderA' resolved='$folderB'", "[t] AutoSync: refused 'Lost Game' at step Verify -- conflict; stored='Z:\Nowhere\A' resolved='Z:\Nowhere\B'") -join "`r`n"
        Write-SupportText (Join-Path $diag 'tpm-01.txt') $log
        $records = New-Object System.Collections.Generic.List[object]
        [void]$records.Add([pscustomobject]@{ Source = 'TPM:TeknoParrot-Manager.log'; Status = 'Collected'; Destination = 'tpm-01.txt' })
        Mock Redact-TpmSupportText { [pscustomobject]@{ Text = $Text; RedactionCount = 0 } }
        $doc = Get-TpmSupportFolderCompare -Records $records -DiagnosticsDirectory $diag -GamesRoot $root -StageDirectory $stage
        $doc.Pairs.Count | Should -Be 2
        $doc.Pairs[0].Compared | Should -BeTrue
        $doc.Pairs[0].SameFileList | Should -BeFalse
        $doc.Pairs[0].DiffCount | Should -Be 1
        $doc.Pairs[1].Compared | Should -BeFalse
        $doc.Pairs[1].Why | Should -Match 'could not be matched to a saved record'
        Test-Path -LiteralPath (Join-Path $stage 'metadata\folder-compare\pair1-stored.txt') | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $stage 'metadata\folder-compare\pair1-resolved.txt') -Raw) | Should -Match 'game\.exe'
    }

    It 'puts a folder-compare file and a library file in every package' {
        $f = New-SupportFixture
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        ((Get-SupportZipText $r.PackagePath 'metadata/folder-compare.json') | ConvertFrom-Json).Note | Should -Match '^No refusal'
        $library = (Get-SupportZipText $r.PackagePath 'metadata/library-discovery.json') | ConvertFrom-Json
        $library.TpmSuggestion | Should -Be 'none in this version'
        @($library.Places).Count | Should -BeGreaterThan 0
    }
}

Describe 'Support package: game library discovery' {
    It 'lists the configured Games folder and folders that hold [TP] game folders by name, counts every other folder without naming it, and skips links' {
        # Who it protects: the #638 tester whose Games folder was set to the wrong library, and a player whose drive holds folders with private names.
        # Mutation: name every folder again (drop the "not configured and no [TP] folders" skip in Get-TpmSupportLibraryDiscovery) -> Other is named.
        $lib = Join-Path $TestDrive ('lib-' + [guid]::NewGuid().ToString('N'))
        foreach ($name in @('Games\Alpha [TP]', 'Games\Beta [TP]', 'Games\Gamma', 'Library\Delta [TP]', 'Other\One')) { [void][IO.Directory]::CreateDirectory((Join-Path $lib $name)) }
        $target = Join-Path $TestDrive ('target-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($target)
        New-Item -ItemType Junction -Path (Join-Path $lib 'Linked') -Target $target | Out-Null
        try {
            $doc = Get-TpmSupportLibraryDiscovery -Places @($lib) -GamesRoot (Join-Path $lib 'Games')
            $doc.TpmSuggestion | Should -Be 'none in this version'
            $place = @($doc.Places)[0]
            $place.FoldersSeen | Should -Be 3
            $place.FoldersListed | Should -Be 2
            $place.Note | Should -Match '1 linked folder'
            $games = @($place.Folders | Where-Object Name -eq 'Games')[0]
            $games.ChildFolders | Should -Be 3
            $games.ChildFoldersWithTpInName | Should -Be 2
            $games.IsConfiguredGamesFolder | Should -BeTrue
            @($place.Folders | Where-Object Name -eq 'Other').Count | Should -Be 0 -Because 'a folder that is not the Games folder and holds no [TP] game folders is counted, never named'
            $library = @($place.Folders | Where-Object Name -eq 'Library')[0]
            $library.ChildFoldersWithTpInName | Should -Be 1
            $library.IsConfiguredGamesFolder | Should -BeFalse
            $capped = @((Get-TpmSupportLibraryDiscovery -Places @($lib) -MaximumFolders 1).Places)[0]
            $capped.FoldersListed | Should -Be 1
            $capped.FoldersSeen | Should -Be 3
            $limited = @(@((Get-TpmSupportLibraryDiscovery -Places @($lib) -CountLimit 2).Places)[0].Folders | Where-Object Name -eq 'Games')[0]
            $limited.ChildFolders | Should -Be 2
            $limited.CountStoppedAtLimit | Should -BeTrue
        } finally { (Get-Item -LiteralPath (Join-Path $lib 'Linked') -Force).Delete() }
    }

    It 'picks the folder around TeknoParrot and the drive roots' {
        $places = @(Get-TpmSupportLibraryPlaces -TeknoParrotRoot 'D:\Arcade\TeknoParrot' -GamesRoot 'E:\Games')
        $places | Should -Contain 'D:\Arcade'
        $places | Should -Contain 'D:\'
        $places | Should -Contain 'E:\'
        @(Get-TpmSupportLibraryPlaces).Count | Should -Be 0
    }

    It 'does not name a private folder that sits next to the TeknoParrot folder, in the package or its list of places' {
        # Who it protects: a player whose drive holds a folder with a private name (Client Records) next to TeknoParrot. The package listed it by name.
        # Mutation: name every folder again in Get-TpmSupportLibraryDiscovery -> library-discovery.json names Client Records.
        $f = New-SupportFixture
        [void][IO.Directory]::CreateDirectory((Join-Path $f.Root 'Client Records\January'))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $text = Get-SupportZipText $r.PackagePath 'metadata/library-discovery.json'
        $text | Should -Not -Match 'Client Records'
        # The place path itself is shown with a user folder removed, so the Games folder is found by its mark, not by the place.
        $named = @((ConvertFrom-Json $text).Places | ForEach-Object { @($_.Folders) } | Where-Object { $_.IsConfiguredGamesFolder })
        $named.Count | Should -Be 1 -Because 'the Games folder that is set up is still named'
        $named[0].Name | Should -Be 'Games'
    }
}
