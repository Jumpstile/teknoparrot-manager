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
            }
            $hardware = if ($g.Hardware) { [string]$g.Hardware } else { 'Namco Super System 23' }
            [System.IO.File]::WriteAllText((Join-Path $tp ('Metadata\' + $g.Code + '.json')), ('{{"game_name":"{0}","platform":"{1}","release_year":"2004"}}' -f $g.Title, $hardware))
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
    function Invoke-B8dEnrich {
        param($Fixture, [switch]$PlanOnly, [string[]]$Platforms = @('TeknoParrot'))
        $r = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $Fixture.Profiles -LbRoot $Fixture.Root -PlatformNames $Platforms -BackupRoot $Fixture.Backups -TpRoot $Fixture.Tp -PlanOnly:$PlanOnly
        if ($r.Outcome -eq 'FAILED') { throw ('LaunchBox step failed: ' + ($r.Errors -join '; ')) }
        return $r
    }
    function Get-B8dPlaylistIds {
        param($Fixture, [string]$Name)
        $path = Join-Path $Fixture.Playlists ('TeknoParrot ' + $Name + '.xml')
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        return @(([xml][System.IO.File]::ReadAllText($path)).SelectNodes('/LaunchBox/PlaylistGame/GameId') | ForEach-Object { $_.InnerText })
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

Describe '#421: playlists keep what the user put there and only hold games TeknoParrot Manager looks after' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'the light gun playlist holds games from both platforms' {
        # Mutation: build groups from one platform only -> a user who picked Arcade loses the TeknoParrot light gun games from the list.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'Gun One'; Code = 'GunOne'; Gun = $true }, @{ Id = 'g2'; Title = 'Gun Two'; Code = 'GunTwo'; Gun = $true; Platform = 'Arcade' })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        [void](Invoke-B8dEnrich -Fixture $fx -Platforms @(Get-TpmLaunchBoxLookedAfterPlatforms -LbRoot $fx.Root -BackupRoot $fx.Backups))
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Light gun games' | Sort-Object) -join ',' | Should -BeExactly 'g1,g2'
    }

    It 'a row the user added to a TeknoParrot Manager playlist is still there after the next run, in front of the Manager rows' {
        # Mutation: wipe every PlaylistGame -> the games the user dragged in are gone.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        [void](Invoke-B8dEnrich -Fixture $fx)
        $file = Join-Path $fx.Playlists 'TeknoParrot Namco Super System 23.xml'
        $text = [System.IO.File]::ReadAllText($file)
        $mineRow = '<PlaylistGame><GameId>user-x</GameId><GameTitle>My own game</GameTitle><GameFileName>x.exe</GameFileName><GamePlatform>PC</GamePlatform><ManualOrder>7</ManualOrder></PlaylistGame>'
        [System.IO.File]::WriteAllText($file, $text.Replace('</Playlist>', '</Playlist>' + $mineRow))
        $platform = [System.IO.File]::ReadAllText($fx.Platform)
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'Three.xml'), ([System.IO.File]::ReadAllText((Join-Path $fx.Profiles 'One.xml'))))
        [System.IO.File]::WriteAllText((Join-Path $fx.Tp 'Metadata\Three.json'), ([System.IO.File]::ReadAllText((Join-Path $fx.Tp 'Metadata\One.json')).Replace('One', 'Three')))
        [System.IO.File]::WriteAllText($fx.Platform, $platform.Replace('</LaunchBox>', '<Game><ID>g3</ID><Title>Three</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\Three.xml</ApplicationPath></Game></LaunchBox>'))
        Set-B8dOwned -Fixture $fx -Ids @('g3')
        $preview = Invoke-B8dEnrich -Fixture $fx -PlanOnly
        (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n") | Should -Match 'your 1 added by hand stay'
        $w = Invoke-B8dEnrich -Fixture $fx
        $w.Outcome | Should -BeExactly 'SAVED'
        $ids = @(Get-B8dPlaylistIds -Fixture $fx -Name 'Namco Super System 23')
        $ids[0] | Should -BeExactly 'user-x'
        ($ids[1..3] | Sort-Object) -join ',' | Should -BeExactly 'g1,g2,g3'
        $row = ([xml][System.IO.File]::ReadAllText($file)).SelectSingleNode("/LaunchBox/PlaylistGame[GameId='user-x']")
        $row.ManualOrder | Should -BeExactly '7'
    }

    It 'a playlist whose games are gone is removed, one game left is not enough for a hardware playlist, and a playlist the user made is never touched' {
        # Mutation: only visit the lists that have games -> a stale playlist keeps rows for games that are gone, or a one-game playlist clutters LaunchBox.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One'; Gun = $true }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two'; Gun = $true })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        [void](Invoke-B8dEnrich -Fixture $fx)
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Light gun games').Count | Should -Be 2
        $mine = Join-Path $fx.Playlists 'Mine.xml'
        [System.IO.File]::WriteAllText($mine, '<LaunchBox><Playlist><PlaylistId>mine</PlaylistId><Name>Mine</Name><Notes>my picks</Notes></Playlist><PlaylistGame><GameId>g1</GameId></PlaylistGame></LaunchBox>')
        $mineHash = (Get-FileHash -LiteralPath $mine).Hash
        # g2 leaves LaunchBox: one game is left in each playlist.
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        [void]$doc.DocumentElement.RemoveChild($doc.SelectSingleNode("/LaunchBox/Game[ID='g2']"))
        $doc.Save($fx.Platform)
        $preview = Invoke-B8dEnrich -Fixture $fx -PlanOnly
        $lines = @(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n"
        $lines | Should -Match 'Playlist TeknoParrot Namco Super System 23: will be removed. Its games stay in LaunchBox\.'
        $lines | Should -Not -Match 'Light gun games: will be removed'
        $w = Invoke-B8dEnrich -Fixture $fx
        $w.Outcome | Should -BeExactly 'SAVED'
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Namco Super System 23.xml') | Should -BeFalse
        @(Get-B8dPlaylistIds -Fixture $fx -Name 'Light gun games') | Should -Be @('g1')
        # Both games gone: the light gun playlist goes too.
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        [void]$doc.DocumentElement.RemoveChild($doc.SelectSingleNode("/LaunchBox/Game[ID='g1']"))
        $doc.Save($fx.Platform)
        $last = Invoke-B8dEnrich -Fixture $fx
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Light gun games.xml') | Should -BeFalse
        (Get-FileHash -LiteralPath $mine).Hash | Should -BeExactly $mineHash
    }

    It 'an entry that is not looked after is taken out of TeknoParrot Manager playlists and never put in, and its old Needs setup note goes' {
        # Mutation: put every TeknoParrot entry in the lists -> entries the user made or imported land in playlists and get notes.
        $fx = New-B8dFixture -Games @(
            @{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' },
            @{ Id = 'g3'; Title = 'Imported'; Code = 'Three'; NoGameFile = $true; Notes = 'My own words' })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        $three = $doc.SelectSingleNode("/LaunchBox/Game[ID='g3']")
        [void](Update-TpmLaunchBoxSetupNote -Node $three -Problems @('The game file was not found.'))
        $doc.Save($fx.Platform)
        $preview = Invoke-B8dEnrich -Fixture $fx -PlanOnly
        (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n") | Should -Match 'Imported: its Needs setup note will be taken out'
        $w = Invoke-B8dEnrich -Fixture $fx
        $w.Outcome | Should -BeExactly 'SAVED'
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Needs setup') | Should -BeNullOrEmpty
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Namco Super System 23' | Sort-Object) -join ',' | Should -BeExactly 'g1,g2'
        $notes = [string](([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode("/LaunchBox/Game[ID='g3']/Notes").InnerText)
        $notes | Should -BeExactly 'My own words'
        # Old rows for the imported entry are taken out of a Manager playlist, and the preview says so.
        $file = Join-Path $fx.Playlists 'TeknoParrot Namco Super System 23.xml'
        [System.IO.File]::WriteAllText($file, [System.IO.File]::ReadAllText($file).Replace('</LaunchBox>', '<PlaylistGame><GameId>g3</GameId><GameTitle>Imported</GameTitle><ManualOrder>5</ManualOrder></PlaylistGame></LaunchBox>'))
        $again = Invoke-B8dEnrich -Fixture $fx -PlanOnly
        (@(Format-TpmLaunchBoxEnrichLine -Plan $again.EnrichPlan) -join "`n") | Should -Match 'Taken out of TeknoParrot playlists: entries that do not belong in them \(1\)'
        [void](Invoke-B8dEnrich -Fixture $fx)
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Namco Super System 23' | Sort-Object) -join ',' | Should -BeExactly 'g1,g2'
    }

    It 'a check that could not run leaves the Needs setup playlist alone' {
        # Mutation: treat "not checked" as "nobody needs setup" -> the playlist is deleted because a folder was missing.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One'; NoGameFile = $true }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        [void](Invoke-B8dEnrich -Fixture $fx)
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Needs setup') | Should -Be @('g1')
        $r = Invoke-TpmLaunchBoxEnrich -UserProfilesDir (Join-Path $fx.Root 'no-such-folder') -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -PlanOnly
        @($r.EnrichPlan.Changes | Where-Object { $_.Kind -eq 'PlaylistRemoved' }).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Needs setup.xml') | Should -BeTrue
    }
}

Describe '#423: keep LaunchBox in step, and offer to remove games whose TeknoParrot profile is gone' {
    BeforeAll {
        function Invoke-B8dSync {
            param($Fixture, [switch]$PlanOnly, [switch]$WithRemovals)
            # A write that removes games carries the list the preview showed, as the screen does when the player says Y.
            $approved = $null
            if ($WithRemovals -and -not $PlanOnly) {
                $preview = Invoke-B8dSync -Fixture $Fixture -PlanOnly -WithRemovals
                $approved = @(if ($preview.PSObject.Properties['ChangePlan']) { $preview.ChangePlan.Gone | ForEach-Object { $_.Key } })
            }
            return (Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $Fixture.Profiles -LbRoot $Fixture.Root -PlatformNames @('TeknoParrot') -BackupRoot $Fixture.Backups -TpRoot $Fixture.Tp -PlanOnly:$PlanOnly -WithRemovals:$WithRemovals -ApprovedRemovals $approved)
        }
        function Get-B8dGameIds {
            param($Fixture)
            return @(([xml][System.IO.File]::ReadAllText($Fixture.Platform)).SelectNodes('/LaunchBox/Game/ID') | ForEach-Object { $_.InnerText } | Sort-Object)
        }
        # Three games in one hardware family; Gone has no profile in the TeknoParrot folder. Related rows sit beside the entries.
        function New-B8dGoneFixture {
            $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' }, @{ Id = 'g3'; Title = 'Gone'; Code = 'Gone'; NoProfile = $true }, @{ Id = 'u1'; Title = 'Mine'; Code = 'Mine'; NoProfile = $true })
            $related = '<AlternateName><GameID>g3</GameID><Name>Gone alt</Name><Region>World</Region></AlternateName><GameControllerSupport><ControllerId>c1</ControllerId><GameId>g3</GameId><SupportLevel>Full</SupportLevel></GameControllerSupport><AlternateName><GameID>g1</GameID><Name>One alt</Name><Region>World</Region></AlternateName>'
            [System.IO.File]::WriteAllText($fx.Platform, ([System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', $related + '</LaunchBox>')))
            Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2', 'g3')
            return $fx
        }
        # The Gone fixture without the unlisted entry, plus Late: a looked-after game whose profile is there now and can be taken away later.
        function New-B8dLateFixture {
            $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' }, @{ Id = 'g3'; Title = 'Gone'; Code = 'Gone'; NoProfile = $true }, @{ Id = 'g4'; Title = 'Late'; Code = 'Late' })
            Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2', 'g3', 'g4')
            return $fx
        }
    }
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'a game whose profile is gone is listed, and removed only when removals are asked for, with its related rows and its Manager playlist rows' {
        # Mutation: remove the entry only, or remove without being asked -> stray rows stay behind, or a game vanishes without a yes.
        $fx = New-B8dGoneFixture
        [void](Invoke-TpmLaunchBoxEnrich -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp)
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Namco Super System 23' | Sort-Object) -join ',' | Should -BeExactly 'g1,g2,g3'
        $mine = Join-Path $fx.Playlists 'My picks.xml'
        [System.IO.File]::WriteAllText($mine, '<LaunchBox><Playlist><PlaylistId>p</PlaylistId><Name>My picks</Name><Notes>mine</Notes></Playlist><PlaylistGame><GameId>g3</GameId><GameTitle>Gone</GameTitle></PlaylistGame></LaunchBox>')
        $mineHash = (Get-FileHash -LiteralPath $mine).Hash
        $platformHash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $preview = Invoke-B8dSync -Fixture $fx -PlanOnly
        $preview.ChangePlan.Gone.Count | Should -Be 1
        (@(Format-TpmLaunchBoxSyncLine -Plan $preview.ChangePlan) -join "`n") | Should -Match 'Gone from TeknoParrot: Gone \[TeknoParrot\]\. Its TeknoParrot profile is missing\. Also listed in your playlists: My picks\.'
        # Written without asking for removals: the game stays.
        $w = Invoke-B8dSync -Fixture $fx
        (Get-B8dGameIds -Fixture $fx) -join ',' | Should -BeExactly 'g1,g2,g3,u1'
        $asked = Invoke-B8dSync -Fixture $fx -PlanOnly -WithRemovals
        (@(Format-TpmLaunchBoxSyncLine -Plan $asked.ChangePlan) -join "`n") | Should -Match 'Remove Gone \[TeknoParrot\] from LaunchBox: its TeknoParrot profile Gone.xml is missing. Its pictures stay.'
        (Format-TpmLaunchBoxSyncTitle -Plan $asked.ChangePlan -Preview) | Should -Match '1 removed'
        $r = Invoke-B8dSync -Fixture $fx -WithRemovals
        $r.Outcome | Should -BeExactly 'SAVED'
        $r.BackupVerified | Should -BeTrue
        (Get-B8dGameIds -Fixture $fx) -join ',' | Should -BeExactly 'g1,g2,u1'
        $text = [System.IO.File]::ReadAllText($fx.Platform)
        $text | Should -Not -Match 'Gone alt'
        $text | Should -Not -Match '<GameId>g3</GameId>'
        $text | Should -Match 'One alt'
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Namco Super System 23' | Sort-Object) -join ',' | Should -BeExactly 'g1,g2'
        (Get-FileHash -LiteralPath $mine).Hash | Should -BeExactly $mineHash
    }

    It 'an entry TeknoParrot Manager does not look after is never moved, renamed or offered for removal' {
        # Mutation: look at every TeknoParrot-emulator entry -> an entry the user made or imported is offered for removal.
        $fx = New-B8dGoneFixture
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups) -WithRemovals
        @($plan.Gone | ForEach-Object { $_.Id }) | Should -Be @('g3')
        $none = New-TpmLaunchBoxSyncPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -WithRemovals
        @($none.Gone).Count | Should -Be 0
        $none.Plans[0].Changed | Should -BeFalse
    }

    It 'a game with its profile but no game file is not offered for removal, and a game with versions grouped under it is never removed' {
        # Mutation: treat a missing game file as a removed game -> a game on an unplugged drive disappears from LaunchBox.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'No file'; Code = 'NoFile'; NoGameFile = $true }, @{ Id = 'g2'; Title = 'Grouped'; Code = 'Grouped'; NoProfile = $true }, @{ Id = 'g3'; Title = 'Fine'; Code = 'Fine' })
        [System.IO.File]::WriteAllText($fx.Platform, ([System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', '<AdditionalApplication><GameID>g2</GameID><EmulatorId>emu-1</EmulatorId><Name>Other version</Name><ApplicationPath>..\TP\UserProfiles\Fine.xml</ApplicationPath></AdditionalApplication></LaunchBox>')))
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2', 'g3')
        $plan = Invoke-B8dSync -Fixture $fx -PlanOnly -WithRemovals
        @($plan.ChangePlan.Gone).Count | Should -Be 0
        @($plan.ChangePlan.Kept) | Should -Contain 'Grouped'
    }

    It 'when most looked-after games have no profile it stops, offers no removal and writes nothing' {
        # Mutation: offer removal when the folder looks wrong -> pointing Manager at an old TeknoParrot folder empties LaunchBox.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two'; NoProfile = $true }, @{ Id = 'g3'; Title = 'Three'; Code = 'Three'; NoProfile = $true }, @{ Id = 'g4'; Title = 'Four'; Code = 'Four'; NoProfile = $true })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2', 'g3', 'g4')
        $before = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $r = Invoke-B8dSync -Fixture $fx -WithRemovals
        $r.Outcome | Should -BeExactly 'NO_CHANGES'
        $r.ChangePlan.Blocked | Should -Match 'TeknoParrot folder in use'
        @($r.ChangePlan.Gone).Count | Should -Be 0
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $before
    }

    It 'a list that cannot be read removes nothing and says so' {
        $fx = New-B8dGoneFixture
        [System.IO.File]::WriteAllText((Get-TpmLaunchBoxOwnedPath -LbRoot $fx.Root -BackupRoot $fx.Backups), '{ not json')
        $before = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $r = Invoke-B8dSync -Fixture $fx -WithRemovals
        $r.Outcome | Should -BeExactly 'FAILED'
        ($r.Errors -join ' ') | Should -Match 'could not be read'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $before
    }

    It 'Restore after a removal brings the entry back, and it is looked after again' {
        $fx = New-B8dGoneFixture
        $before = (Get-FileHash -LiteralPath $fx.Platform).Hash
        (Invoke-B8dSync -Fixture $fx -WithRemovals).Outcome | Should -BeExactly 'SAVED'
        Mock Read-TpmChoice { '1' }
        Mock Read-TpmYesNo { 'Y' }
        Mock Write-Host {}
        $undo = Invoke-RestoreLaunchBoxBackup -lbRoot $fx.Root -BackupRoot $fx.Backups
        $undo.Outcome | Should -BeExactly 'SAVED'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $before
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        $node = ([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode("/LaunchBox/Game[ID='g3']")
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $node) | Should -BeTrue
    }

    It 'removes only the games in the list the player approved: a game that lost its profile afterwards stays, an empty list removes nothing, and no list refuses the write' {
        # Mutation: take -ApprovedRemovals out of the removal, or let a write with -WithRemovals and no list go ahead -> every game whose profile is missing goes, including Late, which was never in the preview.
        $fx = New-B8dLateFixture
        $approved = @((Invoke-B8dSync -Fixture $fx -PlanOnly -WithRemovals).ChangePlan.Gone | ForEach-Object { $_.Key })
        $approved | Should -Be @('TeknoParrot|g3')
        Remove-Item -LiteralPath (Join-Path $fx.Profiles 'Late.xml') -Force
        $before = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $refused = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -WithRemovals
        $refused.Outcome | Should -BeExactly 'FAILED'
        ($refused.Errors -join ' ') | Should -Match 'list of games the player approved'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $before
        $none = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -WithRemovals -ApprovedRemovals @()
        $none.Outcome | Should -BeExactly 'NO_CHANGES'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $before
        $r = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -WithRemovals -ApprovedRemovals $approved
        $r.Outcome | Should -BeExactly 'SAVED'
        (Get-B8dGameIds -Fixture $fx) -join ',' | Should -BeExactly 'g1,g2,g4'
        (Format-TpmLaunchBoxSyncTitle -Plan $r.ChangePlan) | Should -Match '1 removed'
        (@(Format-TpmLaunchBoxSyncLine -Plan $r.ChangePlan) -join "`n") | Should -Match 'Gone from TeknoParrot: Late \[TeknoParrot\]'
    }

    It 'a summary with no removals does not invent zero-count steps' {
        # Mutation: keep "fix the location for 0 games, rename 0 games" -> the summary reads as untrue.
        $plan = [pscustomobject]@{ Moved = @(1, 2); Renamed = @(); Gone = @(); Kept = @(); Blocked = $null }
        Format-TpmLaunchBoxSyncTitle -Plan $plan -Summary | Should -BeExactly 'Fix the location for 2 games. No entries will be removed.'
        $removal = [pscustomobject]@{ Moved = @(); Renamed = @(); Gone = @([pscustomobject]@{ Removing = $true }); Kept = @(); Blocked = $null }
        Format-TpmLaunchBoxSyncTitle -Plan $removal -Summary | Should -BeExactly 'Remove 1 game from LaunchBox.'
    }

    Context 'the screen' {
        BeforeEach {
            Mock Write-TpmText {}
            Mock Write-Host {}
            Mock Write-TpmLaunchBoxResult {}
            Mock Write-TpmLaunchBoxPlan {}
            Mock Write-TpmLaunchBoxWriteNotice {}
            Mock Show-TpmDetailBlocks {}
            Mock Get-TpmLaunchBoxBackupRoot { if ($BackupRoot) { $BackupRoot } else { $script:B8dBackups } }
            Mock Read-TpmChoice { 'S' }
            Mock Read-TpmYesNo { if ($Prompt -like 'Remove these*') { $script:B8dRemoveAnswer } elseif ($Prompt -like 'Let TeknoParrot Manager look after*') { 'N' } else { 'Y' } }
        }

        It 'asks the removal question with No as the default, and No removes nothing' {
            # Mutation: default the removal question to Yes, or ignore the answer -> a game is removed by pressing Enter.
            $fx = New-B8dGoneFixture
            $script:B8dRemoveAnswer = 'N'; $script:B8dBackups = $fx.Backups
            Invoke-TpmLaunchBoxChangeStep -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -TpRoot $fx.Tp
            Should -Invoke Read-TpmYesNo -Times 1 -Exactly -ParameterFilter { $Prompt -like 'Remove these 1 game from LaunchBox?*' -and $Default -eq 'N' }
            (Get-B8dGameIds -Fixture $fx) -join ',' | Should -BeExactly 'g1,g2,g3,u1'
        }

        It 'Yes removes the game after the usual backup question' {
            $fx = New-B8dGoneFixture
            $script:B8dRemoveAnswer = 'Y'; $script:B8dBackups = $fx.Backups
            Invoke-TpmLaunchBoxChangeStep -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -TpRoot $fx.Tp
            (Get-B8dGameIds -Fixture $fx) -join ',' | Should -BeExactly 'g1,g2,u1'
        }

        It 'removes only the games shown in the preview: a game whose profile goes missing while the questions wait stays, and the player is told' {
            # Mutation: take -ApprovedRemovals out of the write call -> the game that lost its profile after the preview is removed with the one the player approved.
            $fx = New-B8dLateFixture
            $script:B8dRemoveAnswer = 'Y'; $script:B8dBackups = $fx.Backups; $script:B8dLateProfile = Join-Path $fx.Profiles 'Late.xml'
            Mock Wait-TpmForProcessClose { Remove-Item -LiteralPath $script:B8dLateProfile -Force -ErrorAction SilentlyContinue; $true }
            Invoke-TpmLaunchBoxChangeStep -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -TpRoot $fx.Tp
            (Get-B8dGameIds -Fixture $fx) -join ',' | Should -BeExactly 'g1,g2,g4'
            Should -Invoke Write-TpmText -Times 1 -Exactly -ParameterFilter { $Text -like 'More games lost their TeknoParrot profile after the preview (1 game).*' }
        }
    }
}

Describe '#424: pictures never double up, only for games TeknoParrot Manager looks after, and only with LaunchBox closed' {
    BeforeAll {
        # A library with the games in -Titles (code = title without spaces), a picture folder holding "<Title>.png" for each, and the LaunchBox Images tree.
        function New-B8dPictureFixture {
            param([string[]]$Titles, [string[]]$NotOwned = @())
            $games = @($Titles | ForEach-Object { $n = [array]::IndexOf($Titles, $_) + 1; @{ Id = ('p' + $n); Title = $_; Code = ('Pic' + $n) } })
            $fx = New-B8dFixture -Games $games
            $owned = @($games | Where-Object { $NotOwned -notcontains $_.Title } | ForEach-Object { $_.Id })
            Set-B8dOwned -Fixture $fx -Ids $owned
            $pics = Join-Path (Split-Path $fx.Root -Parent) 'MyPictures'
            [void][System.IO.Directory]::CreateDirectory($pics)
            foreach ($t in $Titles) { [System.IO.File]::WriteAllBytes((Join-Path $pics (($t -replace '[:'']', '_') + '.png')), [byte[]](1, 2, 3, $t.Length)) }
            $kindDir = Join-Path $fx.Root 'Images\TeknoParrot\Clear Logo'
            return [pscustomobject]@{ Fx = $fx; Pics = $pics; KindDir = $kindDir; Owned = (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups) }
        }
        function Get-B8dPicturePlan {
            param($P, [switch]$Replace)
            return (Get-TpmLaunchBoxMediaPlan -lbRoot $P.Fx.Root -userProfilesDir $P.Fx.Profiles -imageFolder $P.Pics -platformNames @('TeknoParrot') -Kind ClearLogo -ReplaceExisting:$Replace -Owned $P.Owned)
        }
    }
    BeforeEach { Mock Write-Log {} }

    It 'a picture LaunchBox keeps in a region folder counts as "already has one", even when the user chose to replace' {
        # Mutation: look only in the kind folder -> LaunchBox gets a second logo next to the one it already shows from the Europe folder.
        $p = New-B8dPictureFixture -Titles @('Alpha Game')
        $region = Join-Path $p.KindDir 'Europe'
        [void][System.IO.Directory]::CreateDirectory($region)
        $file = Join-Path $region 'Alpha Game-01.png'
        [System.IO.File]::WriteAllBytes($file, [byte[]](9, 9))
        $hash = (Get-FileHash -LiteralPath $file).Hash
        $plan = Get-B8dPicturePlan -P $p
        @($plan.Exact).Count | Should -Be 0
        @($plan.Existing).Count | Should -Be 1
        $plan.Existing[0].Region | Should -BeExactly 'Europe'
        $again = Get-B8dPicturePlan -P $p -Replace
        @($again.Exact).Count | Should -Be 0
        $again.Existing[0].Region | Should -BeExactly 'Europe'
        (Get-FileHash -LiteralPath $file).Hash | Should -BeExactly $hash
        Test-Path -LiteralPath (Join-Path $p.KindDir 'Alpha Game-01.png') | Should -BeFalse
    }

    It 'a top-level "-02" with no "-01" counts as a picture, and a name with a colon or apostrophe finds its underscore file' {
        # Mutation: only look for "-01", or compare the raw title -> a second logo is added, or "Let's Go: Jungle" never finds its picture.
        $p = New-B8dPictureFixture -Titles @('Beta Game', "Let's Go: Jungle")
        [void][System.IO.Directory]::CreateDirectory($p.KindDir)
        [System.IO.File]::WriteAllBytes((Join-Path $p.KindDir 'Beta Game-02.png'), [byte[]](7))
        [System.IO.File]::WriteAllBytes((Join-Path $p.KindDir 'Let_s Go_ Jungle-01.jpg'), [byte[]](8))
        $plan = Get-B8dPicturePlan -P $p
        @($plan.Existing | ForEach-Object { $_.Game.Title } | Sort-Object) | Should -Be @("Beta Game", "Let's Go: Jungle")
        @($plan.Exact).Count | Should -Be 0
        $replace = Get-B8dPicturePlan -P $p -Replace
        @($replace.Exact | ForEach-Object { $_.Game.Title }) | Should -Be @("Let's Go: Jungle")   # only a top-level "-01" is ever replaced
        @($replace.Existing | ForEach-Object { $_.Game.Title }) | Should -Be @("Beta Game")
    }

    It 'a top-level "-01" is still replaced when the user chose replace' {
        $p = New-B8dPictureFixture -Titles @('Gamma Game')
        [void][System.IO.Directory]::CreateDirectory($p.KindDir)
        [System.IO.File]::WriteAllBytes((Join-Path $p.KindDir 'Gamma Game-01.png'), [byte[]](4))
        @((Get-B8dPicturePlan -P $p).Exact).Count | Should -Be 0
        $plan = Get-B8dPicturePlan -P $p -Replace
        @($plan.Exact).Count | Should -Be 1
        $plan.Exact[0].Replaces | Should -BeLike '*Gamma Game-01.png'
    }

    It 'an entry TeknoParrot Manager does not look after gets no picture' {
        # Mutation: drop the looked-after check -> pictures land on entries the user made or imported.
        $p = New-B8dPictureFixture -Titles @('Delta Game', 'Imported Game') -NotOwned @('Imported Game')
        $plan = Get-B8dPicturePlan -P $p
        $plan.GameCount | Should -Be 1
        @($plan.Exact | ForEach-Object { $_.Game.Title }) | Should -Be @('Delta Game')
    }

    Context 'the screen' {
        BeforeEach {
            Mock Write-TpmText {}
            Mock Write-TpmOutcome {}
            Mock Show-TpmDetailBlocks {}
            Mock Read-TpmChoice { if ($Prompt -like '*Choice*') { 'I' } else { '1' } }
            Mock Read-TpmYesNo { 'Y' }
            Mock Get-TpmLbMediaImportsRoot { Join-Path $script:B8dPic.Fx.Root '..\Imports' }
            Mock Get-TpmLaunchBoxBackupRoot { if ($BackupRoot) { $BackupRoot } else { $script:B8dPic.Fx.Backups } }
            Mock Read-PathWithBrowse { $script:B8dPic.Pics }
        }

        It 'copies nothing while LaunchBox is still open, and copies once it is closed' {
            # Mutation: skip the wait -> a picture is replaced while LaunchBox holds it open.
            $script:B8dPic = New-B8dPictureFixture -Titles @('Epsilon Game')
            $copied = Join-Path $script:B8dPic.KindDir 'Epsilon Game-01.png'
            Mock Wait-TpmForProcessClose { $false }
            Invoke-TpmLaunchBoxMediaStep -lbRoot $script:B8dPic.Fx.Root -userProfilesDir $script:B8dPic.Fx.Profiles
            Should -Invoke Wait-TpmForProcessClose -Times 1 -Exactly
            Test-Path -LiteralPath $copied | Should -BeFalse
            Mock Wait-TpmForProcessClose { $true }
            Invoke-TpmLaunchBoxMediaStep -lbRoot $script:B8dPic.Fx.Root -userProfilesDir $script:B8dPic.Fx.Profiles
            Test-Path -LiteralPath $copied | Should -BeTrue
        }

        It 'asks for the folder with Browse and no platform question' {
            $script:B8dPic = New-B8dPictureFixture -Titles @('Zeta Game')
            Mock Wait-TpmForProcessClose { $true }
            Invoke-TpmLaunchBoxMediaStep -lbRoot $script:B8dPic.Fx.Root -userProfilesDir $script:B8dPic.Fx.Profiles
            Should -Invoke Read-PathWithBrowse -Times 1 -Exactly -ParameterFilter { $Mode -eq 'Folder' }
            Should -Invoke Read-TpmChoice -Times 0 -Exactly -ParameterFilter { $Prompt -like '*Platform*' }
        }
    }
}

Describe '#425: Needs setup uses the same reasons as Library Health, and a check that could not run never says "ready"' {
    BeforeAll {
        # Writes a profile with a game file (unless -NoFile), and optional second-game-file and PostgreSQL settings.
        function New-B8dReadinessProfile {
            param($Fx, [string]$Code, [switch]$NoFile, [switch]$TwoExe, [switch]$NeedsPostgres, [string]$Folder = '')
            $dir = if ($Folder) { $Folder } else { Join-Path (Join-Path (Split-Path $Fx.Root -Parent) 'Games') $Code }
            [void][System.IO.Directory]::CreateDirectory($dir)
            $exe = Join-Path $dir ($Code + '.zip')
            if (-not $NoFile) { [System.IO.File]::WriteAllText($exe, 'x') }
            $two = if ($TwoExe) { '<HasTwoExecutables>true</HasTwoExecutables><GamePath2></GamePath2>' } else { '' }
            $pg = if ($NeedsPostgres) { '<ConfigValues><FieldInformation><CategoryName>Postgres</CategoryName><FieldName>DbName</FieldName><FieldValue></FieldValue></FieldInformation></ConfigValues>' } else { '' }
            [System.IO.File]::WriteAllText((Join-Path $Fx.Profiles ($Code + '.xml')), ('<GameProfile><GameNameInternal>Game {0}</GameNameInternal><EmulatorType>TeknoParrot</EmulatorType>{1}<GamePath>{2}</GamePath>{3}</GameProfile>' -f $Code, $two, $exe, $pg))
        }
    }
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'Library Health and LaunchBox give the same answer about which games need you' {
        # Mutation: keep a separate, shorter list of reasons in the LaunchBox code -> Library Health says a game needs you while LaunchBox calls it ready.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'Ready'; Code = 'Ready' })
        $codes = @('Ready', 'NoFile', 'Second', 'BiosGap', 'BiosOk', 'Pg')
        New-B8dReadinessProfile -Fx $fx -Code 'Ready'
        New-B8dReadinessProfile -Fx $fx -Code 'NoFile' -NoFile
        New-B8dReadinessProfile -Fx $fx -Code 'Second' -TwoExe
        New-B8dReadinessProfile -Fx $fx -Code 'BiosGap'
        $okFolder = Join-Path (Split-Path $fx.Root -Parent) 'Games\BiosOk'
        [void][System.IO.Directory]::CreateDirectory($okFolder)
        [System.IO.File]::WriteAllText((Join-Path $okFolder 'qsound.zip'), 'x')
        New-B8dReadinessProfile -Fx $fx -Code 'BiosOk' -Folder $okFolder
        New-B8dReadinessProfile -Fx $fx -Code 'Pg' -NeedsPostgres
        $script:b8dGuide = @(
            [pscustomobject]@{ profile_name = 'BiosGap'; game_name = 'Bios Gap'; general_issues = 'Select BiosGap.zip. Keep qsound.zip in the same folder.' }
            [pscustomobject]@{ profile_name = 'BiosOk'; game_name = 'Bios Ok'; general_issues = 'Select BiosOk.zip. Keep qsound.zip in the same folder.' })
        Mock Read-TpmSavedGuideRows { $script:b8dGuide }
        $files = @(Get-ChildItem -LiteralPath $fx.Profiles -Filter '*.xml' | Where-Object { $codes -contains $_.BaseName })
        $valid = @($files | Where-Object { $_.BaseName -ne 'NoFile' } | ForEach-Object { $_.BaseName })
        $pgNeeded = @($files | Where-Object { $d = Read-Xml $_.FullName; (Test-GameNeedsPostgres $d) -and -not (Test-TpmPostgresSettingsComplete $d) } | ForEach-Object { $_.BaseName })
        $health = Get-TpmGameSupportSummary -ProfileFiles $files -ValidCodes $valid -PostgresNeededCodes $pgNeeded -GuideRows $script:b8dGuide
        $healthCodes = @($health.NeedsYouNames | ForEach-Object { $_ -replace '^Game ', '' } | Sort-Object)
        $problems = Get-TpmSetupProblems -ProfileFiles $files
        $lbCodes = @($problems.Keys | ForEach-Object { $name = $_; ($codes | Where-Object { $_ -ieq $name }) } | Sort-Object)
        ($lbCodes -join ',') | Should -BeExactly ($healthCodes -join ',')
        ($lbCodes -join ',') | Should -BeExactly 'BiosGap,NoFile,Pg,Second'
        ($problems['second'] -join ' ') | Should -Match 'second game file is not chosen yet'
        ($problems['biosgap'] -join ' ') | Should -Match 'qsound\.zip must be in the same folder as the game ZIP'
        ($problems['pg'] -join ' ') | Should -Match 'needs PostgreSQL\. Open Postgres setup'
    }

    It 'a startup-file check that fails keeps the note exactly as it is, and says so' {
        # Mutation: treat a failed check as "no problems" -> a correct Needs setup note is cleared and the game is called ready.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        [void](Update-TpmLaunchBoxSetupNote -Node $doc.SelectSingleNode("/LaunchBox/Game[ID='g1']") -Problems @('Needs PS2 BIOS: bios.bin is missing.'))
        $doc.Save($fx.Platform)
        $noteBefore = [string]$doc.SelectSingleNode("/LaunchBox/Game[ID='g1']/Notes").InnerText
        Mock Get-TpmMissingPrerequisites { throw 'the BIOS folder could not be read' }
        $r = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -PlanOnly
        $lines = @(Format-TpmLaunchBoxEnrichLine -Plan $r.EnrichPlan) -join "`n"
        $lines | Should -Not -Match 'is ready now'
        $lines | Should -Match 'Not checked this time, notes left as they were: One, Two'
        $w = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        [string](([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode("/LaunchBox/Game[ID='g1']/Notes").InnerText) | Should -BeExactly $noteBefore
        (Get-B8dPlaylistIds -Fixture $fx -Name 'Needs setup') | Should -Be @('g1')
    }

    It 'with no TeknoParrot profiles folder no note changes and the preview says so' {
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        Set-B8dOwned -Fixture $fx -Ids @('g1')
        $r = Invoke-TpmLaunchBoxEnrich -UserProfilesDir (Join-Path $fx.Root 'no-such-folder') -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -PlanOnly
        (@(Format-TpmLaunchBoxEnrichLine -Plan $r.EnrichPlan) -join "`n") | Should -Match 'Needs setup notes were not checked this time'
    }
}

Describe '#421: Restore brings back a playlist that was removed' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'a removed TeknoParrot Manager playlist is back, byte for byte, after Restore' {
        # Mutation: delete the playlist file without a backup -> the user cannot undo a removal.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' }, @{ Id = 'g2'; Title = 'Two'; Code = 'Two' })
        Set-B8dOwned -Fixture $fx -Ids @('g1', 'g2')
        [void](Invoke-B8dEnrich -Fixture $fx)
        $file = Join-Path $fx.Playlists 'TeknoParrot Namco Super System 23.xml'
        $hash = (Get-FileHash -LiteralPath $file).Hash
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        $base = Get-TpmLaunchBoxBackupRoot -BackupRoot $fx.Backups -LaunchBoxRoot $fx.Root
        $oldBackups = @(Get-ChildItem -LiteralPath $base -Directory | ForEach-Object { $_.Name })
        [void]$doc.DocumentElement.RemoveChild($doc.SelectSingleNode("/LaunchBox/Game[ID='g2']"))
        $doc.Save($fx.Platform)
        (Invoke-B8dEnrich -Fixture $fx).Outcome | Should -BeExactly 'SAVED'
        Test-Path -LiteralPath $file | Should -BeFalse
        $mine = @(Get-ChildItem -LiteralPath $base -Directory | ForEach-Object { $_.Name } | Where-Object { $oldBackups -notcontains $_ })
        $mine.Count | Should -Be 1
        # The player takes the top row of the list. Mutation: sort same-second backups by their random id -> the top row can be the older snapshot and the playlist does not come back.
        $script:B8dRows = @()
        Mock Read-TpmChoice { '1' }
        Mock Read-TpmYesNo { 'Y' }
        Mock Write-Host { $script:B8dRows += [string]$Object }
        $undo = Invoke-RestoreLaunchBoxBackup -lbRoot $fx.Root -BackupRoot $fx.Backups
        @($script:B8dRows | Where-Object { $_ -match '^\s+1\) ' })[0] | Should -Match ([regex]::Escape($mine[0]))
        $undo.Outcome | Should -BeExactly 'SAVED'
        (Get-FileHash -LiteralPath $file).Hash | Should -BeExactly $hash
    }

    It 'backups made one right after another are listed newest first' {
        # Mutation: name backups by the second and a random id only -> same-second backups come out in random order and the top row can be an older snapshot.
        $fx = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        $names = @()
        for ($n = 1; $n -le 8; $n++) {
            [System.IO.File]::WriteAllText($fx.Platform, ('<LaunchBox><n>{0}</n></LaunchBox>' -f $n))
            $item = [pscustomobject]@{ RelativePath = 'Data\Platforms\TeknoParrot.xml'; Before = (Get-TpmLaunchBoxFileState $fx.Platform); AfterHash = $null }
            $names += [System.IO.Path]::GetFileName([string](Backup-LaunchBoxFiles -lbRoot $fx.Root -Items @($item) -BackupRoot $fx.Backups).Path)
        }
        $script:B8dRows = @()
        Mock Read-TpmChoice { 'B' }
        Mock Write-Host { $script:B8dRows += [string]$Object }
        [void](Invoke-RestoreLaunchBoxBackup -lbRoot $fx.Root -BackupRoot $fx.Backups)
        $listed = @($script:B8dRows | Where-Object { $_ -match '^\s+\d+\) ' } | ForEach-Object { ($_ -split '\s+')[2] })
        ($listed -join '|') | Should -BeExactly ((@($names)[7..0]) -join '|')
    }

    It 'restoring into a different library never offers to delete a file it cannot show it added there' -TestCases @(@{ Same = $false }, @{ Same = $true }) {
        param($Same)
        # Mutation: treat the snapshot's creation hash as proof for any library -> the player's own copy in the other library is offered for deletion and removed.
        $one = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        $two = New-B8dFixture -Games @(@{ Id = 'g1'; Title = 'One'; Code = 'One' })
        $rel = 'Data\Platforms\Extra.xml'
        $extraOne = Join-Path $one.Root $rel
        $item = [pscustomobject]@{ RelativePath = $rel; Before = (Get-TpmLaunchBoxFileState $extraOne); AfterHash = $null }
        [System.IO.File]::WriteAllText($extraOne, '<LaunchBox />')
        $item.AfterHash = (Get-TpmLaunchBoxFileState $extraOne).Hash
        Remove-Item -LiteralPath $extraOne
        [void](Backup-LaunchBoxFiles -lbRoot $one.Root -Items @($item) -BackupRoot $one.Backups)
        $target = if ($Same) { $one } else { $two }
        $targetFile = Join-Path $target.Root $rel
        [System.IO.File]::WriteAllText($targetFile, '<LaunchBox />')
        $script:B8dPrompts = @()
        Mock Read-TpmChoice { '1' }
        Mock Read-TpmYesNo { $script:B8dPrompts += [string]$Prompt; 'Y' }
        Mock Write-Host {}
        $r = Invoke-RestoreLaunchBoxBackup -lbRoot $target.Root -BackupRoot $one.Backups
        $removeAsks = @($script:B8dPrompts | Where-Object { $_ -like 'Remove the file*' }).Count
        if ($Same) {
            $removeAsks | Should -Be 1
            Test-Path -LiteralPath $targetFile | Should -BeFalse
        } else {
            $removeAsks | Should -Be 0
            Test-Path -LiteralPath $targetFile | Should -BeTrue
            $r.Outcome | Should -BeExactly 'PARTIAL'
            @($r.KeptFiles | ForEach-Object { $_.Reason }) -join ' ' | Should -Match 'different LaunchBox folder'
        }
    }
}

Describe 'E2: a game whose startup-file emulator folder is missing is reported as not checked' {
    BeforeAll {
        $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
        $tokens = $null; $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
        $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
        if ($assignment.Count -ne 1) { throw 'E2 test expected exactly one production assignment of $EmulatorBiosRequirements.' }
        $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
        $progressModuleDirectory = Join-Path $TestDrive 'scripts'
        [void][System.IO.Directory]::CreateDirectory($progressModuleDirectory)
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    }

    It 'a cxbxr game with no cxbxr folder is listed as not checked, not left out' {
        $root = Join-Path $TestDrive 'e2-root'
        $tp = Join-Path $root 'TP'
        $gameDir = Join-Path $root 'Games\chi'
        $profiles = Join-Path $root 'Profiles'
        foreach ($dir in @($tp, $gameDir, $profiles)) { [void][System.IO.Directory]::CreateDirectory($dir) }
        $gameFile = Join-Path $gameDir 'game.exe'
        [System.IO.File]::WriteAllText($gameFile, 'x')
        $profilePath = Join-Path $profiles 'chi-test.xml'
        [System.IO.File]::WriteAllText($profilePath, ('<GameProfile><GamePath>{0}</GamePath><EmulatorType>cxbxr</EmulatorType></GameProfile>' -f $gameFile))
        $notChecked = New-Object System.Collections.Generic.List[string]
        [void](Get-TpmSetupProblems -ProfileFiles @(Get-Item -LiteralPath $profilePath) -TpRoot $tp -NotChecked $notChecked)
        $notChecked | Should -Contain 'chi-test'
    }
}
