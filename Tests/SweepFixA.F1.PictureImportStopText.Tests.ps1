#Requires -Module Pester

# SWEEPFIX A / F1: when the LaunchBox picture import was stopped by an error, the screen always said "Some pictures may already be copied"
# and printed the raw error text, even when the error came while reading LaunchBox or building the preview (nothing was copied).
# Now the screen says plainly whether anything could have been copied: before the copy started, "nothing was copied; your games and
# LaunchBox were not changed"; after it started, "some pictures may already be copied; use the Undo choice here". The error text goes
# to the log and to the [D] details block of the result, not to the main screen.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs. Every LaunchBox
# call is mocked; nothing under TestDrive is written. Each It names the product change that makes it fail.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFixA F1 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-sfa-f1-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    function Get-SfaF1ScreenText { return ((@($script:SfaF1Screen)) -join "`n") }
}

Describe 'SweepFixA F1 the picture import stop text says whether anything could be copied' {
    BeforeEach {
        $script:SfaF1Screen = New-Object System.Collections.Generic.List[string]
        $script:SfaF1Outcome = $null
        $script:SfaF1Choices = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($answer in @('I', '1')) { $script:SfaF1Choices.Enqueue($answer) }
        Mock Write-Log {}
        Mock Write-TpmText { [void]$script:SfaF1Screen.Add([string]$Text) }
        Mock Write-TpmOutcome { $script:SfaF1Outcome = [pscustomobject]@{ Title = $Title; Status = $Status; Next = $Next; Blocks = @($DetailBlocks) } }
        Mock Read-TpmChoice { return $script:SfaF1Choices.Dequeue() }
        Mock Read-PathWithBrowse { return $TestDrive }
        Mock Get-TpmLaunchBoxStepPlatforms { @('Arcade') }
        Mock Get-TpmGamesDbForLaunchBox { [pscustomobject]@{ Index = @{} } }
        Mock Read-TpmLaunchBoxOwned { @{} }
        Mock Resolve-TpmLaunchBoxRoot { return $TestDrive }
        Mock Get-TpmLaunchBoxPreviewNote { '' }
        Mock Read-TpmYesNo { 'Y' }
        Mock Wait-TpmLaunchBoxClosedForPictures { $true }
        Mock Save-TpmLaunchBoxFolderApproved {}
        Mock Invoke-TpmLaunchBoxMediaImport { throw 'must not be called' }
        Mock Get-TpmLaunchBoxMediaPlan {
            [pscustomobject]@{
                Exact = @([pscustomobject]@{ Game = [pscustomobject]@{ Title = 'Game One'; Platform = 'Arcade' }; Image = 'a.png'; Dest = 'b.png'; Replaces = $null })
                Near = @(); NoImage = @(); Existing = @(); ImageCount = 1; GameCount = 1
            }
        }
    }

    It 'says nothing was copied and keeps the error off the main screen when reading LaunchBox fails' {
        # Mutation: keep the old catch text -> "Some pictures may already be copied" and a "Reason:" line with the raw error are on the main screen.
        Mock Get-TpmLaunchBoxMediaPlan { throw 'Access to the path X is denied.' }

        Invoke-TpmLaunchBoxMediaStep -lbRoot $TestDrive -userProfilesDir $TestDrive

        $script:SfaF1Outcome.Title | Should -BeExactly 'The picture import stopped before anything was copied. Your games and LaunchBox were not changed.'
        $script:SfaF1Outcome.Status | Should -BeExactly 'Problem'
        Get-SfaF1ScreenText | Should -Not -Match 'may already be copied'
        Get-SfaF1ScreenText | Should -Not -Match 'Reason:'
        Get-SfaF1ScreenText | Should -Not -Match 'Access to the path'
        (@($script:SfaF1Outcome.Blocks | ForEach-Object { $_.Lines }) -join "`n") | Should -Match 'Reason: Access to the path X is denied\.'
        $script:SfaF1Outcome.Next | Should -Match 'Press D'
        Should -Invoke Invoke-TpmLaunchBoxMediaImport -Times 0 -Exactly
    }

    It 'still says nothing was copied when only saving TPM''s own folder setting fails before the import starts' {
        # Mutation: set the "import started" flag before Save-TpmLaunchBoxFolderApproved -> a failed settings save is called a possible copy.
        Mock Save-TpmLaunchBoxFolderApproved { throw 'The settings file is read-only.' }

        Invoke-TpmLaunchBoxMediaStep -lbRoot $TestDrive -userProfilesDir $TestDrive

        $script:SfaF1Outcome.Title | Should -BeExactly 'The picture import stopped before anything was copied. Your games and LaunchBox were not changed.'
        Should -Invoke Invoke-TpmLaunchBoxMediaImport -Times 0 -Exactly
    }

    It 'says pictures may be copied and points to Undo when the error comes after the copy started' {
        # Mutation: always say nothing was copied -> a stop in the middle of the copy tells the player nothing changed.
        Mock Invoke-TpmLaunchBoxMediaImport { throw 'disk removed' }

        Invoke-TpmLaunchBoxMediaStep -lbRoot $TestDrive -userProfilesDir $TestDrive

        $script:SfaF1Outcome.Title | Should -BeExactly 'The picture import was stopped. Some pictures may already be copied. Use the Undo choice here to remove them.'
        $script:SfaF1Outcome.Status | Should -BeExactly 'Problem'
        Get-SfaF1ScreenText | Should -Not -Match 'disk removed'
        (@($script:SfaF1Outcome.Blocks | ForEach-Object { $_.Lines }) -join "`n") | Should -Match 'Reason: disk removed'
        Should -Invoke Invoke-TpmLaunchBoxMediaImport -Times 1 -Exactly
    }
}
