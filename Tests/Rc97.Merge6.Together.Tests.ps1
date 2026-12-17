#Requires -Module Pester

# One support package built with the changes of three fix lanes present at the same time:
#   a private ZIP folder name and the PC and user names removed from the same startup log, and the PC and user names removed from
#   file names (the Ignore-list and package lane, the screens and package lane),
#   only .cfg, .rc and .ini files copied from the folder of a game that needs attention, and no private folder named in the
#   library list (the screens and package lane),
#   the TeknoParrot version and the two catalog file lines (the new-games lane).
# What this proves that each lane's own test does not: all of it holds in ONE package, and the lines one lane adds do not bring back
# a name another lane removes. What this CANNOT prove: a real PC, a real TeknoParrot install, a real upload to GitHub.

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Merge 6: one support package with the changes of three lanes together' {
    It 'keeps every private name out of the ZIP while it still carries the settings files, the library list and the catalog facts' {
        # Who it protects: a tester who posts the ZIP on a public GitHub issue.
        # Mutation: take out any one of the folder-name mask, the PC and user name mask in file names, the .cfg/.rc/.ini filter, the
        # library list filter or the catalog lines -> this test fails (and so does the test of that single change).
        Mock Get-TpmInstalledTeknoParrotVersion { '1.0.0.2365' }
        $f = New-SupportFixture
        $zips = 'Q:\PrivateFolder\Name\GameZips'
        $log = @(
            '[2026-12-01 10:00:00] Started on TESTPC01 by TesterAnna',
            "[2026-12-01 10:00:01] Startup settings -   ZIP source folder : $zips",
            '[2026-12-01 10:00:02] WARN [CONTROLS] NO_BUTTONS: No controls were found. code=ZZ_Quake'
        ) -join "`r`n"
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') ($log + "`r`n")
        Write-SupportText (Join-Path $f.Tp 'Logs\TESTPC01.log') 'run one'
        Write-SupportText (Join-Path $f.Tp 'Logs\TesterAnna_session.log') 'run two'
        $gameRoot = Add-SupportGame $f 'ZZ_Quake'
        Write-SupportText (Join-Path $gameRoot 'ID1\config.cfg') 'bind w "+forward"'
        Write-SupportText (Join-Path $gameRoot 'ID1\quake.rc') 'exec config.cfg'
        Write-SupportText (Join-Path $gameRoot 'Saves\TesterAnna\player.ini') 'volume=5'
        Write-SupportText (Join-Path $gameRoot 'my-notes.txt') 'PRIVATE-NOTE the garage code is 4711'
        [void][IO.Directory]::CreateDirectory((Join-Path $f.Root 'Client Records\January'))
        [System.IO.File]::WriteAllText((Join-Path $f.Tp 'TeknoParrotUi.exe'), 'x')
        Write-SupportText (Join-Path $f.Tp 'GameDiscovery\catalog.json') 'SECRET-CONTENT'

        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games -ZipFolders @($zips) -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $entries = @(Get-SupportZipEntries $r.PackagePath)
        $all = Get-SupportAllZipText $r.PackagePath

        # Nothing private, in any entry name or any text, and every entry name is still different.
        @($entries | Where-Object { $_ -match '(?i)TESTPC01|TesterAnna|PrivateFolder|Client Records' }) | Should -BeNullOrEmpty
        $all | Should -Not -Match '(?i)TESTPC01|TesterAnna|PrivateFolder|Client Records|PRIVATE-NOTE|garage code|SECRET-CONTENT'
        @($entries | Select-Object -Unique).Count | Should -Be $entries.Count

        # The startup log: the ZIP folder is masked and the PC and user names are masked, in the same file.
        $startup = Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt'
        $startup | Should -Match ([regex]::Escape('ZIP source folder : Q:\<zip-folder>'))
        $startup | Should -Match '<computer>'
        $startup | Should -Match '<user>'
        # The two TeknoParrot logs named after the PC and the user are still two readable, different files.
        @($entries | Where-Object { $_ -like 'diagnostics/tekno-*-Logs_computer.log.txt' }).Count | Should -Be 1
        @($entries | Where-Object { $_ -like 'diagnostics/tekno-*-Logs_user_session.log.txt' }).Count | Should -Be 1

        # The game folder: only the three settings files, the notes are not copied and the user folder name is not in the file name.
        $copies = @($entries | Where-Object { $_ -like 'metadata/games/ZZ_Quake*/cfg-*' })
        $copies.Count | Should -Be 3
        @($copies | Where-Object { $_ -like '*cfg-ID1_config.cfg.txt' }).Count | Should -Be 1
        @($copies | Where-Object { $_ -like '*cfg-ID1_quake.rc.txt' }).Count | Should -Be 1
        @($copies | Where-Object { $_ -like '*cfg-Saves_user_player.ini.txt' }).Count | Should -Be 1

        # The library list names the Games folder that is set up, and not the private folder next to TeknoParrot.
        $library = (Get-SupportZipText $r.PackagePath 'metadata/library-discovery.json') | ConvertFrom-Json
        @($library.Places | ForEach-Object { @($_.Folders) } | Where-Object { $_.IsConfiguredGamesFolder } | ForEach-Object { $_.Name }) | Should -Contain 'Games'

        # The new facts are there: the version and, by name and size only, the catalog file that exists and the one that does not.
        $all | Should -Match 'TeknoParrot: version 1\.0\.0\.2365'
        $all | Should -Match 'TeknoParrot file GameDiscovery\\catalog\.json: found, 14 bytes \(name and size only\)'
        $all | Should -Match 'TeknoParrot file Metadata\.catalog\.json: not found'
    }
}
