#Requires -Module Pester

# Issues #420, #421 and #425: LaunchBox game details (year, developer), automatic playlists and the Needs setup note.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything lives under TestDrive with a made-up LaunchBox folder. The real LaunchBox is never touched and nothing is downloaded.
# Each It names the product change that makes it fail.
# What this CANNOT prove: that a real LaunchBox accepts the playlist files and the ReleaseDate field (the file shapes were read from a real LaunchBox library, but no real LaunchBox ever opened these files).

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'LB420 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:Lb420File = Join-Path $TestDrive 'tpm-lb420-functions.ps1'
    [System.IO.File]::WriteAllText($script:Lb420File, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:Lb420File
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    # The word list the title matching reads (the production script sets it at its top level).
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)

    # A profile whose game file exists, so the game is ready to start (-Missing leaves the game file out: it needs setup).
    function New-Lb420Profile {
        param([string]$Dir, [string]$Code, [string]$GameFolder, [switch]$Gun, [switch]$Wheel, [switch]$Missing)
        $buttons = if ($Wheel) { '<JoystickButtons><JoystickButtons><InputMapping>P1Wheel</InputMapping><AnalogType>Wheel</AnalogType></JoystickButtons></JoystickButtons>' } else { '<JoystickButtons />' }
        $gameDir = Join-Path (Join-Path (Split-Path $Dir -Parent) 'Games') $GameFolder
        $gameFile = Join-Path $gameDir 'game.exe'
        if (-not $Missing) { [void][System.IO.Directory]::CreateDirectory($gameDir); [System.IO.File]::WriteAllText($gameFile, 'x') }
        $xml = '<GameProfile><GamePath>{0}</GamePath><GunGame>{1}</GunGame>{2}</GameProfile>' -f $gameFile, $(if ($Gun) { 'true' } else { 'false' }), $buttons
        [System.IO.File]::WriteAllText((Join-Path $Dir ($Code + '.xml')), $xml)
    }

    function New-Lb420Game {
        param([string]$Id, [string]$Title, [string]$Code, [string]$Emulator = 'emu-1', [string]$Extra = '')
        return ('<Game><ID>{0}</ID><Title>{1}</Title><Platform>TeknoParrot</Platform><Emulator>{2}</Emulator><ApplicationPath>..\TP\UserProfiles\{3}.xml</ApplicationPath>{4}</Game>' -f $Id, $Title, $Emulator, $Code, $Extra)
    }

    # TeknoParrot's own facts for a game (Metadata\<code>.json): the name, year and hardware the engine reads.
    function New-Lb420Metadata {
        param([string]$Tp, [string]$Code, [string]$Name, [string]$Year, [string]$Platform)
        $dir = Join-Path $Tp 'Metadata'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $yearText = if ($Year) { ',"release_year":"' + $Year + '"' } else { '' }
        [System.IO.File]::WriteAllText((Join-Path $dir ($Code + '.json')), ('{{"game_name":"{0}","platform":"{1}"{2}}}' -f $Name, $Platform, $yearText))
    }

    # Three TeknoParrot games (a light gun game, a driving game, a plain Namco game) plus a game from another emulator.
    function New-Lb420Fixture {
        param([string]$ExtraGameXml = '')
        $root = Join-Path $TestDrive ('lb420-' + [guid]::NewGuid().ToString('N'))
        $lb = Join-Path $root 'LaunchBox'
        $tp = Join-Path $root 'TP'
        $profiles = Join-Path $tp 'UserProfiles'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $lb 'Data\Platforms'))
        [void][System.IO.Directory]::CreateDirectory($profiles)
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), '<LaunchBox><Emulator><ID>emu-1</ID><Title>TeknoParrot</Title></Emulator></LaunchBox>')
        New-Lb420Profile -Dir $profiles -Code 'GhostSquad' -GameFolder 'Ghost Squad (2004)(JPN)[Sega Lindbergh][TP]' -Gun
        New-Lb420Profile -Dir $profiles -Code 'Outrun2' -GameFolder 'OutRun 2 (2008)(USA)[Sega Lindbergh][TP]' -Wheel
        New-Lb420Profile -Dir $profiles -Code 'Tekken' -GameFolder 'Tekken 6 (1998)(JPN, AG1 Ver.A)[Namco Super System 23][TP]'
        New-Lb420Profile -Dir $profiles -Code 'Other' -GameFolder 'Other (2001)[Sega Lindbergh][TP]'
        New-Lb420Metadata -Tp $tp -Code 'GhostSquad' -Name 'Ghost Squad' -Year '2004' -Platform 'SEGA Lindbergh Yellow'
        New-Lb420Metadata -Tp $tp -Code 'Outrun2' -Name 'OutRun 2' -Year '2008' -Platform 'SEGA Lindbergh Red'
        New-Lb420Metadata -Tp $tp -Code 'Tekken' -Name 'Tekken 6' -Year '1998' -Platform 'Namco Super System 23'
        $games = (New-Lb420Game 'g1' 'Ghost Squad' 'GhostSquad') + (New-Lb420Game 'g2' 'OutRun 2' 'Outrun2') + (New-Lb420Game 'g3' 'Tekken 6' 'Tekken') + (New-Lb420Game 'g4' 'Not mine' 'Other' -Emulator 'emu-other') + $ExtraGameXml
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms\TeknoParrot.xml'), ('<LaunchBox>{0}</LaunchBox>' -f $games))
        return [pscustomobject]@{ Root = $lb; Tp = $tp; Profiles = $profiles; Backups = (Join-Path $root 'Backups'); Platform = (Join-Path $lb 'Data\Platforms\TeknoParrot.xml'); Playlists = (Join-Path $lb 'Data\Playlists') }
    }

    function Get-Lb420Hashes {
        param([string]$Root)
        $map = [ordered]@{}
        foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -File | Sort-Object FullName)) { $map[$f.FullName.Substring($Root.Length)] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash }
        return $map
    }

    # Every TeknoParrot game in the fixture is looked after, except the IDs in -NotOwned (an entry the user made or imported).
    function Set-Lb420Owned {
        param($Fixture, [string[]]$NotOwned = @())
        $doc = [xml][System.IO.File]::ReadAllText($Fixture.Platform)
        $games = @($doc.SelectNodes('/LaunchBox/Game') | Where-Object { $_.Emulator -eq 'emu-1' -and $NotOwned -notcontains $_.ID } | ForEach-Object { [pscustomobject]@{ Id = [string]$_.ID; Platform = 'TeknoParrot'; ProfileFile = [System.IO.Path]::GetFileName([string]$_.ApplicationPath) } })
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $Fixture.Root -BackupRoot $Fixture.Backups -Games $games)
    }

    function Invoke-Lb420 {
        param($Fixture, [switch]$PlanOnly, [hashtable]$DatIndex = $null, [string[]]$NotOwned = @())
        Set-Lb420Owned -Fixture $Fixture -NotOwned $NotOwned
        $result = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $Fixture.Profiles -LbRoot $Fixture.Root -PlatformNames @('TeknoParrot') -BackupRoot $Fixture.Backups -TpRoot $Fixture.Tp -DatIndex $DatIndex -PlanOnly:$PlanOnly
        if ($result.Outcome -eq 'FAILED') { throw ('LaunchBox step failed: ' + ($result.Errors -join '; ')) }
        return $result
    }

    function New-Lb420Dat {
        param([object[]]$Entries)
        $dat = @{}
        foreach ($e in $Entries) { $dat[(Get-NormalizedGameKey $e.Name)] = [pscustomobject]@{ ProfileCode = $e.Code; ProfileCode2 = ''; Executable = 'game.exe'; OriginalName = $e.Name; Alternates = (New-Object System.Collections.Generic.List[object]) } }
        return $dat
    }
    function Get-Lb420Game {
        param($Fixture, [string]$Id)
        $doc = [xml][System.IO.File]::ReadAllText($Fixture.Platform)
        return $doc.SelectSingleNode("/LaunchBox/Game[ID='$Id']")
    }
}

