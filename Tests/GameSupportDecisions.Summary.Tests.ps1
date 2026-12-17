#Requires -Module Pester
# The Summary in scripts\TpmGameSupportDecisions.json must match its Profiles rows.
# Mutation: add a row, or change one row's Disposition, without updating the Summary.
Describe 'game support decisions summary' {
    It 'counts every loader and disposition from the rows' {
        $path = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'scripts\TpmGameSupportDecisions.json'
        $j = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        $expected = @{}
        foreach ($row in @($j.Profiles)) {
            $l = [string]$row.Loader; if (-not $expected.ContainsKey($l)) { $expected[$l] = @{ Profiles = 0 } }
            $expected[$l].Profiles++
            $d = [string]$row.Disposition; if (-not $expected[$l].ContainsKey($d)) { $expected[$l][$d] = 0 }; $expected[$l][$d]++
        }
        $actualLoaders = @($j.Summary.PSObject.Properties.Name)
        @($actualLoaders | Sort-Object) | Should -Be @($expected.Keys | Sort-Object)
        foreach ($l in $expected.Keys) {
            $s = $j.Summary.$l
            foreach ($k in $expected[$l].Keys) { [int]$s.$k | Should -Be $expected[$l][$k] -Because "$l $k" }
            @($s.PSObject.Properties.Name).Count | Should -Be $expected[$l].Count -Because "$l has no extra counts"
        }
    }
}
