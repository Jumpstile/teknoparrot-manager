#Requires -Module Pester

# The last finished workflow is kept in a small cleaned file so a support package made after a restart still shows it.
BeforeAll {
    $sourcePath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Fix409 bootstrap could not parse TPM.' }
    $functionsPath = Join-Path $TestDrive 'fix409-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
        ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionsPath
    . $functionsPath
    function Write-Log { param([Parameter(ValueFromRemainingArguments)]$Message) }
    function Read-HostSafe { param($Prompt) '' }
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    function New-F409Context {
        param([string]$Key, [string]$Title)
        New-TpmWorkflowStatusContext -WorkflowKey $Key -Title $Title -Steps @('one', 'two') -ConsoleFacts ([pscustomobject]@{ NoRender = $true })
    }
    function New-F409Snapshot {
        [pscustomobject]@{
            WorkflowId = 'wf-1'; RunId = 'run-1'; WorkflowKey = 'DgVoodoo2Setup'; Title = 'Set up dgVoodoo2'; Lifecycle = 'Aborted'; State = 'Skipped'
            Sequence = 7; Activity = 'Stopped'; NextStep = 'Run it again'
            Completed = @([pscustomobject]@{ Summary = 'Could not write C:\Users\Someone\Games\a.dll'; Outcome = 'Failed' })
        }
    }
}

Describe 'The last finished workflow survives a restart for the support package' {
    BeforeEach {
        $script:state = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($script:state)
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $script:state }
        $script:LatestTpmWorkflowResult = $null
        $script:ActiveTpmWorkflowStatus = $null
    }

    It 'keeps what happened and how it ended, with personal folders removed' {
        Save-TpmLastWorkflowRecord -Snapshot (New-F409Snapshot)
        $record = Read-TpmLastWorkflowRecord -StateDirectory $script:state
        $record.WorkflowKey | Should -Be 'DgVoodoo2Setup'
        $record.State | Should -Be 'Skipped'
        $record.RunId | Should -Be 'run-1'
        @($record.Completed)[0].Outcome | Should -Be 'Failed'
        @($record.Completed)[0].Summary | Should -Not -Match 'Someone'
        @($record.Completed)[0].Summary | Should -Match 'Could not write'
    }

    It 'treats a missing or damaged file as no record' {
        Read-TpmLastWorkflowRecord -StateDirectory $script:state | Should -BeNullOrEmpty
        Set-Content -LiteralPath (Join-Path $script:state 'TPM-LastWorkflow.json') -Value '{ not json'
        Read-TpmLastWorkflowRecord -StateDirectory $script:state | Should -BeNullOrEmpty
    }

    It 'keeps the failure the player acknowledged, in the kept result and in the saved record' {
        # Who gets hurt: a tester sends a support package after acknowledging a failure and the package has no failure id or message.
        $ctx = New-F409Context -Key 'DgVoodoo2Setup' -Title 'Set up dgVoodoo2'
        Start-TpmWorkflowStatus -Context $ctx
        Start-TpmWorkflowStep -Context $ctx -StepId 'one' -Activity 'Copying files'
        Resolve-TpmWorkflowFailure -Context $ctx -FailureId 'dgv-deployment-failed' -Message 'dgVoodoo2 could not be set up for 2 games.' -DataSafety 'Your games were not changed.' -Acknowledge
        $kept = ConvertTo-TpmWorkflowEvidenceRecord -Snapshot $script:LatestTpmWorkflowResult
        $kept.State | Should -Be 'Skipped'
        $kept.Failure.FailureId | Should -Be 'dgv-deployment-failed'
        $kept.Failure.Message | Should -Be 'dgVoodoo2 could not be set up for 2 games.'
        $saved = Read-TpmLastWorkflowRecord -StateDirectory $script:state
        $saved.Failure.FailureId | Should -Be 'dgv-deployment-failed'
        $saved.Failure.DataSafety | Should -Be 'Your games were not changed.'
        $ctx.Failure | Should -BeNullOrEmpty
    }

    It 'does not pin an acknowledged failure on a workflow that went on to another step and then stopped' {
        $ctx = New-F409Context -Key 'DgVoodoo2Setup' -Title 'Set up dgVoodoo2'
        Start-TpmWorkflowStatus -Context $ctx
        Start-TpmWorkflowStep -Context $ctx -StepId 'one' -Activity 'Copying files'
        Set-TpmWorkflowFailure -Context $ctx -FailureId 'dgv-deployment-failed' -Message 'One game failed.' -DataSafety 'Your games were not changed.'
        Acknowledge-TpmWorkflowFailure -Context $ctx -FailureId 'dgv-deployment-failed'
        Complete-TpmWorkflowStep -Context $ctx -Outcome Skipped -Summary 'Skipped'
        Start-TpmWorkflowStep -Context $ctx -StepId 'two' -Activity 'Next step'
        Stop-TpmWorkflowStatus -Context $ctx -Reason 'Stopped by the player'
        Close-TpmWorkflowStatus -Context $ctx
        $script:LatestTpmWorkflowResult.Lifecycle | Should -Be 'Aborted'
        $script:LatestTpmWorkflowResult.Failure | Should -BeNullOrEmpty
        (Read-TpmLastWorkflowRecord -StateDirectory $script:state).Failure | Should -BeNullOrEmpty
    }

    It 'keeps the product workflow when a support package workflow finishes after it' {
        # Who gets hurt: a tester makes a second support package and it shows the first support run instead of the workflow being diagnosed.
        $product = New-F409Context -Key 'DgVoodoo2Setup' -Title 'Set up dgVoodoo2'
        Start-TpmWorkflowStatus -Context $product
        Start-TpmWorkflowStep -Context $product -StepId 'one' -Activity 'Copying files'
        Complete-TpmWorkflowStep -Context $product -Summary 'Files copied'
        Complete-TpmWorkflowStatus -Context $product -Summary 'Set up'
        Close-TpmWorkflowStatus -Context $product
        $support = New-F409Context -Key 'SupportPackage' -Title 'Create support package'
        Start-TpmWorkflowStatus -Context $support
        Start-TpmWorkflowStep -Context $support -StepId 'one' -Activity 'Collecting'
        Complete-TpmWorkflowStep -Context $support -Summary 'Collected'
        Complete-TpmWorkflowStatus -Context $support -Summary 'Support package created'
        Close-TpmWorkflowStatus -Context $support
        $script:LatestTpmWorkflowResult.WorkflowKey | Should -Be 'DgVoodoo2Setup'
        (Read-TpmLastWorkflowRecord -StateDirectory $script:state).WorkflowKey | Should -Be 'DgVoodoo2Setup'
    }
}
