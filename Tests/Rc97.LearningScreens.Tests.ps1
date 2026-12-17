#Requires -Module Pester

# RC9.7 B4: the controller learning screens (#633, #635, #583, #508, #517 and the file-reading rules).
# What a user sees or loses: the "use your learned keys" screen says what each option changes and keeps, a used key never traps
# the learning loop, a one-player cabinet is not asked for keys it does not have, the trackball shows the device the player picked,
# and every screen says the right next step. Fixtures only: no TeknoParrot or LaunchBox install and no real game folder.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Learning screen tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:LsFile = Join-Path $TestDrive 'tpm-ls-functions.ps1'
    [System.IO.File]::WriteAllText($script:LsFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:LsFile
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    # A RawInput game whose Test, Service and Start controls are all empty, so saved keys can fill them.
    function script:New-LsGame {
        param([string]$Dir, [string]$GameDir, [string]$Name)
        $head = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>RawInput</FieldValue><FieldOptions><string>RawInput</string><string>DirectInput</string></FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{0}</JoystickButtons></GameProfile>'
        $buttons = '<JoystickButtons><ButtonName>Test</ButtonName><InputMapping>Test</InputMapping><AnalogType>None</AnalogType></JoystickButtons><JoystickButtons><ButtonName>Service</ButtonName><InputMapping>Service1</InputMapping><AnalogType>None</AnalogType></JoystickButtons><JoystickButtons><ButtonName>Start</ButtonName><InputMapping>P1ButtonStart</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'
        [IO.File]::WriteAllText((Join-Path $GameDir ($Name + '.xml')), ($head -f $buttons), (New-Object System.Text.UTF8Encoding $false))
        # The player's copy has a keyboard key on Start, so TPM knows which keyboard the game uses and can fill the empty controls.
        $saved = $buttons.Replace('<ButtonName>Start</ButtonName>', '<ButtonName>Start</ButtonName><RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><MouseButton>None</MouseButton><KeyboardKey>D1</KeyboardKey></RawInputButton>')
        $path = Join-Path $Dir ($Name + '.xml')
        [IO.File]::WriteAllText($path, ($head -f $saved), (New-Object System.Text.UTF8Encoding $false))
        return $path
    }

    # Saves a cabinet file with the given keys (control id -> key name) and player count.
    function script:Save-LsCabinet {
        param([string]$Root, [hashtable]$Keys, [int]$Players = 2, [bool]$Confirmed = $false)
        $stateRoot = Join-Path $Root 'Controls'
        $cabinet = Read-TpmCabinetState -StateRoot $stateRoot
        $map = @{}
        foreach ($id in $Keys.Keys) { $map[$id] = @{ Key = $Keys[$id]; Source = 'PressedByPlayer' } }
        Set-TpmCabinetKeys -State $cabinet -Keys $map -Players $Players -ButtonsPerPlayer 2
        $cabinet.SharedKeysConfirmed = $Confirmed
        Save-TpmCabinetState -State $cabinet -StateRoot $stateRoot
    }

    function script:Get-LsHash { param([string]$Path) return [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) }
}

Describe 'Use your learned keys in your games (#633)' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][IO.Directory]::CreateDirectory($script:Dir)
        [void][IO.Directory]::CreateDirectory($script:Game)
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Log {}
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        $script:game1 = New-LsGame $script:Dir $script:Game 'GameOne'
        Save-LsCabinet -Root $script:Root -Keys @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1'; Coin2 = '6'; P2ButtonStart = '2' } -Confirmed $true
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $script:game1 }
    }

    It 'says what each option changes and keeps, and that no game changes on Enter' {
        # Mutation: put the old bare option list back -> the Changes and Keeps lines are missing.
        Mock Read-TpmChoice { '1' }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        $text = $script:said -join "`n"
        $text | Should -Match 'Use your learned keys in your games\?'
        $text | Should -Match 'You see every change before anything is saved\. TeknoParrot Manager makes a backup first\.'
        $text | Should -Match '1 = Do not change any game \(Enter\)'
        @($script:said | Where-Object { $_ -like 'Changes:*' }).Count | Should -Be 3
        @($script:said | Where-Object { $_ -like 'Keeps:*' }).Count | Should -Be 2
        $text | Should -Match 'Keeps: every control that is already set, including joystick and gamepad buttons\.'
        $text | Should -Match 'Keeps: joystick, gamepad, mouse and trackball buttons\.'
        $text | Should -Match 'D = Details: which games can be changed, and why some are left alone\.'
        $text | Should -Match 'No game was changed\. Your learned keys stay saved in TeknoParrot Manager\. To use them later, choose 1 in the Controls menu\.'
    }

    It 'option 4 changes no game file, and D shows the details without changing anything' {
        $before = Get-LsHash $script:game1
        $script:answers = New-Object System.Collections.Generic.Queue[string]
        foreach ($a in @('D', '4')) { $script:answers.Enqueue($a) }
        Mock Read-TpmChoice { $script:answers.Dequeue() }
        Mock Read-HostSafe { $Default }
        Mock Read-TpmYesNo { 'Y' }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        $text = $script:said -join "`n"
        $text | Should -Match '1 game could get your keys in empty controls\. 0 games left alone\.'
        $text | Should -Match 'Your cabinet keys are confirmed\. They will not be asked again\.'
        Get-LsHash $script:game1 | Should -BeExactly $before
    }

    It 'prints how many games would change and how many are left alone before asking' {
        Mock Read-TpmChoice { '2' }
        Mock Read-HostSafe { $Default }
        Mock Read-TpmYesNo { 'N' }
        $before = Get-LsHash $script:game1
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:said -join "`n") | Should -Match '1 game would change\. 0 games are left alone \(D = Details\)\.'
        Get-LsHash $script:game1 | Should -BeExactly $before
    }
}

