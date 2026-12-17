#Requires -Module Pester

# DirectInput keyboard writer for learned cabinet keys, the TeknoParrotUI-open check and lettered buttons (RC9.7 B1b).
# What a user sees or loses: a DirectInput game (Pokken, Dragon Ball Zenkai, Chrono Regalia, Toshinden 2) gets the player's keys in the
# exact shape TeknoParrotUI saves, a real joystick binding is never touched, a second run changes nothing, a save that does not read
# back puts the old bytes back, nothing is saved while TeknoParrotUI is open, and a lettered button is only ever the button the player named.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# What this CANNOT prove: that TeknoParrotUI reads the saved keys or that a cabinet button presses them in a game.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'DirectInput writer tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:DiFunctionFile = Join-Path $TestDrive 'tpm-di-functions.ps1'
    [System.IO.File]::WriteAllText($script:DiFunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:DiFunctionFile
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    $script:KeyboardGuid = '6f1d2b61-d5a0-11cf-bfc7-444553540000'
    $script:HideXml = '<HideWithDirectInput>false</HideWithDirectInput><HideWithXInput>false</HideWithXInput><HideWithRawInput>false</HideWithRawInput><HideWithRawInputTrackball>false</HideWithRawInputTrackball><HideWithKeyboardForAxis>false</HideWithKeyboardForAxis><HideWithoutProMode>false</HideWithoutProMode>'
    $script:DiFlags = '<IsAxis>false</IsAxis><IsAxisMinus>false</IsAxisMinus><IsFullAxis>false</IsFullAxis><PovDirection>0</PovDirection><IsReverseAxis>false</IsReverseAxis>'

    # Controls: @(Label, Mapping, State). State: 'empty', 'key:<Button>:<Name>' (a keyboard key TeknoParrotUI saved) or 'pad' (a real joystick button).
    function script:New-DiGame {
        param([string]$Dir, [string]$GameDir, [string]$Name, [object[]]$Controls, [string]$Api = 'DirectInput', [string]$Options = '<string>DirectInput</string><string>XInput</string>')
        $wrap = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>{0}</FieldValue><FieldOptions>{1}</FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{2}</JoystickButtons></GameProfile>'
        $template = ($Controls | ForEach-Object { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml }) -join ''
        $saved = ($Controls | ForEach-Object {
            if ($_[2] -like 'key:*') {
                $parts = $_[2].Split(':')
                '<JoystickButtons><ButtonName>{0}</ButtonName><DirectInputButton><Button>{3}</Button>{5}<JoystickGuid>{6}</JoystickGuid></DirectInputButton><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameDi>Keyboard Button {4}</BindNameDi><BindName>Keyboard Button {4}</BindName>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml, $parts[1], $parts[2], $script:DiFlags, $script:KeyboardGuid
            }
            elseif ($_[2] -eq 'pad') {
                '<JoystickButtons><ButtonName>{0}</ButtonName><DirectInputButton><Button>54</Button>{3}<JoystickGuid>00000000-0000-4000-8000-000000000001</JoystickGuid></DirectInputButton><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameDi>Joystick Buttons6</BindNameDi><BindName>Joystick Buttons6</BindName>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml, $script:DiFlags
            }
            elseif ($_[2] -eq 'emptynames') {
                '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameDi></BindNameDi><BindName></BindName>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml
            }
            else { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml }
        }) -join ''
        [System.IO.File]::WriteAllText((Join-Path $GameDir ($Name + '.xml')), ($wrap -f 'DirectInput', $Options, $template), (New-Object System.Text.UTF8Encoding $false))
        $path = Join-Path $Dir ($Name + '.xml')
        [System.IO.File]::WriteAllText($path, ($wrap -f $Api, $Options, $saved), (New-Object System.Text.UTF8Encoding $false))
        return $path
    }

    function script:Invoke-DiApply {
        param([string]$Path, [hashtable]$Keys, [string]$Policy = 'Fill', [switch]$Save, [hashtable]$Arrangement = $null)
        $apply = @{ UserProfilesDir = $script:Dir; ProfilePath = $Path; GameProfilesDir = $script:Game; StateRoot = $script:Root; Layout = @(); LearnedPolicy = $Policy; LearnedKeys = $Keys }
        if ($Arrangement) { $apply.LearnedArrangement = $Arrangement }
        $preview = Invoke-TpmBaselineApply @apply
        if ($Save) { return (Invoke-TpmBaselineApply @apply -ExpectedSignature $preview.Signature -DryRun $false) }
        return $preview
    }

    # A slot as "Name=text" for each child element, in file order (read back by element name, so file formatting does not matter).
    function script:Get-DiSlot {
        param([string]$Path, [string]$Mapping)
        $doc = Read-Xml $Path
        $node = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq $Mapping })[0]
        $flat = New-Object System.Collections.Generic.List[string]
        foreach ($child in $node.ChildNodes) {
            if ($child.Name -like 'HideWith*') { continue }
            if ($child.Name -eq 'DirectInputButton') { foreach ($inner in $child.ChildNodes) { [void]$flat.Add('DI.' + $inner.Name + '=' + $inner.InnerText) } }
            else { [void]$flat.Add($child.Name + '=' + $child.InnerText) }
        }
        return ($flat -join '|')
    }
    function script:Get-DiBytes { param([string]$Path) return [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) }

    $script:Toshinden = @(
        @('Test', 'Test', 'key:75:Return'), @('Coin 1', 'Coin1', 'pad'), @('Start', 'P1ButtonStart', 'empty'),
        @('Up', 'P1ButtonUp', 'empty'), @('Down', 'P1ButtonDown', 'empty'), @('Left', 'P1ButtonLeft', 'empty'), @('Right', 'P1ButtonRight', 'empty'),
        @('Button 1', 'P1Button1', 'emptynames'), @('Button 2', 'P1Button2', 'key:77:A'), @('Button 3', 'P1Button3', 'pad')
    )
    $script:DiKeys = @{ 'Test|None' = 'Enter'; 'Coin1|None' = '5'; 'P1ButtonStart|None' = '1'; 'P1ButtonUp|None' = 'Up arrow'; 'P1ButtonDown|None' = 'Down arrow'
        'P1ButtonLeft|None' = 'Left arrow'; 'P1ButtonRight|None' = 'Right arrow'; 'P1Button1|None' = 'Left Ctrl'; 'P1Button2|None' = 'Left Alt'; 'P1Button3|None' = 'Space' }
}

