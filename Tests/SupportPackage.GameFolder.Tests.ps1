#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')

    function Write-AttentionLog {
        param($Fixture, [string[]]$Codes)
        $lines = foreach ($code in $Codes) { '[2026-12-01 10:00:00] WARN [CONTROLS] NO_BUTTONS: No controls were found. code=' + $code }
        Write-SupportText (Join-Path $Fixture.Script 'TeknoParrot-Manager.log') (($lines -join "`r`n") + "`r`n")
    }
}

Describe 'Support package: the game folder of a game that needs attention' {
    It 'lists at most 200 lines, copies only small settings files, and keeps the Quake files first' {
        # Who it protects: the Quake tester whose controls live in the game's own files (#637); one broken game must not flood the package.
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame $f 'ZZ_Quake'
        foreach ($index in 1..500) { Write-SupportText (Join-Path $gameRoot ('Data\file{0:D3}.dat' -f $index)) 'x' }
        Write-SupportText (Join-Path $gameRoot 'ID1\config.cfg') 'bind w "+forward"'
        Write-SupportText (Join-Path $gameRoot 'ID1\quake.rc') 'exec config.cfg'
        $big = [IO.File]::Create((Join-Path $gameRoot 'ID1\huge.cfg'))
        try { $big.SetLength(10MB) } finally { $big.Dispose() }
        foreach ($index in 1..20) { Write-SupportText (Join-Path $gameRoot ('extra{0:D2}.ini' -f $index)) ('setting=' + $index) }
        Write-SupportText (Join-Path $gameRoot 'BepInEx\plugins\plugin.json') '{"x":1}'
        Write-SupportText (Join-Path $gameRoot 'save1.sav') 'SAVE-DATA'
        Write-AttentionLog $f @('ZZ_Quake')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        $list = Get-SupportZipText $r.PackagePath (@($entries | Where-Object { $_ -like 'metadata/games/ZZ_Quake*/folder-list.txt' })[0])
        $lines = @($list -split "`r?`n" | Where-Object { $_ })
        $lines.Count | Should -Be 202
        $lines[-1] | Should -Match '^\(\d+ more not listed\)$'
        $copies = @($entries | Where-Object { $_ -like 'metadata/games/ZZ_Quake*/cfg-*.txt' })
        $copies.Count | Should -Be 12
        @($copies | Where-Object { $_ -like '*cfg-ID1_config.cfg.txt' }).Count | Should -Be 1
        @($copies | Where-Object { $_ -like '*cfg-ID1_quake.rc.txt' }).Count | Should -Be 1
        @($copies | Where-Object { $_ -like '*huge*' -or $_ -like '*plugin*' -or $_ -like '*sav*' }).Count | Should -Be 0
        (Get-SupportAllZipText $r.PackagePath) | Should -Not -Match 'SAVE-DATA'
        @($r.Records | Where-Object { $_.Source -like '*settings files over 64 KB' })[0].Status | Should -Be 'IntentionallyExcluded'
    }

    It 'copies a game''s .cfg, .rc and .ini settings files but never a text, JSON, log or batch file, and names a file in the player''s own folder without the user name' {
        # Who it protects: a player who keeps private notes (my-notes.txt, notes.json) beside a game that needs attention and shares the ZIP in public.
        # Mutation: put .txt, .json, .log and .bat back in the settings extensions of Write-TpmSupportGameFolderEvidence -> the notes are copied into the ZIP.
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame $f 'ZZ_Quake'
        Write-SupportText (Join-Path $gameRoot 'ID1\config.cfg') 'bind w "+forward"'
        Write-SupportText (Join-Path $gameRoot 'ID1\quake.rc') 'exec config.cfg'
        Write-SupportText (Join-Path $gameRoot 'Saves\TesterAnna\player.ini') 'volume=5'
        Write-SupportText (Join-Path $gameRoot 'my-notes.txt') 'PRIVATE-NOTE the garage code is 4711'
        Write-SupportText (Join-Path $gameRoot 'notes.json') '{"note":"PRIVATE-JSON"}'
        Write-SupportText (Join-Path $gameRoot 'server.log') 'PRIVATE-LOG'
        Write-SupportText (Join-Path $gameRoot 'start.bat') 'echo PRIVATE-BAT'
        Write-AttentionLog $f @('ZZ_Quake')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        $copies = @($entries | Where-Object { $_ -like 'metadata/games/ZZ_Quake*/cfg-*' })
        @($copies | Where-Object { $_ -like '*cfg-ID1_config.cfg.txt' }).Count | Should -Be 1
        @($copies | Where-Object { $_ -like '*cfg-ID1_quake.rc.txt' }).Count | Should -Be 1
        @($copies | Where-Object { $_ -like '*cfg-Saves_user_player.ini.txt' }).Count | Should -Be 1
        $copies.Count | Should -Be 3
        $all = Get-SupportAllZipText $r.PackagePath
        $all | Should -Not -Match 'PRIVATE-|garage code'
        $all | Should -Not -Match 'TesterAnna' -Because 'neither a file name nor a file holds the user name'
        # The file names are still listed, as the README says, so a support person can see that the files exist.
        $list = Get-SupportZipText $r.PackagePath (@($entries | Where-Object { $_ -like 'metadata/games/ZZ_Quake*/folder-list.txt' })[0])
        $list | Should -Match 'my-notes\.txt'
    }

    It 'lists a game outside the Games folder but copies none of its files and says why' {
        $f = New-SupportFixture
        $outside = Join-Path $f.Root 'Elsewhere\ZZ_Out'
        Write-SupportText (Join-Path $outside 'game.exe') 'x'
        Write-SupportText (Join-Path $outside 'settings.cfg') 'OUTSIDE-SETTING'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Out.xml') ('<GameProfile><GamePath>' + (Join-Path $outside 'game.exe') + '</GamePath></GameProfile>')
        Write-AttentionLog $f @('ZZ_Out')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $entries = Get-SupportZipEntries $r.PackagePath
        @($entries | Where-Object { $_ -like 'metadata/games/ZZ_Out*/cfg-*' }).Count | Should -Be 0
        $list = Get-SupportZipText $r.PackagePath (@($entries | Where-Object { $_ -like 'metadata/games/ZZ_Out*/folder-list.txt' })[0])
        $list | Should -Match 'File contents were not copied because this game is outside your Games folder\.'
        $list | Should -Match 'settings\.cfg'
        (Get-SupportAllZipText $r.PackagePath) | Should -Not -Match 'OUTSIDE-SETTING'
    }

    It 'writes TPM''s rule row and the rules file it came from, or says no updated rules were loaded' {
        $game = [pscustomobject]@{ Title = 'Quake Arcade'; Label = 'Quake Arcade (ZZ_Quake)'; Source = 'Game: Quake Arcade (ZZ_Quake)'; FileKey = 'Quake Arcade (ZZ_Quake)' }
        $rulesRoot = Join-Path $TestDrive ('rules-' + [guid]::NewGuid().ToString('N'))
        Write-SupportText (Join-Path $rulesRoot 'game-rules.json') '{"Version":2}'
        $script:TpmGameRulesOverlay = $null
        $none = Get-TpmSupportGuideNote -Code 'ZZ_Quake' -Game $game -RulesRoot $rulesRoot
        $none.RulesSource | Should -Match 'no updated rules'
        $none.Row | Should -BeNullOrEmpty
        $script:TpmGameRulesOverlay = [pscustomobject]@{ Version = 2; Games = @{ ZZ_Quake = [pscustomobject]@{ Disposition = 'needs-own-archive'; Reason = 'The guide names 1 extra archive.' } } }
        try {
            $note = Get-TpmSupportGuideNote -Code 'ZZ_Quake' -Game $game -RulesRoot $rulesRoot
            $note.RulesSource | Should -Be 'updated copy'
            $note.RulesVersion | Should -Be '2'
            $note.Row.Disposition | Should -Be 'needs-own-archive'
            $note.GameNotesEntryName | Should -Be 'Quake Arcade'
            $note.RulesFileSha256 | Should -Be (Get-FileHash -LiteralPath (Join-Path $rulesRoot 'game-rules.json') -Algorithm SHA256).Hash
        } finally { $script:TpmGameRulesOverlay = $null }
    }
}