Describe 'A used key never traps the learning loop (#635)' {
    BeforeEach {
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Host {}
        Mock Write-Log {}
        $script:presses = New-Object System.Collections.Generic.Queue[string]
        $script:ways = New-Object System.Collections.Generic.Queue[string]
        Mock Read-TpmChoice { $script:ways.Dequeue() }
        function script:Get-LsControls { param([string[]]$Ids) return @(Get-TpmCabinetControlList -Players 1 -Buttons 2 | Where-Object { $Ids -contains [string]$_.Control }) }
    }

    It 'the tester case: Escape is already on Pause, Menu is answered yes, Escape is pressed, S skips Menu and the run ends' {
        # Mutation: put the endless re-ask back -> the press queue runs dry and the test fails instead of hanging.
        Mock Read-TpmYesNo { 'Y' }
        $script:presses.Enqueue('Escape')
        $script:ways.Enqueue('S')
        $result = Invoke-TpmLearnKeys -Controls (Get-LsControls 'Menu') -ReadKey { $script:presses.Dequeue() } -Known @{ Pause = 'Escape' }
        Should -Invoke Read-TpmChoice -Times 1 -Exactly
        $result.Skipped | Should -Contain 'the Menu or admin button'
        $result.Keys.Count | Should -Be 0
        $result.Stopped | Should -BeFalse
        $text = $script:said -join "`n"
        $text | Should -Match 'That key \(Escape\) is already used for the Pause button\.'
        $text | Should -Match 'T = try another button, S = skip this one, Q = stop learning \(keys learned so far are kept\)'
        $text | Should -Match 'Your cabinet has this button\. Press it now\.'
    }

    It 'T asks again and the next free key is learned; Q stops and keeps the keys learned before' {
        $script:presses.Enqueue('5'); $script:presses.Enqueue('5'); $script:presses.Enqueue('1')
        $script:ways.Enqueue('T')
        $result = Invoke-TpmLearnKeys -Controls (Get-LsControls @('Coin1', 'P1ButtonStart')) -ReadKey { $script:presses.Dequeue() }
        $result.Keys['Coin1'] | Should -Be '5'
        $result.Keys['P1ButtonStart'] | Should -Be '1'
        $script:presses.Enqueue('5'); $script:presses.Enqueue('5')
        $script:ways.Enqueue('Q')
        $stopped = Invoke-TpmLearnKeys -Controls (Get-LsControls @('Coin1', 'P1ButtonStart', 'P1Button1')) -ReadKey { $script:presses.Dequeue() }
        $stopped.Stopped | Should -BeTrue
        $stopped.Keys['Coin1'] | Should -Be '5'
        $stopped.Keys.Contains('P1ButtonStart') | Should -BeFalse
        $stopped.Keys.Contains('P1Button1') | Should -BeFalse
    }

    It 'nothing pressed offers T, S or Q instead of a Stop learning question, and S skips the control' {
        Mock Read-TpmYesNo { throw 'The old Stop learning question was asked.' }
        $script:presses.Enqueue('')
        $script:ways.Enqueue('S')
        $result = Invoke-TpmLearnKeys -Controls (Get-LsControls 'Coin1') -ReadKey { $script:presses.Dequeue() }
        $result.Skipped | Should -Contain 'Player 1 Coin'
        ($script:said -join "`n") | Should -Match 'Nothing was pressed in 30 seconds\.'
        ($script:said -join "`n") | Should -Match 'Esc = skip this one'
    }

    It 'the card button: yes then a free key is learned; no skips it; a key another control uses is never saved as the card' {
        $controls = Get-LsControls @('P1Button1', 'Card')
        Mock Read-TpmYesNo { 'Y' }
        $script:presses.Enqueue('Z'); $script:presses.Enqueue('C')
        $yes = Invoke-TpmLearnKeys -Controls $controls -ReadKey { $script:presses.Dequeue() }
        $yes.Keys['Card'] | Should -Be 'C'
        ($script:said -join "`n") | Should -Match 'Some games use a card, like Pokken Tournament\.'
        ($script:said -join "`n") | Should -Match 'Press the button you want for the card'
        ($script:said -join "`n") | Should -Match 'It must be a button no other control uses\.'
        Mock Read-TpmYesNo { 'N' }
        $script:presses.Enqueue('Z')
        $no = Invoke-TpmLearnKeys -Controls $controls -ReadKey { $script:presses.Dequeue() }
        $no.Keys.Contains('Card') | Should -BeFalse
        $no.Skipped | Should -Contain 'the card button'
        Mock Read-TpmYesNo { 'Y' }
        $script:presses.Enqueue('Z'); $script:presses.Enqueue('Z')
        $script:ways.Enqueue('S')
        $dup = Invoke-TpmLearnKeys -Controls $controls -ReadKey { $script:presses.Dequeue() }
        $dup.Keys.Contains('Card') | Should -BeFalse
        $dup.Keys['P1Button1'] | Should -Be 'Z'
        $dup.Skipped | Should -Contain 'the card button'
        ($script:said -join "`n") | Should -Match 'That key \(Z\) is already used for Player 1 button 1\.'
    }
}

