#Requires -Module Pester

# FIX94AN: three user-visible bugs.
#   B1  the library health "Game database" row threw under strict mode when a game uses Internal storage
#   B2  a control the player was asked to press again and skipped kept its old saved key
#   B3  the compact main menu dropped option numbers in its number-only fallback
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything uses temp folders and fake key presses.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX94AN tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-fix94an-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    function New-F94Folder {
        $folder = Join-Path $TestDrive ('f94-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($folder)
        return $folder
    }
    # A cabinet file with an old key saved for every control of a 1-player, 1-button cabinet.
    function New-F94SavedKeys {
        $state = New-F94Folder
        $cabinet = Read-TpmCabinetState -StateRoot $state
        $saved = @{}
        foreach ($control in @(Get-TpmCabinetControlList -Players 1 -Buttons 1)) { $saved[[string]$control.Control] = @{ Key = ('OLD' + $saved.Count); Source = 'PressedByPlayer' } }
        Set-TpmCabinetKeys -State $cabinet -Keys $saved -Players 1 -ButtonsPerPlayer 1
        Save-TpmCabinetState -State $cabinet -StateRoot $state
        return $state
    }
}

Describe 'Library health Game database row' {
    It 'says "uses" for 1 game and "use" for 2 games, under strict mode' {
        # Mutation: pass the old third argument ($Report.S11Games) -> strict mode throws.
        Set-StrictMode -Version Latest
        $base = @{ DiscoveryComplete = $true; Registered = 2; Broken = @(); Empty = @(); Valid = @('a', 'b'); Unreadable = @(); GpuFixNeeded = @(); FfbBlasterNeeded = @(); DgVoodoo2Needed = @(); PostgresNeeded = @(); PostgresConfigured = 0; PostgresInventoryStatus = 'Complete' }
        $one = [pscustomobject]($base + @{ InternalDatabaseLabels = @('Game A') })
        $two = [pscustomobject]($base + @{ InternalDatabaseLabels = @('Game A', 'Game B') })
        $rowOne = @(Get-TpmLibraryHealthRows -Result $one | Where-Object Area -eq 'Game database')
        $rowTwo = @(Get-TpmLibraryHealthRows -Result $two | Where-Object Area -eq 'Game database')
        $rowOne.Count | Should -Be 1
        $rowOne[0].Text | Should -Match '^OK - 1 game uses Internal storage, so no database install is needed\. Start each game once'
        $rowTwo[0].Text | Should -Match '^OK - 2 games use Internal storage, so no database install is needed\. Start each game once'
    }
}