Describe 'DirectInput keyboard key table' {
    It 'gives the number TeknoParrotUI saved for every key seen in 330 real profiles' -ForEach @(
        @{ Key = '1'; Button = 49; Name = 'D1' }, @{ Key = '2'; Button = 50; Name = 'D2' }, @{ Key = '5'; Button = 53; Name = 'D5' }, @{ Key = '6'; Button = 54; Name = 'D6' }
        @{ Key = 'Tab'; Button = 62; Name = 'Tab' }, @{ Key = 'Q'; Button = 63; Name = 'Q' }, @{ Key = 'W'; Button = 64; Name = 'W' }, @{ Key = 'R'; Button = 66; Name = 'R' }
        @{ Key = 'I'; Button = 70; Name = 'I' }, @{ Key = 'Enter'; Button = 75; Name = 'Return' }, @{ Key = 'Left Ctrl'; Button = 76; Name = 'LeftControl' }
        @{ Key = 'A'; Button = 77; Name = 'A' }, @{ Key = 'S'; Button = 78; Name = 'S' }, @{ Key = 'D'; Button = 79; Name = 'D' }, @{ Key = 'F'; Button = 80; Name = 'F' }
        @{ Key = 'G'; Button = 81; Name = 'G' }, @{ Key = 'J'; Button = 83; Name = 'J' }, @{ Key = 'K'; Button = 84; Name = 'K' }, @{ Key = 'Left Shift'; Button = 89; Name = 'LeftShift' }
        @{ Key = 'Z'; Button = 91; Name = 'Z' }, @{ Key = 'X'; Button = 92; Name = 'X' }, @{ Key = 'C'; Button = 93; Name = 'C' }, @{ Key = 'V'; Button = 94; Name = 'V' }
        @{ Key = 'Left Alt'; Button = 103; Name = 'LeftAlt' }, @{ Key = 'Space'; Button = 104; Name = 'Space' }
        @{ Key = 'Up arrow'; Button = 152; Name = '105' }, @{ Key = 'Down arrow'; Button = 157; Name = '110' }, @{ Key = 'Left arrow'; Button = 154; Name = '107' }, @{ Key = 'Right arrow'; Button = 155; Name = '108' }
        @{ Key = 'L'; Button = 85; Name = 'L' }, @{ Key = 'P'; Button = 72; Name = 'P' }, @{ Key = 'Escape'; Button = 48; Name = 'Escape' }
    ) {
        $entry = ConvertTo-TpmDirectInputKeyboardKey -Key $Key
        $entry.Button | Should -Be $Button
        $entry.Name | Should -BeExactly $Name
    }

    It 'gives nothing for a key whose number is not confirmed, so the player is told instead of a guess being written' {
        ConvertTo-TpmDirectInputKeyboardKey -Key 'F12' | Should -BeNullOrEmpty
        ConvertTo-TpmDirectInputKeyboardKey -Key 'Not a key' | Should -BeNullOrEmpty
        ConvertTo-TpmDirectInputKeyboardKey -Key '' | Should -BeNullOrEmpty
    }
}