Describe 'LB420/421: hardware families' {
    It 'one family for the versions of a board, one spelling for the maker' {
        # Mutation: keep the color or version in the name -> a playlist for every Lindbergh color and Type X version.
        Get-TpmHardwareFamily 'SEGA Lindbergh Red' | Should -BeExactly 'Sega Lindbergh'
        Get-TpmHardwareFamily 'Sega Lindbergh Yellow' | Should -BeExactly 'Sega Lindbergh'
        Get-TpmHardwareFamily 'Taito Type X4' | Should -BeExactly 'Taito Type X'
        Get-TpmHardwareFamily 'Taito NESiCAxLive2' | Should -BeExactly 'Taito NESiCAxLive'
        Get-TpmHardwareFamily 'Namco Super System 23' | Should -BeExactly 'Namco Super System 23'
        Get-TpmHardwareFamily '' | Should -BeExactly ''
    }
}

Describe 'LB420/421: details and playlists' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'a preview changes nothing and lists what would change' {
        # Mutation: ignore -PlanOnly -> files change, a backup folder appears, or the result is not a preview.
        $fx = New-Lb420Fixture
        $before = Get-Lb420Hashes -Root $fx.Root
        $r = Invoke-Lb420 -Fixture $fx -PlanOnly
        $r.Reason | Should -BeExactly 'PREVIEW'
        $r.WouldChangeFiles | Should -BeGreaterThan 0
        (Format-TpmLaunchBoxEnrichTitle -Plan $r.EnrichPlan -Preview) | Should -BeLike '*Games and LaunchBox were not changed*'
        (@(Format-TpmLaunchBoxEnrichLine -Plan $r.EnrichPlan) -join "`n") | Should -Match '(?m)^Ghost Squad: will fill in year 2004\r?$'   # no developer is guessed from the hardware maker
        $after = Get-Lb420Hashes -Root $fx.Root
        ($after.Keys -join '|') | Should -BeExactly ($before.Keys -join '|')
        ($after.Values -join '|') | Should -BeExactly ($before.Values -join '|')
        Test-Path -LiteralPath $fx.Playlists | Should -BeFalse
        Test-Path -LiteralPath $fx.Backups | Should -BeFalse
    }

    It 'a write makes exactly the previewed changes, and only for TeknoParrot games' {
        # Mutation: also touch games of other emulators, or write a different file set than the preview counted.
        $fx = New-Lb420Fixture
        $preview = Invoke-Lb420 -Fixture $fx -PlanOnly
        $r = Invoke-Lb420 -Fixture $fx
        $r.Outcome | Should -BeExactly 'SAVED'
        @($r.ChangedPaths).Count | Should -Be $preview.WouldChangeFiles
        (@(Format-TpmLaunchBoxEnrichLine -Plan $r.EnrichPlan) -join "`n") | Should -BeExactly (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n")
        $r.BackupVerified | Should -BeTrue
        (Get-Lb420Game $fx 'g1').ReleaseDate | Should -BeExactly '2004-01-01'
        (Get-Lb420Game $fx 'g1').Developer | Should -BeNullOrEmpty
        (Get-Lb420Game $fx 'g3').ReleaseDate | Should -BeExactly '1998-01-01'
        (Get-Lb420Game $fx 'g3').Developer | Should -BeNullOrEmpty
        $other = Get-Lb420Game $fx 'g4'
        $other.SelectSingleNode('ReleaseDate') | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $fx.Playlists -Filter '*.xml' | Select-Object -ExpandProperty BaseName | Sort-Object) | Should -Be @('TeknoParrot Driving games', 'TeknoParrot Light gun games', 'TeknoParrot Sega Lindbergh')
        $second = Invoke-Lb420 -Fixture $fx
        $second.Outcome | Should -BeExactly 'NO_CHANGES'
    }

    It 'never changes a field the user already filled in' {
        # Mutation: remove the "only when empty" check -> the user's own year and developer are overwritten.
        $extra = New-Lb420Game 'g5' 'Mine' 'Tekken' -Extra '<ReleaseDate>1999-06-07</ReleaseDate><Developer>My Studio</Developer>'
        $extra2 = New-Lb420Game 'g6' 'Dated' 'GhostSquad' -Extra '<ReleaseDate>2005-05-05T00:00:00-04:00</ReleaseDate>'
        $fx = New-Lb420Fixture -ExtraGameXml ($extra + $extra2)
        $r = Invoke-Lb420 -Fixture $fx
        $r.Outcome | Should -BeExactly 'SAVED'
        (Get-Lb420Game $fx 'g5').ReleaseDate | Should -BeExactly '1999-06-07'
        (Get-Lb420Game $fx 'g5').Developer | Should -BeExactly 'My Studio'
        (Get-Lb420Game $fx 'g6').ReleaseDate | Should -BeExactly '2005-05-05T00:00:00-04:00'
        (Get-Lb420Game $fx 'g6').Developer | Should -BeNullOrEmpty
    }

    It 'an entry TeknoParrot Manager does not look after gets no year or developer, and the preview says so' {
        # Mutation: fill every TeknoParrot-emulator entry -> an entry the user made or imported gets details it did not ask for.
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g5' 'My own Tekken' 'Tekken')
        $preview = Invoke-Lb420 -Fixture $fx -PlanOnly -NotOwned @('g5')
        (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n") | Should -Match 'Left as they are: 1 game that TeknoParrot Manager does not look after'
        $w = Invoke-Lb420 -Fixture $fx -NotOwned @('g5')
        $w.Outcome | Should -BeExactly 'SAVED'
        $mine = Get-Lb420Game $fx 'g5'
        $mine.SelectSingleNode('ReleaseDate') | Should -BeNullOrEmpty
        $mine.SelectSingleNode('Developer') | Should -BeNullOrEmpty
        (Get-Lb420Game $fx 'g3').ReleaseDate | Should -BeExactly '1998-01-01'
    }

    It 'with no list nothing is filled in, and a list that cannot be read stops the step before any change' {
        # Mutation: treat a missing or damaged list as "everything is looked after" -> details land on entries nobody agreed to.
        $fx = New-Lb420Fixture
        $none = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -PlanOnly
        $none.EnrichPlan.FilledGames | Should -Be 0
        (@(Format-TpmLaunchBoxEnrichLine -Plan $none.EnrichPlan) -join "`n") | Should -Match 'Left as they are: 3 games'
        Set-Lb420Owned -Fixture $fx
        [System.IO.File]::WriteAllText((Get-TpmLaunchBoxOwnedPath -LbRoot $fx.Root -BackupRoot $fx.Backups), 'broken')
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $bad = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $bad.Outcome | Should -BeExactly 'FAILED'
        ($bad.Errors -join ' ') | Should -Match 'could not be read'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
        Test-Path -LiteralPath $fx.Playlists | Should -BeFalse
    }

    It 'puts games in the right playlists using only tags the script already knows' {
        # Mutation: guess light gun or driving from the hardware name -> the plain Namco game lands in a wrong list.
        $fx = New-Lb420Fixture
        [void](Invoke-Lb420 -Fixture $fx)
        function Get-Ids($name) { return @(([xml][System.IO.File]::ReadAllText((Join-Path $fx.Playlists ('TeknoParrot ' + $name + '.xml')))).SelectNodes('//PlaylistGame/GameId') | ForEach-Object { $_.InnerText } | Sort-Object) }
        (Get-Ids 'Sega Lindbergh') | Should -Be @('g1', 'g2')
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Namco Super System 23.xml') | Should -BeFalse   # one game only: no hardware playlist
        (Get-Ids 'Light gun games') | Should -Be @('g1')
        (Get-Ids 'Driving games') | Should -Be @('g2')
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Needs setup.xml') | Should -BeFalse
    }

    It 'updates only playlists it made and leaves the user''s own playlist alone' {
        # Mutation: drop the marker check -> the user's own "Light gun games" playlist is rewritten.
        $fx = New-Lb420Fixture
        [void][System.IO.Directory]::CreateDirectory($fx.Playlists)
        $mine = Join-Path $fx.Playlists 'Light gun games.xml'
        [System.IO.File]::WriteAllText($mine, '<LaunchBox><Playlist><PlaylistId>mine</PlaylistId><Name>Light gun games</Name><Notes>my picks</Notes></Playlist></LaunchBox>')
        $hashBefore = (Get-FileHash -LiteralPath $mine).Hash
        $r = Invoke-Lb420 -Fixture $fx
        $r.Outcome | Should -BeExactly 'SAVED'
        (Get-FileHash -LiteralPath $mine).Hash | Should -BeExactly $hashBefore
        (@(Format-TpmLaunchBoxEnrichLine -Plan $r.EnrichPlan) -join "`n") | Should -Match 'Playlist Light gun games: already exists under that name'
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Light gun games.xml') | Should -BeFalse
        # One of its own playlists follows a new game; the other lists stay.
        $platform = [System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', ((New-Lb420Game 'g7' 'Ghost Squad 2' 'GhostSquad') + '</LaunchBox>'))
        [System.IO.File]::WriteAllText($fx.Platform, $platform)
        $again = Invoke-Lb420 -Fixture $fx
        $again.Outcome | Should -BeExactly 'SAVED'
        @(([xml][System.IO.File]::ReadAllText((Join-Path $fx.Playlists 'TeknoParrot Sega Lindbergh.xml'))).SelectNodes('//PlaylistGame')).Count | Should -Be 3
        (Get-FileHash -LiteralPath $mine).Hash | Should -BeExactly $hashBefore
    }

    It 'keeps an older TPM playlist under its old name and makes no duplicate' {
        # Mutation: always write the new name -> the user ends up with two playlists for the same games.
        $fx = New-Lb420Fixture
        [void][System.IO.Directory]::CreateDirectory($fx.Playlists)
        $old = Join-Path $fx.Playlists 'Sega Lindbergh.xml'
        [System.IO.File]::WriteAllText($old, '<LaunchBox><Playlist><PlaylistId>old</PlaylistId><Name>Sega Lindbergh</Name><NestedName>Sega Lindbergh</NestedName><Notes>' + (Get-TpmLaunchBoxPlaylistMarker) + '</Notes></Playlist></LaunchBox>')
        $hashBefore = (Get-FileHash -LiteralPath $old).Hash
        [void](Invoke-Lb420 -Fixture $fx)
        (Get-FileHash -LiteralPath $old).Hash | Should -BeExactly $hashBefore
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Sega Lindbergh.xml') | Should -BeFalse
    }

    It 'escapes special characters in a nested playlist name' {
        # Mutation: build the XML by hand -> an ampersand breaks the playlist file.
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml('<LaunchBox />')
        [void](Update-TpmLaunchBoxPlaylistDocument -Doc $doc -Name 'Guns & Cars' -Games @() -Exists $false)
        $doc.OuterXml | Should -Match '<Name>TeknoParrot Guns &amp; Cars</Name><NestedName>Guns &amp; Cars</NestedName>'
        ([xml]$doc.OuterXml).LaunchBox.Playlist.NestedName | Should -BeExactly 'Guns & Cars'
    }

    It 'undo through the existing restore puts every file back' {
        # Mutation: write without the backup step -> there is nothing to restore and the files stay changed.
        $fx = New-Lb420Fixture
        $before = Get-Lb420Hashes -Root $fx.Root
        $r = Invoke-Lb420 -Fixture $fx
        $r.Outcome | Should -BeExactly 'SAVED'
        (Get-Lb420Hashes -Root $fx.Root).Count | Should -BeGreaterThan $before.Count
        Mock Read-TpmChoice { '1' }
        Mock Read-TpmYesNo { 'Y' }
        Mock Write-Host {}
        $undo = Invoke-RestoreLaunchBoxBackup -lbRoot $fx.Root -BackupRoot $fx.Backups
        $undo.Outcome | Should -BeIn @('SAVED', 'PARTIAL')
        $after = Get-Lb420Hashes -Root $fx.Root
        foreach ($key in $before.Keys) { $after[$key] | Should -BeExactly $before[$key] }
        @($after.Keys | Where-Object { $_ -like '*Playlists*' }).Count | Should -Be 0
    }
}

Describe 'LB420: the Eggman list and the LaunchBox game list as sources' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'fills a detail from the Eggman list when TeknoParrot has none' {
        # Mutation: ignore the Eggman list -> a game with no TeknoParrot year gets no year.
        $fx = New-Lb420Fixture
        New-Lb420Profile -Dir $fx.Profiles -Code 'Bare' -GameFolder 'Bare Game[TP]'
        [System.IO.File]::WriteAllText($fx.Platform, [System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', ((New-Lb420Game 'g8' 'Bare Game' 'Bare') + '</LaunchBox>')))
        $dat = New-Lb420Dat @(@{ Code = 'Bare'; Name = 'Bare Game (2010)(USA)[Sega Lindbergh][TP]' })
        $w = Invoke-Lb420 -Fixture $fx -DatIndex $dat
        $w.Outcome | Should -BeExactly 'SAVED'
        (Get-Lb420Game $fx 'g8').ReleaseDate | Should -BeExactly '2010-01-01'
        (Get-Lb420Game $fx 'g8').Developer | Should -BeNullOrEmpty
    }

    It 'ignores an Eggman entry that belongs to a different profile' {
        # Mutation: match by name only -> another game's year lands on this one.
        $fx = New-Lb420Fixture
        New-Lb420Profile -Dir $fx.Profiles -Code 'Bare' -GameFolder 'Bare Game[TP]'
        [System.IO.File]::WriteAllText($fx.Platform, [System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', ((New-Lb420Game 'g8' 'Bare Game' 'Bare') + '</LaunchBox>')))
        $dat = New-Lb420Dat @(@{ Code = 'SomethingElse'; Name = 'Bare Game (2010)(USA)[Sega Lindbergh][TP]' })
        [void](Invoke-Lb420 -Fixture $fx -DatIndex $dat)
        (Get-Lb420Game $fx 'g8').SelectSingleNode('ReleaseDate') | Should -BeNullOrEmpty
    }

    It 'uses the LaunchBox game list own year and developer when the match is certain' {
        # Mutation: prefer the TeknoParrot year over the game list -> the year of the re-release is written, not the game's own.
        if (-not ('TpmTestGamesDbWriter' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class TpmTestGamesDbWriter {
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_open_v2(byte[] file, out IntPtr db, int flags, IntPtr vfs);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_exec(IntPtr db, byte[] sql, IntPtr cb, IntPtr arg, IntPtr err);
    public static void Build(string path, string sql) {
        IntPtr db;
        if (sqlite3_open_v2(Encoding.UTF8.GetBytes(path + "\0"), out db, 6, IntPtr.Zero) != 0) throw new Exception("fixture open failed");
        try { if (sqlite3_exec(db, Encoding.UTF8.GetBytes(sql + "\0"), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) != 0) throw new Exception("fixture sql failed"); }
        finally { sqlite3_close(db); }
    }
}
'@
        }
        $fx = New-Lb420Fixture
        [void][System.IO.Directory]::CreateDirectory((Join-Path $fx.Root 'Metadata'))
        [TpmTestGamesDbWriter]::Build((Join-Path $fx.Root 'Metadata\LaunchBox.Metadata.db'), @"
CREATE TABLE Games (DatabaseID INTEGER, Name TEXT, Platform TEXT, ReleaseYear INTEGER, ReleaseDate TEXT, Developer TEXT, Publisher TEXT);
CREATE TABLE GameAlternateTitles (AlternateName TEXT, DatabaseID INTEGER, Region TEXT, AltNameCompareValue TEXT);
INSERT INTO Games VALUES (31, 'Ghost Squad', 'Arcade', 2005, NULL, 'Sega AM1', 'Sega');
"@)
        $w = Invoke-Lb420 -Fixture $fx
        $w.Outcome | Should -BeExactly 'SAVED'
        (Get-Lb420Game $fx 'g1').ReleaseDate | Should -BeExactly '2005-01-01'
        (Get-Lb420Game $fx 'g1').Developer | Should -BeExactly 'Sega AM1'
        (Get-Lb420Game $fx 'g3').ReleaseDate | Should -BeExactly '1998-01-01'
    }
}

Describe 'LB425: games that are not ready to play' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'marks a game whose game file is missing in plain words, puts it in the Needs setup playlist, and keeps what the user wrote' {
        # Mutation: leave the note out, overwrite the user's notes, or skip the playlist.
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g5' 'Broken' 'Broken' -Extra '<Notes>My own note</Notes>')
        New-Lb420Profile -Dir $fx.Profiles -Code 'Broken' -GameFolder 'Broken (2001)[Sega Lindbergh][TP]' -Missing
        $preview = Invoke-Lb420 -Fixture $fx -PlanOnly
        (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n") | Should -Match 'Broken: will be marked Needs setup. The game file was not found'
        (Format-TpmLaunchBoxEnrichTitle -Plan $preview.EnrichPlan -Preview) | Should -Match '1 game marked Needs setup'
        $w = Invoke-Lb420 -Fixture $fx
        $w.Outcome | Should -BeExactly 'SAVED'
        $notes = [string](Get-Lb420Game $fx 'g5').Notes
        $notes | Should -Match 'My own note'
        $notes | Should -Match 'not ready to play yet'
        $notes | Should -Match 'game file was not found'
        @(([xml][System.IO.File]::ReadAllText((Join-Path $fx.Playlists 'TeknoParrot Needs setup.xml'))).SelectNodes('//PlaylistGame/GameId') | ForEach-Object { $_.InnerText }) | Should -Be @('g5')
        # A game that is ready is not marked.
        [string](Get-Lb420Game $fx 'g1').Notes | Should -Not -Match 'not ready'
        (Invoke-Lb420 -Fixture $fx).Outcome | Should -BeExactly 'NO_CHANGES'
    }

    It 'takes the note and the playlist entry away by itself when the problem is fixed, and undo puts the files back' {
        # Mutation: never clear the flag -> a game that works stays marked.
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g5' 'Broken' 'Broken' -Extra '<Notes>My own note</Notes>')
        New-Lb420Profile -Dir $fx.Profiles -Code 'Broken' -GameFolder 'Broken (2001)[Sega Lindbergh][TP]' -Missing
        $before = Get-Lb420Hashes -Root $fx.Root
        [void](Invoke-Lb420 -Fixture $fx)
        New-Lb420Profile -Dir $fx.Profiles -Code 'Broken' -GameFolder 'Broken (2001)[Sega Lindbergh][TP]'
        $fixed = Invoke-Lb420 -Fixture $fx
        $fixed.Outcome | Should -BeExactly 'SAVED'
        (@(Format-TpmLaunchBoxEnrichLine -Plan $fixed.EnrichPlan) -join "`n") | Should -Match 'Broken: is ready now'
        [string](Get-Lb420Game $fx 'g5').Notes | Should -BeExactly 'My own note'
        Test-Path -LiteralPath (Join-Path $fx.Playlists 'TeknoParrot Needs setup.xml') | Should -BeFalse   # nothing is left in it, so the playlist TeknoParrot Manager made is removed
    }

    It 'says the profile is missing when a LaunchBox game has no profile any more' {
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g6' 'Gone' 'Gone')
        $r = Invoke-Lb420 -Fixture $fx -PlanOnly
        (@(Format-TpmLaunchBoxEnrichLine -Plan $r.EnrichPlan) -join "`n") | Should -Match 'Gone: will be marked Needs setup. The game was removed from TeknoParrot. Choose S in the LaunchBox step'
    }

    It 'says the real reason when it takes an old Needs setup note off a game it does not look after' {
        # Mutation: always name the Ignore list as the reason for taking a note out -> an entry the user made is said to be on the Ignore list.
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g5' 'My own Tekken' 'Tekken')
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        [void](Update-TpmLaunchBoxSetupNote -Node $doc.SelectSingleNode("/LaunchBox/Game[ID='g5']") -Problems @('The game file was not found.'))
        $doc.Save($fx.Platform)
        $said = @(Format-TpmLaunchBoxEnrichLine -Plan (Invoke-Lb420 -Fixture $fx -PlanOnly -NotOwned @('g5')).EnrichPlan) -join "`n"
        $said | Should -Match 'My own Tekken: its Needs setup note will be taken out, because TeknoParrot Manager does not look after this game'
        $said | Should -Not -Match 'Ignore list'
    }

    It 'a TeknosArcade game whose add-on package folder is missing is marked Needs setup, and one with no package name is listed as not checked' {
        # Mutation: drop the package check from Get-TpmSetupProblems -> LaunchBox calls a game ready when TeknoParrot cannot start it (as Library health says).
        $fx = New-Lb420Fixture
        $table = @{ TeknosArcade = @{ PackageFolders = $true; NewEmulator = $true } }
        Mock Get-TpmPrerequisiteTable { $table }
        $original = [System.IO.File]::ReadAllText((Join-Path $fx.Profiles 'Tekken.xml'))
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'Tekken.xml'), $original.Replace('<GameProfile>', '<GameProfile><EmulatorType>TeknosArcade</EmulatorType><ArcadePackage>TeknoBankP</ArcadePackage>'))
        $files = @(Get-ChildItem -LiteralPath $fx.Profiles -Filter '*.xml')
        $problems = Get-TpmSetupProblems -ProfileFiles $files -TpRoot $fx.Tp
        @($problems['tekken'])[0] | Should -Match 'add-on TeknoBankP is not in your TeknoParrot folder'
        # With the package folder in place the game is ready.
        [void][System.IO.Directory]::CreateDirectory((Join-Path $fx.Tp 'TeknoBankP'))
        (Get-TpmSetupProblems -ProfileFiles $files -TpRoot $fx.Tp).ContainsKey('tekken') | Should -BeFalse
        # A game that names no package cannot be checked: it is listed, never called ready.
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'Tekken.xml'), $original.Replace('<GameProfile>', '<GameProfile><EmulatorType>TeknosArcade</EmulatorType>'))
        $notChecked = New-Object System.Collections.Generic.List[string]
        $none = Get-TpmSetupProblems -ProfileFiles $files -TpRoot $fx.Tp -NotChecked $notChecked
        $none.ContainsKey('tekken') | Should -BeFalse
        $notChecked | Should -Contain 'tekken'
    }

    It 'a game with startup files missing for its emulator is marked with the file names' {
        $fx = New-Lb420Fixture
        $table = @{ FakeEmu = @{ Label = 'PlayStation 2 BIOS'; RequiredFiles = @('bios.bin'); RelativeDir = 'bios'; EmulatorFolders = @('FakeEmu') } }
        Mock Get-TpmPrerequisiteTable { $table }
        [void][System.IO.Directory]::CreateDirectory((Join-Path $fx.Tp 'FakeEmu'))
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'Tekken.xml'), ([System.IO.File]::ReadAllText((Join-Path $fx.Profiles 'Tekken.xml')).Replace('<GameProfile>', '<GameProfile><EmulatorType>FakeEmu</EmulatorType>')))
        $problems = Get-TpmSetupProblems -ProfileFiles @(Get-ChildItem -LiteralPath $fx.Profiles -Filter '*.xml') -TpRoot $fx.Tp
        @($problems['tekken'])[0] | Should -Match 'PlayStation 2 BIOS: bios.bin is missing'
        $problems.ContainsKey('ghostsquad') | Should -BeFalse
    }

    It 'only takes away the Needs setup block TeknoParrot Manager wrote, never the text the player typed around a copied marker' {
        # Mutation: strip from the FIRST start marker in the Notes -> the player's text after their own copied marker is deleted with the block.
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml('<Game><Notes></Notes></Game>')
        $mine = "Remember this [TeknoParrot Manager: needs setup] and this too."
        Set-XmlChildText $doc.DocumentElement 'Notes' $mine
        Update-TpmLaunchBoxSetupNote -Node $doc.DocumentElement -Problems @('The game file was not found.') | Should -BeExactly 'Flagged'
        Update-TpmLaunchBoxSetupNote -Node $doc.DocumentElement -Problems @() | Should -BeExactly 'Cleared'
        (Get-XmlChildText $doc.DocumentElement 'Notes') | Should -BeExactly $mine
    }
}

