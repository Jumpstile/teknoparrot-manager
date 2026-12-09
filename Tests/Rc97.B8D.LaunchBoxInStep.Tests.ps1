#Requires -Module Pester

# RC9.7 B8D: LaunchBox stays in step with TeknoParrot (issues #421, #423, #424, #425).
# What a user sees or loses: no platform question for the steps that only touch games TeknoParrot Manager looks after, one honest
# "out of step" line when the LaunchBox step opens, playlists that never drop a game the user put there, a removal that never happens
# without a yes, pictures that never double up, and a Needs setup flag that is never cleared because a check could not run.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything lives under TestDrive with a made-up LaunchBox folder. The real LaunchBox is never touched.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'B8D tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:B8dFile = Join-Path $TestDrive 'tpm-b8d-functions.ps1'
    [System.IO.File]::WriteAllText($script:B8dFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:B8dFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)

    # A made-up LaunchBox library. Each game: Id, Title, Code, and optionally Platform, Emulator, App (the ApplicationPath as written),
    # NoProfile (no profile file), NoGameFile (the game file is missing), Notes, Gun, Hardware.
    function New-B8dFixture {
        param([object[]]$Games)
        $root = Join-Path $TestDrive ('b8d-' + [guid]::NewGuid().ToString('N'))
        $lb = Join-Path $root 'LaunchBox'; $tp = Join-Path $root 'TP'; $profiles = Join-Path $tp 'UserProfiles'
        foreach ($dir in @((Join-Path $lb 'Data\Platforms'), (Join-Path $lb 'Data\Playlists'), $profiles, (Join-Path $tp 'Metadata'))) { [void][System.IO.Directory]::CreateDirectory($dir) }
        $emulators = '<LaunchBox><Emulator><ID>emu-1</ID><Title>TeknoParrot</Title></Emulator><EmulatorPlatform><Emulator>emu-1</Emulator><Platform>TeknoParrot</Platform></EmulatorPlatform><EmulatorPlatform><Emulator>emu-1</Emulator><Platform>Arcade</Platform></EmulatorPlatform></LaunchBox>'
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), $emulators)
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms.xml'), '<LaunchBox />')
        $byPlatform = @{}
        foreach ($g in $Games) {
            $platform = if ($g.Platform) { [string]$g.Platform } else { 'TeknoParrot' }
            $emulator = if ($g.Emulator) { [string]$g.Emulator } else { 'emu-1' }
            $app = if ($g.App) { [string]$g.App } else { '..\TP\UserProfiles\' + $g.Code + '.xml' }
            if (-not $g.NoProfile) {
                $gameDir = Join-Path (Join-Path $root 'Games') $g.Code
                $gameFile = Join-Path $gameDir 'game.exe'
                if (-not $g.NoGameFile) { [void][System.IO.Directory]::CreateDirectory($gameDir); [System.IO.File]::WriteAllText($gameFile, 'x') }
                [System.IO.File]::WriteAllText((Join-Path $profiles ($g.Code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath><GunGame>{1}</GunGame><JoystickButtons /></GameProfile>' -f $gameFile, $(if ($g.Gun) { 'true' } else { 'false' })))
                $hardware = if ($g.Hardware) { [string]$g.Hardware } else { 'Namco Super System 23' }
                [System.IO.File]::WriteAllText((Join-Path $tp ('Metadata\' + $g.Code + '.json')), ('{{"game_name":"{0}","platform":"{1}","release_year":"2004"}}' -f $g.Title, $hardware))
            }
            $notes = if ($g.Notes) { '<Notes>' + $g.Notes + '</Notes>' } else { '' }
            if (-not $byPlatform.ContainsKey($platform)) { $byPlatform[$platform] = '' }
            $byPlatform[$platform] += ('<Game><ID>{0}</ID><Title>{1}</Title><Platform>{2}</Platform><Emulator>{3}</Emulator><ApplicationPath>{4}</ApplicationPath>{5}</Game>' -f $g.Id, $g.Title, $platform, $emulator, $app, $notes)
        }
        foreach ($platform in $byPlatform.Keys) { [System.IO.File]::WriteAllText((Join-Path $lb ('Data\Platforms\' + $platform + '.xml')), ('<LaunchBox>{0}</LaunchBox>' -f $byPlatform[$platform])) }
        return [pscustomobject]@{ Root = $lb; Tp = $tp; Profiles = $profiles; Backups = (Join-Path $root 'Backups'); Playlists = (Join-Path $lb 'Data\Playlists'); Platform = (Join-Path $lb 'Data\Platforms\TeknoParrot.xml'); Arcade = (Join-Path $lb 'Data\Platforms\Arcade.xml') }
    }

    # Puts the named game IDs on the looked-after list (the platform and profile file come from the library itself).
    function Set-B8dOwned {
        param($Fixture, [string[]]$Ids)
        $games = New-Object System.Collections.Generic.List[object]
        foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Fixture.Root 'Data\Platforms') -Filter '*.xml' -File)) {
            foreach ($node in @(([xml][System.IO.File]::ReadAllText($file.FullName)).SelectNodes('/LaunchBox/Game'))) {
                if ($Ids -contains [string]$node.ID) { [void]$games.Add([pscustomobject]@{ Id = [string]$node.ID; Platform = [string]$node.Platform; ProfileFile = [System.IO.Path]::GetFileName([string]$node.ApplicationPath) }) }
            }
        }
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $Fixture.Root -BackupRoot $Fixture.Backups -Games @($games.ToArray()))
    }

    function Get-B8dHashes {
        param([string]$Root)
        $map = [ordered]@{}
        foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -File | Sort-Object FullName)) { $map[$f.FullName.Substring($Root.Length)] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash }
        return $map
    }
}

Describe 'S4: no platform question for steps that only touch games TeknoParrot Manager looks after' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-TpmText {}
    }

    It 'the platforms come from the looked-after list and from what TeknoParrot is linked to in LaunchBox, and nothing is asked' {
        # Mutation: ask the question again, or read only the list -> a game on the other platform is skipped or the user is asked "1 Arcade, 2 TeknoParrot" again.
        Mock Read-TpmChoice { throw 'The step must not ask a platform question.' }
        $fx = New-B8dFixture -Games @(
            @{ Id = 'g1'; Title = 'One'; Code = 'One' },
            @{ Id = 'g2'; Title = 'Two'; Code = 'Two'; Platform = 'Arcade' })
        Set-B8dOwned -Fixture $fx -Ids @('g2')
        $names = @(Get-TpmLaunchBoxStepPlatforms -LbRoot $fx.Root)
        ($names | Sort-Object) -join ',' | Should -BeExactly 'Arcade,TeknoParrot'
        Should -Invoke Read-TpmChoice -Times 0 -Exactly
    }

    It 'a platform name that is not a safe file name is left out, so it can never reach a file path' {
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        $emu = Join-Path $fx.Root 'Data\Emulators.xml'
        [System.IO.File]::WriteAllText($emu, ([System.IO.File]::ReadAllText($emu).Replace('</LaunchBox>', '<EmulatorPlatform><Emulator>emu-1</Emulator><Platform>..\Evil</Platform></EmulatorPlatform></LaunchBox>')))
        (@(Get-TpmLaunchBoxLookedAfterPlatforms -LbRoot $fx.Root -BackupRoot $fx.Backups) | Sort-Object) -join ',' | Should -BeExactly 'Arcade,TeknoParrot'
    }

    It 'the version step keeps its own question, and answering B goes back' {
        Mock Read-TpmChoice { 'B' }
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        @(Get-TpmLaunchBoxStepPlatforms -LbRoot $fx.Root -Ask).Count | Should -Be 0
        Should -Invoke Read-TpmChoice -Times 1 -Exactly
    }

    It 'a list that cannot be read says so and gives no platforms' {
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        Set-B8dOwned -Fixture $fx -Ids @('g1')
        [System.IO.File]::WriteAllText((Get-TpmLaunchBoxOwnedPath -LbRoot $fx.Root -BackupRoot $fx.Backups), '{ not json')
        Mock Get-TpmLaunchBoxBackupRoot { $fx.Backups }
        @(Get-TpmLaunchBoxStepPlatforms -LbRoot $fx.Root).Count | Should -Be 0
        Should -Invoke Write-TpmText -Times 1 -Exactly -ParameterFilter { $Text -like '*could not be read*' }
    }

    It 'answering No to the adoption question leaves a list that can still be read' {
        # Mutation: pass a null game list through -> a blank entry is saved and the list can never be read again (found on PowerShell 7).
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games $null -How 'Adopted' -AdoptAskedCount 1)
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @($owned.Games).Count | Should -Be 0
        $owned.AdoptAskedCount | Should -Be 1
    }
}

