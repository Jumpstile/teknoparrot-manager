#Requires -Module Pester

# RC9.7 B8a (#267): lights and guides follow the player's buttons.
# What a user sees or loses:
#   - A player who uses LEDBlinky can reach the lighting step from My controls (letter L); the choice is hidden when there is no
#     LEDBlinky and in preview mode, and choosing it and then skipping changes nothing.
#   - Lighting entries TeknoParrot Manager added earlier are refreshed when the player's buttons change, in one checked write; an entry
#     the player edited in LEDBlinky is kept; the last change can be undone to the exact earlier bytes (also for an older receipt).
#   - The guide, the lights and the pad plan name the same physical button for a game function.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything lives under TestDrive with synthetic files and generic names.
# What this CANNOT prove: that a real LEDBlinky, Big Box or cabinet shows these lights.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'LEDBlinky tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:LedFunctionFile = Join-Path $TestDrive 'tpm-led-functions.ps1'
    [System.IO.File]::WriteAllText($script:LedFunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:LedFunctionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    # A fixture LEDBlinky folder. Player 1 has -Buttons buttons, the four directions, Start and Coin; -Extra adds controls
    # as 'NAME|CODES' strings; -Primary adds main controls. LEDBlinkyInputMap.xml gets one LED per control (except those named in
    # -NoLed) plus -ExtraLeds as 'LABEL|CODE'. -NoInputMap leaves that file out.
    function New-LedFixture {
        param([switch]$NoTeknoParrotGroup, [int]$Buttons = 8, [string[]]$Extra = @(), [string[]]$Primary = @('CONTROL_JOY8WAY'), [string[]]$NoLed = @(), [string[]]$ExtraLeds = @(), [switch]$NoInputMap, [switch]$WhiteOnly, [string[]]$WhiteLeds = @())
        $root = Join-Path $TestDrive ('led-' + [guid]::NewGuid().ToString('N'))
        $led = Join-Path $root 'LEDBlinky'
        $profiles = Join-Path $root 'UserProfiles'
        $layoutRoot = Join-Path $root 'Manager'
        foreach ($d in @($led, $profiles, (Join-Path $layoutRoot 'Backups'), (Join-Path $layoutRoot 'State'), (Join-Path $layoutRoot 'Reports'))) { [void][System.IO.Directory]::CreateDirectory($d) }
        $controls = New-Object System.Collections.Generic.List[object]
        foreach ($n in 1..$Buttons) { [void]$controls.Add(@{ Name = "P1_BUTTON$n"; Codes = "KEYCODE_B$n"; Voice = '' }) }
        foreach ($d in @('UP', 'DOWN', 'LEFT', 'RIGHT')) { [void]$controls.Add(@{ Name = "P1_JOYSTICK_$d"; Codes = "KEYCODE_$d"; Voice = $d }) }
        [void]$controls.Add(@{ Name = 'START1'; Codes = 'KEYCODE_1'; Voice = 'Start Game' })
        [void]$controls.Add(@{ Name = 'COIN1'; Codes = 'KEYCODE_5'; Voice = 'Insert Coin' })
        foreach ($e in $Extra) { $parts = $e -split '\|'; [void]$controls.Add(@{ Name = $parts[0]; Codes = $parts[1]; Voice = '' }) }
        $nl = "`r`n"
        $lines = New-Object System.Collections.Generic.List[string]
        [void]$lines.Add('      <player number="0">')
        foreach ($pc in $Primary) { [void]$lines.Add(('        <control name="{0}" voice="" primaryControl="1" color="" inputCodes="" />' -f $pc)) }
        [void]$lines.Add('      </player>')
        [void]$lines.Add('      <player number="1">')
        foreach ($c in $controls) { [void]$lines.Add(('        <control name="{0}" voice="{1}" color="White" inputCodes="{2}" />' -f $c.Name, $c.Voice, $c.Codes)) }
        [void]$lines.Add('      </player>')
        $teknoGroup = if ($NoTeknoParrotGroup) { '' } else {
            "  <emulator emuname=`"TeknoParrot`" emuDesc=`"`">$nl" +
            "    <controlGroup groupName=`"DEFAULT`" voice=`"`" numPlayers=`"1`" alternating=`"0`" jukebox=`"0`">$nl" + ($lines -join $nl) + "$nl    </controlGroup>$nl" +
            "    <controlGroup groupName=`"MyOwnGame`" voice=`"Hand made`" numPlayers=`"1`" alternating=`"0`" jukebox=`"0`">$nl      <player number=`"1`">$nl        <control name=`"P1_BUTTON1`" voice=`"Fire`" color=`"Red`" />$nl      </player>$nl    </controlGroup>$nl" +
            "  </emulator>$nl"
        }
        $xml = "<?xml version=`"1.0`"?>$nl<dat>$nl  <emulator emuname=`"MAME`" emuDesc=`"`">$nl    <controlGroup groupName=`"pacman`" voice=`"Pac-Man`" numPlayers=`"1`" alternating=`"0`" jukebox=`"0`">$nl    </controlGroup>$nl  </emulator>$nl" + $teknoGroup + "</dat>$nl"
        $controlsPath = Join-Path $led 'LEDBlinkyControls.xml'
        [System.IO.File]::WriteAllText($controlsPath, $xml, (New-Object System.Text.UTF8Encoding $false))
        if (-not $NoInputMap) {
            $ports = New-Object System.Collections.Generic.List[string]
            $i = 0
            # Lights are RGB (red, green and blue ports) unless -WhiteOnly, or the control is named in -WhiteLeds (one 'S' port).
            $addLed = { param($label, $codes, $white) foreach ($t in $(if ($white) { @('S') } else { @('R', 'G', 'B') })) { $script:ledPortNumber++; [void]$ports.Add(('    <port number="{0}" label="{1}" type="{2}" inputCodes="{3}"/>' -f $script:ledPortNumber, $label, $t, $codes)) } }
            $script:ledPortNumber = 0
            foreach ($c in $controls) { if ($NoLed -notcontains $c.Name) { & $addLed ($c.Name -replace '_', '') $c.Codes ($WhiteOnly -or $WhiteLeds -contains $c.Name) } }
            foreach ($pc in $Primary) { if ($pc -eq 'CONTROL_TRACKBALL') { & $addLed 'TRACKBALL' 'TRACKBALL' ([bool]$WhiteOnly) } }
            foreach ($l in $ExtraLeds) { $parts = $l -split '\|'; & $addLed $parts[0] $parts[1] ([bool]$WhiteOnly) }
            $map = '<?xml version="1.0" encoding="UTF-8"?>' + $nl + '<dat>' + $nl + '  <ledController type="1" id="1" name="LEDWiz">' + $nl + ($ports -join $nl) + $nl + '  </ledController>' + $nl + '</dat>' + $nl
            [System.IO.File]::WriteAllText((Join-Path $led 'LEDBlinkyInputMap.xml'), $map, (New-Object System.Text.UTF8Encoding $false))
        }
        $layout = [pscustomobject]@{ Backups = (Join-Path $layoutRoot 'Backups'); State = (Join-Path $layoutRoot 'State'); Reports = (Join-Path $layoutRoot 'Reports') }
        return [pscustomobject]@{ Root = $root; Led = $led; Controls = $controlsPath; Profiles = $profiles; Layout = $layout; Install = [pscustomobject]@{ Root = $led; ControlsPath = $controlsPath } }
    }

    function New-LedProfile {
        param([string]$Dir, [string]$Name, [string]$Description = '', [string[]]$Mappings = @('P1ButtonStart', 'P1ButtonUp', 'P1ButtonDown', 'P1Button1', 'P1Button2', 'Coin1'))
        $buttons = ($Mappings | ForEach-Object { "<JoystickButtons><ButtonName>$_ name</ButtonName><InputMapping>$_</InputMapping></JoystickButtons>" }) -join ''
        $desc = if ($Description) { "<Description>$Description</Description>" } else { '' }
        $xml = "<GameProfile>$desc<GamePath>C:\Games\$Name.exe</GamePath><JoystickButtons>$buttons</JoystickButtons></GameProfile>"
        [System.IO.File]::WriteAllText((Join-Path $Dir "$Name.xml"), $xml)
    }

    # A controller evidence object shaped like Get-TpmControllerEvidence returns (contract TpmControllerEvidence/v1).
    function New-LedEvidence {
        param([string]$Status = 'Observed', [hashtable]$Devices = @{})
        return [pscustomobject]@{ ContractVersion = 'TpmControllerEvidence/v1'; EvidenceStatus = $Status; DeviceObservations = @($Devices.Keys | ForEach-Object { [pscustomobject]@{ DeviceClass = $_; Confidence = 'Medium'; Basis = 'Fixture'; Count = [int]$Devices[$_]; ReasonCodes = @() } }) }
    }

    function Get-LedHash { param([string]$Path) (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    function Get-LedBlock { param($Plan) return [string]$Plan.BlockText }
    function Get-LedDetailText { param($Plan) return ((Get-TpmLedPlanDetailBlocks -Plan $Plan | ForEach-Object { $_.Heading; $_.Lines }) -join "`n") }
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
}

Describe 'My controls offers the lighting step only when LEDBlinky is there' {
    BeforeEach {
        Mock Write-Log { }
        Mock Test-TpmLedBlinkyRunning { $false }
        Mock Write-TpmOutcome { }
        $script:ShownLines = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { $script:ShownLines.Add([string]$Text) }
        Mock Write-Host { }
        Mock Get-TpmControllerEvidence { $null }
        Mock Get-TpmControllerSalt { '' }
        Mock Get-TpmControllerSetNotice { [pscustomobject]@{ Text = ''; Color = 'White' } }
        Mock Get-TpmCabinetSummaryLines { @() }
        Mock Get-TpmLedLocalDriveRoots { @() }
        $script:SeenChoices = $null
        $script:ledBlinkyRoot = ''
        $script:lbRoot = ''
        $script:DryRun = $false
        $script:ControlsStateRoot = Join-Path $TestDrive ('controls-' + [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($script:ControlsStateRoot)
        $script:PfSaved = @($env:ProgramFiles, ${env:ProgramFiles(x86)})
        $env:ProgramFiles = Join-Path $TestDrive 'pf-none'
        ${env:ProgramFiles(x86)} = Join-Path $TestDrive 'pf86-none'
    }
    AfterEach {
        $env:ProgramFiles = $script:PfSaved[0]; ${env:ProgramFiles(x86)} = $script:PfSaved[1]
        $script:ledBlinkyRoot = ''; $script:lbRoot = ''; $script:DryRun = $false
    }

    It 'does not show L when there is no LEDBlinky, and shows it when a folder is saved or LEDBlinky is found beside LaunchBox' {
        Mock Read-TpmChoice { $script:SeenChoices = @($Choices); 'B' }
        Invoke-TpmControlsScreen -UserProfilesDir (Join-Path $TestDrive 'profiles') -StateRoot $script:ControlsStateRoot
        $script:SeenChoices | Should -Not -Contain 'L'
        ($script:ShownLines -join "`n") | Should -Not -Match 'Light up my buttons'

        $fx = New-LedFixture
        $script:ledBlinkyRoot = $fx.Led
        $script:ShownLines.Clear()
        Invoke-TpmControlsScreen -UserProfilesDir (Join-Path $TestDrive 'profiles') -StateRoot $script:ControlsStateRoot
        $script:SeenChoices | Should -Contain 'L'
        ($script:ShownLines -join "`n") | Should -Match 'L = Light up my buttons with LEDBlinky'

        $script:ledBlinkyRoot = ''
        $script:lbRoot = Join-Path $fx.Root 'LaunchBox'
        $script:SeenChoices = $null
        Invoke-TpmControlsScreen -UserProfilesDir (Join-Path $TestDrive 'profiles') -StateRoot $script:ControlsStateRoot
        $script:SeenChoices | Should -Contain 'L'
    }

    It 'never offers L in preview mode, even when LEDBlinky is saved' {
        $fx = New-LedFixture
        $script:ledBlinkyRoot = $fx.Led
        $script:DryRun = $true
        Mock Read-TpmChoice { $script:SeenChoices = @($Choices); 'B' }
        Invoke-TpmControlsScreen -UserProfilesDir (Join-Path $TestDrive 'profiles') -StateRoot $script:ControlsStateRoot
        $script:SeenChoices | Should -Not -Contain 'L'
        ($script:ShownLines -join "`n") | Should -Not -Match 'Light up my buttons'
    }

    It 'choosing L and then skipping changes nothing in LEDBlinky and saves nothing' {
        $fx = New-LedFixture
        $script:ledBlinkyRoot = $fx.Led
        $script:TpmOwnedLayout = $fx.Layout
        $before = Get-LedHash $fx.Controls
        $script:Answers = New-Object System.Collections.Queue
        foreach ($a in @('L', 'B', 'B')) { $script:Answers.Enqueue($a) }   # menu L, LEDBlinky step "skip", menu Back
        Mock Read-TpmChoice { $script:Answers.Dequeue() }
        Mock Read-TpmLedMyColors { [pscustomobject]@{ Rgb = 'Yes'; Kinds = @{}; Games = @{}; Lights = @{} } }
        Mock Save-Config { $true }
        Invoke-TpmControlsScreen -UserProfilesDir $fx.Profiles -StateRoot $script:ControlsStateRoot
        $script:Answers.Count | Should -Be 0
        Get-LedHash $fx.Controls | Should -Be $before
        @(Get-ChildItem -LiteralPath $fx.Layout.Backups -Force).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath $fx.Layout.State -Force -Filter 'LEDBlinky-Undo-*').Count | Should -Be 0
        Should -Invoke Save-Config -Times 0 -Exactly
    }
}

Describe 'The optional lighting step' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-TpmText { }
        $script:ledBlinkyRoot = ''
    }
    AfterEach { $script:ledBlinkyRoot = '' }

    It 'is skipped in preview mode and in unattended runs: no search, no question, no step' {
        $fx = New-LedFixture
        Mock Invoke-TpmLedBlinkyLocate { $fx.Install }
        Mock Invoke-TpmLedBlinkyStep { }
        Mock Save-Config { $true }
        Invoke-TpmLedBlinkyOptionalStep -UserProfilesDir $fx.Profiles -Layout $fx.Layout -SavedFolder $fx.Led -PreviewMode
        Invoke-TpmLedBlinkyOptionalStep -UserProfilesDir $fx.Profiles -Layout $fx.Layout -SavedFolder $fx.Led -Unattended
        Should -Invoke Invoke-TpmLedBlinkyLocate -Times 0 -Exactly
        Should -Invoke Invoke-TpmLedBlinkyStep -Times 0 -Exactly
        Should -Invoke Save-Config -Times 0 -Exactly
    }

    It 'saves the folder the player picked, and saves nothing when the folder did not change' {
        $fx = New-LedFixture
        Mock Invoke-TpmLedBlinkyLocate { $fx.Install }
        Mock Invoke-TpmLedBlinkyStep { }
        Mock Save-Config { $true }
        Invoke-TpmLedBlinkyOptionalStep -UserProfilesDir $fx.Profiles -Layout $fx.Layout -SavedFolder $fx.Led
        Should -Invoke Invoke-TpmLedBlinkyStep -Times 1 -Exactly
        Should -Invoke Save-Config -Times 0 -Exactly
        Invoke-TpmLedBlinkyOptionalStep -UserProfilesDir $fx.Profiles -Layout $fx.Layout -SavedFolder 'Z:\old-ledblinky'
        $script:ledBlinkyRoot | Should -Be $fx.Led
        Should -Invoke Save-Config -Times 1 -Exactly
    }

    It 'asks the player nothing more and runs no step when LEDBlinky is not found or skipped' {
        Mock Invoke-TpmLedBlinkyLocate { $null }
        Mock Invoke-TpmLedBlinkyStep { }
        Mock Save-Config { $true }
        Invoke-TpmLedBlinkyOptionalStep -UserProfilesDir $TestDrive -Layout ([pscustomobject]@{}) -SavedFolder ''
        Should -Invoke Invoke-TpmLedBlinkyStep -Times 0 -Exactly
        Should -Invoke Save-Config -Times 0 -Exactly
    }
}

Describe 'Entries TeknoParrot Manager added earlier follow the player''s buttons' {
    BeforeEach {
        Mock Write-Log { }
        Mock Test-TpmLedBlinkyRunning { $false }
        Mock Write-TpmOutcome { }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File }
        # Colors are the easiest honest "the lights should change": Start becomes orange for every game.
        $script:Orange = [pscustomobject]@{ Rgb = 'Yes'; Kinds = @{ Start = 'Orange' }; Games = @{}; Lights = @{} }
        # A cabinet with two games already added by TPM, one game of the player's own ('MyOwnGame' is in the fixture), and the add saved.
        function New-LedAddedFixture {
            $fx = New-LedFixture
            New-LedProfile -Dir $fx.Profiles -Name 'AkaiKatana'
            New-LedProfile -Dir $fx.Profiles -Name 'Spikeout'
            New-LedProfile -Dir $fx.Profiles -Name 'MyOwnGame'
            $first = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -StateFolder $fx.Layout.State
            (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $first -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
            return $fx
        }
        function Get-LedGroupText { param([string]$Text, [string]$Key) [regex]::Match($Text, ('<controlGroup\s+groupName="{0}".*?</controlGroup>' -f $Key), 'Singleline').Value }
    }

    It 'a game TPM added is refreshed when its lights should change, in one write, and nothing else changes' {
        $fx = New-LedAddedFixture
        $before = [System.IO.File]::ReadAllText($fx.Controls)
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        $plan.Updates.Count | Should -Be 2
        $plan.Groups.Count | Should -Be 0
        @($plan.SkippedExisting) | Should -Be @('MyOwnGame')
        $script:RealWriter = (Get-Command -Name Write-TpmAtomicTextFile -CommandType Function).ScriptBlock
        Mock Write-TpmAtomicTextFile { & $script:RealWriter -Path $Path -Text $Text -Validate $Validate -Operation $Operation }
        $result = Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout
        $result.Outcome | Should -Be 'SAVED'
        $result.Updated | Should -Be 2
        $result.Summary | Should -Be 'Updated the lights for 2 games and added 0 new games. A copy of your LEDBlinky file was saved first. You can undo this.'
        Should -Invoke Write-TpmAtomicTextFile -Times 1 -Exactly -ParameterFilter { $Operation -eq 'LEDBlinky control file write' }
        $after = [System.IO.File]::ReadAllText($fx.Controls)
        (Get-LedGroupText $after 'AkaiKatana') | Should -Match 'name="START1"[^>]*color="Orange"'
        (Get-LedGroupText $after 'Spikeout') | Should -Match 'name="START1"[^>]*color="Orange"'
        (Get-LedGroupText $before 'AkaiKatana') | Should -Not -Match 'Orange'
        # Every byte outside the two refreshed groups is the same as before; the player's own group is untouched.
        foreach ($key in @('AkaiKatana', 'Spikeout')) { $before = $before.Replace((Get-LedGroupText $before $key), ''); $after = $after.Replace((Get-LedGroupText $after $key), '') }
        $after | Should -BeExactly $before
        $receipt = [System.IO.File]::ReadAllText((Get-ChildItem $fx.Layout.State -Filter 'LEDBlinky-Undo-*.json' | Sort-Object Name | Select-Object -Last 1).FullName) | ConvertFrom-Json
        @($receipt.Replaced).Count | Should -Be 2
        @($receipt.Replaced)[0].OldText | Should -Match '^<controlGroup'
    }

    It 'a game the player edited in LEDBlinky is kept as it is and counted; the other games are still refreshed' {
        $fx = New-LedAddedFixture
        $text = [System.IO.File]::ReadAllText($fx.Controls)
        $mine = (Get-LedGroupText $text 'AkaiKatana').Replace('voice="Akai Katana"', 'voice="My own words"').Replace('voice="AkaiKatana"', 'voice="My own words"')
        $mine | Should -Not -BeExactly (Get-LedGroupText $text 'AkaiKatana')
        [System.IO.File]::WriteAllText($fx.Controls, $text.Replace((Get-LedGroupText $text 'AkaiKatana'), $mine), (New-Object System.Text.UTF8Encoding $false))
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        @($plan.Updates | ForEach-Object { $_.Key }) | Should -Be @('Spikeout')
        @($plan.ChangedByUser) | Should -Be @('AkaiKatana')
        Write-TpmLedPreview -Plan $plan -Layout $fx.Layout
        Should -Invoke Write-TpmOutcome -Times 1 -Exactly -ParameterFilter { ($Done -join ' ') -match '1 game was changed by you in LEDBlinky, so it is left as it is\.' -and ($Done -join ' ') -match '2 games already have lights from TeknoParrot Manager\. 1 of them needs new lights because your buttons changed\.' }
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        $after = [System.IO.File]::ReadAllText($fx.Controls)
        (Get-LedGroupText $after 'AkaiKatana') | Should -BeExactly $mine
        (Get-LedGroupText $after 'Spikeout') | Should -Match 'Orange'
    }

    It 'nothing is refreshed when the lights would not change' {
        $fx = New-LedAddedFixture
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -StateFolder $fx.Layout.State
        $plan.Updates.Count | Should -Be 0
        $plan.Groups.Count | Should -Be 0
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'FAILED'
    }

    It 'undo after a refresh gives back the exact bytes from before it, and a second undo takes the first add away' {
        $fx = New-LedFixture
        $original = Get-LedHash $fx.Controls
        New-LedProfile -Dir $fx.Profiles -Name 'AkaiKatana'
        New-LedProfile -Dir $fx.Profiles -Name 'Spikeout'
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan (Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -StateFolder $fx.Layout.State) -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        $afterAdd = Get-LedHash $fx.Controls
        New-LedProfile -Dir $fx.Profiles -Name 'NewGame'
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        $plan.Updates.Count | Should -Be 2
        $plan.Groups.Count | Should -Be 1
        $result = Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout
        $result.Outcome | Should -Be 'SAVED'
        $result.Summary | Should -Match 'Updated the lights for 2 games and added 1 new game\.'
        Get-LedHash $fx.Controls | Should -Not -Be $afterAdd
        $undo = Invoke-TpmLedBlinkyUndo -Install $fx.Install -Layout $fx.Layout
        $undo.Outcome | Should -Be 'SAVED'
        $undo.Summary | Should -Be 'Put back the lights from before your last change. Everything else was kept.'
        Get-LedHash $fx.Controls | Should -Be $afterAdd
        (Invoke-TpmLedBlinkyUndo -Install $fx.Install -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        Get-LedHash $fx.Controls | Should -Be $original
    }

    It 'undo leaves a refreshed game alone when the player changed it since, and says so' {
        $fx = New-LedAddedFixture
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        $text = [System.IO.File]::ReadAllText($fx.Controls)
        $akai = Get-LedGroupText $text 'AkaiKatana'
        [System.IO.File]::WriteAllText($fx.Controls, $text.Replace($akai, $akai.Replace('Orange', 'Purple')), (New-Object System.Text.UTF8Encoding $false))
        $undo = Invoke-TpmLedBlinkyUndo -Install $fx.Install -Layout $fx.Layout
        $undo.Outcome | Should -Be 'SAVED'
        $undo.Summary | Should -Match '1 game was changed by you since, so it was left as it is\.'
        $now = [System.IO.File]::ReadAllText($fx.Controls)
        (Get-LedGroupText $now 'AkaiKatana') | Should -Match 'Purple'
        (Get-LedGroupText $now 'Spikeout') | Should -Not -Match 'Orange'
    }

    It 'a record from an older release (no Replaced list) still undoes, and its games are still refreshed' {
        $fx = New-LedAddedFixture
        $recordFile = Get-ChildItem $fx.Layout.State -Filter 'LEDBlinky-Undo-*.json' | Select-Object -First 1
        $old = [System.IO.File]::ReadAllText($recordFile.FullName) | ConvertFrom-Json
        $old.PSObject.Properties.Remove('Replaced')
        [System.IO.File]::WriteAllText($recordFile.FullName, ($old | ConvertTo-Json -Depth 4))
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        $plan.Updates.Count | Should -Be 2
        $undo = Invoke-TpmLedBlinkyUndo -Install $fx.Install -Layout $fx.Layout
        $undo.Outcome | Should -Be 'SAVED'
        $undo.Summary | Should -Be 'Removed the 2 LEDBlinky entries this tool added. Everything else was kept.'
        [System.IO.File]::ReadAllText($fx.Controls) | Should -Not -Match 'AkaiKatana'
    }

    It 'if taking the new text out would not give back the original bytes, nothing is written' {
        $fx = New-LedAddedFixture
        $before = Get-LedHash $fx.Controls
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        $script:RealWriter = (Get-Command -Name Write-TpmAtomicTextFile -CommandType Function).ScriptBlock
        # The text that would be written has one extra changed byte outside the planned places.
        Mock Write-TpmAtomicTextFile { & $script:RealWriter -Path $Path -Text $Text.Replace('MyOwnGame', 'MyOwnGamX') -Validate $Validate -Operation $Operation }
        $result = Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout
        $result.Outcome | Should -Be 'FAILED'
        Get-LedHash $fx.Controls | Should -Be $before
        @(Get-ChildItem $fx.Layout.State -Filter 'LEDBlinky-Undo-*.json' | Where-Object { $_.Name -notlike '*.undone.json' }).Count | Should -Be 1
    }

    It 'refuses while LEDBlinky is open and when the file changed after the preview; either way nothing is written' {
        $fx = New-LedAddedFixture
        $before = Get-LedHash $fx.Controls
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        Mock Test-TpmLedBlinkyRunning { $true }
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'FAILED'
        Get-LedHash $fx.Controls | Should -Be $before
        Mock Test-TpmLedBlinkyRunning { $false }
        [System.IO.File]::AppendAllText($fx.Controls, ' ')
        $changed = Get-LedHash $fx.Controls
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Summary | Should -Match 'changed after the preview'
        Get-LedHash $fx.Controls | Should -Be $changed
    }

    It 'logs one line for the run' {
        $fx = New-LedAddedFixture
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $msg -match '^LEDBlinky add/update: added=0 updated=2 kept=1; backup=.+LEDBlinkyControls\.xml; receipt=.+\.json$' }
    }
}

Describe 'The guide, the lights and the apply plan name the same button' {
    BeforeEach {
        Mock Write-Log { }
        Mock Test-TpmLedBlinkyRunning { $false }
        Mock Write-TpmOutcome { }
        Mock Write-TpmText { }
        Mock Get-Process {} -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File }
        $script:Root = Join-Path $TestDrive ('r-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:Dir = Join-Path $script:Root 'UserProfiles'
        $script:Game = Join-Path $script:Root 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:Dir)
        [void][System.IO.Directory]::CreateDirectory($script:Game)
        # The player's cabinet: the keys learned for the given buttons, the card key (or none) and the answers for lettered controls.
        function New-LedCabinet {
            param([hashtable]$Keys = @{}, [hashtable]$Arrangement = @{}, [int]$Buttons = 0)
            $cabinet = Read-TpmCabinetState -StateRoot (Join-Path $TestDrive ('cab-' + [guid]::NewGuid().ToString('N')))
            $records = @{}
            foreach ($name in $Keys.Keys) { $records[$name] = @{ Key = $Keys[$name]; Source = 'PressedByPlayer' } }
            if ($records.Count -gt 0) { Set-TpmCabinetKeys -State $cabinet -Keys $records -ButtonsPerPlayer $Buttons }
            foreach ($mapping in $Arrangement.Keys) { Set-TpmCabinetArrangement -State $cabinet -Mapping $mapping -Control $Arrangement[$mapping] }
            return $cabinet
        }
        # One game as the guide, the lights and the apply plan each read it: a profile in the player's UserProfiles and the game's own file.
        function New-LedGame {
            param([string]$Name, [object[]]$Controls, $Fx = $null)
            $path = New-FuGame -Dir $script:Dir -GameDir $script:Game -Name $Name -Controls $Controls
            if ($Fx) { Copy-Item -LiteralPath $path -Destination (Join-Path $Fx.Profiles ($Name + '.xml')) }
            return $path
        }
        function Get-LedCells { param($Guide, [string]$Mapping) @($Guide.Rows | Where-Object { $_.Cells[3] -ceq $Mapping })[0].Cells }
    }

    It 'a lettered control the player placed on Button 2 shows Button 2 in the guide, lights P1_BUTTON2 and is planned for Button 2' {
        $fx = New-LedFixture
        $path = New-LedGame -Name 'LetterGame' -Fx $fx -Controls @(, @('Button A', 'LetterButtonA', 'empty'))
        $cabinet = New-LedCabinet -Keys @{ P1Button2 = 'Left Shift'; P1Button1 = 'Left Ctrl' } -Arrangement @{ 'LetterButtonA|None' = 'P1Button2' }
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Letter Game' -Cabinet $cabinet
        (Get-LedCells $guide 'LetterButtonA')[1] | Should -Be 'Button 2 (key: Left Shift)'
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $cabinet -StateFolder $fx.Layout.State
        $plan.BlockText | Should -Match 'name="P1_BUTTON2" voice="Button A"'
        $plan.BlockText | Should -Not -Match 'name="P1_BUTTON1"'
        $preview = Invoke-FuApply -Path $path -Keys @{ 'P1Button2|None' = 'LShiftKey' } -Arrangement @{ 'LetterButtonA|None' = 'P1Button2' }
        @($preview.Slots | Where-Object { $_.Mapping -ceq 'LetterButtonA|None' })[0].Meaning | Should -BeExactly 'P1Button2'
        (@(Get-TpmGameControlAssignment -Doc (Read-Xml $path) -Cabinet $cabinet)[0]).Source | Should -Be 'PlayerAnswer'
    }

    It 'a Pokken-style game: its own names do not block the lights, its lettered button is lit where the player put it, and the card button has its own words' {
        $fx = New-LedFixture
        $controls = @(@('Player 1 Up', 'PokkenButtonUp', 'empty'), @('Start', 'PokkenButtonStart', 'empty'), @('Button A', 'PokkenButtonA', 'empty'), @('Insert AIME Card', 'ExtensionOne13', 'empty'))
        $path = New-LedGame -Name 'FightGame' -Fx $fx -Controls $controls
        $cabinet = New-LedCabinet -Keys @{ P1ButtonUp = 'Up arrow'; P1ButtonStart = '1'; P1Button3 = 'A'; Card = '7' } -Arrangement @{ 'PokkenButtonA|None' = 'P1Button3' }
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Fight Game' -Cabinet $cabinet
        (Get-LedCells $guide 'PokkenButtonUp')[1] | Should -Be 'Joystick up (key: Up arrow)'
        (Get-LedCells $guide 'PokkenButtonStart')[1] | Should -Be 'Start (key: 1)'
        (Get-LedCells $guide 'PokkenButtonA')[1] | Should -Be 'Button 3 (key: A)'
        (Get-LedCells $guide 'ExtensionOne13')[1] | Should -Be 'Card button (key: 7)'
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $cabinet -StateFolder $fx.Layout.State
        foreach ($name in @('P1_JOYSTICK_UP', 'START1', 'P1_BUTTON3')) { $plan.BlockText | Should -Match ('name="{0}"' -f $name) }
        # TPM has no LED to give the card button, so it is asked about and never written.
        @($plan.Groups[0].NeedsChoice | ForEach-Object { $_.Label }) | Should -Be @('Insert AIME Card')
    }

    It 'a card button the player skipped says so, and is not written to LEDBlinky' {
        $fx = New-LedFixture
        $path = New-LedGame -Name 'FightGame' -Fx $fx -Controls @(@('Button 1', 'P1Button1', 'empty'), @('Insert AIME Card', 'ExtensionOne13', 'empty'))
        $cabinet = New-LedCabinet -Keys @{ P1Button1 = 'Left Ctrl' }
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Fight Game' -Cabinet $cabinet
        (Get-LedCells $guide 'ExtensionOne13')[1] | Should -Be 'Card button not set'
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $cabinet -StateFolder $fx.Layout.State
        $plan.BlockText | Should -Match 'name="P1_BUTTON1"'
        $plan.BlockText | Should -Not -Match 'Card'
        @($plan.Groups[0].NeedsChoice | ForEach-Object { $_.Label }) | Should -Be @('Insert AIME Card')
        (Get-TpmLedNeedsChoiceCount -Plan $plan) | Should -BeGreaterThan 0
    }

    It 'a lettered control with no answer is never written to LEDBlinky and the guide tells the player where to pick a button' {
        $fx = New-LedFixture
        $path = New-LedGame -Name 'LetterGame' -Fx $fx -Controls @(@('Button 1', 'P1Button1', 'empty'), @('Button B', 'LetterButtonB', 'empty'))
        $cabinet = New-LedCabinet -Keys @{ P1Button1 = 'Left Ctrl' }
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Letter Game' -Cabinet $cabinet
        (Get-LedCells $guide 'LetterButtonB')[1] | Should -Be 'Pick a button for this: Controls > Learn my arcade buttons'
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $cabinet -StateFolder $fx.Layout.State
        ([regex]::Matches($plan.BlockText, '<control name=')).Count | Should -Be 1
        @($plan.Groups[0].NeedsChoice | ForEach-Object { $_.Label }) | Should -Be @('Button B')
        @(Get-TpmGameControlAssignment -Doc (Read-Xml $path) -Cabinet $cabinet | Where-Object { $_.Mapping -ceq 'LetterButtonB' })[0].State | Should -Be 'AskPlayer'
    }

    It 'a button the player''s cabinet does not have is said so in the guide and listed as not on the cabinet, not lit' {
        $fx = New-LedFixture
        $path = New-LedGame -Name 'BigGame' -Fx $fx -Controls @(@('Button 1', 'P1Button1', 'empty'), @('Button 3', 'P1Button3', 'empty'))
        $cabinet = New-LedCabinet -Keys @{ P1Button1 = 'Left Ctrl'; P1Button2 = 'Left Alt' } -Buttons 2
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Big Game' -Cabinet $cabinet
        (Get-LedCells $guide 'P1Button3')[1] | Should -Be 'Your cabinet has no button for this'
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $cabinet -StateFolder $fx.Layout.State
        $plan.BlockText | Should -Not -Match 'name="P1_BUTTON3"'
        @($plan.Groups[0].NotOnCabinet) | Should -Be @('Button 3')
    }

    It 'a direction the game calls something else is not lit, and a numbered button past 8 keeps the game''s own number' {
        $fx = New-LedFixture -Buttons 16
        $path = New-LedGame -Name 'OddGame' -Fx $fx -Controls @(@('Menu Down', 'P1ButtonDown', 'empty'), @('Button 12', 'P1Button12', 'empty'))
        $cabinet = New-LedCabinet
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $cabinet -StateFolder $fx.Layout.State
        $plan.BlockText | Should -Match 'name="P1_BUTTON12"'
        $plan.BlockText | Should -Not -Match 'JOYSTICK_DOWN'
        @($plan.Groups[0].NeedsChoice | ForEach-Object { $_.Label }) | Should -Be @('Menu Down')
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Odd Game' -Cabinet $cabinet
        (Get-LedCells $guide 'P1ButtonDown')[1] | Should -Be 'I''m not sure what this does'
    }

    It 'a player who moves a lettered button gets the lights of a game added earlier refreshed, and undo puts the old light back' {
        $fx = New-LedFixture
        $path = New-LedGame -Name 'LetterGame' -Fx $fx -Controls @(, @('Button A', 'LetterButtonA', 'empty'))
        $before = New-LedCabinet -Keys @{ P1Button2 = 'Left Shift'; P1Button3 = 'A' } -Arrangement @{ 'LetterButtonA|None' = 'P1Button2' }
        $first = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $before -StateFolder $fx.Layout.State
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $first -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        $afterAdd = Get-LedHash $fx.Controls
        $moved = New-LedCabinet -Keys @{ P1Button2 = 'Left Shift'; P1Button3 = 'A' } -Arrangement @{ 'LetterButtonA|None' = 'P1Button3' }
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -CabinetState $moved -StateFolder $fx.Layout.State
        @($plan.Updates | ForEach-Object { $_.Key }) | Should -Be @('LetterGame')
        $plan.Groups.Count | Should -Be 0
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        $text = [System.IO.File]::ReadAllText($fx.Controls)
        $group = [regex]::Match($text, '<controlGroup\s+groupName="LetterGame".*?</controlGroup>', 'Singleline').Value
        $group | Should -Match 'name="P1_BUTTON3"'
        $group | Should -Not -Match 'name="P1_BUTTON2"'
        (Invoke-TpmLedBlinkyUndo -Install $fx.Install -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        Get-LedHash $fx.Controls | Should -Be $afterAdd
    }

    It 'the guide says where the button order comes from' {
        $path = New-LedGame -Name 'LetterGame' -Controls @(@('Button 1', 'P1Button1', 'empty'), @('Button A', 'LetterButtonA', 'empty'))
        (Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Letter Game' -Cabinet (New-LedCabinet)).OrderFrom | Should -Be 'the game''s own control list'
        (Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Letter Game' -Cabinet (New-LedCabinet -Arrangement @{ 'LetterButtonA|None' = 'P1Button2' })).OrderFrom | Should -Match '^(your answer and the game''s own control list|the game''s own control list and your answer)$'
    }

    It 'the game guide does not claim an original arcade order' {
        $path = New-LedGame -Name 'LetterGame' -Controls @(@('Button 1', 'P1Button1', 'empty'))
        $guide = Get-TpmGameControlGuide -Doc (Read-Xml $path) -Title 'Letter Game' -Cabinet (New-LedCabinet)
        $note = @($guide.Lines | Where-Object { $_ -like '"Your control"*' })
        $note.Count | Should -Be 1
        $note[0] | Should -Not -Match 'original arcade order'
        $note[0] | Should -Match '^"Your control" is the cabinet button TeknoParrot Manager uses for it\. You can change it in Controls\.'
    }
}

Describe 'The LEDBlinky step says only what is true' {
    BeforeEach {
        Mock Write-Log { }
        Mock Test-TpmLedBlinkyRunning { $false }
        Mock Write-TpmOutcome { }
        Mock Write-Host { }
        Mock Get-TpmControllerEvidence { $null }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File }
        $script:ShownLines = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { $script:ShownLines.Add([string]$Text) }
        $script:Orange = [pscustomobject]@{ Rgb = 'Yes'; Kinds = @{ Start = 'Orange' }; Games = @{}; Lights = @{} }
        Mock Read-TpmLedMyColors { $script:Orange }
        function New-LedAddedStepFixture {
            $fx = New-LedFixture
            New-LedProfile -Dir $fx.Profiles -Name 'AkaiKatana'
            $first = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -StateFolder $fx.Layout.State
            (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $first -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
            return $fx
        }
    }

    It 'after a refresh-only add, U asks to undo the last change, not only the last add' {
        $fx = New-LedAddedStepFixture
        $plan = Get-TpmLedExportPlan -UserProfilesDir $fx.Profiles -ControlsPath $fx.Controls -MyColors $script:Orange -StateFolder $fx.Layout.State
        $plan.Groups.Count | Should -Be 0
        $plan.Updates.Count | Should -Be 1
        (Invoke-TpmLedBlinkyAdd -Install $fx.Install -Plan $plan -Layout $fx.Layout).Outcome | Should -Be 'SAVED'
        Mock Read-TpmChoice { 'U' }
        $script:AskedPrompt = $null
        Mock Read-TpmYesNo { $script:AskedPrompt = $Prompt; 'N' }
        Invoke-TpmLedBlinkyStep -Install $fx.Install -UserProfilesDir $fx.Profiles -Layout $fx.Layout
        $script:AskedPrompt | Should -Be 'Undo the last change this tool made to LEDBlinky?'
    }

    It 'the color screen opens when there are no new games, and does not stop with an error' {
        $fx = New-LedAddedStepFixture
        $script:Answers = New-Object System.Collections.Queue
        foreach ($a in @('M', 'B')) { $script:Answers.Enqueue($a) }
        Mock Read-TpmChoice { $script:Answers.Dequeue() }
        Mock Invoke-TpmLedChangeColor { }
        Mock Write-TpmLedPreview { }
        Invoke-TpmLedBlinkyStep -Install $fx.Install -UserProfilesDir $fx.Profiles -Layout $fx.Layout
        Should -Invoke Invoke-TpmLedChangeColor -Times 1 -Exactly
        @($script:ShownLines | Where-Object { $_ -like 'The color screen stopped*' }).Count | Should -Be 0
    }

    It 'a failed preview shows the plain sentence first and keeps the raw error out of the screen text and in the log' {
        $fx = New-LedFixture
        $script:Answers = New-Object System.Collections.Queue
        foreach ($a in @('P', 'B')) { $script:Answers.Enqueue($a) }
        Mock Read-TpmChoice { $script:Answers.Dequeue() }
        Mock Get-TpmLedExportPlan { throw 'boom' }
        $script:LoggedLines = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { $script:LoggedLines.Add([string]$msg) }
        Invoke-TpmLedBlinkyStep -Install $fx.Install -UserProfilesDir $fx.Profiles -Layout $fx.Layout
        $shown = @($script:ShownLines | Where-Object { $_ -like 'LEDBlinky preview stopped*' })
        $shown.Count | Should -Be 1
        $shown[0] | Should -Match '^LEDBlinky preview stopped\. Your LEDBlinky files were not changed\.'
        @($script:ShownLines | Where-Object { $_ -match 'boom' }).Count | Should -Be 0
        @($script:LoggedLines | Where-Object { $_ -match 'LEDBlinky preview failed.*boom' }).Count | Should -Be 1
    }
}
