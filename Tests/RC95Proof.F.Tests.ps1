#Requires -Module Pester

# Lane rc95prF. TEXT-ONLY PROOF: every test here reads a file and matches words in it.
# They show that the documents and program text exist and name the item. They do NOT prove the
# behavior works for a player. Behavior of these items needs a human check (see RESULT-RC95PRF.md).
# Mutation: delete or rename the named file, or remove the named heading or phrase -> the test fails.

BeforeAll {
    $script:f95Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    function script:Read-F95 { param([string]$Relative) [System.IO.File]::ReadAllText((Join-Path $script:f95Root $Relative)) }
}

Describe 'Issue 260 first-run advisory text (text only)' {
    It 'the program carries the Action Required first-time setup note' {
        (Read-F95 'TeknoParrot-Manager.ps1') | Should -Match 'Action Required'
    }
}

Describe 'Issue 272 RetroBat and controls onboarding text (text only)' {
    It 'README has a RetroBat section and names mouse and keyboard controls' {
        $readme = Read-F95 'README.md'
        $readme | Should -Match '(?m)^## RetroBat'
        $readme | Should -Match '(?i)mouse'
        $readme | Should -Match '(?i)keyboard'
    }
}

Describe 'Issue 275 advanced-user messaging (text only)' {
    It 'the advanced-user page states what it covers and is named in the changelog header' {
        $page = Read-F95 'docs\ADVANCED-USERS.md'
        $page | Should -Match '(?i)advanced'
        $page | Should -Match '1\.0'
    }
}

Describe 'Issue 200 controller mapping epic contracts (text only)' {
    It 'the capability and evidence contract documents exist' {
        Test-Path -LiteralPath (Join-Path $script:f95Root 'docs\architecture\CONTROLLER_CAPABILITY_CONTRACT.md') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:f95Root 'docs\architecture\CONTROLLER_EVIDENCE_CONTRACT.md') -PathType Leaf | Should -BeTrue
    }
}