Describe 'A one-player cabinet is not asked for keys it does not have (#583)' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][IO.Directory]::CreateDirectory($script:Dir)
        [void][IO.Directory]::CreateDirectory($script:Game)
        $script:said = New-Object System.Collections.Generic.List[string]
        $script:asked = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Log {}
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        $script:game1 = New-LsGame $script:Dir $script:Game 'GameOne'
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $script:game1 }
        Mock Read-TpmChoice { '2' }
        Mock Read-HostSafe { [void]$script:asked.Add([string]$Prompt); $Default }
        Mock Read-TpmYesNo { [void]$script:asked.Add([string]$Prompt); 'N' }
    }

    It 'a saved and confirmed one-player cabinet is ready, and a two-player one needs Coin 2 and Start 2 too' {
        # Mutation: check all six keys for every cabinet -> the one-player cabinet is never ready.
        Save-LsCabinet -Root $script:Root -Keys @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1' } -Players 1 -Confirmed $true
        Test-TpmSharedCabinetKeysReady -State (Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')) | Should -BeTrue
        Save-LsCabinet -Root $script:Root -Keys @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1' } -Players 2 -Confirmed $true
        Test-TpmSharedCabinetKeysReady -State (Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')) | Should -BeFalse
    }

    It 'the game preview does not ask for cabinet keys, and never for Coin 2, when a one-player cabinet is saved and confirmed' {
        Save-LsCabinet -Root $script:Root -Keys @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1' } -Players 1 -Confirmed $true
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:said -join "`n") | Should -Not -Match 'Your cabinet keys'
        ($script:asked -join "`n") | Should -Not -Match 'Coin 2|Start 2|Test \[|cabinet keys'
    }

    It 'asks the four one-player keys once, and when none changed it confirms them without a Yes or No question' {
        Save-LsCabinet -Root $script:Root -Keys @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1' } -Players 1
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        (@($script:asked | Where-Object { $_ -match '^\s+(Test|Service|Coin \d|Start \d) \[' }) -join '|') | Should -Match '^\s+Test \[F12\]\|\s+Service \[F1\]\|\s+Coin 1 \[5\]\|\s+Start 1 \[1\]$'
        ($script:asked -join "`n") | Should -Not -Match 'Save your cabinet keys'
        ($script:said -join "`n") | Should -Match 'Your cabinet keys are confirmed\. They will not be asked again\.'
        (Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')).SharedKeysConfirmed | Should -BeTrue
        # The next time nothing is asked at all.
        $script:asked.Clear()
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:asked -join "`n") | Should -Not -Match 'Test \['
    }

    It 'a changed key still asks Save your cabinet keys, and Enter keeps the old keys' {
        Save-LsCabinet -Root $script:Root -Keys @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1' } -Players 1
        Mock Read-HostSafe { if ($Prompt -match 'Test \[') { 'F11' } else { $Default } }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:asked -join "`n") | Should -Match 'Save your cabinet keys'
        ($script:said -join "`n") | Should -Match 'Your keys were not saved\. No game was changed\.'
        $after = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        Get-TpmCabinetKey -State $after -Control 'Test' | Should -Be 'F12'
        $after.SharedKeysConfirmed | Should -BeFalse
    }
}

