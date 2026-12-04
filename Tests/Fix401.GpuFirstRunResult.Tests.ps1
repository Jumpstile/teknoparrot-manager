#Requires -Module Pester

# Issue #401 follow-up: the GPU fix result (menu 8 and the first-run setup) for games on a drive that is not connected.
#   - A skip because of a missing drive names the drive and is not counted as a failure.
#   - The progress bar does not end as FAILED when nothing failed and games were only skipped.
#   - The counts line says how many games were selected, changed, skipped and failed.
# Only the function definitions are loaded. Nothing real is read or written.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:logPath = Join-Path $TestDrive 'test.log'
    Mock Write-Log {}
    Mock Write-Host {}

    $gpuStep = $ast.Find({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Clauses[0].Item1.Extent.Text -ceq '$doGpuFix -eq "Y"' }, $true)
    $script:GpuFirstRunStep = [scriptblock]::Create($gpuStep.Extent.Text)

    function New-GpuSkip { param([string]$Game, [string]$Path) [pscustomobject]@{ Game = $Game; ReasonKey = 'DEVICE_UNAVAILABLE'; Reason = 'The saved game drive or device is unavailable.'; SavedPath = $Path; NextAction = 'n'; Technical = 't' } }
    # What the GPU fix engine returns when two of four selected games are on drive L: (not connected) and two were changed.
    function New-LegacyGpu {
        param([string[]]$Changed, [string[]]$Skipped, [object[]]$Details)
        [pscustomobject]@{
            Succeeded = $false; GpuName = 'NVIDIA Test'; GpuVendor = 'NVIDIA'; Updated = $Changed.Count; Unchanged = 0; NotApplicable = 0; Skipped = $Skipped.Count
            MissingDevice = $Skipped.Count; MissingPath = 0; Errors = 0; SkipDetails = $Details; FailureRecords = @(); Backup = $null; Reason = $null
            SelectedItems = @($Changed + $Skipped); ChangedItems = $Changed; CompletedItems = $Changed; FailedItems = @(); SkippedItems = $Skipped; UnattemptedItems = @(); UnknownItems = @()
        }
    }
}

Describe 'GPU fix with games on a drive that is not connected (#401)' {
    It 'leaves a profile with a missing game file alone before making a backup' {
        $profile = Join-Path $TestDrive 'MissingGame.xml'
        $missingExe = [System.Security.SecurityElement]::Escape((Join-Path $TestDrive 'missing.exe'))
        $original = "<GameProfile><GamePath>$missingExe</GamePath></GameProfile>"
        [IO.File]::WriteAllText($profile, $original)
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'AMD'; Name = 'Fixture' } }
        Mock Get-GpuFixFieldNames { [pscustomobject]@{ BoolFields = @(); DropdownFields = @(); GameProfilesFound = $false } }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-Item -LiteralPath (Join-Path $TestDrive 'MissingGame.xml') }
        Mock Write-TpmCompactExtractionProgress {}
        Mock New-TpmVerifiedUserProfilesBackup { throw 'a skipped game does not need a backup' }

        $result = Invoke-GpuFixSetup -UserProfilesDir $TestDrive -TpRoot $TestDrive

        $result.MissingPath | Should -Be 1
        $result.SkipDetails.ReasonKey | Should -BeExactly 'GAME_PATH_MISSING'
        $result.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
        [IO.File]::ReadAllText($profile) | Should -BeExactly $original
        Should -Invoke New-TpmVerifiedUserProfilesBackup -Times 0 -Exactly
    }

    It 'names the drive, calls the games skipped, and shows how many were selected, changed and skipped' {
        $details = @((New-GpuSkip 'GameC' 'L:\Games\c\c.exe'), (New-GpuSkip 'GameD' 'L:\Games\d\d.exe'))
        Mock Invoke-GpuFixSetupLegacy { New-LegacyGpu -Changed @('GameA', 'GameB') -Skipped @('GameC', 'GameD') -Details $details }
        $result = Invoke-GpuFixSetup -UserProfilesDir (Join-Path $TestDrive 'UP') -TpRoot $TestDrive
        $view = Get-TpmGpuFixResultView -Result $result
        $view.Needs | Should -Contain '2 games skipped. Drive L: is not connected.'
        ($view.Done -join ' ') | Should -Match 'You selected 4 games: 2 changed, 2 skipped\.'
        ($view.Needs -join ' ') | Should -Not -Match 'fail'
    }

    It 'points to the real GPU menu entry after <Case>' -TestCases @(
        @{ Case = 'a missing drive'; MissingDevice = 1 }
        @{ Case = 'another failure'; MissingDevice = 0 }
    ) {
        param($Case, $MissingDevice)
        $gpu = Get-MainMenuSections | ForEach-Object { $_.Items } | Where-Object Mode -eq 'GpuFixSetup'
        $gpuMenuText = '{0}) {1}' -f $gpu.Number, $gpu.Label
        $script:GpuFailure = [pscustomobject]@{
            Outcome = 'FAILED_BEFORE_MUTATION'; Cancelled = $false; Skipped = $MissingDevice; MissingDevice = $MissingDevice
            SkipDetails = @(if ($MissingDevice) { New-GpuSkip 'GameC' 'L:\Games\c\c.exe' })
        }
        $script:GpuFailure.PSTypeNames.Insert(0, 'TPM.TransactionResult.v1')
        Mock Invoke-TpmProgressGroup { $script:GpuFailure }
        Mock Test-TpmInteractiveInput { $false }
        $script:GpuScreen = [System.Collections.Generic.List[string]]::new()
        Mock Write-TpmText { [void]$script:GpuScreen.Add($Text) }
        $doGpuFix = 'Y'
        $userProfilesDir = Join-Path $TestDrive 'UP'
        $tpRoot = $TestDrive
        $onboardingFollowUp = [System.Collections.Generic.List[string]]::new()

        & $script:GpuFirstRunStep

        if ($MissingDevice) {
            $script:GpuScreen | Should -Contain '- 1 game skipped. Drive L: is not connected.'
            $script:GpuScreen | Should -Contain "Next: Connect the drive, or choose 14 (Library health check) in the main menu to repair these games. Then run $gpuMenuText again from the main menu."
        } else {
            $script:GpuScreen | Should -Contain "Next: Run $gpuMenuText again from the main menu if you want to retry."
        }
    }

    It 'does not end the progress bar as FAILED when games were only skipped' {
        $details = @((New-GpuSkip 'GameC' 'L:\Games\c\c.exe'))
        Mock Invoke-GpuFixSetupLegacy { New-LegacyGpu -Changed @() -Skipped @('GameC') -Details $details }
        $result = Invoke-GpuFixSetup -UserProfilesDir (Join-Path $TestDrive 'UP') -TpRoot $TestDrive
        $result.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        Get-TpmProgressCloseState -Result $result | Should -Be 'Final'
    }

    It 'names two missing drives' {
        $details = @((New-GpuSkip 'GameC' 'L:\a.exe'), (New-GpuSkip 'GameD' 'M:\b.exe'))
        Mock Invoke-GpuFixSetupLegacy { New-LegacyGpu -Changed @('GameA') -Skipped @('GameC', 'GameD') -Details $details }
        $result = Invoke-GpuFixSetup -UserProfilesDir (Join-Path $TestDrive 'UP') -TpRoot $TestDrive
        (Get-TpmGpuFixResultView -Result $result).Needs | Should -Contain '2 games skipped. Drives L: and M: are not connected.'
    }
}
