#Requires -Module Pester

# RC95PRQ (#418, #384).
#   #418: a selected game whose game folder another selected game already handled is said to share that folder. It is not
#         called "already had every dgVoodoo2 file". Every selected game appears in exactly one outcome row.
#   #384: with WT_SESSION unset, a progress bar line never reaches the last column of the console row at any width.
# The dgVoodoo2 result view is loaded from the product script (AST). The progress renderer comes from scripts\TpmProgress.psm1.
# What this CANNOT prove: how a real console wraps text. Not run in the lane; the coordinator runs Pester.

Describe 'dgVoodoo2 result: a game that shares a folder is said so, and each selected game is counted once (#418)' {
    BeforeAll {
        $src = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
        $want = @('Get-TpmTransactionField', 'Format-TpmCountNoun', 'Join-TpmPostgresSetupNames', 'Format-TpmGameCount', 'Format-TpmNameList', 'Get-TpmStepCountsLine', 'Get-TpmBackupFolderLine', 'Get-TpmDriveSkipNext', 'Get-TpmDgVoodoo2GameOutcomes', 'Get-TpmDgVoodoo2ResultView')
        foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $want -contains $n.Name }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
        function Get-TpmGameTitle { param([string]$Code, [string]$TpRoot = '') return ('Title ' + $Code) }
        function Get-TpmDgVoodoo2DetailBlocks { param($Result) @() }
        # Four games picked. Alpha, bravo and charlie got files. Delta shares charlie's folder, so it got nothing of its own.
        $script:Shared = [pscustomobject]@{
            PickedGames = @('alpha', 'bravo', 'charlie', 'delta')
            DeploymentDetails = @(
                [pscustomobject]@{ Game = 'alpha'; LegacyApis = @('DirectX'); Files = @('DDraw.dll'); Destination = 'C:\a'; Config = 'no config copied' },
                [pscustomobject]@{ Game = 'bravo'; LegacyApis = @('DirectX'); Files = @('DDraw.dll'); Destination = 'C:\b'; Config = 'no config copied' },
                [pscustomobject]@{ Game = 'charlie'; LegacyApis = @('DirectX'); Files = @('DDraw.dll'); Destination = 'C:\c'; Config = 'no config copied' }
            )
            SharedFolder = @([pscustomobject]@{ Game = 'delta'; SharedWith = 'charlie' })
            AlreadyConfigured = @('delta')
            SkipDetails = @(); FailedDetails = @(); NoOp = $false; PresetOverrides = 0; ScanChecked = 0
        }
    }

    It 'does not call the shared game "already had every dgVoodoo2 file"' {
        $view = Get-TpmDgVoodoo2ResultView -Result $script:Shared
        $view.Title | Should -Match 'added to 3 games'
        $view.Title | Should -Not -Match 'already had every dgVoodoo2 file'
    }

    It 'says the shared game shares its folder with the game that handled it' {
        $view = Get-TpmDgVoodoo2ResultView -Result $script:Shared
        ($view.Needs -join ' | ') | Should -Match 'delta'
        ($view.Needs -join ' | ') | Should -Match 'Shares its folder with Title charlie, already done\.'
    }

    It 'puts every selected game in exactly one outcome row' {
        $rows = @(Get-TpmDgVoodoo2GameOutcomes -Result $script:Shared)
        $rows.Count | Should -Be 4
        (($rows | ForEach-Object { $_.Game }) | Sort-Object) -join ',' | Should -Be 'alpha,bravo,charlie,delta'
    }
}

Describe 'progress bar: no line reaches the last console column when WT_SESSION is unset (#384)' {
    BeforeAll {
        Get-Module -Name TpmProgress -All | Remove-Module -Force
        $modulePath = (Resolve-Path (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1')).Path
        Import-Module $modulePath -Force -ErrorAction Stop
    }
    AfterAll { Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue }

    It 'keeps every bar line one column short of the window width, from 40 to 160 columns' {
        $savedWtSession = $env:WT_SESSION
        try {
            Remove-Item -LiteralPath Env:WT_SESSION -ErrorAction SilentlyContinue
            $over = InModuleScope TpmProgress -Parameters @{ Widths = @(40..160) } {
                param($Widths)
                $now = [datetime]'2026-01-01T00:00:10'
                $op = [pscustomobject]@{
                    Title = 'dgVoodoo2 setup for every selected game'; Stage = 'Copying the game files into each folder'
                    Current = 3; Total = 10; Tick = 0; Unit = 'Items'; NoCount = $false
                    Columns = @('Description', 'Bar', 'Percentage', 'Count', 'Elapsed', 'Remaining', 'Spinner'); EtaHidden = $false
                    StageFirstCurrent = 0; StageSamples = 1; SmoothedRate = 0.3; PauseStarted = $null; Finished = $null; Group = $false
                    Started = $now.AddSeconds(-4); StageStarted = $now.AddSeconds(-4)
                }
                $found = New-Object System.Collections.Generic.List[object]
                foreach ($w in $Widths) {
                    # The window width is the only size source: the buffer is reported unknown, so the window bound decides.
                    $script:TestWindowWidth = $w
                    function Get-TpmProgressWindowWidth { return [int]$script:TestWindowWidth }
                    function Get-TpmProgressBufferWidth { return 0 }
                    $width = Get-TpmProgressWidth -Live
                    $text = (@(Get-TpmProgressLineSegments -Op $op -State Running -Now $now -Width $width -Style Block) | ForEach-Object { $_.Text }) -join ''
                    if ($text.Length -gt ($w - 1)) { [void]$found.Add([pscustomobject]@{ Window = $w; Width = $width; Length = $text.Length }) }
                }
                return , $found.ToArray()
            }
            @($over).Count | Should -Be 0
        } finally {
            if ($null -ne $savedWtSession) { $env:WT_SESSION = $savedWtSession }
        }
    }
}
