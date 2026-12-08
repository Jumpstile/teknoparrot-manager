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
