#Requires -Module Pester

# RC9.7 sweep fix PD1: a bare <word> in a guide is read as an HTML tag by the PDF builder (scripts\New-UserGuidePdf.ps1 uses ConvertFrom-Markdown)
# and silently disappears from the PDF ("for example <same-volume>\TeknoParrot Games" lost its first part).
# What a reader loses: part of a path or an example in the printed User Guide or Tester Guide.
# The rule: <word> or <two words> must be inside inline code (backticks) or a fenced code block. The guides use no HTML tags on purpose today;
# the short list below is only the few tags a guide could add later without losing text.
# What this CANNOT prove: how Edge prints the PDF (the PDF is rebuilt and checked separately).

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $script:allowedTags = @('br', 'kbd', 'sup', 'sub')

    # Lines of Markdown with fenced code blocks removed and inline code spans blanked out, as @{ Number; Text }.
    function Get-GuideProseLines {
        param([string]$Markdown)
        $fence = $null
        $number = 0
        foreach ($line in ($Markdown -split "`r?`n")) {
            $number++
            $opener = [regex]::Match($line, '^\s{0,3}(`{3,}|~{3,})')
            if ($opener.Success) {
                $mark = $opener.Groups[1].Value.Substring(0, 3)
                if ($null -eq $fence) { $fence = $mark } elseif ($line.TrimStart().StartsWith($fence)) { $fence = $null }
                continue
            }
            if ($null -ne $fence) { continue }
            [pscustomobject]@{ Number = $number; Text = [regex]::Replace($line, '(`+).+?\1', '') }
        }
    }

    function Find-BareAngleWords {
        param([string]$Markdown)
        foreach ($prose in @(Get-GuideProseLines -Markdown $Markdown)) {
            foreach ($hit in [regex]::Matches($prose.Text, '<([A-Za-z][A-Za-z0-9_.-]*(?: [A-Za-z0-9_.-]+)*)>')) {
                if ($script:allowedTags -contains $hit.Groups[1].Value.ToLowerInvariant()) { continue }
                '{0}: {1}' -f $prose.Number, $hit.Value
            }
        }
    }
}

Describe 'Guides: no bare angle-bracket word outside code' {
    It 'finds a bare angle-bracket word in prose, and ignores it inside inline code and code blocks' {
        $sample = "Use <same-volume>\Games or <my folder> here.`r`nAlready safe: ``<same-volume>\Games`` and ``<my folder>``.`r`n``````text`r`n<in a block>`r`n``````r`nTags kept: line<br>break.`r`n"
        @(Find-BareAngleWords -Markdown $sample) | Should -Be @('1: <same-volume>', '1: <my folder>')
    }

    It '<Name> has no bare angle-bracket word outside inline code and fenced code blocks' -ForEach @(
        @{ Name = 'USER-GUIDE.md' }
        @{ Name = 'TESTER-GUIDE.md' }
        @{ Name = 'README.md' }
    ) {
        $path = if ($Name -eq 'README.md') { Join-Path $script:repoRoot $Name } else { Join-Path $script:repoRoot ('docs\' + $Name) }
        $found = @(Find-BareAngleWords -Markdown ([System.IO.File]::ReadAllText($path)))
        $found | Should -BeNullOrEmpty -Because ('the PDF builder would drop these: ' + ($found -join '; '))
    }
}
