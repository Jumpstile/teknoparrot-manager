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

Describe 'Step 2: controls report and learned-key preview' {
    It 'C3-1: the report does not say "card button not set" for a game whose card control is already set, and still says it for one that is not' {
        $setPath = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'CardSet' -Controls @(@('Insert Card', 'ExtensionOne13', 'key:76:LeftControl'), @('Start', 'P1ButtonStart', 'key:49:D1'))
        $freePath = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'CardFree' -Controls @(@('Insert Card', 'ExtensionOne13', 'empty'), @('Start', 'P1ButtonStart', 'key:49:D1'))
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath @($setPath, $freePath) }
        $out = Join-Path $script:Root 'controls.txt'
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        Write-ControlsStatus -userProfilesDir $script:Dir -outputPath $out -RunId 'r1' -Cabinet $cabinet | Should -Be 2
        $lines = [IO.File]::ReadAllLines($out)
        $setAt = [array]::FindIndex($lines, [Predicate[string]] { param($l) $l -match '^\s+CardSet\s' })
        $freeAt = [array]::FindIndex($lines, [Predicate[string]] { param($l) $l -match '^\s+CardFree\s' })
        $setAt | Should -BeGreaterThan -1
        $freeAt | Should -BeGreaterThan -1
        ($lines | Where-Object { $_ -match 'card button not set' }).Count | Should -Be 1
        $lines[$freeAt + 1] | Should -Match 'not set: Insert Card'
        $lines[$freeAt + 2] | Should -Match 'card button not set'
        $lines[$setAt + 1] | Should -Not -Match 'card button not set'
    }

    It 'C3-2: a card key saved by the learn screen is found when the report reads the cabinet from the same folder' {
        $freePath = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'CardFree' -Controls @(@('Insert Card', 'ExtensionOne13', 'empty'))
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $freePath }
        Save-FuCabinet -Root $script:Root -Keys @{ Card = @{ Key = 'C'; Source = 'PressedByPlayer' } }
        $out = Join-Path $script:Root 'controls.txt'
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $script:Root }
        try {
            [void](Write-ControlsStatus -userProfilesDir $script:Dir -outputPath $out -RunId 'r1' -Cabinet (Read-TpmCabinetState -StateRoot (Join-Path ([string]$script:TpmOwnedLayout.State) 'Controls')))
        }
        finally { $script:TpmOwnedLayout = $null }
        [IO.File]::ReadAllText($out) | Should -Not -Match 'card button not set'
    }

    Context 'the preview of learned keys' {
        BeforeEach {
            $script:PathA = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'GameChanges' -Controls @(@('Test', 'Test', 'empty'), @('Start', 'P1ButtonStart', 'empty'), @('Coin 1', 'Coin1', 'pad'))
            $script:PathB = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'GameSettled' -Controls @(@('Coin 1', 'Coin1', 'pad'))
            Save-FuCabinet -Root $script:Root -Keys $script:SharedKeys
            Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath @($script:PathA, $script:PathB) }
            Mock Read-TpmChoice { '2' }
            Mock Read-HostSafe { $Default }
            Mock Read-TpmYesNo { 'Y' }
            $script:Blocks = @()
            Mock Show-TpmDetailBlocks { $script:Blocks = @($Blocks) }
        }

        It 'C3-3: declining the preview saves nothing and still reports how many games would have changed' {
            $before = @{ A = Get-FuBytes $script:PathA; B = Get-FuBytes $script:PathB }
            Mock Read-TpmYesNo { 'N' } -ParameterFilter { $Prompt -like '*game changes*' }
            $result = @(Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['TpmBaselineResult'] }) | Select-Object -Last 1
            $result.GamesWouldChange | Should -Be 1
            $result.GamesChanged | Should -Be 0
            $result.GamesFailed | Should -Be 0
            Get-FuBytes $script:PathA | Should -BeExactly $before.A
            Get-FuBytes $script:PathB | Should -BeExactly $before.B
        }

        It 'C3-3: a preview with nothing to change reports zero games that would change' {
            Remove-Item -LiteralPath $script:PathA
            Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $script:PathB }
            Mock Read-TpmChoice { if ($Choices -contains '2') { '2' } else { 'B' } }
            $result = @(Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['TpmBaselineResult'] }) | Select-Object -Last 1
            $result.GamesWouldChange | Should -Be 0
            $result.GamesChanged | Should -Be 0
        }

        It 'C3-4: says how many games would change and how many are left alone, and what each game gets in Details' {
            Mock Read-TpmYesNo { if ($DetailsAction) { & $DetailsAction }; 'N' } -ParameterFilter { $Prompt -like '*game changes*' }
            Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root | Out-Null
            $script:Said | Should -Contain '1 game would change. 1 game is left alone (D = Details).'
            @($script:Said | Where-Object { [string]$_ -match 'would change' }).Count | Should -Be 1
            $changes = @($script:Blocks | Where-Object { $_.Heading -match 'GameChanges' })[0]
            $changes.Lines | Should -Contain '2 controls get your keys. 1 already set is kept.'
            $settled = @($script:Blocks | Where-Object { $_.Heading -match 'GameSettled' })[0]
            ($settled.Lines -join ' ') | Should -Not -Match 'get your keys'
        }

        It 'C3-4: the count line is plural and singular the plain way' {
            Get-TpmLearnedPreviewCountText -WouldChange 5 -Total 326 | Should -BeExactly '5 games would change. 321 games are left alone (D = Details).'
            Get-TpmLearnedPreviewCountText -WouldChange 1 -Total 2 | Should -BeExactly '1 game would change. 1 game is left alone (D = Details).'
            Get-TpmLearnedPreviewCountText -WouldChange 2 -Total 2 | Should -BeExactly '2 games would change. 0 games are left alone (D = Details).'
        }
    }
}

