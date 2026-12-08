#Requires -Module Pester

# RC9.7 batch B644M: TeknoParrot's own window should stay behind the game when it is started from LaunchBox.
# A new LaunchBox TeknoParrot entry gets --startMinimized with no question. An existing entry is asked about once (Yes or No), with
# backup, read-back, undo and a remembered answer. The production script is parsed and only its function definitions are
# dot-sourced; no top-level product code runs. Everything lives under TestDrive with a made-up LaunchBox folder.
# What this CANNOT prove: that TeknoParrot builds older than 1.0.0.2356 accept --startMinimized, or what a real LaunchBox shows.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'B644M tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:SmFile = Join-Path $TestDrive 'tpm-sm-functions.ps1'
    [System.IO.File]::WriteAllText($script:SmFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:SmFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    # The two field lists New-LaunchBoxGameEntry reads are script-level assignments, not functions: take them from the product text.
    foreach ($assignment in @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -like '$script:LaunchBoxGame*Fields' }, $true))) { Invoke-Expression $assignment.Extent.Text }

    $script:SmAst = $ast
    $script:SmId = '6d5dc38a-3bd3-4b93-bbb2-8f4d3ef0aaad'

    # A LaunchBox folder next to a TeknoParrot folder. Emulators.xml is written the way LaunchBox writes it (declaration, CRLF, indentation);
    # -Emulators is the text of the Emulator entries (none by default).
    function New-SmFixture {
        param([string]$Emulators = '', [switch]$NoEmulatorsFile)
        $root = Join-Path $TestDrive ('sm-' + [guid]::NewGuid().ToString('N'))
        $lb = Join-Path $root 'LaunchBox'
        $tp = Join-Path $root 'TeknoParrot'
        $profiles = Join-Path $tp 'UserProfiles'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $lb 'Data\Platforms'))
        [void][System.IO.Directory]::CreateDirectory($profiles)
        $game = Join-Path $root 'Game.exe'
        [System.IO.File]::WriteAllText($game, 'game')
        [System.IO.File]::WriteAllText((Join-Path $profiles 'GameA.xml'), "<GameProfile><Description>Game A</Description><GamePath>$game</GamePath></GameProfile>")
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms.xml'), '<LaunchBox />')
        $emulatorsPath = Join-Path $lb 'Data\Emulators.xml'
        if (-not $NoEmulatorsFile) {
            $text = "<?xml version=`"1.0`" standalone=`"yes`"?>`r`n<LaunchBox>`r`n" + $Emulators + "  <EmulatorPlatform>`r`n    <Emulator>$($script:SmId)</Emulator>`r`n    <Platform>Arcade</Platform>`r`n    <CommandLine></CommandLine>`r`n  </EmulatorPlatform>`r`n</LaunchBox>"
            [System.IO.File]::WriteAllText($emulatorsPath, $text, (New-Object System.Text.UTF8Encoding $false))
        }
        return [pscustomobject]@{ Root = $lb; Tp = $tp; Profiles = $profiles; Backups = (Join-Path $root 'Backups'); Emulators = $emulatorsPath; Config = (Join-Path $root 'config.json') }
    }

    # One TeknoParrot emulator entry that points at this fixture's TeknoParrot, with the given command line.
    function New-SmEntry {
        param([string]$TpRoot, [string]$LbRoot, [string]$CommandLine = '--profile=%romfile%.xml', [string]$Id = $script:SmId, [string]$ApplicationPath = '')
        if (-not $ApplicationPath) { $ApplicationPath = Get-RelativePath $LbRoot (Join-Path $TpRoot 'TeknoParrotUi.exe') }
        return "  <Emulator>`r`n    <ApplicationPath>$ApplicationPath</ApplicationPath>`r`n    <CommandLine>$CommandLine</CommandLine>`r`n    <ID>$Id</ID>`r`n    <Title>TeknoParrot</Title>`r`n  </Emulator>`r`n"
    }

    # A LaunchBox whose one TeknoParrot entry points at this fixture's TeknoParrot (the relative path is the same for every fixture).
    function New-SmEntryFixture {
        param([string]$CommandLine = '--profile=%romfile%.xml')
        $probe = New-SmFixture
        return (New-SmFixture -Emulators (New-SmEntry -TpRoot $probe.Tp -LbRoot $probe.Root -CommandLine $CommandLine))
    }

    function Get-SmHash { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

    # The setting as the settings file holds it ('' when there is no file or no value).
    function Get-SmSetting {
        param($Fixture)
        if (-not (Test-Path -LiteralPath $Fixture.Config)) { return '' }
        $parsed = Get-Content -LiteralPath $Fixture.Config -Raw | ConvertFrom-Json
        $property = $parsed.PSObject.Properties['LaunchBoxStartMinimizedAnswer']
        return $(if ($property) { [string]$property.Value } else { '' })
    }

    # One LaunchBox menu run: answers are given in the order the questions are asked; a question without an answer fails the test.
    function Invoke-SmStep {
        param($Fixture, [string[]]$Answers = @(), [switch]$Unattended)
        $script:SmAnswers = New-Object System.Collections.Generic.Queue[string]
        foreach ($answer in $Answers) { $script:SmAnswers.Enqueue($answer) }
        Invoke-TpmLaunchBoxStartMinimizedStep -LbRoot $Fixture.Root -TpRoot $Fixture.Tp -BackupRoot $Fixture.Backups -Unattended:$Unattended
    }
}

