#Requires -Module Pester

# The Action Required rows in README.md and docs/USER-GUIDE.md must use the words the program really shows (issue 260).
BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'TeknoParrot-Manager.ps1'), [ref]$null, [ref]$null)
    $names = @(
        'Get-TeknoParrotWizardAdviceLines', 'Get-TpmActionRequiredGroups', 'Get-TpmActionRequiredPlainLines',
        'Get-TpmExecutableDisplayName', 'Get-TpmRepairFileFollowUpBlocks', 'Get-TpmTransactionField',
        'New-TpmActionRequiredReportText', 'Get-TpmPrerequisiteScreenLines', 'Format-TpmNameList', 'Join-TpmPostgresSetupNames', 'Test-TpmStandaloneFolderName'
    )
    foreach ($function in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -in $names }, $true)) {
        . ([scriptblock]::Create($function.Extent.Text))
    }
    $screen = $ast.Find({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Clauses[0].Item1.Extent.Text -ceq '$hasAnyAction' -and $args[0].Extent.Text.Contains('Get-TpmActionRequiredPlainLines') }, $true)
    $script:ActionScreen = [scriptblock]::Create($screen.Extent.Text)
    function Write-TpmText { param($Text, $Color, [switch]$BreakLongWords, [switch]$BlankBefore, [switch]$BlankAfter) }
    function Write-Log {}
    function Get-TpmGameTitle { param($Code) $Code }
    function Get-TpmGuideStandaloneGames { @() }
    $script:docs = @(
        @{ Name = 'README.md'; Text = [IO.File]::ReadAllText((Join-Path $root 'README.md')) }
        @{ Name = 'docs/USER-GUIDE.md'; Text = [IO.File]::ReadAllText((Join-Path $root 'docs/USER-GUIDE.md')) }
    )

    function Get-DocRowTitles {
        param([string]$Text)
        $section = [regex]::Match($Text, '(?s)## Action Required Summary(.*?)### More detail: Action Required Summary').Groups[1].Value
        foreach ($row in [regex]::Matches($section, '(?m)^\| \*\*(.+?)\*\* \|')) {
            $row.Groups[1].Value.Replace('(AMD or INTEL)', 'AMD').Replace('(EMULATOR NAME)', 'PCSX2').Replace('(game code)', 'Fixture')
        }
    }
}

Describe 'Action Required rows match the program' {
    It 'documents the real first-time setup note in both guides' {
        foreach ($state in @('Incomplete', 'Unknown')) {
            $lines = Get-TeknoParrotWizardAdviceLines -WizardState @{ State = $state } -TeknoParrotRoot $TestDrive
            foreach ($doc in $script:docs) {
                $missing = @($lines | ForEach-Object { ($_ -replace '(Open this file:).*', '$1').Trim() } | Where-Object { $doc.Text.IndexOf($_, [StringComparison]::Ordinal) -lt 0 })
                $missing | Should -BeNullOrEmpty -Because ("{0} must include: {1}" -f $doc.Name, ($missing -join ' | '))
            }
        }
    }

    It 'documents the headings players see on screen or in the saved Action Required report' {
        $script:ActionLines = [System.Collections.Generic.List[string]]::new()
        Mock Write-Host { [void]$script:ActionLines.Add(([string]$Object).Trim()) }
        Mock Write-TpmText { [void]$script:ActionLines.Add($Text.Trim()) }
        $hasAnyAction = $dryRunActive = $true
        $result = [pscustomobject]@{ Unmatched = @('Fixture folder') }
        $onboardingFollowUp = [System.Collections.Generic.List[string]]::new()
        $onboardingFollowUp.AddRange([string[]](Get-TeknoParrotWizardAdviceLines -WizardState @{ State = 'Incomplete' } -TeknoParrotRoot $TestDrive))
        $manualRegData = @{ Fixture = @{ ProfileCount = 2; ExeName = 'game.exe' } }
        $amb2 = @(@{ Code = 'Fixture'; Exe = 'game.exe' })
        $nf = @(@{ Code = 'Missing'; WrongVersion = $false }, @{ Code = 'Wrong'; WrongVersion = $true })
        $compatWarnings = @{
            PathTooLong = @(@{ Code = 'Fixture' }); DllMismatch = @(@{ Code = 'Fixture' })
            GpuIncompatible = @(@{ Code = 'Fixture'; Vendor = 'AMD' }); BiosMissing = @()
            ExeMissing = @(@{ EmulatorType = 'PCSX2'; AffectedGames = @('Fixture') })
        }
        $controlReadinessItems = @(@{ Code = 'Fixture'; SummaryLines = @() })
        & $script:ActionScreen

        # Both labels are report headings; the firmware screen uses a different, shorter title.
        $reportWarnings = $compatWarnings.Clone()
        $reportWarnings.BiosMissing = @([pscustomobject]@{ EmulatorType = 'PCSX2'; AffectedGames = @('Fixture'); MissingFiles = @('firmware.bin') })
        $report = New-TpmActionRequiredReportText -RunId 'fixture' -CompatibilityWarnings $reportWarnings -GameNotesPath 'fixture-notes.txt'
        $reportTitles = @($report -split '\r?\n' | ForEach-Object { $_ -replace ' were written separately to:$', '' })
        foreach ($doc in $script:docs) {
            $titles = @(Get-DocRowTitles -Text $doc.Text)
            $titles.Count | Should -BeGreaterThan 10
            $missing = @($titles | Where-Object {
                if ($_ -cin @('PCSX2 FIRMWARE NOT INSTALLED', 'Additional informational game notes')) { $_ -cnotin $reportTitles }
                else { $_ -cnotin $script:ActionLines }
            })
            $missing | Should -BeNullOrEmpty -Because ("{0} uses these titles not shown by TPM: {1}" -f $doc.Name, ($missing -join ' | '))
        }
    }
}

