#Requires -Module Pester

# Game Notes says "TPM fixes this setting in the profile" for every game whose decision has that reason (the group of that name in
# scripts\TpmGameSupportOverrides.json). What a player loses when it is wrong: Game Notes promises a fix that no code makes (Gaelco Championship
# Tuning Race was in the group with no fix). The rule: every profile with that reason has an entry in scripts\TpmProfileSettingFixes.json.

BeforeAll {
    $script:Root = Split-Path -Parent $PSScriptRoot
    $script:Fixes = Get-Content -LiteralPath (Join-Path $script:Root 'scripts\TpmProfileSettingFixes.json') -Raw | ConvertFrom-Json
    $script:Decisions = Get-Content -LiteralPath (Join-Path $script:Root 'scripts\TpmGameSupportDecisions.json') -Raw | ConvertFrom-Json
    $script:FixGroupText = 'TPM fixes this setting in the profile. Game Notes shows the rest of the guide.'
}

Describe 'The "TPM fixes this setting" group' {
    It 'has a settings-fix entry for every profile in it' {
        $fixed = @($script:Fixes.Entries | ForEach-Object { [string]$_.ProfileId } | Sort-Object -Unique)
        $listed = @($script:Decisions.Profiles | Where-Object { [string]$_.Reason -ceq $script:FixGroupText } | ForEach-Object { [string]$_.Profile })
        $listed.Count | Should -BeGreaterThan 0
        foreach ($code in $listed) { $fixed | Should -Contain $code -Because ($code + ' says TPM fixes a setting but has no entry in TpmProfileSettingFixes.json') }
    }

    It 'does not list Gaelco Championship Tuning Race, which has no fix' {
        @($script:Fixes.Entries | Where-Object { $_.ProfileId -ceq 'GaelcoChampionshipTuningRace' }).Count | Should -Be 0
        $row = @($script:Decisions.Profiles | Where-Object { $_.Profile -ceq 'GaelcoChampionshipTuningRace' })[0]
        [string]$row.Reason | Should -Not -Be $script:FixGroupText
    }
}
