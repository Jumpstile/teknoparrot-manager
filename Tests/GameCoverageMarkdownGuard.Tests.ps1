#Requires -Module Pester

# New-TpmGameCoverage.ps1 must never overwrite the hand-written docs\GAME-SUPPORT.md, and the page text it makes must not point at a
# weekly workflow that does not exist or tell people to regenerate the hand-written page.
# What this CANNOT prove: that the numbers on a generated page are right (Tests for the coverage rows cover that).

BeforeAll {
    $script:GcRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:GcTool = Join-Path $script:GcRoot 'scripts\New-TpmGameCoverage.ps1'
    $script:GcHandPage = Join-Path $script:GcRoot 'docs\GAME-SUPPORT.md'
    . $script:GcTool
}

Describe 'New-TpmGameCoverage.ps1 and the hand-written game support page' {
    It 'refuses to write docs\GAME-SUPPORT.md and leaves the file as it was' {
        # Mutation: remove the guard before the -MarkdownPath write, or compare paths case-sensitively.
        $before = (Get-FileHash -LiteralPath $script:GcHandPage -Algorithm SHA256).Hash
        $forms = @(
            $script:GcHandPage,
            $script:GcHandPage.ToUpperInvariant(),
            (Join-Path $script:GcRoot 'scripts\..\docs\GAME-SUPPORT.md')
        )
        foreach ($form in $forms) {
            { & $script:GcTool -GuidePath 'x.json' -SnapshotManifestPath 'y.json' -MarkdownPath $form } | Should -Throw '*is written by hand*'
        }
        (Get-FileHash -LiteralPath $script:GcHandPage -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'does not refuse a scratch file' {
        # Mutation: make the guard refuse every -MarkdownPath.
        $scratch = Join-Path $TestDrive 'scratch-page.md'
        $thrown = ''
        try { & $script:GcTool -MarkdownPath $scratch } catch { $thrown = $_.Exception.Message }
        $thrown | Should -Not -Match 'written by hand'
        $thrown | Should -Match 'Give -GuidePath'
    }

    It 'makes page text that names no weekly workflow and does not tell people to write docs\GAME-SUPPORT.md' {
        # Mutation: put the old "a weekly workflow runs it" or "-MarkdownPath docs\GAME-SUPPORT.md" text back.
        $rows = @(
            [pscustomobject]@{ Disposition = 'Applied'; Loader = 'Lindbergh'; InCatalog = $true; RomBased = $false; InGuide = $true; Source = 'Game'; ProfileXmlSeen = $true; SupplementaryArchives = 0 }
            [pscustomobject]@{ Disposition = 'Gap'; Loader = 'Lindbergh'; InCatalog = $false; RomBased = $false; InGuide = $true; Source = 'Game'; ProfileXmlSeen = $false; SupplementaryArchives = 0 }
        )
        $page = Get-TpmCoverageMarkdown -Summary (Get-TpmCoverageSummary -Rows $rows) -CatalogVersion '1.0.0.1' -CatalogProfiles 2
        $page | Should -Not -Match 'weekly workflow'
        $page | Should -Not -Match 'GAME-SUPPORT\.md'
        $page | Should -Match 'It exits with code 1 when a new profile needs a decision'
    }
}
