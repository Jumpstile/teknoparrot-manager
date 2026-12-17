#Requires -Module Pester

# Sweep fix 23: seven things a player sees or loses in bezel setup, AutoSync, registration and controls.
#   B6   Use my bezel folder: games that are registered but cannot be used are not reported as "no registered games".
#   B7   The Eggman DAT list ZIP in the game ZIP folder is not listed, planned or extracted as a game.
#   B12  AutoSync registration: a second copy of a game is reported when the first copy filled a profile that was blank before the run.
#   B13  Picking a profile by hand fills a profile that TeknoParrot left blank (it is not refused as "already exists").
#   B15  Change a control by hand: a pad button used on another pad does not block the same button; one used on the same pad does.
#   B16  Learn my arcade buttons: the standard-keys check asks for its two buttons even when their own keys are already kept.
#   B17  Learn my arcade buttons: stopping partway keeps the saved key of every control that was never asked.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Every game, ZIP and profile is a fake file under TestDrive. Each It names the product mutation that makes it fail.
# What this CANNOT prove: that a real encoder or pad sends these keys, that a real game starts with a filled profile,
# or how a real bezel collection matches.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Sweep fix 23 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-sweepfix23-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    # AutoSync loads its progress module from the folder of the file that holds its functions.
    $progressDirectory = Join-Path $TestDrive 'scripts'
    [void][System.IO.Directory]::CreateDirectory($progressDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressDirectory 'TpmProgress.psm1') -Force
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:PostgresRecoveryResumeState = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'sweepfix23.log'
    $script:logWarnShown = $false
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $FuzzyAutoThreshold = 0.72
    $FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'),
        [System.StringComparer]::OrdinalIgnoreCase)

    function New-S23File {
        param([string]$Path, [string]$Text = 'fixture')
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
    }
    function New-S23Zip {
        param([string]$Path, [string]$EntryName)
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::CreateNew)
        try {
            $archive = New-Object System.IO.Compression.ZipArchive($stream, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                $entry = $archive.CreateEntry($EntryName)
                $writer = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding $false))
                try { $writer.Write('fixture') } finally { $writer.Dispose() }
            } finally { $archive.Dispose() }
        } finally { $stream.Dispose() }
    }
    function New-S23Root {
        $root = Join-Path $TestDrive ('s23-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        foreach ($name in 'Games', 'UserProfiles', 'GameProfiles', 'TeknoParrot') { [void][System.IO.Directory]::CreateDirectory((Join-Path $root $name)) }
        return $root
    }
    function Get-S23Bytes { param([string]$Path) return [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path)) }
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    # The progress module was imported from this file's TestDrive; do not leave it loaded for the next file.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'Use my bezel folder: registered games that cannot be used (B6)' {
    BeforeEach {
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-Log {}
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File }
        $script:root = Join-Path $TestDrive ('s23-bezel-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $png = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x41)
        [void][System.IO.Directory]::CreateDirectory((Join-Path $script:root 'bezels'))
        [System.IO.File]::WriteAllBytes((Join-Path $script:root 'bezels\The House of the Dead 4.png'), $png)
        Mock Read-PathWithBrowse { return (Join-Path $script:root 'bezels') }
        Mock Read-TpmChoice { return 'F' }
    }

    It 'does not say there are no registered games when every registered game was refused, and says what to check' {
        # Mutation: bring back the one "No registered games were found" line -> the player is told the games do not exist, with no next step.
        $profiles = Join-Path $script:root 'UserProfiles'
        New-S23File (Join-Path $profiles 'HOTD4.xml') ('<GameProfile><GameNameInternal>The House of the Dead 4</GameNameInternal><GamePath>{0}</GamePath></GameProfile>' -f (Join-Path $script:root 'games\HOTD4\missing.exe'))
        Invoke-TpmBezelSetup -UserProfilesDir $profiles -StateRoot (Join-Path $script:root 'state')
        $text = $script:said -join ' '
        $text | Should -Not -Match 'No registered games were found'
        $text | Should -Match 'None of your registered games could be used \(1 game skipped\)'
        $text | Should -Match 'nothing was changed'
        $text | Should -Match 'drive with your games is connected'
        Test-Path -LiteralPath (Join-Path $script:root 'games') | Should -BeFalse
    }

    It 'still says there are no registered games when there are none' {
        $profiles = Join-Path $script:root 'UserProfiles'
        [void][System.IO.Directory]::CreateDirectory($profiles)
        Invoke-TpmBezelSetup -UserProfilesDir $profiles -StateRoot (Join-Path $script:root 'state')
        $text = $script:said -join ' '
        $text | Should -Match 'No registered games were found\. Nothing was changed\.'
        $text | Should -Not -Match 'could be used'
    }
}

