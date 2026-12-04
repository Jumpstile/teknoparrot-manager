#Requires -Modules Pester
# #251: closing the browse window at the game ZIP folder question must ask again, not drop to the menu.
# #412: a support-package item that cannot be collected must say why (log and Details view).

BeforeAll {
    $path = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $script:text = [IO.File]::ReadAllText($path)
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
    $zipQuestion = $ast.Find({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Clauses[0].Item1.Extent.Text -like '$mode -eq "AutoSync" -and (-not $zipSource *' -and $args[0].Extent.Text.Contains('$zipPathsJustCaptured =') }, $true)
    $script:ZipQuestion = [scriptblock]::Create($zipQuestion.Extent.Text)
    $names = @('Get-TpmSupportPluginInventory', 'Add-TpmSupportRecord', 'Redact-TpmSupportText', 'Write-TpmSupportPackageResult', 'Get-TpmTransactionField', 'Write-TpmOutcome')
    foreach ($function in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -in $names }, $true)) {
        . ([scriptblock]::Create($function.Extent.Text))
    }
    function Read-PathWithBrowse { param($Prompt) }
    function Read-HostSafe { param($Prompt) }
    function Write-TpmText { param($Text, $Color, $Indent, $HangingIndent, [switch]$BlankBefore, [switch]$BreakLongWords) }
    function Write-Log { param($msg) }
    function Write-TpmDetailBlocksLog { param($Blocks, $Prefix) }
    function Show-TpmDetailBlocks { param($Blocks, $Note) }
    function Test-TpmInteractiveInput { param([switch]$Unattended) -not $Unattended }
    function Test-TpmNoReparsePath { $true }
    function Get-TpmDirectoryEntriesWithDiscoveryProgress { throw 'fixture directory could not be read' }
}

Describe 'Game ZIP folder question asks again (#251)' {
    It 'asks again after a closed browse window or a missing folder (<Mode>)' -TestCases @(
        @{ Mode = 'interactive'; UnattendedRun = $false; AnswerCount = 3 }
        @{ Mode = 'unattended'; UnattendedRun = $true; AnswerCount = 1 }
    ) {
        param($Mode, $UnattendedRun, $AnswerCount)
        $script:BrowseAnswers = [System.Collections.Queue]::new()
        foreach ($answer in @('', (Join-Path $TestDrive 'missing'), $TestDrive)) { $script:BrowseAnswers.Enqueue($answer) }
        Mock Read-PathWithBrowse { $script:BrowseAnswers.Dequeue() }
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmText {}
        $mode = 'AutoSync'
        $Unattended = $UnattendedRun
        $zipSource = ''
        $zipPathsJustCaptured = $false

        foreach ($once in 1) { . $script:ZipQuestion }

        Should -Invoke Read-PathWithBrowse -Times $AnswerCount -Exactly
        Should -Invoke Write-TpmText -Times 1 -Exactly -ParameterFilter { $Text -like 'No folder was chosen.*type B to browse again*' }
        $zipPathsJustCaptured | Should -Be (-not $UnattendedRun)
        if (-not $UnattendedRun) {
            $zipSource | Should -BeExactly $TestDrive
            Should -Invoke Write-TpmText -Times 1 -Exactly -ParameterFilter { $Text -like 'That folder was not found.*' }
        }
    }
}

Describe 'Support package says why an item could not be collected (#412)' {
    It 'logs the real error when a plugin inventory fails' {
        Mock Write-Log {}
        $records = [System.Collections.Generic.List[object]]::new()
        Get-TpmSupportPluginInventory -GameRoot $TestDrive -GameCode Fixture -Records $records -StageDirectory $TestDrive
        $records.Status | Should -BeExactly 'CollectionFailed'
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $msg -ceq 'Support plugin inventory for Fixture failed: fixture directory could not be read' }
    }

    It 'keeps going when one entry in a game folder cannot be read, instead of dropping the whole plugin inventory' {
        # Who gets hurt: a user whose game folder has one unreadable entry. Their support package lost the whole plugin list for that game.
        # Mutation: put -EnumerationErrorAction Stop back on the plugin data-directory discovery.
        $m = [regex]::Match($script:text, "-ProgressLabel 'Support plugin data-directory discovery'[^\r\n]*")
        $m.Success | Should -BeTrue
        $m.Value | Should -Match '-EnumerationErrorAction SilentlyContinue'
        $m.Value | Should -Not -Match '-EnumerationErrorAction Stop'
    }
    It 'shows a Why line under each item that could not be collected' {
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Read-HostSafe { 'D' }
        Mock Show-TpmDetailBlocks { $script:ShownDetails = @($Blocks | ForEach-Object { $_.Lines }) }
        $script:ShownDetails = @()
        $record = [pscustomobject]@{ Source = 'Fixture inventory'; Status = 'CollectionFailed'; Detail = 'Plugin directories could not be inspected safely.' }
        Write-TpmSupportPackageResult -Result ([pscustomobject]@{ Succeeded = $true; Partial = $true; PackagePath = 'fixture.zip'; Errors = @(); Records = @($record) })
        $script:ShownDetails | Should -Contain 'Could not collect: Fixture inventory'
        $script:ShownDetails | Should -Contain '  Why: Plugin directories could not be inspected safely.'
    }
}
