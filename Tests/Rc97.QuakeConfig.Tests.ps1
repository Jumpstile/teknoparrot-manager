#Requires -Module Pester
# RC9.7 batch B3: TeknoParrot Online sign-in note, the Quake settings-file writer and its one-step undo. (The Zenkai / Tekken 6 folder guard is in Rc97.GamePathGuard.Tests.ps1.)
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
    # The version labels come from the product script itself, so the fixture never goes stale at the next release candidate.
    $scriptText = [System.IO.File]::ReadAllText($scriptPath)
    $script:ScriptVersion = [regex]::Match($scriptText, '(?m)^\$ScriptVersion\s*=\s*"([^"]+)"').Groups[1].Value
    $script:ReleaseCandidateLabel = [regex]::Match($scriptText, '(?m)^\$ReleaseCandidateLabel\s*=\s*"([^"]+)"').Groups[1].Value
    $script:DisplayVersion = 'v{0} {1}' -f $script:ScriptVersion, $script:ReleaseCandidateLabel
    if (-not $script:ScriptVersion -or -not $script:ReleaseCandidateLabel) { throw 'Rc97 test bootstrap could not read the version labels.' }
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
        Write-Rc97Text (Join-Path $tp 'GameProfiles\Quake.xml') '<GameProfile><GameNameInternal>Quake Arcade</GameNameInternal><IsTpoExclusive>true</IsTpoExclusive></GameProfile>'
        Write-Rc97Text (Join-Path $tp 'GameProfiles\Sega.xml') '<GameProfile><GameNameInternal>Sega Game</GameNameInternal><IsTpoExclusive>false</IsTpoExclusive></GameProfile>'
        if (-not $NoParrotData) {
            Write-Rc97Text (Join-Path $tp 'ParrotData.xml') ('<ParrotData>' + $IsLoggedInXml + '<TpoOnlineId>RC97-ONLINE-ID-777</TpoOnlineId><TpoOnlineSecret>RC97-ONLINE-SECRET-888</TpoOnlineSecret></ParrotData>')
        }
        return $tp
    }
    $script:Rc97Latin1 = [System.Text.Encoding]::GetEncoding(28591)
    # The tester's cabinet: arrows, Left Ctrl / Left Alt / Space / Left Shift on buttons 1-4, Z X C V on 5-8, P for Exit, Escape for Pause.
    $script:Rc97Layout = @{
        P1ButtonUp = 'Up arrow'; P1ButtonDown = 'Down arrow'; P1ButtonLeft = 'Left arrow'; P1ButtonRight = 'Right arrow'
        P1Button1 = 'Left Ctrl'; P1Button2 = 'Left Alt'; P1Button3 = 'Space'; P1Button4 = 'Left Shift'
        P1Button5 = 'Z'; P1Button6 = 'X'; P1Button7 = 'C'; P1Button8 = 'V'; Exit = 'P'; Pause = 'Escape'
    }
    function Get-Rc97ConfigText {
        param([string]$FreePlay = 'a_demo "1"', [string]$Eol = "`r`n", [switch]$NoFinalEol)
        $text = (@(
            '// Quake Arcade key file (fixture)', 'bind "AUX4" "+moveright"', 'bind "AUX5" "+back"', 'bind "AUX6" "+forward"', 'bind "AUX7" "+moveleft"',
            'bind "F10" "clrcredits"', 'bind "INS" "+movedown"', 'bind "DEL" "+lookdown"', 'bind "PGDN" "+lookup"', 'bind "z" "+movedown"',
            ('name "player' + [char]0xE9 + '"'), 'sensitivity "3"', $FreePlay
        ) -join $Eol)
        if ($NoFinalEol) { return $text }
        return ($text + $Eol)
    }
    function New-Rc97QuakeFixture {
        param([string]$ConfigText = (Get-Rc97ConfigText), [switch]$NoConfig, [byte[]]$ConfigBytes = $null)
        $root = Join-Path $TestDrive ('quake-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $game = Join-Path $root 'Games\Quake'
        $tp = Join-Path $root 'TP'
        $state = Join-Path $root 'State\Controls'
        foreach ($folder in @((Join-Path $game 'ID1'), (Join-Path $tp 'UserProfiles'), (Join-Path $tp 'GameProfiles'), $state)) { [void][System.IO.Directory]::CreateDirectory($folder) }
        [System.IO.File]::WriteAllBytes((Join-Path $game 'glquake_decrypted.exe'), [byte[]](1, 2, 3))
        if (-not $NoConfig) { [System.IO.File]::WriteAllBytes((Join-Path $game 'ID1\config.cfg'), $(if ($null -ne $ConfigBytes) { $ConfigBytes } else { $script:Rc97Latin1.GetBytes($ConfigText) })) }
        Write-Rc97Text (Join-Path $tp 'GameProfiles\Quake.xml') '<GameProfile><GameNameInternal>Quake Arcade</GameNameInternal><ExecutableName>glquake_decrypted.exe</ExecutableName><EmulationProfile>FastIo</EmulationProfile><GameProfileRevision>5</GameProfileRevision><IsTpoExclusive>true</IsTpoExclusive></GameProfile>'
        Write-Rc97Text (Join-Path $tp 'UserProfiles\Quake.xml') ('<GameProfile><GamePath>' + (Join-Path $game 'glquake_decrypted.exe') + '</GamePath><ExecutableName>glquake_decrypted.exe</ExecutableName></GameProfile>')
        return [pscustomobject]@{ Root = $root; Game = $game; Config = (Join-Path $game 'ID1\config.cfg'); Users = (Join-Path $tp 'UserProfiles'); Templates = (Join-Path $tp 'GameProfiles'); Profile = (Join-Path $tp 'UserProfiles\Quake.xml'); State = $state; StateParent = (Join-Path $root 'State'); Tp = $tp }
    }
    # What the player already told TPM: cabinet keys, the trackball answer ($null = never asked) and the Quake button choices.
    function Save-Rc97Cabinet {
        param($Fixture, [hashtable]$Layout = $script:Rc97Layout, $Trackball = $true, [hashtable]$Choices = @{}, [switch]$SharedKeys)
        $cabinet = Read-TpmCabinetState -StateRoot $Fixture.State
        foreach ($control in $Layout.Keys) { Set-TpmCabinetKeys -State $cabinet -Keys @{ $control = @{ Key = $Layout[$control]; Source = 'Learned' } } }
        if ($SharedKeys) {
            foreach ($shared in @{ Test = 'F12'; Service = 'F1'; Coin1 = '5'; P1ButtonStart = '1'; Coin2 = '6'; P2ButtonStart = '2' }.GetEnumerator()) { Set-TpmCabinetKeys -State $cabinet -Keys @{ $shared.Key = @{ Key = $shared.Value; Source = 'Learned' } } }
            $cabinet.SharedKeysConfirmed = $true
        }
        if ($null -ne $Trackball) { Set-TpmCabinetDevice -State $cabinet -Class 'PointerOrTrackball' -Has ([bool]$Trackball) -Source 'Asked' }
        foreach ($control in $Choices.Keys) { Set-TpmGameChoice -State $cabinet -Game 'Quake' -Control $control -Action $Choices[$control] }
        Save-TpmCabinetState -State $cabinet -StateRoot $Fixture.State
    }
    function Get-Rc97Keys {
        param([hashtable]$Layout = $script:Rc97Layout)
        $keys = @{}
        foreach ($control in $Layout.Keys) { $keys[$control + '|None'] = $Layout[$control] }
        return $keys
    }
    # Preview (dry run) and, unless -PreviewOnly, the real apply with the preview's signature, exactly as the screen does.
    function Invoke-Rc97Quake {
        param($Fixture, [hashtable]$Layout = $script:Rc97Layout, [string]$Policy = 'Fill', [switch]$PreviewOnly)
        $call = @{ UserProfilesDir = $Fixture.Users; ProfilePath = $Fixture.Profile; GameProfilesDir = $Fixture.Templates; Layout = @(); StateRoot = $Fixture.State; LearnedKeys = (Get-Rc97Keys $Layout); LearnedPolicy = $Policy }
        $preview = Invoke-TpmBaselineApply @call -DryRun $true
        if ($PreviewOnly) { return $preview }
        return (Invoke-TpmBaselineApply @call -DryRun $false -ExpectedSignature $preview.Signature)
    }
    function Get-Rc97Text { param([string]$Path) return $script:Rc97Latin1.GetString([System.IO.File]::ReadAllBytes($Path)) }
    function Get-Rc97Listing {
        param([string]$Path)
        return @(Get-ChildItem -LiteralPath $Path -Recurse -Force | ForEach-Object { $_.FullName.Substring($Path.Length) + '|' + $_.Length })
    }
    function Get-Rc97Folders { param($Fixture, [string]$Filter) return @(Get-ChildItem -LiteralPath (Join-Path $Fixture.State 'Quake') -Directory -Filter $Filter -ErrorAction SilentlyContinue) }
    # The game's own Default.cfg: the actions TPM may offer for Button 5-8 and Exit (plain-word and raw names, one already placed, one with two commands).
    function Add-Rc97QuakeDefaults {
        param($Fixture)
        $lines = @('bind "AUX6" "+forward"', 'bind "INS" "+movedown"', 'bind "F10" "clrcredits"', 'bind "q" "impulse 10"', 'bind "e" "+lookup"', 'bind "w" "+attack; wait"')
        [System.IO.File]::WriteAllBytes((Join-Path $Fixture.Game 'ID1\Default.cfg'), $script:Rc97Latin1.GetBytes((($lines -join "`r`n") + "`r`n")))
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
        Mock Read-TpmParrotDataIsLoggedIn { throw 'ParrotData.xml must not be opened for this game' }
        $tp = New-Rc97TpoFixture
        foreach ($code in @('Sega', 'NoSuchGame')) {
            $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code $code
            $r.TpoOnly | Should -BeFalse
            @($r.Lines).Count | Should -Be 0
        }
        Should -Invoke Read-TpmParrotDataIsLoggedIn -Times 0 -Exactly
    }

    It 'keeps the account values in ParrotData.xml out of the result and the log' {
        $tp = New-Rc97TpoFixture
        $r = Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code 'Quake'
        $everything = (($r | ConvertTo-Json -Depth 5 -Compress) + ' ' + ($script:Rc97Log -join ' '))
        $everything | Should -Not -Match 'RC97-ONLINE'
    }

    It 'reads only the IsLoggedIn value: no document of ParrotData.xml is built, and the streaming reader returns nothing else' {
        Mock Read-TpmParrotDataSafe { throw 'the whole file must never be loaded for the sign-in check' }
        $tp = New-Rc97TpoFixture
        (Test-TpmTpoSignIn -TeknoParrotRoot $tp -Code 'Quake').SignIn | Should -Be 'No'
        Should -Invoke Read-TpmParrotDataSafe -Times 0 -Exactly
        Read-TpmParrotDataIsLoggedIn -Root $tp | Should -BeExactly 'false'
        $tp2 = New-Rc97TpoFixture -IsLoggedInXml '<IsLoggedIn>true</IsLoggedIn><IsLoggedIn>false</IsLoggedIn>'
        Read-TpmParrotDataIsLoggedIn -Root $tp2 | Should -BeExactly ''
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

Describe 'Quake Arcade key file' {
    BeforeEach {
        $script:Rc97Log = [System.Collections.Generic.List[string]]::new()
        Mock Write-Log { $script:Rc97Log.Add([string]$msg) }
        Mock Write-Host {}
        Mock Write-TpmText {}
        Mock Get-TpmGameTitle { 'Quake Arcade' }
        Mock Get-TpmFolderProcesses { @() }
        Mock Get-Process { } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
    }

    It 'maps cabinet keys to Quake key names, and gives no name to Escape, the keypad or F13 and up' -TestCases @(
        @{ Key = 'Left Ctrl'; Expected = 'CTRL' }, @{ Key = 'Right Ctrl'; Expected = 'CTRL' }, @{ Key = 'Left Alt'; Expected = 'ALT' }, @{ Key = 'Right Shift'; Expected = 'SHIFT' }
        @{ Key = 'Up arrow'; Expected = 'UPARROW' }, @{ Key = 'Right arrow'; Expected = 'RIGHTARROW' }, @{ Key = 'Space'; Expected = 'SPACE' }, @{ Key = 'Backspace'; Expected = 'BACKSPACE' }
        @{ Key = 'Insert'; Expected = 'INS' }, @{ Key = 'PageDown'; Expected = 'PGDN' }, @{ Key = 'Z'; Expected = 'z' }, @{ Key = '1'; Expected = '1' }, @{ Key = 'F10'; Expected = 'F10' }
        @{ Key = 'Escape'; Expected = '' }, @{ Key = 'Numpad 5'; Expected = '' }, @{ Key = 'F13'; Expected = '' }, @{ Key = 'nonsense key'; Expected = '' }
    ) {
        ConvertTo-TpmQuakeKeyName $Key | Should -BeExactly $Expected
    }

    It 'with a trackball: writes exactly the planned bytes, leaves every other line alone, and a second run changes nothing and makes no second backup' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f -Trackball $true -Choices @{ P1Button6 = '+lookup'; Exit = 'quit' }
        $original = [System.IO.File]::ReadAllBytes($f.Config)
        $before = Get-Rc97Listing $f.Game
        $r = Invoke-Rc97Quake -Fixture $f
        $r.Status | Should -Be 'Changed'
        $r.Verified | Should -BeTrue
        $added = @('bind "UPARROW" "+forward"', 'bind "DOWNARROW" "+back"', 'bind "LEFTARROW" "+moveleft"', 'bind "RIGHTARROW" "+moveright"', 'bind "CTRL" "+attack"', 'bind "ALT" "+strafe"', 'bind "SPACE" "+jump"', 'bind "SHIFT" "+speed"', 'bind "x" "+lookup"', 'bind "p" "quit"')
        $expected = (Get-Rc97ConfigText) + (($added -join "`r`n") + "`r`n")
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($f.Config)) | Should -Be ([System.BitConverter]::ToString($script:Rc97Latin1.GetBytes($expected)))
        # The line with byte 0xE9, the arcade stick lines and F10 are byte for byte what they were.
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($f.Config)[0..($original.Length - 1)]) | Should -Be ([System.BitConverter]::ToString($original))
        @(Get-Rc97Folders $f 'backup-*').Count | Should -Be 1
        Get-Rc97Hex (Join-Path (Get-Rc97Folders $f 'backup-*')[0].FullName 'config.cfg') | Should -Be ([System.BitConverter]::ToString($original))
        @(Get-Rc97Folders $f 'proof-*').Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $f.State 'Quake\receipt.json') | Should -BeTrue
        # Only config.cfg changed in the game folder: no temporary file and nothing new beside it.
        $after = Get-Rc97Listing $f.Game
        @(Compare-Object $before $after | Where-Object { $_.InputObject -notlike '*config.cfg|*' }).Count | Should -Be 0
        $afterHex = Get-Rc97Hex $f.Config
        $again = Invoke-Rc97Quake -Fixture $f
        $again.Status | Should -Be 'NoChange'
        Get-Rc97Hex $f.Config | Should -Be $afterHex
        @(Get-Rc97Folders $f 'backup-*').Count | Should -Be 1
        (($r.Lines + $r.Todo) -join ' ') | Should -Match 'set your cabinet keys.*A copy of the old file was kept'
        ($r.Todo -join ' ') | Should -Match 'only runs through TeknoParrot Online'
        ($r.Todo -join ' ') | Should -Match 'load a saved game'
        ($script:Rc97Log -join "`n") | Should -Match "Quake config: .* line 14 '' -> 'bind ""UPARROW"" ""\+forward"""
    }

    It 'with no trackball the joystick turns; when TPM was never told, left and right are left unset with the reason' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f -Trackball $false
        [void](Invoke-Rc97Quake -Fixture $f)
        $text = Get-Rc97Text $f.Config
        $text | Should -Match 'bind "LEFTARROW" "\+left"'
        $text | Should -Match 'bind "RIGHTARROW" "\+right"'
        $f2 = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f2 -Trackball $null
        $preview = Invoke-Rc97Quake -Fixture $f2 -PreviewOnly
        ($preview.StillNeeds -join "`n") | Should -Match 'Step left \(joystick left\): not set\. TeknoParrot Manager has not asked yet if your cabinet has a trackball\.'
        [void](Invoke-Rc97Quake -Fixture $f2)
        (Get-Rc97Text $f2.Config) | Should -Not -Match 'LEFTARROW|RIGHTARROW'
    }

    It 'asks once about the trackball and once for each of Button 5-8 and Exit that has a key, offers only what Quake''s own files bind, saves the answers and does not ask again' {
        $f = New-Rc97QuakeFixture
        Add-Rc97QuakeDefaults -Fixture $f
        Save-Rc97Cabinet -Fixture $f -Trackball $null
        $cabinet = Read-TpmCabinetState -StateRoot $f.State
        Mock Read-TpmYesNo { 'Y' }
        $script:Rc97Rows = New-Object System.Collections.Generic.List[string]
        Mock Read-TpmNumberedListChoice { [void]$script:Rc97Rows.Add(($Rows -join '|')); 0 }
        (Read-TpmQuakeChoices -Cabinet $cabinet -StateRoot $f.State -Keys (Get-Rc97Keys) -ProfilePath $f.Profile) | Should -BeTrue
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly
        Should -Invoke Read-TpmNumberedListChoice -Times 5 -Exactly
        $saved = Read-TpmCabinetState -StateRoot $f.State
        Get-TpmCabinetDeviceAnswer -State $saved -Class 'PointerOrTrackball' | Should -BeTrue
        foreach ($control in @('P1Button5', 'P1Button6', 'P1Button7', 'P1Button8', 'Exit')) { Get-TpmGameChoice -State $saved -Game 'Quake' -Control $control | Should -Not -BeNullOrEmpty }
        # The first list is built from the game's own files: plain words where known, raw names otherwise, nothing already placed, nothing with two commands.
        $first = $script:Rc97Rows[0]
        $first | Should -Match 'Clear credits'
        $first | Should -Match 'Swim down'
        $first | Should -Match 'impulse 10'
        $first | Should -Not -Match '\+forward|\+attack|wait'
        $script:Rc97Rows[4] | Should -Match 'quit the game'
        (Read-TpmQuakeChoices -Cabinet $saved -StateRoot $f.State -Keys (Get-Rc97Keys) -ProfilePath $f.Profile) | Should -BeTrue
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly
        Should -Invoke Read-TpmNumberedListChoice -Times 5 -Exactly
    }

    It 'saves "nothing" when the player presses Enter, and the next preview says so instead of asking again' {
        $f = New-Rc97QuakeFixture
        Add-Rc97QuakeDefaults -Fixture $f
        Save-Rc97Cabinet -Fixture $f -Trackball $true
        $cabinet = Read-TpmCabinetState -StateRoot $f.State
        Mock Read-TpmNumberedListChoice { -1 }
        (Read-TpmQuakeChoices -Cabinet $cabinet -StateRoot $f.State -Keys (Get-Rc97Keys) -ProfilePath $f.Profile) | Should -BeTrue
        $preview = Invoke-Rc97Quake -Fixture $f -PreviewOnly
        ($preview.StillNeeds -join "`n") | Should -Match 'Button 5: not set\. You chose nothing for this button\.'
        Should -Invoke Read-TpmNumberedListChoice -Times 5 -Exactly
    }

    It 'does not change Quake when the test on a copy fails: file unchanged, no safety copy, no test folder left, and the message says so' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f
        $original = Get-Rc97Hex $f.Config
        Mock Write-TpmQuakeConfigFile { [System.IO.File]::WriteAllBytes($Path, [byte[]]@($NewBytes | Select-Object -First ($NewBytes.Length - 12))) }
        $r = Invoke-Rc97Quake -Fixture $f
        $r.Status | Should -Be 'Failed'
        $r.Reason | Should -Be 'TeknoParrot Manager tested the change on a copy first and the copy did not come out right, so Quake''s settings were not changed.'
        ($r.Lines -join ' ') | Should -Match 'Check that failed'
        Get-Rc97Hex $f.Config | Should -Be $original
        @(Get-Rc97Folders $f 'backup-*').Count | Should -Be 0
        @(Get-Rc97Folders $f 'proof-*').Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $f.State 'Quake\receipt.json') | Should -BeFalse
        Should -Invoke Write-TpmQuakeConfigFile -Times 1 -Exactly
    }

    It 'puts the old settings back and says so when the real write does not read back as planned' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f
        $original = Get-Rc97Hex $f.Config
        $script:Rc97RealWrite = (Get-Command -Name Write-TpmQuakeConfigFile -CommandType Function).ScriptBlock
        Mock Write-TpmQuakeConfigFile { & $script:Rc97RealWrite -Path $Path -NewBytes $NewBytes } -ParameterFilter { $Path -like '*proof-*' }
        Mock Write-TpmQuakeConfigFile { [System.IO.File]::WriteAllBytes($Path, [byte[]](1, 2, 3)) } -ParameterFilter { $Path -notlike '*proof-*' }
        $r = Invoke-Rc97Quake -Fixture $f
        $r.Status | Should -Be 'Failed'
        $r.Reason | Should -Be 'The change could not be checked, so Quake''s settings were put back.'
        Get-Rc97Hex $f.Config | Should -Be $original
        @(Get-Rc97Folders $f 'proof-*').Count | Should -Be 0
        @(Get-ChildItem -LiteralPath (Join-Path $f.Game 'ID1') -Filter '*.tmp' -Force).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $f.State 'Quake\receipt.json') | Should -BeFalse
    }

    It 'leaves the file as it was, and says so, when the write does not land at all' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f
        $original = Get-Rc97Hex $f.Config
        $script:Rc97RealWrite = (Get-Command -Name Write-TpmQuakeConfigFile -CommandType Function).ScriptBlock
        Mock Write-TpmQuakeConfigFile { & $script:Rc97RealWrite -Path $Path -NewBytes $NewBytes } -ParameterFilter { $Path -like '*proof-*' }
        Mock Write-TpmQuakeConfigFile { throw 'the disk said no' } -ParameterFilter { $Path -notlike '*proof-*' }
        $r = Invoke-Rc97Quake -Fixture $f
        $r.Status | Should -Be 'Failed'
        $r.Reason | Should -Match '^Quake''s settings were left as they were: the disk said no'
        Get-Rc97Hex $f.Config | Should -Be $original
    }

    It 'when the undo record cannot be saved after a second change, undo says there is nothing to undo and does not offer the older safety copy' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f -Choices @{ Exit = 'quit' }
        (Invoke-Rc97Quake -Fixture $f).Status | Should -Be 'Changed'
        $older = @(Get-Rc97Folders $f 'backup-*')
        $older.Count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $f.State 'Quake\receipt.json') | Should -BeTrue
        $second = $script:Rc97Layout.Clone(); $second['P1Button1'] = 'M'
        Save-Rc97Cabinet -Fixture $f -Layout $second -Choices @{ Exit = 'quit' }
        Mock Write-TpmAtomicTextFile { throw 'the disk said no' } -ParameterFilter { $Path -like '*receipt.json' }
        $r = Invoke-Rc97Quake -Fixture $f -Layout $second -Policy Replace
        $r.Status | Should -Be 'Changed'
        ($r.Lines -join ' ') | Should -Match 'could not save the record'
        Test-Path -LiteralPath (Join-Path $f.State 'Quake\receipt.json') | Should -BeFalse
        Mock Read-TpmResetRestoreAnswer { throw 'the player must not be asked about an older safety copy' }
        $undo = Undo-TpmQuakeConfigChange -StateRoot $f.State
        $undo.Outcome | Should -Be 'NO_OP'
        $undo.Summary | Should -Be 'TeknoParrot Manager has not changed Quake''s keys, so there is nothing to undo.'
    }

    It 'refuses while Quake or TeknoParrotUI is open, before any copy, safety copy or test is made' -TestCases @(
        @{ Name = 'a program runs from the Quake folder'; Folder = $true }
        @{ Name = 'TeknoParrotUI is running'; Folder = $false }
    ) {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f
        $original = Get-Rc97Hex $f.Config
        if ($Folder) { Mock Get-TpmFolderProcesses { @('glquake_decrypted') } }
        else { Mock Get-Process { [pscustomobject]@{ Name = 'TeknoParrotUi' } } -ParameterFilter { $Name -eq 'TeknoParrotUi' } }
        $r = Invoke-Rc97Quake -Fixture $f
        $r.Status | Should -Be 'Failed'
        $r.Reason | Should -Be 'Quake Arcade is open. Close it, then try again. Nothing was changed.'
        Get-Rc97Hex $f.Config | Should -Be $original
        Test-Path -LiteralPath (Join-Path $f.State 'Quake') | Should -BeFalse
    }

    It 'never writes Escape, a keypad key, F13 or a second key Quake cannot tell apart, and says why for each' {
        $f = New-Rc97QuakeFixture
        $layout = @{ P1ButtonUp = 'Up arrow'; P1ButtonDown = 'Left Ctrl'; P1Button1 = 'Escape'; P1Button2 = 'Numpad 5'; P1Button3 = 'F13'; P1Button4 = 'Right Ctrl' }
        Save-Rc97Cabinet -Fixture $f -Layout $layout
        $r = Invoke-Rc97Quake -Fixture $f -Layout $layout
        $text = Get-Rc97Text $f.Config
        $text | Should -Not -Match '(?i)ESCAPE"? "\+|numpad|KP_|F13'
        $text | Should -Match 'bind "UPARROW" "\+forward"'
        $text | Should -Match 'bind "CTRL" "\+back"'
        $text | Should -Not -Match 'bind "CTRL" "\+speed"'
        $details = $r.Plan.StillNeeds -join "`n"
        $details | Should -Match 'Fire \(button 1\): not set\. Escape always opens Quake''s menu, so it cannot be used for this\.'
        $details | Should -Match 'Strafe \(button 2\): not set\. Quake has no name for Numpad 5\. Learn another key for this button, or choose it in Quake''s own menu\.'
        $details | Should -Match 'Jump \(button 3\): not set\. Quake has no name for F13\.'
        $details | Should -Match 'Run \(button 4\): not set\. Quake cannot tell Left Ctrl from Right Ctrl\.'
    }

    It 'Fill keeps a key Quake already uses for something else and says so; Replace rewrites that one line in place' {
        $layout = @{ P1Button5 = 'Z' }
        $fill = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $fill -Layout $layout -Choices @{ P1Button5 = '+klook' }
        $r = Invoke-Rc97Quake -Fixture $fill -Layout $layout -Policy Fill
        (Get-Rc97Text $fill.Config) | Should -Match 'bind "z" "\+movedown"'
        (Get-Rc97Text $fill.Config) | Should -Not -Match '\+klook'
        ($r.Plan.StillNeeds -join "`n") | Should -Match 'Button 5: kept\. Quake already uses Z for swim down\.'
        $replace = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $replace -Layout $layout -Choices @{ P1Button5 = '+klook' }
        $original = (Get-Rc97Text $replace.Config) -split "`r`n"
        $r2 = Invoke-Rc97Quake -Fixture $replace -Layout $layout -Policy Replace
        $r2.Status | Should -Be 'Changed'
        $changed = (Get-Rc97Text $replace.Config) -split "`r`n"
        $changed.Count | Should -Be $original.Count
        $index = [array]::IndexOf($original, 'bind "z" "+movedown"')
        $changed[$index] | Should -BeExactly 'bind "z" "+klook"'
        @(0..($original.Count - 1) | Where-Object { $_ -ne $index -and $original[$_] -cne $changed[$_] }).Count | Should -Be 0
        ($r2.Plan.StillNeeds -join "`n") | Should -Match 'Button 5: change Z\. Quake used it for swim down\.'
    }

    It 'turns Free Play on in place when it is off, adds it when it is missing, and counts a_demo "1.000000" as already on' -TestCases @(
        @{ Name = 'off'; Line = 'a_demo "0"'; Expect = 'changed'; Lines = 13 }
        @{ Name = 'off, other spelling'; Line = 'a_demo 0.000000'; Expect = 'changed'; Lines = 13 }
        @{ Name = 'already on, other spelling'; Line = 'a_demo "1.000000"'; Expect = 'same'; Lines = 13 }
        @{ Name = 'missing'; Line = 'echo hello'; Expect = 'added'; Lines = 14 }
    ) {
        $f = New-Rc97QuakeFixture -ConfigText (Get-Rc97ConfigText -FreePlay $Line)
        Save-Rc97Cabinet -Fixture $f -Layout @{ P1Button1 = 'Left Ctrl' }
        $r = Invoke-Rc97Quake -Fixture $f -Layout @{ P1Button1 = 'Left Ctrl' }
        $lines = @((Get-Rc97Text $f.Config) -split "`r`n" | Where-Object { $_ -ne '' })
        if ($Expect -eq 'same') { (@($r.Plan.Quake.ChangedLines | Where-Object Control -eq 'FreePlay')).Count | Should -Be 0 }
        else { @($lines | Where-Object { $_ -ceq 'a_demo "1"' }).Count | Should -Be 1 }
        if ($Expect -eq 'changed') { $lines[12] | Should -BeExactly 'a_demo "1"' }
        if ($Expect -eq 'added') { $lines[-1] | Should -BeExactly 'a_demo "1"' }
    }

    It 'keeps the file''s own line ending, and gives a last line that had no ending one before anything is added' -TestCases @(
        @{ Name = 'LF file'; Eol = "`n"; NoFinal = $false }
        @{ Name = 'CRLF file without a final line ending'; Eol = "`r`n"; NoFinal = $true }
    ) {
        $f = New-Rc97QuakeFixture -ConfigText (Get-Rc97ConfigText -Eol $Eol -NoFinalEol:$NoFinal)
        Save-Rc97Cabinet -Fixture $f -Layout @{ P1Button1 = 'Left Ctrl' }
        $r = Invoke-Rc97Quake -Fixture $f -Layout @{ P1Button1 = 'Left Ctrl' }
        $r.Status | Should -Be 'Changed'
        $text = Get-Rc97Text $f.Config
        $text | Should -Match ('a_demo "1"' + [regex]::Escape($Eol) + 'bind "CTRL" "\+attack"' + [regex]::Escape($Eol) + '$')
        if ($Eol -eq "`n") { $text | Should -Not -Match "`r" }
    }

    It 'refuses a missing settings file, a byte-order mark, or a line with several commands on a key it would set, and creates nothing' -TestCases @(
        @{ Name = 'missing'; Make = { New-Rc97QuakeFixture -NoConfig }; Text = 'TeknoParrot Manager could not find Quake''s settings file (ID1\config.cfg). Nothing was changed.' }
        @{ Name = 'UTF-8 byte-order mark'; Make = { New-Rc97QuakeFixture -ConfigBytes ([byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::ASCII.GetBytes("a_demo `"1`"`r`n")) }; Text = 'Quake''s settings file has a line TeknoParrot Manager cannot read safely. Nothing was changed.' }
        @{ Name = 'several commands'; Make = { New-Rc97QuakeFixture -ConfigText ('bind "CTRL" "+attack; wait"' + "`r`n" + 'a_demo "1"' + "`r`n") }; Text = 'Quake''s settings file has a line TeknoParrot Manager cannot read safely. Nothing was changed.' }
    ) {
        $f = & $Make
        Save-Rc97Cabinet -Fixture $f
        $before = Get-Rc97Listing $f.Game
        $preview = Invoke-Rc97Quake -Fixture $f -PreviewOnly
        $preview.Status | Should -Be 'Refused'
        $preview.Reason | Should -Be $Text
        $applied = Invoke-Rc97Quake -Fixture $f
        $applied.Status | Should -Be 'Refused'
        (Get-Rc97Listing $f.Game) | Should -Be $before
        Test-Path -LiteralPath (Join-Path $f.State 'Quake') | Should -BeFalse
    }

    It 'writes nothing when the file changed after the preview the player approved' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f
        $call = @{ UserProfilesDir = $f.Users; ProfilePath = $f.Profile; GameProfilesDir = $f.Templates; Layout = @(); StateRoot = $f.State; LearnedKeys = (Get-Rc97Keys); LearnedPolicy = 'Fill' }
        $preview = Invoke-TpmBaselineApply @call -DryRun $true
        [System.IO.File]::AppendAllText($f.Config, "bind `"q`" `"impulse 1`"`r`n", $script:Rc97Latin1)
        $changedHex = Get-Rc97Hex $f.Config
        $r = Invoke-TpmBaselineApply @call -DryRun $false -ExpectedSignature $preview.Signature
        $r.Status | Should -Be 'Refused'
        $r.ReasonCode | Should -Be 'Changed'
        Get-Rc97Hex $f.Config | Should -Be $changedHex
        Test-Path -LiteralPath (Join-Path $f.State 'Quake') | Should -BeFalse
    }

    It 'keeps the Quake answers when the cabinet file is saved again for another reason' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f -Choices @{ P1Button5 = '+klook'; Exit = '' }
        $cabinet = Read-TpmCabinetState -StateRoot $f.State
        Set-TpmCabinetKeys -State $cabinet -Keys @{ P1Button2 = @{ Key = 'Q'; Source = 'Learned' } }
        Save-TpmCabinetState -State $cabinet -StateRoot $f.State
        $again = Read-TpmCabinetState -StateRoot $f.State
        Get-TpmGameChoice -State $again -Game 'Quake' -Control 'P1Button5' | Should -BeExactly '+klook'
        Get-TpmGameChoice -State $again -Game 'Quake' -Control 'Exit' | Should -BeExactly ''
        Get-TpmGameChoice -State $again -Game 'Quake' -Control 'P1Button6' | Should -BeNullOrEmpty
        Remove-TpmGameChoices -State $again -Game 'Quake'
        Save-TpmCabinetState -State $again -StateRoot $f.State
        $null -eq (Get-TpmGameChoice -State (Read-TpmCabinetState -StateRoot $f.State) -Game 'Quake' -Control 'P1Button5') | Should -BeTrue
    }
}

Describe 'Quake Arcade on the learned-keys screen' {
    BeforeAll {
        function Start-Rc97Screen {
            param($Fixture, [string[]]$Choices, [string[]]$YesNo, $ListPick = -1)
            $script:Rc97Said = New-Object System.Collections.Generic.List[string]
            $script:Rc97Choices = New-Object System.Collections.Queue; foreach ($c in $Choices) { $script:Rc97Choices.Enqueue($c) }
            $script:Rc97YesNo = New-Object System.Collections.Queue; foreach ($c in $YesNo) { $script:Rc97YesNo.Enqueue($c) }
            $script:Rc97Pick = $ListPick
            $script:Rc97Files = @(Get-ChildItem -LiteralPath $Fixture.Users -Filter '*.xml')
            [void](Show-TpmLearnedGamePreview -UserProfilesDir $Fixture.Users -GameProfilesDir $Fixture.Templates -StateDir $Fixture.StateParent)
            return ($script:Rc97Said -join "`n")
        }
    }
    BeforeEach {
        Mock Write-Log {}
        Mock Write-Host {}
        Mock Write-TpmText { [void]$script:Rc97Said.Add(([string]$Prefix + [string]$Text)) }
        Mock Get-TpmGameTitle { 'Quake Arcade' }
        Mock Get-TpmFolderProcesses { @() }
        Mock Get-Process { } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
        Mock Read-TpmChoice { $script:Rc97Choices.Dequeue() }
        Mock Read-TpmYesNo { $script:Rc97YesNo.Dequeue() }
        Mock Read-TpmNumberedListChoice { $script:Rc97Pick }
        Mock Get-TpmRegisteredProfileFilesWithDiscoveryProgress { $script:Rc97Files }
    }

    It 'asks the trackball question once, previews, saves, and then lists what is still the player''s to do' {
        $f = New-Rc97QuakeFixture -ConfigText (Get-Rc97ConfigText -FreePlay 'a_demo "0"')
        Save-Rc97Cabinet -Fixture $f -Trackball $null -SharedKeys
        $said = Start-Rc97Screen -Fixture $f -Choices @('2') -YesNo @('Y', 'Y')
        $said | Should -Match '5 = Change my Quake buttons'
        $said | Should -Match 'Does your cabinet have a trackball|Quake turns with the trackball'
        $said | Should -Match 'Quake Arcade: .*Fire \(button 1\): add Left Ctrl\.'
        $said | Should -Match 'Free Play: turn on\.'
        $said | Should -Match 'Quake Arcade: TeknoParrot Manager set your cabinet keys and turned on Free Play in the game''s own settings\. A copy of the old file was kept\.'
        $said | Should -Match 'Still yours to do:'
        $said | Should -Match 'only runs through TeknoParrot Online'
        (Get-Rc97Text $f.Config) | Should -Match 'bind "CTRL" "\+attack"'
        (Get-Rc97Text $f.Config) | Should -Match 'a_demo "1"'
        Get-TpmCabinetDeviceAnswer -State (Read-TpmCabinetState -StateRoot $f.State) -Class 'PointerOrTrackball' | Should -BeTrue
        Should -Invoke Read-TpmYesNo -Times 2 -Exactly
    }

    It 'shows no Quake line and asks nothing about Quake when Quake Arcade is not set up' {
        $f = New-Rc97QuakeFixture
        Remove-Item -LiteralPath $f.Profile -Force
        Save-Rc97Cabinet -Fixture $f -Trackball $null -SharedKeys
        $said = Start-Rc97Screen -Fixture $f -Choices @('2') -YesNo @()
        $said | Should -Not -Match 'Quake'
        Should -Invoke Read-TpmYesNo -Times 0 -Exactly
    }

    It '5 = Change my Quake buttons asks again, touches only Quake, and replaces the old lines so the new answers take effect' {
        $f = New-Rc97QuakeFixture
        Save-Rc97Cabinet -Fixture $f -Trackball $true -SharedKeys
        [void](Start-Rc97Screen -Fixture $f -Choices @('2') -YesNo @('Y'))
        (Get-Rc97Text $f.Config) | Should -Match 'bind "LEFTARROW" "\+moveleft"'
        $other = Join-Path $f.Users 'Other.xml'
        Write-Rc97Text $other '<GameProfile><GamePath>X:\NoSuch\other.exe</GamePath></GameProfile>'
        $otherBefore = Get-Rc97Hex $other
        $said = Start-Rc97Screen -Fixture $f -Choices @('5') -YesNo @('N', 'Y') -ListPick 0
        $said | Should -Match '5 = Change my Quake buttons'
        $text = Get-Rc97Text $f.Config
        $text | Should -Match 'bind "LEFTARROW" "\+left"'
        $text | Should -Not -Match 'bind "LEFTARROW" "\+moveleft"'
        Get-TpmCabinetDeviceAnswer -State (Read-TpmCabinetState -StateRoot $f.State) -Class 'PointerOrTrackball' | Should -BeFalse
        Get-Rc97Hex $other | Should -Be $otherBefore
    }
}

Describe 'Support package: Quake facts' {
    BeforeEach { Mock Write-Log {} }

    It 'shows the undo record with paths reduced to their kind, the newest attempt, the trackball answer and the Quake answers' {
        $state = Join-Path $TestDrive ('qfacts-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $quakeFolder = Join-Path $state 'Quake'
        [void][System.IO.Directory]::CreateDirectory($quakeFolder)
        Write-Rc97Text (Join-Path $quakeFolder 'receipt.json') '{"Schema":"TPM.QuakeConfigUndo.v1","ConfigPath":"D:\\Private Games\\Quake\\ID1\\config.cfg","BackupPath":"C:\\Users\\Someone\\State\\Quake\\backup-1\\config.cfg","BeforeSha":"AAAA","AfterSha":"BBBB","TimeUtc":"2026-12-07T10:00:00.0000000Z","Lines":[{"Line":14,"Old":"","New":"bind \"CTRL\" \"+attack\""}]}'
        Write-Rc97Text (Join-Path $quakeFolder 'last-attempt.json') '{"TimeUtc":"2026-12-07T10:00:00.0000000Z","Outcome":"ProofFailed","Detail":"line 3 changed but was not planned"}'
        $cabinet = Read-TpmCabinetState -StateRoot $state
        Set-TpmCabinetDevice -State $cabinet -Class 'PointerOrTrackball' -Has $false -Source 'Asked'
        Set-TpmGameChoice -State $cabinet -Game 'Quake' -Control 'P1Button5' -Action '+klook'
        Set-TpmGameChoice -State $cabinet -Game 'Quake' -Control 'Exit' -Action ''
        Save-TpmCabinetState -State $cabinet -StateRoot $state
        $facts = Get-TpmSupportQuakeFacts -StateRoot $state
        $facts.UndoRecord.Status | Should -Be 'found'
        $facts.UndoRecord.ConfigPath | Should -Be 'local or mapped path (redacted)'
        $facts.UndoRecord.BackupPath | Should -Be 'local or mapped path (redacted)'
        $facts.UndoRecord.AfterSha | Should -Be 'BBBB'
        @($facts.UndoRecord.Lines)[0].New | Should -Be 'bind "CTRL" "+attack"'
        $facts.NewestAttempt.Outcome | Should -Be 'ProofFailed'
        $facts.NewestAttempt.Detail | Should -Be 'line 3 changed but was not planned'
        $facts.Trackball | Should -Be 'no'
        $facts.Choices.P1Button5 | Should -Be '+klook'
        $facts.Choices.Exit | Should -Be 'nothing'
        $facts.Choices.P1Button6 | Should -Be 'not answered'
        ($facts | ConvertTo-Json -Depth 6) | Should -Not -Match 'Private Games|Someone'
    }

    It 'lists quake.rc, config.cfg, the nGlide check and the saved games for a Quake fixture, with no private path or password' {
        $f = New-Rc97QuakeFixture
        $id1 = Join-Path $f.Game 'ID1'
        Write-Rc97Text (Join-Path $id1 'quake.rc') "exec default.cfg`r`nexec config.cfg`r`n// C:\Users\Someone\Quake`r`n"
        [System.IO.File]::WriteAllBytes((Join-Path $id1 's1.sav'), [byte[]](1, 2, 3))
        [System.IO.File]::WriteAllBytes((Join-Path $id1 's0.sav'), [byte[]](1, 2, 3, 4, 5))
        [System.IO.File]::WriteAllBytes((Join-Path $id1 'other.dat'), [byte[]](1))
        $win = Join-Path $TestDrive ('win-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $win 'SysWOW64'))
        [System.IO.File]::WriteAllBytes((Join-Path $win 'SysWOW64\glide3x.dll'), [byte[]](1, 2))
        $facts = Get-TpmSupportQuakeFacts -StateRoot $f.State -TeknoParrotRoot $f.Tp -WindowsFolder $win
        $facts.QuakeRc.Status | Should -Be 'found'
        $facts.QuakeRc.Text | Should -Match 'exec default.cfg'
        $facts.QuakeRc.Text | Should -Not -Match 'Someone'
        $facts.ConfigCfg.Status | Should -Be 'found'
        $facts.ConfigCfg.Text | Should -Be (Get-Rc97ConfigText)
        $facts.ConfigCfg.CutAtBytes | Should -Be 0
        $facts.NGlide.Status | Should -Be 'a Glide file was found, but it does not say nGlide'
        @($facts.NGlide.Files)[0].File | Should -Be 'glide3x.dll'
        $facts.Saves.Status | Should -Be 'found'
        (@($facts.Saves.Files) | ForEach-Object { $_.Name + ':' + $_.SizeBytes }) -join ',' | Should -Be 's0.sav:5,s1.sav:3'
        ($facts | ConvertTo-Json -Depth 6) | Should -Not -Match 'Someone|Games\\\\Quake'
    }

    It 'gives one plain line for each item that is missing, and never fails the package' -TestCases @(
        @{ Name = 'game folder has none of them'; Setup = 'empty' }
        @{ Name = 'Quake Arcade is not set up'; Setup = 'noprofile' }
    ) {
        $f = New-Rc97QuakeFixture
        Remove-Item -LiteralPath $f.Config -Force
        if ($Setup -eq 'noprofile') { Remove-Item -LiteralPath $f.Profile -Force }
        $win = Join-Path $TestDrive ('win-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($win)
        $facts = Get-TpmSupportQuakeFacts -StateRoot $f.State -TeknoParrotRoot $f.Tp -WindowsFolder $win
        $facts.QuakeRc.Status | Should -Be 'not found'
        $facts.ConfigCfg.Status | Should -Be 'not found'
        $facts.QuakeRc.Note | Should -Not -BeNullOrEmpty
        $facts.ConfigCfg.Note | Should -Not -BeNullOrEmpty
        $facts.NGlide.Status | Should -Be 'not found'
        $facts.Saves.Status | Should -BeIn @('none found', 'not found')
        $facts.Saves.Note | Should -Not -BeNullOrEmpty
    }

    It 'cuts a large config.cfg at 64 KB and says so, and does not read it all into the package' {
        $f = New-Rc97QuakeFixture
        $line = 'bind "k" "+attack"' + "`r`n"
        [System.IO.File]::WriteAllText($f.Config, ($line * 20000), $script:Rc97Latin1)
        $facts = Get-TpmSupportQuakeFacts -StateRoot $f.State -TeknoParrotRoot $f.Tp -WindowsFolder $TestDrive
        $facts.ConfigCfg.Status | Should -Be 'found'
        $facts.ConfigCfg.SizeBytes | Should -Be ($line.Length * 20000)
        $facts.ConfigCfg.CutAtBytes | Should -Be 65536
        $facts.ConfigCfg.Text.Length | Should -Be 65536
    }

    It 'says "none" for everything when TPM has never changed Quake' {
        $facts = Get-TpmSupportQuakeFacts -StateRoot (Join-Path $TestDrive 'qfacts-empty')
        $facts.UndoRecord.Status | Should -Be 'none'
        $facts.NewestAttempt.Status | Should -Be 'none'
        $facts.Trackball | Should -Be 'never asked'
    }
}

Describe 'One-step undo of the last Quake key change' {
    BeforeEach {
        $script:Rc97Log = [System.Collections.Generic.List[string]]::new()
        Mock Write-Log { $script:Rc97Log.Add([string]$msg) }
        Mock Write-Host {}
        Mock Write-TpmText {}
        Mock Get-TpmGameTitle { 'Quake Arcade' }
        Mock Get-TpmFolderProcesses { @() }
        Mock Get-Process { } -ParameterFilter { $Name -eq 'TeknoParrotUi' }
    }

    BeforeAll {
        # A fixture where TPM has already changed Quake once, so a receipt and a safety copy exist.
        function New-Rc97ChangedQuake {
            $f = New-Rc97QuakeFixture
            Save-Rc97Cabinet -Fixture $f -Choices @{ Exit = 'quit' }
            $original = [System.IO.File]::ReadAllBytes($f.Config)
            $r = Invoke-Rc97Quake -Fixture $f
            if ($r.Status -ne 'Changed') { throw ('The fixture change did not happen: ' + $r.Reason) }
            return [pscustomobject]@{ F = $f; Original = $original; Changed = [System.IO.File]::ReadAllBytes($f.Config) }
        }
    }

    It 'puts back the exact old bytes, then removes the undo record and the safety copy, and leaves nothing else in the game folder' {
        $c = New-Rc97ChangedQuake
        $listingBefore = Get-Rc97Listing $c.F.Game
        Mock Read-TpmResetRestoreAnswer { throw 'the player must not be asked when nothing changed since' }
        $r = Undo-TpmQuakeConfigChange -StateRoot $c.F.State
        $r.Outcome | Should -Be 'SUCCEEDED'
        $r.Summary | Should -Be 'Quake''s keys are back to how they were before TeknoParrot Manager changed them.'
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($c.F.Config)) | Should -Be ([System.BitConverter]::ToString($c.Original))
        Test-Path -LiteralPath (Join-Path $c.F.State 'Quake\receipt.json') | Should -BeFalse
        @(Get-Rc97Folders $c.F 'backup-*').Count | Should -Be 0
        @(Compare-Object $listingBefore (Get-Rc97Listing $c.F.Game) | Where-Object { $_.InputObject -notlike '*config.cfg|*' }).Count | Should -Be 0
        (Undo-TpmQuakeConfigChange -StateRoot $c.F.State).Summary | Should -Be 'TeknoParrot Manager has not changed Quake''s keys, so there is nothing to undo.'
    }

    It 'says there is nothing to undo when TPM never changed Quake, or its record cannot be read, and changes nothing' -TestCases @(
        @{ Name = 'no record'; Record = $null }
        @{ Name = 'a damaged record'; Record = 'this is not json' }
        @{ Name = 'a record of another kind'; Record = '{"Schema":"something.else","ConfigPath":"C:\\x\\ID1\\config.cfg"}' }
    ) {
        $f = New-Rc97QuakeFixture
        $before = Get-Rc97Hex $f.Config
        if ($null -ne $Record) { Write-Rc97Text (Join-Path $f.State 'Quake\receipt.json') $Record }
        $r = Undo-TpmQuakeConfigChange -StateRoot $f.State
        $r.Outcome | Should -Be 'NO_OP'
        $r.Summary | Should -Be 'TeknoParrot Manager has not changed Quake''s keys, so there is nothing to undo.'
        Get-Rc97Hex $f.Config | Should -Be $before
    }

    It 'refuses while Quake or TeknoParrotUI is open and puts nothing back' -TestCases @(
        @{ Name = 'a program runs from the Quake folder'; Folder = $true }
        @{ Name = 'TeknoParrotUI is running'; Folder = $false }
    ) {
        $c = New-Rc97ChangedQuake
        if ($Folder) { Mock Get-TpmFolderProcesses { @('glquake_decrypted') } }
        else { Mock Get-Process { [pscustomobject]@{ Name = 'TeknoParrotUi' } } -ParameterFilter { $Name -eq 'TeknoParrotUi' } }
        $r = Undo-TpmQuakeConfigChange -StateRoot $c.F.State
        $r.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $r.Summary | Should -Be 'Quake Arcade is open. Close it, then try again. Nothing was put back.'
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($c.F.Config)) | Should -Be ([System.BitConverter]::ToString($c.Changed))
        Test-Path -LiteralPath (Join-Path $c.F.State 'Quake\receipt.json') | Should -BeTrue
    }

    It 'when Quake saved the file again: changes nothing without YES, and with YES saves the current file aside first and then puts the old bytes back' {
        $c = New-Rc97ChangedQuake
        [System.IO.File]::AppendAllText($c.F.Config, "bind `"q`" `"impulse 9`"`r`n", $script:Rc97Latin1)
        $saved = [System.IO.File]::ReadAllBytes($c.F.Config)
        Mock Read-TpmResetRestoreAnswer { 'maybe' }
        $declined = Undo-TpmQuakeConfigChange -StateRoot $c.F.State
        $declined.Outcome | Should -Be 'NO_OP'
        $declined.Summary | Should -Be 'Canceled. Nothing was changed.'
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($c.F.Config)) | Should -Be ([System.BitConverter]::ToString($saved))
        @(Get-Rc97Folders $c.F 'before-undo-*').Count | Should -Be 0
        Should -Invoke Read-TpmResetRestoreAnswer -Times 1 -Exactly -ParameterFilter { $Intro -match 'Quake has saved its settings since TeknoParrot Manager changed them\. Putting back the old copy also undoes any setting you changed in the game since then\.' }
        Mock Read-TpmResetRestoreAnswer { 'yes' }
        $r = Undo-TpmQuakeConfigChange -StateRoot $c.F.State
        $r.Outcome | Should -Be 'SUCCEEDED'
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($c.F.Config)) | Should -Be ([System.BitConverter]::ToString($c.Original))
        $aside = @(Get-Rc97Folders $c.F 'before-undo-*')
        $aside.Count | Should -Be 1
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes((Join-Path $aside[0].FullName 'config.cfg'))) | Should -Be ([System.BitConverter]::ToString($saved))
        $r.Summary | Should -Match 'kept in'
    }

    It 'does nothing when the record points outside TPM''s own folder, or the safety copy is damaged' -TestCases @(
        @{ Name = 'backup path outside TPM''s folder'; Damage = 'outside' }
        @{ Name = 'safety copy damaged'; Damage = 'copy' }
    ) {
        $c = New-Rc97ChangedQuake
        $receiptPath = Join-Path $c.F.State 'Quake\receipt.json'
        $receipt = Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json
        if ($Damage -eq 'outside') {
            $elsewhere = Join-Path $TestDrive ('elsewhere-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            [void][System.IO.Directory]::CreateDirectory($elsewhere)
            [System.IO.File]::WriteAllBytes((Join-Path $elsewhere 'config.cfg'), $c.Original)
            $receipt.BackupPath = (Join-Path $elsewhere 'config.cfg')
            Write-Rc97Text $receiptPath ($receipt | ConvertTo-Json -Depth 5)
        } else {
            [System.IO.File]::WriteAllBytes($receipt.BackupPath, [byte[]](9, 9, 9))
        }
        Mock Read-TpmResetRestoreAnswer { 'yes' }
        $r = Undo-TpmQuakeConfigChange -StateRoot $c.F.State
        $r.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($c.F.Config)) | Should -Be ([System.BitConverter]::ToString($c.Changed))
    }
}
