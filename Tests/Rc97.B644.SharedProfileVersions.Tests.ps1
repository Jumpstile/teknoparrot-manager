#Requires -Module Pester

# B644 (#644): two versions of one game that share one TeknoParrot profile. AutoSync sets up the first, leaves the
# second as it is and says so plainly; the game list names a hidden version. Isolated fake ZIPs and folders under
# TestDrive only; run on the test PC by the coordinator.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'B644 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'b644-autosync-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    # Exactly one TpmProgress per session: an earlier test file can leave its own copy (from a removed $TestDrive)
    # loaded, so the first real extraction here would start from that foreign module state.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:PostgresRecoveryResumeState = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'b644-autosync.log'
    $script:logWarnShown = $false
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'),
        [System.StringComparer]::OrdinalIgnoreCase)

    # Root\Games is the install folder (as configured), Root\Zips the source,
    # Root\State the owned State folder that enables the registration ledger.
    function New-Fix41Fixture {
        $root = Join-Path $TestDrive ('f41-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $fx = [pscustomobject]@{
            Root = $root; Games = (Join-Path $root 'Games'); Zips = (Join-Path $root 'Zips')
            Profiles = (Join-Path $root 'UserProfiles'); State = (Join-Path $root 'State')
            SyncState = (Join-Path $root 'Games\TeknoParrot-Manager.syncstate.json')
            Ledger = (Join-Path $root 'State\TPM-RegistrationLedger.json')
        }
        New-Item -ItemType Directory -Path $fx.Games, $fx.Zips, $fx.Profiles, $fx.State -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        return $fx
    }

    function New-Fix41Zip {
        param([string]$Path, [System.Collections.IDictionary]$Entries)
        $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
        try {
            $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $Entries.Keys) {
                    $entry = $archive.CreateEntry([string]$name)
                    $writer = New-Object IO.StreamWriter($entry.Open(), (New-Object Text.UTF8Encoding($false)))
                    try { $writer.Write([string]$Entries[$name]) } finally { $writer.Dispose() }
                }
            } finally { $archive.Dispose() }
        } finally { $stream.Dispose() }
    }

    function New-Fix41GameZip {
        param($Fixture, [string]$Name)
        $zip = Join-Path $Fixture.Zips ($Name + '.zip')
        New-Fix41Zip -Path $zip -Entries ([ordered]@{ 'game.exe' = ('exe of ' + $Name); 'data/level.bin' = ('level of ' + $Name) })
        return $zip
    }

    function Invoke-Fix41AutoSync {
        param($Fixture, [bool]$DryRun = $false, [bool]$RetroBat = $false, [hashtable]$DatIndex = @{})
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -retroBat $RetroBat -datIndex $DatIndex -userProfilesDir $Fixture.Profiles)
    }

    function Get-Fix41TreeDigest {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '<absent>' }
        $prefix = [IO.Path]::GetFullPath($Path).TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($prefix.Length)
            if ($_.PSIsContainer) { $relative + '|dir' } else { $relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n")
    }

    function Get-Fix41Residue {
        param($Fixture)
        return @(Get-ChildItem -LiteralPath $Fixture.Root -Force -Filter '.tpm-autosync-*') +
            @(Get-ChildItem -LiteralPath $Fixture.Games -Force -Filter '*.extracting')
    }

    function Get-Fix41LedgerUnit {
        param($Fixture, [string]$SourceName)
        $read = Read-TpmRegistrationLedger -Path $Fixture.Ledger
        if ($read.Status -ne 'Ok') { throw ('Ledger was {0}' -f $read.Status) }
        $units = @(@($read.Document.Operations)[-1].Units)
        return @($units | Where-Object { [string]$_.Folder -eq $SourceName })[0]
    }

    # Result detail for -Because: shows which refusal or transaction failure produced an unexpected count or
    # outcome. Never throws, so a missing property cannot hide the real result.
    function Get-Fix41Diagnostic {
        param($Result)
        try {
            $parts = New-Object System.Collections.Generic.List[string]
            foreach ($name in @('Synced', 'Failed', 'UnsafePathSkipped', 'Skipped', 'UpToDate', 'WouldSync', 'EvidenceRefused', 'EvidenceMessage', 'EvidenceStopped')) {
                if ($Result -is [System.Collections.IDictionary] -and $Result.Contains($name)) { [void]$parts.Add(('{0}={1}' -f $name, $Result[$name])) }
            }
            foreach ($tx in @($Result.TransactionResults)) {
                if ($null -eq $tx) { continue }
                $technical = Get-TpmTransactionField -Object $tx -Name 'TechnicalDetails'
                $cleanup = Get-TpmTransactionField -Object $tx -Name 'Cleanup'
                [void]$parts.Add(('tx: Outcome={0} Reason={1} Stage={2} Error={3} Errors={4} Residue={5}' -f
                    (Get-TpmTransactionField -Object $tx -Name 'Outcome'),
                    (Get-TpmTransactionField -Object $tx -Name 'ReasonCode'),
                    (Get-TpmTransactionField -Object $technical -Name 'Stage'),
                    (Get-TpmTransactionField -Object $technical -Name 'Error'),
                    (@(Get-TpmTransactionField -Object $tx -Name 'Errors' -Default @()) -join ' | '),
                    (@(Get-TpmTransactionField -Object $cleanup -Name 'ResiduePaths' -Default @()) -join ';')))
            }
            return ($parts -join '; ')
        } catch { return ('diagnostic unavailable: ' + $_.Exception.Message) }
    }
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    # The progress module was imported from this file's $TestDrive; do not leave it loaded for the next file.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'B644: two versions of one game that share one TeknoParrot profile' {
    BeforeAll {
        $script:V307 = 'Minecraft Dungeons Arcade (3.07)(2021)[Raw Thrills Linux PC][TP]'
        $script:V500 = 'Minecraft Dungeons Arcade (5.00)(2021)[Raw Thrills Linux PC][TP]'
        $script:SharedDat = @{}
        foreach ($n in @($script:V307, $script:V500)) { $script:SharedDat[(Get-NormalizedGameKey $n)] = [pscustomobject]@{ ProfileCode = 'Minecraft'; OriginalName = $n; Executable = 'game.exe' } }
    }
    BeforeEach {
        $script:b644Lines = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:b644Lines.Add([string]$Text) }
        Mock Write-Host { }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'sets up the first version, leaves the second alone with a plain message and the Rebuild pointer, and loses nothing' {
        # Mutation: drop the same-profile branch in Resolve-TpmAutoSyncNewGameFolder -> the old "could not be sure it was the right folder" wording and an unsafe-path count return.
        $fx = New-Fix41Fixture
        foreach ($n in @($script:V307, $script:V500)) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $script:SharedDat

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.Skipped | Should -Be 1
        $result.UnsafePathSkipped | Should -Be 0
        @($result.RefusedNames).Count | Should -Be 0
        $folders = @(Get-ChildItem -LiteralPath $fx.Games -Directory)
        $folders.Count | Should -Be 1
        $first = $folders[0].Name
        $second = @($script:V307, $script:V500) | Where-Object { $_ -ne $first }
        Test-Path -LiteralPath (Join-Path $fx.Games $second) | Should -BeFalse
        @(Get-Fix41Residue $fx).Count | Should -Be 0
        $note = (@($result.FailureNotes) -join "`n")
        $note | Should -Match 'one game profile for both versions'
        $note | Should -Match 'cannot both be set up at the same time'
        $note | Should -Match ([regex]::Escape("'$first' was set up and '$second' was left as it is"))
        $note | Should -Match 'Restore backup and choose 5 \(Rebuild one game from its ZIP\)'
        $note | Should -Match 'current folder is kept and can be put back'
        $note | Should -Not -Match 'could not be sure'
        $unit = Get-Fix41LedgerUnit -Fixture $fx -SourceName $second
        [string]$unit.Reason | Should -Match '^SAME_PROFILE_OTHER_VERSION'
        [string]$unit.Reason | Should -Match ([regex]::Escape($first))
        $log = [IO.File]::ReadAllText($script:logPath)
        $log | Should -Not -Match 'refused unproven extraction root'
    }

    It 'next run: the game list names the hidden version in one line, and the set-up folder is byte for byte unchanged' {
        # Mutation: drop Get-TpmOtherVersionHiddenNote from Select-GamesInteractive -> the version silently disappears from the list.
        $fx = New-Fix41Fixture
        [void](New-Fix41GameZip -Fixture $fx -Name $script:V307)
        [void](New-Fix41GameZip -Fixture $fx -Name $script:V500)
        $folder = Join-Path $fx.Games $script:V307
        [void][IO.Directory]::CreateDirectory($folder)
        [IO.File]::WriteAllText((Join-Path $folder 'game.exe'), 'exe of 3.07')
        [IO.File]::WriteAllText((Join-Path $folder 'save.dat'), 'my save')
        $before = Get-Fix41TreeDigest $folder

        $result = Select-GamesInteractive -zipSource $fx.Zips -installFolder $fx.Games -datIndex $script:SharedDat -userProfilesDir $fx.Profiles
        $combined = Select-GamesInteractiveCombined -zipSourceMain $fx.Zips -zipSourceSupp (Join-Path $fx.Root 'NoSupp') -installFolder $fx.Games -datIndex $script:SharedDat -userProfilesDir $fx.Profiles

        ($null -eq $result) | Should -BeTrue
        $lines = @($script:b644Lines | Where-Object { $_ -like '*is not shown because*' })
        $lines.Count | Should -BeGreaterOrEqual 1
        $lines[0] | Should -Match ([regex]::Escape("'$($script:V500)' is not shown because '$($script:V307)' of the same game is set up"))
        $lines[0] | Should -Match 'Restore backup and choose 5 \(Rebuild one game from its ZIP\)'
        @($lines | Where-Object { $_ -like "*'$($script:V307)' is not shown*" }).Count | Should -Be 0
        Get-Fix41TreeDigest $folder | Should -BeExactly $before
    }

    It 'run: a second version whose program is in a different place still gets the Rebuild pointer, because Rebuild can switch to it' {
        # Mutation: ask for the same place again -> Minecraft (5.00 keeps its program in pm\g7\minecraft) loses the pointer it can now use.
        $fx = New-Fix41Fixture
        [void](New-Fix41GameZip -Fixture $fx -Name $script:V307)
        New-Fix41Zip -Path (Join-Path $fx.Zips ($script:V500 + '.zip')) -Entries ([ordered]@{ 'pm/g7/minecraft/game.exe' = 'exe of 5.00'; 'data/level.bin' = 'level' })

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $script:SharedDat

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $note = (@($result.FailureNotes) -join "`n")
        $note | Should -Match 'cannot both be set up at the same time'
        $note | Should -Match ([regex]::Escape("'$($script:V307)' was set up and '$($script:V500)' was left as it is"))
        $note | Should -Match 'Restore backup and choose 5 \(Rebuild one game from its ZIP\)'
        $note | Should -Not -Match 'cannot switch'
    }

    It 'game list: a hidden version whose program is in a different place is named and gets the Rebuild pointer' {
        # Mutation: ask for the same place again in Test-TpmZipCanSwitchTo -> the version is named but the pointer it can use is missing.
        $fx = New-Fix41Fixture
        [void](New-Fix41GameZip -Fixture $fx -Name $script:V307)
        New-Fix41Zip -Path (Join-Path $fx.Zips ($script:V500 + '.zip')) -Entries ([ordered]@{ 'pm/g7/minecraft/game.exe' = 'exe of 5.00' })
        $folder = Join-Path $fx.Games $script:V307
        [void][IO.Directory]::CreateDirectory($folder)
        [IO.File]::WriteAllText((Join-Path $folder 'game.exe'), 'exe of 3.07')
        $before = Get-Fix41TreeDigest $folder

        $null = Select-GamesInteractive -zipSource $fx.Zips -installFolder $fx.Games -datIndex $script:SharedDat -userProfilesDir $fx.Profiles

        $lines = @($script:b644Lines | Where-Object { $_ -like '*is not shown because*' })
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match ([regex]::Escape("'$($script:V500)' is not shown because '$($script:V307)' of the same game is set up"))
        $lines[0] | Should -Match 'cannot both be set up at the same time'
        $lines[0] | Should -Match 'Restore backup and choose 5 \(Rebuild one game from its ZIP\)'
        $lines[0] | Should -Not -Match 'cannot switch'
        Get-Fix41TreeDigest $folder | Should -BeExactly $before
    }

    It 'a game set up from its own ZIP shows no extra line' {
        # Mutation: add the line for every hidden ZIP -> a normal single-version game gets a confusing note.
        $fx = New-Fix41Fixture
        $name = 'Solo Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.Games $name))
        [IO.File]::WriteAllText((Join-Path $fx.Games ($name + '\game.exe')), 'exe')
        $dat = @{ (Get-NormalizedGameKey $name) = [pscustomobject]@{ ProfileCode = 'SOLO'; OriginalName = $name; Executable = 'game.exe' } }

        $null = Select-GamesInteractive -zipSource $fx.Zips -installFolder $fx.Games -datIndex $dat -userProfilesDir $fx.Profiles

        @($script:b644Lines | Where-Object { $_ -like '*is not shown because*' }).Count | Should -Be 0
    }

    It 'two games with alike names but no shared profile code keep the old refusal and wording' {
        # Mutation: treat every claimed-key refusal as the same-profile case -> a different game is told it is another version.
        $a = 'Quebec Game (JPN)[TP]'
        $b = 'Quebec Game (USA)[TP]'
        $fx = New-Fix41Fixture
        foreach ($n in @($a, $b)) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex @{}

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 1
        @($result.RefusedNames).Count | Should -Be 1
        $refused = [string]@($result.RefusedNames)[0]
        $log = [IO.File]::ReadAllText($script:logPath)
        $log | Should -Match ([regex]::Escape("refused unproven extraction root for '$refused'"))
        $log | Should -Match 'another ZIP in this run already created a new folder for the same game'
        $log | Should -Not -Match 'SAME_PROFILE'
        (@($result.FailureNotes) -join "`n") | Should -Not -Match 'one game profile'
        [string](Get-Fix41LedgerUnit -Fixture $fx -SourceName $refused).Reason | Should -Be 'UNPROVEN_EXTRACTION_ROOT'
    }

    It 'two different games with different profile codes are both set up, with no version message' {
        # Mutation: claim a name instead of the profile code -> the second game is told it is another version.
        $a = 'Romeo Game (2004)[Taito Type X][TP]'
        $b = 'Romeo Game (2011)[Taito NESICAxLive][TP]'
        $alternates = New-Object System.Collections.Generic.List[object]
        [void]$alternates.Add([pscustomobject]@{ ProfileCode = 'ROMEOB'; OriginalName = $b; Executable = 'game.exe' })
        $dat = @{ (Get-NormalizedGameKey $a) = [pscustomobject]@{ ProfileCode = 'ROMEOA'; OriginalName = $a; Executable = 'game.exe'; Alternates = $alternates } }
        $fx = New-Fix41Fixture
        foreach ($n in @($a, $b)) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 2 -Because (Get-Fix41Diagnostic $result)
        @($result.FailureNotes).Count | Should -Be 0
    }
}