Describe 'Step 3: keys shown as the player knows them' {
    It 'shows <Name> as <Shown>' -ForEach @(
        @{ Name = 'D1'; Shown = '1' }, @{ Name = 'D0'; Shown = '0' }, @{ Name = 'LControlKey'; Shown = 'Left Ctrl' }, @{ Name = 'LeftControl'; Shown = 'Left Ctrl' }
        @{ Name = 'LMenu'; Shown = 'Left Alt' }, @{ Name = 'LeftAlt'; Shown = 'Left Alt' }, @{ Name = 'LShiftKey'; Shown = 'Left Shift' }, @{ Name = 'RControlKey'; Shown = 'Right Ctrl' }
        @{ Name = 'Return'; Shown = 'Enter' }, @{ Name = 'Up'; Shown = 'Up arrow' }, @{ Name = '110'; Shown = 'Down arrow' }, @{ Name = 'NumPad3'; Shown = 'Numpad 3' }
        @{ Name = 'F10'; Shown = 'F10' }, @{ Name = 'Space'; Shown = 'Space' }, @{ Name = 'A'; Shown = 'A' }
    ) {
        Get-TpmKeyDisplayName -Name $Name | Should -BeExactly $Shown
        Get-TpmKeyDisplayName -Name '' | Should -BeExactly ''
    }

    It 'a DirectInput game''s Details lines say "1" and "Left Ctrl", and a change names both keys the way the player does' {
        $path = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls @(@('Start', 'P1ButtonStart', 'empty'), @('Button 1', 'P1Button1', 'empty'), @('Button 2', 'P1Button2', 'key:76:LeftControl'), @('Button 3', 'P1Button3', 'key:77:A'))
        $keys = @{ 'P1ButtonStart|None' = '1'; 'P1Button1|None' = 'Left Ctrl'; 'P1Button2|None' = 'Space'; 'P1Button3|None' = 'Left Alt' }
        $lines = (Invoke-FuApply -Path $path -Keys $keys -Policy Replace).StillNeeds
        $lines | Should -Contain 'Start: add 1.'
        $lines | Should -Contain 'Button 1: add Left Ctrl.'
        $lines | Should -Contain 'Button 2: change Left Ctrl to Space.'
        $lines | Should -Contain 'Button 3: change A to Left Alt.'
        ($lines -join ' ') | Should -Not -Match 'D1|LControlKey|LeftControl|LMenu'
    }

    It 'a RawInput game''s Details lines say the same words' {
        $path = New-FuGame -Api RawInput -Dir $script:Dir -GameDir $script:Game -Name 'RawGame' -Controls @(@('Start', 'P1ButtonStart', 'empty'), @('Button 1', 'P1Button1', 'raw:LControlKey'), @('Button 2', 'P1Button2', 'raw:D2'))
        $keys = @{ 'P1ButtonStart|None' = '1'; 'P1Button1|None' = 'A'; 'P1Button2|None' = 'Left Alt' }
        $lines = (Invoke-FuApply -Path $path -Keys $keys -Policy Replace).StillNeeds
        $lines | Should -Contain 'Start: add 1.'
        $lines | Should -Contain 'Button 1: change Left Ctrl to A.'
        $lines | Should -Contain 'Button 2: change 2 to Left Alt.'
    }

    It 'a key TeknoParrot Manager cannot write in a DirectInput game is named the way the player knows it' {
        $path = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'Toshinden2' -Controls @(@('Start', 'P1ButtonStart', 'empty'), @('Service', 'Service1', 'empty'))
        $result = Invoke-FuApply -Path $path -Keys @{ 'Service1|None' = 'Right Ctrl' }
        (@($result.Slots | Where-Object { $_.Label -eq 'Service' -and $_.Outcome -eq 'Unknown' })[0]).Reason | Should -Match "^Right Ctrl could not be added to Service: "
    }
}

