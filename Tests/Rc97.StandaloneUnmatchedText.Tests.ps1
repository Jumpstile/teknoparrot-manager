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
    BeforeEach { Mock Get-TpmEggmanGameDataCachePath { Join-Path $TestDrive 'no-such-guide.json' } }

    It 'puts a folder with the guide''s (Standalone) tag in the run-on-their-own group, not in the update-TeknoParrot group, with no saved guide copy' {
        # Mutation: classify only from the saved guide -> EFMM lands under "update TeknoParrot", which cannot help a game that is not in TeknoParrot.
        $text = New-TpmActionRequiredReportText -Result ([pscustomobject]@{ Unmatched = @('Escape from Monster Manor (Standalone)(0.82)') })
        $text | Should -Match 'GAMES THAT RUN ON THEIR OWN, OUTSIDE TEKNOPARROT'
        $text | Should -Match 'Start each one from its own folder'
        $text | Should -Match 'Escape from Monster Manor \(Standalone\)\(0\.82\)'
        $text | Should -Not -Match 'GAME FOLDERS NOT MATCHED TO A TEKNOPARROT PROFILE'
    }

    It 'keeps an untagged folder in the usual not-matched group, with the generic hint that it may run on its own' {
        $text = New-TpmActionRequiredReportText -Result ([pscustomobject]@{ Unmatched = @('Some Game (2001)', 'Escape from Monster Manor (Standalone)(0.82)') })
        $text | Should -Match 'GAME FOLDERS NOT MATCHED TO A TEKNOPARROT PROFILE'
        $text | Should -Match 'games that run on their own outside TeknoParrot \(start those from their own folder\)'
        # TPM does ask to open TeknoParrot when its first-time setup is not finished, so the report must not say it never opens it.
        $text | Should -Match 'does not update it, and offers to open it only when TeknoParrot''s first-time setup is not finished'
        $text | Should -Not -Match 'does not update or open it'
        $text | Should -Match '(?s)GAMES THAT RUN ON THEIR OWN.*Escape from Monster Manor.*GAME FOLDERS NOT MATCHED.*Some Game \(2001\)'
    }
}
