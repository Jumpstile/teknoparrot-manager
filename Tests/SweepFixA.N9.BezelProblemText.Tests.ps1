#Requires -Module Pester

# SWEEPFIX A / N9: after "Use my bezel folder" (copy bezels, or undo them) every outcome that was not a success said
# "Your files were put back as they were", even when the file transaction could not prove that (ACTION_REQUIRED), or had changed
# nothing at all (FAILED_BEFORE_MUTATION), and bezels that were copied and checked (only temporary files left behind) were reported as
# not copied. Now the screen says only what the transaction proved, the files it could not check go to the log, and a copy that
# worked counts as done.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs. Fake games, fake
# bezels and TestDrive folders only (the same fixture style as Fix429.UseMyBezelFolder.Tests.ps1). Each It names the product change
# that makes it fail.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFixA N9 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-sfa-n9-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    # The two thresholds the production script sets at its top level; the bezel matcher reuses them.
    $FuzzyAutoThreshold = 0.72
    $FuzzyTieMargin = 0.1

    function New-SfaN9Png { param([string]$Path, [string]$Tag = 'x')
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        [System.IO.File]::WriteAllBytes($Path, ([byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) + [System.Text.Encoding]::ASCII.GetBytes($Tag)))
    }
    # A registered game with ReShade set up: a profile XML plus a fake exe, dxgi.dll and ReShade.ini beside it.
    function New-SfaN9Game { param([string]$Root, [string]$Code, [string]$Title)
        $dir = Join-Path $Root ('games\' + $Code)
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'game.exe'), 'not a real exe')
        [System.IO.File]::WriteAllText((Join-Path $dir 'dxgi.dll'), 'dll')
        [System.IO.File]::WriteAllText((Join-Path $dir 'ReShade.ini'), 'ini')
        $profiles = Join-Path $Root 'UserProfiles'
        [void][System.IO.Directory]::CreateDirectory($profiles)
        [System.IO.File]::WriteAllText((Join-Path $profiles ($Code + '.xml')), ('<GameProfile><GameNameInternal>{0}</GameNameInternal><GamePath>{1}</GamePath><EmulatorType>TeknoParrot</EmulatorType></GameProfile>' -f $Title, (Join-Path $dir 'game.exe')))
        return $dir
    }
    function Get-SfaN9Text { return ((@($script:SfaN9Said | ForEach-Object { $_.Text })) -join "`n") }
}

