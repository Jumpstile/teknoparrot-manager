#Requires -Module Pester

# Issue #403: text the player sees in a Details block must also be in the log, with the same redaction the support package uses.
# The functions are taken from the production script and run for real. Screen output is stubbed; Write-Log is captured.
# What this does NOT prove: that every caught error printed with Write-TpmText reaches the log (those prints are not covered here).

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95PRU bootstrap could not parse the production script.' }
    $wanted = @('Get-TpmTransactionField', 'Redact-TpmSupportText', 'Show-TpmDetailBlocks')
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $args[0].Name }, $true))
    if ($functions.Count -ne $wanted.Count) { throw 'RC95PRU could not find the functions under test.' }
    $functionFile = Join-Path $TestDrive 'rc95-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    . $functionFile
    # Screen output is not under test: swallow it. Write-Log is the log the support package reads.
    function Write-Host { param([Parameter(ValueFromRemainingArguments)]$Rest) }
    function Write-TpmText { param($Text, $Color, $Indent, $HangingIndent, [switch]$BreakLongWords) }
    function Write-TpmLabelValue { param($Prefix, $Text, $Indent, $Color) }
    function Write-Log { param([string]$msg) [void]$script:Rc95Log.Add($msg) }
}

Describe 'Details text shown to the player is also logged (RC95PRU, #403)' {
    BeforeEach {
        $script:Rc95Log = New-Object System.Collections.Generic.List[string]
    }

    It 'writes a Details line that was shown into the log' {
        $block = [pscustomobject]@{ Heading = 'Could not copy'; Lines = @('Reason: the disk is full') }
        Show-TpmDetailBlocks -Blocks @($block)
        ($script:Rc95Log -join "`n") | Should -Match 'Details shown \[Could not copy\]: Reason: the disk is full'
    }

    It 'logs only the non-blank Details line (blank line is not shown, so not logged)' {
        $block = [pscustomobject]@{ Heading = 'Mixed'; Lines = @('   ', 'Reason: the file is locked') }
        Show-TpmDetailBlocks -Blocks @($block)
        $script:Rc95Log.Count | Should -Be 1
        $script:Rc95Log[0] | Should -Match 'Details shown \[Mixed\]: Reason: the file is locked$'
    }

    It 'redacts a password-like string before it reaches the log' {
        $block = [pscustomobject]@{ Heading = 'Login'; Lines = @('password=hunter2secret') }
        Show-TpmDetailBlocks -Blocks @($block)
        $text = $script:Rc95Log -join "`n"
        $text | Should -Not -Match 'hunter2secret'
        $text | Should -Match 'password=<redacted>'
    }
}