Describe 'Starting TeknoParrot minimized from LaunchBox (B644M)' {
    BeforeEach {
        $script:SmPrompts = New-Object System.Collections.Generic.List[string]
        $script:SmResults = New-Object System.Collections.Generic.List[object]
        $script:SmScreen = New-Object System.Collections.Generic.List[string]
        $script:SmBeforeUndo = $null
        $script:SmWait = $true
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Write-TpmText { $script:SmScreen.Add([string]$Text) }
        Mock Write-TpmLaunchBoxResult { $script:SmResults.Add($Result) }
        Mock Wait-TpmForProcessClose { $script:SmWait }
        Mock Read-TpmYesNo {
            $script:SmPrompts.Add($Prompt)
            if ($Prompt -like 'Undo*' -and $script:SmBeforeUndo) { & $script:SmBeforeUndo }
            if ($script:SmAnswers.Count -eq 0) { throw ('A question was asked that this test did not expect: ' + $Prompt) }
            return $script:SmAnswers.Dequeue()
        }
        $script:launchBoxStartMinimizedAnswer = ''
        $script:TpmConfigBaseline = $null
        $script:configPath = Join-Path $TestDrive ('sm-cfg-' + [guid]::NewGuid().ToString('N') + '.json')
        foreach ($name in @('zipSource', 'zipSourceSupplementary', 'gamesInstallFolder', 'retroBat', 'rsSourceDll', 'dgSourceDir', 'eggmanDatZip', 'datFilePath', 'supplementaryDatPath', 'lbRoot', 'ledBlinkyRoot', 'postgresSuperPasswordEncrypted', 'unattendedModeSaved')) { Set-Variable -Name $name -Scope Script -Value $null }
        $script:tpRoot = 'C:\TP'
        $script:includeSupplementary = $false
        $script:checkForUpdatesOnStartup = $true
        $script:gameRulesUpdate = $true
    }

    It 'a LaunchBox with no TeknoParrot entry gets one that starts TeknoParrot minimized, and the player is asked nothing' {
        # Mutation: leave --startMinimized out of Get-OrCreateLaunchBoxEmulator, or ask about a LaunchBox that has no entry yet.
        $fx = New-SmFixture
        $script:configPath = $fx.Config
        [System.IO.File]::WriteAllText($fx.Emulators, '<LaunchBox />')
        Invoke-SmStep $fx
        $script:SmPrompts.Count | Should -Be 0
        (Get-SmSetting $fx) | Should -BeExactly ''
        $written = Invoke-LaunchBoxDirectWrite -userProfilesDir $fx.Profiles -tpRoot $fx.Tp -lbRoot $fx.Root -platformNames @('TeknoParrot') -BackupRoot $fx.Backups
        $written.Outcome | Should -BeExactly 'SAVED' -Because ($written.Errors -join '; ')
        $entries = @(([xml][System.IO.File]::ReadAllText($fx.Emulators)).SelectNodes('/LaunchBox/Emulator'))
        $entries.Count | Should -Be 1
        $entries[0].CommandLine | Should -BeExactly '--profile=%romfile%.xml --startMinimized'
        $entries[0].Title | Should -BeExactly 'TeknoParrot'
        $entries[0].ApplicationPath | Should -BeExactly (Get-RelativePath $fx.Root (Join-Path $fx.Tp 'TeknoParrotUi.exe'))
        $entries[0].NoQuotes | Should -BeExactly 'true'
        $entries[0].NoSpace | Should -BeExactly 'true'
        $entries[0].FileNameWithoutExtensionAndPath | Should -BeExactly 'true'
        $guid = [guid]::Empty
        [guid]::TryParse([string]$entries[0].ID, [ref]$guid) | Should -BeTrue
        # The next menu run finds the switch there and asks nothing.
        Invoke-SmStep $fx
        $script:SmPrompts.Count | Should -Be 0
    }

    It 'Yes: backs up first, changes only the command line of that one entry, reads it back, and remembers Yes' {
        # Mutation: write without the backup or the read-back, change anything else in the file, or remember Yes before the write is saved.
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $before = [System.IO.File]::ReadAllText($fx.Emulators)
        $beforeHash = Get-SmHash $fx.Emulators
        Invoke-SmStep $fx -Answers @('Y', 'N')
        $script:SmPrompts[0] | Should -BeExactly 'Keep TeknoParrot''s window behind the game when you start it from LaunchBox? (Y/N, Enter = Y)'
        $script:SmPrompts[1] | Should -BeExactly 'Undo this now and put your old LaunchBox file back? (Y/N)'
        $written = $script:SmResults[0]
        $written.Outcome | Should -BeExactly 'SAVED'
        $written.BackupVerified | Should -BeTrue
        $written.FinalVerified | Should -BeTrue
        (Get-SmHash (Join-Path $written.BackupPath 'Data\Emulators.xml')) | Should -BeExactly $beforeHash
        $expected = $before.Replace('<CommandLine>--profile=%romfile%.xml</CommandLine>', '<CommandLine>--profile=%romfile%.xml --startMinimized</CommandLine>')
        $expected | Should -Not -BeExactly $before
        [System.IO.File]::ReadAllText($fx.Emulators) | Should -BeExactly $expected
        (Get-SmSetting $fx) | Should -BeExactly 'Yes'
        ($script:SmScreen -join "`n") | Should -Match 'To undo later, open Restore in the main menu and choose the LaunchBox backup\.'
    }

    It 'No: the file is byte for byte the same, nothing is backed up, and No is remembered' {
        # Mutation: change the file on No, or forget the answer so the question comes back.
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $beforeHash = Get-SmHash $fx.Emulators
        Invoke-SmStep $fx -Answers @('N')
        $script:SmPrompts.Count | Should -Be 1
        (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
        (Test-Path -LiteralPath $fx.Backups) | Should -BeFalse
        (Get-SmSetting $fx) | Should -BeExactly 'No'
    }

    It 'a remembered Yes or No asks nothing and leaves the file alone, even when the entry lacks the switch; unattended runs never ask' {
        # Mutation: ask again when the setting is set, or ask in an unattended run.
        foreach ($case in @(@{ Setting = 'Yes'; Unattended = $false }, @{ Setting = 'No'; Unattended = $false }, @{ Setting = ''; Unattended = $true })) {
            $fx = New-SmEntryFixture
            $script:configPath = $fx.Config
            $script:launchBoxStartMinimizedAnswer = $case.Setting
            $beforeHash = Get-SmHash $fx.Emulators
            Invoke-SmStep $fx -Unattended:$case.Unattended
            $script:SmPrompts.Count | Should -Be 0
            (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
            (Test-Path -LiteralPath $fx.Config) | Should -BeFalse
            $script:launchBoxStartMinimizedAnswer | Should -BeExactly $case.Setting
        }
    }

    It 'undo after Yes puts the old file back byte for byte and remembers No' {
        # Mutation: undo something other than the saved copy, or leave the setting at Yes.
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $beforeHash = Get-SmHash $fx.Emulators
        Invoke-SmStep $fx -Answers @('Y', 'Y')
        $script:SmResults.Count | Should -Be 2
        $script:SmResults[0].Outcome | Should -BeExactly 'SAVED'
        $script:SmResults[1].Outcome | Should -BeExactly 'SAVED'
        (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
        (Get-SmSetting $fx) | Should -BeExactly 'No'
        ($script:SmScreen -join "`n") | Should -Not -Match 'To undo later'
    }

    It 'undo is refused, with nothing changed, when LaunchBox saved the file after TeknoParrot Manager wrote it' {
        # Mutation: undo without comparing the file to what this write made -> LaunchBox's newer save is thrown away.
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $script:SmFx = $fx
        $script:SmBeforeUndo = { [System.IO.File]::AppendAllText($script:SmFx.Emulators, "`r`n") }
        Invoke-SmStep $fx -Answers @('Y', 'Y')
        $newerHash = Get-SmHash $fx.Emulators
        $script:SmResults[1].Outcome | Should -BeExactly 'FAILED'
        (Get-SmHash $fx.Emulators) | Should -BeExactly $newerHash
        [System.IO.File]::ReadAllText($fx.Emulators) | Should -Match '--startMinimized</CommandLine>'
        (Get-SmSetting $fx) | Should -BeExactly 'Yes'
    }

    It 'an entry that already has --startMinimized (any capitals) is not asked about, not changed, and nothing is remembered' {
        # Mutation: ask about, or rewrite, an entry that already has the switch.
        $fx = New-SmEntryFixture -CommandLine '--profile=%romfile%.xml --STARTMINIMIZED'
        $script:configPath = $fx.Config
        $beforeHash = Get-SmHash $fx.Emulators
        Invoke-SmStep $fx
        $script:SmPrompts.Count | Should -Be 0
        (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
        (Get-SmSetting $fx) | Should -BeExactly ''
    }

    It 'an entry TeknoParrot Manager would refuse (points at another program, or two entries) is not asked about and not changed' {
        # Mutation: ask about, or edit, an entry the add step would refuse.
        $fx = New-SmFixture
        $elsewhere = New-SmEntry -TpRoot $fx.Tp -LbRoot $fx.Root -ApplicationPath '..\Other\Other.exe'
        $twoEntries = (New-SmEntry -TpRoot $fx.Tp -LbRoot $fx.Root) + (New-SmEntry -TpRoot $fx.Tp -LbRoot $fx.Root -Id '11111111-2222-3333-4444-555555555555')
        foreach ($xml in @($elsewhere, $twoEntries)) {
            $case = New-SmFixture -Emulators $xml
            $script:configPath = $case.Config
            $beforeHash = Get-SmHash $case.Emulators
            Invoke-SmStep $case
            $script:SmPrompts.Count | Should -Be 0
            (Get-SmHash $case.Emulators) | Should -BeExactly $beforeHash
            (Get-SmSetting $case) | Should -BeExactly ''
        }
    }

    It 'a failed write leaves the file unchanged and remembers nothing, so the question comes back' {
        # Mutation: remember Yes before the transaction reports SAVED.
        Mock Test-LaunchBoxRunning { $true }
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $beforeHash = Get-SmHash $fx.Emulators
        Invoke-SmStep $fx -Answers @('Y')
        $script:SmPrompts.Count | Should -Be 1
        $script:SmResults[0].Outcome | Should -BeExactly 'FAILED'
        (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
        (Get-SmSetting $fx) | Should -BeExactly ''
        $script:launchBoxStartMinimizedAnswer | Should -BeExactly ''
    }

    It 'LaunchBox still open when the player gives up waiting: nothing changes and nothing is remembered' {
        # Mutation: write anyway, or remember the answer, when LaunchBox was not closed.
        $script:SmWait = $false
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $beforeHash = Get-SmHash $fx.Emulators
        Invoke-SmStep $fx -Answers @('Y')
        (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
        (Get-SmSetting $fx) | Should -BeExactly ''
        $script:SmResults.Count | Should -Be 0
    }

    It 'a file with a byte-order mark, LF line breaks and tabs changes only the command line too' {
        # Mutation: re-save the file as XML (the byte-order mark, line breaks or tabs would change) instead of editing the one line.
        $probe = New-SmFixture
        $entry = (New-SmEntry -TpRoot $probe.Tp -LbRoot $probe.Root).Replace("`r`n", "`n").Replace('  <', "`t<")
        $fx = New-SmFixture -Emulators $entry
        $text = ([System.IO.File]::ReadAllText($fx.Emulators)).Replace("`r`n", "`n")
        [System.IO.File]::WriteAllBytes($fx.Emulators, ([byte[]](239, 187, 191) + [System.Text.Encoding]::UTF8.GetBytes($text)))
        $script:configPath = $fx.Config
        $beforeBytes = [System.IO.File]::ReadAllBytes($fx.Emulators)
        Invoke-SmStep $fx -Answers @('Y', 'N')
        $afterBytes = [System.IO.File]::ReadAllBytes($fx.Emulators)
        $expected = [byte[]](239, 187, 191) + [System.Text.Encoding]::UTF8.GetBytes($text.Replace('<CommandLine>--profile=%romfile%.xml</CommandLine>', '<CommandLine>--profile=%romfile%.xml --startMinimized</CommandLine>'))
        $afterBytes.Length | Should -Be ($beforeBytes.Length + ' --startMinimized'.Length)
        [System.BitConverter]::ToString($afterBytes) | Should -BeExactly ([System.BitConverter]::ToString([byte[]]$expected))
    }

    It 'the saved answer is read back at start-up: Yes and No are kept, anything else means not answered yet' {
        # Mutation: forget to read LaunchBoxStartMinimizedAnswer at start-up -> the question comes back every run.
        $block = @($script:SmAst.FindAll({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Clauses[0].Item1.Extent.Text -ceq 'Test-Path -LiteralPath $configPath' -and $args[0].Extent.Text -like '*earlyCfg*' }, $true))
        $block.Count | Should -Be 1
        $startupRead = [scriptblock]::Create($block[0].Extent.Text)
        foreach ($case in @(@{ Json = '{"LaunchBoxStartMinimizedAnswer":"Yes"}'; Want = 'Yes' }, @{ Json = '{"LaunchBoxStartMinimizedAnswer":"No"}'; Want = 'No' }, @{ Json = '{"LaunchBoxStartMinimizedAnswer":"Maybe"}'; Want = '' }, @{ Json = '{"TeknoParrotRoot":"C:\\TP"}'; Want = '' })) {
            $configPath = Join-Path $TestDrive ('sm-start-' + [guid]::NewGuid().ToString('N') + '.json')
            [System.IO.File]::WriteAllText($configPath, $case.Json)
            $launchBoxStartMinimizedAnswer = ''
            $checkForUpdatesOnStartup = $true
            $gameRulesUpdate = $true
            . $startupRead
            $launchBoxStartMinimizedAnswer | Should -BeExactly $case.Want
        }
    }

    It 'with no TeknoParrot folder known, nothing is asked, the file is untouched and the add step goes on' {
        # Mutation: let a missing TeknoParrot folder stop the LaunchBox add step with an error, or ask about an entry that cannot be checked.
        $fx = New-SmEntryFixture
        $script:configPath = $fx.Config
        $beforeHash = Get-SmHash $fx.Emulators
        { Invoke-TpmLaunchBoxStartMinimizedStep -LbRoot $fx.Root -BackupRoot $fx.Backups } | Should -Not -Throw
        $script:SmPrompts.Count | Should -Be 0
        (Get-SmHash $fx.Emulators) | Should -BeExactly $beforeHash
        (Get-SmSetting $fx) | Should -BeExactly ''
    }
}
