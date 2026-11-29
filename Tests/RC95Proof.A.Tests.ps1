#Requires -Module Pester

# RC9.5 proof tests for three issues that no existing test drove end to end:
#  - #276: the validation report text names the version, the result and the check results (synthetic report, no files).
#  - #417: B on an optional-setup question walks back one step, and the questions are asked again in order.
#  - #399: answering Yes to the first-run ReShade offer runs the ReShade step, it does not end in "not found yet".
# The optional-setup questions are top-level script code, so the loop is taken out of TeknoParrot-Manager.ps1 by its
# comment marker and run with every prompt and setup step replaced by a mock or a stub. Synthetic data under $TestDrive only.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95 proof bootstrap could not parse the production script.' }
    $wanted = @('Format-TpmValidationReportText')
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $args[0].Name }, $true))
    if ($functions.Count -ne $wanted.Count) { throw 'RC95 proof could not find Format-TpmValidationReportText.' }
    $functionFile = Join-Path $TestDrive 'rc95-format-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding UTF8
    . $functionFile

    $script:optionalSource = [System.IO.File]::ReadAllText($scriptPath)
    $loopMarker = '} while ($optionalGoBack)'
    $blockStart = $script:optionalSource.IndexOf('# The three optional questions (ReShade, dgVoodoo2, graphics card fixes)')
    $blockEnd = $script:optionalSource.IndexOf($loopMarker)
    if ($blockStart -lt 0 -or $blockEnd -lt $blockStart) { throw 'RC95 proof could not find the optional setup loop.' }
    $script:optionalBlock = $script:optionalSource.Substring($blockStart, $blockEnd + $loopMarker.Length - $blockStart)

    # Stubs for everything the loop calls that these tests do not need to run. Each test mocks what it checks.
    function Read-TpmOptionalStepChoice { param($Step, $Default, [switch]$AllowBack) }
    function Request-TpmReShadeSourceDll { }
    function Invoke-TpmProgressGroup { param($Title, $Action) }
    function Write-Log { param($msg) }
    $blockTokens = $null
    $blockErrors = $null
    $blockAst = [System.Management.Automation.Language.Parser]::ParseInput($script:optionalBlock, [ref]$blockTokens, [ref]$blockErrors)
    if ($blockErrors.Count -gt 0) { throw 'RC95 proof could not parse the optional setup loop.' }
    $callNames = @($blockAst.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique)
    foreach ($name in $callNames) {
        if (-not (Get-Command -Name $name -ErrorAction SilentlyContinue)) {
            Set-Item -LiteralPath ('function:' + $name) -Value ([scriptblock]::Create(''))
        }
    }

    $script:optionalAnswers = New-Object System.Collections.Generic.Queue[string]
    $script:optionalAsked = New-Object System.Collections.Generic.List[string]
    $script:optionalScreen = New-Object System.Collections.Generic.List[string]

    function Invoke-RC95OptionalBlock {
        $onboardingSummaries = New-Object System.Collections.Generic.List[object]
        $onboardingFollowUp = New-Object System.Collections.Generic.List[string]
        $dryRunActive = $false
        $Unattended = $false
        $crosshairBlocksLaterSetup = $false
        . ([scriptblock]::Create($script:optionalBlock))
    }

    function New-RC95ValidationReport {
        param([string]$Result = 'Pass', [int]$ExitCode = 0, [string[]]$Failures = @())
        return [pscustomobject]@{
            Result = $Result
            ExitCode = $ExitCode
            Manager = [pscustomobject]@{ Display = 'v1.0 RC9.5'; ScriptSha256 = '0123ABCD' }
            Environment = [pscustomobject]@{ PowerShell = '5.1'; Edition = 'Desktop'; Os = 'Windows'; Administrator = $false }
            TeknoParrot = [pscustomobject]@{ Root = 'D:\TeknoParrot'; RootSource = 'test'; RootProblem = ''; WizardState = 'Done'; GameTemplates = 'ok' }
            Settings = [pscustomobject]@{ Path = 'settings.json'; State = 'None'; SavedPostgresPassword = $false }
            Library = [pscustomobject]@{ Registered = 2; Unreadable = 0; NoGameFile = 0; PostgresGames = 0; PostgresNotSetUp = 0 }
            RawInput = [pscustomobject]@{
                RawInput = [pscustomobject]@{ Supported = 1; Unsupported = 0; Unknown = 0 }
                RawInputTrackball = [pscustomobject]@{ Supported = 0; Unsupported = 0; Unknown = 0 }
            }
            ControlsReadiness = [pscustomobject]@{ Checked = 1; Verified = 0; NotVerified = 1; Missing = 0; Unsupported = 0; Unknown = 0; PlayedByYou = 0 }
            Package = [pscustomobject]@{ ShippedFilesChecked = 5; ShippedFilesMissing = @(); Crosshairs = 0 }
            CompatibilityWarnings = [pscustomobject]@{ PathTooLong = 0; DllMismatch = 0; GpuIncompatible = 0; BiosMissing = 0; ComponentMissing = 0 }
            Failures = @($Failures)
            ActionRequired = @()
            FilesWritten = @()
        }
    }
}