Describe 'Game ZIP folder: the Eggman DAT list is not a game (B7)' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-Host {}
        Mock Write-TpmCompactExtractionProgress {}
        $script:root = New-S23Root
        $script:zips = Join-Path $script:root 'Zips'
        New-S23Zip -Path (Join-Path $script:zips 'Real Game.zip') -EntryName 'game.exe'
        New-S23Zip -Path (Join-Path $script:zips 'TeknoParrot Collection 2026-08-22_RomVault.zip') -EntryName 'TeknoParrot Collection_RomVault.dat'
        New-S23Zip -Path (Join-Path $script:zips '!TeknoParrot Collection - Notes.zip') -EntryName 'notes.txt'
    }

    It 'leaves the DAT list ZIP out of the game picker, the AutoSync plan and the unattended selection' {
        # Mutation: keep only the "!TeknoParrot Collection" name rule -> the DAT list is listed as a game and AutoSync would unpack it into the games folder.
        $listed = @(Get-TpmTopLevelZipSourceFiles -ZipSource $script:zips -ProgressLabel 'Sweep fix 23 picker' -ExcludeCollectionArchives | ForEach-Object { $_.BaseName })
        $listed | Should -Be @('Real Game')
        Test-TpmAutoSyncZipSelected -RawName 'TeknoParrot Collection 2026-08-22_RomVault' | Should -BeFalse
        Test-TpmAutoSyncZipSelected -RawName 'Real Game' | Should -BeTrue
        $sync = Invoke-AutoSync -zipSource $script:zips -installFolder (Join-Path $script:root 'Games') -syncStatePath (Join-Path $script:root 'Games\TeknoParrot-Manager.syncstate.json') `
            -DryRun $true -retroBat $false -datIndex @{} -userProfilesDir (Join-Path $script:root 'UserProfiles')
        $sync.WouldSync | Should -Be 1
        Get-ChildItem -LiteralPath (Join-Path $script:root 'Games') -Directory | Should -BeNullOrEmpty
    }

    It 'still treats a game whose name only starts like the collection files as a game' {
        New-S23Zip -Path (Join-Path $script:zips 'TeknoParrot Racing Game.zip') -EntryName 'game.exe'
        $listed = @(Get-TpmTopLevelZipSourceFiles -ZipSource $script:zips -ProgressLabel 'Sweep fix 23 picker' -ExcludeCollectionArchives | ForEach-Object { $_.BaseName })
        $listed | Should -Contain 'TeknoParrot Racing Game'
        Test-TpmAutoSyncZipSelected -RawName 'TeknoParrot Racing Game' | Should -BeTrue
    }
}

Describe 'AutoSync registration: a second copy of a game (B12)' {
    BeforeEach {
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File -ErrorAction SilentlyContinue }
        Mock Test-TpmRegistrationLedgerConfigured { return $false }
        Mock Test-TpmRegistrationLedgerStopped { return $false }
        Mock Start-TpmRegistrationMapping { return $null }
        Mock Complete-TpmRegistrationMapping {}
        Mock Add-TpmRegistrationMappingFailure {}
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Verified = $true; Path = (Join-Path $TestDrive 'backup') } }
        $script:root = New-S23Root
        New-S23File (Join-Path $script:root 'Games\Rev Game A\game.exe')
        New-S23File (Join-Path $script:root 'Games\Rev Game B\game.exe')
        $script:template = Join-Path $script:root 'GameProfiles\VF5.xml'
        New-S23File $script:template '<GameProfile><GamePath></GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>'
        $script:profileIndex = @{ 'game.exe' = @([pscustomobject]@{ Code = 'VF5'; TemplatePath = $script:template; ExeName = 'game.exe' }) }
        $script:profileSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$script:profileSet.Add('VF5')
    }

    It 'reports the second folder as a duplicate when the first folder filled a profile that was blank before the run' {
        # Mutation: count a profile that was blank before the run as already registered -> the second copy is counted as "Already registered" and never mentioned.
        $userProfile = Join-Path $script:root 'UserProfiles\VF5.xml'
        New-S23File $userProfile '<GameProfile><GamePath></GamePath><ExecutableName>game.exe</ExecutableName><MySetting>keep me</MySetting></GameProfile>'
        $r = @(Register-GamesLegacy -userProfilesDir (Join-Path $script:root 'UserProfiles') -installFolder (Join-Path $script:root 'Games') -profileIndex $script:profileIndex `
            -gameProfilesDir (Join-Path $script:root 'GameProfiles') -datIndex @{} -profileSet $script:profileSet -tpRootDir (Join-Path $script:root 'TeknoParrot') -subFolderMap @{} -DryRun $false -BackupState @{})[0]
        @($r.Registered | ForEach-Object { $_.GamePath }) | Should -Be @((Join-Path $script:root 'Games\Rev Game A\game.exe'))
        @($r.Already) | Should -Not -Contain 'VF5'
        $duplicates = @($r.Ambiguous | Where-Object { $_.Reason -eq 'duplicate' })
        $duplicates.Count | Should -Be 1
        $duplicates[0].Exe | Should -Be (Join-Path $script:root 'Games\Rev Game B\game.exe')
        $duplicates[0].ClaimedBy | Should -Be 'Rev Game A'
        ([xml][System.IO.File]::ReadAllText($userProfile)).GameProfile.MySetting | Should -BeExactly 'keep me'
    }

    It 'does not call the second folder a duplicate when the profile already had a game file before the run' {
        # Mutation: treat every second folder as a duplicate -> a game that was already set up asks a "which folder keeps the profile" question on every run.
        $userProfile = Join-Path $script:root 'UserProfiles\VF5.xml'
        New-S23File $userProfile ('<GameProfile><GamePath>{0}</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f (Join-Path $script:root 'Games\Rev Game A\game.exe'))
        $r = @(Register-GamesLegacy -userProfilesDir (Join-Path $script:root 'UserProfiles') -installFolder (Join-Path $script:root 'Games') -profileIndex $script:profileIndex `
            -gameProfilesDir (Join-Path $script:root 'GameProfiles') -datIndex @{} -profileSet $script:profileSet -tpRootDir (Join-Path $script:root 'TeknoParrot') -subFolderMap @{} -DryRun $false -BackupState @{})[0]
        @($r.Already) | Should -Contain 'VF5'
        @($r.Registered).Count | Should -Be 0
        @($r.Ambiguous | Where-Object { $_.Reason -eq 'duplicate' }).Count | Should -Be 0
    }
}

Describe 'Picking a profile by hand (B13)' {
    BeforeEach {
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { if ($null -ne $Object) { [void]$script:said.Add([string]$Object) } }
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        $script:root = New-S23Root
        $script:exe = Join-Path $script:root 'Games\Shared Game\shared.exe'
        New-S23File $script:exe
        $template = '<GameProfile><ExecutableName>shared.exe</ExecutableName><GamePath></GamePath></GameProfile>'
        New-S23File (Join-Path $script:root 'GameProfiles\PROFILEA.xml') $template
        New-S23File (Join-Path $script:root 'GameProfiles\PROFILEB.xml') $template
    }

    It 'fills a profile that TeknoParrot left blank and keeps its other settings, instead of refusing it as already existing' {
        # Mutation: refuse any profile file that exists -> the right answer cannot be saved, "already exists" is shown and the game stays unregistered.
        $userProfile = Join-Path $script:root 'UserProfiles\PROFILEB.xml'
        New-S23File $userProfile '<GameProfile><ExecutableName>shared.exe</ExecutableName><GamePath></GamePath><MySetting>keep me</MySetting></GameProfile>'
        $manual = @{ 'Shared Game' = @{ Exe = $script:exe; Profiles = 'PROFILEA, PROFILEB'; Reason = 'shared' } }
        $result = Register-Games -userProfilesDir (Join-Path $script:root 'UserProfiles') -installFolder (Join-Path $script:root 'Games') -profileIndex @{} -gameProfilesDir (Join-Path $script:root 'GameProfiles') -GameFolders @('missing-fixture-folder')
        Mock Read-Host { return '2' }
        $after = Invoke-ManualRegistrationChoices -ManualRegData $manual -UserProfilesDir (Join-Path $script:root 'UserProfiles') -GameProfilesDir (Join-Path $script:root 'GameProfiles') -InstallFolder (Join-Path $script:root 'Games') -Result $result
        $after.Outcome | Should -BeExactly 'SUCCEEDED'
        $after.Registered.Code | Should -Contain 'PROFILEB'
        $saved = [xml][System.IO.File]::ReadAllText($userProfile)
        $saved.GameProfile.GamePath | Should -Be $script:exe
        $saved.GameProfile.MySetting | Should -BeExactly 'keep me'
        $manual.Count | Should -Be 0
        ($script:said -join ' ') | Should -Not -Match 'already has its own TeknoParrot settings file'
    }

    It 'still leaves a profile that already has a game file alone, byte for byte' {
        # Mutation: fill every existing profile -> a game that was set up for another folder is silently pointed somewhere else.
        $userProfile = Join-Path $script:root 'UserProfiles\PROFILEB.xml'
        New-S23File $userProfile '<GameProfile><ExecutableName>shared.exe</ExecutableName><GamePath>C:\first\shared.exe</GamePath></GameProfile>'
        $before = Get-S23Bytes $userProfile
        $manual = @{ 'Shared Game' = @{ Exe = $script:exe; Profiles = 'PROFILEA, PROFILEB'; Reason = 'shared' } }
        $result = Register-Games -userProfilesDir (Join-Path $script:root 'UserProfiles') -installFolder (Join-Path $script:root 'Games') -profileIndex @{} -gameProfilesDir (Join-Path $script:root 'GameProfiles') -GameFolders @('missing-fixture-folder')
        Mock Read-Host { return '2' }
        $after = Invoke-ManualRegistrationChoices -ManualRegData $manual -UserProfilesDir (Join-Path $script:root 'UserProfiles') -GameProfilesDir (Join-Path $script:root 'GameProfiles') -InstallFolder (Join-Path $script:root 'Games') -Result $result
        $after.Outcome | Should -BeExactly 'ACTION_REQUIRED'
        Get-S23Bytes $userProfile | Should -Be $before
        ($script:said -join ' ') | Should -Match 'already has its own TeknoParrot settings file'
        $manual.Count | Should -Be 1
    }
}

Describe 'Change a control by hand: the same pad button on two pads (B15)' {
    BeforeEach {
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Verified = $true; Path = (Join-Path $TestDrive 'backup') } }
        $script:root = Join-Path $TestDrive ('s23-pad-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:dir = Join-Path $script:root 'UserProfiles'
        $script:state = Join-Path $script:root 'State'
        [void][System.IO.Directory]::CreateDirectory($script:dir)
        [void][System.IO.Directory]::CreateDirectory($script:state)
        $script:path = Join-Path $script:dir 'Game2P.xml'
        $script:padCodes = @((Get-TpmPadButtons).Values | ForEach-Object { [int]$_ })
        # The list answers, in the order the screen asks: the control (row 0 is the input-type line, row 1 is the first control), then its pad button (row 0 is the first pad button),
        # then the same two again for another change, and -1 to go back.
        $script:listAnswers = New-Object System.Collections.Generic.Queue[int]
        Mock Read-TpmControlsGamePick { [pscustomobject]@{ Code = 'Game2P'; Title = 'Two Player Game'; Doc = (Read-Xml $script:path) } }
        Mock Read-TpmNumberedListChoice { return $script:listAnswers.Dequeue() }
        Mock Read-TpmChoice { return 'X' }
        Mock Read-TpmYesNo { return 'Y' }
        # One game profile with these controls in this order. Pad is the controller number (0 = first pad, 1 = second); a control with no Pad has no pad button yet.
        function script:New-S23PadProfile {
            param([object[]]$Controls)
            $buttons = ''
            foreach ($control in $Controls) {
                $binding = ''
                if ($null -ne $control.Pad) { $binding = ('<XInputButton><IsLeftThumbX>false</IsLeftThumbX><IsRightThumbX>false</IsRightThumbX><IsLeftThumbY>false</IsLeftThumbY><IsRightThumbY>false</IsRightThumbY><IsAxisMinus>false</IsAxisMinus><IsLeftTrigger>false</IsLeftTrigger><IsRightTrigger>false</IsRightTrigger><ButtonCode>{0}</ButtonCode><IsButton>true</IsButton><ButtonIndex>0</ButtonIndex><XInputIndex>{1}</XInputIndex></XInputButton>' -f $control.Code, $control.Pad) }
                $buttons += ('<JoystickButtons><ButtonName>{0}</ButtonName>{1}<InputMapping>{2}</InputMapping><AnalogType>None</AnalogType></JoystickButtons>' -f $control.Name, $binding, $control.Mapping)
            }
            $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><GameProfileRevision>5</GameProfileRevision><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldValue>XInput</FieldValue><FieldOptions><string>DirectInput</string><string>XInput</string></FieldOptions></FieldInformation></ConfigValues><JoystickButtons>' + $buttons + '</JoystickButtons></GameProfile>'
            [System.IO.File]::WriteAllText($script:path, $xml, (New-Object System.Text.UTF8Encoding $false))
        }
    }

    It 'lets player 1 use a pad button that player 2 uses on pad 2' {
        # Mutation: compare only the button code, not the pad -> "That pad button is already used for Player 2 Button 1" and nothing is saved.
        New-S23PadProfile -Controls @(
            @{ Name = 'Player 1 Button 1'; Mapping = 'P1Button1' }
            @{ Name = 'Player 2 Button 1'; Mapping = 'P2Button1'; Code = $script:padCodes[0]; Pad = '1' })
        foreach ($n in @(1, 0, -1)) { $script:listAnswers.Enqueue($n) }
        Invoke-TpmChangeControlScreen -UserProfilesDir $script:dir -StateRoot $script:state
        ($script:said -join ' ') | Should -Not -Match 'already used'
        $doc = Read-Xml $script:path
        $p1 = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'P1Button1' })[0]
        $p1.SelectSingleNode('XInputButton/ButtonCode').InnerText | Should -Be ([string]$script:padCodes[0])
        $p2 = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'P2Button1' })[0]
        $p2.SelectSingleNode('XInputButton/XInputIndex').InnerText | Should -Be '1'
    }

    It 'still refuses a pad button that another player 1 control already uses, and changes nothing' {
        # Mutation: drop the duplicate check -> two player 1 controls share one button.
        New-S23PadProfile -Controls @(
            @{ Name = 'Player 1 Button 1'; Mapping = 'P1Button1' }
            @{ Name = 'Player 1 Button 2'; Mapping = 'P1Button2'; Code = $script:padCodes[0]; Pad = '0' })
        foreach ($n in @(1, 0, -1)) { $script:listAnswers.Enqueue($n) }
        $before = Get-S23Bytes $script:path
        Invoke-TpmChangeControlScreen -UserProfilesDir $script:dir -StateRoot $script:state
        ($script:said -join ' ') | Should -Match 'That pad button is already used for Player 1 Button 2'
        Get-S23Bytes $script:path | Should -Be $before
    }

    It 'keeps a player 2 button on pad 2: it may take a button player 1 has on pad 1, but not one that another pad 2 control has' {
        # Mutation: compare every control whatever its pad -> the first change is refused ("already used for Player 1 Button 1"). Compare only pad 1 -> the second change is saved next to a control on pad 2 that has that button.
        New-S23PadProfile -Controls @(
            @{ Name = 'Player 1 Button 1'; Mapping = 'P1Button1'; Code = $script:padCodes[0]; Pad = '0' }
            @{ Name = 'Player 2 Button 1'; Mapping = 'P2Button1'; Code = $script:padCodes[1]; Pad = '1' }
            @{ Name = 'Player 2 Button 2'; Mapping = 'P2Button2'; Code = $script:padCodes[2]; Pad = '1' })
        # Player 2 Button 1 (row 2) takes the first pad button, which only player 1 has (on pad 1); then it asks for the third, which Player 2 Button 2 has on pad 2.
        foreach ($n in @(2, 0, 2, 2, -1)) { $script:listAnswers.Enqueue($n) }
        Invoke-TpmChangeControlScreen -UserProfilesDir $script:dir -StateRoot $script:state
        $text = $script:said -join ' '
        $text | Should -Not -Match 'already used for Player 1 Button 1'
        $text | Should -Match 'That pad button is already used for Player 2 Button 2'
        $doc = Read-Xml $script:path
        $p2 = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'P2Button1' })[0]
        $p2.SelectSingleNode('XInputButton/ButtonCode').InnerText | Should -Be ([string]$script:padCodes[0])
        $p2.SelectSingleNode('XInputButton/XInputIndex').InnerText | Should -Be '1'
        $other = @(Get-ButtonNodes $doc | Where-Object { $_.InputMapping -eq 'P2Button2' })[0]
        $other.SelectSingleNode('XInputButton/ButtonCode').InnerText | Should -Be ([string]$script:padCodes[2])
    }
}

Describe 'Learn my arcade buttons: standard keys and stopping partway (B16, B17)' {
    BeforeEach {
        $script:said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Test-TpmKeyPressAvailable { return $true }
        Mock Get-TpmKeysPressedOnTheirOwn { return @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmControlConfigFiles { return @() }
        Mock Get-TpmControllerEvidence { return $null }
        Mock Get-TpmControllerSalt { return '' }
        $script:state = Join-Path $TestDrive ('s23-keys-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($script:state)
        $script:presses = New-Object System.Collections.Generic.Queue[string]
        Mock Read-TpmLearnKey { if ($script:presses.Count -gt 0) { return $script:presses.Dequeue() } return 'Escape' }
    }

    It 'asks for the two check buttons when their keys are already kept, then uses the standard keys for the rest' {
        # Mutation: pass only the offered keys to the check -> nothing is asked and the player is told "TeknoParrot Manager did not see the check button".
        $cabinet = Read-TpmCabinetState -StateRoot $script:state
        Set-TpmCabinetKeys -State $cabinet -Keys @{ P1ButtonStart = @{ Key = '1'; Source = 'PressedByPlayer' }; P1Button1 = @{ Key = 'Left Ctrl'; Source = 'PressedByPlayer' } } -Players 1 -ButtonsPerPlayer 2
        Save-TpmCabinetState -State $cabinet -StateRoot $script:state
        foreach ($key in @('1', 'Left Ctrl')) { $script:presses.Enqueue($key) }
        Mock Read-TpmChoice { return '2' }
        $script:asked = New-Object System.Collections.Generic.List[string]
        Mock Read-TpmYesNo { [void]$script:asked.Add([string]$Prompt); if ($Prompt -match 'Keep those|Try the standard keys|Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot $script:state
        $text = $script:said -join ' | '
        $text | Should -Match 'To check, press Player 1 Start'
        $text | Should -Match 'To check, press Player 1 button 1'
        $text | Should -Not -Match 'did not see the check button'
        $text | Should -Match 'Both buttons sent the standard keys'
        # Mutation: put "TeknoParrot Manager checks with a button press first." back into the Y/N prompt -> 103 characters on one line.
        $standardPrompt = @($script:asked | Where-Object { $_ -match 'Try the standard keys' })
        $standardPrompt.Count | Should -Be 1
        $standardPrompt[0].Length | Should -BeLessOrEqual 79 -Because 'a Y/N prompt does not wrap; the explanation goes in the text above it'
        $text | Should -Match 'It checks with a button press first'
        $after = Read-TpmCabinetState -StateRoot $script:state
        Get-TpmCabinetKey -State $after -Control 'Coin2' | Should -Be '6'
        $after.Keys.PSObject.Properties['Coin2'].Value.Source | Should -Be 'StandardArcadeKeys'
        Get-TpmCabinetKey -State $after -Control 'P1ButtonStart' | Should -Be '1'
    }

    It 'does not use the standard keys when a check button sends something else' {
        # Mutation: skip the comparison -> a changed encoder is given the standard keys anyway.
        $cabinet = Read-TpmCabinetState -StateRoot $script:state
        Set-TpmCabinetKeys -State $cabinet -Keys @{ P1ButtonStart = @{ Key = '1'; Source = 'PressedByPlayer' }; P1Button1 = @{ Key = 'Left Ctrl'; Source = 'PressedByPlayer' } } -Players 1 -ButtonsPerPlayer 2
        Save-TpmCabinetState -State $cabinet -StateRoot $script:state
        foreach ($key in @('1', 'Z')) { $script:presses.Enqueue($key) }
        Mock Read-TpmChoice { return '2' }
        Mock Read-TpmYesNo { if ($Prompt -match 'Keep those|Try the standard keys|Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot $script:state
        ($script:said -join ' | ') | Should -Match 'That button sent Z, not the standard key'
        $after = Read-TpmCabinetState -StateRoot $script:state
        @($after.Keys.PSObject.Properties | Where-Object { $_.Value.Source -eq 'StandardArcadeKeys' }).Count | Should -Be 0
    }

    It 'keeps the saved key of every control that was never asked when the player stops partway, and drops the key of a control that was skipped' {
        # Mutation: remove the saved key of every control that is not in the new keys -> the controls after the stop lose their keys without a word.
        $controls = @(Get-TpmCabinetControlList -Players 1 -Buttons 2)
        $saved = @{}
        foreach ($control in $controls) { $saved[[string]$control.Control] = @{ Key = ('OLD-' + $control.Control); Source = 'PressedByPlayer' } }
        $cabinet = Read-TpmCabinetState -StateRoot $script:state
        Set-TpmCabinetKeys -State $cabinet -Keys $saved -Players 1 -ButtonsPerPlayer 2
        Save-TpmCabinetState -State $cabinet -StateRoot $script:state
        # The first control is pressed, the second is skipped with Esc, the third is pressed, then nothing is pressed and the player answers Q to stop.
        foreach ($key in @('N1', 'Escape', 'N3', '')) { $script:presses.Enqueue($key) }
        Mock Read-TpmChoice { if ($Prompt -match 'How many players') { return '1' } if ($Prompt -match 'Choose T, S or Q') { return 'Q' } return '2' }
        Mock Read-TpmYesNo { if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot $script:state
        $after = Read-TpmCabinetState -StateRoot $script:state
        Get-TpmCabinetKey -State $after -Control ([string]$controls[0].Control) | Should -Be 'N1'
        Get-TpmCabinetKey -State $after -Control ([string]$controls[1].Control) | Should -Be ''
        Get-TpmCabinetKey -State $after -Control ([string]$controls[2].Control) | Should -Be 'N3'
        foreach ($control in @($controls | Select-Object -Skip 3)) {
            Get-TpmCabinetKey -State $after -Control ([string]$control.Control) | Should -Be ('OLD-' + $control.Control)
        }
    }
}
