#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
    if (-not (Get-Command Get-MpThreatDetection -ErrorAction SilentlyContinue)) { function global:Get-MpThreatDetection { } }

    function Write-AttentionLog {
        param($Fixture, [string[]]$Codes)
        $lines = foreach ($code in $Codes) { '[2026-12-01 10:00:00] WARN [CONTROLS] NO_BUTTONS: No controls were found. code=' + $code }
        Write-SupportText (Join-Path $Fixture.Script 'TeknoParrot-Manager.log') (($lines -join "`r`n") + "`r`n")
    }
}

Describe 'Support package: TeknoParrot and TeknoParrotUI facts' {
    It 'reads IsLoggedIn and every other TeknoParrotUI setting, hiding private-looking names and long values' {
        # Who it protects: the tester whose sign-in state decides whether an online game can start, without leaking the account.
        $root = Join-Path $TestDrive ('tp-' + [guid]::NewGuid().ToString('N'))
        Write-SupportText (Join-Path $root 'ParrotData.xml') ('<ParrotData><Language>English</Language><IsLoggedIn>true</IsLoggedIn><OnlineID>ONLINE-ID-1234</OnlineID><UserName>TesterAnna</UserName><EmailAddress>anna@example.com</EmailAddress><LastTheme>Dark</LastTheme><Mystery>' + ('x' * 300) + '</Mystery><TpoApiKey>KEY-VALUE</TpoApiKey><Group><A>1</A></Group></ParrotData>')
        $facts = Get-TpmSupportTeknoParrotSettings -Root $root
        $facts.IsLoggedIn | Should -BeTrue
        $facts.OtherSettings['LastTheme'] | Should -Be 'Dark'
        $facts.OtherSettings['OnlineID'] | Should -Be '<hidden, 14 characters>'
        $facts.OtherSettings['UserName'] | Should -Match '^<hidden'
        $facts.OtherSettings['EmailAddress'] | Should -Match '^<hidden'
        $facts.OtherSettings['TpoApiKey'] | Should -Match '^<hidden'
        $facts.OtherSettings['Mystery'] | Should -Be '<hidden, 300 characters>'
        $facts.OtherSettings['Group'] | Should -Match '^<hidden'
        (($facts | ConvertTo-Json -Depth 5) -join '') | Should -Not -Match 'ONLINE-ID-1234|TesterAnna|anna@example|KEY-VALUE'
    }

    It 'says IsLoggedIn is not recorded when the file does not say' {
        $root = Join-Path $TestDrive ('tp-' + [guid]::NewGuid().ToString('N'))
        Write-SupportText (Join-Path $root 'ParrotData.xml') '<ParrotData><Language>English</Language></ParrotData>'
        (Get-TpmSupportTeknoParrotSettings -Root $root).IsLoggedIn | Should -Be 'not recorded'
    }

    It 'finds online-only profiles from the first 64 KB of each file without reading the rest' {
        $dir = Join-Path $TestDrive ('profiles-' + [guid]::NewGuid().ToString('N'))
        Write-SupportText (Join-Path $dir 'ONLY1.xml') '<GameProfile><IsTpoExclusive>true</IsTpoExclusive></GameProfile>'
        Write-SupportText (Join-Path $dir 'OFFLINE.xml') '<GameProfile><IsTpoExclusive>false</IsTpoExclusive></GameProfile>'
        Write-SupportText (Join-Path $dir 'LATE.xml') ('<GameProfile>' + (' ' * 20000) + '<IsTpoExclusive>true</IsTpoExclusive></GameProfile>')
        Write-SupportText (Join-Path $dir 'TOOFAR.xml') ('<GameProfile>' + (' ' * 70000) + '<IsTpoExclusive>true</IsTpoExclusive></GameProfile>')
        @(Get-TpmSupportTpoOnlyCodes -GameProfilesDir $dir | Sort-Object) | Should -Be @('LATE', 'ONLY1')
        @(Get-TpmSupportTpoOnlyCodes -GameProfilesDir (Join-Path $dir 'missing')).Count | Should -Be 0
    }

    It 'tells whether TeknoParrot is running and whether it is this folder or another copy, without recording a path' {
        # Who it protects: the #631 tester who has two TeknoParrot copies or has TeknoParrotUI open while TPM saves.
        $root = Join-Path $TestDrive 'TPRoot'
        Mock Get-Process {
            @(
                [pscustomobject]@{ Id = 11; StartTime = [datetime]'2026-12-01T10:00:00'; MainModule = [pscustomobject]@{ FileName = (Join-Path $root 'TeknoParrotUi.exe'); FileVersionInfo = [pscustomobject]@{ FileVersion = '1.0.2353.0' } } }
                [pscustomobject]@{ Id = 12; StartTime = [datetime]'2026-12-01T10:05:00'; MainModule = [pscustomobject]@{ FileName = 'D:\Other\TeknoParrotUi.exe'; FileVersionInfo = [pscustomobject]@{ FileVersion = '1.0.2300.0' } } }
            )
        }
        $running = Get-TpmSupportRunningFacts -TeknoParrotRoot $root
        $running.Count | Should -Be 2
        $running.Items[0].PathKind | Should -Be 'this TeknoParrot folder'
        $running.Items[1].PathKind | Should -Be 'another folder (redacted)'
        $running.Items[0].FileVersion | Should -Be '1.0.2353.0'
        ($running | ConvertTo-Json -Depth 4) | Should -Not -Match 'D:|TPRoot'
    }

    It 'puts Running and the online-only list in system-facts.json' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Tp 'GameProfiles\ONLY1.xml') '<GameProfile><IsTpoExclusive>true</IsTpoExclusive></GameProfile>'
        Mock Get-Process -ParameterFilter { $Name } { @([pscustomobject]@{ Id = 11; StartTime = [datetime]'2026-12-01T10:00:00'; MainModule = [pscustomobject]@{ FileName = (Join-Path $f.Tp 'TeknoParrotUi.exe'); FileVersionInfo = [pscustomobject]@{ FileVersion = '1.0.2353.0' } } }) }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        $facts = (Get-SupportZipText $r.PackagePath 'metadata/system-facts.json') | ConvertFrom-Json
        $facts.TeknoParrot.Running.Count | Should -Be 1
        @($facts.TeknoParrot.TpoOnlyCodes.Codes) | Should -Be @('ONLY1')
    }

    It 'lists recent Windows Security detections, newest 30, with user folders removed' {
        # Who it protects: the #467 tester whose game file was quarantined while extracting.
        Mock Get-MpThreatDetection {
            @(1..40 | ForEach-Object { [pscustomobject]@{ InitialDetectionTime = (Get-Date).AddDays(-1).AddMinutes(-$_); ThreatID = (1000 + $_); Resources = @('file:_C:\Users\Someone\Games\x' + $_ + '.exe') } }) +
            @([pscustomobject]@{ InitialDetectionTime = (Get-Date).AddDays(-45); ThreatID = 9; Resources = @('file:_C:\old.exe') })
        }
        $result = Get-TpmSupportDefenderDetections
        $result.Count | Should -Be 30
        $result.Detections[0].ThreatId | Should -Be '1001'
        ($result | ConvertTo-Json -Depth 5) | Should -Not -Match 'Someone|old\.exe'
    }

    It 'copies other TeknoParrotUI log files, newest 6, the newest 512 KB each, and skips TPM and profile folders' {
        $f = New-SupportFixture
        foreach ($index in 1..8) {
            $path = Join-Path $f.Tp ('Other\run{0}.log' -f $index)
            Write-SupportText $path ('line from run ' + $index)
            (Get-Item -LiteralPath $path).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(-$index)
        }
        Write-SupportText (Join-Path $f.Tp 'GameProfiles\skipped.log') 'SKIP-PROFILES'
        Write-SupportText (Join-Path $f.Tp 'TeknoParrotManager\skipped.log') 'SKIP-MANAGER'
        Write-SupportText (Join-Path $f.Tp 'A\B\C\toodeep.log') 'SKIP-DEEP'
        Write-SupportText (Join-Path $f.Tp 'Big\huge.log') (("old line`r`n") * 60000 + "newest line`r`n")
        (Get-Item -LiteralPath (Join-Path $f.Tp 'Big\huge.log')).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(1)
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        $all = Get-SupportAllZipText $r.PackagePath
        $all | Should -Not -Match 'SKIP-PROFILES|SKIP-MANAGER|SKIP-DEEP'
        $all | Should -Match 'newest line'
        $all | Should -Match 'Older lines were left out because this file is over 512 KB'
        @($r.Records | Where-Object { $_.Source -like 'TeknoParrot:Other\run*' -and $_.Status -eq 'Collected' }).Count | Should -Be 5
        @($r.Records | Where-Object { $_.Source -like 'TeknoParrot:Other\run*' -and $_.Status -eq 'Collected' } | ForEach-Object { $_.Source }) | Should -Not -Contain 'TeknoParrot:Other\run6.log'
    }

    It 'records online-only and sign-in facts for a game that needs attention without a play verdict' {
        $f = New-SupportFixture
        [void](Add-SupportGame $f 'ONLY1')
        Write-SupportText (Join-Path $f.Tp 'GameProfiles\ONLY1.xml') '<GameProfile><IsTpoExclusive>true</IsTpoExclusive></GameProfile>'
        Write-SupportText (Join-Path $f.Tp 'ParrotData.xml') '<ParrotData><IsLoggedIn>false</IsLoggedIn></ParrotData>'
        Write-AttentionLog $f @('ONLY1')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $facts = (Get-SupportZipText $r.PackagePath (@(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/games/ONLY1*/profile-evidence.json' })[0])) | ConvertFrom-Json
        $facts.PlayFacts.TpoOnly | Should -Be 'yes'
        $facts.PlayFacts.SignedIn | Should -Be 'no'
        $facts.PlayFacts.GameFileExists | Should -BeTrue
        ($facts | ConvertTo-Json -Depth 6) | Should -Not -Match '(?i)play available'
    }

    It 'collects the emulator cores'' own session logs, lists them in the manifest and removes private values' {
        # Who it protects: the tester whose game failed inside TeknoNaomi, where the only clue is <Core>\logs\session-*\stderr.log (three folders deep, never reached by the other scans).
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Tp 'TeknoNaomi\logs\session-20261213-1\stderr.log') ('core error at C:\Users\SomeTester\Games\x.exe' + "`r`n" + 'password=hunter2' + "`r`n")
        Write-SupportText (Join-Path $f.Tp 'TeknoNaomi\logs\session-20261213-1\stdout.log') 'core says hello'
        Write-SupportText (Join-Path $f.Tp 'TeknoNaomi\logs\session-20261213-1\other.txt') 'NOT-A-CORE-LOG'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        $entries = @(Get-SupportZipEntries $r.PackagePath)
        @($entries | Where-Object { $_ -match '^diagnostics/tekno-\d+-TeknoNaomi_logs_session-20261213-1_stderr\.log\.txt$' }).Count | Should -Be 1
        @($entries | Where-Object { $_ -match '^diagnostics/tekno-\d+-TeknoNaomi_logs_session-20261213-1_stdout\.log\.txt$' }).Count | Should -Be 1
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match ([regex]::Escape('TeknoParrot:TeknoNaomi\logs\session-20261213-1\stderr.log'))
        $manifest | Should -Match ([regex]::Escape('TeknoParrot:TeknoNaomi\logs\session-20261213-1\stdout.log'))
        $all = Get-SupportAllZipText $r.PackagePath
        $all | Should -Match 'core says hello'
        $all | Should -Not -Match 'SomeTester|hunter2|NOT-A-CORE-LOG'
        (Get-SupportZipText $r.PackagePath 'README.txt') | Should -Match 'newest session logs that TeknoParrot''s emulator cores wrote'
    }

    It 'keeps only the newest 3 session folders of a core and the newest 2 loose .log files in its logs folder' {
        $f = New-SupportFixture
        foreach ($n in 1..4) {
            foreach ($name in @('stdout.log', 'stderr.log')) {
                $path = Join-Path $f.Tp ('TeknoNaomi\logs\session-{0}\{1}' -f $n, $name)
                Write-SupportText $path ('MARK-S{0}-{1}' -f $n, $name)
                (Get-Item -LiteralPath $path).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(-10 + $n)
            }
        }
        # Six newer log files fill the 6 slots of the wide scan, so the loose core logs can only come from the core collector.
        foreach ($n in 1..6) {
            $path = Join-Path $f.Tp ('Other\run{0}.log' -f $n)
            Write-SupportText $path ('line from run ' + $n)
            (Get-Item -LiteralPath $path).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes($n)
        }
        foreach ($n in 1..3) {
            $path = Join-Path $f.Tp ('TeknoNaomi\logs\loose{0}.log' -f $n)
            Write-SupportText $path ('MARK-LOOSE{0}' -f $n)
            (Get-Item -LiteralPath $path).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(-10 + $n)
        }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        $all = Get-SupportAllZipText $r.PackagePath
        foreach ($n in 2..4) { $all | Should -Match ('MARK-S{0}-stdout\.log' -f $n) }
        $all | Should -Not -Match 'MARK-S1-'
        $all | Should -Match 'MARK-LOOSE2'
        $all | Should -Match 'MARK-LOOSE3'
        $all | Should -Not -Match 'MARK-LOOSE1'
    }

    It 'does not let libs\CefSharp\debug.log take one of the 6 other-log slots' {
        $f = New-SupportFixture
        foreach ($index in 1..7) {
            $path = Join-Path $f.Tp ('Other\run{0}.log' -f $index)
            Write-SupportText $path ('line from run ' + $index)
            (Get-Item -LiteralPath $path).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(-$index)
        }
        Write-SupportText (Join-Path $f.Tp 'libs\CefSharp\debug.log') 'CEF-NOISE'
        (Get-Item -LiteralPath (Join-Path $f.Tp 'libs\CefSharp\debug.log')).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(5)
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        (Get-SupportAllZipText $r.PackagePath) | Should -Not -Match 'CEF-NOISE'
        @($r.Records | Where-Object { $_.Source -like 'TeknoParrot:Other\run*' -and $_.Status -eq 'Collected' }).Count | Should -Be 6
    }

    It 'skips a core logs folder that is a junction' {
        $f = New-SupportFixture
        $outside = Join-Path $f.Root 'outside-logs'
        Write-SupportText (Join-Path $outside 'session-1\stderr.log') 'OUTSIDE-SECRET'
        [void][IO.Directory]::CreateDirectory((Join-Path $f.Tp 'TeknoNaomi'))
        try { New-Item -ItemType Junction -Path (Join-Path $f.Tp 'TeknoNaomi\logs') -Target $outside -ErrorAction Stop | Out-Null } catch { Set-ItResult -Skipped -Because 'Windows junction creation was unavailable'; return }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        (Get-SupportAllZipText $r.PackagePath) | Should -Not -Match 'OUTSIDE-SECRET'
        @($r.Records | Where-Object { $_.Source -like 'TeknoParrot:TeknoNaomi*' }).Count | Should -Be 0
    }

    It 'collects the core of a game that needs attention first, even when 40 newer core files would fill the cap' {
        # Who it protects: the tester whose broken game runs on an old core while many other cores wrote newer logs.
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame $f 'MCRGAME'
        Write-SupportText (Join-Path $f.Profiles 'MCRGAME.xml') ('<GameProfile><EmulatorType>TeknoMCR</EmulatorType><GamePath>' + (Join-Path $gameRoot 'MCRGAME.exe') + '</GamePath></GameProfile>')
        Write-AttentionLog $f @('MCRGAME')
        foreach ($n in 1..25) {
            foreach ($name in @('stdout.log', 'stderr.log')) {
                $path = Join-Path $f.Tp ('Core{0:D2}\logs\session-1\{1}' -f $n, $name)
                Write-SupportText $path ('NEWER-CORE-{0:D2}' -f $n)
                (Get-Item -LiteralPath $path).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(-$n)
            }
        }
        $oldPath = Join-Path $f.Tp 'TeknoMCR\logs\session-1\stderr.log'
        Write-SupportText $oldPath 'MCR-CORE-ERROR'
        (Get-Item -LiteralPath $oldPath).LastWriteTimeUtc = [datetime]::UtcNow.AddDays(-30)
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        (Get-SupportAllZipText $r.PackagePath) | Should -Match 'MCR-CORE-ERROR'
        @($r.Records | Where-Object { $_.Source -match '^TeknoParrot:(?:Core\d\d|TeknoMCR)\\logs\\session-1\\' -and $_.Status -eq 'Collected' }).Count | Should -Be 40
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'PARTIAL EVIDENCE: The emulator cores wrote more session logs than the package keeps'
    }

    It 'records each core''s version in system-facts.json and says junk or oversize .version files are unreadable' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Tp 'TeknoMCR\.version') "0.1.0.1`r`n"
        Write-SupportText (Join-Path $f.Tp 'TeknoAAA\.version') '<html>not a version</html>'
        Write-SupportText (Join-Path $f.Tp 'TeknoBIG\.version') ('1.0' + (' ' * 2000))
        Write-SupportText (Join-Path $f.Tp 'TeknoNone\readme.txt') 'no version file'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -ApprovedGamesRoot $f.Games
        $facts = (Get-SupportZipText $r.PackagePath 'metadata/system-facts.json') | ConvertFrom-Json
        $facts.TeknoParrot.Cores.TeknoMCR | Should -Be '0.1.0.1'
        $facts.TeknoParrot.Cores.TeknoAAA | Should -Be 'unreadable'
        $facts.TeknoParrot.Cores.TeknoBIG | Should -Be 'unreadable'
        $facts.TeknoParrot.Cores.PSObject.Properties.Name | Should -Not -Contain 'TeknoNone'
        (Get-SupportZipText $r.PackagePath 'README.txt') | Should -Match 'Emulator core versions: see metadata\\system-facts\.json \(TeknoParrot, Cores\)\.'
    }

    It 'puts the core name and version of a game that needs attention in the README, right after the version lines' {
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame $f 'MCRGAME'
        Write-SupportText (Join-Path $f.Profiles 'MCRGAME.xml') ('<GameProfile><EmulatorType>TeknoMCR</EmulatorType><GamePath>' + (Join-Path $gameRoot 'MCRGAME.exe') + '</GamePath></GameProfile>')
        Write-AttentionLog $f @('MCRGAME')
        Write-SupportText (Join-Path $f.Tp 'TeknoMCR\.version') '0.1.0.1'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $readme = @((Get-SupportZipText $r.PackagePath 'README.txt') -split "`r?`n")
        $readme[1] | Should -Match '^TeknoParrot version TPM found: '
        $readme[2] | Should -Match '^TPM version label: '
        $readme[3] | Should -Match '^Emulator core for .+: TeknoMCR 0\.1\.0\.1$'
    }
}