Describe 'Learned arcade controls screen and trackball (#508)' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($script:Root)
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Host {}
        Mock Write-Log {}
        $script:padPath = '\\?\HID#VID_1234&PID_5678#7&abc&0&0000#{378de44c-56ef-11d1-bc8c-00a0c91405dd}'
        $script:otherPath = '\\?\HID#VID_AAAA&PID_BBBB#8&1&0&0000#{378de44c-56ef-11d1-bc8c-00a0c91405dd}'
    }

    It 'shows the trackball the player picked, not every mouse, and says so when no device was chosen' {
        # Mutation: show the old joined device text -> "(device: ...)" holds every pointing device instead of the picked one.
        $stateRoot = Join-Path $script:Root 'Controls'
        $cabinet = Read-TpmCabinetState -StateRoot $stateRoot
        Set-TpmCabinetTrackball -State $cabinet -Axis 'X' -DeviceName 'Example Trackball'
        Set-TpmCabinetTrackball -State $cabinet -Axis 'Y'
        $text = (Get-TpmLearnedControlLines -Cabinet $cabinet) -join "`n"
        $text | Should -Match 'Left and right \(X\): pointer movement \(device: Example Trackball\)'
        $text | Should -Match 'Up and down \(Y\): pointer movement \(device not chosen\)'
    }

    It 'marks a key that came from the player''s files, and a card button that was never set' {
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        Set-TpmCabinetKeys -State $cabinet -Keys @{ Coin1 = @{ Key = '5'; Source = 'LedBlinkyControls' }; P1ButtonStart = @{ Key = '1'; Source = 'PressedByPlayer' } }
        $text = (Get-TpmLearnedControlLines -Cabinet $cabinet) -join "`n"
        $text | Should -Match 'Coin: keyboard key 5 \(from your files\)'
        $text | Should -Match 'Start: keyboard key 1\r?\n'
        $text | Should -Match 'Card button: not set'
    }

    It 'L on the learned screen reaches the trackball game step when the games folder is given, and not when it is not' {
        # Mutation: do not pass -UserProfilesDir from the screen -> the game step never runs from here (#508 b).
        $answers = New-Object System.Collections.Generic.Queue[string]
        foreach ($a in @('L', 'B', 'L', 'B')) { $answers.Enqueue($a) }
        Mock Read-TpmChoice { $answers.Dequeue() }
        Mock Invoke-TpmButtonLearning {}
        Mock Read-TpmYesNo { 'Y' }
        Mock Invoke-TpmLearnTrackballAxes { [pscustomobject]@{ Learned = @('X', 'Y'); Stopped = $false } }
        Mock Read-TpmTrackballDevice { [pscustomobject]@{ Path = $script:padPath; Name = 'Example Trackball' } }
        Mock Get-TpmGameTrackballPaths { @() }
        Mock Invoke-TpmTrackballGameStep {}
        $baseline = New-TpmBaseline -Preset 'LearnedArcade'
        [void](Invoke-TpmLearnedArcadeScreen -StateDir $script:Root -Baseline $baseline -UserProfilesDir (Join-Path $script:Root 'UserProfiles'))
        Should -Invoke Invoke-TpmTrackballGameStep -Times 1 -Exactly
        [void](Invoke-TpmLearnedArcadeScreen -StateDir $script:Root -Baseline $baseline)
        Should -Invoke Invoke-TpmTrackballGameStep -Times 1 -Exactly
        $saved = Get-TpmCabinetTrackball -State (Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')) -Axis 'X'
        $saved.DeviceName | Should -Be 'Example Trackball'
        $saved.Device | Should -Be ''
    }

    It 'puts the trackball the player''s games already use first and says so; with no match it asks as before' {
        $devices = { @([pscustomobject]@{ Path = $script:padPath; Name = 'Plain Mouse' }, [pscustomobject]@{ Path = $script:otherPath; Name = 'Example Trackball' }) }
        $script:rows = $null
        Mock Read-TpmNumberedListChoice { $script:rows = @($Rows); 0 }
        $picked = Read-TpmTrackballDevice -GetDevices $devices -PreferredPaths @($script:otherPath)
        $picked.Name | Should -Be 'Example Trackball'
        $script:rows[0] | Should -Be 'Example Trackball'
        ($script:said -join "`n") | Should -Match 'Your TeknoParrot game settings already use this trackball: Example Trackball\.'
        $script:said.Clear()
        $picked = Read-TpmTrackballDevice -GetDevices $devices -PreferredPaths @()
        $script:rows[0] | Should -Be 'Plain Mouse'
        ($script:said -join "`n") | Should -Not -Match 'already use this trackball'
    }

    It 'reads the trackball device from the games that already hold one, and only a Raw Input mouse' {
        $mouse = [xml]('<GameProfile><JoystickButtons><JoystickButtons><ButtonName>TrackBall</ButtonName><RawInputButton><DevicePath>' + [Security.SecurityElement]::Escape($script:otherPath) + '</DevicePath><DeviceType>Mouse</DeviceType><MouseButton>None</MouseButton><KeyboardKey>None</KeyboardKey></RawInputButton><InputMapping>P1Trackball</InputMapping></JoystickButtons></JoystickButtons></GameProfile>')
        $keyboard = [xml]'<GameProfile><JoystickButtons><JoystickButtons><ButtonName>TrackBall</ButtonName><RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><MouseButton>None</MouseButton><KeyboardKey>D1</KeyboardKey></RawInputButton><InputMapping>P1Trackball</InputMapping></JoystickButtons></JoystickButtons></GameProfile>'
        $none = [xml]'<GameProfile><JoystickButtons><JoystickButtons><ButtonName>Start</ButtonName><InputMapping>P1ButtonStart</InputMapping></JoystickButtons></JoystickButtons></GameProfile>'
        Mock Get-TpmControlsAllGames { [pscustomobject]@{ Games = @([pscustomobject]@{ Code = 'a'; Doc = $mouse }, [pscustomobject]@{ Code = 'b'; Doc = $keyboard }, [pscustomobject]@{ Code = 'c'; Doc = $none }, [pscustomobject]@{ Code = 'd'; Doc = $mouse }) } }
        @(Get-TpmGameTrackballPaths -UserProfilesDir $script:Root) | Should -Be @($script:otherPath)
    }
}

