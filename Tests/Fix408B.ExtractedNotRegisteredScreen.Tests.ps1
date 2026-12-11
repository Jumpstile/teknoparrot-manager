#Requires -Module Pester

# Issue #408: the AutoSync screen after extraction must say the files were only unpacked and what each choice does.
# Only the result branch is loaded; no registration or extraction runs.

BeforeAll {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$null, [ref]$null)
    $branch = $ast.Find({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Clauses[0].Item1.Extent.Text -ceq '$registrationFolders.Count -gt 0 -and -not $dryRunActive' -and $args[0].Extent.Text.Contains('$maintenanceChoice =') }, $true)
    $script:RegistrationScreen = [scriptblock]::Create($branch.Extent.Text)
    function Read-TpmChoice { param($Prompt, $Choices, $Default) }
    function Write-Log { param($msg) }
}

Describe 'The screen after extraction says what happened and what each choice does' {
    It 'shows the right result and next choices when registration is <Outcome>' -TestCases @(
        @{ Outcome = 'SUCCEEDED'; Line = 'Fixture was extracted and registered in TeknoParrot.' }
        @{ Outcome = 'PARTIAL_APPLIED'; Line = 'Fixture was extracted. That only means the files were unpacked, not that the game is ready in TeknoParrot.' }
    ) {
        param($Outcome, $Line)
        $script:Screen = [System.Collections.Generic.List[string]]::new()
        Mock Write-Host { [void]$script:Screen.Add([string]$Object) }
        Mock Read-TpmChoice { 'B' }
        $registrationFolders = @((Join-Path $TestDrive 'Fixture'))
        $dryRunActive = $false
        $result = @{ Outcome = $Outcome; Unmatched = @() }
        $registrationFollowUp = @()
        $manualRegData = @()

        foreach ($once in 1) { . $script:RegistrationScreen }

        $text = $script:Screen -join "`n"
        $text | Should -Match ([regex]::Escape($Line))
        $text | Should -Match 'What should I do next\?'
        $text | Should -Match '\[N\] New games only \(default\) -- set up controls for the games just added, then stop'
        $text | Should -Match '\[A\] All games -- also repair your whole library, then set up controls for all of it'
        $text | Should -Match '\[B\] Back'
        Should -Invoke Read-TpmChoice -Times 1 -Exactly -ParameterFilter { ($Choices -join '/') -eq 'N/A/B' -and $Default -eq 'N' }
        if ($Outcome -eq 'SUCCEEDED') { $text | Should -Not -Match 'not that the game is ready' }
        else { $text | Should -Not -Match 'extracted and registered' }
    }
}
