#Requires -Module Pester

# TPM reads the player's own encoder and frontend config files (WinIPAC .ipc, RetroArch autoconfig .cfg, LEDBlinky InputMap xml)
# to learn which keys the cabinet sends, whatever the brand. LEDBlinky is only one optional source.
# What a user sees or loses: keys found in their own file are offered in plain words and counted as "found in your config,
# confirmed by you" (never as verified by TPM); a missing or broken file is skipped without a crash; with no LEDBlinky the
# controls screen says nothing about lights; nothing in the player's files is ever written.
# Fixtures are real files from one real cabinet (testdata\controls). The LEDBlinky map of the same cabinet is the ground truth the
# .ipc decoder is checked against.
# What this CANNOT prove: which physical button each .ipc input is (the file does not say), or that the keys still reach a game.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95 controls tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:FunctionFile = Join-Path $TestDrive 'tpm-rc95-functions.ps1'
    [System.IO.File]::WriteAllText($script:FunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:FunctionFile
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }

    $script:Evidence = (Resolve-Path (Join-Path $PSScriptRoot '..\testdata\controls')).Path
    function script:New-RcFolder {
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        return $folder
    }
    $script:WinIpac = Join-Path $script:Evidence 'Documents_WinIPAC.ipc'
    $script:JPac = Join-Path $script:Evidence 'udev_Ultimarc_J-PAC.cfg'
    # LEDBlinky only reads a file with its own name, so the ground-truth map is copied under that name.
    $script:TruthFolder = script:New-RcFolder
    Copy-Item -LiteralPath (Join-Path $script:Evidence 'LEDBlinky_LEDBlinkyInputMap.xml') -Destination (Join-Path $script:TruthFolder 'LEDBlinkyInputMap.xml')
    $script:TruthPath = Join-Path $script:TruthFolder 'LEDBlinkyInputMap.xml'
}

