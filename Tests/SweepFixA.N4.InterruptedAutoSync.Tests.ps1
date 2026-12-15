#Requires -Module Pester

# SWEEPFIX A / N4: an AutoSync unpack that was stopped partway (crash, power loss, closed window) between "the old game folder was
# moved away" and "the new one was put in place" leaves no game folder, the old one in a hidden .tpm-autosync-<hex> folder beside the
# games folder, and an empty marker file. Before, nothing on screen said where the old folder was, and the screens said "Open Details"
# although AutoSync has no Details screen.
# Now the marker carries a record that TeknoParrot Manager wrote. When the record checks out (a work folder of that exact name directly
# beside the games folder, no links, the writing process is gone) the old folder is put back by one checked rename and the normal
# update goes on. Anything else (no record, a record that points elsewhere, another window still running) stays a safe stop, with plain
# numbered steps. Isolated fake ZIPs and folders under $TestDrive only. Each It names the product change that makes it fail.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFixA N4 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'sfa-n4-autosync-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    # Exactly one TpmProgress per session: an earlier test file can leave its own copy (from a removed $TestDrive) loaded.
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
    $script:logPath = Join-Path $TestDrive 'sfa-n4-autosync.log'
    $script:logWarnShown = $false
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'),
        [System.StringComparer]::OrdinalIgnoreCase)

    # Root\Games is the install folder, Root\Zips the source, Root\State the owned State folder (enables the registration ledger),
    # Root\Backups the owned Backups folder (where the files the ZIP does not contain are saved).
    function New-N4Fixture {
        $root = Join-Path $TestDrive ('n4-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $fx = [pscustomobject]@{
            Root = $root; Games = (Join-Path $root 'Games'); Zips = (Join-Path $root 'Zips')
            Profiles = (Join-Path $root 'UserProfiles'); State = (Join-Path $root 'State'); Backups = (Join-Path $root 'Backups')
            SyncState = (Join-Path $root 'Games\TeknoParrot-Manager.syncstate.json')
        }
        New-Item -ItemType Directory -Path $fx.Games, $fx.Zips, $fx.Profiles, $fx.State, $fx.Backups -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State; Backups = $fx.Backups }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        return $fx
    }

    function New-N4Zip {
        param([string]$Path, [System.Collections.IDictionary]$Entries)
        if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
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

    function New-N4GameZip {
        param($Fixture, [string]$Name, [string]$ExeText = 'exe version one')
        $zip = Join-Path $Fixture.Zips ($Name + '.zip')
        New-N4Zip -Path $zip -Entries ([ordered]@{ 'game.exe' = $ExeText; 'data/level.bin' = ('level of ' + $Name) })
        return $zip
    }

    function Invoke-N4AutoSync {
        param($Fixture, [bool]$DryRun = $false)
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -retroBat $false -datIndex @{} -userProfilesDir $Fixture.Profiles)
    }

    function Get-N4Residue {
        param($Fixture)
        return @(Get-ChildItem -LiteralPath $Fixture.Root -Force -Filter '.tpm-autosync-*') +
            @(Get-ChildItem -LiteralPath $Fixture.Games -Force -Filter '*.extracting')
    }

    # What a stopped unpack leaves behind: <Root>\.tpm-autosync-<hex>\rollback\old-target (the old game folder moved there when
    # -MoveGameAway, else a small old copy when -OldCopyFiles), and <Games>\<Leaf>.extracting. The marker is the record that
    # TeknoParrot Manager writes (-Marker Record, written by a process that is gone), the old empty-file style text 'stale'
    # (-Marker Text), the real product writer (-Marker Product) or a record given as text (-Marker Json).
    function New-N4StoppedUnpack {
        param($Fixture, [string]$Leaf, [switch]$MoveGameAway, [hashtable]$OldCopyFiles = $null,
              [ValidateSet('Record', 'Text', 'Product', 'Json')][string]$Marker = 'Record',
              [int]$ProcessId = 4000000, [int64]$StartTicks = 0, [string]$TransactionRoot = '', [string]$Json = '')
        $tx = Join-Path $Fixture.Root ('.tpm-autosync-' + [guid]::NewGuid().ToString('N'))
        $old = Join-Path $tx 'rollback\old-target'
        $game = Join-Path $Fixture.Games $Leaf
        [void][IO.Directory]::CreateDirectory((Join-Path $tx 'rollback'))
        if ($MoveGameAway) { Move-Item -LiteralPath $game -Destination $old }
        elseif ($null -ne $OldCopyFiles) {
            [void][IO.Directory]::CreateDirectory($old)
            foreach ($name in $OldCopyFiles.Keys) { [IO.File]::WriteAllText((Join-Path $old $name), [string]$OldCopyFiles[$name]) }
        }
        $markerPath = $game + '.extracting'
        $recordRoot = if ($TransactionRoot) { $TransactionRoot } else { $tx }
        switch ($Marker) {
            'Text' { [IO.File]::WriteAllText($markerPath, 'stale') }
            'Product' { New-TpmAutoSyncLiveSentinel -Path $markerPath -TransactionRoot $recordRoot }
            'Json' { [IO.File]::WriteAllText($markerPath, $Json) }
            default {
                $record = [ordered]@{ Schema = 'TPM.AutoSyncMarker.v1'; TransactionRoot = $recordRoot; ProcessId = $ProcessId; ProcessStartTicks = $StartTicks }
                [IO.File]::WriteAllText($markerPath, ($record | ConvertTo-Json -Compress))
            }
        }
        return [pscustomobject]@{ Tx = $tx; Old = $old; Game = $game; Marker = $markerPath }
    }

    function Get-N4Text { return ((@($script:N4Text) -join "`n")) }
    function Get-N4Because {
        param($Result)
        return ((@($Result.TransactionResults) | ForEach-Object { '{0}/{1}: {2}' -f $_.Outcome, $_.ReasonCode, $_.Summary }) -join ' | ') + ' || ' + ((@($script:N4Text) | Select-Object -Last 12) -join ' // ')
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

Describe 'SweepFixA N4 AutoSync after an unpack that was stopped partway' {
    BeforeEach {
        $script:N4Text = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:N4Text.Add([string]$Object) }
        Mock Write-TpmText { [void]$script:N4Text.Add([string]$Text) }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'puts the old folder back, finishes the update and keeps the player''s save when the game folder was moved away' {
        # Mutation: remove the repair (Repair-TpmAutoSyncInterruptedUnpack in Invoke-AutoSync and in the transaction) -> the stale marker
        # stops the game: no game folder, no new game.exe, and the screen names no way out.
        $fx = New-N4Fixture
        $name = 'Alpha Game (1.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $target = Join-Path $fx.Games $name
        [IO.File]::WriteAllText((Join-Path $target 'save.dat'), 'the player save')
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Record
        Test-Path -LiteralPath $target | Should -BeFalse
        [void](New-N4GameZip -Fixture $fx -Name $name -ExeText 'exe version two, changed')
        $script:N4Text.Clear()

        $result = Invoke-N4AutoSync -Fixture $fx

        $result.Failed | Should -Be 0 -Because (Get-N4Because $result)
        $result.Synced | Should -Be 1 -Because (Get-N4Because $result)
        Test-Path -LiteralPath $target -PathType Container | Should -BeTrue
        [IO.File]::ReadAllText((Join-Path $target 'game.exe')) | Should -BeExactly 'exe version two, changed'
        $saveKept = (Test-Path -LiteralPath (Join-Path $target 'save.dat')) -or
            @(Get-ChildItem -LiteralPath (Join-Path $fx.Backups 'AutoSyncReplaced') -Recurse -File -Filter 'save.dat' -ErrorAction SilentlyContinue).Count -gt 0
        $saveKept | Should -BeTrue
        Test-Path -LiteralPath $stopped.Marker | Should -BeFalse
        @(Get-N4Residue $fx).Count | Should -Be 0
        Get-N4Text | Should -Match 'put the old game folder back first'
        Get-N4Text | Should -Not -Match 'Details'
    }

    It 'puts the old folder back when the games folder sits right under a drive (E:\Games style)' {
        # Who it protects: a player whose games folder is X:\Games. Mutation: trim the trailing backslash of the parent before comparing (the old code)
        # -> "X:" never equals "X:\", the repair returns NO_RECORD and the player gets the manual steps instead of the automatic put-back.
        $letter = $null
        foreach ($candidate in [char[]]'ZYXWVUTSRQPON') { if (-not (Test-Path -LiteralPath ('{0}:\' -f $candidate))) { $letter = $candidate; break } }
        if (-not $letter) { Set-ItResult -Skipped -Because 'no free drive letter for a substituted drive'; return }
        $driveRoot = Join-Path $TestDrive ('n4-drive-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][IO.Directory]::CreateDirectory($driveRoot)
        $drive = '{0}:' -f $letter
        & subst.exe $drive $driveRoot | Out-Null
        if ($LASTEXITCODE -ne 0) { Set-ItResult -Skipped -Because 'a substituted drive could not be made'; return }
        try {
            $games = $drive + '\Games'
            $game = $games + '\Alpha Game (1.00)[TP]'
            $tx = $drive + '\.tpm-autosync-' + [guid]::NewGuid().ToString('N')
            $old = $tx + '\rollback\old-target'
            [void][IO.Directory]::CreateDirectory($games)
            [void][IO.Directory]::CreateDirectory($old)
            [IO.File]::WriteAllText($old + '\save.dat', 'the player save')
            $record = [ordered]@{ Schema = 'TPM.AutoSyncMarker.v1'; TransactionRoot = $tx; ProcessId = 4000000; ProcessStartTicks = 0 }
            [IO.File]::WriteAllText($game + '.extracting', ($record | ConvertTo-Json -Compress))

            $repair = Repair-TpmAutoSyncInterruptedUnpack -MarkerPath ($game + '.extracting') -TargetPath $game -InstallFolder $games

            $repair.Repaired | Should -BeTrue -Because ([string]$repair.Reason + ' ' + [string]$repair.Error)
            $repair.PutBack | Should -BeTrue
            [IO.File]::ReadAllText($game + '\save.dat') | Should -BeExactly 'the player save'
            Test-Path -LiteralPath ($game + '.extracting') | Should -BeFalse
        } finally {
            & subst.exe $drive /d | Out-Null
        }
    }

    It 'can read the marker that TeknoParrot Manager writes' {
        # Mutation: write an empty marker again (drop the record in New-TpmAutoSyncLiveSentinel) -> the repair finds no record and does nothing.
        $fx = New-N4Fixture
        $name = 'Bravo Game (2.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Product

        $repair = Repair-TpmAutoSyncInterruptedUnpack -MarkerPath $stopped.Marker -TargetPath $stopped.Game -InstallFolder $fx.Games

        $repair.Repaired | Should -BeTrue -Because ([string]$repair.Reason + ' ' + [string]$repair.Error)
        $repair.PutBack | Should -BeTrue
        Test-Path -LiteralPath $stopped.Game -PathType Container | Should -BeTrue
        [IO.File]::ReadAllText((Join-Path $stopped.Game 'game.exe')) | Should -BeExactly 'exe version one'
        Test-Path -LiteralPath $stopped.Marker | Should -BeFalse
        @(Get-N4Residue $fx).Count | Should -Be 0
    }

    It 'names the marker file and the next steps for an old marker without a record, and changes nothing' {
        # Mutation: keep "Open Details" in the stale-marker summary, or drop the numbered steps -> the line shows Details and no file name.
        $fx = New-N4Fixture
        $name = 'Charlie Game (3.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $target = Join-Path $fx.Games $name
        $exeBefore = [IO.File]::ReadAllText((Join-Path $target 'game.exe'))
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -Marker Text
        [void](New-N4GameZip -Fixture $fx -Name $name -ExeText 'exe version two, changed')
        $script:N4Text.Clear()

        $result = Invoke-N4AutoSync -Fixture $fx

        $result.Failed | Should -Be 1 -Because (Get-N4Because $result)
        @($result.TransactionResults)[0].ReasonCode | Should -BeExactly 'STALE_EXTRACTION_MARKER'
        $notes = (@($result.FailureNotes) -join "`n")
        $notes | Should -Match ([regex]::Escape($stopped.Marker))
        $notes | Should -Match 'Delete this file'
        $notes | Should -Match 'Then run AutoSync again'
        Get-N4Text | Should -Match ([regex]::Escape($stopped.Marker))
        Get-N4Text | Should -Not -Match 'Details'
        $notes | Should -Not -Match 'Details'
        Test-Path -LiteralPath $stopped.Marker | Should -BeTrue
        [IO.File]::ReadAllText((Join-Path $target 'game.exe')) | Should -BeExactly $exeBefore
    }

    It 'shows where the old folder probably is when the game folder is missing and the marker cannot be trusted, and moves nothing' {
        # Mutation: drop the leftover-copy lookup (Get-TpmAutoSyncLeftoverOldCopies) or the "Move that folder to" step -> the player is not told where the game is.
        $fx = New-N4Fixture
        $name = 'Delta Game (4.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Text
        [void](New-N4GameZip -Fixture $fx -Name $name -ExeText 'exe version two, changed')
        $script:N4Text.Clear()

        $result = Invoke-N4AutoSync -Fixture $fx

        @($result.TransactionResults)[0].ReasonCode | Should -BeExactly 'STALE_EXTRACTION_MARKER' -Because (Get-N4Because $result)
        Get-N4Text | Should -Match ([regex]::Escape($stopped.Old))
        Get-N4Text | Should -Match 'Move that folder to'
        Get-N4Text | Should -Match ([regex]::Escape($fx.Games))
        Get-N4Text | Should -Not -Match 'Details'
        Test-Path -LiteralPath (Join-Path $stopped.Old 'game.exe') | Should -BeTrue
        Test-Path -LiteralPath $stopped.Game | Should -BeFalse
        Test-Path -LiteralPath $stopped.Marker | Should -BeTrue
    }

    It 'leaves a game alone that another window is still unpacking' {
        # Mutation: skip the owner check in Repair-TpmAutoSyncInterruptedUnpack -> the second window moves the folder under the first one.
        $fx = New-N4Fixture
        $name = 'Echo Game (5.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $ticks = [int64]638000000000000000
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Record -ProcessId 4242 -StartTicks $ticks
        [void](New-N4GameZip -Fixture $fx -Name $name -ExeText 'exe version two, changed')
        Mock Get-Process { [pscustomobject]@{ Id = 4242; StartTime = [datetime]::new([int64]638000000000000000, [System.DateTimeKind]::Utc) } } -ParameterFilter { $Id -eq 4242 }
        $script:N4Text.Clear()

        $result = Invoke-N4AutoSync -Fixture $fx

        @($result.TransactionResults)[0].ReasonCode | Should -BeExactly 'AUTOSYNC_STILL_RUNNING' -Because (Get-N4Because $result)
        Get-N4Text | Should -Match 'Another TeknoParrot Manager window'
        Get-N4Text | Should -Match 'run AutoSync again'
        Get-N4Text | Should -Not -Match 'Details'
        Test-Path -LiteralPath $stopped.Marker | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $stopped.Old 'game.exe') | Should -BeTrue
        Test-Path -LiteralPath $stopped.Game | Should -BeFalse
    }

    It 'does not trust a record that points anywhere but its own work folder beside the games folder' -ForEach @(
        @{ Why = 'a work folder on another drive path'; Kind = 'Outside' }
        @{ Why = 'a folder name that is not a work folder name'; Kind = 'BadName' }
        @{ Why = 'a record of another program'; Kind = 'BadSchema' }
        @{ Why = 'a record without a process'; Kind = 'NoProcess' }
    ) {
        # Mutation: accept any TransactionRoot from the record, or skip the Schema or ProcessId checks -> the folder in the record is moved.
        $fx = New-N4Fixture
        $name = 'Foxtrot Game (6.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $stopped = $null
        switch ($Kind) {
            'Outside' {
                $elsewhere = Join-Path $TestDrive ('n4-elsewhere-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
                $outsideRoot = Join-Path $elsewhere ('.tpm-autosync-' + [guid]::NewGuid().ToString('N'))
                $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Record -TransactionRoot $outsideRoot
                # The old folder is where the (untrusted) record says, so a wrong repair would move it.
                [void][IO.Directory]::CreateDirectory((Join-Path $outsideRoot 'rollback'))
                Move-Item -LiteralPath $stopped.Old -Destination (Join-Path $outsideRoot 'rollback\old-target')
                $movedOld = Join-Path $outsideRoot 'rollback\old-target'
            }
            'BadName' {
                $badRoot = Join-Path $fx.Root '.tpm-autosync-notahexname'
                $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Record -TransactionRoot $badRoot
                [void][IO.Directory]::CreateDirectory((Join-Path $badRoot 'rollback'))
                Move-Item -LiteralPath $stopped.Old -Destination (Join-Path $badRoot 'rollback\old-target')
                $movedOld = Join-Path $badRoot 'rollback\old-target'
            }
            'BadSchema' {
                $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Json -Json '{"Schema":"Other.Program.v1","TransactionRoot":"x","ProcessId":4000000,"ProcessStartTicks":0}'
                $movedOld = $stopped.Old
            }
            'NoProcess' {
                $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Record -ProcessId 0
                $movedOld = $stopped.Old
            }
        }
        [void](New-N4GameZip -Fixture $fx -Name $name -ExeText 'exe version two, changed')
        $script:N4Text.Clear()

        $result = Invoke-N4AutoSync -Fixture $fx

        @($result.TransactionResults)[0].ReasonCode | Should -BeExactly 'STALE_EXTRACTION_MARKER' -Because ($Why + ': ' + (Get-N4Because $result))
        Test-Path -LiteralPath (Join-Path $movedOld 'game.exe') | Should -BeTrue -Because $Why
        Test-Path -LiteralPath $stopped.Game | Should -BeFalse -Because $Why
        Test-Path -LiteralPath $stopped.Marker | Should -BeTrue -Because $Why
    }

    It 'keeps the old folder and says where it is when the new folder was already in place' {
        # Mutation: delete the old folder with the work folder (remove the keep branch) -> nothing is left to go back to; or skip the notice -> the player is not told.
        $fx = New-N4Fixture
        $name = 'Golf Game (7.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -OldCopyFiles @{ 'game.exe' = 'the old exe'; 'save.dat' = 'old save' } -Marker Record
        $script:N4Text.Clear()

        $result = Invoke-N4AutoSync -Fixture $fx

        $result.Failed | Should -Be 0 -Because (Get-N4Because $result)
        [IO.File]::ReadAllText((Join-Path $stopped.Old 'game.exe')) | Should -BeExactly 'the old exe'
        [IO.File]::ReadAllText((Join-Path $stopped.Old 'save.dat')) | Should -BeExactly 'old save'
        Test-Path -LiteralPath $stopped.Marker | Should -BeFalse
        Get-N4Text | Should -Match ([regex]::Escape($stopped.Old))
        Get-N4Text | Should -Match 'It may hold your saves and settings\. Copy anything you want back before you delete it\.'
        Get-N4Text | Should -Not -Match 'once the game works'
        (@($result.FailureNotes) -join "`n") | Should -Match ([regex]::Escape($stopped.Old))
        [IO.File]::ReadAllText((Join-Path (Join-Path $fx.Games $name) 'game.exe')) | Should -BeExactly 'exe version one'
    }

    It 'a preview does not repair anything' {
        # Mutation: run the repair in a dry run -> the preview moves the old folder back.
        $fx = New-N4Fixture
        $name = 'Hotel Game (8.00)[TP]'
        [void](New-N4GameZip -Fixture $fx -Name $name)
        $first = Invoke-N4AutoSync -Fixture $fx
        $first.Synced | Should -Be 1 -Because (Get-N4Because $first)
        $stopped = New-N4StoppedUnpack -Fixture $fx -Leaf $name -MoveGameAway -Marker Record
        [void](New-N4GameZip -Fixture $fx -Name $name -ExeText 'exe version two, changed')

        [void](Invoke-N4AutoSync -Fixture $fx -DryRun $true)

        Test-Path -LiteralPath $stopped.Game | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $stopped.Old 'game.exe') | Should -BeTrue
        Test-Path -LiteralPath $stopped.Marker | Should -BeTrue
    }

    It 'gives the steps for the rebuild screen in its own words, and does not guess between several old folders' {
        # Mutation: hard-code "run AutoSync again" in Get-TpmAutoSyncAttentionLines, or name the first of several old folders as the one.
        $fx = New-N4Fixture
        $target = Join-Path $fx.Games 'Game X'
        $one = [pscustomobject]@{ TechnicalDetails = [pscustomobject]@{ TargetPath = $target; MarkerPaths = @(($target + '.extracting')); LeftoverOldCopies = @('C:\work\.tpm-autosync-a\rollback\old-target') } }
        $many = [pscustomobject]@{ TechnicalDetails = [pscustomobject]@{ TargetPath = $target; MarkerPaths = @(($target + '.extracting')); LeftoverOldCopies = @('C:\work\.tpm-autosync-a\rollback\old-target', 'C:\work\.tpm-autosync-b\rollback\old-target') } }

        $oneText = (@(Get-TpmAutoSyncAttentionLines -TransactionResult $one -AgainText 'run the rebuild again') -join "`n")
        $manyText = (@(Get-TpmAutoSyncAttentionLines -TransactionResult $many) -join "`n")

        $oneText | Should -Match 'Then run the rebuild again\.'
        $oneText | Should -Not -Match 'run AutoSync again'
        $oneText | Should -Match 'probably here: C:\\work\\\.tpm-autosync-a'
        $oneText | Should -Match '1\) Move that folder to'
        $oneText | Should -Match ('2\) Delete this file: ' + [regex]::Escape($target + '.extracting'))
        # The game folder is there, so no step asks for a move and the marker is the first step.
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $presentText = (@(Get-TpmAutoSyncAttentionLines -TransactionResult $one) -join "`n")
        $presentText | Should -Not -Match 'Move that folder'
        $presentText | Should -Match ('1\) Delete this file: ' + [regex]::Escape($target + '.extracting'))
        $manyText | Should -Match 'in one of these'
        $manyText | Should -Match 'Move the one that holds this game'
        $manyText | Should -Not -Match 'Move that folder'
    }
}
