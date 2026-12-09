#Requires -Module Pester

# #555: a tester with a big library (330 registered games) got a package with snapshots for only 200 of them and a PARTIAL line.
BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
    function New-BigLibraryPackage {
        param([int]$Count)
        $f = New-SupportFixture
        foreach ($index in 1..$Count) { [void](Add-SupportGame $f ('G{0:D4}' -f $index)) }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        return [pscustomobject]@{ Fixture = $f; Result = $r }
    }
}

Describe 'Support package holds every registered game (#555)' {
    # Who it protects: a tester with a big library whose games past the 200th used to have no snapshot, so support could not debug them.
    It 'gives each of <Count> registered games a snapshot and no PARTIAL line' -ForEach @(@{ Count = 330 }, @{ Count = 800 }) {
        $p = New-BigLibraryPackage -Count $Count
        $r = $p.Result
        $r.Succeeded | Should -BeTrue
        $r.Partial | Should -BeFalse
        @($r.PartialReasons).Count | Should -Be 0
        $zipPath = if ($r.PackagePaths) { @($r.PackagePaths)[0] } else { $r.PackagePath }
        $manifest = Get-SupportZipText $zipPath 'MANIFEST.txt'
        $manifest | Should -Match ('Games considered: {0} of {0} registered games' -f $Count)
        $manifest | Should -Not -CMatch 'PARTIAL (PACKAGE|EVIDENCE)'
        $manifest | Should -Match 'Partial evidence: none recorded'
        $r.ProfileInventory.DispositionCounts.SNAPSHOT_INCLUDED | Should -Be $Count
        $r.ProfileInventory.DispositionCounts.INTENTIONALLY_OMITTED | Should -Be 0
        $snapshots = @(Get-SupportZipEntries $zipPath | Where-Object { $_ -match '^metadata/profile-[^/]+\.txt$' })
        $snapshots.Count | Should -Be $Count
        $snapshots | Should -Contain ('metadata/profile-G{0:D4}.txt' -f $Count)
    }

    It 'lists every game whose folder is outside the Games folder, not just the first 200' {
        # Who it protects: a tester with more than 200 games on another drive, who would otherwise be told "N more games are not listed here".
        $f = New-SupportFixture
        foreach ($index in 1..230) {
            Write-SupportText (Join-Path $f.Profiles ('O{0:D3}.xml' -f $index)) ('<GameProfile><GamePath>' + (Join-Path $f.Root ('Elsewhere\O{0:D3}\game.exe' -f $index)) + '</GamePath></GameProfile>')
        }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $text = Get-SupportZipText $r.PackagePath 'metadata/games-outside-games-folder.txt'
        @([regex]::Matches($text, '(?m)^Game: ')).Count | Should -Be 230
        $text | Should -Not -Match 'not listed here'
    }
}