Describe 'WinIPAC .ipc: only keys checked against the real cabinet are named' {
    It 'names exactly the 15 inputs that the cabinet key list confirms, in slot order, and gives no button label' {
        # Mutation: a wrong scan-code table, a wrong slot step or a wrong header size changes this list.
        $read = Read-TpmControlConfigFile -Path $script:WinIpac
        $read.Found | Should -BeTrue
        $read.Format | Should -Be 'WinIPAC'
        $named = @($read.Items | Where-Object { $_.Verified })
        @($named | ForEach-Object { $_.Key }) | Should -Be @('V', 'N', 'Comma', 'B', 'M', 'S', '1', 'D', '2', 'F', '5', 'G', '6', 'H', 'J')
        @($named | ForEach-Object { $_.Position }) | Should -Be @(3, 5, 7, 8, 10, 15, 16, 17, 18, 19, 20, 21, 22, 23, 25)
        @($read.Items | Where-Object { -not $_.Verified }).Count | Should -Be 11
        @($read.Items | Where-Object { -not $_.Verified -and $_.Key -ne '' }).Count | Should -Be 0
        @($read.Items | Where-Object { $_.Label -ne '' }).Count | Should -Be 0
        @($read.Controls).Count | Should -Be 0
        $read.Message | Should -Match 'does not say which button is which'
    }

    It 'every key it names is a key the same cabinet really sends (LEDBlinky map = ground truth)' {
        $truth = Read-TpmControlConfigFile -Path $script:TruthPath
        $truth.Found | Should -BeTrue
        $truthCodes = @($truth.Items | ForEach-Object { $_.Code })
        $truthCodes | Should -Contain 'KEYCODE_X'
        $truthCodes | Should -Contain 'KEYCODE_COMMA'
        $read = Read-TpmControlConfigFile -Path $script:WinIpac
        foreach ($item in @($read.Items | Where-Object { $_.Verified })) {
            $code = 'KEYCODE_' + $(if ($item.Key -eq 'Escape') { 'ESC' } else { $item.Key.ToUpperInvariant() })
            $truthCodes | Should -Contain $code
        }
    }

    It 'decodes the shipped WinIPAC templates of the checked layout, and refuses the Mini-PAC layout it never checked' {
        foreach ($file in @(Get-ChildItem -LiteralPath $script:Evidence -Filter 'Templates_*.ipc' | Where-Object { ([IO.File]::ReadAllText($_.FullName) -split '\s+' | Where-Object { $_ } | Select-Object -First 1) -eq '13' })) {
            $read = Read-TpmControlConfigFile -Path $file.FullName
            $read.Found | Should -BeTrue -Because $file.Name
        }
        (Read-TpmControlConfigFile -Path (Join-Path $script:Evidence 'Templates_Mini-PAC.ipc')).Found | Should -BeFalse
        (Read-TpmControlConfigFile -Path (Join-Path $script:Evidence 'Templates_Default-VE.ipc')).Found | Should -BeFalse
        $default2 = Read-TpmControlConfigFile -Path (Join-Path $script:Evidence 'Templates_Default-2.ipc')
        @($default2.Items | Where-Object { $_.Verified } | ForEach-Object { $_.Key }) | Should -Be @('C', 'H', 'F', 'V', 'G', 'S', '1', 'D', '2', '5', '6', 'B', 'N')
    }

    It 'does not change the file it reads' {
        $before = (Get-FileHash -LiteralPath $script:WinIpac -Algorithm SHA256).Hash
        $copy = Join-Path (script:New-RcFolder) 'My.ipc'
        Copy-Item -LiteralPath $script:WinIpac -Destination $copy
        $stamp = (Get-Item -LiteralPath $copy).LastWriteTimeUtc
        [void](Read-TpmControlConfigFile -Path $copy)
        (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash | Should -Be $before
        (Get-Item -LiteralPath $copy).LastWriteTimeUtc | Should -Be $stamp
        { Remove-Item -LiteralPath $copy -ErrorAction Stop } | Should -Not -Throw
    }
}

Describe 'RetroArch autoconfig .cfg and LEDBlinky map' {
    It 'reads Start, Coin and directions as controls, shows the action buttons, and never places an action button' {
        $read = Read-TpmControlConfigFile -Path $script:JPac
        $read.Found | Should -BeTrue
        $read.Format | Should -Be 'RetroArch'
        $byName = @{}
        foreach ($c in @($read.Controls)) { $byName[[string]$c.Control] = [string]$c.InputCodes[0] }
        $byName['P1START'] | Should -Be 'KEYCODE_1'
        $byName['COIN1'] | Should -Be 'KEYCODE_5'
        $byName['P2START'] | Should -Be 'KEYCODE_2'
        $byName['COIN2'] | Should -Be 'KEYCODE_6'
        $byName['P1LEFT'] | Should -Be 'KEYCODE_LEFT'
        $byName['P2UP'] | Should -Be 'KEYCODE_R'
        @($read.Controls | Where-Object { $_.Control -match 'P\dB|BUTTON' }).Count | Should -Be 0
        $a = @($read.Items | Where-Object { $_.Label -eq 'Player 1 A' })[0]
        $a.Key | Should -Be 'Left Alt'
        $a.Code | Should -Be 'KEYCODE_LALT'
        # Start and Coin agree with what the same cabinet's LEDBlinky map says (ground truth).
        $truth = Read-TpmControlConfigFile -Path $script:TruthPath
        $truthByLabel = @{}
        foreach ($i in @($truth.Items)) { $truthByLabel[[string]$i.Label] = [string]$i.Code }
        $truthByLabel['P1START'] | Should -Be $byName['P1START']
        $truthByLabel['P1COIN'] | Should -Be $byName['COIN1']
        $truthByLabel['P2START'] | Should -Be $byName['P2START']
        $truthByLabel['P2COIN'] | Should -Be $byName['COIN2']
    }

    It 'keeps gamepad button numbers apart from keys' {
        $folder = script:New-RcFolder
        $file = Join-Path $folder 'Ultimarc_test.cfg'
        Set-Content -LiteralPath $file -Value @('input_driver = "udev"', 'input_player1_a_btn = "3"', 'input_player1_start = "enter"', 'input_player1_b = "nul"') -Encoding Ascii
        $read = Read-TpmControlConfigFile -Path $file
        $read.Found | Should -BeTrue
        $button = @($read.Items | Where-Object { $_.Label -eq 'Player 1 A button' })[0]
        $button.Button | Should -Be '3'
        $button.Key | Should -Be ''
        @($read.Items | Where-Object { $_.Label -eq 'Player 1 B' }).Count | Should -Be 0
        @($read.Controls | ForEach-Object { $_.Control }) | Should -Be @('P1START')
    }

    It 'reads the LEDBlinky map as optional source and gives the same result shape' {
        $read = Read-TpmControlConfigFile -Path $script:TruthPath
        $read.Format | Should -Be 'LEDBlinky'
        $p1b1 = @($read.Items | Where-Object { $_.Label -eq 'P1B1' })[0]
        $p1b1.Code | Should -Be 'KEYCODE_X'
        $p1b1.Key | Should -Be 'X'
        @($read.Controls).Count | Should -BeGreaterThan 15
    }
}

Describe 'A missing, damaged or unknown file is skipped with a plain message' {
    It 'never throws and always says it could not read the file' {
        $folder = script:New-RcFolder
        $cases = [ordered]@{
            'Missing.ipc'                = $null
            'Garbage.ipc'                = 'this is not a number list at all'
            'Short.ipc'                  = "13`r`n13`r`n83`r`n0"
            'Letters.ipc'                = ((1..70 | ForEach-Object { 'x' + $_ }) -join "`r`n")
            'Empty.cfg'                  = ''
            'NoInput.cfg'                = "video_driver = `"gl`"`r`naudio_driver = `"xaudio`""
            'LEDBlinkyInputMap.xml'      = '<dat><ledController><port label="P1B1" inputCodes="KEYCODE_X"'
            'Other.xml'                  = '<dat/>'
            'Notes.txt'                  = 'hello'
        }
        foreach ($name in $cases.Keys) {
            $path = Join-Path $folder $name
            if ($null -ne $cases[$name]) { Set-Content -LiteralPath $path -Value $cases[$name] -Encoding Ascii }
            $read = $null
            { $script:read = Read-TpmControlConfigFile -Path $path } | Should -Not -Throw
            $script:read.Found | Should -BeFalse -Because $name
            $script:read.Message | Should -Match 'could not read' -Because $name
            @($script:read.Items).Count | Should -Be 0 -Because $name
        }
    }

    It 'treats raw binary and an oversized file as unreadable' {
        $folder = script:New-RcFolder
        $binary = Join-Path $folder 'Binary.ipc'
        [System.IO.File]::WriteAllBytes($binary, [byte[]](0..255 + 0..255))
        (Read-TpmControlConfigFile -Path $binary).Found | Should -BeFalse
        $big = Join-Path $folder 'Big.cfg'
        $stream = [System.IO.File]::Create($big)
        try { $stream.SetLength(3MB) } finally { $stream.Dispose() }
        (Read-TpmControlConfigFile -Path $big).Found | Should -BeFalse
    }
}

Describe 'Finding the config files in their usual places' {
    It 'lists the player''s own files, skips shipped templates and other gamepad files, and finds nothing in an empty PC' {
        $docs = script:New-RcFolder
        $programs = script:New-RcFolder
        $appData = script:New-RcFolder
        $launchBox = script:New-RcFolder
        New-Item -ItemType Directory -Path (Join-Path $docs 'WinIPAC') | Out-Null
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $programs 'WinIPAC') 'Templates') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $appData 'RetroArch') 'autoconfig\udev') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $launchBox 'Emulators\RetroArch\autoconfig') -Force | Out-Null
        Copy-Item -LiteralPath $script:WinIpac -Destination (Join-Path $docs 'Mine.ipc')
        Copy-Item -LiteralPath $script:WinIpac -Destination (Join-Path (Join-Path $docs 'WinIPAC') 'Saved.ipc')
        Copy-Item -LiteralPath $script:WinIpac -Destination (Join-Path (Join-Path (Join-Path $programs 'WinIPAC') 'Templates') 'Default-2.ipc')
        Set-Content -LiteralPath (Join-Path $docs 'notes.txt') -Value 'x'
        Copy-Item -LiteralPath $script:JPac -Destination (Join-Path (Join-Path (Join-Path $appData 'RetroArch') 'autoconfig\udev') 'Ultimarc_J-PAC.cfg')
        Set-Content -LiteralPath (Join-Path (Join-Path (Join-Path $appData 'RetroArch') 'autoconfig\udev') 'Xbox_Pad.cfg') -Value 'input_player1_a_btn = "0"'
        Copy-Item -LiteralPath $script:JPac -Destination (Join-Path $launchBox 'Emulators\RetroArch\autoconfig\Mini-PAC.cfg')
        $files = @(Get-TpmControlConfigFiles -LaunchBoxRoot $launchBox -DocumentsRoot $docs -ProgramFilesRoot $programs -AppDataRoot $appData)
        @($files | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object) | Should -Be @('Mine.ipc', 'Mini-PAC.cfg', 'Saved.ipc', 'Ultimarc_J-PAC.cfg')
        $empty = script:New-RcFolder
        @(Get-TpmControlConfigFiles -LaunchBoxRoot $empty -DocumentsRoot $empty -ProgramFilesRoot $empty -AppDataRoot $empty).Count | Should -Be 0
    }

    It 'adds a path the player gave, and ignores one that does not exist' {
        $empty = script:New-RcFolder
        $files = @(Get-TpmControlConfigFiles -DocumentsRoot $empty -ProgramFilesRoot $empty -AppDataRoot $empty -ExtraPath @($script:JPac, (Join-Path $empty 'nothing.cfg')))
        $files | Should -Be @($script:JPac)
    }
}

