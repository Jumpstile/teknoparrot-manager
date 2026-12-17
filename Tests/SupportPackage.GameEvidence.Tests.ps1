#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')

    function Write-AttentionLog {
        param($Fixture, [string[]]$Codes)
        $lines = foreach ($code in $Codes) { '[2026-12-01 10:00:00] WARN [CONTROLS] NO_BUTTONS: No controls were found. code=' + $code }
        Write-SupportText (Join-Path $Fixture.Script 'TeknoParrot-Manager.log') (($lines -join "`r`n") + "`r`n")
    }
    function Get-GameEvidenceEntry {
        param([string]$Path, [string]$Leaf)
        return @(Get-SupportZipEntries $Path | Where-Object { $_ -like ('metadata/games/*/' + $Leaf) })
    }
}

Describe 'Support package: evidence for a game that needs attention' {
    BeforeEach {
        $script:f = New-SupportFixture
        $exe = Join-Path $f.Games 'ZZ_Quake\ZZ_Quake.exe'
        [void](Add-SupportGame $f 'ZZ_Quake')
        $guid = '6f1d2b61-d5a0-11cf-bfc7-444553540000'
        $profile = '<GameProfile><GameName>Quake</GameName><GamePath>' + $exe + '</GamePath><GamePath2>C:\Users\TesterAnna\Games\two.exe</GamePath2><Is64Bit>true</Is64Bit><OnlineID>ONLINE-ID-1234</OnlineID>' +
            '<ConfigValues><FieldInformation><CategoryName>Online</CategoryName><FieldName>Server Password</FieldName><FieldType>Text</FieldType><FieldValue>hunter2</FieldValue></FieldInformation>' +
            '<FieldInformation><CategoryName>General</CategoryName><FieldName>Input API</FieldName><FieldType>Dropdown</FieldType><FieldValue>DirectInput</FieldValue></FieldInformation></ConfigValues>' +
            '<JoystickButtons>' +
            '<JoystickButtons><ButtonName>P1 Start</ButtonName><InputMapping>P1Start</InputMapping><HideWithRawInputTrackball>true</HideWithRawInputTrackball></JoystickButtons>' +
            '<JoystickButtons><ButtonName>P1 Left</ButtonName><InputMapping>P1Left</InputMapping><BindNameDi>Keyboard Button Return</BindNameDi><DirectInputButton><JoystickGuid>' + $guid + '</JoystickGuid><Button>203</Button></DirectInputButton></JoystickButtons>' +
            '<JoystickButtons><ButtonName>P1 Right</ButtonName><InputMapping>P1Right</InputMapping><BindNameDi>Keyboard Button Return</BindNameDi><DirectInputButton><JoystickGuid>' + $guid + '</JoystickGuid><Button>203</Button></DirectInputButton></JoystickButtons>' +
            '</JoystickButtons></GameProfile>'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Quake.xml') $profile
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Quake.xml.bak') '<GameProfile/>'
        Write-AttentionLog $f @('ZZ_Quake')
    }

    It 'keeps the raw control entries and removes private values from the profile copy' {
        # Who it protects: the #630 tester whose empty entries carried the HideWith children that hid the cause.
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $entry = @(Get-GameEvidenceEntry $r.PackagePath 'userprofile.xml.txt')
        $entry.Count | Should -Be 1
        $text = Get-SupportZipText $r.PackagePath $entry[0]
        $text | Should -Match 'HideWithRawInputTrackball'
        $text | Should -Match '6f1d2b61-d5a0-11cf-bfc7-444553540000'
        $text | Should -Match '&lt;user-profile&gt;'
        $text | Should -Not -Match 'ONLINE-ID-1234|hunter2|TesterAnna'
        $text | Should -Match "`n  <GameName>Quake</GameName>"
        (Get-GameEvidenceEntry $r.PackagePath 'gameprofile.xml.txt').Count | Should -Be 0
    }

    It 'lists every control entry with its key and marks the empty slot' {
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $controls = Get-SupportZipText $r.PackagePath (@(Get-GameEvidenceEntry $r.PackagePath 'controls.txt')[0])
        $controls | Should -Match '^Input API: DirectInput'
        $controls | Should -Match 'P1 Start \(P1Start, no analog type\) \| saved: [^|]*empty slot yes'
        $controls | Should -Match 'P1 Left \(P1Left, no analog type\) \| saved: [^|]*Keyboard Button Return[^|]*button 203[^|]*empty slot no'
        $controls | Should -Match 'shipped: not in this file'
    }

    It 'records file facts, neighbours and game file facts, and never writes to the profile' {
        $before = (Get-Item -LiteralPath (Join-Path $f.Profiles 'ZZ_Quake.xml')).LastWriteTimeUtc
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $facts = (Get-SupportZipText $r.PackagePath (@(Get-GameEvidenceEntry $r.PackagePath 'profile-evidence.json')[0])) | ConvertFrom-Json
        $facts.Files.userprofile.Exists | Should -BeTrue
        $facts.Files.userprofile.LockedByOtherProgram | Should -BeFalse
        @($facts.Files.userprofile.OtherFilesWithThisCode) | Should -Contain 'ZZ_Quake.xml.bak'
        $facts.Files.gameprofile.Exists | Should -BeFalse
        $facts.GameFiles.GamePath.Exists | Should -BeTrue
        $facts.GameFiles.GamePath.InsideGamesFolder | Should -BeTrue
        $facts.GameFiles.GamePath2.Path | Should -Be '<user-profile>'
        $facts.ProfileSaysIs64Bit | Should -Be 'true'
        $facts.DatCheck | Should -Match '^not run'
        (Get-Item -LiteralPath (Join-Path $f.Profiles 'ZZ_Quake.xml')).LastWriteTimeUtc | Should -Be $before
    }

    It 'reports a keyboard key used twice by one player and the key-number table' {
        # Who it protects: the #632 tester whose two controls shared one key.
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $doc = (Get-SupportZipText $r.PackagePath 'metadata/controls-evidence.json') | ConvertFrom-Json
        $table = @($doc.KeyboardTables | Where-Object Code -eq 'ZZ_Quake')[0]
        @($table.Rows).Count | Should -Be 2
        @($table.Rows | Where-Object Conflict).Count | Should -Be 2
        $pair = @($doc.KeyboardKeyNumbers.Rows | Where-Object { $_.BindNameDi -eq 'Keyboard Button Return' })[0]
        $pair.Button | Should -Be '203'
        $pair.Count | Should -Be 2
    }

    It 'leaves a profile over 256 KB out, says so, and marks the package partial' {
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Quake.xml') ('<GameProfile><GamePath>' + (Join-Path $f.Games 'ZZ_Quake\ZZ_Quake.exe') + '</GamePath><!--' + ('x' * 300000) + '--></GameProfile>')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $r.Partial | Should -BeTrue
        (Get-GameEvidenceEntry $r.PackagePath 'userprofile.xml.txt').Count | Should -Be 0
        @($r.PartialReasons) -join ' ' | Should -Match 'over 256 KB'
        @($r.Records | Where-Object { $_.Source -like '*saved profile XML' })[0].Status | Should -Be 'IntentionallyExcluded'
    }

    It 'gives a game outside the Games folder both profile files' {
        # Who it protects: a tester whose game sits outside the Games folder; the evidence must not depend on where the game is.
        $outsideExe = Join-Path $f.Root 'Elsewhere\ZZ_Out\game.exe'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Out.xml') ('<GameProfile><GamePath>' + $outsideExe + '</GamePath><JoystickButtons><JoystickButtons><ButtonName>P1 Start</ButtonName><InputMapping>P1Start</InputMapping></JoystickButtons></JoystickButtons></GameProfile>')
        Write-SupportText (Join-Path $f.Tp 'GameProfiles\ZZ_Out.xml') '<GameProfile><JoystickButtons><JoystickButtons><ButtonName>P1 Start</ButtonName><InputMapping>P1Start</InputMapping></JoystickButtons></JoystickButtons></GameProfile>'
        Write-AttentionLog $f @('ZZ_Quake', 'ZZ_Out')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/ZZ_Out*/userprofile.xml.txt' }).Count | Should -Be 1
        @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/ZZ_Out*/gameprofile.xml.txt' }).Count | Should -Be 1
        $facts = (Get-SupportZipText $r.PackagePath (@(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/ZZ_Out*/profile-evidence.json' })[0])) | ConvertFrom-Json
        $facts.GameFiles.GamePath.InsideGamesFolder | Should -BeFalse
        $facts.GameFiles.GamePath.Exists | Should -BeFalse
    }

    It 'flags two games whose game files share one folder' {
        # Who it protects: the tester whose profile points into another game's folder (#640, #441).
        $pack = Join-Path $f.Games 'Pack'
        Write-SupportText (Join-Path $pack 'one.exe') 'x'
        Write-SupportText (Join-Path $pack 'two.exe') 'x'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_One.xml') ('<GameProfile><GamePath>' + (Join-Path $pack 'one.exe') + '</GamePath></GameProfile>')
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Two.xml') ('<GameProfile><GamePath>' + (Join-Path $pack 'two.exe') + '</GamePath></GameProfile>')
        Write-AttentionLog $f @('ZZ_One')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $must = (Get-SupportZipText $r.PackagePath 'metadata/must-collect.json') | ConvertFrom-Json
        @($must.Games.Code | Sort-Object) | Should -Be @('ZZ_One', 'ZZ_Two')
        @(@($must.Games | Where-Object Code -eq 'ZZ_Two')[0].Reasons) | Should -Contain 'path:shared-folder'
        $facts = (Get-SupportZipText $r.PackagePath (@(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/ZZ_One*/profile-evidence.json' })[0])) | ConvertFrom-Json
        @($facts.SharedFolderWith) | Should -Be @('ZZ_Two')
        $facts.WrongFolderRule | Should -Be 'shared-folder'
    }
}

Describe 'Support package: a TeknoChi profile keeps the Online ID out of the profile copy' {
    It 'blanks the Online ID and Online Secret fields in both profile copies and keeps ordinary fields' {
        # Who it protects: a player of a networked TeknoChi game (Mahjong, Quest of D, Golf) whose profile holds the Online ID as a Network field, not as an OnlineID element.
        # Mutation: redact only an OnlineID element -> the Online ID field value appears in the snapshot and in the XML copy.
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml('<GameProfile><GameName>MJ3</GameName><ConfigValues>' +
            '<FieldInformation><CategoryName>Network</CategoryName><FieldName>OnlineID</FieldName><FieldType>Text</FieldType><FieldValue>FIELD-ONLINE-ID-5678</FieldValue></FieldInformation>' +
            '<FieldInformation><CategoryName>Network</CategoryName><FieldName>OnlineSecret</FieldName><FieldType>Text</FieldType><FieldValue>FIELD-ONLINE-SECRET-9012</FieldValue></FieldInformation>' +
            '<FieldInformation><CategoryName>Video</CategoryName><FieldName>CRT Shader</FieldName><FieldType>Dropdown</FieldType><FieldValue>Default</FieldValue></FieldInformation>' +
            '</ConfigValues></GameProfile>')
        $snapshot = Get-TpmSupportProfileSnapshotText -Document $doc -GameCode 'TeknoChiMJ3' -ProfileName 'TeknoChiMJ3.xml'
        $copyPath = Join-Path $TestDrive 'teknochi-copy.xml.txt'
        [void](Save-TpmSupportRedactedXml -Document $doc.CloneNode($true) -Path $copyPath)
        $copy = [System.IO.File]::ReadAllText($copyPath)
        foreach ($text in @($snapshot, $copy)) { $text | Should -Not -Match 'FIELD-ONLINE-ID-5678|FIELD-ONLINE-SECRET-9012' }
        $snapshot | Should -Match 'Field=OnlineID; Type=Text; Value=<redacted-field>'
        $snapshot | Should -Match 'Field=CRT Shader; Type=Dropdown; Value=Default'
        $copy | Should -Match '<FieldValue>Default</FieldValue>'
    }
}
