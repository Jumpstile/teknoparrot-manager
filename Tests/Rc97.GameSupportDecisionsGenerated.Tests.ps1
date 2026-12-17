#Requires -Module Pester

# scripts\TpmGameSupportDecisions.json is written by scripts\New-TpmGameSupportDecisions.ps1 from committed inputs, not edited by hand.
# What the owner loses without this: a hand edit that the rules do not support, a table that moved, or a new guide game nobody decided about
# would sit in the file unnoticed, as the 55 stale rows did. The first test regenerates the file and compares; the others run the script on a
# three-game fixture to show it stops instead of guessing.

BeforeAll {
    $script:GeneratorPath = (Resolve-Path (Join-Path $PSScriptRoot '..\scripts\New-TpmGameSupportDecisions.ps1')).Path
    $script:DecisionsPath = (Resolve-Path (Join-Path $PSScriptRoot '..\scripts\TpmGameSupportDecisions.json')).Path

    # A product script with only the check tables the generator reads, so the fixture runs are quick.
    $script:FixtureProduct = Join-Path $TestDrive 'product.ps1'
    [System.IO.File]::WriteAllText($script:FixtureProduct, @'
$FileVersionPins = @{ 'PinnedGame' = @{ FileName = 'a.dll'; RequiredCrc = '00000000' } }
$RawThrillsPathLimits = @{ 'ShortPathGame' = @{ Suggested = 'SHORT' } }
$GpuIncompatibleGames = @{ 'Intel' = @('HandGpuGame') }
$EmulatorBiosRequirements = @{ 'cxbxr' = @{ Files = @(@{ Name = 'a.bin' }) } }
'@)
    $script:FixtureRecipes = Join-Path $TestDrive 'recipes.json'
    [System.IO.File]::WriteAllText($script:FixtureRecipes, '{"Entries":[{"ProfileId":"PatchedGame","Operations":[{"Type":"CreateFile"}]},{"ProfileId":"PatchedGame","Operations":[{"Type":"CreateFile"}]},{"ProfileId":"MeasuredLater","Operations":[{"Type":"CreateFile","NeedsMeasured":true}]}]}')

    function New-DgFacts {
        param([object[]]$Rows)
        $path = Join-Path $TestDrive ('facts-' + [guid]::NewGuid().ToString('N') + '.json')
        $json = [ordered]@{ Source = 'fixture'; GuideLatestEntryUpdate = '2026-01-01'; Rows = $Rows } | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($path, $json)
        return $path
    }
    function New-DgOverrides {
        param([object[]]$Reasons = @())
        $overrides = [ordered]@{
            Header = [ordered]@{ Purpose = 'p'; Source = [ordered]@{ GuidePage = 'g'; RecipeCatalog = 'r'; GraphicsWarningTable = 't'; StartupFileTable = 's' }; Dispositions = [ordered]@{ guided = 'g' }; Rules = @('r'); GraphicsActions = [ordered]@{ warning = 'w' } }
            Scope = [ordered]@{ ExcludedLoaders = @('TeknoNaomi'); RegisterOnlyLoaders = @('TeknosArcade') }
            Templates = [ordered]@{
                AppliesPatch = 'patch ({Count} {Recipes})'
                ChecksFiles = [ordered]@{ cxbxr = 'files' }
                Warns = [ordered]@{ 'gpu-warning' = 'gpu'; 'path-limit' = 'path'; 'file-version' = 'version' }
                Graphics = [ordered]@{ 'not-applicable' = 'na'; 'upstream-automatic' = 'auto'; 'generic-fix-field' = 'field'; 'guided-third-party' = 'third'; guided = 'guided'; 'warning-no' = 'no'; 'warning-issue' = 'issue' }
            }
            Reasons = $Reasons; ExtraRows = @(); GpuFixFieldSeen = @(); GraphicsRows = @(); NotGpuConditions = @()
        }
        $path = Join-Path $TestDrive ('overrides-' + [guid]::NewGuid().ToString('N') + '.json')
        [System.IO.File]::WriteAllText($path, ($overrides | ConvertTo-Json -Depth 8))
        return $path
    }
    function Invoke-DgGenerator {
        param([string]$Facts, [string]$Overrides)
        $out = Join-Path $TestDrive ('out-' + [guid]::NewGuid().ToString('N') + '.json')
        & $script:GeneratorPath -FactsPath $Facts -OverridesPath $Overrides -RecipesPath $script:FixtureRecipes -ProductScriptPath $script:FixtureProduct -OutputPath $out 6>$null
        return ([System.IO.File]::ReadAllText($out) | ConvertFrom-Json)
    }
}

Describe 'The game support decisions file is what the script writes' {
    It 'is byte for byte (line ends aside) what the script writes from the committed guide facts, overrides, recipes and tables' {
        # Mutation: edit a Reason, a Disposition or a Signal in the committed file by hand -> this fails and names no way to keep the edit.
        $out = Join-Path $TestDrive 'regenerated.json'
        & $script:GeneratorPath -OutputPath $out 6>$null
        $expected = [System.IO.File]::ReadAllText($script:DecisionsPath).Replace("`r`n", "`n")
        $actual = [System.IO.File]::ReadAllText($out).Replace("`r`n", "`n")
        $actual | Should -BeExactly $expected
    }
}

Describe 'The generator on a small fixture' {
    It 'applies the rules in order, takes counts from the sources, and writes the graphics rows' {
        $facts = New-DgFacts -Rows @(
            [pscustomobject]@{ profile_name = 'PatchedGame'; game_name = 'Patched'; tp_loader = 'TeknoParrot'; status = 'Working'; notes = 'x'; amd_status = 'NO' }
            [pscustomobject]@{ profile_name = 'MeasuredLater'; game_name = 'Measured'; tp_loader = 'TeknoParrot'; status = 'Working' }
            [pscustomobject]@{ profile_name = 'ChihiroGame'; game_name = 'Chihiro'; tp_loader = 'cxbxr'; status = 'Broken'; supp_count = 2; supp_archives = 'x' }
            [pscustomobject]@{ profile_name = 'HandGpuGame'; game_name = 'Gpu'; tp_loader = 'TeknoParrot'; status = 'Working'; intel_status = 'WITH_FIX'; intel_issues = 'Use DXVK to fix it.' }
            [pscustomobject]@{ profile_name = 'ShortPathGame'; game_name = 'Path'; tp_loader = ''; status = 'Working' }
            [pscustomobject]@{ profile_name = 'OldIgnored'; game_name = 'Old'; tp_loader = 'SegaTools'; status = 'Broken'; tags = 'Ignore'; intel_status = 'NO' }
            [pscustomobject]@{ profile_name = 'Plain'; game_name = 'Plain'; tp_loader = 'TeknoParrot'; status = 'Working' }
        )
        $result = Invoke-DgGenerator -Facts $facts -Overrides (New-DgOverrides)
        $by = @{}; foreach ($row in $result.Profiles) { $by[$row.Profile] = $row }
        $by['PatchedGame'].Disposition | Should -BeExactly 'tpm-applies-patch'
        @($by['PatchedGame'].Also) | Should -Be @('tpm-warns', 'guided')
        $by['PatchedGame'].Reason | Should -BeExactly 'patch (2 recipes)'
        $by['MeasuredLater'].Disposition | Should -BeExactly 'register-only'
        $by['ChihiroGame'].Disposition | Should -BeExactly 'not-supported'
        @($by['ChihiroGame'].Also) | Should -Be @('tpm-checks-files', 'needs-own-archive')
        $by['ChihiroGame'].Reason | Should -Be 'The guide lists this game as broken. TPM can register it but cannot make it work.'
        $by['HandGpuGame'].Disposition | Should -BeExactly 'tpm-warns'
        $by['ShortPathGame'].Loader | Should -BeExactly 'Unspecified'
        $by['ShortPathGame'].Reason | Should -BeExactly 'path'
        $by['OldIgnored'].Reason | Should -Be 'The guide says this entry is no longer used (old third-party loader).'
        $by['Plain'].Reason | Should -Be 'TPM adds this game to LaunchBox. There are no extra setup steps for it in the guide.'
        $by['Plain'].PSObject.Properties['Hand'] | Should -BeNullOrEmpty
        $graphics = @($result.Graphics | ForEach-Object { '{0}|{1}|{2}' -f $_.Profile, $_.Vendor, $_.Action })
        $graphics | Should -Be @('HandGpuGame|Intel|guided', 'OldIgnored|Intel|not-applicable', 'PatchedGame|AMD|warning')
        $result.Summary.TeknoParrot.Profiles | Should -Be 4
    }

    It 'stops for a guided game with no hand reason, and for a hand reason that no longer fits its game' {
        $facts = New-DgFacts -Rows @([pscustomobject]@{ profile_name = 'GuidedGame'; game_name = 'Guided'; tp_loader = 'TeknoParrot'; status = 'Working'; notes = 'x' })
        { Invoke-DgGenerator -Facts $facts -Overrides (New-DgOverrides) } | Should -Throw '*GuidedGame*'
        $good = New-DgOverrides -Reasons @([pscustomobject]@{ Disposition = 'guided'; Reason = 'hand reason'; Profiles = @('GuidedGame') })
        $handRow = (Invoke-DgGenerator -Facts $facts -Overrides $good).Profiles[0]
        $handRow.Reason | Should -BeExactly 'hand reason'
        $handRow.Hand | Should -BeTrue
        $wrong = New-DgOverrides -Reasons @([pscustomobject]@{ Disposition = 'register-only'; Reason = 'hand reason'; Profiles = @('GuidedGame') })
        { Invoke-DgGenerator -Facts $facts -Overrides $wrong } | Should -Throw '*hand reason for GuidedGame*'
        $orphan = New-DgOverrides -Reasons @([pscustomobject]@{ Disposition = 'guided'; Reason = 'hand reason'; Profiles = @('GuidedGame', 'NoSuchGame') })
        { Invoke-DgGenerator -Facts $facts -Overrides $orphan } | Should -Throw '*NoSuchGame*'
    }
}
