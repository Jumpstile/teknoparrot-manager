#Requires -Module Pester

# Sweep fix 20 (Duet fresh-pass bugs B1, B2 and B19): start-up, the first-run TeknoParrot folder question, and the PostgreSQL quit.
#   B1   Declining "Tidy up now?" and then running Force feedback setup must not stop every later start.
#   B2   A folder pasted with quotes (Windows "Copy as path") must be accepted at the first-run TeknoParrot folder question.
#   B19  After the PostgreSQL administrator window finished the setup, TeknoParrot Manager shows a result and goes back to the main menu.
# These tests run the real product functions and the real product statements with tiny made-up folders under $TestDrive; nothing touches
# TeknoParrot, LaunchBox, the registry, services or the network. Each It names the product change that makes it fail.
# What this CANNOT prove: a real Windows permission box, a real administrator window, or how a real console paints the screens.

BeforeAll {
    $script:sf20ScriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $script:sf20Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:sf20ScriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SWEEPFIX20 bootstrap could not parse the production script.' }
    $script:sf20Functions = @($script:sf20Ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] })
    $functionFile = Join-Path $TestDrive 'sf20-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($script:sf20Functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    # The workflow status functions alone, for the separate PowerShell processes that run the menu statements.
    $statusNames = @('New-TpmWorkflowStatusContext', 'Get-TpmWorkflowStatusSnapshot', 'Publish-TpmWorkflowStatusEvent', 'Apply-TpmWorkflowStatusEvent',
        'Start-TpmWorkflowStatus', 'Start-TpmWorkflowStep', 'Set-TpmWorkflowWaiting', 'Resume-TpmWorkflowStatus', 'Complete-TpmWorkflowStep',
        'Complete-TpmWorkflowStatus', 'Stop-TpmWorkflowStatus', 'Close-TpmWorkflowStatus', 'Get-TpmSessionRunId')
    $statusDefinitions = @($script:sf20Functions | Where-Object { $statusNames -contains $_.Name })
    if ($statusDefinitions.Count -ne $statusNames.Count) { throw 'SWEEPFIX20 bootstrap did not find every workflow status function.' }
    $script:sf20StatusFile = Join-Path $TestDrive 'sf20-status-functions.ps1'
    [System.IO.File]::WriteAllText($script:sf20StatusFile, (@($statusDefinitions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))

    function Write-Log { param([string]$msg) }
    function Write-TpmCompactExtractionProgress { param($Phase, $Label, $Current, $Total, $StartedAt, [switch]$Complete) }

    # A script folder (where an older TeknoParrot Manager kept its files) and a TeknoParrot folder with the managed layout.
    function New-Sf20MigrationFixture {
        $root = Join-Path $TestDrive ('sf20-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $program = Join-Path $root 'program'
        $teknoParrot = Join-Path $root 'TeknoParrot'
        [void][System.IO.Directory]::CreateDirectory($program)
        [void][System.IO.Directory]::CreateDirectory($teknoParrot)
        $layout = Initialize-TpmOwnedLayout -Layout (Get-TpmOwnedLayout -TeknoParrotRoot $teknoParrot)
        return [pscustomobject]@{ Program = $program; Layout = $layout }
    }

    # The one product "if" statement that has this condition, outside or inside a function.
    function Get-Sf20IfText {
        param([Parameter(Mandatory)][string]$Condition, [switch]$InsideFunction)
        $found = @($script:sf20Ast.FindAll({
            param($node)
            if ($node -isnot [System.Management.Automation.Language.IfStatementAst]) { return $false }
            if (-not $node.Clauses[0].Item1.Extent.Text.StartsWith($Condition, [System.StringComparison]::Ordinal)) { return $false }
            $parent = $node.Parent
            $inFunction = $false
            while ($parent) {
                if ($parent -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $inFunction = $true; break }
                $parent = $parent.Parent
            }
            return ($inFunction -eq [bool]$InsideFunction)
        }, $true))
        if ($found.Count -ne 1) { throw ('Expected exactly one product statement "if ({0}", found {1}.' -f $Condition, $found.Count) }
        return $found[0].Extent.Text
    }

    # Runs script text in a separate PowerShell process: the menu statements use exit and continue, which must never run inside the test run.
    function Invoke-Sf20Child {
        param([Parameter(Mandatory)][string]$Text)
        $path = Join-Path $TestDrive ('sf20-child-' + [guid]::NewGuid().ToString('N') + '.ps1')
        [System.IO.File]::WriteAllText($path, $Text, (New-Object System.Text.UTF8Encoding $false))
        $hostExe = (Get-Process -Id $PID).Path
        # Windows PowerShell 5.1 turns a native command's error text into a thrown error under 'Stop'; here it is just more output to read.
        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $lines = @(& $hostExe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $path 2>&1 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' })
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $previousPreference
        }
        return [pscustomobject]@{ ExitCode = $exitCode; Lines = $lines; Text = ($lines -join ' | ') }
    }

    # The PostgreSQL menu statements around the administrator window, run with the real workflow status functions in the order the
    # product calls them. Only the console drawing and the Enter prompt are stand-ins. Pass 1 runs the statements; pass 2 is "back at the menu".
    function Invoke-Sf20PostgresMenu {
        param([Parameter(Mandatory)][ValidateSet('Install', 'Rebuild', 'Stopped')][string]$Case)
        $installIf = Get-Sf20IfText -Condition '$elevated'
        $rebuildIf = Get-Sf20IfText -Condition '$choiceResult.Outcome -eq ''Elevated'''
        $afterLoopIf = Get-Sf20IfText -Condition '$returnToMainMenu'
        $lines = New-Object System.Collections.Generic.List[string]
        [void]$lines.Add(('. ''{0}''' -f $script:sf20StatusFile.Replace("'", "''")))
        [void]$lines.Add('function Write-Log { param([string]$msg) }')
        [void]$lines.Add('function Render-TpmWorkflowStatus { param($Context) }')
        [void]$lines.Add('function Clear-TpmWorkflowFooter { param($Context) }')
        [void]$lines.Add('function Save-TpmLastWorkflowRecord { param($Snapshot) }')
        [void]$lines.Add('function Read-HostSafe { param($Prompt, $Default) [Console]::Out.WriteLine(''PROMPT: '' + $Prompt.Trim()); return '''' }')
        [void]$lines.Add('$script:ActiveTpmWorkflowStatus = $null; $script:TpmWorkflowRendering = $false; $script:LatestTpmWorkflowResult = $null')
        [void]$lines.Add('$isPostgresRecoveryResume = $false')
        [void]$lines.Add('$postgresStatus = New-TpmWorkflowStatusContext -WorkflowKey ''PostgresSetup'' -Title ''PostgreSQL setup'' -Steps @(@{ Id = ''scan''; Label = ''Check''}, @{ Id = ''database''; Label = ''Back up''}, @{ Id = ''save''; Label = ''Save''}, @{ Id = ''profiles''; Label = ''Finish''})')
        [void]$lines.Add('[void](Start-TpmWorkflowStatus -Context $postgresStatus)')
        [void]$lines.Add('[void](Start-TpmWorkflowStep -Context $postgresStatus -StepId ''scan'' -Activity ''Checking registered games'')')
        [void]$lines.Add('[void](Complete-TpmWorkflowStep -Context $postgresStatus -Outcome Succeeded -Summary ''Game requirements checked'' -NextStep ''Back up existing databases'')')
        if ($Case -eq 'Install') {
            [void]$lines.Add('[void](Set-TpmWorkflowWaiting -Context $postgresStatus -Message ''Windows needs permission to install PostgreSQL.'' -UserAction ''Approve the Windows permission box'')')
            [void]$lines.Add('$elevated = $true')
            $body = $installIf
        } else {
            [void]$lines.Add('[void](Start-TpmWorkflowStep -Context $postgresStatus -StepId ''database'' -Activity ''Backing up existing databases'')')
            [void]$lines.Add('[void](Set-TpmWorkflowWaiting -Context $postgresStatus -Message ''PostgreSQL needs attention'' -UserAction ''Choose a PostgreSQL recovery option'')')
            [void]$lines.Add('[void](Resume-TpmWorkflowStatus -Context $postgresStatus)')
            [void]$lines.Add('$returnToMainMenu = $false; $postgresHandoffReported = $false; $postgresElevatedFinished = $false')
            if ($Case -eq 'Rebuild') {
                [void]$lines.Add('$choiceResult = [pscustomobject]@{ Outcome = ''Elevated'' }')
                $body = "while (`$true) {`r`n$rebuildIf`r`n[Console]::Out.WriteLine('FELL THROUGH the backup failure menu'); break`r`n}`r`n$afterLoopIf"
            } else {
                $body = "`$returnToMainMenu = `$true; `$postgresHandoffReported = `$true`r`n$afterLoopIf"
            }
        }
        [void]$lines.Add('$turn = 0')
        [void]$lines.Add('while ($true) {')
        [void]$lines.Add('    $turn++')
        [void]$lines.Add('    if ($turn -gt 1) { [Console]::Out.WriteLine(''BACK AT THE MAIN MENU''); break }')
        [void]$lines.Add($body)
        [void]$lines.Add('    [Console]::Out.WriteLine(''FELL THROUGH to the next step of the same menu pass'')')
        [void]$lines.Add('}')
        [void]$lines.Add('[Console]::Out.WriteLine(''WORKFLOW ENDED AS: '' + $script:LatestTpmWorkflowResult.State)')
        return (Invoke-Sf20Child -Text ($lines -join "`r`n"))
    }
}

Describe 'B1: a declined tidy-up does not stop every later start' {
    BeforeEach {
        Mock Write-Host {}
        Mock Write-TpmText {}
    }

    It 'starts normally after Force feedback setup made its own plugin folder, and leaves both folders as they are' {
        # Mutation: take the "FFBPlugin ... kept in place" check out of Invoke-TpmOwnedMigration -> every start ends at "Startup stopped because owned-state migration needs review".
        $fixture = New-Sf20MigrationFixture
        $older = Join-Path $fixture.Program 'FFBPlugin'
        [void][System.IO.Directory]::CreateDirectory($older)
        [System.IO.File]::WriteAllText((Join-Path $older 'TPM-FFB-Plugin-Release.zip'), 'older download')
        Mock Read-TpmYesNo { 'N' }
        $declined = Invoke-TpmOwnedMigration -ScriptRoot $fixture.Program -Layout $fixture.Layout
        $declined.ReasonCode | Should -BeExactly 'DECLINED'
        # Force feedback setup always works in <Cache>\FFBPlugin and creates it there.
        $managed = Join-Path $fixture.Layout.Cache 'FFBPlugin'
        Write-FFBPluginOwnership -CacheDir $managed -Entries @()
        $ownershipPath = Get-FFBPluginOwnershipPath -CacheDir $managed
        $ownershipBefore = (Get-FileHash -LiteralPath $ownershipPath).Hash
        foreach ($unattended in @($false, $true)) {
            $start = Invoke-TpmOwnedMigration -ScriptRoot $fixture.Program -Layout $fixture.Layout -Unattended:$unattended
            Test-TpmOwnedMigrationStartupAllowed -MigrationResult $start | Should -BeTrue -Because ('unattended = {0}: {1} {2}' -f $unattended, $start.Outcome, $start.ReasonCode)
        }
        [System.IO.File]::ReadAllText((Join-Path $older 'TPM-FFB-Plugin-Release.zip')) | Should -BeExactly 'older download'
        (Get-FileHash -LiteralPath $ownershipPath).Hash | Should -BeExactly $ownershipBefore
    }

    It 'still tidies up the other old files when the older plugin folder is kept' {
        # Mutation: make the kept plugin folder end the whole migration (return instead of continue) -> the controls list below is never moved.
        $fixture = New-Sf20MigrationFixture
        $older = Join-Path $fixture.Program 'FFBPlugin'
        [void][System.IO.Directory]::CreateDirectory($older)
        [System.IO.File]::WriteAllText((Join-Path $older 'TPM-FFB-Plugin-Release.zip'), 'older download')
        [System.IO.File]::WriteAllText((Join-Path $fixture.Program 'TeknoParrot-Manager-controls.txt'), 'older controls list')
        Write-FFBPluginOwnership -CacheDir (Join-Path $fixture.Layout.Cache 'FFBPlugin') -Entries @()
        Mock Read-TpmYesNo { 'Y' }
        $result = Invoke-TpmOwnedMigration -ScriptRoot $fixture.Program -Layout $fixture.Layout
        $result.Outcome | Should -BeExactly 'SUCCEEDED' -Because ('{0} {1}' -f $result.ReasonCode, $result.Summary)
        Test-Path -LiteralPath (Join-Path $fixture.Program 'TeknoParrot-Manager-controls.txt') | Should -BeFalse
        [System.IO.File]::ReadAllText((Join-Path $fixture.Layout.Reports 'TeknoParrot-Manager-controls.txt')) | Should -BeExactly 'older controls list'
        [System.IO.File]::ReadAllText((Join-Path $older 'TPM-FFB-Plugin-Release.zip')) | Should -BeExactly 'older download'
    }
}

Describe 'B2: a folder pasted with quotes is accepted at the first-run TeknoParrot folder question' {
    It 'takes "D:\Tekno Parrot" the way it comes from Copy as path, with the quotes' {
        # Mutation: remove .Trim('"') from the answer in Read-TpmTeknoParrotRoot -> "That folder does not exist" for a folder that exists.
        $folder = Join-Path $TestDrive 'Tekno Parrot'
        [void][System.IO.Directory]::CreateDirectory($folder)
        [System.IO.File]::WriteAllText((Join-Path $folder 'TeknoParrotUi.exe'), 'x')
        $script:sf20Answers = New-Object System.Collections.Queue
        $script:sf20Answers.Enqueue('"' + $folder + '"')
        $script:sf20Answers.Enqueue('Q')
        $script:sf20Screen = New-Object System.Collections.Generic.List[string]
        Mock Read-HostSafe { $script:sf20Answers.Dequeue() }
        Mock Write-Host { [void]$script:sf20Screen.Add([string]$Object) }
        Mock Exit-TpmProcess { throw 'The question asked to quit instead of accepting the folder.' }
        $answer = Read-TpmTeknoParrotRoot
        $answer | Should -BeExactly $folder
        ($script:sf20Screen -join ' ') | Should -Not -Match 'does not exist'
    }
}

Describe 'B19: after the PostgreSQL administrator window finished, TeknoParrot Manager shows a result and goes back to the main menu' {
    It 'says the setup finished when the administrator window reported a finished setup' {
        # Mutation: take the Write-Host line out of the "finished" branch of Start-PostgresRecoveryAsAdministrator -> the original window shows nothing at all.
        $ifText = Get-Sf20IfText -Condition '$childExit -eq 0 -and [bool]$childRun.Succeeded' -InsideFunction
        $script:sf20Screen = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf20Screen.Add([string]$Object) }
        Mock Remove-PostgresRecoveryHandoffResult { $true }
        Mock Remove-PostgresRecoveryState { $true }
        $statePath = Join-Path $TestDrive '.tpm-postgres-recovery-00000000000000000000000000000000.json'
        $childExit = 0
        $childRun = [pscustomobject]@{ Succeeded = $true }
        $handoff = [pscustomobject]@{ Valid = $true; Result = [pscustomobject]@{ Outcome = 'Completed' } }
        $returned = & ([scriptblock]::Create($ifText))
        $returned | Should -BeTrue
        ($script:sf20Screen -join ' ') | Should -Match 'PostgreSQL setup finished in the administrator window\.'
    }

    It 'goes back to the main menu after an administrator install that worked' {
        # Mutation: put "exit 0" back in place of the prompt and continue in the install branch, or complete the install step while no step is active
        # (the status then refuses with "Workflow can only complete its active step" and TeknoParrot Manager stops).
        $run = Invoke-Sf20PostgresMenu -Case Install
        $run.Text | Should -Match 'PROMPT: Press Enter to return to menu'
        $run.Text | Should -Match 'BACK AT THE MAIN MENU'
        $run.Text | Should -Not -Match 'FELL THROUGH'
        $run.Text | Should -Match 'WORKFLOW ENDED AS: Finished'
        $run.ExitCode | Should -Be 0 -Because $run.Text
    }

    It 'goes back to the main menu after an administrator rebuild that worked, and says the workflow finished' {
        # Mutation: put "exit 0" back for the 'Elevated' outcome in the backup failure menu, or let that outcome end as stopped.
        $run = Invoke-Sf20PostgresMenu -Case Rebuild
        $run.Text | Should -Match 'PROMPT: Press Enter to return to menu'
        $run.Text | Should -Match 'BACK AT THE MAIN MENU'
        $run.Text | Should -Not -Match 'FELL THROUGH'
        $run.Text | Should -Match 'WORKFLOW ENDED AS: Finished'
        $run.ExitCode | Should -Be 0 -Because $run.Text
    }

    It 'still ends as stopped when the administrator window reported a stop' {
        # Mutation: let the new finished branch catch the stopped case too -> a stopped repair is shown as finished.
        $run = Invoke-Sf20PostgresMenu -Case Stopped
        $run.Text | Should -Match 'BACK AT THE MAIN MENU'
        $run.Text | Should -Match 'WORKFLOW ENDED AS: Skipped'
        $run.ExitCode | Should -Be 0 -Because $run.Text
    }
}
