#Requires -Module Pester

# RC9.7 B1b follow-up: function keys in DirectInput games, the controls report and preview wording, keys shown as the player knows them,
# and the saved letter answers. What a user sees or loses: a player whose Test or Service key is F1 to F10 gets it in every DirectInput game,
# the report never says "card button not set" for a card control that is already set, declining a preview still logs how many games would
# have changed, the preview says how many games change and how many controls get keys, the Details lines say "Left Ctrl" and "1" instead of
# internal key names, and button answers that could not be saved are not used later in the same session.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# What this CANNOT prove: that TeknoParrotUI reads the saved keys, or the one line of top-level glue that hands the report its cabinet folder.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'B1b follow-up tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:FuFunctionFile = Join-Path $TestDrive 'tpm-fu-functions.ps1'
    [System.IO.File]::WriteAllText($script:FuFunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:FuFunctionFile
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    $script:KeyboardGuid = '6f1d2b61-d5a0-11cf-bfc7-444553540000'
    $script:HideXml = '<HideWithDirectInput>false</HideWithDirectInput><HideWithXInput>false</HideWithXInput><HideWithRawInput>false</HideWithRawInput><HideWithRawInputTrackball>false</HideWithRawInputTrackball><HideWithKeyboardForAxis>false</HideWithKeyboardForAxis><HideWithoutProMode>false</HideWithoutProMode>'
    $script:DiFlags = '<IsAxis>false</IsAxis><IsAxisMinus>false</IsAxisMinus><IsFullAxis>false</IsFullAxis><PovDirection>0</PovDirection><IsReverseAxis>false</IsReverseAxis>'

    # Controls: @(Label, Mapping, State). State: 'empty', 'key:<Button>:<Name>' (a DirectInput keyboard key), 'pad' (a real joystick button) or 'raw:<KeyName>' (a RawInput keyboard key).
    function script:New-FuGame {
        param([string]$Dir, [string]$GameDir, [string]$Name, [object[]]$Controls, [string]$Api = 'DirectInput')
        $wrap = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>{0}</FieldValue><FieldOptions><string>{3}</string><string>XInput</string></FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{1}</JoystickButtons></GameProfile>'
        $template = ($Controls | ForEach-Object { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml }) -join ''
        $saved = ($Controls | ForEach-Object {
            if ($_[2] -like 'key:*') {
                $parts = $_[2].Split(':')
                '<JoystickButtons><ButtonName>{0}</ButtonName><DirectInputButton><Button>{3}</Button>{5}<JoystickGuid>{6}</JoystickGuid></DirectInputButton><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameDi>Keyboard Button {4}</BindNameDi><BindName>Keyboard Button {4}</BindName>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml, $parts[1], $parts[2], $script:DiFlags, $script:KeyboardGuid
            }
            elseif ($_[2] -eq 'pad') {
                '<JoystickButtons><ButtonName>{0}</ButtonName><DirectInputButton><Button>54</Button>{3}<JoystickGuid>00000000-0000-4000-8000-000000000001</JoystickGuid></DirectInputButton><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameDi>Joystick Buttons6</BindNameDi><BindName>Joystick Buttons6</BindName>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml, $script:DiFlags
            }
            elseif ($_[2] -like 'raw:*') {
                $keyName = $_[2].Substring(4)
                '<JoystickButtons><ButtonName>{0}</ButtonName><RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><MouseButton>None</MouseButton><KeyboardKey>{2}</KeyboardKey></RawInputButton><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameXi></BindNameXi><BindNameRi> {2}</BindNameRi><BindName></BindName>{3}</JoystickButtons>' -f $_[0], $_[1], $keyName, $script:HideXml
            }
            else { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml }
        }) -join ''
        [System.IO.File]::WriteAllText((Join-Path $GameDir ($Name + '.xml')), ($wrap -f $Api, $template, '', $Api), (New-Object System.Text.UTF8Encoding $false))
        $path = Join-Path $Dir ($Name + '.xml')
        [System.IO.File]::WriteAllText($path, ($wrap -f $Api, $saved, '', $Api), (New-Object System.Text.UTF8Encoding $false))
        return $path
    }

    function script:Invoke-FuApply {
        param([string]$Path, [hashtable]$Keys, [string]$Policy = 'Fill', [switch]$Save, [hashtable]$Arrangement = $null)
        $apply = @{ UserProfilesDir = $script:Dir; ProfilePath = $Path; GameProfilesDir = $script:Game; StateRoot = $script:Root; Layout = @(); LearnedPolicy = $Policy; LearnedKeys = $Keys }
        if ($Arrangement) { $apply.LearnedArrangement = $Arrangement }
        $preview = Invoke-TpmBaselineApply @apply
        if ($Save) { return (Invoke-TpmBaselineApply @apply -ExpectedSignature $preview.Signature -DryRun $false) }
        return $preview
    }

    function script:Get-FuBytes { param([string]$Path) return [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) }

    # The cabinet file the learn screen writes: Join-Path <state folder> 'Controls'.
    function script:Save-FuCabinet {
        param([string]$Root, [hashtable]$Keys)
        $cabinetRoot = Join-Path $Root 'Controls'
        $cabinet = Read-TpmCabinetState -StateRoot $cabinetRoot
        Set-TpmCabinetKeys -State $cabinet -Keys $Keys
        $cabinet.SharedKeysConfirmed = $true
        Save-TpmCabinetState -State $cabinet -StateRoot $cabinetRoot
    }
    $script:SharedKeys = @{ Test = @{ Key = 'Enter'; Source = 'x' }; Service = @{ Key = 'Space'; Source = 'x' }; Coin1 = @{ Key = '5'; Source = 'x' }; P1ButtonStart = @{ Key = '1'; Source = 'x' }; Coin2 = @{ Key = '6'; Source = 'x' }; P2ButtonStart = @{ Key = '2'; Source = 'x' } }
}
Describe 'RC9.7 B1b follow-up' {
BeforeEach {
    $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $script:Dir = Join-Path $script:Root 'UserProfiles'
    $script:Game = Join-Path $script:Root 'GameProfiles'
    [void][System.IO.Directory]::CreateDirectory($script:Dir)
    [void][System.IO.Directory]::CreateDirectory($script:Game)
    $script:Said = New-Object System.Collections.Generic.List[string]
    Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
    Mock Write-Log {}
    Mock Write-TpmText { [void]$script:Said.Add([string]$Text) }
}

Describe 'Step 1: function keys F1 to F10 in DirectInput games' {
    It 'gives F<N> the DirectInput number <Button> and the name F<N> (TeknoParrot key list: Escape to F10 has no gap)' -ForEach @(1..10 | ForEach-Object { @{ N = $_; Button = 105 + $_ } }) {
        $entry = ConvertTo-TpmDirectInputKeyboardKey -Key ('F' + $N)
        $entry.Button | Should -Be $Button
        $entry.Name | Should -BeExactly ('F' + $N)
    }

    It 'still gives nothing for F11 and F12, whose numbers are not confirmed' {
        ConvertTo-TpmDirectInputKeyboardKey -Key 'F11' | Should -BeNullOrEmpty
        ConvertTo-TpmDirectInputKeyboardKey -Key 'F12' | Should -BeNullOrEmpty
    }

    It 'writes a Service key of F10 into a DirectInput game and reads it back' {
        $path = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls @(@('Service', 'Service1', 'empty'), @('Test', 'Test', 'empty'))
        $result = Invoke-FuApply -Path $path -Keys @{ 'Service1|None' = 'F10'; 'Test|None' = 'F1' } -Save
        $result.Status | Should -Be 'Changed'
        $result.Verified | Should -BeTrue
        $doc = Read-Xml $path
        $service = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'Service1' })[0]
        $service.SelectSingleNode('DirectInputButton/Button').InnerText | Should -Be '115'
        $service.SelectSingleNode('BindNameDi').InnerText | Should -BeExactly 'Keyboard Button F10'
        (@(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'Test' })[0]).SelectSingleNode('DirectInputButton/Button').InnerText | Should -Be '106'
    }
}
}