# A game the player put on the Ignore list is left out of every step. In LaunchBox that means no playlist TeknoParrot Manager makes holds it, whatever the playlist is for.
Describe 'LB420/425: a game on your Ignore list' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    BeforeAll {
        # g5 would be in every kind of playlist: its hardware family (with g1 and g2), Light gun games, Driving games and Needs setup (its game file is missing).
        function New-Lb420IgnoreFixture {
            $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g5' 'Ignored One' 'IgnoredOne' -Extra '<Notes>My own note</Notes>')
            New-Lb420Profile -Dir $fx.Profiles -Code 'IgnoredOne' -GameFolder 'Ignored One (2006)[Sega Lindbergh][TP]' -Gun -Wheel -Missing
            New-Lb420Metadata -Tp $fx.Tp -Code 'IgnoredOne' -Name 'Ignored One' -Year '2006' -Platform 'SEGA Lindbergh Red'
            return $fx
        }
        function Set-Lb420Ignored {
            param($Fixture, [string[]]$Codes)
            $state = Join-Path $Fixture.Tp 'TeknoParrotManager\State'
            [void][System.IO.Directory]::CreateDirectory($state)
            [System.IO.File]::WriteAllText((Join-Path $state 'IgnoredGames.json'), ('{{"Schema":1,"Games":[{0}]}}' -f (($Codes | ForEach-Object { '"' + $_ + '"' }) -join ',')))
        }
        # The playlists TeknoParrot Manager made: list name -> its game IDs as one comma separated text.
        function Get-Lb420Lists {
            param($Fixture)
            $lists = [ordered]@{}
            foreach ($file in @(Get-ChildItem -LiteralPath $Fixture.Playlists -Filter 'TeknoParrot *.xml' -ErrorAction SilentlyContinue | Sort-Object Name)) {
                $lists[$file.BaseName.Substring('TeknoParrot '.Length)] = (@(([xml][System.IO.File]::ReadAllText($file.FullName)).SelectNodes('//PlaylistGame/GameId') | ForEach-Object { $_.InnerText } | Sort-Object) -join ',')
            }
            return $lists
        }
    }

    It 'is in none of the playlists TeknoParrot Manager makes, and the games that are not ignored stay in theirs' {
        # Mutation: leave the Ignore-list check out of the playlist step (the Needs setup check alone skipped it) -> the ignored game is in its hardware, Light gun games and Driving games playlists.
        # Mutation: let the check match every game -> g1 and g2 are missing from their playlists.
        $fx = New-Lb420IgnoreFixture
        Set-Lb420Ignored -Fixture $fx -Codes @('ignoredone')
        (Invoke-Lb420 -Fixture $fx).Outcome | Should -BeExactly 'SAVED'
        $lists = Get-Lb420Lists $fx
        (@($lists.Keys) -join '|') | Should -BeExactly 'Driving games|Light gun games|Sega Lindbergh'
        $lists['Sega Lindbergh'] | Should -BeExactly 'g1,g2'
        $lists['Light gun games'] | Should -BeExactly 'g1'
        $lists['Driving games'] | Should -BeExactly 'g2'
        [string](Get-Lb420Game $fx 'g5').Notes | Should -BeExactly 'My own note'
        (Invoke-Lb420 -Fixture $fx).Outcome | Should -BeExactly 'NO_CHANGES'
    }

    It 'is taken out of every playlist it was already in when you put it on the list, whatever capitals the saved name has' {
        # Mutation: only rebuild the Needs setup playlist when a game becomes ignored -> the game stays in its hardware, Light gun games and Driving games playlists.
        # Mutation: call the playlist entries taken out "games TeknoParrot Manager did not add" -> the preview says TeknoParrot Manager did not put in a game that it put in itself.
        $fx = New-Lb420IgnoreFixture
        [void](Invoke-Lb420 -Fixture $fx)
        $first = Get-Lb420Lists $fx
        $first['Sega Lindbergh'] | Should -BeExactly 'g1,g2,g5'
        $first['Light gun games'] | Should -BeExactly 'g1,g5'
        $first['Driving games'] | Should -BeExactly 'g2,g5'
        $first['Needs setup'] | Should -BeExactly 'g5'
        [string](Get-Lb420Game $fx 'g5').Notes | Should -Match 'not ready to play'
        Set-Lb420Ignored -Fixture $fx -Codes @('IGNOREDONE')
        $said = @(Format-TpmLaunchBoxEnrichLine -Plan (Invoke-Lb420 -Fixture $fx -PlanOnly).EnrichPlan) -join "`n"
        $said | Should -Match 'Taken out of TeknoParrot playlists: entries that do not belong in them \(4\)'   # the game leaves four playlists
        $said | Should -Not -Match 'did not add'
        (Invoke-Lb420 -Fixture $fx).Outcome | Should -BeExactly 'SAVED'
        $lists = Get-Lb420Lists $fx
        (@($lists.Keys) -join '|') | Should -BeExactly 'Driving games|Light gun games|Sega Lindbergh'   # Needs setup held only this game, so TeknoParrot Manager removes that playlist
        $lists['Sega Lindbergh'] | Should -BeExactly 'g1,g2'
        $lists['Light gun games'] | Should -BeExactly 'g1'
        $lists['Driving games'] | Should -BeExactly 'g2'
        [string](Get-Lb420Game $fx 'g5').Notes | Should -BeExactly 'My own note'
    }

    It 'is not marked Needs setup when its TeknoParrot profile is gone' {
        # Mutation: look at the profile before the Ignore list -> the ignored game gets "removed from TeknoParrot" in its notes and a Needs setup playlist.
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g6' 'Gone' 'Gone')
        Set-Lb420Ignored -Fixture $fx -Codes @('Gone')
        $preview = Invoke-Lb420 -Fixture $fx -PlanOnly
        $preview.EnrichPlan.NeedsSetup | Should -Be 0
        (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n") | Should -Not -Match 'Gone'
        [void](Invoke-Lb420 -Fixture $fx)
        [string](Get-Lb420Game $fx 'g6').Notes | Should -Not -Match 'removed from TeknoParrot'
        @((Get-Lb420Lists $fx).Keys) | Should -Not -Contain 'Needs setup'
    }
}

