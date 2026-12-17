#Requires -Module Pester

# Screen inventory guard. A fixed Write-Host line wider than the default 80-column console (79 usable cells)
# wraps in the middle of a word. Every such line is written with Write-TpmText, which wraps at the window width.
# The only fixed wide lines left are listed below with the reason. Never add one: write the text with
# Write-TpmText instead.
BeforeAll {
    $sourcePath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Fix411 bootstrap could not parse TPM.' }
    $script:F411Wide = @($ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Write-Host' -and
        $node.CommandElements.Count -ge 2 -and
        $node.CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $node.CommandElements[1].Value.Length -gt 79
    }, $true))
    $script:F411Baseline = 1
    # Left as Write-Host on purpose: the text of each, and why.
    $script:F411Kept = @(
        # The Select-GamesInteractive command row: its "  |  " separators are a fixed layout, and Write-TpmText would collapse the spaces around them.
        '  Numbers (e.g. 1,3,5-7)  |  N = next  |  P = prev  |  B = back to menu  |  D = done'
    )
}

Describe 'Fixed-width screen lines do not grow past the default console width' {
    It 'has no more fixed Write-Host lines over 79 characters than the recorded count' {
        $lines = @($script:F411Wide | ForEach-Object { $_.Extent.StartLineNumber })
        $lines.Count | Should -BeLessOrEqual $script:F411Baseline -Because ('new wide lines start at: ' + (($lines | Select-Object -Last 10) -join ', '))
    }

    It 'leaves only the listed fixed-layout lines as wide Write-Host text' {
        $texts = @($script:F411Wide | ForEach-Object { [string]$_.CommandElements[1].Value })
        $unexpected = @($texts | Where-Object { $script:F411Kept -cnotcontains $_ })
        $unexpected | Should -BeNullOrEmpty -Because 'a new wide line must be written with Write-TpmText'
        $texts.Count | Should -Be $script:F411Kept.Count
    }
}