Describe 'SweepFixA N9 bezel copy and undo say only what was proven' {
    BeforeEach {
        $script:SfaN9Said = New-Object System.Collections.Generic.List[object]
        $script:SfaN9Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:SfaN9Log.Add([string]$msg) }
        Mock Write-TpmText { [void]$script:SfaN9Said.Add([pscustomobject]@{ Text = [string]$Text; Color = [string]$Color }) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File }
        $script:root = Join-Path $TestDrive ('sfa-n9-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:stateRoot = Join-Path $script:root 'state'
    }

    It 'an undo that could not be checked does not say the files were put back, and logs the files' {
        # Mutation: print the old "Your files were put back as they were" for every failed undo -> that claim appears next to a failure nobody checked.
        Mock Read-TpmBezelState { @{ Folder = ''; Picks = @{}; Applied = @{ 'GAME1' = @{ Source = 'a.png' } } } }
        Mock Read-TpmYesNo { 'Y' }
        Mock Invoke-TpmBezelUndo {
            [pscustomobject]@{ Outcome = 'ACTION_REQUIRED'; Undone = @('GAME1'); LeftAlone = @(); SavedOriginals = @()
                Batch = [pscustomobject]@{ Mutation = [pscustomobject]@{ UnknownItems = @('C:\g\bezel.png') }; Rollback = [pscustomobject]@{ FailedItems = @('BezelUndo:GAME1') } } }
        }

        Invoke-TpmBezelUndoMenu -StateRoot $TestDrive

        Get-SfaN9Text | Should -Not -Match 'put back as they were'
        Get-SfaN9Text | Should -Match 'could not check your files afterwards'
        Get-SfaN9Text | Should -Not -Match 'C:\\g\\bezel\.png'
        $logText = (@($script:SfaN9Log) -join "`n")
        $logText | Should -Match 'C:\\g\\bezel\.png'
        $logText | Should -Match 'BezelUndo:GAME1'
    }

    It 'says what each outcome proved, in plain words, for a copy and for an undo' -ForEach @(
        @{ Outcome = 'FAILED_BEFORE_MUTATION'; Copy = 'Copying the bezels stopped before any file was changed. The log says why.'; Undo = 'The undo stopped before any file was changed. The log says why.' }
        @{ Outcome = 'ROLLED_BACK_VERIFIED'; Copy = 'Copying the bezels did not finish. Your files were put back as they were and checked. The log says why.'; Undo = 'The undo did not finish. Your files were put back as they were and checked. The log says why.' }
        @{ Outcome = 'CLEANUP_RESIDUE'; Copy = 'Copying the bezels did not finish. Your files are as they were before, but some temporary files could not be deleted. The log lists them.'; Undo = 'The undo did not finish. Your files are as they were before, but some temporary files could not be deleted. The log lists them.' }
        @{ Outcome = 'ACTION_REQUIRED'; Copy = 'Copying the bezels stopped partway, and TeknoParrot Manager could not check that your files were put back. Some games may have the new bezel and some the old one. The log lists the files.'; Undo = 'The undo stopped partway, and TeknoParrot Manager could not check your files afterwards. Some games may still have the bezel from TeknoParrot Manager. The log lists the files.' }
    ) {
        # Mutation: one shared sentence for every outcome -> the unproven or untouched cases claim "put back as they were".
        $result = [pscustomobject]@{ Outcome = $Outcome }
        Get-TpmBezelProblemText -Result $result | Should -BeExactly $Copy
        Get-TpmBezelProblemText -Result $result -Undo | Should -BeExactly $Undo
    }

    It 'counts bezels that were copied and checked as done when only temporary files were left, on the setup screen too' {
        # Mutation: judge only Outcome -eq SUCCEEDED (as before) -> Applied is empty and the screen says the bezels were not copied.
        $null = New-SfaN9Game -Root $script:root -Code 'HOTD4' -Title 'The House of the Dead 4'
        New-SfaN9Png (Join-Path $script:root 'bezels\The House of the Dead 4.png')
        Mock Invoke-TpmTransactionalFileBatch { [pscustomobject]@{ Outcome = 'CLEANUP_RESIDUE'; UnderlyingOutcome = 'SUCCEEDED'; Summary = 'x' } }
        $found = Find-TpmBezelFiles -Folder (Join-Path $script:root 'bezels')
        $list = Get-TpmBezelGames -UserProfilesDir (Join-Path $script:root 'UserProfiles')
        $rows = @(New-TpmBezelPlanRows -Games $list.Games -Candidates (Get-TpmBezelCandidates -Games $list.Games -Bezels $found.Files) -State (Read-TpmBezelState -StateRoot $script:stateRoot))

        $applied = Invoke-TpmBezelApply -Rows $rows -StateRoot $script:stateRoot

        @($applied.Applied) | Should -Contain 'HOTD4'
        Test-TpmBezelSucceededWithLeftovers -Result $applied | Should -BeTrue

        Mock Read-PathWithBrowse { return (Join-Path $script:root 'bezels') }
        $script:sfaN9Answers = New-Object System.Collections.Generic.Queue[string]
        Mock Read-TpmChoice { return $script:sfaN9Answers.Dequeue() }
        foreach ($a in @('F', 'A')) { $script:sfaN9Answers.Enqueue($a) }
        $script:SfaN9Said.Clear()
        Invoke-TpmBezelSetup -UserProfilesDir (Join-Path $script:root 'UserProfiles') -StateRoot $script:stateRoot
        Get-SfaN9Text | Should -Match 'Done\. 1 bezel copied and checked\.'
        Get-SfaN9Text | Should -Match 'Some temporary files could not be deleted\.'
        Get-SfaN9Text | Should -Not -Match 'were not copied'
        Get-SfaN9Text | Should -Not -Match 'did not finish'
    }

    It 'does not report a copy that was rolled back as done' {
        # Mutation: treat every non-failed batch as copied -> a rolled-back copy shows "Done" and the bezels are listed as applied.
        $null = New-SfaN9Game -Root $script:root -Code 'HOTD4' -Title 'The House of the Dead 4'
        New-SfaN9Png (Join-Path $script:root 'bezels\The House of the Dead 4.png')
        Mock Invoke-TpmTransactionalFileBatch { [pscustomobject]@{ Outcome = 'ROLLED_BACK_VERIFIED'; UnderlyingOutcome = $null; Summary = 'x' } }
        Mock Read-PathWithBrowse { return (Join-Path $script:root 'bezels') }
        $script:sfaN9Answers = New-Object System.Collections.Generic.Queue[string]
        Mock Read-TpmChoice { return $script:sfaN9Answers.Dequeue() }
        foreach ($a in @('F', 'A')) { $script:sfaN9Answers.Enqueue($a) }

        Invoke-TpmBezelSetup -UserProfilesDir (Join-Path $script:root 'UserProfiles') -StateRoot $script:stateRoot

        Get-SfaN9Text | Should -Not -Match 'Done\.'
        Get-SfaN9Text | Should -Match 'put back as they were and checked'
        (Get-SfaN9Text) | Should -Not -Match 'Some temporary files'
    }

    It 'an undo whose bezels were put back and checked counts as done when only temporary files were left' {
        # Mutation: judge only SUCCEEDED / NO_OP in Invoke-TpmBezelUndoMenu -> a good undo is reported as "did not finish".
        Mock Read-TpmBezelState { @{ Folder = ''; Picks = @{}; Applied = @{ 'GAME1' = @{ Source = 'a.png' } } } }
        Mock Read-TpmYesNo { 'Y' }
        Mock Invoke-TpmBezelUndo {
            [pscustomobject]@{ Outcome = 'CLEANUP_RESIDUE'; Undone = @('GAME1'); LeftAlone = @(); SavedOriginals = @()
                Batch = [pscustomobject]@{ UnderlyingOutcome = 'SUCCEEDED' } }
        }

        Invoke-TpmBezelUndoMenu -StateRoot $TestDrive

        Get-SfaN9Text | Should -Match 'Done\. 1 bezel put back and checked\.'
        Get-SfaN9Text | Should -Match 'Some temporary files could not be deleted\.'
        Get-SfaN9Text | Should -Not -Match 'did not finish'
    }
}