Describe 'Every learning screen says the right next step (#517, #633)' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($script:Root)
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmControlConfigFiles { @() }
        Mock Get-TpmControllerEvidence { $null }
        Mock Get-TpmControllerSalt { '' }
        Mock Read-TpmChoice { if ($Prompt -match 'players') { '1' } elseif ($Prompt -match 'action buttons') { '1' } else { $Default } }
        Mock Read-TpmYesNo { if ($Prompt -match 'standard keys') { 'N' } else { 'Y' } }
        $script:n = 0
        Mock Read-TpmLearnKey { $script:n++; 'F' + (($script:n % 24) + 1) }
    }

    It 'prints the next step the caller gave instead of the Controls 2 sentence, and the old sentence when none was given' {
        # Mutation: always print the old sentence -> AutoSync tells the player to go back to Controls 2 although the preview follows.
        $next = 'Next: press K to keep this layout. TeknoParrot Manager then shows which games can use your keys. No game changes until you say yes.'
        Invoke-TpmButtonLearning -StateRoot $script:Root -NextStep $next
        $text = $script:said -join "`n"
        $text | Should -Match 'Saved\. TeknoParrot Manager will not ask you to press these again\.'
        $text | Should -Match ([regex]::Escape($next))
        $text | Should -Not -Match 'choose Controls 2'
        $script:said.Clear()
        $script:n = 0
        Invoke-TpmButtonLearning -StateRoot (Join-Path $script:Root 'second')
        ($script:said -join "`n") | Should -Match 'No game uses these keys yet\. To use them: choose Controls 2, pick My learned arcade controls, then choose Controls 1\.'
    }

    It 'the learned screen hands its next step to the learning, and Controls 1 and AutoSync give the preview wording' {
        $answers = New-Object System.Collections.Generic.Queue[string]
        foreach ($a in @('L', 'B')) { $answers.Enqueue($a) }
        Mock Read-TpmChoice { $answers.Dequeue() }
        Mock Invoke-TpmButtonLearning {}
        Mock Invoke-TpmTrackballLearning {}
        [void](Invoke-TpmLearnedArcadeScreen -StateDir $script:Root -Baseline (New-TpmBaseline -Preset 'LearnedArcade') -NextStep 'Next: test words')
        Should -Invoke Invoke-TpmButtonLearning -Times 1 -Exactly -ParameterFilter { $NextStep -ceq 'Next: test words' }
        Save-TpmBaseline -StateDir $script:Root -Baseline (New-TpmBaseline -Preset 'LearnedArcade')
        Mock Invoke-TpmLearnedArcadeScreen { $false }
        Invoke-TpmBaselineScreen -UserProfilesDir (Join-Path $script:Root 'UserProfiles') -GameProfilesDir (Join-Path $script:Root 'GameProfiles') -StateDir $script:Root
        Should -Invoke Invoke-TpmLearnedArcadeScreen -Times 1 -Exactly -ParameterFilter { $NextStep -ceq 'Next: press K to keep this layout. TeknoParrot Manager then shows which games can use your keys. No game changes until you say yes.' -and $UserProfilesDir -like '*UserProfiles' }
    }
}

