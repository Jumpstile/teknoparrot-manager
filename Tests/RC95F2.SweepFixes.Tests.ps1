#Requires -Module Pester

# Fixes from the whole-repo sweep (RC9.5, part 2).
# What a user sees or loses: the "every game" control sheet really lists the games; a bezel the user picked is never swapped for a guess;
# the country question works when no country can be listed; the LEDBlinky preview counts open choices once.
# What this CANNOT prove: the full screens on a real PC. The production script is parsed and only its function definitions are dot-sourced.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95F2 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:FunctionFile = Join-Path $TestDrive 'tpm-rc95f2-functions.ps1'
    [System.IO.File]::WriteAllText($script:FunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:FunctionFile
}

Describe 'Every-game control sheet lists the registered games' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-TpmCompactExtractionProgress { }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File }
    }

    It 'returns each readable profile with its title and skips only a broken one' {
        # Mutation: pass an unknown parameter to Get-TpmProfileFriendlyTitle -> every game is skipped and the sheet is empty.
        $dir = Join-Path $TestDrive 'allgames'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'GoodGame.xml'), '<GameProfile><Description>Good Game Deluxe</Description></GameProfile>')
        [System.IO.File]::WriteAllText((Join-Path $dir 'PlainName.xml'), '<GameProfile><GameNameInternal>x</GameNameInternal></GameProfile>')
        [System.IO.File]::WriteAllText((Join-Path $dir 'Broken.xml'), '<GameProfile><oops>')
        $all = Get-TpmControlsAllGames -UserProfilesDir $dir
        @($all.Games).Count | Should -Be 2
        $all.Skipped | Should -Be 1
        (@($all.Games | Where-Object Code -eq 'GoodGame')[0]).Title | Should -Be 'Good Game Deluxe'
        (@($all.Games | Where-Object Code -eq 'PlainName')[0]).Title | Should -Be 'Plain Name'
    }
}

Describe 'A remembered bezel pick is never swapped for a guess' {
    BeforeEach { Mock Write-Log { } }

    It 'asks again when the remembered bezel is no longer offered, and keeps a pick that is still offered' {
        # Mutation: fall through to the automatic ranking when the pick is missing -> a different bezel is applied quietly.
        $game = [pscustomobject]@{ ProfileId = 'G1'; Shared = $false; HasReShade = $true; Dest = (Join-Path $TestDrive 'nofile.png') }
        $good = [pscustomobject]@{ Bezel = [pscustomobject]@{ Name = 'good.png'; Path = (Join-Path $TestDrive 'good.png') }; Score = 0.95; NumberMismatch = $false }
        $candidates = @{ G1 = @($good) }
        $state = [pscustomobject]@{ Picks = @{ G1 = 'gone.png' }; Applied = @{} }
        $row = @(New-TpmBezelPlanRows -Games @($game) -Candidates $candidates -State $state)[0]
        $row.Chosen | Should -BeNullOrEmpty
        $row.Status | Should -Be 'NeedsChoice'

        $state.Picks['G1'] = 'GOOD.png'
        $kept = @(New-TpmBezelPlanRows -Games @($game) -Candidates $candidates -State $state)[0]
        $kept.Confidence | Should -Be 'Your choice'
        $kept.Chosen.Name | Should -Be 'good.png'
    }
}

Describe 'Country question with no country to list' {
    BeforeEach {
        Mock Write-Host { }
        Mock Write-TpmText { }
    }

    It 'does not offer L choices or the "Type L" line, and still lets the user go back or choose automatic' {
        # Mutation: build L choices from 1..0 -> L1 and L0 are accepted and an untrue instruction is shown.
        $script:seenChoices = $null
        Mock Read-TpmChoice { $script:seenChoices = @($Choices); return 'A' }
        $answer = Read-TpmRegionChoice -Offers @() -ZeroText 'Go back (change nothing)' -OfferNeutral
        $answer.Neutral | Should -BeTrue
        @($script:seenChoices | Where-Object { $_ -like 'L*' }).Count | Should -Be 0
        $script:seenChoices | Should -Contain '0'
        $script:seenChoices | Should -Contain 'A'
        Should -Invoke Write-TpmText -Times 0 -Exactly -ParameterFilter { $Text -like 'Type L*' }
    }
}

Describe 'LEDBlinky preview counts open choices once' {
    It 'counts a control that was not detected only as a held control, not again as a family' {
        # Mutation: count every family -> the same controls are counted twice.
        $plan = [pscustomobject]@{
            Pairing = [pscustomobject]@{
                Held = @([pscustomobject]@{ Name = 'WHEEL1' }, [pscustomobject]@{ Name = 'WHEEL2' })
                LedsWithoutControl = @()
                Families = @([pscustomobject]@{ Family = 'Wheel or pedals'; Status = 'ControlNotDetected' }, [pscustomobject]@{ Family = 'Light gun'; Status = 'DetectedNoControl' })
            }
            Groups = @()
        }
        Get-TpmLedNeedsChoiceCount -Plan $plan | Should -Be 3
    }
}