Describe 'Step 4: letter answers that could not be saved' {
    It 'takes this call''s answers back off the cabinet object, keeps older ones, and a later plan does not use them' {
        $pokken = @(@('Start', 'PokkenButtonStart', 'empty'), @('Button A', 'PokkenButtonA', 'empty'), @('Button B', 'PokkenButtonB', 'empty'), @('Button X', 'PokkenButtonX', 'empty'))
        $keys = @{ 'P1ButtonStart|None' = '1'; 'P1Button1|None' = 'Left Ctrl'; 'P1Button2|None' = 'Left Alt'; 'P1Button3|None' = 'Space' }
        $path = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $pokken
        $preview = Invoke-FuApply -Path $path -Keys $keys -Arrangement @{ 'PokkenButtonB|None' = 'P1Button3' }
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $script:Root 'Controls')
        Set-TpmCabinetArrangement -State $cabinet -Mapping 'PokkenButtonB|None' -Control 'P1Button3'
        $script:Answers = New-Object System.Collections.Queue
        foreach ($answer in @('2', '')) { $script:Answers.Enqueue($answer) }
        Mock Read-HostSafe { $script:Answers.Dequeue() }
        Mock Save-TpmCabinetState { throw 'The disk is full.' }
        Mock Write-TpmWarning { [void]$script:Said.Add([string]$Text) }
        Read-TpmButtonArrangement -Results @($preview) -Cabinet $cabinet -Keys $keys -StateRoot (Join-Path $script:Root 'Controls') | Should -BeFalse
        ($script:Said -join "`n") | Should -Match 'could not save your button answers\. They are not used this time\.'
        $now = Get-TpmCabinetArrangement -State $cabinet
        $now.ContainsKey('PokkenButtonA|None') | Should -BeFalse
        $now['PokkenButtonB|None'] | Should -Be 'P1Button3'
        $result = Invoke-FuApply -Path $path -Keys $keys -Arrangement $now
        (@($result.Slots | Where-Object { $_.Label -eq 'Button A' })[0]).Outcome | Should -Not -Be 'Planned'
        (@($result.Slots | Where-Object { $_.Label -eq 'Button B' })[0]).Outcome | Should -Be 'Planned'
    }
}

Describe 'Step 5: the controller capability contract is approved' {
    It 'says it is approved for TPM 1.0 by the owner, and no longer a draft' {
        $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\docs\architecture\CONTROLLER_CAPABILITY_CONTRACT.md'))
        $text | Should -Match '(?m)^Status: approved for TPM 1\.0 \(owner, 2026-12-07\)\. '
        $text | Should -Not -Match 'draft for review'
    }
}

