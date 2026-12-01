#Requires -Module Pester

# Sweep fix 12 (game path repair): a game file another game already took blocks the first game's save, the library folder's own name
# no longer decides which edition is right, and the Details of a repair never call an unsaved path "saved".
# Real folders under TestDrive; a drive letter that does not exist on this PC stands for the old drive.
# What this CANNOT prove: a run against a real library.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFix12 bootstrap could not parse the production script.' }
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'sweepfix12-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    function Write-Log { param([string]$msg) }

    $script:sf12Old = @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'P', 'O', 'N', 'M' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) }) | Select-Object -First 1
    if (-not $script:sf12Old) { throw 'SweepFix12 needs one unused drive letter.' }
}

Describe 'Repair: two games that want the same file (sweep fix 12, item A)' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-Host {}
        Mock Write-TpmCompactExtractionProgress {}
        $script:sf12Root = Join-Path $TestDrive ('rp-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:sf12Profiles = Join-Path $script:sf12Root 'UserProfiles'
        $script:sf12Games = Join-Path $script:sf12Root 'Games'
        [void][System.IO.Directory]::CreateDirectory($script:sf12Profiles)
        [void][System.IO.Directory]::CreateDirectory((Join-Path $script:sf12Games 'Aqua'))
        [System.IO.File]::WriteAllText((Join-Path $script:sf12Games 'Aqua\game.exe'), 'game')
        $oldPath = $script:sf12Old + ':\Arcade Games\Aqua\game.exe'
        foreach ($code in @('AquaOne', 'AquaTwo')) {
            [System.IO.File]::WriteAllText((Join-Path $script:sf12Profiles ($code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $oldPath))
        }
        $script:sf12Index = @{ 'game.exe' = @('AquaOne', 'AquaTwo') }
    }

    It 'flags both games as a conflict and saves neither one' {
        $plan = @((Repair-GamePaths -userProfilesDir $script:sf12Profiles -installFolder $script:sf12Games -profileIndex $script:sf12Index -DryRun:$true).Reports)
        @($plan | Where-Object { $_.Status -eq 'candidate' }).Count | Should -Be 0
        @($plan | Where-Object { $_.PSObject.Properties['Conflict'] }).Count | Should -Be 2

        [void](Repair-GamePaths -userProfilesDir $script:sf12Profiles -installFolder $script:sf12Games -profileIndex $script:sf12Index -DryRun:$false)
        foreach ($code in @('AquaOne', 'AquaTwo')) {
            (Read-Xml -Path (Join-Path $script:sf12Profiles ($code + '.xml'))).GameProfile.GamePath | Should -BeLike ($script:sf12Old + ':\*')
        }
    }
}

Describe 'Edition marks ignore the library folder itself (sweep fix 12, item B)' {
    It 'does not read a version from the library folder name for a file directly under it' {
        # The file sits directly in the library folder "Lib (v2.0)"; that name says nothing about the game's version.
        Test-TpmSameEdition -OldPath 'D:\Old\Game (v2.0)\game.exe' -NewPath 'C:\Games\Lib (v2.0)\game.exe' -InstallFolder 'C:\Games\Lib (v2.0)' | Should -BeFalse
    }

    It 'does not read a year from the library folder name of the old saved path' {
        Test-TpmSameEdition -OldPath 'C:\Games\Lib (2019)\game.exe' -NewPath 'C:\Games\Lib (2019)\Game (2016)\game.exe' -InstallFolder 'C:\Games\Lib (2019)' | Should -BeTrue
    }
}

Describe 'Repair details label only a saved path as saved (sweep fix 12, item I)' {
    It 'calls a candidate and a failed save "not saved" and a fixed path "New saved path"' {
        $reports = @(
            [pscustomobject]@{ Code = 'Cand'; Status = 'candidate'; PreviousPath = 'Q:\old\a.exe'; NewPath = 'C:\Games\a.exe'; CandidatePaths = @('C:\Games\a.exe') },
            [pscustomobject]@{ Code = 'Fail'; Status = 'save-failed'; PreviousPath = 'Q:\old\b.exe'; NewPath = 'C:\Games\b.exe'; Reason = 'profile save or verification failed' },
            [pscustomobject]@{ Code = 'Done'; Status = 'fixed'; PreviousPath = 'Q:\old\c.exe'; NewPath = 'C:\Games\c.exe' }
        )
        $blocks = @(Get-TpmRepairDetailBlocks -Reports $reports -InstallFolder 'C:\Games')
        $lines = @($blocks | Where-Object { $_.Heading -like 'candidate*' } | ForEach-Object { $_.Lines })
        ($lines -join "`n") | Should -Not -Match 'New saved path'
        ($lines -join "`n") | Should -Match 'not saved'
        $failLines = @($blocks | Where-Object { $_.Heading -like 'save-failed*' } | ForEach-Object { $_.Lines })
        ($failLines -join "`n") | Should -Not -Match 'New saved path'
        $fixedLines = @($blocks | Where-Object { $_.Heading -like 'fixed*' } | ForEach-Object { $_.Lines })
        ($fixedLines -join "`n") | Should -Match 'New saved path'
    }
}