Describe 'B644: Rebuild with two ZIPs that fit one game asks which one and keeps the old folder' {
    BeforeEach {
        Mock Write-Host { }
        Mock Get-TpmFolderProcesses { @() }
        Mock Get-TpmDatFilesForGame { $null }
        Mock Read-TpmResetRestoreAnswer { 'YES' }
    }
    AfterEach { $script:TpmOwnedLayout = $null }

    It 'offers both ZIPs, rebuilds from the chosen one, keeps the 3.07 folder, and can put it back unchanged' {
        # Mutation: pick the first ZIP without asking -> the player cannot choose 5.00 over 3.07.
        $fx = New-Fix41Fixture
        $backups = Join-Path $fx.Root 'Backups'
        [void][IO.Directory]::CreateDirectory($backups)
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State; Backups = $backups }
        $folder = Join-Path $fx.Games 'Papa Game (3.07)'
        [void][IO.Directory]::CreateDirectory($folder)
        [IO.File]::WriteAllText((Join-Path $folder 'game.exe'), 'exe 3.07')
        [IO.File]::WriteAllText((Join-Path $folder 'save.dat'), 'my save')
        New-Fix41Zip -Path (Join-Path $fx.Zips 'Papa Game (3.07).zip') -Entries ([ordered]@{ 'game.exe' = 'exe 3.07' })
        New-Fix41Zip -Path (Join-Path $fx.Zips 'Papa Game (5.00).zip') -Entries ([ordered]@{ 'game.exe' = 'exe 5.00' })
        $oldDigest = Get-Fix41TreeDigest $folder
        $script:b644Rows = @()
        Mock Read-TpmNumberedListChoice { $script:b644Rows = @($Rows); $pick = -1; for ($i = 0; $i -lt @($Rows).Count; $i++) { if (@($Rows)[$i] -like '*5.00*') { $pick = $i } }; return $pick }
        $game = [pscustomobject]@{ Code = 'PAPA'; Name = 'Papa Game'; Folder = $folder; GamePath = (Join-Path $folder 'game.exe') }

        $result = Invoke-TpmRebuildOneGame -Game $game -InstallFolder $fx.Games -ZipSources @($fx.Zips) -SyncStatePath $fx.SyncState

        $script:b644Rows.Count | Should -Be 2
        $result.Outcome | Should -Be 'SUCCEEDED' -Because (([string]$result.ReasonCode) + ' | ' + ([string]$result.Summary))
        [IO.File]::ReadAllText((Join-Path $folder 'game.exe')) | Should -BeExactly 'exe 5.00'
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $kept.Count | Should -Be 1
        Get-Fix41TreeDigest $kept[0].Path | Should -BeExactly $oldDigest

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games

        $back.Outcome | Should -Be 'SUCCEEDED'
        Get-Fix41TreeDigest $folder | Should -BeExactly $oldDigest
    }
}
