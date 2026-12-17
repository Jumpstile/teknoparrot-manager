#Requires -Module Pester

# Controller layout for player 1 (issues #200 and #306).
# What a user sees or loses: the layout they chose once fills free Xbox slots of a game, but only for controls the game's own
# file lists, only when the saved game settings are the same revision as that file, and never over an Xbox binding that is
# already there. Keyboard and arcade-encoder bindings are never touched, a game that has no Xbox setting or that TPM cannot
# check is left alone byte for byte, a preview changes nothing, a backup exists before anything is written, a saved file that
# does not check out leaves the old bytes in place, and Undo restores the exact bytes.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# What this CANNOT prove: that TeknoParrot reads the saved bindings and that a real controller presses them.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Controller starter tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:CtlFunctionFile = Join-Path $TestDrive 'tpm-ctl-functions.ps1'
    [System.IO.File]::WriteAllText($script:CtlFunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:CtlFunctionFile
    # The progress bar is not what these tests check, and its module is not loaded here.
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    $script:XiXml = '<XInputButton><IsLeftThumbX>false</IsLeftThumbX><IsRightThumbX>false</IsRightThumbX><IsLeftThumbY>false</IsLeftThumbY><IsRightThumbY>false</IsRightThumbY><IsAxisMinus>false</IsAxisMinus><IsLeftTrigger>false</IsLeftTrigger><IsRightTrigger>false</IsRightTrigger><ButtonCode>{0}</ButtonCode><IsButton>true</IsButton><ButtonIndex>0</ButtonIndex><XInputIndex>0</XInputIndex></XInputButton>'

    # The game's own file: what TeknoParrot ships. Nothing is bound in it.
    function script:New-CtlTemplate {
        param([string]$Dir, [string]$Name, [int]$Revision = 5, [string]$Options = '<string>DirectInput</string><string>XInput</string>', [string[]]$Omit = @(), [string]$Up = '', [switch]$Eight)
        $slots = @(
            @('Test', 'Test', ''), @('Coin', 'Coin1', ''), @('Start', 'P1ButtonStart', ''), @('Gun Trigger', 'P1Button1', ''), @('Missile', 'P1Button2', ''),
            @('P2 Start', 'P2ButtonStart', ''), @('Stick X', 'Analog0', '<AnalogType>AnalogJoystick</AnalogType>')
        ) | Where-Object { $Omit -notcontains $_[1] } | ForEach-Object { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping>{2}</JoystickButtons>' -f $_[0], $_[1], $_[2] }
        if ($Up) { $slots += '<JoystickButtons><ButtonName>' + $Up + '</ButtonName><InputMapping>P1ButtonUp</InputMapping></JoystickButtons>' }
        if ($Eight) { $slots += '<JoystickButtons><ButtonName>Button 7</ButtonName><InputMapping>P1Button7</InputMapping></JoystickButtons><JoystickButtons><ButtonName>Button 8</ButtonName><InputMapping>P1Button8</InputMapping></JoystickButtons>' }
        $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>{0}</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>DirectInput</FieldValue><FieldOptions>{1}</FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{2}</JoystickButtons></GameProfile>' -f $Revision, $Options, ($slots -join '')
        $path = Join-Path $Dir ($Name + '.xml')
        [System.IO.File]::WriteAllText($path, $xml, (New-Object System.Text.UTF8Encoding $false))
        return $path
    }

    # The player's saved settings for the same game: Coin has an Xbox binding and a keyboard key, Start a keyboard key,
    # Gun Trigger a DirectInput button, Missile nothing.
    function script:New-CtlProfile {
        param([string]$Dir, [string]$Name, [string]$Options = '<string>DirectInput</string><string>XInput</string>', [string]$Api = 'DirectInput', [int]$Revision = 5, [string]$CoinCode = '99', [string[]]$Omit = @(), [string]$Up = '', [switch]$Eight)
        $slots = @(
            ('<JoystickButtons><ButtonName>Test</ButtonName><InputMapping>Test</InputMapping></JoystickButtons>'),
            ('<JoystickButtons><ButtonName>Coin</ButtonName>{0}<RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><KeyboardKey>D5</KeyboardKey></RawInputButton><InputMapping>Coin1</InputMapping></JoystickButtons>' -f ($script:XiXml -f $CoinCode)),
            ('<JoystickButtons><ButtonName>Start</ButtonName><RawInputButton><DevicePath>kbd</DevicePath><DeviceType>Keyboard</DeviceType><KeyboardKey>D1</KeyboardKey></RawInputButton><InputMapping>P1ButtonStart</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'),
            ('<JoystickButtons><ButtonName>Gun Trigger</ButtonName><DirectInputButton><Button>7</Button></DirectInputButton><InputMapping>P1Button1</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'),
            ('<JoystickButtons><ButtonName>Missile</ButtonName><InputMapping>P1Button2</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'),
            ('<JoystickButtons><ButtonName>P2 Start</ButtonName><InputMapping>P2ButtonStart</InputMapping></JoystickButtons>'),
            ('<JoystickButtons><ButtonName>Stick X</ButtonName><InputMapping>Analog0</InputMapping><AnalogType>AnalogJoystick</AnalogType></JoystickButtons>')
            $(if ($Up) { '<JoystickButtons><ButtonName>' + $Up + '</ButtonName><InputMapping>P1ButtonUp</InputMapping><AnalogType>None</AnalogType></JoystickButtons>' })
        )
        if ($Eight) { $slots += '<JoystickButtons><ButtonName>Button 7</ButtonName><InputMapping>P1Button7</InputMapping><AnalogType>None</AnalogType></JoystickButtons>'; $slots += '<JoystickButtons><ButtonName>Button 8</ButtonName><InputMapping>P1Button8</InputMapping><AnalogType>None</AnalogType></JoystickButtons>' }
        $kept = for ($i = 0; $i -lt $slots.Count; $i++) { $mapping = [regex]::Match($slots[$i], '<InputMapping>(.*?)</InputMapping>').Groups[1].Value; if ($Omit -notcontains $mapping) { $slots[$i] } }
        $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>{0}</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>{1}</FieldValue><FieldOptions>{2}</FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{3}</JoystickButtons></GameProfile>' -f $Revision, $Api, $Options, ($kept -join '')
        $path = Join-Path $Dir ($Name + '.xml')
        [System.IO.File]::WriteAllText($path, $xml, (New-Object System.Text.UTF8Encoding $false))
        return $path
    }

    function script:Get-CtlLayout { param([string]$Preset = 'Xbox') return @(Get-TpmBaselineLayout -Baseline (New-TpmBaseline -Preset $Preset)) }
    function script:Get-CtlNode { param($Doc, [string]$Mapping) return @(Get-ButtonNodes $Doc | Where-Object { $_.InputMapping -eq $Mapping })[0] }

    function script:New-CtlKeyboardGame {
        param([string]$Dir, [string]$GameDir, [string]$Name)
        $options = '<string>RawInput</string><string>XInput</string>'
        $template = New-CtlTemplate -Dir $GameDir -Name $Name -Options $options
        $path = New-CtlProfile -Dir $Dir -Name $Name -Api RawInput -Options $options
        foreach ($file in @($template, $path)) {
            $xml = [IO.File]::ReadAllText($file).Replace('<InputMapping>Test</InputMapping></JoystickButtons>', '<InputMapping>Test</InputMapping></JoystickButtons><JoystickButtons><ButtonName>Service</ButtonName><InputMapping>Service1</InputMapping></JoystickButtons>')
            if ($file -eq $path) {
                $xml = $xml.Replace('<DeviceType>Keyboard</DeviceType>', '<DeviceType>Keyboard</DeviceType><MouseButton>None</MouseButton>')
                $xml = $xml.Replace('<InputMapping>Coin1</InputMapping>', '<InputMapping>Coin1</InputMapping><AnalogType>None</AnalogType><BindNameXi>Back</BindNameXi><BindNameRi> D5</BindNameRi><BindName>Back</BindName>')
                $xml = $xml.Replace('<ButtonName>Missile</ButtonName>', '<ButtonName>Missile</ButtonName><RawInputButton><DevicePath>mouse</DevicePath><DeviceType>Mouse</DeviceType><MouseButton>LeftButton</MouseButton><KeyboardKey>None</KeyboardKey></RawInputButton>')
                $xml = $xml.Replace('</DirectInputButton>', '</DirectInputButton><RawInputButton><DevicePath>Windows Mouse Cursor</DevicePath><DeviceType>Mouse</DeviceType><MouseButton>None</MouseButton><KeyboardKey>None</KeyboardKey></RawInputButton>')
            }
            [IO.File]::WriteAllText($file, $xml, [Text.UTF8Encoding]::new($false))
        }
        return $path
    }

    # A game with real-shaped volume controls: the template and the player's saved settings list the same buttons. Coin can carry an Xbox binding.
    function script:New-CtlVolumeGame {
        param([string]$Dir, [string]$GameDir, [string]$Name, [string]$UpMap = 'P1Button5', [string]$DownMap = 'P1Button6', [string]$CoinCode = '', [object[]]$Extra = @(), [string]$UpName = 'Volume Up')
        $controls = @(@('Coin', 'Coin1'), @('Start', 'P1ButtonStart'), @('Button 1', 'P1Button1'), @($UpName, $UpMap), @('Volume Down', $DownMap)) + @($Extra)
        $wrap = '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>DirectInput</FieldValue><FieldOptions><string>DirectInput</string><string>XInput</string></FieldOptions></FieldInformation></ConfigValues><JoystickButtons>{0}</JoystickButtons></GameProfile>'
        $template = ($controls | ForEach-Object { '<JoystickButtons><ButtonName>{0}</ButtonName><InputMapping>{1}</InputMapping><AnalogType>None</AnalogType></JoystickButtons>' -f $_[0], $_[1] }) -join ''
        $saved = ($controls | ForEach-Object { '<JoystickButtons><ButtonName>{0}</ButtonName>{2}<InputMapping>{1}</InputMapping><AnalogType>None</AnalogType></JoystickButtons>' -f $_[0], $_[1], $(if ($_[1] -eq 'Coin1' -and $CoinCode) { $script:XiXml -f $CoinCode } else { '' }) }) -join ''
        [System.IO.File]::WriteAllText((Join-Path $GameDir ($Name + '.xml')), ($wrap -f $template), (New-Object System.Text.UTF8Encoding $false))
        $path = Join-Path $Dir ($Name + '.xml')
        [System.IO.File]::WriteAllText($path, ($wrap -f $saved), (New-Object System.Text.UTF8Encoding $false))
        return $path
    }
    function script:Get-CtlCode { param($Doc, [string]$Mapping) $n = (Get-CtlNode $Doc $Mapping).SelectSingleNode('XInputButton/ButtonCode'); if ($n) { $n.InnerText.Trim() } else { '' } }
}

Describe 'Controller layout choice' {
    BeforeEach {
        $script:State = Join-Path $TestDrive ('state-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    }

    It 'every built-in layout gives each pad button to at most one game control' {
        foreach ($name in (Get-TpmBaselinePresets).Keys) {
            @(Test-TpmBaseline -Baseline (New-TpmBaseline -Preset $name)).Count | Should -Be 0
        }
    }

    It 'the layouts are Xbox, PlayStation, Nintendo, arcade stick and learned arcade controls, and Test and Service start empty' {
        @((Get-TpmBaselinePresets).Keys) | Should -Be @('Xbox', 'PlayStation', 'Nintendo', 'ArcadeStick', 'LearnedArcade', 'ArcadeStick8')
        $slots = (New-TpmBaseline -Preset 'Xbox').Slots
        $slots['Test'] | Should -Be ''
        $slots['Service1'] | Should -Be ''
        (Get-CtlLayout 'Xbox' | Where-Object Mapping -in @('Test', 'Service1')).Count | Should -Be 0
    }

    It 'PlayStation and Nintendo use the same buttons by position but show their own names' {
        $xbox = Get-CtlLayout 'Xbox' | Where-Object Mapping -eq 'P1Button1'
        $ps = Get-CtlLayout 'PlayStation' | Where-Object Mapping -eq 'P1Button1'
        $nin = Get-CtlLayout 'Nintendo' | Where-Object Mapping -eq 'P1Button1'
        $ps.Code | Should -Be $xbox.Code
        $nin.Code | Should -Be $xbox.Code
        $xbox.Label | Should -Be 'A'
        $ps.Label | Should -Be 'Cross'
        $nin.Label | Should -Be 'B'
    }

    It 'saves the layout the user chose and reads it back' {
        $b = New-TpmBaseline -Preset 'ArcadeStick'
        Save-TpmBaseline -StateDir $script:State -Baseline $b
        $back = Read-TpmBaseline -StateDir $script:State
        $back.Preset | Should -Be 'ArcadeStick'
        $back.SelectionSource | Should -Be 'UserSelected'
        ($back.Slots | ConvertTo-Json) | Should -Be ($b.Slots | ConvertTo-Json)
    }

    It 'the change-one-button screens name pad buttons the way the chosen layout does, and the saved file keeps Xbox names' {
        Get-TpmPadDisplayName -Preset 'PlayStation' -PadName 'LB' | Should -Be 'L1'
        Get-TpmPadDisplayName -Preset 'PlayStation' -PadName 'A' | Should -Be 'Cross'
        Get-TpmPadDisplayName -Preset 'Nintendo' -PadName 'RB' | Should -Be 'R'
        Get-TpmPadDisplayName -Preset 'Xbox' -PadName 'LB' | Should -Be 'LB'
        (New-TpmBaseline -Preset 'PlayStation').Slots['P1Button5'] | Should -Be 'LB'
    }

    It 'an arcade stick shows neutral numbered button names, never Xbox or PlayStation names' {
        $labels = @(Get-CtlLayout 'ArcadeStick' | Where-Object Mapping -like 'P1Button?' | ForEach-Object { $_.Label })
        $labels | Should -Be @('Button 1', 'Button 2', 'Button 3', 'Button 4', 'Button 5', 'Button 6')
        (New-TpmBaseline -Preset 'ArcadeStick').Slots['P1Button1'] | Should -Be 'X'
    }

    It 'the 8-button arcade stick keeps Buttons 1 to 6 as the 6-button one and adds Button 7 and Button 8 on L3 and R3' {
        $six = (New-TpmBaseline -Preset 'ArcadeStick').Slots
        $eight = (New-TpmBaseline -Preset 'ArcadeStick8').Slots
        foreach ($n in 1..6) { $eight["P1Button$n"] | Should -Be $six["P1Button$n"] }
        $eight['P1Button7'] | Should -Be 'L3'
        $eight['P1Button8'] | Should -Be 'R3'
        @(Test-TpmBaseline -Baseline (New-TpmBaseline -Preset 'ArcadeStick8')).Count | Should -Be 0
        $labels = @(Get-CtlLayout 'ArcadeStick8' | Where-Object Mapping -like 'P1Button?' | ForEach-Object { $_.Label })
        $labels | Should -Be @('Button 1', 'Button 2', 'Button 3', 'Button 4', 'Button 5', 'Button 6', 'Button 7', 'Button 8')
        @(Get-CtlLayout 'ArcadeStick' | Where-Object Mapping -like 'P1Button?').Count | Should -Be 6
        ((Get-TpmBaselineSummaryLines -Baseline (New-TpmBaseline -Preset 'ArcadeStick')) -join ' ') | Should -Not -Match 'Button 7'
        ((Get-TpmBaselineSummaryLines -Baseline (New-TpmBaseline -Preset 'ArcadeStick8')) -join ' ') | Should -Match 'Button 8  ->  Button 8'
    }

    It 'a layout saved before the 8-button choice existed (six buttons, no Button 7 or 8) still loads' {
        [void][System.IO.Directory]::CreateDirectory($script:State)
        $old = '{"Schema":"TpmControllerBaseline/v1","Preset":"ArcadeStick","SelectionSource":"UserSelected","Slots":{"Coin1":"Back","P1ButtonStart":"Start","P1ButtonUp":"D-pad Up","P1ButtonDown":"D-pad Down","P1ButtonLeft":"D-pad Left","P1ButtonRight":"D-pad Right","P1Button1":"X","P1Button2":"Y","P1Button3":"RB","P1Button4":"A","P1Button5":"B","P1Button6":"LB","Test":"","Service1":""}}'
        [System.IO.File]::WriteAllText((Get-TpmBaselinePath -StateDir $script:State), $old)
        $back = Read-TpmBaseline -StateDir $script:State
        $back.Preset | Should -Be 'ArcadeStick'
        @(Get-TpmBaselineLayout -Baseline $back | Where-Object Mapping -like 'P1Button?').Count | Should -Be 6
        ((Get-TpmBaselineSummaryLines -Baseline $back) -join ' ') | Should -Not -Match 'Button 7'
    }

    It 'the learned arcade choice is offered and does not tell the user to switch to Xbox mode' {
        (Get-TpmBaselinePresets)['LearnedArcade'].Title | Should -Match 'learned arcade controls'
        (Get-TpmBaselinePresets)['LearnedArcade'].Title | Should -Not -Match 'Xbox'
        @(Test-TpmBaseline -Baseline (New-TpmBaseline -Preset 'LearnedArcade')).Count | Should -Be 0
        $summary = (Get-TpmBaselineSummaryLines -Baseline (New-TpmBaseline -Preset 'LearnedArcade')) -join ' '
        $summary | Should -Match 'does not change your game controls or switch them to XInput'
    }

    It 'the layout list mentions XInput mode for an arcade stick only when a gamepad is found' {
        ((Get-TpmBaselineChooserNotes -XboxPadFound $false) -join ' ') | Should -Not -Match 'XInput mode'
        ((Get-TpmBaselineChooserNotes -XboxPadFound $false) -join ' ') | Should -Match 'keyboard or DirectInput mode, choose 5'
        ((Get-TpmBaselineChooserNotes -XboxPadFound $true) -join ' ') | Should -Match 'XInput mode'
    }

    It 'asks again when there is no saved layout or the file is damaged' {
        Read-TpmBaseline -StateDir $script:State | Should -BeNullOrEmpty
        [void][System.IO.Directory]::CreateDirectory($script:State)
        [System.IO.File]::WriteAllText((Get-TpmBaselinePath -StateDir $script:State), '{ not json')
        Read-TpmBaseline -StateDir $script:State | Should -BeNullOrEmpty
    }

    It 'refuses to save or use a layout that puts one pad button on two game controls' {
        $b = New-TpmBaseline -Preset 'Xbox'
        $b.Slots['Test'] = 'A'
        (@(Test-TpmBaseline -Baseline $b) -join ' ') | Should -Match 'used for both'
        { Save-TpmBaseline -StateDir $script:State -Baseline $b } | Should -Throw
        Test-Path (Get-TpmBaselinePath -StateDir $script:State) | Should -BeFalse
    }

    It 'names the duplicate pad button the way the chosen layout does' {
        foreach ($case in @(@{ Preset = 'PlayStation'; Shown = 'L1'; Hidden = 'LB' }, @{ Preset = 'Xbox'; Shown = 'LB'; Hidden = 'L1' })) {
            $b = New-TpmBaseline -Preset $case.Preset
            $b.Slots['Test'] = 'LB'
            $b.Slots['Service1'] = 'LB'
            $text = @(Test-TpmBaseline -Baseline $b) -join ' '
            $text | Should -Match ('^' + $case.Shown + ' is used for both')
            $text | Should -Not -Match $case.Hidden
        }
    }

    It 'a layout file that a person edited into a duplicate is not used' {
        Save-TpmBaseline -StateDir $script:State -Baseline (New-TpmBaseline -Preset 'Xbox')
        $path = Get-TpmBaselinePath -StateDir $script:State
        $before = [System.IO.File]::ReadAllText($path)
        $after = $before -replace '"Service1":\s*""', '"Service1": "A"'
        $after | Should -Not -BeExactly $before   # the edit must have happened, whatever the JSON spacing of this PowerShell
        [System.IO.File]::WriteAllText($path, $after)
        Read-TpmBaseline -StateDir $script:State | Should -BeNullOrEmpty
    }

    It 'the layout source is plain words and names no machine or personal data' {
        $s = Get-TpmBaselineLayoutSource
        $s | Should -Match 'built-in layouts'
        $s | Should -Not -Match '(?i)[a-z]:\\|\\\\'
    }

    It 'the power reminder names wireless controllers' {
        ((Get-TpmControllerPowerReminder) -join ' ') | Should -Match 'Wireless controllers'
    }
}

Describe 'Controller layout apply' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        $script:Layout = Get-CtlLayout 'Xbox'
        function script:Invoke-CtlApply { param([string]$Path, [bool]$DryRun = $false, [string]$Signature = '', $Layout = $script:Layout) Invoke-TpmBaselineApply -UserProfilesDir $script:Dir -ProfilePath $Path -GameProfilesDir $script:Game -Layout $Layout -DryRun $DryRun -ExpectedSignature $Signature }
    }

    It 'the learned keys leave an XInput game exactly as it is, with a refused result for every control and no Xbox switch' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameL')
        $path = New-CtlProfile -Dir $script:Dir -Name 'GameL' -Api XInput
        $before = [System.IO.File]::ReadAllBytes($path)
        $layout = @(Get-TpmBaselineLayout -Baseline (New-TpmBaseline -Preset 'LearnedArcade'))
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout $layout
        $plan.NeedsApiChange | Should -BeFalse
        $plan.Status | Should -Be 'NoChange'
        $learned = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root; Layout = @(); LearnedPolicy = 'Fill'
            LearnedKeys = @{ 'Test|None' = 'F12'; 'P1Button2|None' = 'B' } }
        $preview = Invoke-TpmBaselineApply @learned
        $result = Invoke-TpmBaselineApply @learned -ExpectedSignature $preview.Signature -DryRun $false
        $result.Status | Should -Be 'Refused'
        $result.Reason | Should -Match 'uses XInput'
        (@($result.Slots | Where-Object { $_.Label -eq 'Test' })[0]).Outcome | Should -Be 'Refused'
        @($result.Slots | Where-Object Outcome -in @('Changed', 'Planned')).Count | Should -Be 0
        [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($path)) | Should -Be ([System.Convert]::ToBase64String($before))
        (Get-ProfileInputApi (Read-Xml $path)) | Should -Be 'XInput'
    }

    It 'reports a plain reason for every control and leaves an unverified RawInput game alone' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameUnverified')
        $path = New-CtlProfile -Dir $script:Dir -Name 'GameUnverified' -Api RawInput
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root
            Layout = @(); LearnedKeys = @{ 'Test|None' = 'F12'; 'Service1|None' = 'F1' } }
        foreach ($policy in @('Keep', 'Fill', 'Replace')) {
            $preview = Invoke-TpmBaselineApply @argsForGame -LearnedPolicy $policy
            $result = Invoke-TpmBaselineApply @argsForGame -LearnedPolicy $policy -ExpectedSignature $preview.Signature -DryRun $false
            $result.Status | Should -Be $(if ($policy -eq 'Keep') { 'NoChange' } else { 'Refused' })
            $result.StillNeeds | Should -Contain 'Service1: not in this game.'
            # Every control has one result with a reason. A game TPM cannot confirm is "refused", a game the player keeps is "kept".
            $slots = @($result.Slots | Where-Object Outcome -ne 'Absent')
            $slots.Count | Should -Be 7
            foreach ($slot in $slots) { $slot.Reason | Should -Not -BeNullOrEmpty }
            if ($policy -eq 'Keep') { @($slots | Where-Object Outcome -ne 'Kept').Count | Should -Be 0; $result.Reason | Should -Be 'You chose to keep your game settings.' }
            else {
                $result.Reason | Should -Match 'does not use a confirmed RawInput or DirectInput setting'
                @($slots | Where-Object Outcome -eq 'Refused').Count | Should -BeGreaterThan 0
            }
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
        }
    }

    It 'skips Fill and explains what to do when the keyboard path is <PathCase>' -ForEach @(
        @{ PathCase = 'missing'; EmptyPath = $null }
        @{ PathCase = 'empty'; EmptyPath = '' }
        @{ PathCase = 'only whitespace'; EmptyPath = [string][char]0x00A0 }
    ) {
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameNoKeyboard'
        $xml = [IO.File]::ReadAllText($path)
        if ($null -eq $EmptyPath) { $xml = $xml -replace '<RawInputButton><DevicePath>kbd</DevicePath>.*?</RawInputButton>', '' }
        else { $xml = $xml.Replace('<DevicePath>kbd</DevicePath>', "<DevicePath>$EmptyPath</DevicePath>") }
        [IO.File]::WriteAllText($path, $xml)
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root
            Layout = @(); LearnedPolicy = 'Fill'; LearnedKeys = @{ 'Test|None' = 'F12' } }
        $preview = Invoke-TpmBaselineApply @argsForGame
        $preview.Status | Should -Be 'Refused'
        $preview.Reason | Should -Match 'Set a keyboard key in TeknoParrotUI'
        $result = Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false
        $result.Status | Should -Be 'Refused'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
    }

    It 'the learned-key preview shows pending changes and leaves the profile byte for byte' {
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GamePreview'
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        $result = Invoke-TpmBaselineApply -UserProfilesDir $script:Dir -ProfilePath $path -GameProfilesDir $script:Game -StateRoot $script:Root -Layout @() -LearnedPolicy Fill -LearnedKeys @{ 'Test|None' = 'F12' }
        $result.Status | Should -Be 'WouldChange'
        $result.StillNeeds | Should -Contain 'Test: add F12.'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
    }

    It 'saves the TeknoParrot RawInput enum name for <Key> and repairs its old spelling on Replace' -TestCases @(
        @{ Key = 'LeftCtrl'; Wire = 'LControlKey' }
        @{ Key = 'RightCtrl'; Wire = 'RControlKey' }
        @{ Key = 'LeftAlt'; Wire = 'LMenu' }
        @{ Key = 'RightAlt'; Wire = 'RMenu' }
        @{ Key = 'LeftShift'; Wire = 'LShiftKey' }
        @{ Key = 'RightShift'; Wire = 'RShiftKey' }
    ) {
        param($Key, $Wire)
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameModifier'
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game
            StateRoot = $script:Root; Layout = @(); LearnedPolicy = 'Fill'; LearnedKeys = @{ 'Test|None' = $Key } }
        $preview = Invoke-TpmBaselineApply @argsForGame
        (Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false).Status | Should -Be 'Changed'
        (Get-CtlNode (Read-Xml $path) 'Test').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly $Wire

        $legacy = (Read-Xml $path).SelectSingleNode('/GameProfile/JoystickButtons/JoystickButtons[InputMapping="Test"]')
        $legacy.SelectSingleNode('RawInputButton/KeyboardKey').InnerText = [string]$Key
        $legacy.SelectSingleNode('BindNameRi').InnerText = ' ' + $Key
        $legacy.OwnerDocument.Save($path)
        $argsForGame.LearnedPolicy = 'Replace'
        $preview = Invoke-TpmBaselineApply @argsForGame
        (Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false).Status | Should -Be 'Changed'
        (Get-CtlNode (Read-Xml $path) 'Test').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly $Wire
    }

    It 'registration leaves learned-key game files byte for byte in <Mode>' -ForEach @(
        @{ Mode = 'preview'; DryRun = $true; Unattended = $false }
        @{ Mode = 'unattended mode'; DryRun = $false; Unattended = $true }
    ) {
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameRegistration'
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        Save-TpmBaseline -StateDir $script:Root -Baseline (New-TpmBaseline -Preset 'LearnedArcade')
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $path }
        Mock Read-TpmChoice { throw 'Registration asked a question.' }
        Mock Write-Log {}
        $result = Invoke-TpmAutoSyncLayoutStep -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root -DryRun $DryRun -Unattended $Unattended
        $result.GamesChanged | Should -Be 0
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before
    }

    It 'profiles stay unchanged when approval is declined; later approval fills Test and Service using saved keys' {
        $paths = @(New-CtlKeyboardGame $script:Dir $script:Game 'GameKeys'; New-CtlKeyboardGame $script:Dir $script:Game 'GameMoreKeys')
        $before = @{}
        foreach ($path in $paths) { $before[$path] = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath $paths }
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Read-TpmChoice { '2' }
        Mock Read-HostSafe { $Default }
        Mock Read-TpmYesNo { 'Y' } -ParameterFilter { $Prompt -like '*cabinet keys*' }
        Mock Read-TpmYesNo { 'N' } -ParameterFilter { $Prompt -like '*game changes*' }
        Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly -ParameterFilter { $Prompt -like '*game changes*' }
        foreach ($path in $paths) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -BeExactly $before[$path] }
        Mock Read-TpmYesNo { 'Y' } -ParameterFilter { $Prompt -like '*game changes*' }
        $result = Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        $result.GamesChanged | Should -Be 2
        Should -Invoke Read-HostSafe -Exactly -Times 6
        foreach ($path in $paths) {
            $doc = Read-Xml $path
            (Get-CtlNode $doc 'Test').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly 'F12'
            (Get-CtlNode $doc 'Service1').SelectSingleNode('BindNameRi').InnerText | Should -BeExactly ' F1'
            (Get-CtlNode $doc 'P2ButtonStart').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly 'D2'
            (Get-CtlNode $doc 'Coin1').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly 'D5'
        }
    }

    It 'after the save, says which controls were not set and leaves the note off a game that was fully set (issue 612)' {
        $held = New-CtlKeyboardGame $script:Dir $script:Game 'GameTestHeld'
        $free = New-CtlKeyboardGame $script:Dir $script:Game 'GameAllFree'
        # Test already holds a DirectInput button, so TPM cannot safely change it. Service and Start 2 are free and get keys.
        [IO.File]::WriteAllText($held, [IO.File]::ReadAllText($held).Replace('<ButtonName>Test</ButtonName>', '<ButtonName>Test</ButtonName><DirectInputButton><Button>3</Button></DirectInputButton>'))
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath @($held, $free) }
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Read-TpmChoice { '2' }
        Mock Read-HostSafe { $Default }
        Mock Read-TpmYesNo { 'Y' }
        $result = Show-TpmLearnedGamePreview -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir $script:Root
        $result.GamesChanged | Should -Be 2
        $script:said | Should -Contain 'GameTestHeld: keys saved and checked. Not set: Test.'
        $script:said | Should -Contain 'GameAllFree: keys saved and checked.'
    }

    It 'replaces a keyboard key without touching mouse, cursor, controller bindings or input type' {
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameReplace'
        $before = Read-Xml $path
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root
            Layout = @(); LearnedPolicy = 'Replace'; LearnedKeys = @{ 'Coin1|None' = '7'; 'P1Button1|None' = 'A'; 'P1Button2|None' = 'B' } }
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        $preview = Invoke-TpmBaselineApply @argsForGame
        $result = Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false
        $result.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        $coin = Get-CtlNode $doc 'Coin1'
        $coin.SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly 'D7'
        $coin.SelectSingleNode('BindNameRi').InnerText | Should -BeExactly ' D7'
        foreach ($field in @('XInputButton','BindNameXi','BindName')) { $coin.SelectSingleNode($field).OuterXml | Should -BeExactly (Get-CtlNode $before 'Coin1').SelectSingleNode($field).OuterXml }
        foreach ($mapping in @('P1Button1','P1Button2')) { (Get-CtlNode $doc $mapping).OuterXml | Should -BeExactly (Get-CtlNode $before $mapping).OuterXml }
        $doc.SelectSingleNode('/GameProfile/ConfigValues').OuterXml | Should -BeExactly $before.SelectSingleNode('/GameProfile/ConfigValues').OuterXml
    }

    It 'gives the learned Service key to a second Service control only when it is a Service button (<Label>)' -ForEach @(
        @{ Label = 'Service 2'; Filled = $true }
        @{ Label = 'P2 Service'; Filled = $true }
        @{ Label = 'Coin 4'; Filled = $false }
    ) {
        # Mutation: look up only the Service1 id again -> a Service 2 control stays empty and the screen says "Not set".
        # Mutation: fill every Service2 id whatever its name -> a Coin 4 or Bill Acceptor control gets the cabinet's Service key.
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameService2'
        $one = '<InputMapping>Service1</InputMapping></JoystickButtons>'
        foreach ($file in @($path, (Join-Path $script:Game 'GameService2.xml'))) {
            [IO.File]::WriteAllText($file, [IO.File]::ReadAllText($file).Replace($one, $one + '<JoystickButtons><ButtonName>' + $Label + '</ButtonName><InputMapping>Service2</InputMapping></JoystickButtons>'), [Text.UTF8Encoding]::new($false))
        }
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root
            Layout = @(); LearnedPolicy = 'Fill'; LearnedKeys = @{ 'Service1|None' = 'F1' } }
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        $preview = Invoke-TpmBaselineApply @argsForGame
        $preview.StillNeeds | Should -Not -Contain 'Service1: not in this game.'
        if ($Filled) { $preview.StillNeeds | Should -Contain ($Label + ': add F1.') }
        else { $preview.StillNeeds | Should -Contain ($Label + ': not set. This is not a Service button, so the Service key was not used.') }
        (Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false).Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        (Get-CtlNode $doc 'Service1').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly 'F1'
        $second = (Get-CtlNode $doc 'Service2').SelectSingleNode('RawInputButton/KeyboardKey')
        if ($Filled) { $second.InnerText | Should -BeExactly 'F1' } else { $second | Should -BeNullOrEmpty }
    }

    It 'puts back the verified backup exactly when the new keys cannot be read' {
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameRestore'
        $before = (Get-FileHash -LiteralPath $path).Hash
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Test-TpmLearnedGameReadBack { $false }
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root
            Layout = @(); LearnedPolicy = 'Fill'; LearnedKeys = @{ 'Test|None' = 'F12' } }
        $preview = Invoke-TpmBaselineApply @argsForGame
        $result = Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false
        $result.Status | Should -Be 'Failed'
        $result.Reason | Should -Match 'put the old settings back'
        (Get-FileHash -LiteralPath (Join-Path $result.Backup.Path 'GameRestore.xml')).Hash | Should -Be $before
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before
    }

    It 'points to the verified backup when a failed save leaves the game settings file missing' {
        $path = New-CtlKeyboardGame $script:Dir $script:Game 'GameSaveFailed'
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($path))
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Invoke-TpmAtomicFileReplace {
            [IO.File]::Move($Destination, ($Destination + '.original'))
            throw 'simulated failure after the previous file was removed'
        } -ParameterFilter { $Destination -eq $path }
        $argsForGame = @{ UserProfilesDir = $script:Dir; ProfilePath = $path; GameProfilesDir = $script:Game; StateRoot = $script:Root
            Layout = @(); LearnedPolicy = 'Fill'; LearnedKeys = @{ 'Test|None' = 'F12' } }
        $preview = Invoke-TpmBaselineApply @argsForGame
        $result = Invoke-TpmBaselineApply @argsForGame -ExpectedSignature $preview.Signature -DryRun $false
        $result.Status | Should -Be 'Failed'
        Test-Path -LiteralPath $path | Should -BeFalse
        $backupName = [IO.Path]::GetFileName([string]$result.Backup.Path)
        $backupInfo = Get-TpmUserProfilesBackupInfo -Name $backupName
        $clock = $backupInfo.WhenUtc.ToLocalTime().ToString('HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $result.Reason | Should -Match "^The game settings file is missing\. In Restore backup, look for Before setting up your controller layout, .+ $clock\. Restoring it replaces all game settings\.$"
        $backupFile = Join-Path $result.Backup.Path 'GameSaveFailed.xml'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($backupFile)) | Should -BeExactly $before
        $kept = Get-ChildItem -LiteralPath $script:Dir -Filter 'GameSaveFailed.xml.*.tmp' -File
        (Get-CtlNode (Read-Xml $kept.FullName) 'Test').SelectSingleNode('RawInputButton/KeyboardKey').InnerText | Should -BeExactly 'F12'
    }

    It 'asks again when two cabinet controls use the same key' {
        $cabinet = Read-TpmCabinetState -StateRoot $script:Root
        $script:serviceAnswers = [System.Collections.Queue]::new()
        $script:serviceAnswers.Enqueue('F12')
        $script:serviceAnswers.Enqueue('F2')
        Mock Read-HostSafe { $Default }
        Mock Read-HostSafe { $script:serviceAnswers.Dequeue() } -ParameterFilter { $Prompt -like '*Service*' }
        Mock Write-TpmText {}
        $answer = Read-TpmSharedCabinetKeys -Cabinet $cabinet
        $answer.Keys.Service.Key | Should -BeExactly 'F2'
        Should -Invoke Write-TpmText -Exactly -Times 1 -ParameterFilter { $Text -like '*already used*' }
    }

    It 'plans Add for free slots, Keep for an existing Xbox binding and NotInGame for controls the game does not list' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game1')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game1'
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout $script:Layout
        $plan.Status | Should -Be 'Ready'
        ($plan.Rows | Where-Object Mapping -eq 'Coin1').Action | Should -Be 'Keep'
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonStart').Action | Should -Be 'Add'
        ($plan.Rows | Where-Object Mapping -eq 'P1Button1').Action | Should -Be 'Add'
        ($plan.Rows | Where-Object Mapping -eq 'P1Button1').Meaning | Should -Be 'Gun Trigger'
        ($plan.Rows | Where-Object Mapping -eq 'P1Button6').Action | Should -Be 'NotInGame'
        $plan.AddCount | Should -Be 3
        $plan.NeedsApiChange | Should -BeTrue
    }

    It 'names the controls the layout will not fill, so the player knows what is left to do' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game1')
        $plan = Get-TpmBaselineGamePlan -ProfilePath (New-CtlProfile -Dir $script:Dir -Name 'Game1') -GameProfilesDir $script:Game -Layout $script:Layout
        $plan.StillNeeds | Should -Be @('Stick X')
        ((Get-TpmBaselinePlanLines -Plan $plan) -join ' ') | Should -Match 'Still needs you in TeknoParrotUI.*Stick X'
    }

    It 'sets a direction button only when the game calls the slot a plain direction' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameUp' -Up 'Player 1 Up')
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameMenu' -Up 'Menu Up')
        $plain = Get-TpmBaselineGamePlan -ProfilePath (New-CtlProfile -Dir $script:Dir -Name 'GameUp' -Up 'Player 1 Up') -GameProfilesDir $script:Game -Layout $script:Layout
        ($plain.Rows | Where-Object Mapping -eq 'P1ButtonUp').Action | Should -Be 'Add'
        $menuPath = New-CtlProfile -Dir $script:Dir -Name 'GameMenu' -Up 'Menu Up'
        $menu = Get-TpmBaselineGamePlan -ProfilePath $menuPath -GameProfilesDir $script:Game -Layout $script:Layout
        ($menu.Rows | Where-Object Mapping -eq 'P1ButtonUp').Action | Should -Be 'Ambiguous'
        ((Get-TpmBaselinePlanLines -Plan $menu) -join ' ') | Should -Match 'Not set, because the game does not call them a plain direction.*Menu Up'
        [void](Invoke-CtlApply -Path $menuPath)
        (Read-Xml $menuPath).SelectSingleNode('//JoystickButtons[InputMapping="P1ButtonUp"]/XInputButton') | Should -BeNullOrEmpty
    }

    It 'says so when the game''s player 1 control names are not ones TPM recognizes' {
        $template = New-CtlTemplate -Dir $script:Game -Name 'GameNone'
        [System.IO.File]::WriteAllText($template, '<GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><JoystickButtons><JoystickButtons><ButtonName>Special</ButtonName><InputMapping>PokkenButtonStart</InputMapping></JoystickButtons></JoystickButtons></GameProfile>')
        $path = Join-Path $script:Dir 'GameNone.xml'
        [System.IO.File]::WriteAllText($path, '<GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><JoystickButtons><JoystickButtons><ButtonName>Special</ButtonName><InputMapping>PokkenButtonStart</InputMapping></JoystickButtons></JoystickButtons></GameProfile>')
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Refused'
        $r.ReasonCode | Should -Be 'NoControls'
        $r.Reason | Should -Match 'does not recognize the names'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'says the game file lists no controller settings, not that names are unrecognized, when it has no controls at all' {
        $template = Join-Path $script:Game 'GameEmpty.xml'
        $xml = '<GameProfile><EmulationProfile>Emu</EmulationProfile><GameProfileRevision>5</GameProfileRevision><ExecutableName>game</ExecutableName><JoystickButtons><JoystickButtons /></JoystickButtons></GameProfile>'
        [System.IO.File]::WriteAllText($template, $xml)
        $path = Join-Path $script:Dir 'GameEmpty.xml'
        [System.IO.File]::WriteAllText($path, $xml)
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Refused'
        $r.ReasonCode | Should -Be 'NoControlList'
        $r.Reason | Should -Match 'lists no controller settings'
        $r.Reason | Should -Not -Match 'does not recognize'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'sets up a game the player already put on MergedInput even when the game''s list of input types does not name it' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameMerged')
        $path = New-CtlProfile -Dir $script:Dir -Name 'GameMerged' -Api 'MergedInput'
        $r = Invoke-CtlApply -Path $path -DryRun $true
        $r.Status | Should -Be 'WouldChange'
        $r.Plan.CurrentApi | Should -Be 'MergedInput'
        $r.Plan.NeedsApiChange | Should -BeFalse
    }

    It 'a preview changes nothing on disk' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game1')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game1'
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path -DryRun $true
        $r.Status | Should -Be 'WouldChange'
        $r.Added | Should -Be 3
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
        Test-Path (Join-Path $script:Dir 'FullBackup') | Should -BeFalse
    }

    It 'applies the layout, keeps every other binding, reads it back, and makes a backup first' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game1')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game1'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $r.Verified | Should -BeTrue
        $r.Backup.Verified | Should -BeTrue
        $doc = Read-Xml $path
        Get-ProfileInputApi $doc | Should -Be 'XInput'
        $start = Get-CtlNode $doc 'P1ButtonStart'
        $start.XInputButton.ButtonCode | Should -Be '16'
        $start.RawInputButton.KeyboardKey | Should -Be 'D1'
        $start.ChildNodes[1].Name | Should -Be 'XInputButton'
        $b1 = Get-CtlNode $doc 'P1Button1'
        $b1.XInputButton.ButtonCode | Should -Be '4096'
        $b1.DirectInputButton.Button | Should -Be '7'
        (Get-CtlNode $doc 'Coin1').XInputButton.ButtonCode | Should -Be '99'
        $doc.SelectSingleNode('//JoystickButtons[InputMapping="Test"]/XInputButton') | Should -BeNullOrEmpty
        $doc.SelectSingleNode('//JoystickButtons[InputMapping="P2ButtonStart"]/XInputButton') | Should -BeNullOrEmpty
        $doc.SelectSingleNode('//JoystickButtons[InputMapping="Analog0"]/XInputButton') | Should -BeNullOrEmpty
    }

    It 'the layout the user chose decides the codes, and Test only gets a button the user gave it' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game1')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game1'
        $b = New-TpmBaseline -Preset 'ArcadeStick'
        $b.Slots['Test'] = 'L3'
        $r = Invoke-CtlApply -Path $path -Layout @(Get-TpmBaselineLayout -Baseline $b)
        $r.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        (Get-CtlNode $doc 'P1Button1').XInputButton.ButtonCode | Should -Be '16384'
        (Get-CtlNode $doc 'Test').XInputButton.ButtonCode | Should -Be '64'
        $y = Get-CtlCode $doc 'P1Button2'
        $y | Should -BeExactly '-32768'
        $serializer = [Xml.Serialization.XmlSerializer]::new([int16])
        $reader = [IO.StringReader]::new("<short>$y</short>")
        try { $serializer.Deserialize($reader) | Should -Be ([int16]::MinValue) } finally { $reader.Dispose() }
    }

    It 'the 8-button arcade stick fills Button 7 and Button 8 (L3 and R3) in a game that has them' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game8' -Eight)
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game8' -Eight
        $r = Invoke-CtlApply -Path $path -Layout (Get-CtlLayout 'ArcadeStick8')
        $r.Status | Should -Be 'Changed'
        $r.Verified | Should -BeTrue
        $doc = Read-Xml $path
        (Get-CtlNode $doc 'P1Button1').XInputButton.ButtonCode | Should -Be '16384'
        (Get-CtlNode $doc 'P1Button7').XInputButton.ButtonCode | Should -Be '64'
        (Get-CtlNode $doc 'P1Button8').XInputButton.ButtonCode | Should -Be '128'
    }

    It 'the 8-button arcade stick leaves a game without Button 7 and Button 8 alone for them' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game6')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game6'
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout (Get-CtlLayout 'ArcadeStick8')
        ($plan.Rows | Where-Object Mapping -eq 'P1Button7').Action | Should -Be 'NotInGame'
        ($plan.Rows | Where-Object Mapping -eq 'P1Button8').Action | Should -Be 'NotInGame'
        $r = Invoke-CtlApply -Path $path -Layout (Get-CtlLayout 'ArcadeStick8')
        $r.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        $doc.SelectSingleNode('//JoystickButtons[InputMapping="P1Button7"]') | Should -BeNullOrEmpty
        $doc.SelectSingleNode('//JoystickButtons[InputMapping="P1Button8"]') | Should -BeNullOrEmpty
        (Get-CtlNode $doc 'P1Button1').XInputButton.ButtonCode | Should -Be '16384'
    }

    It 'the 6-button arcade stick does not touch Button 7 and Button 8 of a game that has them' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game8' -Eight)
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game8' -Eight
        $r = Invoke-CtlApply -Path $path -Layout (Get-CtlLayout 'ArcadeStick')
        $r.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        (Get-CtlNode $doc 'P1Button1').XInputButton.ButtonCode | Should -Be '16384'
        (Get-CtlNode $doc 'P1Button7').SelectSingleNode('XInputButton') | Should -BeNullOrEmpty
        (Get-CtlNode $doc 'P1Button8').SelectSingleNode('XInputButton') | Should -BeNullOrEmpty
    }

    It 'keeps MergedInput when the game already uses it and still fills free Xbox slots' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameM' -Options '<string>DirectInput</string><string>XInput</string><string>MergedInput</string>')
        $path = New-CtlProfile -Dir $script:Dir -Name 'GameM' -Options '<string>DirectInput</string><string>XInput</string><string>MergedInput</string>' -Api 'MergedInput'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $r.ApiChanged | Should -BeFalse
        Get-ProfileInputApi (Read-Xml $path) | Should -Be 'MergedInput'
    }

    It 'a second apply changes nothing and does not rewrite the file' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game1')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game1'
        [void](Invoke-CtlApply -Path $path)
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'NoChange'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'a batch makes one backup for many games' {
        foreach ($n in 'GameA', 'GameB') { [void](New-CtlTemplate -Dir $script:Game -Name $n) }
        $a = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $b = New-CtlProfile -Dir $script:Dir -Name 'GameB'
        $r = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($a, $b) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $false
        $r.Changed | Should -Be 2
        $r.Failed | Should -Be 0
        @(Get-ChildItem (Join-Path $script:Dir 'FullBackup') -Directory).Count | Should -Be 1
    }

    It 'leaves profiles and backups alone when TeknoParrotUI is open' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameA')
        $path = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $before = [IO.File]::ReadAllBytes($path)
        Mock Get-Process { [pscustomobject]@{ Id = 1 } } -ParameterFilter { $Name -eq 'TeknoParrotUi' }

        $batch = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($path) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $false

        $batch.Changed | Should -Be 0
        $batch.Failed | Should -Be 1
        $batch.Results[0].Reason | Should -Match 'Close TeknoParrotUI'
        [IO.File]::ReadAllBytes($path) | Should -Be $before
        Test-Path (Join-Path $script:Dir 'FullBackup') | Should -BeFalse
    }

    It 'records what happened to each approved game for the support package, and writes nothing for a game that was not approved' {
        # Who it protects: a tester who sends a support package after the layout was applied: it must say which games were changed (the file before and after) and which were left alone.
        # Mutation: take the call to Add-TpmChangeRecord out of the batch -> no record is written and the support package never shows a last apply.
        foreach ($n in 'GameA', 'GameB', 'GameC') { [void](New-CtlTemplate -Dir $script:Game -Name $n) }
        $a = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $b = New-CtlProfile -Dir $script:Dir -Name 'GameB'
        $c = New-CtlProfile -Dir $script:Dir -Name 'GameC'
        $stateFolder = Join-Path $script:Root 'State'
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $stateFolder }
        try {
            $preview = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($a, $b) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $true
            $signatures = @{}
            foreach ($row in $preview.Results) { $signatures[$row.Path] = $row.Signature }
            [void](Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($a, $b, $c) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $false -Signatures $signatures)
            $records = @((Get-TpmSupportChangeRecords -StateDirectory $stateFolder).Records)
        } finally { $script:TpmOwnedLayout = $null }
        @($records | Where-Object { $_.Step -eq 'ControlsApply' }).Count | Should -Be 2
        @($records | ForEach-Object { $_.Code } | Sort-Object) | Should -Be @('GameA', 'GameB')
        $one = @($records | Where-Object { $_.Code -eq 'GameA' })[0]
        $one.Result | Should -Be 'Changed'
        $one.TeknoParrotUiRunning | Should -BeFalse
        $one.Files[0].Path | Should -Be 'GameA.xml'
        $one.Files[0].Before.Sha256 | Should -Not -Be $one.Files[0].After.Sha256
        $one.Files[0].After.Sha256 | Should -Be (Get-FileHash -LiteralPath $a -Algorithm SHA256).Hash
        $one.Files[0].Backup | Should -Match '^ControllerLayout_'
    }

    It 'records a refusal for an approved game while TeknoParrotUI is open, and the game file stays as it was' {
        # Who it protects: a tester whose layout was not saved because TeknoParrotUI was open: the package must say so for that game.
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameA')
        $path = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $before = [IO.File]::ReadAllBytes($path)
        $stateFolder = Join-Path $script:Root 'State'
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $stateFolder }
        try {
            $preview = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($path) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $true
            Mock Get-Process { [pscustomobject]@{ Id = 1 } } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
            [void](Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($path) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $false -Signatures @{ $path = $preview.Results[0].Signature })
            $records = @((Get-TpmSupportChangeRecords -StateDirectory $stateFolder).Records)
        } finally { $script:TpmOwnedLayout = $null }
        $records.Count | Should -Be 1
        $records[0].Step | Should -Be 'ControlsApply'
        $records[0].Code | Should -Be 'GameA'
        $records[0].Result | Should -Be 'Refused'
        $records[0].TeknoParrotUiRunning | Should -BeTrue
        [IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'keeps a newer profile when a change during the safety backup makes it fail' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameA')
        $script:CtlChangedDuringBackup = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $newer = '<GameProfile><GameNameInternal>Newer settings</GameNameInternal></GameProfile>'
        Mock New-TpmVerifiedUserProfilesBackup {
            [IO.File]::WriteAllText($script:CtlChangedDuringBackup, $newer)
            [pscustomobject]@{ Verified = $false }
        }

        $result = Invoke-CtlApply -Path $script:CtlChangedDuringBackup

        $result.Status | Should -Be 'Failed'
        [IO.File]::ReadAllText($script:CtlChangedDuringBackup) | Should -BeExactly $newer
    }

    It 'a batch preview writes nothing, makes no backup, and says why games are left alone' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameA')
        $a = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $noFile = New-CtlProfile -Dir $script:Dir -Name 'GameNoFile'
        $r = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($a, $noFile) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $true
        $r.Changed | Should -Be 1
        $r.Refused | Should -Be 1
        Test-Path (Join-Path $script:Dir 'FullBackup') | Should -BeFalse
        ((Get-TpmBaselineBatchLines -Batch $r -DryRun $true) -join ' ') | Should -Match 'Left alone: 1 game\..*could not find TeknoParrot'
    }

    It 'leaves a game alone when it has no Xbox setting' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game2' -Options '<string>DirectInput</string>')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game2' -Options '<string>DirectInput</string>'
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Unsupported'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'leaves a game alone when TeknoParrot''s own file for it is missing' {
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game3'
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Refused'
        $r.ReasonCode | Should -Be 'NoTemplate'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
        Test-Path (Join-Path $script:Dir 'FullBackup') | Should -BeFalse
    }

    It 'leaves a game alone when its saved settings are an older revision than the game file' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game4' -Revision 6)
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game4' -Revision 5
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Refused'
        $r.ReasonCode | Should -Be 'Stale'
        $r.Reason | Should -Match 'Open the game once in TeknoParrotUI'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'leaves a game alone when a control the game file lists is missing from the saved settings' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game5')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game5' -Omit @('P1Button2')
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path
        $r.ReasonCode | Should -Be 'FieldMissing'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'skips only the control whose pad button is already used, writes the rest, and never writes a clashing button' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game6')
        # Coin already uses the A button (4096); the layout wants A for Button 1 (Gun Trigger).
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game6' -CoinCode '4096'
        $preview = Invoke-CtlApply -Path $path -DryRun $true
        $preview.Status | Should -Be 'WouldChange'
        ($preview.Plan.Rows | Where-Object Mapping -eq 'P1Button1').Action | Should -Be 'Skipped'
        $preview.StillNeeds | Should -Contain 'Gun Trigger'
        ((Get-TpmBaselinePlanLines -Plan $preview.Plan) -join ' ') | Should -Match 'already used by another control.*Gun Trigger'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $r.Verified | Should -BeTrue
        $doc = Read-Xml $path
        (Get-CtlCode $doc 'P1Button1') | Should -Be ''
        (Get-CtlCode $doc 'Coin1') | Should -Be '4096'
        (Get-CtlCode $doc 'P1ButtonStart') | Should -Be '16'
        (Get-CtlCode $doc 'P1Button2') | Should -Be '8192'
        $codes = @(Get-ButtonNodes $doc | ForEach-Object { $_.SelectSingleNode('XInputButton/ButtonCode') } | Where-Object { $_ } | ForEach-Object { $_.InnerText.Trim() })
        @($codes | Sort-Object -Unique).Count | Should -Be $codes.Count
    }

    It 'gives Volume Up and Volume Down the stick clicks, not the slot buttons, when the game file names them Button 5 and Button 6' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameVol'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        (Get-CtlCode $doc 'P1Button5') | Should -Be '64'
        (Get-CtlCode $doc 'P1Button6') | Should -Be '128'
        (Get-CtlCode $doc 'P1Button1') | Should -Be '4096'
    }

    It 'gives volume controls the stick clicks when the game file names them with other control names' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameVol2' -UpMap 'P1Button7' -DownMap 'P1Button8'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        (Get-CtlCode $doc 'P1Button7') | Should -Be '64'
        (Get-CtlCode $doc 'P1Button8') | Should -Be '128'
    }

    It 'treats a stick click that is already used as a clash: that volume control is skipped and listed, the other is still set' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameVol3' -CoinCode '64'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $r.StillNeeds | Should -Contain 'Volume Up'
        $doc = Read-Xml $path
        (Get-CtlCode $doc 'P1Button5') | Should -Be ''
        (Get-CtlCode $doc 'P1Button6') | Should -Be '128'
    }

    It 'gives Volume Up and Volume Down L3 and R3 when the game file puts them on the D-pad slots, and never writes D-pad Up or Down there' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameVolPad' -UpMap 'P1ButtonUp' -DownMap 'P1ButtonDown' -Extra @(, @('Left', 'P1ButtonLeft'))
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout (Get-CtlLayout) -StateRoot $script:State
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonUp').Action | Should -Be 'Add'
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonUp').Label | Should -Be 'L3'
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonDown').Label | Should -Be 'R3'
        $plan.StillNeeds | Should -Not -Contain 'Volume Up'
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Changed'
        $doc = Read-Xml $path
        (Get-CtlCode $doc 'P1ButtonUp') | Should -Be '64'
        (Get-CtlCode $doc 'P1ButtonDown') | Should -Be '128'
        $codes = @(Get-ButtonNodes $doc | ForEach-Object { $_.SelectSingleNode('XInputButton/ButtonCode') } | Where-Object { $_ } | ForEach-Object { $_.InnerText.Trim() })
        @($codes | Sort-Object -Unique).Count | Should -Be $codes.Count
    }

    It 'skips a D-pad slot volume control whose stick click is already used, and lists it as still needed' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameVolPad2' -UpMap 'P1ButtonUp' -DownMap 'P1ButtonDown' -CoinCode '64'
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout (Get-CtlLayout) -StateRoot $script:State
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonUp').Action | Should -Be 'Skipped'
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonDown').Action | Should -Be 'Add'
        $plan.StillNeeds | Should -Contain 'Volume Up'
    }

    It 'still leaves a D-pad slot that the game calls Menu Up alone' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameMenuUp' -UpMap 'P1ButtonUp' -UpName 'Menu Up' -DownMap 'P1ButtonDown'
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout (Get-CtlLayout) -StateRoot $script:State
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonUp').Action | Should -Be 'Ambiguous'
        ($plan.Rows | Where-Object Mapping -eq 'P1ButtonDown').Label | Should -Be 'R3'
    }

    It 'does not call a game already set up when its only wanted controls were skipped' {
        $b = [pscustomobject]@{ Results = @([pscustomobject]@{ Status = 'NoChange'; Skipped = 1; Own = 0 }); Changed = 0; Unchanged = 0 }
        $text = (Get-TpmBaselineBatchLines -Batch $b -DryRun $true) -join ' '
        $text | Should -Match 'still need you'
        $text | Should -Not -Match 'Already set up'
    }

    It 'the one-game screen does not call a game already set up when a control was skipped, and still says so when nothing was skipped' {
        # Mutation: print the green line for every NoChange result -> the first text says "already set up" and never names Gun Trigger.
        $script:Said = New-Object System.Collections.Generic.List[string]
        $script:Answers = New-Object System.Collections.Queue
        $screen = {
            param([string]$Path)
            $script:Said.Clear(); $script:Answers.Clear(); $script:ScreenPath = $Path
            foreach ($answer in @('1', 'X')) { $script:Answers.Enqueue($answer) }
            [void](Invoke-TpmBaselineScreen -UserProfilesDir $script:Dir -GameProfilesDir $script:Game -StateDir (Join-Path $script:Root 'State'))
            return ($script:Said -join ' ')
        }
        Mock Write-Host { }
        Mock Write-Log { }
        Mock Write-TpmText { [void]$script:Said.Add([string]$Text) }
        Mock Read-TpmBaseline { New-TpmBaseline -Preset 'Xbox' }
        Mock Read-TpmChoice { $script:Answers.Dequeue() }
        Mock Read-HostSafe { 'Game' }
        Mock Find-TpmBaselineProfiles { @(Get-Item -LiteralPath $script:ScreenPath) }
        Mock Read-TpmNumberedListChoice { 0 }
        Mock Read-TpmYesNo { throw 'A question was asked.' }
        # Coin already uses the A button (4096) and the layout wants A for Button 1 (Gun Trigger), so Button 1 is skipped and nothing else is free.
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameSk' -Omit @('P1ButtonStart', 'P1Button2'))
        $skipped = New-CtlProfile -Dir $script:Dir -Name 'GameSk' -Api XInput -CoinCode '4096' -Omit @('P1ButtonStart', 'P1Button2')
        $before = [System.IO.File]::ReadAllBytes($skipped)
        $text = & $screen $skipped
        $text | Should -Not -Match 'already set up'
        $text | Should -Match 'Nothing could be set for this game'
        $text | Should -Match 'Still needs you in TeknoParrotUI.*Gun Trigger'
        [System.IO.File]::ReadAllBytes($skipped) | Should -Be $before
        # Nothing is skipped here: the only control the layout can fill already has its Xbox button.
        [void](New-CtlTemplate -Dir $script:Game -Name 'GameOk' -Omit @('P1ButtonStart', 'P1Button1', 'P1Button2'))
        $ok = New-CtlProfile -Dir $script:Dir -Name 'GameOk' -Api XInput -Omit @('P1ButtonStart', 'P1Button1', 'P1Button2')
        (& $screen $ok) | Should -Match 'This game is already set up with your layout\.'
    }

    It 'the learned arcade layout writes no volume button' {
        $path = New-CtlVolumeGame -Dir $script:Dir -GameDir $script:Game -Name 'GameVol4'
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path -Layout @(Get-TpmBaselineLayout -Baseline (New-TpmBaseline -Preset 'LearnedArcade'))
        $r.Status | Should -Be 'NoChange'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'the layout screen says what the stick clicks do' {
        ((Get-TpmBaselineSummaryLines -Baseline (New-TpmBaseline -Preset 'Xbox')) -join ' ') | Should -Match 'Volume up and down use the left and right stick clicks'
    }

    It 'writes nothing when the game files changed after the preview the user approved' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game7')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game7'
        $preview = Invoke-CtlApply -Path $path -DryRun $true
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game7' -Revision 5 -Omit @('P1Button2'))
        $before = [System.IO.File]::ReadAllBytes($path)
        $r = Invoke-CtlApply -Path $path -Signature $preview.Signature
        $r.Status | Should -Be 'Refused'
        $r.ReasonCode | Should -Be 'Changed'
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
        Test-Path (Join-Path $script:Dir 'FullBackup') | Should -BeFalse
    }

    It 'puts the exact old bytes back when the saved file does not read back correctly' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game8')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game8'
        $before = [System.IO.File]::ReadAllBytes($path)
        Mock Test-TpmBaselineWritten { 'A button that should not change was changed.' }
        $r = Invoke-CtlApply -Path $path
        $r.Status | Should -Be 'Failed'
        $r.Verified | Should -BeFalse
        [System.IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'does not replace a profile with an invalid typed XInput field: <Field>' -TestCases @(
        @{ Field = 'ButtonCode'; Value = '32768' }
        @{ Field = 'ButtonIndex'; Value = '' }
        @{ Field = 'XInputIndex'; Value = 'first' }
        @{ Field = 'IsButton'; Value = 'maybe' }
    ) {
        param($Field, $Value)
        [void](New-CtlTemplate -Dir $script:Game -Name 'Invalid')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Invalid'
        $xml = Read-Xml $path
        $xml.SelectSingleNode("//XInputButton/$Field").InnerText = [string]$Value
        $xml.Save($path)
        $before = [IO.File]::ReadAllBytes($path)
        $result = Invoke-CtlApply -Path $path
        $result.Status | Should -Be 'Failed'
        $result.Verified | Should -BeFalse
        $result.Reason | Should -Match 'Your game settings were left alone'
        [IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'automatically restores the exact backup when the published file fails its typed check' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'LiveRead')
        $path = New-CtlProfile -Dir $script:Dir -Name 'LiveRead'
        $before = [IO.File]::ReadAllBytes($path)
        $script:CtlTypedChecks = 0
        Mock Assert-TpmXInputProfile {
            $script:CtlTypedChecks++
            if ($script:CtlTypedChecks -gt 1) { throw 'Published profile failed the typed check.' }
        }
        $result = Invoke-CtlApply -Path $path
        $result.Status | Should -Be 'Failed'
        $result.Reason | Should -Match 'put the old settings back'
        [IO.File]::ReadAllBytes($path) | Should -Be $before
    }

    It 'the read-back check catches a button that changed when it should not have' {
        [void](New-CtlTemplate -Dir $script:Game -Name 'Game9')
        $path = New-CtlProfile -Dir $script:Dir -Name 'Game9'
        $plan = Get-TpmBaselineGamePlan -ProfilePath $path -GameProfilesDir $script:Game -Layout $script:Layout
        $before = @(Get-ButtonNodes $plan.Doc | ForEach-Object { $_.OuterXml })
        foreach ($row in @($plan.Rows | Where-Object Action -eq 'Add')) { Add-TpmXInputBinding -Doc $plan.Doc -ButtonNode $row.Node -Code $row.Code }
        [void](Set-ProfileInputApi $plan.Doc 'XInput')
        Test-TpmBaselineWritten -Doc $plan.Doc -Plan $plan -BeforeXml $before | Should -Be ''
        (Get-CtlNode $plan.Doc 'Analog0').SelectSingleNode('ButtonName').InnerText = 'Changed'
        Test-TpmBaselineWritten -Doc $plan.Doc -Plan $plan -BeforeXml $before | Should -Match 'should not change'
    }

    It 'Undo puts the exact bytes of every changed game back' {
        foreach ($n in 'GameA', 'GameB') { [void](New-CtlTemplate -Dir $script:Game -Name $n) }
        $a = New-CtlProfile -Dir $script:Dir -Name 'GameA'
        $b = New-CtlProfile -Dir $script:Dir -Name 'GameB'
        $beforeA = [System.IO.File]::ReadAllBytes($a)
        $beforeB = [System.IO.File]::ReadAllBytes($b)
        $r = Invoke-TpmBaselineBatch -UserProfilesDir $script:Dir -ProfilePaths @($a, $b) -GameProfilesDir $script:Game -Layout $script:Layout -DryRun $false
        $r.Changed | Should -Be 2
        [System.IO.File]::ReadAllBytes($a) | Should -Not -Be $beforeA
        $undo = Invoke-RestoreBackup -userProfilesDir $script:Dir -SelectedBackupPath ([string]$r.Backup.Path) -AlreadyConfirmed
        $undo.Outcome | Should -Be 'SUCCEEDED'
        [System.IO.File]::ReadAllBytes($a) | Should -Be $beforeA
        [System.IO.File]::ReadAllBytes($b) | Should -Be $beforeB
    }
}

