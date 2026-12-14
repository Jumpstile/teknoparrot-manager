#Requires -Module Pester
param([string]$PatchDatPath = '')

# Recipe source check (a repo check, not shipped): every SourceSha1 and SourceSize in scripts\TpmRequiredPatchRecipes.json that appears in the
# patch DAT (TeknoParrot Patches ... RomVault.dat) must match it, so a hand-typed hash or size error is caught. The recipes the DAT does not
# list are named, never failed: the DAT does not hold every payload.
# The DAT is not in the repo, so the real check is skipped unless it is given:
#   Invoke-Pester -Container (New-PesterContainer -Path Tests\Rc97.RecipeSourceCheck.Tests.ps1 -Data @{ PatchDatPath = '<the DAT file>' })
# The small checks of the checker itself always run, on a three-game fixture.

BeforeAll {
    # DAT text -> sha1 (lower case) -> sizes of the files that have it.
    function Read-RsPatchDat {
        param([Parameter(Mandatory)][string]$Path)
        $bySha1 = @{}
        $settings = New-Object System.Xml.XmlReaderSettings
        $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
        $reader = [System.Xml.XmlReader]::Create($Path, $settings)
        try {
            while ($reader.Read()) {
                if ($reader.NodeType -eq [System.Xml.XmlNodeType]::Element -and $reader.Name -eq 'rom') {
                    $sha1 = ([string]$reader.GetAttribute('sha1')).ToLowerInvariant()
                    if (-not $sha1) { continue }
                    if (-not $bySha1.ContainsKey($sha1)) { $bySha1[$sha1] = New-Object System.Collections.Generic.List[string] }
                    [void]$bySha1[$sha1].Add([string]$reader.GetAttribute('size'))
                }
            }
        } finally { $reader.Dispose() }
        return $bySha1
    }
    # Recipes against the DAT: Matched (sha1 and size agree), Mismatched (sha1 in the DAT with another size), NotInDat (sha1 not in the DAT).
    function Test-RsRecipeSources {
        param([Parameter(Mandatory)][object[]]$Recipes, [Parameter(Mandatory)][hashtable]$BySha1)
        $result = [pscustomobject]@{ Matched = @(); Mismatched = @(); NotInDat = @() }
        foreach ($recipe in $Recipes) {
            $sha1 = ([string]$recipe.SourceSha1).ToLowerInvariant()
            if (-not $sha1) { continue }
            if (-not $BySha1.ContainsKey($sha1)) { $result.NotInDat += [string]$recipe.Id; continue }
            if ($BySha1[$sha1].Contains([string]$recipe.SourceSize)) { $result.Matched += [string]$recipe.Id }
            else { $result.Mismatched += ('{0}: recipe size {1}, DAT size {2}' -f $recipe.Id, $recipe.SourceSize, ($BySha1[$sha1] -join '/')) }
        }
        return $result
    }
    $script:RsRecipes = @(([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchRecipes.json')) | ConvertFrom-Json).Entries)
}

Describe 'The recipe source check itself' {
    It 'passes a recipe whose hash and size are in the DAT, fails one whose size differs, and names one the DAT does not list' {
        $dat = Join-Path $TestDrive 'patches.dat'
        [System.IO.File]::WriteAllText($dat, '<?xml version="1.0"?><datafile><game name="A"><rom name="a.dll" size="100" crc="1" sha1="AAAA"/></game><game name="B"><rom name="b.dll" size="200" crc="2" sha1="bbbb"/></game></datafile>')
        $recipes = @(
            [pscustomobject]@{ Id = 'good'; SourceSha1 = 'aaaa'; SourceSize = 100 }
            [pscustomobject]@{ Id = 'typo'; SourceSha1 = 'BBBB'; SourceSize = 201 }
            [pscustomobject]@{ Id = 'elsewhere'; SourceSha1 = 'cccc'; SourceSize = 5 }
            [pscustomobject]@{ Id = 'nohash'; SourceSha1 = ''; SourceSize = 5 }
        )
        $found = Test-RsRecipeSources -Recipes $recipes -BySha1 (Read-RsPatchDat -Path $dat)
        $found.Matched | Should -Be @('good')
        $found.Mismatched.Count | Should -Be 1
        $found.Mismatched[0] | Should -Match '^typo: recipe size 201, DAT size 200'
        $found.NotInDat | Should -Be @('elsewhere')
    }
}

Describe 'Recipe sources against the patch DAT' -Skip:([string]::IsNullOrWhiteSpace($PatchDatPath)) {
    It 'matches the size of every recipe hash that the patch DAT lists, and names the recipes it does not list' {
        $found = Test-RsRecipeSources -Recipes $script:RsRecipes -BySha1 (Read-RsPatchDat -Path $PatchDatPath)
        Write-Host ('Recipe source check: {0} match the patch DAT, {1} differ, {2} are not in it.' -f $found.Matched.Count, $found.Mismatched.Count, $found.NotInDat.Count)
        if ($found.NotInDat.Count -gt 0) { Write-Host ('Not in the patch DAT: ' + ($found.NotInDat -join ', ')) }
        $found.Mismatched | Should -BeNullOrEmpty
        $found.Matched.Count | Should -BeGreaterThan 0
    }
}