Describe 'DirectInput keyboard writer' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Write-Log {}
    }

    It 'fills empty controls with the exact DirectInput shape, keeps the Input API, the keyboard key and the joystick buttons, and reads every control back' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $padBefore = Get-DiSlot $path 'Coin1'
        $padOtherBefore = Get-DiSlot $path 'P1Button3'
        $testBefore = Get-DiSlot $path 'Test'
        $result = Invoke-DiApply -Path $path -Keys $script:DiKeys -Save
        $result.Status | Should -Be 'Changed'
        $result.Verified | Should -BeTrue
        (Get-ProfileInputApi (Read-Xml $path)) | Should -Be 'DirectInput'
        $g = $script:KeyboardGuid
        Get-DiSlot $path 'P1ButtonStart' | Should -BeExactly "ButtonName=Start|DI.Button=49|DI.IsAxis=false|DI.IsAxisMinus=false|DI.IsFullAxis=false|DI.PovDirection=0|DI.IsReverseAxis=false|DI.JoystickGuid=$g|InputMapping=P1ButtonStart|AnalogType=None|BindNameDi=Keyboard Button D1|BindName=Keyboard Button D1"
        # The arrows do not follow the +47 rule: 152, 157, 154, 155 and names 105, 110, 107, 108.
        foreach ($case in @(@('P1ButtonUp', 'Up', 152, 105), @('P1ButtonDown', 'Down', 157, 110), @('P1ButtonLeft', 'Left', 154, 107), @('P1ButtonRight', 'Right', 155, 108))) {
            Get-DiSlot $path $case[0] | Should -BeExactly "ButtonName=$($case[1])|DI.Button=$($case[2])|DI.IsAxis=false|DI.IsAxisMinus=false|DI.IsFullAxis=false|DI.PovDirection=0|DI.IsReverseAxis=false|DI.JoystickGuid=$g|InputMapping=$($case[0])|AnalogType=None|BindNameDi=Keyboard Button $($case[3])|BindName=Keyboard Button $($case[3])"
        }
        # A control that had empty name fields keeps them in place and gets the values.
        Get-DiSlot $path 'P1Button1' | Should -BeExactly "ButtonName=Button 1|DI.Button=76|DI.IsAxis=false|DI.IsAxisMinus=false|DI.IsFullAxis=false|DI.PovDirection=0|DI.IsReverseAxis=false|DI.JoystickGuid=$g|InputMapping=P1Button1|AnalogType=None|BindNameDi=Keyboard Button LeftControl|BindName=Keyboard Button LeftControl"
        Get-DiSlot $path 'Coin1' | Should -BeExactly $padBefore
        Get-DiSlot $path 'P1Button3' | Should -BeExactly $padOtherBefore
        Get-DiSlot $path 'Test' | Should -BeExactly $testBefore
        # Every planned control has a result, and each saved one says it was read back.
        @($result.Slots | Where-Object Outcome -eq 'Changed').Count | Should -Be 6
        @($result.Slots | Where-Object Outcome -eq 'Planned').Count | Should -Be 0
        (@($result.Slots | Where-Object Label -eq 'Coin 1')[0]).Outcome | Should -Be 'Kept'
        (@($result.Slots | Where-Object Label -eq 'Test')[0]).Outcome | Should -Be 'AlreadyMatches'
    }

    It 'a second run changes nothing, byte for byte' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        (Invoke-DiApply -Path $path -Keys $script:DiKeys -Policy Replace -Save).Status | Should -Be 'Changed'
        $first = Get-DiBytes $path
        $again = Invoke-DiApply -Path $path -Keys $script:DiKeys -Policy Replace -Save
        $again.Status | Should -Be 'NoChange'
        Get-DiBytes $path | Should -BeExactly $first
        $filled = Invoke-DiApply -Path $path -Keys $script:DiKeys -Save
        $filled.Status | Should -Be 'NoChange'
        Get-DiBytes $path | Should -BeExactly $first
    }

    It 'previews the controls and writes nothing' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $before = Get-DiBytes $path
        $preview = Invoke-DiApply -Path $path -Keys $script:DiKeys
        $preview.Status | Should -Be 'WouldChange'
        @($preview.Slots | Where-Object Outcome -eq 'Planned').Count | Should -Be 6
        Get-DiBytes $path | Should -BeExactly $before
    }

    It 'puts the old bytes back when the saved file does not read back, and says no control was saved' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $before = Get-DiBytes $path
        Mock Test-TpmLearnedGameReadBack { $false }
        $result = Invoke-DiApply -Path $path -Keys $script:DiKeys -Save
        $result.Status | Should -Be 'Failed'
        $result.Reason | Should -Match 'put the old settings back'
        @($result.Slots | Where-Object Outcome -eq 'Changed').Count | Should -Be 0
        @($result.Slots | Where-Object Outcome -eq 'Failed').Count | Should -Be 6
        Get-DiBytes $path | Should -BeExactly $before
    }

    It 'Replace swaps only a keyboard key TPM recognizes and leaves a real joystick button alone' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $padBefore = Get-DiSlot $path 'Coin1'
        $padOtherBefore = Get-DiSlot $path 'P1Button3'
        $result = Invoke-DiApply -Path $path -Keys $script:DiKeys -Policy Replace -Save
        $result.Status | Should -Be 'Changed'
        # Button 2 held keyboard A (77); it now holds the learned Left Alt (103).
        Get-DiSlot $path 'P1Button2' | Should -Match 'DI\.Button=103\|.*BindNameDi=Keyboard Button LeftAlt\|BindName=Keyboard Button LeftAlt$'
        Get-DiSlot $path 'Coin1' | Should -BeExactly $padBefore
        Get-DiSlot $path 'P1Button3' | Should -BeExactly $padOtherBefore
        (@($result.Slots | Where-Object Label -eq 'Button 3')[0]).Outcome | Should -Be 'Kept'
    }

    It 'Fill never replaces a keyboard key the player already has' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $before = Get-DiSlot $path 'P1Button2'
        (Invoke-DiApply -Path $path -Keys $script:DiKeys -Save).Status | Should -Be 'Changed'
        Get-DiSlot $path 'P1Button2' | Should -BeExactly $before
    }

    It 'says plainly when a key has no known DirectInput number, writes nothing for that control and still writes the rest' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls @(@('Start', 'P1ButtonStart', 'empty'), @('Service', 'Service1', 'empty'))
        $result = Invoke-DiApply -Path $path -Keys @{ 'P1ButtonStart|None' = '1'; 'Service1|None' = 'F12' } -Save
        $result.Status | Should -Be 'Changed'
        $service = @($result.Slots | Where-Object Label -eq 'Service')[0]
        $service.Outcome | Should -Be 'Unknown'
        $service.Reason | Should -Match "F12 could not be added to Service: TeknoParrot Manager does not know this key's number in DirectInput games yet\."
        Get-DiSlot $path 'Service1' | Should -BeExactly 'ButtonName=Service|InputMapping=Service1|AnalogType=None'
        Get-DiSlot $path 'P1ButtonStart' | Should -Match 'DI\.Button=49'
    }

    It 'gives an XInput game a plain refusal with no advice to switch the Input API, and leaves it byte for byte' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'PadGame' -Controls $script:Toshinden -Api XInput
        $before = Get-DiBytes $path
        $result = Invoke-DiApply -Path $path -Keys $script:DiKeys -Save
        $result.Status | Should -Be 'Refused'
        $result.Reason | Should -Match 'uses XInput'
        $result.Reason | Should -Not -Match 'set Input API to RawInput'
        @($result.Slots | Where-Object Outcome -eq 'Changed').Count | Should -Be 0
        Get-DiBytes $path | Should -BeExactly $before
    }

    It 'leaves a DirectInput game alone when the player keeps the game on its own controls' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $result = Invoke-DiApply -Path $path -Keys $script:DiKeys -Policy Keep -Save
        $result.Status | Should -Be 'NoChange'
        $result.Reason | Should -Be 'You chose to keep your game settings.'
    }
}

