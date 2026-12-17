#Requires -Module Pester

# The guide copy (Game Notes page) must be fetched once, BEFORE registration and the compatibility check of a run. What a player loses
# otherwise: on a first run with no saved copy, Raw Thrills games get no "path too long" warning (the limits come from the saved copy) and
# Shining Force Cross Exlesia's folder is refused by registration (its exe is named by the saved copy), because the copy was fetched later.
# Mutation: move the fetch back after Register-Games / Get-CompatibilityWarnings, or fetch the list a second time in Get-GameSetupNotes.
# What this CANNOT prove: the live page; the fetch itself is mocked, the main flow is checked by reading its syntax.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$null, [ref]$null)
    $functionFile = Join-Path $TestDrive 'guidefirst-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($script:Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][System.IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    $assignment = @($script:Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].Left.VariablePath.UserPath -eq 'RawThrillsPathLimits' }, $true))
    $script:RawThrillsPathLimits = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:EmulatorBiosRequirements = @{}

    # The command calls that are in the main flow (not inside any function), by name, in source order.
    function Get-MainFlowCalls {
        param([string]$Name)
        return @($script:Ast.FindAll({
            param($node)
            if ($node -isnot [System.Management.Automation.Language.CommandAst] -or $node.GetCommandName() -ne $Name) { return $false }
            $parent = $node.Parent
            while ($null -ne $parent) { if ($parent -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return $false }; $parent = $parent.Parent }
            return $true
        }, $true) | Sort-Object { $_.Extent.StartOffset })
    }
}

Describe 'The guide copy is fetched before registration and the compatibility check' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
    }

    It 'fetches the list once in the main flow, ahead of registration, the compatibility check and the game notes' {
        $fetches = @(Get-MainFlowCalls 'Get-EggmanGameData')
        $fetches.Count | Should -Be 1
        $register = @(Get-MainFlowCalls 'Register-Games' | Where-Object { $_.Extent.Text -match 'userProfilesDir' })
        $register.Count | Should -BeGreaterThan 0
        $compat = @(Get-MainFlowCalls 'Get-CompatibilityWarnings')
        $notes = @(Get-MainFlowCalls 'Get-GameSetupNotes')
        $notes.Count | Should -Be 1
        $fetches[0].Extent.StartOffset | Should -BeLessThan $register[0].Extent.StartOffset
        $fetches[0].Extent.StartOffset | Should -BeLessThan $compat[0].Extent.StartOffset
        $fetches[0].Extent.StartOffset | Should -BeLessThan $notes[0].Extent.StartOffset
        $notes[0].Extent.Text | Should -Match '-GuideRows \$guideRowsThisRun'
    }

    It 'gives the game notes the list it was handed instead of fetching it a second time' {
        Mock Get-EggmanGameData { throw 'the list must not be fetched again' }
        $profiles = Join-Path $TestDrive 'gn-up'
        [void][System.IO.Directory]::CreateDirectory($profiles)
        { Get-GameSetupNotes -UserProfilesDir $profiles -GuideRows $null } | Should -Not -Throw
        Should -Invoke Get-EggmanGameData -Times 0 -Exactly
    }

    It 'still fetches the list itself when it is called without one' {
        Mock Get-EggmanGameData { $null }
        $profiles = Join-Path $TestDrive 'gn-up2'
        [void][System.IO.Directory]::CreateDirectory($profiles)
        [void](Get-GameSetupNotes -UserProfilesDir $profiles)
        Should -Invoke Get-EggmanGameData -Times 1 -Exactly
    }

    It 'warns about a Raw Thrills path that is too long on a first run, because the fetch saves the copy before the check' {
        $cache = Join-Path $TestDrive 'first-run\game-data.json'
        Mock Get-TpmEggmanGameDataCachePath { $cache }
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = '' } }
        Mock Get-TpmGameRulesGpuCodes { @() }
        # The fetch of the real function saves the copy; this stand-in does the same.
        Mock Get-EggmanGameData {
            $rows = @([pscustomobject]@{ profile_name = 'FNF'; notes = 'The old engine has a 64 character limit for the whole path.'; general_issues = ''; variants = @() })
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($cache))
            [System.IO.File]::WriteAllText($cache, (ConvertTo-Json -InputObject $rows -Depth 6), (New-Object System.Text.UTF8Encoding $false))
            return $rows
        }
        $root = Join-Path $TestDrive 'rt'
        $profiles = Join-Path $root 'UserProfiles'
        $longDir = Join-Path $root ('a long folder name that is longer than sixty four characters on its own ' + 'x')
        [void][System.IO.Directory]::CreateDirectory($profiles)
        [void][System.IO.Directory]::CreateDirectory($longDir)
        $exe = Join-Path $longDir 'game.exe'
        [System.IO.File]::WriteAllText($exe, 'x')
        [System.IO.File]::WriteAllText((Join-Path $profiles 'FNF.xml'), ('<GameProfile><EmulatorType>Other</EmulatorType><GamePath>{0}</GamePath></GameProfile>' -f $exe))
        Test-Path -LiteralPath $cache | Should -BeFalse

        # Control: no saved copy and no fetch yet, so no warning (the bug).
        @((Get-CompatibilityWarnings -UserProfilesDir $profiles).PathTooLong).Count | Should -Be 0

        [void](Get-EggmanGameData)
        $found = @((Get-CompatibilityWarnings -UserProfilesDir $profiles).PathTooLong)
        $found.Count | Should -Be 1
        $found[0].Code | Should -Be 'FNF'
        $found[0].Limit | Should -Be 64
    }
}