Describe 'S3: the LaunchBox step says when LaunchBox is out of step' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'says how many games are out of step, reads only, and writes nothing' {
        # Mutation: no status line -> a user who moved a game never learns that LaunchBox is out of step.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One'; App = '..\Old\UserProfiles\One.xml' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two'; NoGameFile = $true })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        $script:b8dRoot = $fx.Root
        Mock Get-TpmSavedLaunchBoxFolder { $script:b8dRoot }
        Mock Get-TpmLaunchBoxBackupRoot { $fx.Backups }
        $before = Get-B8dHashes -Root (Split-Path $fx.Root -Parent)
        $line = Get-TpmLaunchBoxStatusLine -UserProfilesDir $fx.Profiles -TpRoot $fx.Tp
        $line | Should -BeLike 'LaunchBox is out of step: 1 game to update and 1 game not ready to play. Choose S or G below*'
        (Get-B8dHashes -Root (Split-Path $fx.Root -Parent)).Count | Should -Be $before.Count
        foreach ($key in $before.Keys) { (Get-B8dHashes -Root (Split-Path $fx.Root -Parent))[$key] | Should -BeExactly $before[$key] }
    }

    It 'says nothing when nothing would change, when no list exists, and when the list cannot be read' {
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        $script:b8dRoot = $fx.Root
        Mock Get-TpmSavedLaunchBoxFolder { $script:b8dRoot }
        Mock Get-TpmLaunchBoxBackupRoot { $fx.Backups }
        Get-TpmLaunchBoxStatusLine -UserProfilesDir $fx.Profiles -TpRoot $fx.Tp | Should -BeExactly ''
        Set-B8dOwned -Fixture $fx -Ids @('g1')
        # A year and developer to fill in are "to change" for the details step, so run it once and the step is back in step.
        $fixed = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        ($fixed.Outcome + " " + ($fixed.Errors -join "; ")) | Should -BeExactly "SAVED "
        Get-TpmLaunchBoxStatusLine -UserProfilesDir $fx.Profiles -TpRoot $fx.Tp | Should -BeExactly ''
        [System.IO.File]::WriteAllText((Get-TpmLaunchBoxOwnedPath -LbRoot $fx.Root -BackupRoot $fx.Backups), '{ not json')
        Get-TpmLaunchBoxStatusLine -UserProfilesDir $fx.Profiles -TpRoot $fx.Tp | Should -BeExactly ''
    }

    It 'says nothing when no LaunchBox folder is saved' {
        Mock Get-TpmSavedLaunchBoxFolder { '' }
        Get-TpmLaunchBoxStatusLine -UserProfilesDir $TestDrive | Should -BeExactly ''
    }
}
