#Requires -Module Pester

# Changelog format guards (first written for FIX112, rewritten when the changelog became one short plain-words history).
#   The changelog must not name a private computer, must be plain ASCII with Windows line endings, and must list the
#   versions newest first with exactly one heading each.
# What this CANNOT prove: that the wording of an entry is correct for the product behavior; that is a review job.

BeforeAll {
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:F112ChangelogPath = Join-Path $root 'TeknoParrot-Manager-CHANGELOG.txt'
    $script:F112Bytes = [IO.File]::ReadAllBytes($script:F112ChangelogPath)
    $script:F112Text = [Text.Encoding]::GetEncoding('iso-8859-1').GetString($script:F112Bytes)
    $script:F112Lines = $script:F112Text -split "`r`n"
    $scriptText = [IO.File]::ReadAllText((Join-Path $root 'TeknoParrot-Manager.ps1'))
    $labelMatch = [regex]::Match($scriptText, '(?m)^\$ReleaseCandidateLabel\s*=\s*"(RC[0-9.]+)"')
    if (-not $labelMatch.Success) { throw 'The $ReleaseCandidateLabel line was not found in TeknoParrot-Manager.ps1.' }
    $script:F112Label = $labelMatch.Groups[1].Value
}

Describe 'changelog format' {
    It 'names no private computer' {
        # Mutation: write either computer name into the changelog.
        # The names are built from pieces so that this test file does not name the computers itself.
        $machineName = 'ARC' + 'ADE'
        $otherMachineName = 'MEGA' + 'TRON-' + 'NEW'
        $script:F112Text | Should -Not -MatchExactly ('\b' + $machineName + '\b')
        $script:F112Text | Should -Not -Match ('(?i)' + $otherMachineName)
    }

    It 'is plain ASCII' {
        # Mutation: paste a curly quote or dash into the changelog.
        $bad = @($script:F112Bytes | Where-Object { $_ -gt 127 })
        $bad.Count | Should -Be 0
    }

    It 'uses Windows line endings only' {
        # Mutation: save the changelog with bare line feeds.
        [regex]::Matches($script:F112Text, "(?<!`r)`n").Count | Should -Be 0
        [regex]::Matches($script:F112Text, "`r(?!`n)").Count | Should -Be 0
    }

    It 'lists each version once, newest first: the version in TeknoParrot-Manager.ps1, then RC9.7, RC9.6, ... RC2' {
        # Mutation: move the RC8.1 block below RC7, or add a second RC7 heading.
        $previous = -1
        $published = @('RC9.7', 'RC9.6', 'RC9.5', 'RC9.4', 'RC9.3', 'RC9.2', 'RC9.1', 'RC9', 'RC8.4', 'RC8.3', 'RC8.2', 'RC8.1', 'RC7', 'RC6', 'RC5', 'RC4', 'RC3', 'RC2.1', 'RC2')
        $tags = @(@($script:F112Label) + $published | Select-Object -Unique)
        foreach ($tag in $tags) {
            $pattern = '^  v1\.0 ' + [regex]::Escape($tag) + '(\s|$)'
            $hits = @(for ($i = 0; $i -lt $script:F112Lines.Count; $i++) { if ($script:F112Lines[$i] -match $pattern) { $i } })
            $hits.Count | Should -Be 1 -Because "$tag must have exactly one heading"
            $hits[0] | Should -BeGreaterThan $previous -Because "$tag must come after the newer versions"
            $previous = $hits[0]
        }
    }

    It 'starts with the version that TeknoParrot-Manager.ps1 shows' {
        # Mutation: change $ReleaseCandidateLabel without adding a changelog section, or put an older section first.
        $first = @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC' } | Select-Object -First 1)
        $first[0] | Should -Match ('^  v1\.0 ' + [regex]::Escape($script:F112Label) + ' \(changes since RC[0-9.]+\)\s*$')
    }

    It 'lists RC8.1 as the changes since RC7, RC8.2 since RC8.1, RC8.3 since RC8.2, RC8.4 since RC8.3, RC9 since RC8.4, RC9.1 since RC9, RC9.2 since RC9.1, RC9.3 since RC9.2, RC9.4 since RC9.3, RC9.5 since RC9.4, RC9.6 since RC9.5, RC9.7 since RC9.6, and gives RC8 no heading of its own' {
        # RC8 was a tester-only build that was never published; its changes belong to RC8.1. Final Version 1.0 comes later.
        # Mutation: add a "v1.0 RC8" heading, drop the RC9 heading, or say RC8.1 changed "since RC8".
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC8(\s|$)' }).Count | Should -Be 0
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9 \(changes since RC8\.4\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.7 \(changes since RC9\.6\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.6 \(changes since RC9\.5\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.5 \(changes since RC9\.4\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.4 \(changes since RC9\.3\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.3 \(changes since RC9\.2\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.2 \(changes since RC9\.1\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC9\.1 \(changes since RC9\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC8\.1 \(changes since RC7\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC8\.2 \(changes since RC8\.1\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC8\.3 \(changes since RC8\.2\)\s*$' }).Count | Should -Be 1
        @($script:F112Lines | Where-Object { $_ -match '^  v1\.0 RC8\.4 \(changes since RC8\.3\)\s*$' }).Count | Should -Be 1
    }

    It 'is short (a few pages, not the long technical history)' {
        # Mutation: paste the long technical history back into the shipped changelog.
        # RC8.4 to RC8.1 were condensed for RC9.7 so the file stays under 1000 lines with the RC9.7 section on top.
        # Condense older sections again before raising this cap.
        $script:F112Lines.Count | Should -BeLessThan 1000
    }
}
