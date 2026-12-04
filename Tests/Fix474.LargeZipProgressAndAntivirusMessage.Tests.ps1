#Requires -Module Pester

# Initial D Arcade Stage 6 and 7 (a tester's AutoSync): two real problems on one screen.
#  1. A ZIP bigger than 2 GB made the progress bar throw "value too large for Int32", because [Math]::Max(0, <long>) binds the
#     Int32 overload in PowerShell 7. The work went on, but the bar showed nothing. The zero must be a [long].
#  2. Windows security blocked a file while a game was being unpacked and the screen said only that the ZIP could not be unpacked.
#     It now says Windows security blocked it and gives numbered steps.
# These tests load the progress function and AutoSync result switch, not the product entry point.

BeforeAll {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$null, [ref]$null)
    $names = @('Write-TpmCompactExtractionProgress', 'Get-TpmTransactionField')
    foreach ($function in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -in $names }, $true)) {
        . ([scriptblock]::Create($function.Extent.Text))
    }
    $switch = $ast.Find({ $args[0] -is [System.Management.Automation.Language.SwitchStatementAst] -and $args[0].Condition.Extent.Text -ceq '$txResult.Outcome' -and $args[0].Default.Extent.Text.Contains('$failureNotes.Add') }, $true)
    $script:AutoSyncArchiveResult = [scriptblock]::Create($switch.Extent.Text)
    function Import-TpmProgressModule {}
    function Test-TpmProgressActive { $true }
    function Test-TpmProgressGroupOwned { $true }
    function Test-TpmProgressCancellationError { param($ErrorRecord) $false }
    function Set-TpmProgressStage { param($Stage, [long]$Current, [long]$Total, $Unit) }
    function Get-TpmPlainReason { param($Code) @{ Text = 'The ZIP could not be unpacked.' } }
    function Write-Log { param($msg) }
}

Describe 'Progress bar and antivirus message for large ZIPs' {
    It 'keeps the full byte count above 2 GB before the last file is finished' {
        Mock Set-TpmProgressStage { $script:ShownBytes = $Current }
        $script:ShownBytes = $null
        Write-TpmCompactExtractionProgress -Label 'Fixture ZIP' -Unit Bytes -Current 4479331944 -Total 4479331944
        $script:ShownBytes | Should -Be 4479331943
    }

    It 'gives the right advice for a staging failure: <ArchiveError>' -TestCases @(
        @{ ArchiveError = 'file contains a virus or potentially unwanted software'; Expected = 'was blocked by Windows security.*Protection history' }
        @{ ArchiveError = 'invalid ZIP entry'; Expected = 'could not be unpacked.*Check that the ZIP opens' }
    ) {
        param($ArchiveError, $Expected)
        Mock Write-Host {}
        $rawName = 'Fixture ZIP'
        $verifyRegisteredFolderOnly = $false
        $failed = 0
        $failedNames = [System.Collections.Generic.List[string]]::new()
        $failureNotes = [System.Collections.Generic.List[string]]::new()
        $txResult = [pscustomobject]@{ Outcome = 'FAILED_BEFORE_MUTATION'; ReasonCode = 'STAGING_FAILED'; Summary = 'Could not unpack'; TechnicalDetails = @{ Error = $ArchiveError } }
        & $script:AutoSyncArchiveResult
        $failureNotes | Should -HaveCount 1
        $failureNotes[0] | Should -Match $Expected
    }
}