Describe 'The controls screen with a config file and without LEDBlinky' {
    BeforeEach {
        $script:said = New-Object System.Collections.Generic.List[string]
        $script:prompts = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { }
        Mock Write-Log { }
        Mock Write-TpmText { [void]$script:said.Add([string]$Text) }
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Read-TpmChoice { if ($Prompt -match 'Use these keys') { 'Y' } else { '1' } }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmStandardArcadeKeys { [ordered]@{} }
        Mock Get-TpmControllerEvidence { [pscustomobject]@{ EvidenceStatus = 'Observed'; DeviceObservations = @() } }
        Mock Get-TpmEncoderCount { 0 }
        Mock Get-TpmEncoderFingerprints { @() }
        Mock Invoke-TpmLearnKeys { [pscustomobject]@{ Keys = @{}; Skipped = @() } }
        Mock Read-TpmYesNo { [void]$script:prompts.Add($Prompt); if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
    }

    It 'shows what it found in plain words, asks the player to confirm, and saves it as found in the config' {
        # Mutation: not passing the found files into the suggestions, or saving them under another source, fails here.
        $state = script:New-RcFolder
        Mock Get-TpmControlConfigFiles { @($script:JPac, $script:WinIpac) }
        Invoke-TpmButtonLearning -StateRoot $state
        $text = $script:said -join "`n"
        $text | Should -Match 'Found your RetroArch controller file \(udev_Ultimarc_J-PAC\.cfg\)'
        $text | Should -Match 'Found your WinIPAC file \(Documents_WinIPAC\.ipc\)'
        $text | Should -Match 'Looking for button files already on this PC\. TeknoParrot Manager only reads them\.'
        @($script:prompts | Where-Object { $_ -match 'Read my cabinet files' }).Count | Should -Be 0
        $saved = Read-TpmCabinetState -StateRoot $state
        (Get-TpmCabinetKey -State $saved -Control 'Coin1') | Should -Be '5'
        (Get-TpmCabinetKey -State $saved -Control 'P1ButtonStart') | Should -Be '1'
        (Get-TpmCabinetKey -State $saved -Control 'P1ButtonLeft') | Should -Be 'Left arrow'
        $saved.Keys.PSObject.Properties['Coin1'].Value.Source | Should -Be 'ConfigFile'
        # The file does not say where an action button sits, so it is never filled in from the file.
        $saved.Keys.PSObject.Properties['P1Button1'] | Should -BeNullOrEmpty
    }

    It 'saves nothing when the player does not confirm' {
        $state = script:New-RcFolder
        Mock Get-TpmControlConfigFiles { @($script:JPac) }
        Mock Read-TpmChoice { if ($Prompt -match 'Use these keys') { 'N' } else { '1' } }
        Invoke-TpmButtonLearning -StateRoot $state
        @((Read-TpmCabinetState -StateRoot $state).Keys.PSObject.Properties).Count | Should -Be 0
    }

    It 'says nothing about lights or LEDBlinky when LEDBlinky is not there, with or without a config file' {
        # Mutation: any lighting wording shown without LEDBlinky fails here.
        $state = script:New-RcFolder
        Mock Get-TpmControlConfigFiles { @($script:JPac, $script:WinIpac) }
        Invoke-TpmButtonLearning -StateRoot $state
        ($script:said -join "`n") | Should -Not -Match '(?i)ledblinky|light|lit button|lamp'
        $script:said.Clear()
        Mock Get-TpmControlConfigFiles { @() }
        Invoke-TpmButtonLearning -StateRoot (script:New-RcFolder)
        ($script:said -join "`n") | Should -Not -Match '(?i)ledblinky|light|lit button|lamp'
        $script:said.Count | Should -BeGreaterThan 2
    }

    It 'changes nothing in today''s flow when no file is found' {
        Mock Get-TpmControlConfigFiles { @() }
        Invoke-TpmButtonLearning -StateRoot (script:New-RcFolder)
        @($script:prompts | Where-Object { $_ -match 'Read my cabinet files' }).Count | Should -Be 0
        ($script:said -join "`n") | Should -Match 'No button files with keys were found\. You will press each button yourself\.'
        ($script:said -join "`n") | Should -Not -Match 'TeknoParrot Manager found button files'
    }

    It 'still asks the player to press the buttons when the only file found is damaged' {
        $state = script:New-RcFolder
        $bad = Join-Path (script:New-RcFolder) 'Bad.ipc'
        Set-Content -LiteralPath $bad -Value 'garbage' -Encoding Ascii
        Mock Get-TpmControlConfigFiles { @($bad) }
        $script:asked = New-Object System.Collections.Generic.List[string]
        Mock Invoke-TpmLearnKeys { foreach ($c in @($Controls)) { [void]$script:asked.Add([string]$c.Control) }; [pscustomobject]@{ Keys = @{}; Skipped = @() } }
        Invoke-TpmButtonLearning -StateRoot $state
        ($script:said -join "`n") | Should -Match 'could not read Bad\.ipc'
        @($script:asked) | Should -Contain 'Coin1'
        @($script:asked) | Should -Contain 'P1Button1'
    }
}