Describe 'TeknoParrotUI open' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        $script:Logged = New-Object System.Collections.Generic.List[string]
        $script:Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:Logged.Add([string]$msg) }
        Mock Write-TpmText { [void]$script:Said.Add([string]$Text) }
    }

    It 'refuses before the preview when TeknoParrotUI is open, logs why and changes no file' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $before = Get-DiBytes $path
        Mock Get-Process { [pscustomobject]@{ Id = 4242; StartTime = [datetime]'2026-12-07T07:19:00' } } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Read-TpmChoice { throw 'The menu must not be shown while TeknoParrotUI is open.' }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:Said -join "`n") | Should -Match 'TeknoParrotUI is open\. Close it, then choose this again\. Nothing was changed\.'
        ($script:Logged -join "`n") | Should -Match 'WARN \[CONTROLS\] TEKNOPARROTUI_RUNNING: pid=4242 started=2026-12-07T07:19:00'
        Get-DiBytes $path | Should -BeExactly $before
    }

    It 'still refuses at save time when TeknoParrotUI is opened after the preview, saves nothing and names the controls' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $before = Get-DiBytes $path
        $script:UiCalls = 0
        # Closed for the preview and the screen's first check; open from then on.
        Mock Get-Process { $script:UiCalls++; if ($script:UiCalls -gt 1) { [pscustomobject]@{ Id = 77 } } } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $path }
        Mock Read-TpmChoice { '2' }
        Mock Read-HostSafe { $Default }
        Mock Read-TpmYesNo { 'Y' }
        Mock Write-TpmWarning { [void]$script:Said.Add([string]$Text); Write-Log ('WARN [{0}] {1}: {2}' -f $Code, $ReasonCode, $Text) }
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        Set-TpmCabinetKeys -State $cabinet -Keys @{ Test = @{ Key = 'Enter'; Source = 'x' }; Service = @{ Key = 'Space'; Source = 'x' }; Coin1 = @{ Key = '5'; Source = 'x' }; P1ButtonStart = @{ Key = '1'; Source = 'x' }; Coin2 = @{ Key = '6'; Source = 'x' }; P2ButtonStart = @{ Key = '2'; Source = 'x' } }
        $cabinet.SharedKeysConfirmed = $true
        Save-TpmCabinetState -State $cabinet -StateRoot (Join-Path $script:Root 'Controls')
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        ($script:Said -join "`n") | Should -Match 'was not set because TeknoParrotUI was open\. Nothing in this game was saved\.|were not set because TeknoParrotUI was open\. Nothing in this game was saved\.'
        ($script:Logged -join "`n") | Should -Match 'TEKNOPARROTUI_RUNNING'
        Get-DiBytes $path | Should -BeExactly $before
    }

    It 'the batch refuses every game with the reason code when TeknoParrotUI is open' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls $script:Toshinden
        $before = Get-DiBytes $path
        Mock Get-Process { [pscustomobject]@{ Id = 9 } } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        $batch = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($path) -GameProfilesDir $script:Game -Layout @() -StateRoot $script:Root -LearnedKeys $script:DiKeys -LearnedPolicy Fill -DryRun $false
        $batch.Results[0].Status | Should -Be 'Failed'
        $batch.Results[0].ReasonCode | Should -Be 'TEKNOPARROTUI_RUNNING'
        $batch.Results[0].Reason | Should -Be 'TeknoParrotUI was open. Nothing in this game was saved.'
        Get-DiBytes $path | Should -BeExactly $before
    }
}