Describe 'RC95 proof: validation report text (issue 276)' {
    It 'names the version, the result and the check results, and says it wrote nothing' {
        $lines = @(Format-TpmValidationReportText -Report (New-RC95ValidationReport))
        $lines | Should -Contain 'Result: PASS (exit code 0)'
        $lines | Should -Contain 'Version: v1.0 RC9.5   Script SHA-256: 0123ABCD'
        ($lines -join "`n") | Should -Match 'Registered games: 2; unreadable: 0'
        ($lines -join "`n") | Should -Match 'verified: 0; not verified: 1'
        $lines | Should -Contain 'Files written by this report: none'
    }

    It 'a failed check is named in the text with the failure exit code' {
        $lines = @(Format-TpmValidationReportText -Report (New-RC95ValidationReport -Result 'Fail' -ExitCode 4 -Failures @('TeknoParrot folder missing')))
        $lines | Should -Contain 'Result: FAILED (exit code 4)'
        $lines | Should -Contain 'FAILED: TeknoParrot folder missing'
    }
}

Describe 'RC95 proof: optional setup Back and the first-run ReShade offer (issues 417 and 399)' {
    BeforeEach {
        $script:optionalAnswers.Clear()
        $script:optionalAsked.Clear()
        $script:optionalScreen.Clear()
        Mock Write-Log {}
        Mock Write-Host { [void]$script:optionalScreen.Add([string]$Object) }
        Mock Read-TpmOptionalStepChoice { [void]$script:optionalAsked.Add([string]$Step); return $script:optionalAnswers.Dequeue() }
        Mock Invoke-TpmProgressGroup { $null }
        Mock Request-TpmReShadeSourceDll { [pscustomobject]@{ State = 'Cancelled'; Path = $null } }
    }

    It '417: B at dgVoodoo2 asks ReShade again, and B at graphics card fixes asks dgVoodoo2 again, in order' {
        foreach ($answer in @('N', 'B', 'N', 'N', 'B', 'N', 'N')) { $script:optionalAnswers.Enqueue($answer) }

        Invoke-RC95OptionalBlock

        ($script:optionalAsked -join ' > ') | Should -BeExactly 'ReShade > DgVoodoo2 > ReShade > DgVoodoo2 > GpuFix > DgVoodoo2 > GpuFix'
        $script:optionalAnswers.Count | Should -Be 0
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $msg -like '*went back from the dgVoodoo2 question to the ReShade question*' }
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $msg -like '*went back from the graphics card fixes question to the dgVoodoo2 question*' }
    }

    It '399: Yes with no ReShade file and the download or folder step cancelled changes nothing and does not say the DLL is missing' {
        foreach ($answer in @('Y', 'N', 'N')) { $script:optionalAnswers.Enqueue($answer) }

        Invoke-RC95OptionalBlock

        Should -Invoke Request-TpmReShadeSourceDll -Times 1 -Exactly
        Should -Invoke Invoke-TpmProgressGroup -Times 0 -Exactly
        ($script:optionalScreen -join "`n") | Should -Match 'ReShade was not set up\. Nothing was changed\.'
        ($script:optionalScreen -join "`n") | Should -Not -Match 'not found yet'
        ($script:optionalAsked -join ' > ') | Should -BeExactly 'ReShade > DgVoodoo2 > GpuFix'
    }

    It '399: Yes with no ReShade file and a folder the user picks runs the ReShade setup step' {
        Mock Request-TpmReShadeSourceDll { [pscustomobject]@{ State = 'Acquired'; Path = (Join-Path $TestDrive 'picked\ReShade64.dll') } }
        foreach ($answer in @('Y', 'N', 'N')) { $script:optionalAnswers.Enqueue($answer) }

        Invoke-RC95OptionalBlock

        Should -Invoke Request-TpmReShadeSourceDll -Times 1 -Exactly
        Should -Invoke Invoke-TpmProgressGroup -Times 1 -Exactly -ParameterFilter { $Title -eq 'ReShade setup' }
        ($script:optionalScreen -join "`n") | Should -Not -Match 'not found yet'
    }
}