Describe 'Reading the keys the player already set (ruling 1a)' {
    BeforeAll {
        $script:KbdGuid = '6f1d2b61-d5a0-11cf-bfc7-444553540000'
        function script:New-LsNode {
            param([string]$Name, [string]$Mapping, [string]$Binding = '')
            return ('<JoystickButtons><ButtonName>{0}</ButtonName>{2}<InputMapping>{1}</InputMapping><AnalogType>None</AnalogType></JoystickButtons>' -f $Name, $Mapping, $Binding)
        }
        function script:New-LsRaw { param([string]$Key, [string]$Type = 'Keyboard') return ('<RawInputButton><DevicePath>kbd</DevicePath><DeviceType>{1}</DeviceType><MouseButton>None</MouseButton><KeyboardKey>{0}</KeyboardKey></RawInputButton>' -f $Key, $Type) }
        function script:New-LsDi { param([int]$Button, [string]$Guid = $script:KbdGuid) return ('<DirectInputButton><Button>{0}</Button><JoystickGuid>{1}</JoystickGuid></DirectInputButton>' -f $Button, $Guid) }
        function script:New-LsProfile {
            param([string]$Dir, [string]$Name, [string]$Api, [string[]]$Nodes)
            $head = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>{0}</FieldValue><FieldOptions><string>RawInput</string><string>DirectInput</string></FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{1}</JoystickButtons></GameProfile>'
            [IO.File]::WriteAllText((Join-Path $Dir ($Name + '.xml')), ($head -f $Api, ($Nodes -join '')), (New-Object System.Text.UTF8Encoding $false))
        }
    }
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        [void][IO.Directory]::CreateDirectory($script:Dir)
        $script:said = New-Object System.Collections.Generic.List[string]
        $script:prompts = New-Object System.Collections.Generic.List[string]
        $script:asked = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Host {}
        $script:logged = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:logged.Add([string]$msg) }
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmControlConfigFiles { @() }
        Mock Get-TpmStandardArcadeKeys { [ordered]@{} }
        Mock Get-TpmControllerEvidence { $null }
        Mock Get-TpmControllerSalt { '' }
        Mock Invoke-TpmLearnKeys { foreach ($c in @($Controls)) { [void]$script:asked.Add([string]$c.Control) }; [pscustomobject]@{ Keys = @{}; Skipped = @() } }
        # Three games: one RawInput Test = F2, two DirectInput Test = Button 53 (the key 5). A joystick button on Coin and a mouse binding are not keys.
        New-LsProfile $script:Dir 'GameA' 'RawInput' @((New-LsNode 'Test' 'Test' (New-LsRaw 'F2')), (New-LsNode 'Service' 'Service1' (New-LsRaw 'F1')), (New-LsNode 'Coin' 'Coin1' (New-LsDi 3 'stick-1')), (New-LsNode 'Start' 'P1ButtonStart' (New-LsRaw 'None' 'Mouse')))
        New-LsProfile $script:Dir 'GameB' 'DirectInput' @((New-LsNode 'Test' 'Test' (New-LsDi 53)))
        New-LsProfile $script:Dir 'GameC' 'DirectInput' @((New-LsNode 'Test' 'Test' (New-LsDi 53)))
    }

    It 'uses the key most games share, says how many games agree, and ignores joystick and mouse bindings' {
        $read = Read-TpmTeknoParrotProfileKeys -UserProfilesDir $script:Dir
        $read.Found | Should -BeTrue
        $read.Games | Should -Be 3
        $test = @($read.Controls | Where-Object Control -ceq 'Test')[0]
        $test.Key | Should -Be '5'
        $test.Setting | Should -Be 'mapping Test, 2 of 3 games'
        (@($read.Controls | Where-Object Control -ceq 'Service')[0]).Key | Should -Be 'F1'
        @($read.Controls | Where-Object { $_.Control -in @('Coin1', 'P1ButtonStart') }).Count | Should -Be 0
        @($read.Disagreements | Where-Object Id -ceq 'Test')[0].Text | Should -Be '5 in 2 games, F2 in 1 game'
    }

    It 'a tie, or a key number TPM has no name for, is left for the player to press' {
        New-LsProfile $script:Dir 'GameC' 'RawInput' @((New-LsNode 'Test' 'Test' (New-LsRaw 'F3')))
        New-LsProfile $script:Dir 'GameB' 'RawInput' @((New-LsNode 'Test' 'Test' (New-LsRaw 'F2')), (New-LsNode 'Service' 'Service1' (New-LsDi 999)))
        Remove-Item -LiteralPath (Join-Path $script:Dir 'GameA.xml')
        $read = Read-TpmTeknoParrotProfileKeys -UserProfilesDir $script:Dir
        @($read.Controls | Where-Object Control -ceq 'Test').Count | Should -Be 0
        (@($read.Unsure | Where-Object Id -ceq 'Test')[0]).Why | Should -Be 'your games use different keys'
        (@($read.Unsure | Where-Object Id -ceq 'Service')[0]).Why | Should -Be 'TeknoParrot Manager does not know that key name'
    }

    It 'stops at the file limit and says how many games it read' {
        $read = Read-TpmTeknoParrotProfileKeys -UserProfilesDir $script:Dir -MaxFiles 2
        $read.Games | Should -Be 2
        $read.Total | Should -Be 3
        $read.Limited | Should -BeTrue
        (Read-TpmTeknoParrotProfileKeys -UserProfilesDir $script:Dir).Limited | Should -BeFalse
    }

    It 'names a key only when it converts back to the same key' {
        ConvertTo-TpmKeyDisplayName -Raw 'LControlKey' | Should -Be 'Left Ctrl'
        ConvertTo-TpmKeyDisplayName -Raw 'D5' | Should -Be '5'
        ConvertTo-TpmKeyDisplayName -Raw 'Up' | Should -Be 'Up arrow'
        ConvertTo-TpmKeyDisplayName -Raw 'DI999' | Should -Be ''
        ConvertTo-TpmKeyDisplayName -Raw 'None' | Should -Be ''
    }

    It 'learning reads the files without asking, suggests Test and Service, and never asks the player to press them' {
        # Mutation: ask "Read my cabinet files first?" again, or leave the TeknoParrot source out -> Test and Service are pressed by the player.
        Mock Read-TpmChoice { if ($Prompt -match 'Use these keys') { 'Y' } elseif ($Prompt -match 'players') { '1' } elseif ($Prompt -match 'action buttons') { '1' } else { $Default } }
        Mock Read-TpmYesNo { [void]$script:prompts.Add([string]$Prompt); if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot (Join-Path $script:Root 'state') -UserProfilesDir $script:Dir
        $text = $script:said -join "`n"
        $text | Should -Match 'Looking for button files already on this PC\. TeknoParrot Manager only reads them\.'
        $text | Should -Match 'Found: your TeknoParrot game settings \(3 games\)\.'
        ($script:prompts -join "`n") | Should -Not -Match 'Read my cabinet files'
        @($script:asked) | Should -Not -Contain 'Test'
        @($script:asked) | Should -Not -Contain 'Service'
        @($script:asked) | Should -Contain 'Coin1'
        ($script:logged -join "`n") | Should -Match 'button file source "your TeknoParrot game settings": found, answered 2 controls'
        $saved = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'state')
        Get-TpmCabinetKey -State $saved -Control 'Test' | Should -Be '5'
        Get-TpmCabinetKey -State $saved -Control 'Service' | Should -Be 'F1'
        $record = $saved.Keys.PSObject.Properties['Test'].Value
        $record.Source | Should -Be 'TeknoParrotSettings'
        $record.From | Should -Be 'TeknoParrot game settings: mapping Test, 2 of 3 games'
        $record.From | Should -Not -Match '[\\/]'
        [IO.File]::ReadAllText((Get-TpmControlStatePath -StateRoot (Join-Path $script:Root 'state')).Cabinet) | Should -Not -Match 'UserProfiles'
        $text | Should -Match 'From your files: 2\. Pressed by you: 0\. Kept from last time: 0\.'
        ($script:logged -join "`n") | Should -Match 'Controls: saved Test = 5 \(source TeknoParrotSettings; TeknoParrot game settings: mapping Test, 2 of 3 games\)'
    }

    It 'N uses none of the suggestions and says the player presses them; D shows the file and setting for every row' {
        $answers = New-Object System.Collections.Generic.Queue[string]
        foreach ($a in @('1', '1', 'D', 'N')) { $answers.Enqueue($a) }
        Mock Read-TpmChoice { $answers.Dequeue() }
        Mock Read-TpmYesNo { 'N' }
        Mock Invoke-TpmLearnKeys { foreach ($c in @($Controls)) { [void]$script:asked.Add([string]$c.Control) }; [pscustomobject]@{ Keys = @{ Coin1 = '9' }; Skipped = @() } }
        Invoke-TpmButtonLearning -StateRoot (Join-Path $script:Root 'state') -UserProfilesDir $script:Dir
        $text = $script:said -join "`n"
        $text | Should -Match 'the Test button: 5\. TeknoParrot game settings: mapping Test, 2 of 3 games\.'
        $text | Should -Match 'the Test button: your games use 5 in 2 games, F2 in 1 game. TeknoParrot Manager chose 5.'
        $text | Should -Match 'You will press those controls yourself\.'
        $text | Should -Match 'Not saved\. Your old keys are unchanged\. No game was changed\.'
        Test-Path -LiteralPath (Get-TpmControlStatePath -StateRoot (Join-Path $script:Root 'state')).Cabinet | Should -BeFalse
        @($script:asked) | Should -Contain 'Test'
    }

    It 'the LEDBlinky input map is one more source in the same list, with no second question' {
        # A games folder with no game files, so only the LEDBlinky input map answers.
        $script:Dir = Join-Path $script:Root 'NoGames'
        [void][IO.Directory]::CreateDirectory($script:Dir)
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $true; Controls = @([pscustomobject]@{ Control = 'P1START'; InputCodes = @('JOYCODE_1_BUTTON9', 'KEYCODE_1') }) } }
        Mock Read-TpmChoice { if ($Prompt -match 'Use these keys') { 'Y' } elseif ($Prompt -match 'players') { '1' } else { $Default } }
        Mock Read-TpmYesNo { [void]$script:prompts.Add([string]$Prompt); if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot (Join-Path $script:Root 'state') -UserProfilesDir $script:Dir
        ($script:prompts -join "`n") | Should -Not -Match 'I will press them myself'
        ($script:said -join "`n") | Should -Match 'Found: your LEDBlinky input map\.'
        $record = (Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'state')).Keys.PSObject.Properties['P1ButtonStart'].Value
        $record.Key | Should -Be '1'
        $record.Source | Should -Be 'LedBlinkyKeyMap'
        $record.From | Should -Be 'LEDBlinkyInputMap.xml: control P1START'
    }

    It 'the player and button questions say where their default came from, and nothing extra when no file answered' {
        $script:choicePrompts = New-Object System.Collections.Generic.List[string]
        Mock Read-TpmChoice { [void]$script:choicePrompts.Add([string]$Prompt); $Default }
        Mock Read-TpmYesNo { 'N' }
        Mock Read-TpmLedBlinkyControlKeys { [pscustomobject]@{ Found = $true; Controls = @([pscustomobject]@{ Control = 'P1_BUTTON1'; InputCodes = @('KEYCODE_LCONTROL') }); Players = 2; Disagreements = @() } }
        Invoke-TpmButtonLearning -StateRoot (Join-Path $script:Root 'a')
        $script:choicePrompts | Should -Contain '  How many players does your cabinet have? (1-4, Enter = 2, from your LEDBlinky file)'
        $script:choicePrompts | Should -Contain '  How many action buttons does each player have? (1-8, Enter = 1, from your files)'
        $script:choicePrompts.Clear()
        Mock Read-TpmLedBlinkyControlKeys { [pscustomobject]@{ Found = $false; Controls = @(); Players = 0; Disagreements = @() } }
        Invoke-TpmButtonLearning -StateRoot (Join-Path $script:Root 'b')
        $script:choicePrompts | Should -Contain '  How many players does your cabinet have? (1-4)'
        $script:choicePrompts | Should -Contain '  How many action buttons does each player have? (1-8)'
    }
}

