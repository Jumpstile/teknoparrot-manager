#Requires -Module Pester

# FXE E3: the Controls screen (menu 4) has a Back choice. B and Q go back to the main menu, and so does Enter: Enter used to pick 3
# and start the check of every registered game. The production script is parsed and only its function definitions are dot-sourced.
BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput([System.IO.File]::ReadAllText($productionPath), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FXE tests could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'tpm-fxe-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
}

Describe 'FXE E3: the Controls screen question' {
    BeforeEach {
        $script:fxeAnswers = New-Object 'System.Collections.Generic.Queue[string]'
        $script:fxeAsked = New-Object System.Collections.Generic.List[string]
        # Read-HostSafe stays real, so a blank answer gets the question's default exactly as it does on a console.
        Mock Read-Host {
            [void]$script:fxeAsked.Add([string]$Prompt)
            if ($script:fxeAnswers.Count -eq 0) { throw 'UNEXPECTED PROMPT: the test ran out of answers.' }
            return $script:fxeAnswers.Dequeue()
        }
        Mock Exit-TpmProcess { throw 'Input ended: the test ran out of answers.' }
        Mock Write-Host { }
        Mock Write-Log { }
    }

    It 'goes back to the main menu on <Typed>, and does not start the check of every game' -ForEach @(
        @{ Typed = 'Enter'; Answer = '' }
        @{ Typed = 'B'; Answer = 'b' }
        @{ Typed = 'Q'; Answer = 'q' }
    ) {
        # Who it protects: a player who opened Controls by mistake. Enter started a scan of every registered game, and B and Q were refused.
        # Mutation: keep -Default '3' on the question -> Enter returns 3 and the library-wide check starts.
        # Mutation: take out Q from the choices -> Q is refused as an invalid choice.
        $script:fxeAnswers.Enqueue($Answer)
        Read-TpmControlsChoice | Should -BeExactly 'B'
        $script:fxeAsked.Count | Should -Be 1 -Because 'one answer was enough; the question was not asked again'
    }

    It 'still returns choice <Number>, and the question says how to go back' -ForEach @(
        @{ Number = '1' }, @{ Number = '2' }, @{ Number = '3' }, @{ Number = '4' }, @{ Number = '5' }
    ) {
        $script:fxeAnswers.Enqueue($Number)
        Read-TpmControlsChoice | Should -BeExactly $Number
        $script:fxeAsked[0] | Should -Match 'or B to go back'
    }

    It 'asks again after an answer that is not a choice' {
        $script:fxeAnswers.Enqueue('9')
        $script:fxeAnswers.Enqueue('2')
        Read-TpmControlsChoice | Should -BeExactly '2'
        $script:fxeAsked.Count | Should -Be 2
    }
}
