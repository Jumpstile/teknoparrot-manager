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
