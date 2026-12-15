#Requires -Module Pester

# After an unpack that was stopped partway, TPM puts the old game folder back itself, or prints numbered steps that include "Delete this file: <marker>".
# The shipped guides must not say the opposite ("Do not delete an .extracting marker", "open Details"). What a player loses otherwise: someone who looks the
# step up is told not to do what the screen asks for, or to open a Details screen AutoSync does not have.
# What this CANNOT prove: that the prose reads well; it only blocks the old sentences and checks the screen text the docs describe still exists.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:docs = @(
        'README.md', 'QUICKSTART.md', 'TeknoParrot-Manager-README.txt', 'TeknoParrot-Manager-QuickStart.txt',
        'docs\USER-GUIDE.md', 'docs\TESTER-GUIDE.md', 'docs\TROUBLESHOOTING.md', 'docs\START-HERE.md',
        'docs\wiki-updates\Troubleshooting.md', 'docs\wiki-updates\AutoSync.md'
    )
    function Get-FlatText {
        param([string]$RelativePath)
        return ([regex]::Replace([System.IO.File]::ReadAllText((Join-Path $script:repoRoot $RelativePath)), '\s+', ' '))
    }
}

Describe 'Guides match the screen after a stopped unpack' {
    It 'the program still prints the numbered steps the guides describe' {
        $source = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'TeknoParrot-Manager.ps1'))
        $source | Should -Match ([regex]::Escape("'Delete this file: {0}'"))
        $source | Should -Match ([regex]::Escape('put the old game folder back first'))
        $source | Should -Match ([regex]::Escape('It may hold your saves and settings. Copy anything you want back before you delete it.'))
    }

    It '<Doc> never tells the player not to delete the .extracting file, and never sends them to Details after a stopped unpack' -ForEach @(
        @{ Doc = 'README.md' }, @{ Doc = 'QUICKSTART.md' }, @{ Doc = 'TeknoParrot-Manager-README.txt' }, @{ Doc = 'TeknoParrot-Manager-QuickStart.txt' },
        @{ Doc = 'docs\USER-GUIDE.md' }, @{ Doc = 'docs\TESTER-GUIDE.md' }, @{ Doc = 'docs\TROUBLESHOOTING.md' }, @{ Doc = 'docs\START-HERE.md' },
        @{ Doc = 'docs\wiki-updates\Troubleshooting.md' }, @{ Doc = 'docs\wiki-updates\AutoSync.md' }
    ) {
        $text = Get-FlatText -RelativePath $Doc
        $text | Should -Not -Match '(?i)do not (delete|remove) (an?|the) `?\.extracting`? marker'
        $text | Should -Not -Match '(?i)after an interrupted extraction, keep its marker'
        $text | Should -Not -Match '(?i)interrupted[^.]{0,120}(open|review|look at) details'
        $text | Should -Not -Match '(?i)open details and look at the log, the source archive'
        $text | Should -Not -Match '(?i)do not delete a state marker'
    }

    It 'the user guide and both README files say what the screen does' -ForEach @(
        @{ Doc = 'docs\USER-GUIDE.md' }, @{ Doc = 'README.md' }, @{ Doc = 'TeknoParrot-Manager-README.txt' }
    ) {
        $text = Get-FlatText -RelativePath $Doc
        $text | Should -Match 'put the old game folder back first'
        $text | Should -Match 'may hold your saves and settings'
        $text | Should -Match '(?i)delete an `?\.extracting`? file only when the steps on the screen tell you to'
    }
}
