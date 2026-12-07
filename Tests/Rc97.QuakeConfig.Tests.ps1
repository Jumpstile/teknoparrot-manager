#Requires -Module Pester
# RC9.7 batch B3: TeknoParrot Online sign-in note, the Quake settings-file writer, one-step undo, and the Dragon Ball Zenkai / Tekken 6 folder guard.
# What a player sees or loses: a game that only runs through TeknoParrot Online says so; Quake's key file is changed only after a proof on a copy,
# with a safety copy, a read-back and a rollback; the player's online account values are never read into a log, a result or a support package.
# Every test uses disposable folders under $TestDrive. Nothing here touches a real game folder, TeknoParrot install or UserProfiles.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Rc97 test bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'tpm-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'test.log'
    $script:logWarnShown = $false

    function Write-Rc97Text {
        param([string]$Path, [string]$Text)
        $parent = [System.IO.Path]::GetDirectoryName($Path)
        if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
    }
    function Get-Rc97Hex { param([string]$Path) return [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($Path)) }
    function Get-Rc97ZipText {
        param([string]$Path, [string]$EntryName)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try {
            $entry = @($zip.Entries | Where-Object { (($_.FullName -replace '\\', '/') -eq ($EntryName -replace '\\', '/')) }) | Select-Object -First 1
            if (-not $entry) { return $null }
            $reader = New-Object System.IO.StreamReader($entry.Open())
            try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
    }
    function Get-Rc97AllZipText {
        param([string]$Path)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        $names = @($zip.Entries | ForEach-Object { $_.FullName })
        $zip.Dispose()
        $all = New-Object System.Text.StringBuilder
        foreach ($name in $names) { if ($name -notmatch '[\\/]$') { [void]$all.AppendLine($name); [void]$all.AppendLine([string](Get-Rc97ZipText $Path $name)) } }
        return $all.ToString()
    }

    # A TeknoParrot folder with a TeknoParrot Online game (Quake), an ordinary game (Sega) and a ParrotData.xml that also holds fake account values.
    function New-Rc97TpoFixture {
        param([string]$IsLoggedInXml = '<IsLoggedIn>false</IsLoggedIn>', [switch]$NoParrotData)
        $tp = Join-Path $TestDrive ('tpo-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        Write-Rc97Text (Join-Path $tp 'GameProfiles\Quake.xml') '<GameProfile><GameName>Quake Arcade</GameName><IsTpoExclusive>true</IsTpoExclusive></GameProfile>'
        Write-Rc97Text (Join-Path $tp 'GameProfiles\Sega.xml') '<GameProfile><GameName>Sega Game</GameName><IsTpoExclusive>false</IsTpoExclusive></GameProfile>'
        if (-not $NoParrotData) {
            Write-Rc97Text (Join-Path $tp 'ParrotData.xml') ('<ParrotData>' + $IsLoggedInXml + '<TpoOnlineId>RC97-ONLINE-ID-777</TpoOnlineId><TpoOnlineSecret>RC97-ONLINE-SECRET-888</TpoOnlineSecret></ParrotData>')
        }
        return $tp
    }
}

Describe 'Write-TpmAtomicTextFile -Encoding' {
    BeforeEach { Mock Write-Log {} }

    It 'still writes UTF-8 without a byte-order mark when no encoding is given' {
        $target = Join-Path $TestDrive 'enc-default.txt'
        Write-TpmAtomicTextFile -Path $target -Text ('caf' + [char]0xE9)
        Get-Rc97Hex $target | Should -Be '63-61-66-C3-A9'
    }

    It 'keeps every byte value unchanged with Latin-1 and hands the same text to -Validate' {
        $latin1 = [System.Text.Encoding]::GetEncoding(28591)
        $original = [byte[]](0..255)
        $text = $latin1.GetString($original)
        $target = Join-Path $TestDrive 'enc-latin1.cfg'
        $script:Rc97Seen = $null
        Write-TpmAtomicTextFile -Path $target -Text $text -Encoding $latin1 -Validate { param([string]$readBack) $script:Rc97Seen = $readBack; $true }
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($target)) | Should -Be ([System.BitConverter]::ToString($original))
        $script:Rc97Seen | Should -BeExactly $text
        @(Get-ChildItem -LiteralPath $TestDrive -Filter 'enc-latin1.cfg.*.tmp' -Force).Count | Should -Be 0
    }
}