Describe 'Learning arcade buttons: a skipped control loses its old key' {
    BeforeEach {
        Mock Write-Host { }
        Mock Write-Log { }
        Mock Test-TpmKeyPressAvailable { $true }
        Mock Read-TpmChoice { '1' }
        Mock Get-TpmKeysPressedOnTheirOwn { @() }
        Mock Get-TpmLedBlinkyKeyMap { [pscustomobject]@{ Found = $false; Controls = @() } }
        Mock Get-TpmStandardArcadeKeys { [ordered]@{} }
        Mock Get-TpmControllerEvidence { [pscustomobject]@{ EvidenceStatus = 'Observed'; DeviceObservations = @() } }
        Mock Get-TpmEncoderCount { 0 }
        Mock Get-TpmEncoderFingerprints { @() }
        Mock Get-TpmControlConfigFiles { @() }
    }

    It 'removes the saved key of a control skipped on "press every control again", and keeps a control that was kept' {
        # Mutation: drop the Remove-TpmCabinetKey loop -> the skipped control keeps its old key.
        $state = New-F94Folder
        $controls = @(Get-TpmCabinetControlList -Players 1 -Buttons 1)
        $cabinet = Read-TpmCabinetState -StateRoot $state
        $saved = @{}
        foreach ($control in $controls) { $saved[[string]$control.Control] = @{ Key = ('OLD' + $saved.Count); Source = 'PressedByPlayer' } }
        Set-TpmCabinetKeys -State $cabinet -Keys $saved -Players 1 -ButtonsPerPlayer 1
        Save-TpmCabinetState -State $cabinet -StateRoot $state
        $skippedId = [string]$controls[0].Control
        $script:f94Skip = $skippedId
        Mock Read-TpmYesNo { if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
        Mock Invoke-TpmLearnKeys {
            $k = @{}
            foreach ($c in @($Controls)) { if ([string]$c.Control -ne $script:f94Skip) { $k[[string]$c.Control] = 'NEW' } }
            [pscustomobject]@{ Keys = $k; Skipped = @($script:f94Skip) }
        }
        Invoke-TpmButtonLearning -StateRoot $state
        $after = Read-TpmCabinetState -StateRoot $state
        (Get-TpmCabinetKey -State $after -Control $skippedId) | Should -Be ''
        (Get-TpmCabinetKey -State $after -Control ([string]$controls[1].Control)) | Should -Be 'NEW'

        # Keep-the-saved-keys answer: nothing is asked, a skipped-free run keeps every key.
        $state2 = New-F94Folder
        $cab2 = Read-TpmCabinetState -StateRoot $state2
        Set-TpmCabinetKeys -State $cab2 -Keys $saved -Players 1 -ButtonsPerPlayer 1
        Save-TpmCabinetState -State $cab2 -StateRoot $state2
        Mock Read-TpmYesNo { if ($Prompt -match 'Save this|Keep those') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot $state2
        $kept = Read-TpmCabinetState -StateRoot $state2
        (Get-TpmCabinetKey -State $kept -Control $skippedId) | Should -Be $saved[$skippedId].Key
    }

    It 'removes every saved key when the player skips every control, but only after the Save question says Y' {
        # Mutation: return at "No key was learned" before the removal -> skipping every control keeps every old key and the screen says nothing was saved.
        $state = New-F94SavedKeys
        $count = @((Read-TpmCabinetState -StateRoot $state).Keys.PSObject.Properties).Count
        $script:f94Every = @(Get-TpmCabinetControlList -Players 1 -Buttons 1 | ForEach-Object { [string]$_.Label })
        $script:f94Said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:f94Said.Add([string]$Text) }
        Mock Invoke-TpmLearnKeys { [pscustomobject]@{ Keys = [ordered]@{}; Skipped = $script:f94Every } }
        Mock Read-TpmYesNo { 'N' }
        Invoke-TpmButtonLearning -StateRoot $state
        @((Read-TpmCabinetState -StateRoot $state).Keys.PSObject.Properties).Count | Should -Be $count
        Mock Read-TpmYesNo { if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot $state
        @((Read-TpmCabinetState -StateRoot $state).Keys.PSObject.Properties).Count | Should -Be 0
        @($script:f94Said | Where-Object { $_ -like 'No key was learned*' }).Count | Should -Be 0
        @($script:f94Said | Where-Object { $_ -like 'Saving also removes the keys you saved before for the * you skipped.' }).Count | Should -BeGreaterThan 0
        @((Read-TpmControlStateFile -Path ((Get-TpmControlStatePath -StateRoot $state).Cabinet + '.bak')).Data.Keys.PSObject.Properties).Count | Should -Be $count
    }

    It 'removes the saved keys of skipped controls even when only a key the player set by hand remains' {
        # Mutation: return at "The keys you saved before are kept" before the removal -> the skipped controls keep their old keys.
        $state = New-F94SavedKeys
        $controls = @(Get-TpmCabinetControlList -Players 1 -Buttons 1)
        $mine = [string]$controls[0].Control
        Set-TpmOwnControl -Game 'AnyGame' -Control $mine -Kind Key -Value 'Enter' -StateRoot $state
        $script:f94Every = @($controls | Where-Object { [string]$_.Control -ne $mine } | ForEach-Object { [string]$_.Label })
        Mock Invoke-TpmLearnKeys { [pscustomobject]@{ Keys = [ordered]@{}; Skipped = $script:f94Every } }
        Mock Read-TpmYesNo { if ($Prompt -match 'Save this') { 'Y' } else { 'N' } }
        Invoke-TpmButtonLearning -StateRoot $state
        $after = Read-TpmCabinetState -StateRoot $state
        @($after.Keys.PSObject.Properties).Count | Should -Be 1
        (Get-TpmCabinetKey -State $after -Control $mine) | Should -Be 'OLD0'
    }
}

Describe 'Compact main menu keeps every option number' {
    It 'shows every menu number when the row budget is tiny' -ForEach @(@{ Rows = 8 }, @{ Rows = 5 }, @{ Rows = 3 }) {
        # Mutation: restore the unconditional Select-Object -Last cut -> the earliest numbers vanish (all of them at budget 0).
        $geometry = Get-MainMenuGeometry -Tier 'Compact' -ViewportWidth 60 -ViewportHeight 10
        $rows = @(Get-MainMenuEmergencyCompactRows -Geometry $geometry -MaxRows $Rows)
        $expected = @(Get-MainMenuItems | ForEach-Object { [int]$_.Number })
        $visible = @(Get-MainMenuVisibleOptionNumbers -Rows $rows)
        @($expected | Where-Object { $visible -notcontains $_ }) | Should -BeNullOrEmpty
    }
}
