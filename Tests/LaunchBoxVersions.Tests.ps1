#Requires -Module Pester

# Issue #422: regions and versions of one game become one LaunchBox game with a version picker.
# What a user sees or loses: only the same game is grouped (same Games Database ID), the default version follows the region the user chose,
# the preview changes nothing, nothing is lost (every version is still a way to start the game), TPM's own entries only, and Restore
# (the verified backup) puts the separate games back.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything lives under TestDrive. What this CANNOT prove: that a real LaunchBox shows the version picker for these entries (the entry shape
# was read from a real LaunchBox library, but no real LaunchBox opened these files).

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Version tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:VerFile = Join-Path $TestDrive 'tpm-ver-functions.ps1'
    [System.IO.File]::WriteAllText($script:VerFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:VerFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)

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

    # One LaunchBox library with three profiles: Too Spicy in a Japan and a USA version, and an unrelated game. The game list knows both games.
    function New-VerFixture {
        param([string]$ExtraGameXml = '', [string[]]$NotOwned = @())
        $root = Join-Path $TestDrive ('ver-' + [guid]::NewGuid().ToString('N'))
        $lb = Join-Path $root 'LaunchBox'; $tp = Join-Path $root 'TP'; $profiles = Join-Path $tp 'UserProfiles'
        foreach ($dir in @((Join-Path $lb 'Data\Platforms'), (Join-Path $lb 'Metadata'), (Join-Path $tp 'Metadata'), $profiles)) { [void][System.IO.Directory]::CreateDirectory($dir) }
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), '<LaunchBox><Emulator><ID>emu-1</ID><Title>TeknoParrot</Title></Emulator></LaunchBox>')
        foreach ($item in @(@('TooSpicyJ', 'Too Spicy (Japan)'), @('TooSpicyU', 'Too Spicy (USA)'), @('Fantasy', 'Fantasy Soccer'))) {
            [System.IO.File]::WriteAllText((Join-Path $profiles ($item[0] + '.xml')), '<GameProfile><GamePath>C:\x\game.exe</GamePath></GameProfile>')
            [System.IO.File]::WriteAllText((Join-Path $tp ('Metadata\' + $item[0] + '.json')), ('{{"game_name":"{0}","platform":"SEGA Lindbergh Red","release_year":"2007"}}' -f $item[1]))
        }
        [TpmTestGamesDbWriter]::Build((Join-Path $lb 'Metadata\LaunchBox.Metadata.db'), @"
CREATE TABLE Games (DatabaseID INTEGER, Name TEXT, Platform TEXT, ReleaseYear INTEGER, ReleaseDate TEXT, Developer TEXT, Publisher TEXT);
CREATE TABLE GameAlternateTitles (AlternateName TEXT, DatabaseID INTEGER, Region TEXT, AltNameCompareValue TEXT);
INSERT INTO Games VALUES (11, 'Too Spicy', 'Arcade', 2007, NULL, 'Sega', 'Sega');
INSERT INTO Games VALUES (12, 'Fantasy', 'Arcade', 1990, NULL, 'Someone', 'Someone');
"@)
        $games = ''
        foreach ($item in @(@('g1', 'TooSpicyJ'), @('g2', 'TooSpicyU'), @('g3', 'Fantasy'))) {
            $games += ('<Game><ID>{0}</ID><Title>{1}</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\{1}.xml</ApplicationPath><PlayCount>3</PlayCount></Game>' -f $item[0], $item[1])
        }
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms\TeknoParrot.xml'), ('<LaunchBox>{0}{1}</LaunchBox>' -f $games, $ExtraGameXml))
        $backups = Join-Path $root 'Backups'
        # Every TeknoParrot game here is looked after, except the IDs in -NotOwned (an entry the user made or imported).
        $listed = @(([xml][System.IO.File]::ReadAllText((Join-Path $lb 'Data\Platforms\TeknoParrot.xml'))).SelectNodes('/LaunchBox/Game') | Where-Object { $_.Emulator -eq 'emu-1' -and $NotOwned -notcontains $_.ID } | ForEach-Object { [pscustomobject]@{ Id = [string]$_.ID; Platform = 'TeknoParrot'; ProfileFile = [System.IO.Path]::GetFileName([string]$_.ApplicationPath) } })
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $lb -BackupRoot $backups -Games $listed)
        return [pscustomobject]@{ Root = $lb; Tp = $tp; Profiles = $profiles; Backups = $backups; Platform = (Join-Path $lb 'Data\Platforms\TeknoParrot.xml'); Owned = (Read-TpmLaunchBoxOwned -LbRoot $lb -BackupRoot $backups) }
    }
    function Read-VerPlatform { param($Fixture) return ([xml][System.IO.File]::ReadAllText($Fixture.Platform)) }
}

Describe 'Issue 422: group the versions of one game' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'reads a region note as one region word' {
        ConvertTo-TpmRegionKey 'Japan, GDS-0026' | Should -BeExactly 'Japan'
        ConvertTo-TpmRegionKey 'JPN' | Should -BeExactly 'Japan'
        ConvertTo-TpmRegionKey 'USA' | Should -BeExactly 'USA'
        ConvertTo-TpmRegionKey 'World, Rev B' | Should -BeExactly 'Export'
        ConvertTo-TpmRegionKey '1.00.00' | Should -BeExactly ''
    }

    It 'the region the user chose in Region setup is the one most profiles are set to (Auto does not count)' {
        $dir = Join-Path $TestDrive 'region-profiles'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $field = '<GameProfile><ConfigValues><FieldInformation><CategoryName>General</CategoryName><FieldName>Region</FieldName><FieldValue>{0}</FieldValue><FieldType>Dropdown</FieldType><FieldOptions><string>Auto</string><string>Japan</string><string>USA</string></FieldOptions></FieldInformation></ConfigValues></GameProfile>'
        $paths = @()
        foreach ($item in @(@('a', 'USA'), @('b', 'USA'), @('c', 'Japan'), @('d', 'Auto'))) {
            $path = Join-Path $dir ($item[0] + '.xml')
            [System.IO.File]::WriteAllText($path, ($field -f $item[1]))
            $paths += $path
        }
        Get-TpmPreferredRegion -ProfilePaths $paths | Should -BeExactly 'USA'
        Get-TpmPreferredRegion -ProfilePaths @() | Should -BeExactly ''
    }

    It 'a preview changes nothing; a write makes one game with the other version inside it, and the default follows the chosen region' {
        # Mutation: ignore -PlanOnly (files change), pick the first entry whatever the region, or lose the version.
        $fx = New-VerFixture
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $preview = Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -PlanOnly
        $preview.Reason | Should -BeExactly 'PREVIEW'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
        (@(Format-TpmLaunchBoxGroupLine -Plan $preview.ChangePlan) -join "`n") | Should -Match '2 entries become one game. The default version is TooSpicyU \(USA\)'
        @($preview.ChangePlan.Groups).Count | Should -Be 1
        # With no region chosen, the Japan version is not the default.
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $written.Outcome | Should -BeExactly 'SAVED'
        $written.BackupVerified | Should -BeTrue
        $doc = Read-VerPlatform $fx
        @($doc.SelectNodes('/LaunchBox/Game')).Count | Should -Be 2
        $kept = $doc.SelectSingleNode('/LaunchBox/Game[ID="g2"]')
        $kept | Should -Not -BeNullOrEmpty
        $app = $doc.SelectSingleNode('/LaunchBox/AdditionalApplication')
        $app.GameID | Should -BeExactly 'g2'
        $app.ApplicationPath | Should -Be '..\TP\UserProfiles\TooSpicyJ.xml'
        $app.UseEmulator | Should -BeExactly 'true'
        $app.EmulatorId | Should -BeExactly 'emu-1'
        $app.Region | Should -BeExactly 'Japan'
        $app.PlayCount | Should -BeExactly '3'
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g3"]') | Should -Not -BeNullOrEmpty
        # Running it again has nothing left to group.
        (Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp).Outcome | Should -BeExactly 'NO_CHANGES'
        # Adding missing games later does not split the group again (the grouped version still counts as added).
        $doc = Read-VerPlatform $fx
        New-LaunchBoxGameEntry -platformGamesDoc $doc -relProfilePath '..\TP\UserProfiles\TooSpicyJ.xml' -title 'Too Spicy' -platformName 'TeknoParrot' -emulatorId 'emu-1' -lbRoot $fx.Root | Should -BeFalse
    }

    It 'the chosen region picks the default version' {
        $fx = New-VerFixture
        $index = (Get-TpmGamesDbForLaunchBox -LaunchBoxRoot $fx.Root).Index
        $plan = New-TpmLaunchBoxGroupPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Index $index -PreferredRegion 'Japan' -Owned $fx.Owned
        $plan.Groups[0].Default | Should -BeExactly 'TooSpicyJ'
        (Format-TpmLaunchBoxGroupTitle -Plan $plan -Preview) | Should -Match 'follows your region choice: Japan'
    }

    It 'does not group games of other emulators, games with different IDs, or entries with no certain match' {
        # Mutation: group by title alone -> another emulator's game or an unrelated game is pulled in.
        $fx = New-VerFixture -ExtraGameXml '<Game><ID>g9</ID><Title>Too Spicy</Title><Platform>TeknoParrot</Platform><Emulator>emu-other</Emulator><ApplicationPath>..\TP\UserProfiles\TooSpicyU.xml</ApplicationPath></Game>'
        $index = (Get-TpmGamesDbForLaunchBox -LaunchBoxRoot $fx.Root).Index
        $plan = New-TpmLaunchBoxGroupPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Index $index -Owned $fx.Owned
        @($plan.Groups).Count | Should -Be 1
        $plan.Groups[0].Count | Should -Be 2
        $xml = $plan.Plans[0].Document
        $xml.SelectSingleNode('/LaunchBox/Game[ID="g9"]') | Should -Not -BeNullOrEmpty
        $xml.SelectSingleNode('/LaunchBox/Game[ID="g3"]') | Should -Not -BeNullOrEmpty
        # Without the game list only entries that already carry the same ID are grouped, so nothing here is.
        @((New-TpmLaunchBoxGroupPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned $fx.Owned).Groups).Count | Should -Be 0
    }

    It 'a game that already has the same Games Database ID is grouped without asking the game list' {
        $fx = New-VerFixture
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>TooSpicyJ</Title>', '<Title>TooSpicyJ</Title><DatabaseID>77</DatabaseID>').Replace('<Title>TooSpicyU</Title>', '<Title>TooSpicyU</Title><DatabaseID>77</DatabaseID>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        @((New-TpmLaunchBoxGroupPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned $fx.Owned).Groups).Count | Should -Be 1
    }

    It 'an entry TeknoParrot Manager does not look after is never grouped or removed, and the screen says so' {
        # Mutation: ignore the looked-after list -> a game the user made or imported is turned into a version and its entry is deleted.
        $fx = New-VerFixture -NotOwned @('g2')
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $preview = Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp -PlanOnly
        @($preview.ChangePlan.Groups).Count | Should -Be 0
        (Format-TpmLaunchBoxGroupTitle -Plan $preview.ChangePlan -Preview) | Should -Match 'left as they are'
        (@(Format-TpmLaunchBoxGroupLine -Plan $preview.ChangePlan) -join "`n") | Should -Match 'Left as they are: 1 game that TeknoParrot Manager does not look after'
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $written.Outcome | Should -BeExactly 'NO_CHANGES'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
        @((Read-VerPlatform $fx).SelectNodes('/LaunchBox/Game')).Count | Should -Be 3
    }

    It 'a list that cannot be read stops grouping before any change' {
        # Mutation: treat a damaged list as empty or as everything -> grouping runs on a guess.
        $fx = New-VerFixture
        [System.IO.File]::WriteAllText($fx.Owned.Path, 'broken')
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $r = Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $r.Outcome | Should -BeExactly 'FAILED'
        ($r.Errors -join ' ') | Should -Match 'could not be read'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
    }

    It 'a TeknoChi game with no region is named after TeknoChi in the version picker, any other game after its profile code, and a region still wins' {
        # Mutation: always show the profile code -> LaunchBox shows a file name like ChiB instead of a word the player understands.
        Get-TpmLaunchBoxVersionLabel -Region 'USA' -EmulatorType 'TeknoChi' -Code 'ChiB' | Should -BeExactly 'USA'
        Get-TpmLaunchBoxVersionLabel -Region '' -EmulatorType 'teknochi' -Code 'ChiB' | Should -BeExactly 'TeknoChi'
        Get-TpmLaunchBoxVersionLabel -Region '' -EmulatorType 'Lindbergh' -Code 'ChiB' | Should -BeExactly 'ChiB'
        $extra = '<Game><ID>g5</ID><Title>Chi Game</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\ChiA.xml</ApplicationPath><DatabaseID>88</DatabaseID></Game><Game><ID>g6</ID><Title>Chi Game</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\ChiB.xml</ApplicationPath><DatabaseID>88</DatabaseID></Game>'
        foreach ($type in @('TeknoChi', 'Lindbergh')) {
            $fx = New-VerFixture -ExtraGameXml $extra
            [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'ChiA.xml'), '<GameProfile><GamePath>C:\x\game.exe</GamePath></GameProfile>')
            [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'ChiB.xml'), ('<GameProfile><EmulatorType>{0}</EmulatorType><GamePath>C:\x\game.exe</GamePath></GameProfile>' -f $type))
            $plan = New-TpmLaunchBoxGroupPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned $fx.Owned
            $app = $plan.Plans[0].Document.SelectSingleNode('/LaunchBox/AdditionalApplication[Version="ChiB"]')
            $app | Should -Not -BeNullOrEmpty
            $app.Name | Should -BeExactly $(if ($type -eq 'TeknoChi') { 'Chi Game (TeknoChi)' } else { 'Chi Game (ChiB)' })
        }
    }

    It 'two Japan versions of one game on different loaders get different names in the version picker' {
        # Mutation: name both after the region only -> LaunchBox lists two versions called "Wangan Tune (Japan)" and the player cannot tell them apart.
        $extra = ''
        foreach ($item in @(@('g7', 'WmmtEx'), @('g8', 'WmmtJ'), @('g9', 'WmmtChiJ'))) {
            $extra += ('<Game><ID>{0}</ID><Title>Wangan Tune</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\{1}.xml</ApplicationPath><DatabaseID>99</DatabaseID></Game>' -f $item[0], $item[1])
        }
        $fx = New-VerFixture -ExtraGameXml $extra
        foreach ($item in @(@('WmmtEx', 'cxbxr', 'Wangan Tune'), @('WmmtJ', 'cxbxr', 'Wangan Tune (Japan)'), @('WmmtChiJ', 'TeknoChi', 'Wangan Tune (Japan)'))) {
            [System.IO.File]::WriteAllText((Join-Path $fx.Profiles ($item[0] + '.xml')), ('<GameProfile><EmulatorType>{0}</EmulatorType><GamePath>C:\x\game.exe</GamePath></GameProfile>' -f $item[1]))
            [System.IO.File]::WriteAllText((Join-Path $fx.Tp ('Metadata\' + $item[0] + '.json')), ('{{"game_name":"{0}","platform":"SEGA Chihiro","release_year":"2007"}}' -f $item[2]))
        }
        $plan = New-TpmLaunchBoxGroupPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned $fx.Owned
        $names = @($plan.Plans[0].Document.SelectNodes('/LaunchBox/AdditionalApplication[Region="Japan"]') | ForEach-Object { [string]$_.Name })
        $names.Count | Should -Be 2
        $names | Should -Contain 'Wangan Tune (Japan, TeknoChi)'
        $names | Should -Contain 'Wangan Tune (Japan, cxbxr)'
    }
}

# Issue #423: keep LaunchBox in step with the TeknoParrot library.
# A missing profile does not justify removing an entry, a title the owner typed is kept, and the preview writes nothing.
Describe 'Issue 423: keep LaunchBox in step with the library' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'keeps a hand-added game with the same emulator ID and no profile while saving other changes' {
        $fx = New-VerFixture -ExtraGameXml '<Game><ID>g9</ID><Title>My hand-added game</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\Gone.xml</ApplicationPath></Game>'
        $original = (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g9"]').OuterXml
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $preview = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -BackupRoot $fx.Backups -PlanOnly
        $preview.Reason | Should -BeExactly 'PREVIEW'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
        (Format-TpmLaunchBoxSyncLine -Plan $preview.ChangePlan) | Should -Contain 'Gone from TeknoParrot: My hand-added game [TeknoParrot]. Its TeknoParrot profile is missing.'
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $written.Outcome | Should -BeExactly 'SAVED'
        $written.BackupVerified | Should -BeTrue
        $doc = Read-VerPlatform $fx
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g9"]').OuterXml | Should -BeExactly $original
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g1"]').Title | Should -BeExactly 'Too Spicy'
    }

    It 'a game whose game file is missing is not removed (a disconnected drive is not a removed game)' {
        $fx = New-VerFixture
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned $fx.Owned
        @($plan.Kept).Count + @($plan.Gone).Count | Should -Be 0
    }

    It 'a moved TeknoParrot folder gives the entry its new path' {
        $fx = New-VerFixture
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('..\TP\UserProfiles\Fantasy.xml', '..\OldTP\UserProfiles\Fantasy.xml')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $written.Outcome | Should -BeExactly 'SAVED'
        (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]').ApplicationPath | Should -Be '..\TP\UserProfiles\Fantasy.xml'
    }

    It 'an old TPM title becomes the clean title; a title the owner typed and a linked game keep theirs' {
        # Mutation: rename every title -> the owner's own name is lost.
        $fx = New-VerFixture
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>TooSpicyU</Title>', '<Title>My Spicy Game</Title>').Replace('<Title>Fantasy</Title>', '<Title>Fantasy</Title><DatabaseID>12</DatabaseID>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $written.Outcome | Should -BeExactly 'SAVED'
        $doc = Read-VerPlatform $fx
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g1"]').Title | Should -BeExactly 'Too Spicy'
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g2"]').Title | Should -BeExactly 'My Spicy Game'
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g3"]').Title | Should -BeExactly 'Fantasy'
    }

    It 'keeps a grouped version when its profile is gone' {
        $fx = New-VerFixture
        $null = Invoke-TpmLaunchBoxLibraryChange -Kind Group -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $null = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        Remove-Item -LiteralPath (Join-Path $fx.Profiles 'TooSpicyJ.xml')
        $before = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $written.Outcome | Should -BeExactly 'NO_CHANGES'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $before
        $doc = Read-VerPlatform $fx
        @($doc.SelectNodes('/LaunchBox/AdditionalApplication')).Count | Should -Be 1
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g2"]') | Should -Not -BeNullOrEmpty
    }

    It 'does not change a platform when most games have no profile (a wrong or half-restored folder)' {
        # Mutation: drop the hold-back -> pointing TPM at the wrong folder can repoint part of the library.
        $extra = ''
        foreach ($n in 1..4) { $extra += ('<Game><ID>x{0}</ID><Title>Gone {0}</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\Gone{0}.xml</ApplicationPath></Game>' -f $n) }
        $fx = New-VerFixture -ExtraGameXml $extra
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $fx.Profiles -LbRoot $fx.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $fx.Tp -Owned $fx.Owned
        @($plan.Renamed).Count | Should -Be 0
        $plan.Plans[0].Changed | Should -BeFalse
        $plan.Blocked | Should -Match 'wrong folder'
    }

    It 'an empty or missing profile folder changes nothing' {
        $fx = New-VerFixture
        $empty = Join-Path $TestDrive ('empty-' + [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($empty)
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $result = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $empty -LbRoot $fx.Root -PlatformNames @('TeknoParrot') -BackupRoot $fx.Backups -TpRoot $fx.Tp
        $result.Outcome | Should -BeExactly 'FAILED'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
    }
}

# Issue #423 (second part): a game follows its profile file when TeknoParrot gives that file a new name, and a title TeknoParrot Manager wrote
# itself is updated when TeknoParrot names the game differently. What a user sees or loses: the preview shows an update (not a removal and an
# add), the entry keeps its play count and stays looked after, a title the owner typed and an entry TeknoParrot Manager does not look after are
# never touched, anything uncertain follows nothing, a write that fails or is undone strands nothing, and a list saved by an older build still works.
# What this CANNOT prove: that TeknoParrot's real profiles keep the same GameNameInternal, loader and game file when a file is renamed (the fixture assumes it).
Describe 'Issue 423: LaunchBox follows a renamed profile file and a retitled game' {
    BeforeAll {
        # Fantasy is saved with the profile's own identity (the game name, loader and game file named inside its profile), the way TeknoParrot
        # Manager saves a game it adds.
        function New-FantasyProfileXml {
            param([string]$GameFile = 'fantasy.elf', [string]$Loader = 'Lindbergh', [string]$GameName = 'FantasySoccerGame')
            return ('<GameProfile><GameNameInternal>{2}</GameNameInternal><EmulatorType>{0}</EmulatorType><ExecutableName>{1}</ExecutableName><GamePath>C:\x\game.exe</GamePath></GameProfile>' -f $Loader, $GameFile, $GameName)
        }
        function New-FollowFixture {
            param([string[]]$NotOwned = @(), [switch]$NoName, [string]$GameName = 'FantasySoccerGame')
            $fx = New-VerFixture -NotOwned $NotOwned
            $profilePath = Join-Path $fx.Profiles 'Fantasy.xml'
            [System.IO.File]::WriteAllText($profilePath, (New-FantasyProfileXml -GameName $GameName))
            if (-not $NoName) { [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'g3'; ProfileCode = (Get-TpmProfileIdentity -ProfilePath $profilePath) })) }
            return $fx
        }
        # A new file name for the same game, with its TeknoParrot metadata beside it.
        function Rename-FantasyProfile {
            param($Fixture, [string]$NewName = 'FantasyRenamed')
            Move-Item -LiteralPath (Join-Path $Fixture.Profiles 'Fantasy.xml') -Destination (Join-Path $Fixture.Profiles ($NewName + '.xml'))
            Copy-Item -LiteralPath (Join-Path $Fixture.Tp 'Metadata\Fantasy.json') -Destination (Join-Path $Fixture.Tp ('Metadata\' + $NewName + '.json'))
        }
        # A write that may remove games carries the list the player approved (none here) where the change function asks for one.
        function Invoke-FollowSync {
            param($Fixture, [switch]$PlanOnly, [switch]$WithRemovals)
            $approval = if (-not $PlanOnly -and (Get-Command Invoke-TpmLaunchBoxLibraryChange).Parameters.ContainsKey('ApprovedRemovals')) { @{ ApprovedRemovals = @() } } else { @{} }
            return (Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $Fixture.Profiles -LbRoot $Fixture.Root -PlatformNames @('TeknoParrot') -TpRoot $Fixture.Tp -BackupRoot $Fixture.Backups -PlanOnly:$PlanOnly -WithRemovals:$WithRemovals @approval)
        }
    }
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'a profile file with a new name keeps its entry: the preview shows an update, never a removal and an add' {
        # Mutation: match by file name only -> the renamed game looks gone and is offered for removal, and adding it again makes a second entry without the play count.
        $fx = New-FollowFixture
        Rename-FantasyProfile $fx
        $platformHash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $listHash = (Get-FileHash -LiteralPath $fx.Owned.Path).Hash
        $preview = Invoke-FollowSync $fx -PlanOnly -WithRemovals
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $platformHash
        (Get-FileHash -LiteralPath $fx.Owned.Path).Hash | Should -BeExactly $listHash
        @($preview.ChangePlan.Gone).Count | Should -Be 0
        $lines = @(Format-TpmLaunchBoxSyncLine -Plan $preview.ChangePlan) -join "`n"
        $lines | Should -Match 'Follow Fantasy: its profile file has a new name, FantasyRenamed.xml \(it was Fantasy.xml\)'
        $lines | Should -Not -Match 'Remove |Gone from TeknoParrot'
        $written = Invoke-FollowSync $fx -WithRemovals
        $written.Outcome | Should -BeExactly 'SAVED'
        $doc = Read-VerPlatform $fx
        @($doc.SelectNodes('/LaunchBox/Game')).Count | Should -Be 3
        $node = $doc.SelectSingleNode('/LaunchBox/Game[ID="g3"]')
        $node.ApplicationPath | Should -Be '..\TP\UserProfiles\FantasyRenamed.xml'
        $node.PlayCount | Should -BeExactly '3'
        # Still looked after under the new name, and under the old one (Restore puts the old name back).
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $node) | Should -BeTrue
        $node.SelectSingleNode('ApplicationPath').InnerText = '..\TP\UserProfiles\Fantasy.xml'
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $node) | Should -BeTrue
        $again = Invoke-FollowSync $fx -PlanOnly -WithRemovals
        @($again.ChangePlan.Moved).Count + @($again.ChangePlan.Gone).Count | Should -Be 0
        (@(Format-TpmLaunchBoxSyncLine -Plan $again.ChangePlan) -join "`n") | Should -Not -Match 'picture'
    }

    It 'a game whose title TeknoParrot Manager wrote gets the new title; a title the owner typed, or one TeknoParrot Manager did not write, is left alone' {
        # Mutation: update any title that is not a known name -> the owner's own title, or a title from before TeknoParrot Manager kept a record, is overwritten.
        $fx = New-FollowFixture
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>Fantasy</Title>', '<Title>Fantasy Old Name</Title>').Replace('<Title>TooSpicyJ</Title>', '<Title>Spicy Old Name</Title>').Replace('<Title>TooSpicyU</Title>', '<Title>My Spicy Game</Title>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        # TeknoParrot Manager wrote the old Fantasy title, and the title g2 had before the owner typed over it. g1 has a record with no titles.
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'g3'; WrittenTitle = 'Fantasy Old Name' }, [pscustomobject]@{ Id = 'g2'; WrittenTitle = 'TooSpicyU' }))
        $preview = Invoke-FollowSync $fx -PlanOnly
        @($preview.ChangePlan.Renamed | ForEach-Object { $_.Old + ' > ' + $_.New }) | Should -Be @('Fantasy Old Name > Fantasy Soccer')
        (@(Format-TpmLaunchBoxSyncLine -Plan $preview.ChangePlan) -join "`n") | Should -Match 'A picture saved under an old name is not renamed'
        (Invoke-FollowSync $fx).Outcome | Should -BeExactly 'SAVED'
        $doc = Read-VerPlatform $fx
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g3"]').Title | Should -BeExactly 'Fantasy Soccer'
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g2"]').Title | Should -BeExactly 'My Spicy Game'
        $doc.SelectSingleNode('/LaunchBox/Game[ID="g1"]').Title | Should -BeExactly 'Spicy Old Name'
        # The new title is remembered too, so the next change of name is followed as well.
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @(Get-TpmLaunchBoxOwnedFact -Owned $owned -Id 'g3' -Name 'Titles') | Should -Be @('Fantasy Old Name', 'Fantasy Soccer')
        @(Get-TpmLaunchBoxOwnedFact -Owned $owned -Id 'g1' -Name 'Titles').Count | Should -Be 0
    }

    It 'a title TeknoParrot Manager wrote is not swapped for the profile code when TeknoParrot has no name for the game' {
        # Mutation: always follow the newest name -> a TeknoParrot folder without its metadata turns "Fantasy Soccer" into "Fantasy".
        # The profile's only name is its code, so the guard alone keeps "Fantasy Soccer" from being swapped for it.
        $fx = New-FollowFixture -GameName 'Fantasy'
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>Fantasy</Title>', '<Title>Fantasy Soccer</Title>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'g3'; WrittenTitle = 'Fantasy Soccer' }))
        Remove-Item -LiteralPath (Join-Path $fx.Tp 'Metadata\Fantasy.json')
        $plan = Invoke-FollowSync $fx -PlanOnly
        @($plan.ChangePlan.Renamed | Where-Object { $_.Id -eq 'g3' }).Count | Should -Be 0
    }

    It 'an entry TeknoParrot Manager does not look after is never followed, retitled or offered for removal' {
        # Mutation: look at every TeknoParrot-emulator entry -> an entry the user made or imported is repointed or renamed.
        $fx = New-FollowFixture -NotOwned @('g3')
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>Fantasy</Title>', '<Title>Fantasy Old Name</Title>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        Rename-FantasyProfile $fx
        $before = (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]').OuterXml
        $written = Invoke-FollowSync $fx -WithRemovals
        $written.Outcome | Should -BeExactly 'SAVED'
        @($written.ChangePlan.Gone).Count | Should -Be 0
        (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]').OuterXml | Should -BeExactly $before
    }

    It 'a profile that may be another game follows nothing: two files have the identity, another entry uses the file, or the game file or loader differs' {
        # Mutation: follow the first file with the same name -> an entry is pointed at the wrong copy or the wrong game, or two entries end up on one profile.
        $fx = New-FollowFixture
        Rename-FantasyProfile $fx
        Copy-Item -LiteralPath (Join-Path $fx.Profiles 'FantasyRenamed.xml') -Destination (Join-Path $fx.Profiles 'FantasyCopy.xml')
        $plan = Invoke-FollowSync $fx -PlanOnly
        @($plan.ChangePlan.Gone | ForEach-Object { $_.Id }) | Should -Be @('g3')
        @($plan.ChangePlan.Moved).Count | Should -Be 0
        Remove-Item -LiteralPath (Join-Path $fx.Profiles 'FantasyCopy.xml')
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('</LaunchBox>', '<Game><ID>u9</ID><Title>Mine</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\FantasyRenamed.xml</ApplicationPath></Game></LaunchBox>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        $plan = Invoke-FollowSync $fx -PlanOnly
        @($plan.ChangePlan.Gone | ForEach-Object { $_.Id }) | Should -Be @('g3')
        @($plan.ChangePlan.Moved).Count | Should -Be 0
        # A file with the same game name and loader that starts another game file is another game.
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Game><ID>u9</ID><Title>Mine</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\FantasyRenamed.xml</ApplicationPath></Game>', '')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'FantasyRenamed.xml'), (New-FantasyProfileXml -GameFile 'other-game.elf'))
        $plan = Invoke-FollowSync $fx -PlanOnly
        @($plan.ChangePlan.Gone | ForEach-Object { $_.Id }) | Should -Be @('g3')
        @($plan.ChangePlan.Moved).Count | Should -Be 0
        # Nor is one that starts the same game file under another loader.
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'FantasyRenamed.xml'), (New-FantasyProfileXml -Loader 'ElfLdr2'))
        @((Invoke-FollowSync $fx -PlanOnly).ChangePlan.Moved).Count | Should -Be 0
    }

    It 'a write that fails leaves the game looked after, and the next run finishes the job' {
        # Mutation: save the new file name only after the write, or replace the old one -> a refused or undone write strands the entry as one nobody looks after.
        $fx = New-FollowFixture
        Rename-FantasyProfile $fx
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        Mock Test-LaunchBoxRunning { $true }
        (Invoke-FollowSync $fx).Outcome | Should -BeExactly 'FAILED'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]')) | Should -BeTrue
        Mock Test-LaunchBoxRunning { $false }
        (Invoke-FollowSync $fx).Outcome | Should -BeExactly 'SAVED'
        $node = (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]')
        $node.ApplicationPath | Should -Be '..\TP\UserProfiles\FantasyRenamed.xml'
        (Test-TpmLaunchBoxOwnedGame -Owned (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups) -Node $node) | Should -BeTrue
    }

    It 'a refused write records no title, and the next run writes it and then records it' {
        # Mutation: record the new title before the write -> the list says TeknoParrot Manager wrote a title that LaunchBox never got.
        $fx = New-FollowFixture
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>Fantasy</Title>', '<Title>Fantasy Old Name</Title>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'g3'; WrittenTitle = 'Fantasy Old Name' }))
        Mock Test-LaunchBoxRunning { $true }
        (Invoke-FollowSync $fx).Outcome | Should -BeExactly 'FAILED'
        @(Get-TpmLaunchBoxOwnedFact -Owned (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups) -Id 'g3' -Name 'Titles') | Should -Be @('Fantasy Old Name')
        Mock Test-LaunchBoxRunning { $false }
        (Invoke-FollowSync $fx).Outcome | Should -BeExactly 'SAVED'
        (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]').Title | Should -BeExactly 'Fantasy Soccer'
        @(Get-TpmLaunchBoxOwnedFact -Owned (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups) -Id 'g3' -Name 'Titles') | Should -Be @('Fantasy Old Name', 'Fantasy Soccer')
    }

    It 'a list that cannot be saved after the write does not undo it, and the result says so' {
        # Mutation: let a failing list save fail the whole change, or hide it -> the owner loses a verified write, or never learns the new names are not followed later.
        $fx = New-FollowFixture
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('<Title>Fantasy</Title>', '<Title>Fantasy Old Name</Title>')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'g3'; WrittenTitle = 'Fantasy Old Name' }))
        Mock Add-TpmLaunchBoxOwnedGames { throw 'disk is full' }
        $written = Invoke-FollowSync $fx
        $written.Outcome | Should -BeExactly 'SAVED'
        $written.OwnedListNote | Should -Match 'could not save'
        (Read-VerPlatform $fx).SelectSingleNode('/LaunchBox/Game[ID="g3"]').Title | Should -BeExactly 'Fantasy Soccer'
    }

    It 'a list saved by an older build loads and still works, keeps every value when facts are added, and is filled in from the profile files' {
        # Mutation: reject or rewrite an older record -> a list saved by an earlier build looks unreadable or loses what it said.
        $fx = New-FollowFixture -NoName
        $records = '{"Id":"g3","Platform":"TeknoParrot","ProfileFile":"Fantasy.xml","How":"Adopted","When":"2026-01-01T00:00:00.0000000+00:00"},{"Id":"g2","Platform":"TeknoParrot","ProfileFile":"TooSpicyU.xml","How":"Added","When":"2026-01-02T00:00:00.0000000+00:00"},{"Id":"g8","Platform":"TeknoParrot","ProfileFile":"Gone.xml","How":"Added","When":"2026-01-03T00:00:00.0000000+00:00"}'
        [System.IO.File]::WriteAllText($fx.Owned.Path, ('{{"Schema":1,"LaunchBoxRoot":"x","AdoptAskedCount":2,"Games":[{0}]}}' -f $records))
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @($owned.Games).Count | Should -Be 3
        @(Get-TpmLaunchBoxOwnedFact -Owned $owned -Id 'g3' -Name 'ProfileCode').Count | Should -Be 0
        # It still works the old way: a moved TeknoParrot folder gives the entry its new path.
        $xml = [System.IO.File]::ReadAllText($fx.Platform).Replace('..\TP\UserProfiles\Fantasy.xml', '..\OldTP\UserProfiles\Fantasy.xml')
        [System.IO.File]::WriteAllText($fx.Platform, $xml)
        $plan = Invoke-FollowSync $fx -PlanOnly
        (@(Format-TpmLaunchBoxSyncLine -Plan $plan.ChangePlan) -join "`n") | Should -Match 'Move Fantasy: the profile is now at'
        # The step that opens the LaunchBox menu fills in the identity of the one profile that names its game, loader and game file, and nothing else changes.
        Mock Get-TpmSavedLaunchBoxFolder { $fx.Root }
        Mock Get-TpmLaunchBoxBackupRoot { $fx.Backups }
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'TooSpicyU.xml'), '<GameProfile><GameNameInternal>TooSpicyU</GameNameInternal><EmulatorType>Lindbergh</EmulatorType><GamePath>C:\x\game.exe</GamePath></GameProfile>')
        Update-TpmLaunchBoxOwnedIdentities -UserProfilesDir $fx.Profiles
        $after = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @($after.Games).Count | Should -Be 3
        $after.AdoptAskedCount | Should -Be 2
        (@($after.Games | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Id, $_.Platform, $_.ProfileFile, $_.How }) -join ';') | Should -BeExactly 'g3|TeknoParrot|Fantasy.xml|Adopted;g2|TeknoParrot|TooSpicyU.xml|Added;g8|TeknoParrot|Gone.xml|Added'
        { [datetime]$after.Games[0].When } | Should -Not -Throw
        @(Get-TpmLaunchBoxOwnedFact -Owned $after -Id 'g3' -Name 'ProfileCode')[0] | Should -Match 'FantasySoccerGame.*Lindbergh.*fantasy\.elf'
        @(Get-TpmLaunchBoxOwnedFact -Owned $after -Id 'g2' -Name 'ProfileCode').Count | Should -Be 0
        @(Get-TpmLaunchBoxOwnedFact -Owned $after -Id 'g8' -Name 'ProfileCode').Count | Should -Be 0
        # A second run has nothing to add and leaves the file as it is.
        $bytes = [System.IO.File]::ReadAllBytes($after.Path)
        Update-TpmLaunchBoxOwnedIdentities -UserProfilesDir $fx.Profiles
        [System.IO.File]::ReadAllBytes($after.Path) | Should -Be $bytes
    }
}