Describe 'Lettered buttons (Pokken A, B, X, Y, L, R)' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Write-Log {}
        Mock Write-TpmText {}
        $script:Pokken = @(
            @('Start', 'PokkenButtonStart', 'empty'), @('Button A', 'PokkenButtonA', 'empty'), @('Button B', 'PokkenButtonB', 'empty'), @('Button X', 'PokkenButtonX', 'empty')
        )
        $script:PokkenKeys = @{ 'P1ButtonStart|None' = '1'; 'P1Button1|None' = 'Left Ctrl'; 'P1Button2|None' = 'Left Alt'; 'P1Button3|None' = 'Space' }
    }

    It 'leaves a lettered button alone and asks, because TPM has no confirmed source for the arrangement' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $result = Invoke-DiApply -Path $path -Keys $script:PokkenKeys -Save
        $result.Status | Should -Be 'Changed'
        $a = @($result.Slots | Where-Object Label -eq 'Button A')[0]
        $a.Outcome | Should -Be 'Unknown'
        $a.Reason | Should -Match 'does not know which of your buttons'
        Get-DiSlot $path 'PokkenButtonA' | Should -BeExactly 'ButtonName=Button A|InputMapping=PokkenButtonA|AnalogType=None'
    }

    It 'writes a lettered button from the button the player named, and only that button key' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $result = Invoke-DiApply -Path $path -Keys $script:PokkenKeys -Save -Arrangement @{ 'PokkenButtonA|None' = 'P1Button2'; 'PokkenButtonB|None' = 'P1Button1' }
        $result.Status | Should -Be 'Changed'
        Get-DiSlot $path 'PokkenButtonA' | Should -Match 'DI\.Button=103\|'
        Get-DiSlot $path 'PokkenButtonB' | Should -Match 'DI\.Button=76\|'
        # Button X was not named, so it stays empty.
        Get-DiSlot $path 'PokkenButtonX' | Should -BeExactly 'ButtonName=Button X|InputMapping=PokkenButtonX|AnalogType=None'
    }

    It 'two letters named for the same button are both left alone' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $result = Invoke-DiApply -Path $path -Keys $script:PokkenKeys -Save -Arrangement @{ 'PokkenButtonA|None' = 'P1Button2'; 'PokkenButtonB|None' = 'P1Button2' }
        Get-DiSlot $path 'PokkenButtonA' | Should -BeExactly 'ButtonName=Button A|InputMapping=PokkenButtonA|AnalogType=None'
        Get-DiSlot $path 'PokkenButtonB' | Should -BeExactly 'ButtonName=Button B|InputMapping=PokkenButtonB|AnalogType=None'
    }

    It 'asks once per letter, offers only learned buttons, never offers a button twice, saves the answers and reuses them' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $preview = Invoke-DiApply -Path $path -Keys $script:PokkenKeys
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        $script:Answers = New-Object System.Collections.Queue
        foreach ($answer in @('4', '2', '2', '3', '')) { $script:Answers.Enqueue($answer) }
        Mock Read-HostSafe { $script:Answers.Dequeue() }
        $saved = Read-TpmButtonArrangement -Results @($preview) -Cabinet $cabinet -Keys $script:PokkenKeys -StateRoot (Join-Path $script:Root 'Controls')
        $saved | Should -BeTrue
        # 4 is not learned (refused), A got 2, B asked for 2 again (refused because A has it) then got 3, X was skipped with Enter.
        $answers = Get-TpmCabinetArrangement -State (Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls'))
        $answers['PokkenButtonA|None'] | Should -Be 'P1Button2'
        $answers['PokkenButtonB|None'] | Should -Be 'P1Button3'
        $answers.ContainsKey('PokkenButtonX|None') | Should -BeFalse
        $result = Invoke-DiApply -Path $path -Keys $script:PokkenKeys -Save -Arrangement $answers
        Get-DiSlot $path 'PokkenButtonA' | Should -Match 'DI\.Button=103\|'
        Get-DiSlot $path 'PokkenButtonB' | Should -Match 'DI\.Button=104\|'
    }

    It 'asks nothing when the player has learned no numbered button' {
        $path = New-DiGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $preview = Invoke-DiApply -Path $path -Keys @{ 'P1ButtonStart|None' = '1' }
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        Mock Read-HostSafe { throw 'must not ask' }
        Read-TpmButtonArrangement -Results @($preview) -Cabinet $cabinet -Keys @{ 'P1ButtonStart|None' = '1' } | Should -BeFalse
    }
}