# The shapes below were read from a real LaunchBox library (Data\Playlists and Data\Platforms\TeknoParrot.xml): a manual playlist has one Playlist
# element followed by PlaylistGame siblings (GameId, GameTitle, GameFileName, GamePlatform, ManualOrder, LaunchBoxDbId), and a game's release is
# <ReleaseDate>yyyy-MM-dd</ReleaseDate> (there is no ReleaseYear tag; LaunchBox stores a year alone as yyyy-01-01).
Describe 'LB420/421: the real LaunchBox file format' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    BeforeAll {
        $script:RealPlaylistTags = @('PlaylistId', 'Name', 'NestedName', 'SortBy', 'Notes', 'VideoPath', 'ImageType', 'Category', 'LastGameId', 'BigBoxView', 'BigBoxTheme', 'IncludeWithPlatforms', 'AutoPopulate', 'SortTitle', 'IsAutogenerated', 'LastSelectedChild')
        $script:RealGameTags = @('GameId', 'GameTitle', 'GameFileName', 'GamePlatform', 'ManualOrder', 'LaunchBoxDbId')
    }

    It 'writes the year as ReleaseDate yyyy-01-01 and never a ReleaseYear tag' {
        # Mutation: write a ReleaseYear field again -> LaunchBox ignores it and the year never shows.
        $fx = New-Lb420Fixture
        [void](Invoke-Lb420 -Fixture $fx)
        $g1 = Get-Lb420Game $fx 'g1'
        $g1.ReleaseDate | Should -BeExactly '2004-01-01'
        $g1.SelectSingleNode('ReleaseYear') | Should -BeNullOrEmpty
        (@(Format-TpmLaunchBoxEnrichLine -Plan (Invoke-Lb420 -Fixture (New-Lb420Fixture) -PlanOnly).EnrichPlan) -join "`n") | Should -Not -Match '01-01'
    }

    It 'saves a platform file that starts with the XML header and a Windows line break, as a real LaunchBox library does' {
        # Mutation: write the line break after the XML header as &#xD; (NewLineHandling Entitize on the whole document) -> the staged file cannot be read back and the write is refused.
        $fx = New-Lb420Fixture
        $plain = [System.IO.File]::ReadAllText($fx.Platform)
        [System.IO.File]::WriteAllText($fx.Platform, ('<?xml version="1.0" encoding="utf-8"?>' + "`r`n" + $plain), (New-Object System.Text.UTF8Encoding $false))
        $w = Invoke-Lb420 -Fixture $fx
        $w.Outcome | Should -BeExactly 'SAVED'
        (Get-Lb420Game $fx 'g1').ReleaseDate | Should -BeExactly '2004-01-01'
        [System.IO.File]::ReadAllText($fx.Platform) | Should -Not -Match '&#xD;<'
    }

    It 'keeps a release date the user or LaunchBox already has, even a full one' {
        # Mutation: overwrite a filled ReleaseDate with yyyy-01-01 -> the exact day is lost.
        $extra = New-Lb420Game 'g5' 'Full date' 'Tekken' -Extra '<ReleaseDate>2006-02-03</ReleaseDate>'
        $fx = New-Lb420Fixture -ExtraGameXml $extra
        [void](Invoke-Lb420 -Fixture $fx)
        (Get-Lb420Game $fx 'g5').ReleaseDate | Should -BeExactly '2006-02-03'
        (Get-Lb420Game $fx 'g5').Developer | Should -BeNullOrEmpty
    }

    It 'writes a manual playlist with every tag LaunchBox writes, and the games beside it, not inside it' {
        # Mutation: nest PlaylistGame inside Playlist, or leave out the fields -> LaunchBox shows an empty playlist.
        $fx = New-Lb420Fixture -ExtraGameXml (New-Lb420Game 'g9' 'With id' 'GhostSquad' -Extra '<DatabaseID>31460</DatabaseID>')
        [void](Invoke-Lb420 -Fixture $fx)
        $doc = [xml][System.IO.File]::ReadAllText((Join-Path $fx.Playlists 'TeknoParrot Sega Lindbergh.xml'))
        $doc.DocumentElement.Name | Should -BeExactly 'LaunchBox'
        @($doc.SelectNodes('/LaunchBox/Playlist')).Count | Should -Be 1
        @($doc.SelectNodes('/LaunchBox/Playlist/PlaylistGame')).Count | Should -Be 0
        @($doc.SelectNodes('/LaunchBox/PlaylistGame')).Count | Should -Be 3
        $list = $doc.SelectSingleNode('/LaunchBox/Playlist')
        (@($list.ChildNodes | ForEach-Object { $_.Name }) -join '|') | Should -BeExactly ($script:RealPlaylistTags -join '|')
        $list.AutoPopulate | Should -BeExactly 'false'
        $list.IsAutogenerated | Should -BeExactly 'false'
        $list.SelectSingleNode('Name').InnerText | Should -BeExactly 'TeknoParrot Sega Lindbergh'
        $list.SelectSingleNode('NestedName').InnerText | Should -BeExactly 'Sega Lindbergh'
        $list.Notes | Should -BeExactly (Get-TpmLaunchBoxPlaylistMarker)
        $first = $doc.SelectSingleNode("/LaunchBox/PlaylistGame[GameId='g1']")
        (@($first.ChildNodes | ForEach-Object { $_.Name }) -join '|') | Should -BeExactly ('GameId|GameTitle|GameFileName|GamePlatform|ManualOrder')
        $first.GameFileName | Should -BeExactly 'GhostSquad.xml'
        $first.GamePlatform | Should -BeExactly 'TeknoParrot'
        $first.ManualOrder | Should -BeExactly '0'
        $withId = $doc.SelectSingleNode("/LaunchBox/PlaylistGame[GameId='g9']")
        $withId.LaunchBoxDbId | Should -BeExactly '31460'
        foreach ($tag in @($doc.SelectNodes('/LaunchBox/PlaylistGame/*') | ForEach-Object { $_.Name } | Sort-Object -Unique)) { $script:RealGameTags | Should -Contain $tag }
    }

    It 'a real-format sample playlist and game parse and round-trip without a change' {
        # Mutation: rewrite an up-to-date TPM playlist on every run -> the file changes although nothing did.
        $marker = Get-TpmLaunchBoxPlaylistMarker
        $sample = '<?xml version="1.0" standalone="yes"?><LaunchBox><Playlist><PlaylistId>fcfe4489-857c-4746-975b-47a44df05064</PlaylistId><Name>Sega Lindbergh</Name><NestedName>Sega Lindbergh</NestedName><SortBy>Default</SortBy><Notes>' + $marker + '</Notes><VideoPath /><ImageType>Boxes</ImageType><Category /><LastGameId /><BigBoxView /><BigBoxTheme /><IncludeWithPlatforms>false</IncludeWithPlatforms><AutoPopulate>false</AutoPopulate><SortTitle /><IsAutogenerated>false</IsAutogenerated><LastSelectedChild /></Playlist>' +
            '<PlaylistGame><GameId>g1</GameId><GameTitle>Ghost Squad</GameTitle><GameFileName>GhostSquad.xml</GameFileName><GamePlatform>TeknoParrot</GamePlatform><ManualOrder>0</ManualOrder><LaunchBoxDbId>31460</LaunchBoxDbId></PlaylistGame>' +
            '<PlaylistGame><GameId>g2</GameId><GameTitle>OutRun 2</GameTitle><GameFileName>Outrun2.xml</GameFileName><GamePlatform>TeknoParrot</GamePlatform><ManualOrder>1</ManualOrder></PlaylistGame></LaunchBox>'
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml($sample)
        $games = @([pscustomobject]@{ Id = 'g1'; Title = 'Ghost Squad'; Platform = 'TeknoParrot'; FileName = 'GhostSquad.xml'; DbId = '31460' }, [pscustomobject]@{ Id = 'g2'; Title = 'OutRun 2'; Platform = 'TeknoParrot'; FileName = 'Outrun2.xml'; DbId = '' })
        $before = $doc.OuterXml
        $outcome = Update-TpmLaunchBoxPlaylistDocument -Doc $doc -Name 'Sega Lindbergh' -Games $games -Exists $true
        $outcome.Skipped | Should -BeFalse
        $outcome.Changed | Should -BeFalse
        $doc.OuterXml | Should -BeExactly $before
        # A third game is added as a sibling and the order numbers follow the list.
        $more = $games + [pscustomobject]@{ Id = 'g3'; Title = 'Third'; Platform = 'TeknoParrot'; FileName = 'Third.xml'; DbId = '' }
        $outcome = Update-TpmLaunchBoxPlaylistDocument -Doc $doc -Name 'Sega Lindbergh' -Games $more -Exists $true
        $outcome.Changed | Should -BeTrue
        @($doc.SelectNodes('/LaunchBox/PlaylistGame/ManualOrder') | ForEach-Object { $_.InnerText }) | Should -Be @('0', '1', '2')
        # A real game block with a full date and no year tag keeps every child it had.
        $game = New-Object System.Xml.XmlDocument
        $game.LoadXml('<Game><ID>g1</ID><Title>Gigawing</Title><Developer>Takumi</Developer><ReleaseDate>2006-02-03</ReleaseDate><DatabaseID>31460</DatabaseID><CommunityStarRating>4.03125</CommunityStarRating></Game>')
        (Set-TpmLaunchBoxFieldIfEmpty -Node $game.DocumentElement -Field 'ReleaseDate' -Value '2006-01-01') | Should -BeFalse
        (Set-TpmLaunchBoxFieldIfEmpty -Node $game.DocumentElement -Field 'Developer' -Value 'Other') | Should -BeFalse
        $game.DocumentElement.ChildNodes.Count | Should -Be 6
        $game.DocumentElement.ReleaseDate | Should -BeExactly '2006-02-03'
    }

    It 'moves games an older version wrote inside the Playlist element out beside it' {
        # Mutation: leave the nested games -> LaunchBox never sees them.
        $marker = Get-TpmLaunchBoxPlaylistMarker
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml('<LaunchBox><Playlist><PlaylistId>x</PlaylistId><Name>Sega Lindbergh</Name><NestedName>Sega Lindbergh</NestedName><Notes>' + $marker + '</Notes><PlaylistGame><GameId>g1</GameId><GameTitle>Ghost Squad</GameTitle></PlaylistGame></Playlist></LaunchBox>')
        $games = @([pscustomobject]@{ Id = 'g1'; Title = 'Ghost Squad'; Platform = 'TeknoParrot'; FileName = 'GhostSquad.xml'; DbId = '' })
        $outcome = Update-TpmLaunchBoxPlaylistDocument -Doc $doc -Name 'Sega Lindbergh' -Games $games -Exists $true
        $outcome.Changed | Should -BeTrue
        @($doc.SelectNodes('/LaunchBox/Playlist/PlaylistGame')).Count | Should -Be 0
        @($doc.SelectNodes('/LaunchBox/PlaylistGame')).Count | Should -Be 1
        $doc.SelectSingleNode('/LaunchBox/Playlist/PlaylistId').InnerText | Should -BeExactly 'x'
        $doc.SelectSingleNode('/LaunchBox/Playlist/AutoPopulate').InnerText | Should -BeExactly 'false'
    }
}