Describe 'Step 6 (#306): games whose controls come from the game''s own list' {
    BeforeEach {
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $script:Root }
        Save-TpmBaseline -StateDir $script:Root -Baseline (New-TpmBaseline -Preset 'Xbox')
        $script:PathD = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name 'DerivedGame' -Controls @(@('Coin 1', 'Coin1', 'empty'), @('Start', 'P1ButtonStart', 'empty'), @('Button 1', 'P1Button1', 'empty'))
        $script:Asked = New-Object System.Collections.Generic.List[string]
        $script:DerivedAnswer = 'A'
        $script:PadReplies = New-Object System.Collections.Queue
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $script:PathD }
        Mock Invoke-TpmProgressGroup { & $Action }
        Mock Read-TpmChoice {
            [void]$script:Asked.Add([string]$Prompt)
            if ($Choices -contains 'S' -and $Choices -contains 'C') { $script:DerivedAnswer }
            elseif ($Choices -contains 'X') { 'X' }
            else { '2' }
        }
        Mock Read-TpmNumberedListChoice { $script:PadReplies.Dequeue() }
        Mock Read-TpmYesNo { if ($Prompt -like '*Set up*now*' -or $Prompt -like '*Switch this game*' -or $Prompt -like '*Set the pad button*') { 'Y' } else { 'N' } }
    }
    AfterEach { $script:TpmOwnedLayout = $null }

    It 'lists a game with controls read from its own list, with the plain line and A as the default' {
        $result = Invoke-TpmBaselineApply -UserProfilesDir $script:Dir -ProfilePath $script:PathD -GameProfilesDir $script:Game -Layout @(Get-TpmBaselineLayout -Baseline (New-TpmBaseline -Preset 'Xbox')) -DryRun $true -StateRoot (Join-Path $script:Root 'Controls')
        $result.Plan.Source | Should -BeExactly 'Derived'
        $result.Status | Should -Be 'WouldChange'
        Mock Read-TpmChoice { $Default }
        $asked = Read-TpmDerivedGameAnswer -Result $result -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root -Layout @()
        $asked.Answer | Should -BeExactly 'A'
        $script:Said | Should -Contain ($result.Title + ': controls come from the game''s own list. Nobody has checked them yet.')
        Should -Invoke Read-TpmChoice -Times 1 -Exactly -ParameterFilter { $Prompt -like '*A = use them, C = change a button first, S = skip this game*' -and $Default -eq 'A' }
    }

    It 'does not ask about a game with reviewed controls' {
        Mock Read-TpmChoice { throw 'A reviewed game must not be asked.' }
        $reviewed = [pscustomobject]@{ Status = 'WouldChange'; Code = 'abc'; Title = 'abc'; Path = 'x.xml'; Plan = [pscustomobject]@{ Source = 'Reviewed' } }
        $asked = Read-TpmDerivedGameAnswer -Result $reviewed -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root -Layout @()
        $asked.Answer | Should -BeExactly 'A'
        $asked.Result | Should -Be $reviewed
        $script:Said.Count | Should -Be 0
    }

    It 'S leaves the game file byte for byte as it was and the save asks for nothing' {
        $script:DerivedAnswer = 'S'
        $before = Get-FuBytes $script:PathD
        Invoke-TpmBaselineScreen -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root | Out-Null
        $script:Said | Should -Contain 'Nothing was approved. Nothing changed.'
        Get-FuBytes $script:PathD | Should -BeExactly $before
        Should -Invoke Read-TpmYesNo -Times 0 -Exactly -ParameterFilter { $Prompt -like '*Set up*now*' }
    }

    It 'A uses the controls from the game''s own list' {
        Invoke-TpmBaselineScreen -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root | Out-Null
        $doc = Read-Xml $script:PathD
        $coin = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'Coin1' })[0]
        $coin.SelectSingleNode('XInputButton/ButtonCode') | Should -Not -BeNullOrEmpty
    }

    It 'C opens the by-hand screen for that game, and the button the player chose is kept as the player''s own on the next apply' {
        $script:DerivedAnswer = 'C'
        foreach ($reply in @(1, 0, -1)) { $script:PadReplies.Enqueue($reply) }
        $chosen = [int]@((Get-TpmPadButtons).Values)[0]
        Invoke-TpmBaselineScreen -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root | Out-Null
        $coin = @(Get-ButtonNodes (Read-Xml $script:PathD) | Where-Object { $_.InputMapping -eq 'Coin1' })[0]
        ([int]$coin.SelectSingleNode('XInputButton/ButtonCode').InnerText -band 0xffff) | Should -Be $chosen
        Get-TpmOwnControl -Own (Read-TpmOwnControls -StateRoot (Join-Path $script:Root 'Controls')) -Game 'DerivedGame' -Control 'Coin1' | Should -Not -BeNullOrEmpty
        $again = Invoke-TpmBaselineApply -UserProfilesDir $script:Dir -ProfilePath $script:PathD -GameProfilesDir $script:Game -Layout @(Get-TpmBaselineLayout -Baseline (New-TpmBaseline -Preset 'Xbox')) -DryRun $true -StateRoot (Join-Path $script:Root 'Controls')
        $again.Own | Should -Be 1
    }
}
}
