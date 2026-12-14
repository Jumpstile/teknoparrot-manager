#Requires -Module Pester

# A game that runs on its own outside TeknoParrot (the guide's Standalone loader, for example Escape from Monster Manor) has no TeknoParrot profile, so its folder
# is never registered. TPM learns which games those are only from the saved guide copy. With no saved copy the folder lands on the "not matched" list, and that
# list now says a folder may be such a game and that it is started from its own folder. What the player sees: the text in the action-required report.

BeforeAll {
    $scriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$null, [ref]$null)
    $functionFile = Join-Path $TestDrive 'standalone-text-functions.ps1'
    (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding UTF8
    . $functionFile
    function Get-TpmGameTitle { param([string]$Code, [string]$TpRoot = '') return $Code }
    function Get-TpmSessionRunId { return 'standalone-text-run' }
}

Describe 'The not-matched list names games that run on their own' {
    It 'tells the player a not-matched folder may be a game that runs outside TeknoParrot, and to start it from its own folder, with no saved guide copy' {
        # Mutation: take the sentence out -> the player is only told to update TeknoParrot, which cannot help a game that is not in TeknoParrot at all.
        $text = New-TpmActionRequiredReportText -Result ([pscustomobject]@{ Unmatched = @('Escape from Monster Manor (Standalone)(0.82)') })
        $text | Should -Match 'GAME FOLDERS NOT MATCHED TO A TEKNOPARROT PROFILE'
        $text | Should -Match 'games that run on their own outside TeknoParrot \(start those from their own folder\)'
        $text | Should -Match 'Escape from Monster Manor \(Standalone\)\(0\.82\)'
    }
}
