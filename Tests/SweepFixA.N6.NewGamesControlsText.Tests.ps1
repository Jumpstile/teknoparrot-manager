#Requires -Module Pester

# SWEEPFIX A / N6: after AutoSync, choice [N] "New games only" said "Controls were checked only for the games just added" (Green)
# BEFORE the controls step ran, and also when no game was registered, no layout was chosen or the step failed.
# Now the step runs first and the screen says what really happened: nothing to set up, set up for n games, could not be set up, or
# nothing changed. The text lives in a small function (the main body cannot be loaded by a test).
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Each It names the product change that makes it fail.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $source = [System.IO.File]::ReadAllText($productionPath)
    $tokens = $null
    $parseErrors = $null
    $script:SfaN6Ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFixA N6 tests could not parse the production script.' }
    $script:SfaN6Source = $source
    $functionText = @($script:SfaN6Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-sfa-n6-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    function Invoke-SfaN6Step {
        param([string[]]$Codes = @())
        Invoke-TpmNewGamesControlsStep -UserProfilesDir 'C:\profiles' -GameProfilesDir 'C:\games' -StateDir 'C:\state' -NewGameCodes $Codes -Unattended $true
    }
    function Get-SfaN6Text { return ((@($script:SfaN6Lines | ForEach-Object { $_.Text })) -join "`n") }
}

Describe 'SweepFixA N6 the New games only controls step says what really happened' {
    BeforeEach {
        $script:SfaN6Lines = New-Object System.Collections.Generic.List[object]
        Mock Write-Log {}
        Mock Write-Host { [void]$script:SfaN6Lines.Add([pscustomobject]@{ Text = [string]$Object; Color = [string]$ForegroundColor }) }
    }

    It 'says no controls were set up when no new game was registered, and does not run the step' {
        # Mutation: print the success line before the step (or without a game) -> "were checked" or "were set up for" appears.
        Mock Invoke-TpmAutoSyncLayoutStep { [pscustomobject]@{ GamesChanged = 5; GamesWouldChange = 0; GamesFailed = 0 } }

        Invoke-SfaN6Step -Codes @()

        Should -Invoke Invoke-TpmAutoSyncLayoutStep -Times 0 -Exactly
        Get-SfaN6Text | Should -Match 'No new game was registered in TeknoParrot, so no controls were set up\.'
        Get-SfaN6Text | Should -Not -Match 'were checked'
        Get-SfaN6Text | Should -Not -Match 'were set up for'
        Get-SfaN6Text | Should -Not -Match 'other games'
        @($script:SfaN6Lines | Where-Object { $_.Color -eq 'Green' }).Count | Should -Be 0
    }

    It 'says controls were set up only after the step changed games, and limits the step to the new games' {
        # Mutation: run the step for every game (drop -OnlyCodes) -> the other games are changed; claim success before the step ran.
        Mock Invoke-TpmAutoSyncLayoutStep { [pscustomobject]@{ GamesChanged = 2; GamesWouldChange = 0; GamesFailed = 0 } }

        Invoke-SfaN6Step -Codes @('GAME1', 'GAME2', 'GAME1', '')

        Should -Invoke Invoke-TpmAutoSyncLayoutStep -Times 1 -Exactly -ParameterFilter { (@($OnlyCodes) -join ',') -eq 'GAME1,GAME2' -and $DryRun -eq $false }
        $green = @($script:SfaN6Lines | Where-Object { $_.Color -eq 'Green' })
        $green.Count | Should -Be 1
        $green[0].Text | Should -BeExactly '  Controls were set up for 2 games just added.'
        Get-SfaN6Text | Should -Match 'Your other games were not changed\.'
        Get-SfaN6Text | Should -Not -Match 'were checked'
    }

    It 'does not claim success when the step could not set up a game' {
        # Mutation: report GamesChanged and ignore GamesFailed -> a Green "set up" line appears next to a failure.
        Mock Invoke-TpmAutoSyncLayoutStep { [pscustomobject]@{ GamesChanged = 1; GamesWouldChange = 0; GamesFailed = 1 } }

        Invoke-SfaN6Step -Codes @('GAME1', 'GAME2')

        $yellow = @($script:SfaN6Lines | Where-Object { $_.Color -eq 'Yellow' })
        $yellow.Count | Should -Be 1
        $yellow[0].Text | Should -Match '1 game could not be set up'
        $yellow[0].Text | Should -Match 'See the lines above'
        @($script:SfaN6Lines | Where-Object { $_.Color -eq 'Green' }).Count | Should -Be 0
        Get-SfaN6Text | Should -Not -Match 'were set up for'
    }

    It 'says nothing changed when no layout was chosen or no game needed one' {
        # Mutation: print "set up" whenever the step ran -> the player is told controls were set up when none were.
        Mock Invoke-TpmAutoSyncLayoutStep { [pscustomobject]@{ GamesChanged = 0; GamesWouldChange = 0; GamesFailed = 0 } }

        Invoke-SfaN6Step -Codes @('GAME1')

        Get-SfaN6Text | Should -Match 'No controls were changed for the new games\.'
        Get-SfaN6Text | Should -Not -Match 'were set up for'
        @($script:SfaN6Lines | Where-Object { $_.Color -eq 'Green' }).Count | Should -Be 0
    }

    It 'the main menu block no longer claims controls were checked before the step, and calls the step after the registration line' {
        # Mutation: put the old two lines back at the top of the choice-N block -> the claim is printed first again.
        $source = $script:SfaN6Source
        $source.Contains('Controls were checked only') | Should -BeFalse
        $blocks = @($script:SfaN6Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -match "maintenanceChoice\s+-eq\s+'N'" }, $true))
        $blocks.Count | Should -Be 1
        $text = $blocks[0].Clauses[0].Item2.Extent.Text
        $registrationAt = $text.IndexOf('Registration result:')
        $stepAt = $text.IndexOf('Invoke-TpmNewGamesControlsStep')
        $registrationAt | Should -BeGreaterThan -1
        $stepAt | Should -BeGreaterThan $registrationAt
        $text | Should -Match '-NewGameCodes \$newGameCodes'
    }
}
