#Requires -Module Pester

# "New games only" after AutoSync must set up controls for the games just added, and not for the whole library.
Describe 'Controls after New games only are limited to the new games' {
    BeforeAll {
        $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'TeknoParrot-Manager.ps1'
        $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
        $fn = @($script:Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-TpmAutoSyncLayoutStep' }, $true))
        if ($fn.Count -ne 1) { throw 'Expected exactly one Invoke-TpmAutoSyncLayoutStep function.' }
        . ([scriptblock]::Create($fn[0].Extent.Text))

        function Write-Log { param([string]$msg) }
        function Write-TpmText { param([Parameter(ValueFromRemainingArguments)]$a) }
        function Write-TpmBaselineBatchPreview { param($Batch) }
        function Invoke-TpmProgressGroup { param($Title, $Action) & $Action }
        function Read-TpmBaseline { param($StateDir) [pscustomobject]@{ Preset = 'Standard' } }
        function Get-TpmBaselinePresets { @{ Standard = @{ Title = 'Standard' } } }
        function Get-TpmBaselineLayout { param($Baseline) @() }
        function Get-TpmRegisteredProfileFilesWithDiscoveryProgress { param([Parameter(ValueFromRemainingArguments)]$a)
            [pscustomobject]@{ BaseName = 'alpha'; FullName = 'C:\profiles\alpha.xml' }
            [pscustomobject]@{ BaseName = 'beta'; FullName = 'C:\profiles\beta.xml' }
        }
        function Invoke-TpmBaselineBatch { param($UserProfilesDir, $ProfilePaths, $GameProfilesDir, $Layout, $DryRun, $Signatures, $BackupState)
            $script:BatchPaths = @($ProfilePaths)
            [pscustomobject]@{ Changed = 0; Results = @() }
        }
    }
    BeforeEach { $script:BatchPaths = $null }

    It 'sets up controls only for the games named in -OnlyCodes' {
        Invoke-TpmAutoSyncLayoutStep -UserProfilesDir 'C:\profiles' -GameProfilesDir 'C:\games' -StateDir 'C:\state' -DryRun $true -OnlyCodes @('alpha') | Out-Null
        @($script:BatchPaths) | Should -Be @('C:\profiles\alpha.xml')
    }
    It 'still covers every registered game when no list is given (the A path)' {
        Invoke-TpmAutoSyncLayoutStep -UserProfilesDir 'C:\profiles' -GameProfilesDir 'C:\games' -StateDir 'C:\state' -DryRun $true | Out-Null
        @($script:BatchPaths).Count | Should -Be 2
    }
    It 'is called with only this run''s registered codes after New games only' {
        $ifs = @($script:Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -match "maintenanceChoice\s+-eq\s+'N'" }, $true))
        $ifs.Count | Should -Be 1
        $block = $ifs[0].Clauses[0].Item2
        # The block itself never runs the layout step for every game: it hands this run's registered codes to the new-games controls step ...
        @($block.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Invoke-TpmAutoSyncLayoutStep' }, $true)).Count | Should -Be 0
        $stepCalls = @($block.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Invoke-TpmNewGamesControlsStep' }, $true))
        $stepCalls.Count | Should -Be 1
        $stepCalls[0].Extent.Text | Should -Match '-NewGameCodes \$newGameCodes'
        $block.Extent.Text | Should -Match '\$newGameCodes = @\(\$result\.Registered'
        # ... and that step runs the layout step for those codes only.
        $stepFn = @($script:Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-TpmNewGamesControlsStep' }, $true))
        $stepFn.Count | Should -Be 1
        $calls = @($stepFn[0].FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Invoke-TpmAutoSyncLayoutStep' }, $true))
        $calls.Count | Should -Be 1
        $calls[0].Extent.Text | Should -Match '-OnlyCodes \$codes'
    }
}
