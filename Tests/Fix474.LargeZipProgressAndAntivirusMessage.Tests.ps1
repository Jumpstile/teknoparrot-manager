#Requires -Module Pester

# Initial D Arcade Stage 6 and 7 (a tester's AutoSync): two real problems on one screen.
#  1. A ZIP bigger than 2 GB made the progress bar throw "value too large for Int32", because [Math]::Max(0, <long>) binds the
#     Int32 overload in PowerShell 7. The work went on, but the bar showed nothing. The zero must be a [long].
#  2. Windows security blocked a file while a game was being unpacked and the screen said only that the ZIP could not be unpacked.
#     It now says Windows security blocked it and gives numbered steps.
# Mutation: put [Math]::Max(0, [Math]::Min($Current, $Total) back into Write-TpmCompactExtractionProgress, or remove the
# antivirus branch from the AutoSync failure notes -> this fails.

BeforeAll {
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:f474Text = [System.IO.File]::ReadAllText((Join-Path $root 'TeknoParrot-Manager.ps1'))
}

Describe 'Progress bar and antivirus message for large ZIPs' {
    It 'binds the long overload for a byte count over 2 GB' {
        [long]$bytes = 4479331944
        $value = [Math]::Max([long]0, [Math]::Min($bytes, $bytes))
        $value | Should -Be 4479331944
    }

    It 'never passes a plain 0 to Math.Max with the progress current/total values' {
        $script:f474Text.Contains('[Math]::Max(0, [Math]::Min($Current, $Total)') | Should -BeFalse
        $script:f474Text.Contains('[Math]::Max([long]0, [Math]::Min($Current, $Total)') | Should -BeTrue
    }

    It 'tells the user Windows security blocked the game and gives the steps' {
        $script:f474Text.Contains('virus or potentially unwanted') | Should -BeTrue
        $script:f474Text.Contains('was blocked by Windows security while it was being unpacked') | Should -BeTrue
        $script:f474Text.Contains('Virus & threat protection, then Protection history') | Should -BeTrue
    }
}
