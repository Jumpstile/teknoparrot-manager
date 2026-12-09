#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')

    function Write-AttentionLog {
        param($Fixture, [string[]]$Codes)
        $lines = foreach ($code in $Codes) { '[2026-12-01 10:00:00] WARN [CONTROLS] NO_BUTTONS: No controls were found. code=' + $code }
        Write-SupportText (Join-Path $Fixture.Script 'TeknoParrot-Manager.log') (($lines -join "`r`n") + "`r`n")
    }
    function Get-RandomWords {
        param([int]$Count)
        return ((1..$Count | ForEach-Object { [guid]::NewGuid().ToString() }) -join ' ')
    }
}

Describe 'Support package: settings and the extra files' {
    It 'writes TPM settings with the saved password as yes or no only' {
        # Who it protects: the tester whose Games folder or DAT setting is wrong, without leaking the PostgreSQL password.
        $f = New-SupportFixture
        Mock Get-TpmConfigDocument {
            [ordered]@{
                TeknoParrotRoot = $f.Tp; GamesInstallFolder = $f.Games; ZipSourceFolder = 'C:\Users\Someone\Zips'; DatFilePath = ''
                IncludeSupplementary = $true; CheckForUpdatesOnStartup = $false; GameRulesUpdate = $true; UnattendedMode = 'Off'
                PostgresSuperPasswordEncrypted = 'SECRET-BLOB-VALUE'
            }
        }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $text = Get-SupportZipText $r.PackagePath 'metadata/tpm-settings.json'
        $text | Should -Not -Match 'SECRET-BLOB-VALUE|Someone'
        $doc = $text | ConvertFrom-Json
        $doc.PostgresPasswordSaved | Should -BeTrue
        $doc.IncludeSupplementary | Should -BeTrue
        $doc.GameRulesUpdate | Should -BeTrue
        $games = @($doc.Paths | Where-Object Setting -eq 'GamesInstallFolder')[0]
        $games.Exists | Should -BeTrue
        $games.DriveKind | Should -Be 'local disk'
        @($doc.Paths | Where-Object Setting -eq 'ZipSourceFolder')[0].Path | Should -Be '<user-profile>'
        @($doc.Paths | Where-Object Setting -eq 'DatFilePath')[0].IsSet | Should -BeFalse
        @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -match '(?i)config' }).Count | Should -Be 0
    }

    It 'copies the overrides and the Ignore list and says plainly that the eligibility list is not available when no games folder is given' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.overrides.json') '{"noSync":["Some Game"],"datFile":"C:\\Users\\Someone\\dat.xml"}'
        Write-SupportText (Join-Path $f.Script 'State\IgnoredGames.json') '{"Codes":["AAA"]}'
        Mock Get-TpmValidationReport { [pscustomobject]@{ Verdict = 'checked'; Path = 'C:\Users\Someone\x' } }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -OverridesPath (Join-Path $f.Script 'TeknoParrot-Manager.overrides.json')
        (Get-SupportZipText $r.PackagePath 'metadata/overrides.json') | Should -Match 'noSync'
        (Get-SupportZipText $r.PackagePath 'metadata/overrides.json') | Should -Not -Match 'Someone'
        (Get-SupportZipText $r.PackagePath 'metadata/ignored-games.json') | Should -Match 'AAA'
        ((Get-SupportZipText $r.PackagePath 'metadata/game-eligibility.json') | ConvertFrom-Json).Status | Should -Be 'not available' -Because 'no registered games folder was given, so the real eligibility check is not run (it would ask for the folder on the console)'
        $validation = (Get-SupportZipText $r.PackagePath 'metadata/validation-report.json')
        $validation | Should -Match 'checked'
        $validation | Should -Not -Match 'Someone'
    }

    It 'lists which games the setup steps use and which they leave out, with no saved folder path' {
        # Who it protects: a tester whose package must say why a game was left out, without the player's folder names or a console prompt.
        $f = New-SupportFixture
        [void](Add-SupportGame $f 'GOODGAME')
        Write-SupportText (Join-Path $f.Profiles 'GONE.xml') '<GameProfile><GamePath>C:\Users\Someone\Games\Gone\gone.exe</GamePath></GameProfile>'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $text = Get-SupportZipText $r.PackagePath 'metadata/game-eligibility.json'
        $doc = $text | ConvertFrom-Json
        $doc.Status | Should -Be 'checked'
        @($doc.Eligible) | Should -Contain 'GOODGAME'
        @($doc.Excluded | Where-Object Code -eq 'GONE').Count | Should -Be 1
        $text | Should -Not -Match 'Someone'
    }

    It 'lists a game the player chose to Skip this session as skipped, not eligible' {
        # Who it protects: a tester who skipped a game whose drive was away, reconnected the drive, and made a package in the same session.
        # The setup steps leave that game out, and the file listed it as eligible.
        # Mutation: leave -SkipCodes out of the Get-TpmGameEligibility call in New-TpmSupportPackage -> SKIPPED1 is listed as eligible.
        $f = New-SupportFixture
        [void](Add-SupportGame $f 'GOODGAME')
        [void](Add-SupportGame $f 'SKIPPED1')
        Set-TpmSessionSkippedGames -Codes @('SKIPPED1')
        try {
            $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        } finally { Set-TpmSessionSkippedGames -Codes @('SKIPPED1') -Remove }
        $doc = (Get-SupportZipText $r.PackagePath 'metadata/game-eligibility.json') | ConvertFrom-Json
        $doc.Status | Should -Be 'checked'
        @($doc.Eligible) | Should -Contain 'GOODGAME'
        @($doc.Eligible) | Should -Not -Contain 'SKIPPED1'
        @($doc.Excluded | Where-Object Code -eq 'SKIPPED1')[0].Reason | Should -Be 'skipped'
    }

    It 'keeps every private value out of every file and keeps the keyboard device id' {
        # Who it protects: every tester who posts the ZIP in public (#639 privacy sweep).
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame $f 'ZZ_Quake'
        $guid = '6f1d2b61-d5a0-11cf-bfc7-444553540000'
        Write-SupportText (Join-Path $f.Profiles 'ZZ_Quake.xml') ('<GameProfile><GamePath>' + (Join-Path $gameRoot 'ZZ_Quake.exe') + '</GamePath><OnlineID>ONLINE-ID-1234</OnlineID><ConfigValues><FieldInformation><CategoryName>Online</CategoryName><FieldName>Server Password</FieldName><FieldValue>hunter2</FieldValue></FieldInformation></ConfigValues><JoystickButtons><JoystickButtons><ButtonName>P1 Left</ButtonName><InputMapping>P1Left</InputMapping><BindNameDi>Keyboard Left</BindNameDi><DirectInputButton><JoystickGuid>' + $guid + '</JoystickGuid><Button>203</Button></DirectInputButton></JoystickButtons></JoystickButtons></GameProfile>')
        Write-SupportText (Join-Path $gameRoot 'config.cfg') 'name "player"; contact anna.tester@example.com; pc TESTPC01'
        Write-SupportText (Join-Path $f.Tp 'ParrotData.xml') '<ParrotData><IsLoggedIn>true</IsLoggedIn><OnlineID>PD-ONLINE-9876</OnlineID><UserName>TesterAnna</UserName></ParrotData>'
        Write-SupportText (Join-Path $f.Script 'State\Controls\controller-salt.txt') 'SALT-SECRET-VALUE-123'
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') ("[2026-12-01 10:00:00] WARN [CONTROLS] NO_BUTTONS: x code=ZZ_Quake`r`n[2026-12-01 10:00:01] PC TESTPC01 user TesterAnna path C:\Users\TesterAnna\Games`r`n")
        Mock Get-TpmConfigDocument { [ordered]@{ PostgresSuperPasswordEncrypted = 'PG-SECRET-BLOB' } }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        $all = Get-SupportAllZipText $r.PackagePath
        $all | Should -Not -Match '(?i)ONLINE-ID-1234|PD-ONLINE-9876|hunter2|anna\.tester@example\.com|TESTPC01|TesterAnna|SALT-SECRET-VALUE-123|PG-SECRET-BLOB'
        $all | Should -Match '6f1d2b61-d5a0-11cf-bfc7-444553540000'
        (Get-SupportZipText $r.PackagePath 'metadata/system-facts.json') | Should -Match '"IsLoggedIn":\s*true'
    }
}

