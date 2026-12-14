#Requires -Module Pester

# Raw Thrills path length limits come from the guide text TPM saves, not from a table in TPM. What a player sees or loses: a game whose
# folder path is longer than its limit is warned about (with the short folder name TPM suggests), a game whose guide text names no number
# gets no warning, and with no saved guide copy no game gets a path warning.
# Facts only: the guide text fixtures below are the sentences that carry the limit, not copies of the guide.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$null, [ref]$null)
    $functionFile = Join-Path $TestDrive 'rawthrills-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][System.IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    $assignment = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].Left.VariablePath.UserPath -eq 'RawThrillsPathLimits' }, $true))
    $script:ProductionTable = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:RawThrillsPathLimits = $script:ProductionTable
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:EmulatorBiosRequirements = @{}

    # The limits TPM carried before this change.
    $script:OldLimits = @{
        BBHPro = 64; BBHHome = 64; FNF = 64; FNFSB = 64; GHA = 64; NicktoonsNitro = 64; Terminator = 64; TargetTerrorGold = 64; YugiohDT6U = 64
        AliensArmageddon = 96; BBHWorld = 96; Cars = 96; DirtyDrivin = 96; FNFSB2 = 96; Frogger = 96; H2Overdrive = 96; JurassicPark = 96; SnoCross = 96
    }
    $script:Era64 = "There are three Raw Thrills eras which used different game engines, and the earliest had hard coded path length limits.  See the `"RAW THRILLS path length limits`" section in this document.`n`n~64-character limit (old engine, strictest):`nThis game is a problem child. Rename the game folder to `"X`"."
    $script:Era96 = "~96-character limit (mid-era engine):`nThese titles used the Phoenix or early Unicorn loader. They'll choke above 96, but 80-90 is still safest. These usually run on Linux builds with slightly safer path logic, but still choke >96.`n`nThis game is a problem child."
    $script:YugiohText = "JD6-UAA-2011121601`n`nRequires total path name less than 64 characters. Adjust the game folder's location and rename it if you have to."
    function New-RtGuideRow {
        param([string]$Code, [string]$Notes, [string]$GeneralIssues = '')
        return [pscustomobject]@{ profile_name = $Code; notes = $Notes; general_issues = $GeneralIssues; variants = @() }
    }
    function New-RtGuide {
        $rows = foreach ($code in $script:OldLimits.Keys) {
            $text = if ($code -eq 'YugiohDT6U') { $script:YugiohText } elseif ($script:OldLimits[$code] -eq 64) { $script:Era64 } else { $script:Era96 }
            New-RtGuideRow -Code $code -Notes $text
        }
        return @($rows) + (New-RtGuideRow -Code 'MotoGP' -Notes 'Raw Thrills "game" executable note: you can play these linux executables from any system path. Just do not make the total path too long.. keep it reasonable.')
    }
}

Describe 'Raw Thrills path limits from the saved guide' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
    }

    It 'keeps only the 18 suggested folder names in TPM, with no limit in the table' {
        @($script:ProductionTable.Keys).Count | Should -Be 18
        foreach ($code in $script:OldLimits.Keys) { $script:ProductionTable.ContainsKey($code) | Should -BeTrue -Because $code }
        foreach ($entry in $script:ProductionTable.Values) { $entry.ContainsKey('Limit') | Should -BeFalse; [string]$entry['Suggested'] | Should -Not -BeNullOrEmpty }
    }

    It 'reads the same 64 or 96 limit for each of the 18 games from its guide text' {
        # Mutation: take the smallest number instead of the largest -> the 96 games read 80.
        Mock Read-TpmSavedGuideRows { New-RtGuide }
        $limits = Get-TpmRawThrillsPathLimits
        $limits.Count | Should -Be 18
        foreach ($code in $script:OldLimits.Keys) { $limits[$code] | Should -Be $script:OldLimits[$code] -Because $code }
        $limits.ContainsKey('MotoGP') | Should -BeFalse
    }

    It 'gives no limit for a game whose text is reworded with no number, and none with no saved guide' {
        Mock Read-TpmSavedGuideRows { @(New-RtGuideRow -Code 'Cars' -Notes 'Keep this game folder as short as you can. It chokes on a long path.') }
        (Get-TpmRawThrillsPathLimits).Count | Should -Be 0
        Mock Read-TpmSavedGuideRows { $null }
        (Get-TpmRawThrillsPathLimits).Count | Should -Be 0
    }

    It 'warns about a path over the limit with the suggested folder name, and about nothing when the guide names no number or there is no guide' {
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = '' } }
        Mock Get-TpmGameRulesGpuCodes { @() }
        $root = Join-Path $TestDrive 'rt'
        $profiles = Join-Path $root 'UserProfiles'
        New-Item -ItemType Directory -Path $profiles -Force | Out-Null
        $longDir = Join-Path $root ('a long folder name that is longer than sixty four characters on its own ' + 'x')
        New-Item -ItemType Directory -Path $longDir -Force | Out-Null
        $exe = Join-Path $longDir 'game.exe'
        [System.IO.File]::WriteAllText($exe, 'x')
        $exe.Length | Should -BeGreaterThan 96
        foreach ($code in 'FNF', 'Cars', 'MotoGP') { [System.IO.File]::WriteAllText((Join-Path $profiles ($code + '.xml')), ('<GameProfile><EmulatorType>Other</EmulatorType><GamePath>{0}</GamePath></GameProfile>' -f $exe)) }
        Mock Read-TpmSavedGuideRows { New-RtGuide }
        $found = @((Get-CompatibilityWarnings -UserProfilesDir $profiles).PathTooLong | Sort-Object Code)
        ($found | ForEach-Object { $_.Code }) -join ',' | Should -Be 'Cars,FNF'
        @($found | Where-Object Code -eq 'Cars')[0].Limit | Should -Be 96
        @($found | Where-Object Code -eq 'FNF')[0].Limit | Should -Be 64
        @($found | Where-Object Code -eq 'FNF')[0].Suggested | Should -Be 'FNF'
        @($found | Where-Object Code -eq 'Cars')[0].Suggested | Should -Be 'CARS'
        Mock Read-TpmSavedGuideRows { $null }
        @((Get-CompatibilityWarnings -UserProfilesDir $profiles).PathTooLong).Count | Should -Be 0
    }
}
