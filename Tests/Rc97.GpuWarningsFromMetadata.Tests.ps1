#Requires -Module Pester

# Graphics card warnings come from TeknoParrot's own Metadata (the games marked NO for AMD or Intel) plus two human decisions in TPM
# (ActionDeka and CSNEO on Intel), not from a long list inside TPM. What a player sees or loses: every game that warned before still warns,
# the two human decisions warn with no Metadata at all, and a TeknoParrot with no Metadata.catalog.json warns for those two only.
# Facts only: the NO lists are in Tests\TestData\gpu-metadata-no-lists.json; the fake profiles and Metadata are built under $TestDrive.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$null, [ref]$null)
    $functionFile = Join-Path $TestDrive 'gpu-metadata-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][System.IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    $assignment = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].Left.VariablePath.UserPath -eq 'GpuIncompatibleGames' }, $true))
    $script:GpuIncompatibleGames = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:EmulatorBiosRequirements = @{}
    $script:NoLists = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'TestData\gpu-metadata-no-lists.json')) | ConvertFrom-Json

    # The warning table TPM carried before this change (the codes only), kept here as the proof that nothing stopped warning.
    $script:OldAmd = @('BorderBreakScramble', 'GoldenTeeLive2011', 'GoldenTeeLive2012', 'GoldenTeeLive2013', 'GoldenTeeLive2014', 'GoldenTeeLive2015', 'GoldenTeeLive2016', 'GoldenTeeLive2017',
        'GoldenTeeLive2018', 'OCCPinball', 'PowerPuttLive2012', 'PowerPuttLive2013', 'ProjectDiva', 'SonicDashExtreme', 'TargetTossProLawndarts', 'WonderlandWars')
    $script:OldIntel = @('abc', 'abcELF2', 'ActionDeka', 'BorderBreakScramble', 'ChronoRegalia', 'CSNEO', 'Drakons', 'FGO', 'FrenzyExpress', 'GoldenTeeLive2011', 'GoldenTeeLive2012',
        'GoldenTeeLive2013', 'GoldenTeeLive2014', 'GoldenTeeLive2015', 'GoldenTeeLive2016', 'GoldenTeeLive2017', 'GoldenTeeLive2018', 'GoldenTeeLive2019', 'GoldenTeeLive2020',
        'GoldenTeeLive2021', 'GoldenTeeLive2022', 'GoldenTeeLive2023', 'GoldenTeeLive2025', 'GoldenTeeLive2026', 'GoldenTeePGATour2021', 'GoldenTeePGATour2022', 'GoldenTeePGATour2023',
        'GoldenTeePGATour2025', 'GoldenTeePGATour2026', 'HydroThunder', 'IDZTP', 'IDZv2TP', 'LGJS', 'LGJSElf2', 'LGJ', 'SegaOlympic2016', 'SegaOlympic2020', 'SoulReverse', 'MIB',
        'OffroadThunder', 'OCCPinball', 'PowerPuttLive2012', 'PowerPuttLive2013', 'ProjectDiva', 'PullTheTrigger', 'ShiningForceCross', 'ShiningForceCrossElysion', 'ShiningForceCrossRaid',
        'ShiningForceCrossExlesia', 'SkyCurser', 'SonicBlastHeroes', 'SonicDashExtreme', 'SpaceWarp66', 'TargetTossProLawndarts', 'TempleRun', 'TokyoCop', '2Spicy', '2SpicyElf2',
        'WildWestShootout', 'WonderlandWars')

    # A TeknoParrot folder (Metadata.catalog.json unless -NoMetadata) and a user profile folder with one registered game per code.
    function New-GpuFixture {
        param([string[]]$Games, [switch]$NoMetadata)
        $root = Join-Path $TestDrive ('gpu-' + [guid]::NewGuid().ToString('N'))
        $profiles = Join-Path $root 'UserProfiles'
        $tp = Join-Path $root 'TeknoParrot'
        New-Item -ItemType Directory -Path $profiles, $tp -Force | Out-Null
        $exe = Join-Path $root 'game.exe'
        [System.IO.File]::WriteAllText($exe, 'x')
        foreach ($game in $Games) {
            [System.IO.File]::WriteAllText((Join-Path $profiles ($game + '.xml')), ('<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulatorType>Other</EmulatorType><GamePath>{0}</GamePath></GameProfile>' -f $exe))
        }
        if (-not $NoMetadata) {
            $catalog = [ordered]@{}
            foreach ($code in @($script:NoLists.AMD + $script:NoLists.Intel | Select-Object -Unique)) {
                $catalog[$code] = [ordered]@{ amd = $(if ($script:NoLists.AMD -contains $code) { 'NO' } else { 'YES' }); intel = $(if ($script:NoLists.Intel -contains $code) { 'NO' } else { 'YES' }) }
            }
            [System.IO.File]::WriteAllText((Join-Path $tp 'Metadata.catalog.json'), ($catalog | ConvertTo-Json -Depth 4))
        }
        return [pscustomobject]@{ Profiles = $profiles; TeknoParrot = $tp }
    }
}

Describe 'Graphics card warnings from TeknoParrot Metadata and two overrides' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
        Mock Get-TpmGameRulesGpuCodes { @() }
    }

    It 'still warns for every one of the 16 AMD games the old table named' {
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'AMD' } }
        $fixture = New-GpuFixture -Games $script:OldAmd
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.TeknoParrot
        @($result.GpuIncompatible | ForEach-Object { $_.Code } | Sort-Object) | Should -Be @($script:OldAmd | Sort-Object)
    }

    It 'still warns for every one of the 60 Intel games the old table named' {
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'Intel' } }
        $fixture = New-GpuFixture -Games $script:OldIntel
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.TeknoParrot
        @($result.GpuIncompatible | ForEach-Object { $_.Code } | Sort-Object) | Should -Be @($script:OldIntel | Sort-Object)
    }

    It 'warns for ActionDeka and CSNEO on Intel from the two overrides alone, and with no Metadata warns for those two only' {
        # Mutation: drop the overrides -> ActionDeka and CSNEO are in no TeknoParrot list, so they stop warning.
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'Intel' } }
        $fixture = New-GpuFixture -Games $script:OldIntel -NoMetadata
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.TeknoParrot
        @($result.GpuIncompatible | ForEach-Object { $_.Code } | Sort-Object) | Should -Be @('ActionDeka', 'CSNEO')
        $script:NoLists.Intel | Should -Not -Contain 'ActionDeka'
        $script:NoLists.Intel | Should -Not -Contain 'CSNEO'
    }

    It 'warns for a new game that only TeknoParrot Metadata marks NO, and not for AMD what is only NO for Intel' {
        $newGame = ($script:NoLists.AMD | Where-Object { $script:OldAmd -notcontains $_ })
        $newGame | Should -Not -BeNullOrEmpty
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'AMD' } }
        $fixture = New-GpuFixture -Games @(@($newGame) + 'ActionDeka' + 'abc')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.TeknoParrot
        @($result.GpuIncompatible | ForEach-Object { $_.Code } | Sort-Object) | Should -Be @($newGame | Sort-Object)
    }
}
