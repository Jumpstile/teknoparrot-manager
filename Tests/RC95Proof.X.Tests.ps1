#Requires -Module Pester

Describe 'RC95PRX doc wording: Street Fighter V and beginner section' {
    BeforeAll {
        $root = Split-Path -Parent $PSScriptRoot
        $guide = Get-Content -LiteralPath (Join-Path $root 'docs\USER-GUIDE.md') -Raw
        $patch = Get-Content -LiteralPath (Join-Path $root 'PATCH-DESCRIPTIONS.md') -Raw
    }

    It 'says Street Fighter V 3.53 has the FTD2XX DLL fix recipe' {
        $guide | Should -Match 'Street Fighter V Type Arcade 3\.53 has a recipe'
    }

    It 'no longer says Street Fighter V has no recipe at all' {
        $guide | Should -Not -Match 'For Street Fighter V Type Arcade there is no recipe'
    }

    It 'no longer says Street Fighter V needs a modified pak' {
        $guide | Should -Not -Match 'Street Fighter V Type Arcade \(a modified'
    }

    It 'says the 1.01.00 pak mod is not supplied in the patch table' {
        $patch | Should -Match 'Street Fighter V Type Arcade 1\.01\.00 optional modified `\.pak`'
    }

    It 'has the beginner section for partly set up games' {
        $guide | Should -Match '## Already partly set up\? Beginner guide'
    }
}