Describe 'Test-TpmTpoSignIn: a TeknoParrot Online game says so, and never claims you are signed in' {
    BeforeEach {
        $script:Rc97Log = [System.Collections.Generic.List[string]]::new()
        Mock Write-Log { $script:Rc97Log.Add([string]$msg) }
        Mock Get-TpmGameTitle { 'Quake Arcade' }
    }

    It 'gives both lines when TeknoParrotUI settings say you are not signed in' {
        $tp = New-Rc97TpoFixture -IsLoggedInXml '<IsLoggedIn>false</IsLoggedIn>'
        $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code 'Quake'
        $r.TpoOnly | Should -BeTrue
        $r.SignIn | Should -Be 'No'
        @($r.Lines).Count | Should -Be 2
        $r.Lines[0] | Should -BeExactly 'Quake Arcade only runs through TeknoParrot Online. Sign in to TeknoParrot Online in TeknoParrotUI before you play.'
        $r.Lines[1] | Should -BeExactly 'TeknoParrotUI''s settings say you are not signed in.'
    }

    It 'gives only the first line and makes no claim when the settings say true, say nothing, or cannot be trusted' -TestCases @(
        @{ Name = 'IsLoggedIn true'; Xml = '<IsLoggedIn>true</IsLoggedIn>'; NoFile = $false }
        @{ Name = 'no IsLoggedIn node'; Xml = ''; NoFile = $false }
        @{ Name = 'two IsLoggedIn nodes'; Xml = '<IsLoggedIn>false</IsLoggedIn><IsLoggedIn>false</IsLoggedIn>'; NoFile = $false }
        @{ Name = 'an odd value'; Xml = '<IsLoggedIn>maybe</IsLoggedIn>'; NoFile = $false }
        @{ Name = 'no ParrotData.xml'; Xml = ''; NoFile = $true }
    ) {
        $tp = if ($NoFile) { New-Rc97TpoFixture -NoParrotData } else { New-Rc97TpoFixture -IsLoggedInXml $Xml }
        $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code 'Quake'
        $r.TpoOnly | Should -BeTrue
        $r.SignIn | Should -Be 'Unknown'
        @($r.Lines).Count | Should -Be 1
        $r.Lines[0] | Should -Match 'only runs through TeknoParrot Online'
        ($r.Lines -join ' ') | Should -Not -Match 'not signed in|are signed in'
    }

    It 'treats a ParrotData.xml that declares a DTD as unreadable and still says nothing about the sign-in' {
        $tp = New-Rc97TpoFixture -NoParrotData
        Write-Rc97Text (Join-Path $tp 'ParrotData.xml') '<!DOCTYPE ParrotData [<!ENTITY x "y">]><ParrotData><IsLoggedIn>false</IsLoggedIn></ParrotData>'
        $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code 'Quake'
        $r.SignIn | Should -Be 'Unknown'
        @($r.Lines).Count | Should -Be 1
    }

    It 'never opens ParrotData.xml for a game that is not TeknoParrot Online only, or has no game file' {
        Mock Read-TpmParrotDataSafe { throw 'ParrotData.xml must not be opened for this game' }
        $tp = New-Rc97TpoFixture
        foreach ($code in @('Sega', 'NoSuchGame')) {
            $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code $code
            $r.TpoOnly | Should -BeFalse
            @($r.Lines).Count | Should -Be 0
        }
        Should -Invoke Read-TpmParrotDataSafe -Times 0 -Exactly
    }

    It 'keeps the account values in ParrotData.xml out of the result and the log' {
        $tp = New-Rc97TpoFixture
        $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code 'Quake'
        $everything = (($r | ConvertTo-Json -Depth 5 -Compress) + ' ' + ($script:Rc97Log -join ' '))
        $everything | Should -Not -Match 'RC97-ONLINE'
    }
}