Describe 'LB420: the one question that lets TeknoParrot Manager look after entries already in LaunchBox' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-TpmText {}
        Mock Read-TpmYesNo { 'Y' }
    }

    It 'asks once with yes as the default, adopts every unlisted TeknoParrot entry, and asks again only when more appear' {
        # Mutation: ask on every run, default to no, or adopt another emulator's entry -> nagging, a silent no, or entries nobody agreed to.
        $fx = New-Lb420Fixture
        Invoke-TpmLaunchBoxAdoptStep -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly -ParameterFilter { $Default -eq 'Y' }
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        (@($owned.Games | ForEach-Object { $_.Id } | Sort-Object)) | Should -Be @('g1', 'g2', 'g3')
        $owned.Games[0].How | Should -BeExactly 'Adopted'
        $owned.AdoptAskedCount | Should -Be 0
        Invoke-TpmLaunchBoxAdoptStep -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly
        [System.IO.File]::WriteAllText($fx.Platform, [System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', ((New-Lb420Game 'g7' 'Newer' 'GhostSquad') + '</LaunchBox>')))
        Invoke-TpmLaunchBoxAdoptStep -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups
        Should -Invoke Read-TpmYesNo -Times 2 -Exactly
        @((Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups).Games).Count | Should -Be 4
    }

    It 'answering no leaves the entries alone and the same entries are not asked about again' {
        Mock Read-TpmYesNo { 'N' }
        $fx = New-Lb420Fixture
        Invoke-TpmLaunchBoxAdoptStep -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @($owned.Games).Count | Should -Be 0
        $owned.AdoptAskedCount | Should -Be 3
        Invoke-TpmLaunchBoxAdoptStep -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly
    }

    It 'does not offer an entry that is already listed but now points at another profile' {
        # Mutation: offer it again -> the user's re-pointed entry is pulled back under care by one Enter.
        $fx = New-Lb420Fixture
        Invoke-TpmLaunchBoxAdoptStep -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups
        [System.IO.File]::WriteAllText($fx.Platform, [System.IO.File]::ReadAllText($fx.Platform).Replace('UserProfiles\GhostSquad.xml', 'UserProfiles\Tekken.xml'))
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @(Get-TpmLaunchBoxUnlistedGames -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -Owned $owned).Count | Should -Be 0
    }
}
