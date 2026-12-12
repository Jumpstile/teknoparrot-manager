#Requires -Module Pester
# SWFIXE: a reapply of a ReShade profile gives the game back the user's own preset (.ini) when the game was set up with it, not TeknoParrot's canonical look.
# Who it protects: a player who chose their own ReShade preset; a later reapply must not silently replace it with the default look.
# Drives the real Install-TpmReShadeProfileDeployment (apply) and Restore-TpmReShadeProfile (reapply) on a synthetic game folder in $TestDrive.
# Nothing touches TeknoParrot, LaunchBox, the registry, the network or a real ReShade install (the effect stage is mocked as in Fix133B).
# Mutation: drop -PresetPath with the history's CustomPresetPath from the Install call in Restore-TpmReShadeProfile -> the reapply writes the canonical look and the ReShade.ini text differs from the applied one.

BeforeAll {
    $tree = Split-Path -Parent $PSScriptRoot
    $scriptPath = Join-Path $tree 'TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SWFIXE bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'swfixe-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $tree 'Tests\TpmExtractedScriptState.ps1')
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'swfixe.log'
    $script:logWarnShown = $false
}

Describe 'SWFIXE reapply gives back the preset the game was applied with' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Write-Host {}
        Mock Get-ExeArchitecture { 'x64' }
    }
    It 'a game set up with the user''s own preset file has the same ReShade.ini after a reapply' {
        $root = Join-Path $TestDrive 'game'
        [void][IO.Directory]::CreateDirectory($root)
        $exe = Join-Path $root 'game.exe'; [IO.File]::WriteAllText($exe, 'MZ')
        $dll = Join-Path $TestDrive 'ReShade64.dll'; [IO.File]::WriteAllText($dll, 'MZ-rt')
        # Each approved-effect stage is a fresh folder, as the real stage is; the deployment cleans it up afterwards.
        Mock Install-TpmReShadeApprovedEffect {
            $stage = Join-Path $TestDrive ('stage' + [guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory($stage)
            $fx = Join-Path $stage 'Levels.fx'; $h1 = Join-Path $stage 'ReShade.fxh'; $h2 = Join-Path $stage 'ReShadeUI.fxh'
            [IO.File]::WriteAllText($fx, 'fx'); [IO.File]::WriteAllText($h1, 'h1'); [IO.File]::WriteAllText($h2, 'h2')
            $files = @(
                [pscustomobject]@{ RelativePath = 'Shaders/SweetFX/Levels.fx'; SourceRelativePath = 'Shaders/SweetFX/Levels.fx'; Path = $fx; SHA256 = (Get-FileHash $fx -Algorithm SHA256).Hash }
                [pscustomobject]@{ RelativePath = 'Shaders/TPM/ReShade.fxh'; SourceRelativePath = 'Shaders/ReShade.fxh'; Path = $h1; SHA256 = (Get-FileHash $h1 -Algorithm SHA256).Hash }
                [pscustomobject]@{ RelativePath = 'Shaders/TPM/ReShadeUI.fxh'; SourceRelativePath = 'TPM-authored/ReShadeUI.fxh'; Path = $h2; SHA256 = (Get-FileHash $h2 -Algorithm SHA256).Hash }
            )
            [pscustomobject]@{ Succeeded = $true; State = 'PREPARED'; StagingRoot = $stage; Files = $files }
        }

        $levels = Get-TpmReShadeProfile -ProfileId Levels
        $own = Join-Path $root 'profile.json'
        $cache = Join-Path $root 'cache'
        $doc = [xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>'
        $absentGamePreset = Join-Path $TestDrive 'no-such\Game.ini'
        # The user's own preset file, chosen as the custom preset when the game was set up.
        $custom = Join-Path $TestDrive 'MyOwnLook.ini'
        [IO.File]::WriteAllText($custom, "[GENERAL]`r`nTechniques=MyOwnTechnique`r`n[MyOwnTechnique]`r`nGamma=1.37`r`n")

        $applied = Install-TpmReShadeProfileDeployment -ProfileDefinition $levels -GamePath $exe -Doc $doc -SourceDll $dll -PresetPath $custom -PerGamePresetPath $absentGamePreset -CacheRoot $cache -OwnershipPath $own -CanonicalPreset:$false
        $applied.Succeeded | Should -BeTrue -Because ($applied | ConvertTo-Json -Depth 3)
        $applied.PresetSource | Should -Be 'global'
        $iniPath = Join-Path $root 'ReShade.ini'
        $appliedIni = [IO.File]::ReadAllText($iniPath)
        $appliedIni | Should -Match 'MyOwnTechnique'

        # The history entry the apply records: the profile, plus the user's custom preset file it was applied with.
        $entry = [pscustomobject]@{ ProfileId = 'Levels'; VariantId = 'Default'; DefinitionVersion = [string]$levels.SchemaVersion; EffectIds = @($levels.Effects); EffectSha256 = @(Get-TpmReShadeProfileEffectHashes -ProfileDefinition $levels); Applied = $true; CustomPresetPath = $custom }
        $restored = Restore-TpmReShadeProfile -HistoryEntry $entry -CacheRoot $cache -OwnershipRoot $root -GamePath $exe -Doc $doc -SourceDll $dll -SourceVersion '5.9.2' -PerGamePresetPath $absentGamePreset
        $restored.Succeeded | Should -BeTrue -Because ($restored | ConvertTo-Json -Depth 3)
        $restored.PresetSource | Should -Be 'global'
        [IO.File]::ReadAllText($iniPath) | Should -Be $appliedIni
    }
}
