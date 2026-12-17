#Requires -Module Pester

# Issue 386: American English everywhere in the product's own text. The standing rule says screens, docs and code comments use
# American spelling. Identifier names that other code depends on (the Cancelled state, the Get-PostgresRestoreJudgement function,
# the shader names Colourfulness and colour_space that come from other projects) are not text and are left as they are.
# Mutation: put "normalised", "behaviour", "recognises", "labelled" or "licence" back into any shipped text file -> this fails.

BeforeAll {
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    # Top-level files, every .md under docs (START-HERE, TROUBLESHOOTING, the guides, wiki-updates, subfolders), every file directly in scripts\, and the text files under .github.
    $names = New-Object System.Collections.Generic.List[string]
    $names.AddRange([string[]]@(
        'TeknoParrot-Manager.ps1', 'TeknoParrot-Manager-README.txt', 'TeknoParrot-Manager-QuickStart.txt',
        'TeknoParrot-Manager-CHANGELOG.txt', 'README.md', 'QUICKSTART.md', 'ROADMAP.md', 'SECURITY.md', 'PATCH-DESCRIPTIONS.md', 'docs\wiki-updates\Changelog.md'
    ))
    $extraFiles = @(Get-ChildItem -LiteralPath (Join-Path $root 'docs') -Filter '*.md' -File -Recurse) +
        @(Get-ChildItem -LiteralPath (Join-Path $root 'scripts') -File) +
        @(Get-ChildItem -LiteralPath (Join-Path $root '.github') -File -Recurse | Where-Object { $_.Extension -in '.md', '.yml', '.yaml', '.json', '.txt' })
    foreach ($extra in $extraFiles) {
        $names.Add($extra.FullName.Substring($root.Length + 1))
    }
    $script:f386Files = @($names | ForEach-Object { [pscustomobject]@{ Name = $_; Text = [System.IO.File]::ReadAllText((Join-Path $root $_)) } })
}

Describe 'Shipped text uses American spelling (issue 386)' {
    It 'scans the user guide, README and quick start' {
        foreach ($required in 'docs\USER-GUIDE.md', 'README.md', 'QUICKSTART.md') { @($script:f386Files.Name) | Should -Contain $required }
    }

    It 'scans docs subfolders and the .github folder' {
        @($script:f386Files.Name) | Should -Contain 'docs\wiki-updates\ReShade.md'
        @($script:f386Files.Name | Where-Object { $_ -like '.github\*' }).Count | Should -BeGreaterThan 0
    }

    It 'has no British spellings in any shipped text file' {
        # Case-sensitive on purpose so identifiers such as Get-PostgresRestoreJudgement and the shader name Colourfulness do not count.
        $pattern = '(recognis|Recognis|normalis|Normalis|behaviour|(?<!Mono)Behaviour|organis|Organis|labelled|Labelled|judgement|licence|Licence|centre|Centre|initialis|Initialis|cancelling|colour(?!_space)|Colour(?!fulness)|travell|modell|signall|levell|\bgrey\b|favour|honour|catalogue|whilst|artefact|analys(e|ed|ing)\b)'
        $found = New-Object System.Collections.Generic.List[string]
        foreach ($file in $script:f386Files) {
            foreach ($m in [regex]::Matches($file.Text, $pattern)) {
                $lineStart = $file.Text.LastIndexOf("`n", $m.Index) + 1
                $lineEnd = $file.Text.IndexOf("`n", $m.Index); if ($lineEnd -lt 0) { $lineEnd = $file.Text.Length }
                $line = $file.Text.Substring($lineStart, $lineEnd - $lineStart).Trim()
                # A shader or file name that belongs to another project (CrosireLegacy.Colourfulness, Colourfulness.fx) is not our spelling.
                if ($line -match 'Colourfulness' -and $m.Value -ceq 'Colour') { continue }
                if ($line.Length -gt 120) { $line = $line.Substring(0, 120) }
                [void]$found.Add(('{0}: {1}' -f $file.Name, $line))
            }
        }
        $found | Should -BeNullOrEmpty
    }

    It 'says canceled, not cancelled, in sentences and comments' {
        # Lowercase whole word only. Not after $ or . or - (a property such as $r.cancelled, a FailureId) and not the state name Cancelled or USER_CANCELLED.
        $found = New-Object System.Collections.Generic.List[string]
        foreach ($file in $script:f386Files) {
            foreach ($m in [regex]::Matches($file.Text, '(?<![$.\w-])cancelled\b|failed/cancelled')) {
                [void]$found.Add(('{0}: {1}' -f $file.Name, $m.Value))
            }
        }
        $found | Should -BeNullOrEmpty
    }
}