Describe 'Library health Controls line' {
    It 'shows the counts, says the games were not tested, and does not say OK' {
        $audit = [pscustomobject]@{ Total = 4; Complete = 1; Partial = 1; Missing = 1; Unknown = 1; Unsupported = 0; ReadOnly = $true; Rows = @() }
        $result = [pscustomobject]@{
            DiscoveryComplete = $true; Registered = 4; Broken = @(); Empty = @(); Valid = @('a'); Unreadable = @()
            GpuFixNeeded = @(); FfbBlasterNeeded = @(); DgVoodoo2Needed = @(); ControlCoverage = $audit
        }
        $row = @(Get-TpmLibraryHealthRows -Result $result | Where-Object Area -eq 'Controls')
        $row.Count | Should -Be 1
        $row[0].Text | Should -Match '^Note - 1 of 4 games have every required control the game lists set up \(not tested in a game\)'
        $row[0].Text | Should -Match '2 games have some or all missing'
        $row[0].Text | Should -Match 'TeknoParrot Manager cannot check 1 game'
        $row[0].Text | Should -Not -Match '^OK'
    }

    It 'has no Controls line when the check could not run' {
        $result = [pscustomobject]@{
            DiscoveryComplete = $true; Registered = 4; Broken = @(); Empty = @(); Valid = @('a'); Unreadable = @()
            GpuFixNeeded = @(); FfbBlasterNeeded = @(); DgVoodoo2Needed = @(); ControlCoverage = $null
        }
        @(Get-TpmLibraryHealthRows -Result $result | Where-Object Area -eq 'Controls').Count | Should -Be 0
    }
}