Describe 'Issue 260: the open-TeknoParrot question comes after the first-time setup steps' {
    BeforeAll {
        # The saved report and the run id are not what is tested here; the real screen block runs with these stand-ins.
        function Write-TpmActionRequiredReports { param([Parameter(ValueFromRemainingArguments)]$Ignored) $true }
        function Get-TpmSessionRunId { 'fixture-run' }
        function Read-TpmYesNo { param([string]$Prompt, [string]$Default) }
        function Invoke-ActionScreenFixture {
            param([string]$State = 'Incomplete', [bool]$Unattended = $false, [bool]$DryRun = $false)
            $tpRoot = Join-Path $TestDrive 'tp-fixture'
            [void][System.IO.Directory]::CreateDirectory($tpRoot)
            [System.IO.File]::WriteAllText((Join-Path $tpRoot 'TeknoParrotUi.exe'), '')
            $script:FixtureExe = Join-Path $tpRoot 'TeknoParrotUi.exe'
            $hasAnyAction = $true
            $dryRunActive = $DryRun
            $wizardAdviceLines = @(Get-TeknoParrotWizardAdviceLines -WizardState @{ State = $State } -TeknoParrotRoot $tpRoot)
            $onboardingFollowUp = [System.Collections.Generic.List[string]]::new()
            $onboardingFollowUp.AddRange([string[]]$wizardAdviceLines)
            $result = [pscustomobject]@{ Unmatched = @() }
            $manualRegData = @{}; $amb2 = @(); $nf = @()
            $compatWarnings = @{ PathTooLong = @(); DllMismatch = @(); GpuIncompatible = @(); BiosMissing = @(); ExeMissing = @() }
            $controlReadinessItems = @()
            & $script:ActionScreen
        }
    }
    BeforeEach {
        $script:Shown = [System.Collections.Generic.List[string]]::new()
        $script:Answer = 'N'
        Mock Write-Host { [void]$script:Shown.Add(([string]$Object).Trim()) }
        Mock Write-TpmText { [void]$script:Shown.Add($Text.Trim()) }
        Mock Read-TpmYesNo { [void]$script:Shown.Add('QUESTION: ' + $Prompt.Trim()); $script:Answer }
        Mock Start-Process {}
    }

    It 'shows the numbered steps first and only then asks, and N opens nothing' {
        # Who it protects: a new player who must read why TeknoParrot should be opened before being asked to open it.
        Invoke-ActionScreenFixture
        $steps = $script:Shown.IndexOf('1. Open this file: ' + $script:FixtureExe)
        $question = $script:Shown.IndexOf('QUESTION: Open TeknoParrot now?')
        $steps | Should -BeGreaterOrEqual 0
        $question | Should -BeGreaterThan $steps
        Should -Invoke Start-Process -Times 0 -Exactly
    }

    It 'starts only TeknoParrotUi.exe when the answer is Y' {
        $script:Answer = 'Y'
        Invoke-ActionScreenFixture
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq $script:FixtureExe }
    }

    It 'does not ask when the run is unattended or a preview, or when TeknoParrot says its setup is complete' {
        Invoke-ActionScreenFixture -Unattended $true
        Invoke-ActionScreenFixture -DryRun $true
        Invoke-ActionScreenFixture -State 'Complete'
        Should -Invoke Read-TpmYesNo -Times 0 -Exactly
    }
}