Describe 'Details and the save summary tell the truth' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        [void][IO.Directory]::CreateDirectory($script:Root)
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-Host {}
        Mock Write-Log {}
    }

    It 'Details says the cabinet file could not be read, not that no keys are saved, when the file is damaged' {
        $path = (Get-TpmControlStatePath -StateRoot (Join-Path $script:Root 'Controls')).Cabinet
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        [IO.File]::WriteAllText($path, 'not json', (New-Object System.Text.UTF8Encoding $false))
        Show-TpmLearnedGameDetails -UserProfilesDir (Join-Path $script:Root 'UserProfiles') -GameProfilesDir (Join-Path $script:Root 'GameProfiles') -StateDir $script:Root
        ($script:said -join "`n") | Should -Match 'could not read your cabinet settings'
        ($script:said -join "`n") | Should -Not -Match 'no saved keys yet'
    }

    It 'counts a pressed key as pressed and a key kept from last time as kept' {
        # Mutation: count kept keys under "Pressed by you" -> the line says 2 pressed and 0 kept.
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmControlConfigFiles { @() }
        Mock Get-TpmStandardArcadeKeys { [ordered]@{} }
        Mock Get-TpmControllerEvidence { $null }
        Mock Get-TpmControllerSalt { '' }
        Mock Read-TpmChoice { if ($Prompt -match 'players') { '1' } elseif ($Prompt -match 'action buttons') { '1' } else { $Default } }
        Mock Read-TpmYesNo { 'Y' }
        Mock Invoke-TpmLearnKeys { [pscustomobject]@{ Keys = @{ Coin1 = '9' }; Skipped = @() } }
        $state = Join-Path $script:Root 'state'
        $cabinet = Read-TpmCabinetState -StateRoot $state
        Set-TpmCabinetKeys -State $cabinet -Keys @{ P1Button1 = @{ Key = 'Q'; Source = 'PressedByPlayer' } } -Players 1 -ButtonsPerPlayer 1
        Save-TpmCabinetState -State $cabinet -StateRoot $state
        Invoke-TpmButtonLearning -StateRoot $state
        ($script:said -join "`n") | Should -Match 'From your files: 0\. Pressed by you: 1\. Kept from last time: 1\.'
    }
}
