#Requires -Module Pester

# Issue 646: AutoSync saved a game folder for a ZIP that is outside the games folder, and then refused that ZIP on every run, even after the
# player deleted the game folder. A saved record outside the games folder is now ignored and the ZIP is checked against the games folder
# like a ZIP with no record. Disposable folders under $TestDrive only; "Outside" stands for the other folder that must never be touched.
BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    Mock Get-TpmResetRestoreLineWidth { 240 }
    Add-Type -AssemblyName System.IO.Compression
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'),
        [System.StringComparer]::OrdinalIgnoreCase)
    $script:B646Name = 'Soccer Brawl (1991)[SNK Neo Geo MVS][TP]'
    $script:B646Entries = [ordered]@{ 'game.exe' = 'exe bytes'; 'data/level.bin' = 'level bytes'; 'readme.txt' = 'hello' }

    function New-B646Fixture {
        $root = Join-Path $TestDrive ('b646-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $fx = [pscustomobject]@{
            Root = $root; Games = (Join-Path $root 'Games'); Zips = (Join-Path $root 'Zips'); Outside = (Join-Path $root 'Outside')
            Profiles = (Join-Path $root 'UserProfiles'); State = (Join-Path $root 'State'); Backups = (Join-Path $root 'Backups')
            SyncState = (Join-Path $root 'Games\TeknoParrot-Manager.syncstate.json')
            Folder = (Join-Path $root ('Games\' + $script:B646Name + '.teknoparrot'))
            OldFolder = (Join-Path $root ('Outside\' + $script:B646Name + '.teknoparrot'))
        }
        New-Item -ItemType Directory -Path $fx.Games, $fx.Zips, $fx.Profiles, $fx.State, $fx.Backups, $fx.Outside -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State; Backups = $fx.Backups }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        # The other folder the saved record points at: it holds a copy of the game and a file that must stay exactly as it is.
        foreach ($name in $script:B646Entries.Keys) {
            $path = Join-Path $fx.OldFolder ($name -replace '/', '\')
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
            [IO.File]::WriteAllText($path, [string]$script:B646Entries[$name])
        }
        [IO.File]::WriteAllText((Join-Path $fx.Outside 'sentinel.txt'), 'do not touch')
        $stream = [IO.File]::Open((Join-Path $fx.Zips ($script:B646Name + '.zip')), [IO.FileMode]::CreateNew)
        try {
            $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $script:B646Entries.Keys) {
                    $entry = $archive.CreateEntry([string]$name)
                    $writer = New-Object IO.StreamWriter($entry.Open(), (New-Object Text.UTF8Encoding($false)))
                    try { $writer.Write([string]$script:B646Entries[$name]) } finally { $writer.Dispose() }
                }
            } finally { $archive.Dispose() }
        } finally { $stream.Dispose() }
        return $fx
    }

    function Invoke-B646AutoSync {
        param($Fixture, [hashtable]$DatIndex = @{}, [bool]$DryRun = $false)
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -retroBat $true -datIndex $DatIndex -userProfilesDir $Fixture.Profiles)
    }

    # Saves a record for the ZIP that names $LocalPath, with the ZIP's real size and time, as an earlier run would have.
    function Set-B646SavedRecord {
        param($Fixture, [string]$LocalPath)
        $zip = Get-Item -LiteralPath (Join-Path $Fixture.Zips ($script:B646Name + '.zip'))
        $state = [ordered]@{}
        $state[$script:B646Name] = [ordered]@{ NasSize = [int64]$zip.Length; NasLastModified = $zip.LastWriteTimeUtc.ToString('o'); LocalPath = $LocalPath; State = 'Complete' }
        [IO.File]::WriteAllText($Fixture.SyncState, ($state | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    }

    function Get-B646SavedPath {
        param($Fixture)
        return [string]((Get-Content -LiteralPath $Fixture.SyncState -Raw | ConvertFrom-Json).($script:B646Name).LocalPath)
    }

    function Get-B646TreeDigest {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '<absent>' }
        $prefix = [IO.Path]::GetFullPath($Path).TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($prefix.Length)
            if ($_.PSIsContainer) { $relative + '|dir' } else { $relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n")
    }

    function Get-B646Diagnostic {
        param($Result)
        return ('Synced={0} Failed={1} Refused={2} UpToDate={3}; notes: {4}' -f $Result.Synced, $Result.Failed, $Result.UnsafePathSkipped, $Result.UpToDate, (@($Result.FailureNotes) -join ' | '))
    }

    # A game that is registered in TeknoParrot with a game file in the other folder: AutoSync still cannot confirm a folder for it.
    function New-B646RegisteredOutside {
        param($Fixture)
        $dat = @{ (Get-NormalizedGameKey $script:B646Name) = [pscustomobject]@{ ProfileCode = 'SOCCER'; OriginalName = $script:B646Name; Executable = 'game.exe' } }
        $profile = Join-Path $Fixture.Profiles 'SOCCER.xml'
        [IO.File]::WriteAllText($profile, ('<GameProfile><GamePath>' + (Join-Path $Fixture.OldFolder 'game.exe') + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))
        return [pscustomobject]@{ Dat = $dat; Profile = $profile }
    }
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'AutoSync with a saved record outside the games folder (issue 646)' {
    BeforeEach {
        $script:logPath = Join-Path $TestDrive ('b646-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
        $script:B646Screen = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:B646Screen.Add([string]$Object) }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
    }

    It 'unpacks the ZIP into the games folder when the game folder is gone, saves the new record, and leaves the other folder alone' {
        # Who it protects: the tester who deleted the game folder and was refused on every run for 11 days.
        $fx = New-B646Fixture
        Set-B646SavedRecord -Fixture $fx -LocalPath $fx.OldFolder
        $outsideBefore = Get-B646TreeDigest $fx.Outside
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Failed | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 1 -Because (Get-B646Diagnostic $result)
        [IO.File]::ReadAllText((Join-Path $fx.Folder 'data\level.bin')) | Should -Be 'level bytes'
        (Get-B646SavedPath $fx) | Should -Be $fx.Folder
        Get-B646TreeDigest $fx.Outside | Should -Be $outsideBefore
        @(Get-ChildItem -LiteralPath $fx.Games -Force | Where-Object { $_.Name -notlike 'TeknoParrot-Manager*' }).Name | Should -Be @($script:B646Name + '.teknoparrot')
        $next = Invoke-B646AutoSync -Fixture $fx
        $next.Synced | Should -Be 0
        $next.UnsafePathSkipped | Should -Be 0
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match ([regex]::Escape("stored LocalPath '" + $fx.OldFolder + "' vs games folder '" + $fx.Games + "'"))
    }

    It 'changes no game file and does not refuse when the game folder is complete; only the saved record is corrected' {
        $fx = New-B646Fixture
        $first = Invoke-B646AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-B646Diagnostic $first)
        Set-B646SavedRecord -Fixture $fx -LocalPath $fx.OldFolder
        $folderBefore = Get-B646TreeDigest $fx.Folder
        $outsideBefore = Get-B646TreeDigest $fx.Outside
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Failed | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 0
        Get-B646TreeDigest $fx.Folder | Should -Be $folderBefore
        Get-B646TreeDigest $fx.Outside | Should -Be $outsideBefore
        (Get-B646SavedPath $fx) | Should -Be $fx.Folder
    }

    It 'a preview says it would unpack, and writes nothing' {
        $fx = New-B646Fixture
        Set-B646SavedRecord -Fixture $fx -LocalPath $fx.OldFolder
        $gamesBefore = Get-B646TreeDigest $fx.Games
        $result = Invoke-B646AutoSync -Fixture $fx -DryRun $true
        $result.WouldSync | Should -Be 1
        $result.UnsafePathSkipped | Should -Be 0
        Get-B646TreeDigest $fx.Games | Should -Be $gamesBefore
    }

    It 'fixes an incomplete game folder like a ZIP with no record, and keeps a copy of a file the player added' {
        # Who it protects: a player whose own save file sits in the incomplete folder.
        $fx = New-B646Fixture
        $first = Invoke-B646AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-B646Diagnostic $first)
        Remove-Item -LiteralPath (Join-Path $fx.Folder 'data\level.bin')
        [IO.File]::WriteAllText((Join-Path $fx.Folder 'slot1.sav'), 'my save game')
        Set-B646SavedRecord -Fixture $fx -LocalPath $fx.OldFolder
        $outsideBefore = Get-B646TreeDigest $fx.Outside
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Failed | Should -Be 0 -Because (Get-B646Diagnostic $result)
        [IO.File]::ReadAllText((Join-Path $fx.Folder 'data\level.bin')) | Should -Be 'level bytes'
        @(Get-ChildItem -LiteralPath $fx.Backups -Recurse -Force -File | Where-Object { [IO.File]::ReadAllText($_.FullName) -eq 'my save game' }).Count | Should -BeGreaterThan 0
        Get-B646TreeDigest $fx.Outside | Should -Be $outsideBefore
    }

    It 'also unpacks when the saved path cannot be read as a path at all' {
        $fx = New-B646Fixture
        Set-B646SavedRecord -Fixture $fx -LocalPath ('D:\Old' + [char]0 + 'Library\' + $script:B646Name)
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 1 -Because (Get-B646Diagnostic $result)
        (Get-B646SavedPath $fx) | Should -Be $fx.Folder
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match 'could not be read as a folder path'
    }

    It 'still refuses a game whose registered program is in the other folder, says what to do on screen, and writes nothing' {
        # Who it protects: the player whose TeknoParrot profile points at a working copy elsewhere; it must not be replaced or duplicated silently.
        $fx = New-B646Fixture
        Set-B646SavedRecord -Fixture $fx -LocalPath $fx.OldFolder
        $registered = New-B646RegisteredOutside -Fixture $fx
        $outsideBefore = Get-B646TreeDigest $fx.Outside
        $gamesBefore = Get-B646TreeDigest $fx.Games
        $profileBefore = (Get-FileHash -LiteralPath $registered.Profile -Algorithm SHA256).Hash
        $result = Invoke-B646AutoSync -Fixture $fx -DatIndex $registered.Dat
        $result.UnsafePathSkipped | Should -Be 1 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 0
        @($result.RefusedNames) | Should -Contain $script:B646Name
        Get-B646TreeDigest $fx.Outside | Should -Be $outsideBefore
        Get-B646TreeDigest $fx.Games | Should -Be $gamesBefore
        (Get-FileHash -LiteralPath $registered.Profile -Algorithm SHA256).Hash | Should -Be $profileBefore
        $screen = ($script:B646Screen -join ' ') -replace '\s+', ' '
        $screen | Should -Match 'it could not confirm the game folder'
        ($screen -replace ' ', '') | Should -Match ([regex]::Escape((('Lookedin:' + $fx.Games) -replace '\s', '')))
        $screen | Should -Match 'Register only from the main menu'
        $screen | Should -Match 'then run AutoSync again'
        (@($result.FailureNotes) -join ' ') | Should -Match ([regex]::Escape("It looked in '" + $fx.Games))
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match ([regex]::Escape("refused unproven extraction root for '" + $script:B646Name + "'"))
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match ([regex]::Escape("stored LocalPath '" + $fx.OldFolder + "' vs games folder '" + $fx.Games + "'"))
    }

    It 'wraps the new refusal lines to a narrow window' {
        $fx = New-B646Fixture
        $registered = New-B646RegisteredOutside -Fixture $fx
        Mock Get-TpmResetRestoreLineWidth { 50 }
        $result = Invoke-B646AutoSync -Fixture $fx -DatIndex $registered.Dat
        $result.UnsafePathSkipped | Should -Be 1 -Because (Get-B646Diagnostic $result)
        $help = @($script:B646Screen | Where-Object { $_ -match '^\s{4}\S' -and $_ -notmatch 'skipped' })
        $help.Count | Should -BeGreaterThan 2
        ($help | Measure-Object -Property Length -Maximum).Maximum | Should -BeLessOrEqual 50
        ($help -join ' ') | Should -Match 'Register only'
    }

    It 'puts the refused game, the saved path and the games folder in the support package, with the user name removed' {
        # Who it protects: a tester whose package must explain the refusal without posting a Windows user name.
        $f = New-SupportFixture
        $script:logPath = Join-Path $f.Script 'TeknoParrot-Manager.log'
        $fx = New-B646Fixture
        Set-B646SavedRecord -Fixture $fx -LocalPath ('C:\Users\TesterAnna\Old Library\' + $script:B646Name + '.teknoparrot')
        $registered = New-B646RegisteredOutside -Fixture $fx
        $result = Invoke-B646AutoSync -Fixture $fx -DatIndex $registered.Dat
        $result.UnsafePathSkipped | Should -Be 1 -Because (Get-B646Diagnostic $result)
        $package = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ZipFolders @($fx.Zips) -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $package.Succeeded | Should -BeTrue
        $logText = Get-SupportZipText $package.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt'
        $logText | Should -Match ([regex]::Escape("refused unproven extraction root for '" + $script:B646Name + "'"))
        $logText | Should -Match "stored LocalPath '<user-profile>' vs games folder '"
        $logText | Should -Not -Match 'TesterAnna'
        $entry = @(Get-SupportZipEntries $package.PackagePath | Where-Object { $_ -like 'metadata/games/zip-*/autosync-log-lines.json' })
        $entry.Count | Should -Be 1
        (Get-SupportZipText $package.PackagePath $entry[0]) | Should -Match 'vs games folder'
    }
}

Describe 'AutoSync with a saved record inside the games folder (issue 646, part two)' {
    BeforeEach {
        $script:logPath = Join-Path $TestDrive ('b646b-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
        $script:B646Screen = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:B646Screen.Add([string]$Object) }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
    }

    It 'unpacks the ZIP when the saved record names another folder in the games folder that the player deleted' {
        # Who it protects: the player who deleted the game folder to let AutoSync unpack it again and was refused on every run.
        $fx = New-B646Fixture
        $gone = Join-Path $fx.Games 'Soccer Brawl old name.teknoparrot'
        Set-B646SavedRecord -Fixture $fx -LocalPath $gone
        $outsideBefore = Get-B646TreeDigest $fx.Outside
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Failed | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 1 -Because (Get-B646Diagnostic $result)
        [IO.File]::ReadAllText((Join-Path $fx.Folder 'data\level.bin')) | Should -Be 'level bytes'
        (Get-B646SavedPath $fx) | Should -Be $fx.Folder
        Test-Path -LiteralPath $gone | Should -BeFalse
        Get-B646TreeDigest $fx.Outside | Should -Be $outsideBefore
        @(Get-ChildItem -LiteralPath $fx.Games -Force | Where-Object { $_.Name -notlike 'TeknoParrot-Manager*' }).Name | Should -Be @($script:B646Name + '.teknoparrot')
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match ([regex]::Escape("stored LocalPath '" + $gone + "' vs games folder '" + $fx.Games + "'"))
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match 'names a folder that no longer exists'
        $next = Invoke-B646AutoSync -Fixture $fx
        $next.Synced | Should -Be 0
        $next.UnsafePathSkipped | Should -Be 0
    }

    It 'does not refuse a complete game folder that was found when the saved folder is gone; only the saved record is corrected' {
        $fx = New-B646Fixture
        $first = Invoke-B646AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-B646Diagnostic $first)
        Set-B646SavedRecord -Fixture $fx -LocalPath (Join-Path $fx.Games 'Soccer Brawl old name.teknoparrot')
        $folderBefore = Get-B646TreeDigest $fx.Folder
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Failed | Should -Be 0 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 0
        Get-B646TreeDigest $fx.Folder | Should -Be $folderBefore
        (Get-B646SavedPath $fx) | Should -Be $fx.Folder
    }

    It 'a game registered with a game file inside the games folder is not refused because of a stale saved record' {
        # Who it protects: the player whose TeknoParrot profile already points into the games folder.
        $fx = New-B646Fixture
        $first = Invoke-B646AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-B646Diagnostic $first)
        $dat = @{ (Get-NormalizedGameKey $script:B646Name) = [pscustomobject]@{ ProfileCode = 'SOCCER'; OriginalName = $script:B646Name; Executable = 'game.exe' } }
        $profile = Join-Path $fx.Profiles 'SOCCER.xml'
        [IO.File]::WriteAllText($profile, ('<GameProfile><GamePath>' + (Join-Path $fx.Folder 'game.exe') + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))
        $profileBefore = (Get-FileHash -LiteralPath $profile -Algorithm SHA256).Hash
        $folderBefore = Get-B646TreeDigest $fx.Folder
        $outsideBefore = Get-B646TreeDigest $fx.Outside
        foreach ($stale in @($fx.OldFolder, (Join-Path $fx.Games 'Soccer Brawl old name.teknoparrot'))) {
            Set-B646SavedRecord -Fixture $fx -LocalPath $stale
            $result = Invoke-B646AutoSync -Fixture $fx -DatIndex $dat
            $result.UnsafePathSkipped | Should -Be 0 -Because ($stale + ': ' + (Get-B646Diagnostic $result))
            $result.Failed | Should -Be 0 -Because ($stale + ': ' + (Get-B646Diagnostic $result))
            $result.Synced | Should -Be 0
            (Get-B646SavedPath $fx) | Should -Be $fx.Folder
            Get-B646TreeDigest $fx.Folder | Should -Be $folderBefore
            Get-B646TreeDigest $fx.Outside | Should -Be $outsideBefore
            (Get-FileHash -LiteralPath $profile -Algorithm SHA256).Hash | Should -Be $profileBefore
        }
    }

    It 'still refuses when the saved folder in the games folder still exists and is a different folder from the one found (two folders)' {
        # Unchanged behavior (issue 637): the player chooses between the two folders; nothing is written.
        $fx = New-B646Fixture
        $first = Invoke-B646AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-B646Diagnostic $first)
        $other = Join-Path $fx.Games 'Soccer Brawl other copy.teknoparrot'
        Copy-Item -LiteralPath $fx.OldFolder -Destination $other -Recurse
        Set-B646SavedRecord -Fixture $fx -LocalPath $other
        $gamesBefore = Get-B646TreeDigest $fx.Games
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 1 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 0
        @($result.FolderConflicts).Count | Should -Be 1
        @($result.FolderConflicts)[0].SavedFolder | Should -Be $other
        @($result.FolderConflicts)[0].ProfileFolder | Should -Be $fx.Folder
        Get-B646TreeDigest $fx.Games | Should -Be $gamesBefore
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match 'stored LocalPath conflicts with the resolved game root'
    }

    It 'still refuses when the saved folder in the games folder still exists and no folder is found for the ZIP' {
        $fx = New-B646Fixture
        $other = Join-Path $fx.Games 'Soccer Brawl other copy.teknoparrot'
        Copy-Item -LiteralPath $fx.OldFolder -Destination $other -Recurse
        Set-B646SavedRecord -Fixture $fx -LocalPath $other
        $gamesBefore = Get-B646TreeDigest $fx.Games
        $result = Invoke-B646AutoSync -Fixture $fx
        $result.UnsafePathSkipped | Should -Be 1 -Because (Get-B646Diagnostic $result)
        $result.Synced | Should -Be 0
        Get-B646TreeDigest $fx.Games | Should -Be $gamesBefore
        (Get-Content -LiteralPath $script:logPath -Raw) | Should -Match 'stored LocalPath conflicts with the new game folder'
    }
}