Describe 'Support package: the sign-in fact and the TeknoParrot Online game list' {
    BeforeEach {
        Mock Write-Log {}
        Mock Get-WinEvent { throw [System.Exception]::new('no events here') }
        Mock Get-TpmSupportRegistryValue { if ($Name -eq 'ProductName') { 'Fixture Windows' } else { 0 } }
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -like 'HKLM:*' }
        Mock Get-Service { }
        Mock Get-MpComputerStatus { }
        Mock Test-TpmNoReparsePath { $false } -ParameterFilter { $Path -like 'C:\Program Files*\PostgreSQL\*' }
        Mock Get-TpmInstalledTeknoParrotVersion { '1.0.0.2346' }
    }

    It 'records IsLoggedIn as true or false only, lists the TeknoParrot Online game, and leaks no account value' -TestCases @(
        @{ Xml = '<IsLoggedIn>false</IsLoggedIn>'; Expected = $false }
        @{ Xml = '<IsLoggedIn>true</IsLoggedIn>'; Expected = $true }
        @{ Xml = '<IsLoggedIn>RC97-ONLINE-WORD</IsLoggedIn>'; Expected = 'not recorded' }
    ) {
        $root = Join-Path $TestDrive ('support-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $scriptRoot = Join-Path $root 'Scripts'; $games = Join-Path $root 'Games'; $output = Join-Path $scriptRoot 'SupportPackages'
        $tp = New-Rc97TpoFixture -IsLoggedInXml $Xml
        foreach ($folder in @($scriptRoot, $games, $output, (Join-Path $tp 'UserProfiles'))) { [void][IO.Directory]::CreateDirectory($folder) }
        Write-Rc97Text (Join-Path $tp 'TeknoParrotUi.exe') 'fixture executable bytes'
        foreach ($code in @('Quake', 'Sega')) {
            $exe = Join-Path $games ($code + '.exe')
            [System.IO.File]::WriteAllBytes($exe, [byte[]](1, 2, 3, 4))
            Write-Rc97Text (Join-Path $tp ('UserProfiles\' + $code + '.xml')) ('<GameProfile><GamePath>' + $exe + '</GamePath></GameProfile>')
        }
        $r = New-TpmSupportPackage -ScriptRoot $scriptRoot -TeknoParrotRoot $tp -OutputRoot $output
        $r.Succeeded | Should -BeTrue
        $fact = ((Get-Rc97ZipText $r.PackagePath 'metadata/system-facts.json') | ConvertFrom-Json).TeknoParrot
        if ($Expected -is [bool]) { $fact.Settings.IsLoggedIn | Should -Be $Expected } else { $fact.Settings.IsLoggedIn | Should -BeExactly $Expected }
        @($fact.TpoOnlyGames.Codes) | Should -Be @('Quake')
        $fact.TpoOnlyGames.Count | Should -Be 1
        (Get-Rc97AllZipText $r.PackagePath) | Should -Not -Match 'RC97-ONLINE'
    }
}

Describe 'Library Health: the TeknoParrot Online note' {
    BeforeAll {
        function New-Rc97HealthResult {
            param([hashtable]$Override = @{})
            $base = [ordered]@{
                Outcome = 'SUCCEEDED'; DiscoveryComplete = $true; OptionalCoverageComplete = $true; OptionalCheckFailed = 0
                PostgresInventoryStatus = 'Complete'; PostgresInventoryErrors = @(); ReadOnly = $true; Registered = 2
                Valid = @('Quake', 'Sega'); Broken = @(); Empty = @()
                GpuFixNeeded = @(); FfbBlasterNeeded = @(); DgVoodoo2Needed = @()
                PostgresNeeded = @(); PostgresConfigured = 0; PostgresAutoCreateProfiles = @()
                PostgresServiceExists = $false; PostgresServiceStatus = 'NotInstalled'
                ReShadeCount = 0; BepInExCount = 0; DetectedGpuVendor = 'Intel'; LogPath = 'C:\Rc97\TeknoParrot-Manager.log'
                PostgresNeededLabels = @(); PostgresConfiguredLabels = @(); PostgresPsqlStatus = 'Unknown'
                OptionalCoverageUnavailable = $false; OptionalCoverageError = ''; LastFullRun = ''
            }
            foreach ($key in $Override.Keys) { $base[$key] = $Override[$key] }
            return [pscustomobject]$base
        }
    }
    BeforeEach { Mock Write-Log {} }

    It 'adds one calm Note row and a details block for a TeknoParrot Online game, and does not turn the verdict into a warning' {
        $tpo = @([pscustomobject]@{ Code = 'Quake'; SignIn = 'No'; Lines = @('Quake Arcade only runs through TeknoParrot Online. Sign in to TeknoParrot Online in TeknoParrotUI before you play.', 'TeknoParrotUI''s settings say you are not signed in.') })
        $result = New-Rc97HealthResult -Override @{ TpoOnly = $tpo }
        $rows = @(Get-TpmLibraryHealthRows -Result $result)
        $row = @($rows | Where-Object { $_.Area -eq 'TeknoParrot Online' })
        $row.Count | Should -Be 1
        $row[0].Text | Should -BeLike 'Note - 1 game only runs through TeknoParrot Online. Sign in to TeknoParrot Online in TeknoParrotUI before you play.*'
        $row[0].Color | Should -Be 'DarkGray'
        (@(Get-TpmLibraryHealthSummaryLines -Result $result -Rows $rows | ForEach-Object { $_.Text }) -join ' ') | Should -Not -Match 'need attention'
        $block = @(Get-TpmLibraryHealthDetailBlocks -Result $result | Where-Object { $_.Heading -eq 'TeknoParrot Online' })
        $block.Count | Should -Be 1
        @($block[0].Lines) | Should -Contain 'TeknoParrotUI''s settings say you are not signed in.'
    }

    It 'says "run" for more than one game and adds no row when no game needs a sign-in or the result has no such field' {
        $two = @(1, 2) | ForEach-Object { [pscustomobject]@{ Code = ('G' + $_); SignIn = 'Unknown'; Lines = @('x') } }
        (@(Get-TpmLibraryHealthRows -Result (New-Rc97HealthResult -Override @{ TpoOnly = $two }) | Where-Object { $_.Area -eq 'TeknoParrot Online' })[0].Text) | Should -BeLike 'Note - 2 games only run through TeknoParrot Online.*'
        @(Get-TpmLibraryHealthRows -Result (New-Rc97HealthResult -Override @{ TpoOnly = @() }) | Where-Object { $_.Area -eq 'TeknoParrot Online' }).Count | Should -Be 0
        @(Get-TpmLibraryHealthRows -Result (New-Rc97HealthResult) | Where-Object { $_.Area -eq 'TeknoParrot Online' }).Count | Should -Be 0
    }
}

Describe 'TeknoParrot Online note on the screens a player really sees' {
    BeforeEach {
        $script:Rc97Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:Rc97Said.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:Rc97Said.Add(([string]$Prefix + [string]$Text)) }
        Mock Write-Log { [void]$script:Rc97Said.Add([string]$msg) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Get-TpmGameTitle { 'Quake Arcade' }
    }

    It 'the one-game controller screen prints the sign-in line for a TeknoParrot Online game' {
        $root = Join-Path $TestDrive ('screen-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $tp = New-Rc97TpoFixture
        $users = Join-Path $tp 'UserProfiles'
        Write-Rc97Text (Join-Path $users 'Quake.xml') '<GameProfile><GamePath>X:\NoSuch\glquake_decrypted.exe</GamePath></GameProfile>'
        $script:Rc97ScreenPath = Join-Path $users 'Quake.xml'
        $script:Rc97Answers = New-Object System.Collections.Queue
        foreach ($answer in @('1', 'A')) { $script:Rc97Answers.Enqueue($answer) }
        Mock Read-TpmBaseline { New-TpmBaseline -Preset 'Xbox' }
        Mock Read-TpmChoice { $script:Rc97Answers.Dequeue() }
        Mock Read-HostSafe { 'Quake' }
        Mock Find-TpmBaselineProfiles { @(Get-Item -LiteralPath $script:Rc97ScreenPath) }
        Mock Read-TpmNumberedListChoice { 0 }
        Mock Read-TpmYesNo { throw 'A question was asked.' }
        [void](Invoke-TpmBaselineScreen -UserProfilesDir $users -GameProfilesDir (Join-Path $tp 'GameProfiles') -StateDir (Join-Path $root 'State'))
        $said = $script:Rc97Said -join "`n"
        $said | Should -Match 'Quake Arcade only runs through TeknoParrot Online\. Sign in to TeknoParrot Online in TeknoParrotUI before you play\.'
        $said | Should -Match 'TeknoParrotUI''s settings say you are not signed in\.'
        $said | Should -Not -Match 'RC97-ONLINE'
    }

    It 'the real Library Health check finds the TeknoParrot Online game, shows one Note row, and keeps account values out of the screen and the log' {
        $tp = New-Rc97TpoFixture
        $users = Join-Path $tp 'UserProfiles'
        foreach ($code in @('Quake', 'Sega')) { Write-Rc97Text (Join-Path $users ($code + '.xml')) ('<GameProfile><GamePath>X:\NoSuch\' + $code + '.exe</GamePath></GameProfile>') }
        $script:PostgresServiceName = 'RC97-test-service-must-never-exist'
        $script:PostgresBinDir = Join-Path $tp 'pgsql'
        $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
        $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
        Mock Read-Host { 'B' }
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        Mock Start-Service { throw 'Health Check must never start a service.' }
        Mock Stop-Service { throw 'Health Check must never stop a service.' }
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $users -TpRoot $tp
        @($result.TpoOnly).Count | Should -Be 1
        @($result.TpoOnly)[0].Code | Should -BeExactly 'Quake'
        @($result.TpoOnly)[0].SignIn | Should -Be 'No'
        $said = $script:Rc97Said -join "`n"
        $said | Should -Match 'TeknoParrot Online:\s+Note - 1 game only runs through TeknoParrot Online'
        $said | Should -Not -Match 'RC97-ONLINE'
    }
}