Describe 'Support package: numbered parts' {
    It 'splits a big package into parts that each stay under the part size, drops no game, and says how many to attach' {
        # Who it protects: a tester with a large library; no game may be left out and every file must stay attachable.
        $f = New-SupportFixture
        $codes = foreach ($index in 1..30) { 'ZZ_G{0:D2}' -f $index }
        foreach ($code in $codes) {
            $gameRoot = Add-SupportGame $f $code
            Write-SupportText (Join-Path $f.Profiles ($code + '.xml')) ('<GameProfile><GamePath>' + (Join-Path $gameRoot ($code + '.exe')) + '</GamePath><Notes>' + (Get-RandomWords 800) + '</Notes></GameProfile>')
        }
        Write-AttentionLog $f $codes
        $limit = 400000
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -PartSizeBytes $limit
        $r.Succeeded | Should -BeTrue
        $r.PartCount | Should -BeGreaterThan 1
        @($r.PackagePaths).Count | Should -Be $r.PartCount
        $r.PackagePath | Should -Be $r.PackagePaths[0]
        $r.PackagePath | Should -Match '-part1\.zip$'
        $evidenceFolders = New-Object System.Collections.Generic.HashSet[string]
        $number = 0
        foreach ($path in $r.PackagePaths) {
            $number++
            (Get-Item -LiteralPath $path).Length | Should -BeLessThan $limit
            $entries = Get-SupportZipEntries $path
            $entries | Should -Contain 'MANIFEST.txt'
            $entries | Should -Contain 'README.txt'
            (Get-SupportZipText $path 'MANIFEST.txt') | Should -Match ('^Support package part {0} of {1}\.' -f $number, $r.PartCount)
            foreach ($entry in $entries) { if ($entry -match '^metadata/games/([^/]+)/userprofile\.xml\.txt$') { [void]$evidenceFolders.Add($Matches[1]) } }
        }
        $evidenceFolders.Count | Should -Be 30
        @(Get-SupportZipEntries $r.PackagePaths[0]) | Should -Contain 'metadata/must-collect.json'
        $r.Partial | Should -BeFalse
        @($r.PartialReasons) -join ' ' | Should -Not -Match 'limit'
    }

    It 'tells the player to attach every file' {
        Mock Write-TpmOutcome { }
        Write-TpmSupportPackageResult -Result ([pscustomobject]@{ Succeeded = $true; PackagePath = 'C:\Tpm\SupportPackages\a-part1.zip'; PackagePaths = @('C:\Tpm\SupportPackages\a-part1.zip', 'C:\Tpm\SupportPackages\a-part2.zip'); PartCount = 2; Errors = @() })
        Should -Invoke Write-TpmOutcome -Times 1 -ParameterFilter { $Next -eq 'Attach all 2 files to your GitHub issue.' -and $Done[0] -eq 'Saved as 2 files, starting with a-part1.zip.' }
    }

    It 'keeps one plain ZIP when the package is small' {
        $f = New-SupportFixture
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.PartCount | Should -Be 1
        $r.PackagePath | Should -Not -Match '-part\d+\.zip$'
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Not -Match 'Support package part'
    }

    It 'removes the part files it already wrote and says plainly that no package was made when a later part cannot be written' {
        # Who it protects: a tester whose Temp drive fills up while the numbered parts are written. The parts already written stayed in Temp, unreported.
        # Mutation: give the caller the part paths only when every part is done (return them at the end) -> the parts written before the failure stay in Temp.
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame $f 'ZZ_One'
        Write-SupportText (Join-Path $gameRoot 'Player.log') 'player log line'
        $tmp = Join-Path $TestDrive ('tmp-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($tmp)
        # The game log sorts after every other file, so every other file is already in a part when this one vanishes before its own part is written.
        Mock Get-TpmSupportCompressedSize { if ($Path -like '*-Player.log') { [System.IO.File]::Delete($Path) }; return [int64]100 }
        $null = Get-TpmSupportNativeType
        $savedTemp = $env:TEMP
        $savedTmp = $env:TMP
        try {
            $env:TEMP = $tmp
            $env:TMP = $tmp
            $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -PartSizeBytes 2000
        } finally {
            $env:TEMP = $savedTemp
            $env:TMP = $savedTmp
        }
        $r.Succeeded | Should -BeFalse
        $r.PackagePath | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $tmp -Force).Count | Should -Be 0 -Because 'no part, staging folder or temporary ZIP is left in the Temp folder'
        @($r.LeftoverTempPaths).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath $f.Output -Force).Count | Should -Be 0 -Because 'no part reached the support package folder'
        @($r.Errors) -join ' ' | Should -Match 'The package is too big for one ZIP, and splitting it into parts failed'
        Mock Write-TpmOutcome { }
        Write-TpmSupportPackageResult -Result $r -Unattended
        Should -Invoke Write-TpmOutcome -Times 1 -Exactly -ParameterFilter { $Title -eq 'The support package was not created.' }
    }
}
