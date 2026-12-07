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
}
