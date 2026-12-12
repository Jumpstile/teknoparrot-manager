#Requires -Module Pester

# Learned cabinet keys are matched to a game's controls by what the control MEANS (Player 1 Up, Button 1, Start, Card), not by its raw
# mapping id. What a user sees or loses: Pokken, Chrono Regalia and dbzenkai get their keys in the right controls, a game that reuses
# an id for something else (TempleRun) never gets the wrong key, a lettered button or an unknown control is left alone with a reason,
# the card button is only ever the key the player chose, the controls report counts honestly, and every skip has its reason in the log.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# What this CANNOT prove: that TeknoParrotUI reads the saved keys or that a cabinet button presses them in a game.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Controller meaning tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:MeaningFunctionFile = Join-Path $TestDrive 'tpm-meaning-functions.ps1'
    [System.IO.File]::WriteAllText($script:MeaningFunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:MeaningFunctionFile
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    # Current TeknoParrotUI entries carry extra HideWith* children; an empty slot is still empty.
    $script:HideXml = '<HideWithDirectInput>false</HideWithDirectInput><HideWithXInput>false</HideWithXInput><HideWithRawInput>false</HideWithRawInput><HideWithRawInputTrackball>false</HideWithRawInputTrackball><HideWithKeyboardForAxis>false</HideWithKeyboardForAxis><HideWithoutProMode>false</HideWithoutProMode>'

    # Controls: @(Label, Mapping, BoundKey). A BoundKey (RawInput enum name) means the player's file already has a keyboard key there.
    function script:New-MeaningGame {
        param([string]$Dir, [string]$GameDir, [string]$Name, [object[]]$Controls)
        $wrap = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>{0}</FieldValue><FieldOptions><string>RawInput</string><string>XInput</string></FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{1}</JoystickButtons></GameProfile>'
        $template = ($Controls | ForEach-Object { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml }) -join ''
        $saved = ($Controls | ForEach-Object {
            if ($_[2]) { '<JoystickButtons><ButtonName>{0}</ButtonName><RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><MouseButton>None</MouseButton><KeyboardKey>{2}</KeyboardKey></RawInputButton><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindNameXi></BindNameXi><BindNameRi> {2}</BindNameRi><BindName></BindName>{3}</JoystickButtons>' -f $_[0], $_[1], $_[2], $script:HideXml }
            else { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType><BindName></BindName>{2}</JoystickButtons>' -f $_[0], $_[1], $script:HideXml }
        }) -join ''
        [System.IO.File]::WriteAllText((Join-Path $GameDir ($Name + '.xml')), ($wrap -f 'RawInput', $template), (New-Object System.Text.UTF8Encoding $false))
        $path = Join-Path $Dir ($Name + '.xml')
        [System.IO.File]::WriteAllText($path, ($wrap -f 'RawInput', $saved), (New-Object System.Text.UTF8Encoding $false))
        return $path
    }

    function script:Invoke-MeaningApply {
        param([string]$Path, [hashtable]$Keys, [string]$Policy = 'Fill', [switch]$Save)
        $apply = @{ UserProfilesDir = $script:Dir; ProfilePath = $Path; GameProfilesDir = $script:Game; StateRoot = $script:Root; Layout = @(); LearnedPolicy = $Policy; LearnedKeys = $Keys }
        $preview = Invoke-TpmBaselineApply @apply
        if ($Save) { return (Invoke-TpmBaselineApply @apply -ExpectedSignature $preview.Signature -DryRun $false) }
        return $preview
    }
    function script:Get-MeaningNode { param($Doc, [string]$Mapping) return @(Get-ButtonNodes $Doc | Where-Object { $_.InputMapping -eq $Mapping })[0] }
    function script:Get-MeaningKey { param($Doc, [string]$Mapping) $n = (Get-MeaningNode $Doc $Mapping).SelectSingleNode('RawInputButton/KeyboardKey'); if ($n) { $n.InnerText } else { '' } }

    # The cabinet keys the player learned (cabinet id plus "|None", the way the apply reads them).
    $script:LearnedKeys = { param([switch]$NoCard) $k = @{ 'P1ButtonStart|None' = '1'; 'P1ButtonUp|None' = 'Up arrow'; 'P1ButtonDown|None' = 'Down arrow'; 'P1ButtonLeft|None' = 'Left arrow'; 'P1ButtonRight|None' = 'Right arrow'
        'P1Button1|None' = 'Left Ctrl'; 'P1Button2|None' = 'Left Alt'; 'P1Button3|None' = 'Space'; 'P1Button5|None' = 'Z'; 'Test|None' = 'F12'; 'Service1|None' = 'F1'; 'Coin1|None' = '5'; 'P2ButtonStart|None' = '2'
        }; if (-not $NoCard) { $k['Card|None'] = 'C' }; $k }
}

Describe 'Get-TpmLearnedControlMeaning' {
    It 'reads <Label> on <Mapping> as <Expected>' -ForEach @(
        @{ Mapping = 'PokkenButtonStart'; Label = 'Start'; Expected = 'P1ButtonStart' }
        @{ Mapping = 'PokkenButtonUp'; Label = 'Up'; Expected = 'P1ButtonUp' }
        @{ Mapping = 'PokkenButtonRight'; Label = 'Right'; Expected = 'P1ButtonRight' }
        @{ Mapping = 'ExtensionOne13'; Label = 'Insert Card'; Expected = 'Card' }
        @{ Mapping = 'ExtensionOne13'; Label = 'Insert AIME Card'; Expected = 'Card' }
        @{ Mapping = 'ExtensionOne13'; Label = 'Card'; Expected = 'Card' }
        @{ Mapping = 'P1Button1'; Label = 'Button A'; Expected = 'P1Button1' }
        @{ Mapping = 'ExtensionOne27'; Label = 'Player 1 Button 5'; Expected = 'P1Button5' }
        @{ Mapping = 'P2ButtonStart'; Label = 'P1 Button 3'; Expected = 'P1Button3' }
        @{ Mapping = 'P1Button1'; Label = 'Player 1 Up'; Expected = 'P1ButtonUp' }
        @{ Mapping = 'P1Button1'; Label = 'Button 1'; Expected = 'P1Button1' }
        @{ Mapping = 'P1Button3'; Label = 'Punch'; Expected = 'P1Button3' }
        @{ Mapping = 'P1ButtonUp'; Label = 'Menu Up'; Expected = 'P1ButtonUp' }
        @{ Mapping = 'P1Button2'; Label = 'Coin 2'; Expected = 'Coin2' }
        @{ Mapping = 'Coin1'; Label = 'Coin'; Expected = 'Coin1' }
        @{ Mapping = 'P2Button1'; Label = 'Start'; Expected = 'P2ButtonStart' }
        @{ Mapping = 'Service2'; Label = 'P2 Service'; Expected = 'Service1' }
        @{ Mapping = 'Test'; Label = 'Test'; Expected = 'Test' }
    ) {
        Get-TpmLearnedControlMeaning -Mapping $Mapping -Label $Label | Should -BeExactly $Expected
    }

    It 'says nothing for <Label> on <Mapping>: no suffix match, no lettered button turned into a numbered one, no guess' -ForEach @(
        @{ Mapping = 'PokkenButtonA'; Label = 'Button A' }
        @{ Mapping = 'PokkenButtonL'; Label = 'Left Punch' }
        @{ Mapping = 'ExtensionOne5'; Label = 'Backup' }
        @{ Mapping = 'ExtensionOne6'; Label = 'Pickup' }
        @{ Mapping = 'ExtensionOne7'; Label = 'Drop Down' }
        @{ Mapping = 'ExtensionOne13'; Label = 'Boost' }
        @{ Mapping = 'ExtensionOne14'; Label = 'Player Card Reader Status' }
        @{ Mapping = 'ExtensionOne15'; Label = 'Eject Card' }
        @{ Mapping = 'ExtensionOne16'; Label = 'Read Card' }
    ) {
        Get-TpmLearnedControlMeaning -Mapping $Mapping -Label $Label | Should -BeExactly ''
    }

    It 'a bare Start on a Coin id is not turned into Player 1 Start; the id keeps its own meaning' {
        Get-TpmLearnedControlMeaning -Mapping 'Coin2' -Label 'Start' | Should -BeExactly 'Coin2'
        Get-TpmLearnedControlMeaning -Mapping 'Coin2' -Label 'Start' -LabelOnly | Should -BeExactly ''
    }

    It '-LabelOnly ignores the id, so a direction slot with another name is not called a plain direction' {
        Get-TpmLearnedControlMeaning -Mapping 'P1ButtonUp' -Label 'Menu Up' -LabelOnly | Should -BeExactly ''
        Get-TpmLearnedControlMeaning -Mapping 'P1ButtonUp' -Label 'Up' -LabelOnly | Should -BeExactly 'P1ButtonUp'
    }

    It 'a gear word is never a cabinet slot, whatever id it sits on; Card In/Out is the Card slot and no other TPSystem label is' -ForEach @(
        @{ Mapping = 'P2ButtonUp'; Label = 'Gear 1'; Expected = '' }
        @{ Mapping = 'P2Button3'; Label = 'Gear 6'; Expected = '' }
        @{ Mapping = 'P2ButtonLeft'; Label = 'Neutral'; Expected = '' }
        @{ Mapping = 'P1Button5'; Label = 'Shift Down'; Expected = '' }
        @{ Mapping = 'P1Button6'; Label = 'Shift Up'; Expected = '' }
        @{ Mapping = 'P2ButtonRight'; Label = 'Shifter'; Expected = '' }
        @{ Mapping = 'TPSystem1'; Label = 'Card In/Out'; Expected = 'Card' }
        @{ Mapping = 'TPSystem1'; Label = 'Player 1 Card In/Out'; Expected = 'Card' }
        @{ Mapping = 'TPSystem2'; Label = 'Volume Up'; Expected = '' }
        @{ Mapping = 'TPSystem3'; Label = 'Menu'; Expected = '' }
    ) {
        Get-TpmLearnedControlMeaning -Mapping $Mapping -Label $Label | Should -BeExactly $Expected
    }
}

Describe 'Learned keys by meaning' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Write-Log {}
        $script:Pokken = @(
            @('Test', 'Test', 'F12'), @('Service 1', 'Service1', 'F1'), @('Coin 1', 'Coin1', 'D5'),
            @('Start', 'PokkenButtonStart', $null), @('Insert Card', 'ExtensionOne13', $null),
            @('Up', 'PokkenButtonUp', $null), @('Down', 'PokkenButtonDown', $null), @('Left', 'PokkenButtonLeft', $null), @('Right', 'PokkenButtonRight', $null),
            @('Button B', 'PokkenButtonB', $null), @('Button A', 'PokkenButtonA', $null), @('Button Y', 'PokkenButtonY', $null),
            @('Button X', 'PokkenButtonX', $null), @('Button L', 'PokkenButtonL', $null), @('Button R', 'PokkenButtonR', $null)
        )
    }

    It 'a learned save that fails for another reason shows that reason, not the TeknoParrotUI advice' {
        # Mutation: the old "Close TeknoParrotUI" text for every failure hides the real reason.
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Verified = $false; Path = '' } }
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'Failed'
        $result.Reason | Should -Be 'The safety backup could not be verified.'
    }

    It 'Pokken: start, the four directions and the card button are filled; lettered buttons are left alone with a reason; set controls stay byte for byte' {
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'PokkenLike' -Controls $script:Pokken
        $before = Read-Xml $path
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        Get-MeaningKey $doc 'PokkenButtonStart' | Should -Be 'D1'
        Get-MeaningKey $doc 'PokkenButtonUp' | Should -Be 'Up'
        Get-MeaningKey $doc 'PokkenButtonDown' | Should -Be 'Down'
        Get-MeaningKey $doc 'PokkenButtonLeft' | Should -Be 'Left'
        Get-MeaningKey $doc 'PokkenButtonRight' | Should -Be 'Right'
        Get-MeaningKey $doc 'ExtensionOne13' | Should -Be 'C'
        foreach ($mapping in @('Test', 'Service1', 'Coin1')) { (Get-MeaningNode $doc $mapping).OuterXml | Should -BeExactly (Get-MeaningNode $before $mapping).OuterXml }
        # A lettered button is never given Button 1's key, and the learned Button 1 / Button 2 keys are written nowhere.
        foreach ($mapping in @('PokkenButtonA', 'PokkenButtonB', 'PokkenButtonX', 'PokkenButtonY', 'PokkenButtonL', 'PokkenButtonR')) {
            (Get-MeaningNode $doc $mapping).OuterXml | Should -BeExactly (Get-MeaningNode $before $mapping).OuterXml
            $slot = @($result.Slots | Where-Object { $_.Label -like "Button $($mapping.Substring($mapping.Length - 1))" })[0]
            $slot.Outcome | Should -Be 'Unknown'
            $slot.Reason | Should -Match 'does not know which of your buttons'
        }
        $keysWritten = @(Get-ButtonNodes $doc | ForEach-Object { $_.SelectSingleNode('RawInputButton/KeyboardKey') } | Where-Object { $_ } | ForEach-Object { $_.InnerText })
        $keysWritten | Should -Not -Contain 'LControlKey'
        $keysWritten | Should -Not -Contain 'LMenu'
        @($result.Slots | Where-Object Outcome -eq 'Changed').Count | Should -Be 6
    }

    It 'Chrono Regalia: the card control is filled only with the key the player chose, and says so when the card button was skipped' {
        $controls = @(@('Test', 'Test', 'F12'), @('Service', 'Service1', 'F1'), @('Coin', 'Coin1', 'D5'), @('Insert AIME Card', 'ExtensionOne13', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'ChronoLike' -Controls $controls
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        $skipped = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys -NoCard) -Save
        $skipped.Status | Should -Be 'NoChange'
        $card = @($skipped.Slots | Where-Object Meaning -ceq 'Card')[0]
        $card.Reason | Should -Match '^Card button not set'
        $card.Outcome | Should -Be 'Skipped'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
        $counts = Get-TpmControlSlotCounts -Slots $skipped.Slots
        ($counts.Bound, $counts.Unbound, $counts.Total) -join ',' | Should -Be '3,1,4'
        Get-TpmControlSlotSummary -Counts $counts | Should -Be '3 of 4 set'

        $set = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $set.Status | Should -Be 'Changed'
        Get-MeaningKey (Read-Xml $path) 'ExtensionOne13' | Should -Be 'C'
        Get-TpmControlSlotSummary -Counts (Get-TpmControlSlotCounts -Slots $set.Slots) | Should -Be 'all 4 set'
    }

    It 'a game with no card control gets no card key and the result says the control is not in this game' {
        $controls = @(@('Test', 'Test', 'F12'), @('Start', 'P1ButtonStart', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'NoCardGame' -Controls $controls
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'Changed'
        $result.StillNeeds | Should -Contain 'Card: not in this game.'
        @($result.Slots | Where-Object { $_.Meaning -ceq 'Card' })[0].Outcome | Should -Be 'Absent'
        @(Get-ButtonNodes (Read-Xml $path) | ForEach-Object { $_.SelectSingleNode('RawInputButton/KeyboardKey') } | Where-Object { $_ -and $_.InnerText -ceq 'C' }).Count | Should -Be 0
    }

    It 'dbzenkai: controls on ExtensionOne ids are filled by their words, and a P2 id named P1 Button 3 gets the Button 3 key' {
        $controls = @(@('Test', 'Test', 'F12'), @('Player 1 Button 5', 'ExtensionOne27', $null), @('P1 Button 3', 'P2ButtonStart', $null), @('Player 1 Start', 'ExtensionOne5', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'DbzLike' -Controls $controls
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        Get-MeaningKey $doc 'ExtensionOne27' | Should -Be 'Z'
        Get-MeaningKey $doc 'P2ButtonStart' | Should -Be 'Space'
        Get-MeaningKey $doc 'ExtensionOne5' | Should -Be 'D1'
    }

    It 'TempleRun: a "Player 1 Up" slot on P1Button1 gets the Up key and never the Button 1 key' {
        $controls = @(@('Test', 'Test', 'F12'), @('Player 1 Up', 'P1Button1', $null), @('Player 1 Down', 'P1Button2', $null), @('Player 1 Left', 'P1Button3', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'TempleLike' -Controls $controls
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        Get-MeaningKey $doc 'P1Button1' | Should -Be 'Up'
        Get-MeaningKey $doc 'P1Button2' | Should -Be 'Down'
        Get-MeaningKey $doc 'P1Button3' | Should -Be 'Left'
        @(Get-ButtonNodes $doc | ForEach-Object { $_.SelectSingleNode('RawInputButton/KeyboardKey') } | Where-Object { $_ } | ForEach-Object { $_.InnerText }) | Should -Not -Contain 'LControlKey'
        $result.StillNeeds | Should -Contain 'P1Button1: not in this game.'
    }

    It 'two controls with the same meaning are both left alone' {
        $controls = @(@('Test', 'Test', 'F12'), @('Start', 'P1ButtonStart', $null), @('Player 1 Start', 'ExtensionOne5', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'TwoStarts' -Controls $controls
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'NoChange'
        @($result.Slots | Where-Object { $_.Outcome -eq 'Unknown' -and $_.Reason -match 'could not match one control' }).Count | Should -Be 2
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
    }

    It 'WMMT shape: gear controls on player 2 and P1Button5/6 ids get no learned key and are never player 2 buttons; the card control is set' {
        $controls = @(@('Test', 'Test', 'F12'), @('Coin', 'Coin1', 'D5'), @('Gear 1', 'P2ButtonUp', $null), @('Gear 2', 'P2ButtonDown', $null), @('Neutral', 'P2Button1', $null),
            @('Shift Down', 'P1Button5', $null), @('Shift Up', 'P1Button6', $null), @('Card In/Out', 'TPSystem1', $null), @('Volume Up', 'TPSystem2', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'GearLike' -Controls $controls
        $keys = & $script:LearnedKeys
        $keys['P2ButtonUp|None'] = 'W'; $keys['P2ButtonDown|None'] = 'S'; $keys['P2Button1|None'] = 'Q'; $keys['P1Button6|None'] = 'X'
        $before = Read-Xml $path
        $result = Invoke-MeaningApply -Path $path -Keys $keys -Save
        $result.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        foreach ($mapping in @('P2ButtonUp', 'P2ButtonDown', 'P2Button1', 'P1Button5', 'P1Button6', 'TPSystem2')) { (Get-MeaningNode $doc $mapping).OuterXml | Should -BeExactly (Get-MeaningNode $before $mapping).OuterXml }
        Get-MeaningKey $doc 'TPSystem1' | Should -Be 'C'
        foreach ($label in @('Gear 1', 'Gear 2', 'Neutral', 'Shift Down', 'Shift Up')) {
            $slot = @($result.Slots | Where-Object Label -ceq $label)[0]
            $slot.Outcome | Should -Be 'Skipped'
            $slot.Meaning | Should -BeExactly ''
            $slot.Reason | Should -Match 'is a gear'
        }
        @(Get-TpmControlMeanings -Nodes @(Get-ButtonNodes $doc)).Meaning.Values | Where-Object { $_ -cmatch '^P2' } | Should -BeNullOrEmpty
    }

    It 'two Card In/Out controls (Ghost Squad style) are both left alone' {
        $controls = @(@('Test', 'Test', 'F12'), @('Player 1 Card In/Out', 'TPSystem1', $null), @('Player 2 Card In/Out', 'TPSystem2', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'TwoCards' -Controls $controls
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'NoChange'
        @($result.Slots | Where-Object { $_.Outcome -eq 'Unknown' -and $_.Reason -match 'could not match one control' }).Count | Should -Be 2
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
    }

    It 'a current-format empty slot (extra HideWith* children) is filled, but a slot with an empty binding element is not' {
        $controls = @(@('Test', 'Test', 'F12'), @('Start', 'P1ButtonStart', $null), @('Player 1 Up', 'P1ButtonUp', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'EmptyGame' -Controls $controls
        [IO.File]::WriteAllText($path, [IO.File]::ReadAllText($path).Replace('<ButtonName>Player 1 Up</ButtonName>', '<ButtonName>Player 1 Up</ButtonName><DirectInputButton></DirectInputButton>'))
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        $result.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        Get-MeaningKey $doc 'P1ButtonStart' | Should -Be 'D1'
        Get-MeaningKey $doc 'P1ButtonUp' | Should -Be ''
        (Get-MeaningNode $doc 'P1ButtonUp').SelectNodes('RawInputButton').Count | Should -Be 0
    }
}

Describe 'Learning the card button' {
    BeforeEach { Mock Write-TpmText {} }

    It 'asks in plain words, accepts "I do not use cards", and saves nothing for it' {
        $controls = @(Get-TpmCabinetControlList -Players 1 -Buttons 1 | Where-Object { $_.Control -in @('P1Button1', 'Card') })
        $script:asked = New-Object System.Collections.Generic.List[string]
        Mock Read-TpmYesNo { [void]$script:asked.Add($Prompt); 'N' }
        $result = Invoke-TpmLearnKeys -Controls $controls -ReadKey { 'Z' }
        $result.Keys['P1Button1'] | Should -Be 'Z'
        $result.Keys.Contains('Card') | Should -BeFalse
        $result.Skipped | Should -Contain 'the card button'
        ($script:asked -join ' ') | Should -Match 'Do you want a card button'
        ($script:asked -join ' ') | Should -Match 'If you do not use cards, answer No'
    }

    It 'saves the card key the player presses and never reuses another control''s key' {
        $controls = @(Get-TpmCabinetControlList -Players 1 -Buttons 1 | Where-Object { $_.Control -in @('P1Button1', 'Card') })
        Mock Read-TpmYesNo { 'Y' }
        Mock Read-TpmChoice { 'T' }
        $presses = New-Object System.Collections.Generic.Queue[string]
        foreach ($k in @('Z', 'Z', 'X')) { $presses.Enqueue($k) }
        $result = Invoke-TpmLearnKeys -Controls $controls -ReadKey { $presses.Dequeue() }
        $result.Keys['P1Button1'] | Should -Be 'Z'
        $result.Keys['Card'] | Should -Be 'X'
    }

    It 'shows the card key among the saved cabinet controls and "not learned" when it was skipped' {
        $state = Read-TpmCabinetState -StateRoot (Join-Path $TestDrive 'cabinet-card')
        (Get-TpmLearnedControlLines -Cabinet $state) -join "`n" | Should -Match 'Card button: not set'
        Set-TpmCabinetKeys -State $state -Keys @{ Card = @{ Key = 'C'; Source = 'PressedByPlayer' } }
        (Get-TpmLearnedControlLines -Cabinet $state) -join "`n" | Should -Match 'Card button: keyboard key C'
    }
}

Describe 'Control counts and the controls report' {
    It 'counts bound, unbound, absent, refused, failed and unverified separately; a shared key counts once per slot' {
        $slots = @(
            (New-TpmControlSlotResult -Outcome 'Kept' -Binding 'Bound'), (New-TpmControlSlotResult -Outcome 'AlreadyMatches' -Binding 'Bound'), (New-TpmControlSlotResult -Outcome 'Changed' -Binding 'Bound'),
            (New-TpmControlSlotResult -Outcome 'Skipped'), (New-TpmControlSlotResult -Outcome 'Refused'), (New-TpmControlSlotResult -Outcome 'Failed'),
            (New-TpmControlSlotResult -Outcome 'Unknown'), (New-TpmControlSlotResult -Outcome 'Kept' -Binding 'Unverified'), (New-TpmControlSlotResult -Outcome 'Absent')
        )
        $c = Get-TpmControlSlotCounts -Slots $slots
        ($c.Bound, $c.Unbound, $c.Absent, $c.Refused, $c.Failed, $c.Unverified, $c.Total) -join ',' | Should -Be '3,1,1,1,1,2,8'
        Get-TpmControlSlotSummary -Counts $c | Should -Be '3 of 8 set'
        Get-TpmControlSlotCountText -Counts $c | Should -Be '1 left alone, 1 failed, 2 could not be checked, 1 not in this game'
    }

    It 'says "all 4 set" for 4 of 4 and "lists no controls" for 0 of 0, never partial or no controls set' {
        $four = Get-TpmControlSlotCounts -Slots @(1..4 | ForEach-Object { New-TpmControlSlotResult -Outcome 'Kept' -Binding 'Bound' })
        Get-TpmControlSlotSummary -Counts $four | Should -Be 'all 4 set'
        Get-TpmControlSlotSummary -Counts (Get-TpmControlSlotCounts -Slots @()) | Should -Be 'lists no controls'
        Get-TpmControlSlotSummary -Counts (Get-TpmControlSlotCounts -Slots @(New-TpmControlSlotResult -Outcome 'Kept')) | Should -Be 'none of 1 set'
    }

    It 'the report and the apply count the same profile the same way, and the report says "card button not set"' {
        $root = Join-Path $TestDrive ('rep-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $dir = Join-Path $root 'UserProfiles'; $game = Join-Path $root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($dir); [void][System.IO.Directory]::CreateDirectory($game)
        $script:Dir = $dir; $script:Game = $game; $script:Root = $root
        $pokken = @(@('Test', 'Test', 'F12'), @('Service 1', 'Service1', 'F1'), @('Coin 1', 'Coin1', 'F1'), @('Start', 'PokkenButtonStart', $null), @('Insert Card', 'ExtensionOne13', $null),
            @('Up', 'PokkenButtonUp', $null), @('Button A', 'PokkenButtonA', $null))
        $pokkenPath = New-MeaningGame -Dir $dir -GameDir $game -Name 'PokkenLike' -Controls $pokken
        $fourPath = New-MeaningGame -Dir $dir -GameDir $game -Name 'FourBound' -Controls @(@('Test', 'Test', 'F12'), @('Service', 'Service1', 'F1'), @('Coin', 'Coin1', 'D5'), @('Start', 'P1ButtonStart', 'D1'))
        $nonePath = Join-Path $dir 'Quakelike.xml'
        [IO.File]::WriteAllText($nonePath, '<?xml version="1.0" encoding="utf-8"?><GameProfile><JoystickButtons></JoystickButtons></GameProfile>')
        Mock Write-Log {}
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath @($pokkenPath, $fourPath, $nonePath) }
        $out = Join-Path $root 'controls.txt'
        $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $root 'Controls')
        Write-ControlsStatus -userProfilesDir $dir -outputPath $out -RunId 'r1' -Cabinet $cabinet | Should -Be 3
        $text = [IO.File]::ReadAllText($out)
        $text | Should -Match '(?m)^\s+FourBound\s+all 4 set\s*$'
        $text | Should -Match '(?m)^\s+Quakelike\s+lists no controls\s*$'
        $text | Should -Not -Match '(?i)\bpartial\b|no controls set|/\d+ bound'
        $text | Should -Match '(?m)^\s+PokkenLike\s+3 of 7 set'
        $text | Should -Match '(?m)^\s+card button not set\s*$'
        # The apply sees the same three set controls in the same game.
        $preview = Invoke-MeaningApply -Path $pokkenPath -Keys (& $script:LearnedKeys -NoCard)
        (Get-TpmControlSlotCounts -Slots $preview.Slots).Bound | Should -Be 3
        # Once a card key is saved, the report no longer says the card button is not set.
        Set-TpmCabinetKeys -State $cabinet -Keys @{ Card = @{ Key = 'C'; Source = 'PressedByPlayer' } }
        [void](Write-ControlsStatus -userProfilesDir $dir -outputPath $out -RunId 'r2' -Cabinet $cabinet)
        [IO.File]::ReadAllText($out) | Should -Not -Match 'card button not set'
    }
}

Describe 'Apply logging' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('log-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        $script:logged = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:logged.Add([string]$msg) }
    }

    It 'logs the game and the reason for every control that was not changed, with no device path' {
        $controls = @(@('Test', 'Test', 'F12'), @('Start', 'P1ButtonStart', $null), @('Button A', 'PokkenButtonA', $null), @('Insert Card', 'ExtensionOne13', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'LoggedGame' -Controls $controls
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys -NoCard)
        Write-TpmControlSlotLog -Result $result -Stage 'preview'
        $log = $script:logged -join "`n"
        $log | Should -Match 'CONTROLS preview: profile=LoggedGame api=RawInput status=WouldChange'
        $log | Should -Match 'control="Button A" outcome=Unknown reason=TeknoParrot Manager does not know which of your buttons this control is'
        $log | Should -Match 'control="Insert Card" outcome=Skipped reason=Card button not set'
        $log | Should -Match 'control="Start" outcome=Planned'
        $log | Should -Not -Match 'kbd'
    }

    It 'a refused game is one game line with the reason, and the saved stage shows what was read back' {
        $controls = @(@('Test', 'Test', 'F12'), @('Start', 'P1ButtonStart', $null))
        $path = New-MeaningGame -Dir $script:Dir -GameDir $script:Game -Name 'SavedGame' -Controls $controls
        $result = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Save
        Write-TpmControlSlotLog -Result $result -Stage 'saved'
        ($script:logged -join "`n") | Should -Match 'control="Start" outcome=Changed reason=Saved and read back'
        $script:logged.Clear()
        $refused = Invoke-MeaningApply -Path $path -Keys (& $script:LearnedKeys) -Policy 'Keep'
        Write-TpmControlSlotLog -Result $refused -Stage 'preview'
        @($script:logged | Where-Object { $_ -like 'CONTROLS preview:*reason=You chose to keep your game settings.*' }).Count | Should -Be 1
        @($script:logged | Where-Object { $_ -like 'CONTROLS slot:*' }).Count | Should -Be 0
    }

    It 'Write-TpmWarning puts the same text on the screen and in the log with its code' {
        Mock Write-TpmText { [void]$script:logged.Add('SCREEN ' + $Text) }
        Write-TpmWarning -Text 'Pokken Tournament: keys not confirmed. The new keys did not read back.' -Code 'CONTROLS' -ReasonCode 'Failed'
        $script:logged | Should -Contain 'SCREEN Pokken Tournament: keys not confirmed. The new keys did not read back.'
        $script:logged | Should -Contain 'WARN [CONTROLS] Failed: Pokken Tournament: keys not confirmed. The new keys did not read back.'
    }
}
