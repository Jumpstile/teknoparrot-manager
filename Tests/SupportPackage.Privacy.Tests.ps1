#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Support package privacy' {
    It 'removes e-mail addresses, the PC name and the Windows user name from every file in the ZIP' {
        # Who it protects: a tester who posts the ZIP on a public GitHub issue.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') ("[2026-12-01 10:00:00] Started on TESTPC01 by TesterAnna`r`n[2026-12-01 10:00:01] Mail anna.tester@example.com failed`r`n[2026-12-01 10:00:02] Folder C:\Users\TesterAnna\Desktop\x`r`n[2026-12-01 10:00:03] password=topsecret`r`n")
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-ActionItems.txt') 'Report for testpc01'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        foreach ($entry in (Get-SupportZipEntries $r.PackagePath)) {
            $text = Get-SupportZipText $r.PackagePath $entry
            $text | Should -Not -Match '(?i)TESTPC01|TesterAnna|anna\.tester@example\.com|topsecret' -Because $entry
        }
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match '<computer>'
    }

    It 'removes the PC name and the Windows user name from the names of the files in the ZIP and keeps every name different' {
        # Who it protects: a tester who posts the ZIP on a public GitHub issue and has a TeknoParrot log named after the PC or the user.
        # The file text was already cleaned; the entry name kept the name, because the file name cleaner only removed punctuation.
        # Mutation: take the PC and user name masking out of Get-TpmSupportSafeName -> the entries are named Logs_TESTPC01.log and Logs_TesterAnna_session.log.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Tp 'Logs\TESTPC01.log') 'run one'
        Write-SupportText (Join-Path $f.Tp 'Logs\TesterAnna_session.log') 'run two'
        Write-SupportText (Join-Path $f.Tp 'Logs\computer.log') 'a real file that is called computer'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $entries = @(Get-SupportZipEntries $r.PackagePath)
        @($entries | Where-Object { $_ -match '(?i)TESTPC01|TesterAnna' }) | Should -BeNullOrEmpty
        # The manifest says where each file came from and went to, so it is checked with every other file's text.
        (Get-SupportAllZipText $r.PackagePath) | Should -Not -Match '(?i)TESTPC01|TesterAnna'
        @($entries | Where-Object { $_ -like 'diagnostics/tekno-*-Logs_computer.log.txt' }).Count | Should -Be 2 -Because 'the PC-named log and the real computer.log are two files'
        @($entries | Where-Object { $_ -like 'diagnostics/tekno-*-Logs_user_session.log.txt' }).Count | Should -Be 1
        @($entries | Select-Object -Unique).Count | Should -Be $entries.Count
    }

    It 'ignores a PC or user name shorter than three characters so ordinary words stay readable' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') "[2026-12-01 10:00:00] go to pc now`r`n"
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ComputerName 'pc' -UserName 'go'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match 'go to pc now'
    }

    It 'removes a user folder from JSON values, nested objects and single-item lists' {
        # JSON doubles every backslash, so only redacting before serializing catches the path.
        $stage = Join-Path $TestDrive ('json-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $stage 'metadata'))
        Write-TpmSupportMetadataJson -StageDirectory $stage -Name 'x.json' -Object ([ordered]@{
            Path = 'C:\Users\Someone\x'
            Nested = [ordered]@{ Items = @('D:\Users\Other\y') }
            Object = [pscustomobject]@{ Share = '\\box\games\z' }
        })
        $text = [IO.File]::ReadAllText((Join-Path $stage 'metadata\x.json'))
        $text | Should -Not -Match 'Someone|Other|box'
        $json = $text | ConvertFrom-Json
        $json.Path | Should -Be '<user-profile>'
        $json.Object.Share | Should -Be '<network-path>'
        @($json.Nested.Items).Count | Should -Be 1
        @($json.Nested.Items)[0] | Should -Be '<user-profile>'
    }

    It 'removes the Games and ZIP folder names outside the user folder from the startup log, and keeps the drive and the folders below them' {
        # Who it protects: a tester who keeps games under a private family folder name and posts the ZIP on a public GitHub issue.
        # Mutation: leave Libraries out of the private names -> the folder names stay in the log.
        $f = New-SupportFixture
        $games = 'Q:\PrivateFolder\Name\Games'
        $zips = 'Q:\PrivateFolder\Name\GameZips'
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') ("[2026-12-01 10:00:00] Startup settings -   Games install folder : $games`r`n[2026-12-01 10:00:01] Startup settings -   ZIP source folder : $zips`r`n[2026-12-01 10:00:02] Registered Cool -> $games\Cool Game\game.exe`r`n[2026-12-01 10:00:03] No game file in $($games.ToUpperInvariant())\Other Game\data`r`n")
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ApprovedGamesRoot $games -ZipFolders @($zips) -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        foreach ($entry in (Get-SupportZipEntries $r.PackagePath)) {
            (Get-SupportZipText $r.PackagePath $entry) | Should -Not -Match 'PrivateFolder' -Because $entry
        }
        $log = Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt'
        $log | Should -Match ([regex]::Escape('Games install folder : Q:\<games-folder>'))
        $log | Should -Match ([regex]::Escape('ZIP source folder : Q:\<zip-folder>'))
        $log | Should -Match ([regex]::Escape('Registered Cool -> Q:\<games-folder>\Cool Game\game.exe'))
        $log | Should -Match ([regex]::Escape('No game file in Q:\<games-folder>\Other Game\data'))
    }

    It 'masks only the configured folder: a sibling folder that starts with the same letters, and the other settings, stay readable' {
        $games = 'Q:\Family\Games'
        $previous = Get-Variable -Name TpmSupportPrivateNames -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        try {
            $script:TpmSupportPrivateNames = [pscustomobject]@{ Computer = ''; User = ''; Libraries = @(Get-TpmSupportLibraryMasks -GamesRoot ($games + '\') -ZipFolders @($null, '', 'C:\')) }
            $text = (Redact-TpmSupportText -Text ("in $games.`r`nnext to Q:\Family\Games2\x and Q:\Family\Games-old`r`nLaunchBox D:\LaunchBox")).Text
        } finally { $script:TpmSupportPrivateNames = $previous }
        $text | Should -Match ([regex]::Escape('in Q:\<games-folder>.'))
        $text | Should -Match ([regex]::Escape('Q:\Family\Games2\x'))
        $text | Should -Match ([regex]::Escape('Q:\Family\Games-old'))
        $text | Should -Match ([regex]::Escape('D:\LaunchBox'))
    }
}
