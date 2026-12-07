#Requires -Module Pester

# Controller screens and cabinet sheets (sweep fix 31).
# What a user sees: printing cabinet sheets with no games gives a message, a game on another input type is told how to use
# learned keys, a game whose Test or Service could not be set says so on the main screen, Enter at the save question says
# nothing was saved, and a game search that finds nothing asks again.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Fix 31C tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:F31File = Join-Path $TestDrive 'tpm-f31-functions.ps1'
    [System.IO.File]::WriteAllText($script:F31File, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:F31File
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    # A game with a keyboard Start key. Test holds a DirectInput button, Service holds nothing.
    function script:New-F31Game {
        param([string]$Dir, [string]$GameDir, [string]$Name, [string]$Api)
        $options = '<string>RawInput</string><string>DirectInput</string>'
        $head = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>{0}</FieldValue><FieldOptions>' + $options + '</FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{1}</JoystickButtons></GameProfile>'
        $template = '<JoystickButtons><ButtonName>Test</ButtonName><InputMapping>Test</InputMapping><AnalogType>None</AnalogType></JoystickButtons><JoystickButtons><ButtonName>Service</ButtonName><InputMapping>Service1</InputMapping><AnalogType>None</AnalogType></JoystickButtons><JoystickButtons><ButtonName>Start</ButtonName><InputMapping>P1ButtonStart</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'
        $saved = '<JoystickButtons><ButtonName>Test</ButtonName><DirectInputButton><Button>3</Button></DirectInputButton><InputMapping>Test</InputMapping><AnalogType>None</AnalogType></JoystickButtons><JoystickButtons><ButtonName>Service</ButtonName><InputMapping>Service1</InputMapping><AnalogType>None</AnalogType></JoystickButtons><JoystickButtons><ButtonName>Start</ButtonName><RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><MouseButton>None</MouseButton><KeyboardKey>D1</KeyboardKey></RawInputButton><InputMapping>P1ButtonStart</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'
        [IO.File]::WriteAllText((Join-Path $GameDir ($Name + '.xml')), ($head -f 'DirectInput', $template), (New-Object System.Text.UTF8Encoding $false))
        $path = Join-Path $Dir ($Name + '.xml')
        [IO.File]::WriteAllText($path, ($head -f $Api, $saved), (New-Object System.Text.UTF8Encoding $false))
        return $path
    }
}

Describe 'Controller screens and cabinet sheets' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][IO.Directory]::CreateDirectory($script:Dir)
        [void][IO.Directory]::CreateDirectory($script:Game)
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Log {}
    }

    It 'builds the cabinet sheet page with no games and says there are no game sheets' {
        $cabinet = Read-TpmCabinetState -StateRoot $script:Root
        $guide = Get-TpmCabinetGamesGuide -Cabinet $cabinet -Games @()
        @($guide.Sections).Count | Should -Be 0
        (@($guide.Lines) -join ' ') | Should -Match 'no registered games yet'
    }

    It 'does not tell a DirectInput game to switch its Input API, and leaves the joystick button Test holds alone' {
        $path = New-F31Game $script:Dir $script:Game 'GameDi' 'DirectInput'
        $before = [IO.File]::ReadAllBytes($path)
        $r = Invoke-TpmBaselineApply -UserProfilesDir $script:Dir -ProfilePath $path -GameProfilesDir $script:Game -StateRoot $script:Root -Layout @() -LearnedPolicy Fill -LearnedKeys @{ 'Test|None' = 'F12' }
        $r.Reason | Should -Not -Match 'Input API'
        (@($r.Slots | Where-Object Label -eq 'Test')[0]).Outcome | Should -BeIn @('Kept', 'Unknown')
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly ([Convert]::ToBase64String($before))
    }

    It 'says on the main screen that Test was not set, and says nothing was saved when the player answers N' {
        $path = New-F31Game $script:Dir $script:Game 'GameRaw' 'RawInput'
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $path }
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Read-TpmChoice { '2' }
        Mock Read-HostSafe { $Default }
        Mock Read-TpmYesNo { 'N' }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:said -join "`n") | Should -Match 'Your keys were not saved\. No game was changed\.'
        $script:said.Clear()
        Mock Read-TpmYesNo { 'Y' } -ParameterFilter { $Prompt -like '*cabinet keys*' }
        Mock Read-TpmYesNo { 'N' } -ParameterFilter { $Prompt -like '*game changes*' }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:said -join "`n") | Should -Match 'Not set: Test\. Open Details to see why\.'
    }

    It 'asks again for the game name when nothing matched, and goes back on Enter' {
        $script:typed = New-Object System.Collections.Generic.Queue[string]
        $script:typed.Enqueue('zzzz'); $script:typed.Enqueue('')
        Mock Read-HostSafe { $script:typed.Dequeue() }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { @() }
        Read-TpmControlsGamePick -UserProfilesDir $script:Dir | Should -BeNullOrEmpty
        Should -Invoke Read-HostSafe -Times 2 -Exactly
        ($script:said -join ' ') | Should -Match 'No game matched that'
    }

    It 'tells the player what to do next after learned keys are saved' {
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmControlConfigFiles { @() }
        Mock Read-TpmChoice { if ($Prompt -match 'players') { '1' } elseif ($Prompt -match 'action buttons') { '1' } else { $Default } }
        Mock Read-TpmYesNo { 'Y' }
        $script:n = 0
        Mock Read-TpmLearnKey { $script:n++; 'F' + (($script:n % 24) + 1) }
        Invoke-TpmButtonLearning -StateRoot $script:Root
        ($script:said -join ' ') | Should -Match 'No game uses these keys yet'
    }

    It 'does not ask for the cabinet keys again on the first game preview after the buttons were learned' {
        # Mutation: learning does not store that the shared keys are confirmed -> the preview asks for the same six keys the player just pressed.
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmControlConfigFiles { @() }
        Mock Read-TpmChoice { if ($Prompt -match 'players') { '2' } elseif ($Prompt -match 'action buttons') { '1' } else { $Default } }
        Mock Read-TpmYesNo { if ($Prompt -match 'standard keys') { 'N' } else { 'Y' } }
        $script:n = 0
        Mock Read-TpmLearnKey { $script:n++; [string][char](64 + $script:n) }
        Invoke-TpmButtonLearning -StateRoot $script:Root
        $script:said.Clear()
        Mock Read-HostSafe { $Default }
        $shared = Read-TpmSharedCabinetKeys -Cabinet (Read-TpmCabinetState -StateRoot $script:Root)
        $shared.Changed | Should -BeFalse
        ($script:said -join "`n") | Should -Not -Match 'Your cabinet keys'
        Should -Invoke Read-HostSafe -Times 0 -Exactly
    }
}
