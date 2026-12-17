#Requires -Module Pester

# TeknoParrot 1.0.0.2365 games that share one launch ZIP (Bank Panic, Funky Bee, Time Limit) and the TeknoChi twin step.
# Real shapes: bankp_bankp and bankp_bankpt both launch bankp.zip; Wangan Midnight Maximum Tune and its Japan version both name V307.xbe.
# Each test builds a small fake game library in TestDrive and runs the real Register-GamesLegacy once, then checks what a player sees:
# which profiles got a game file, and which were listed as not registered. What this CANNOT prove: that a game starts.
BeforeAll {
    $sourcePath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Failed to parse TeknoParrot-Manager.ps1: $($parseErrors -join '; ')" }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionPath = Join-Path $TestDrive 'fxg-functions.ps1'
    [System.IO.File]::WriteAllText($functionPath, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionPath

    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:RawThrillsPathLimits = @{}
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)
    $script:fxgLog = New-Object System.Collections.Generic.List[string]
    function Write-Log { param([string]$msg) [void]$script:fxgLog.Add($msg) }
    function Write-Host { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Test-TpmRegistrationLedgerConfigured { return $false }
    function Test-TpmRegistrationLedgerStopped { return $false }
    function Start-TpmRegistrationMapping { param([Parameter(ValueFromRemainingArguments)]$Ignored) return $null }
    function Complete-TpmRegistrationMapping { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Get-TpmRegisteredProfileFilesWithDiscoveryProgress {
        param([string]$UserProfilesDir, [string]$ProgressLabel, [string]$EnumerationErrorAction)
        return @(Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)
    }

    # Profiles: code -> launch file name. Files: paths under the games folder (a bare name is a loose file). DatGames: @{ Name; Profile; Profile2 }.
    function Invoke-FxgRegister {
        param([hashtable]$Profiles, [string[]]$Files, [hashtable[]]$DatGames = @(), [string]$EmulatorType = 'TeknosArcade', [hashtable]$Existing = @{}, [hashtable]$MetadataNames = @{})
        $root = Join-Path $TestDrive ('fxg-' + [guid]::NewGuid().ToString('N'))
        $gameProfiles = Join-Path $root 'GameProfiles'; $userProfiles = Join-Path $root 'UserProfiles'; $games = Join-Path $root 'Games'; $tpRoot = Join-Path $root 'TeknoParrot'
        New-Item -ItemType Directory -Path $gameProfiles, $userProfiles, $games, $tpRoot -Force | Out-Null
        $profileSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($code in $Profiles.Keys) {
            $type = if ($code -like 'TeknoChi*') { 'TeknoChi' } else { $EmulatorType }
            [System.IO.File]::WriteAllText((Join-Path $gameProfiles ($code + '.xml')), ('<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath></GamePath><EmulatorType>{0}</EmulatorType><ExecutableName>{1}</ExecutableName></GameProfile>' -f $type, $Profiles[$code]))
            [void]$profileSet.Add($code)
        }
        foreach ($file in $Files) {
            $path = Join-Path $games $file
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
            [System.IO.File]::WriteAllText($path, 'x')
        }
        if ($MetadataNames.Count -gt 0) {
            # TeknoParrot's own game names (Metadata.catalog.json beside GameProfiles): the TeknoChi twin pairs are read from them.
            $catalog = [ordered]@{}
            foreach ($code in $MetadataNames.Keys) { $catalog[$code] = [ordered]@{ game_name = [string]$MetadataNames[$code] } }
            [System.IO.File]::WriteAllText((Join-Path $root 'Metadata.catalog.json'), ($catalog | ConvertTo-Json -Depth 4))
        }
        foreach ($code in $Existing.Keys) {
            [System.IO.File]::WriteAllText((Join-Path $userProfiles ($code + '.xml')), ('<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath>{0}</GamePath><ExecutableName>{1}</ExecutableName></GameProfile>' -f $Existing[$code], $Profiles[$code]))
        }
        $datIndex = @{}
        if ($DatGames.Count -gt 0) {
            $dat = New-Object System.Text.StringBuilder
            [void]$dat.AppendLine('<?xml version="1.0"?><datafile><header><name>fixture</name><TPUISchemaVersion>1</TPUISchemaVersion></header>')
            foreach ($game in $DatGames) {
                [void]$dat.AppendLine(('<game name="{0}"><description></description><GameProfile>{1}</GameProfile><GameProfile2>{2}</GameProfile2><Executable></Executable><Executable2></Executable2><TestMenuExecutable></TestMenuExecutable><rom name="x" size="1" crc="00000000"/></game>' -f $game.Name, $game.Profile, $game.Profile2))
            }
            [void]$dat.AppendLine('</datafile>')
            $datPath = Join-Path $root 'collection.dat'
            [System.IO.File]::WriteAllText($datPath, $dat.ToString(), (New-Object System.Text.UTF8Encoding $false))
            $datIndex = Build-DatIndex $datPath -Quiet
        }
        $script:fxgLog.Clear()
        $result = Register-GamesLegacy -userProfilesDir $userProfiles -installFolder $games -profileIndex (Build-ProfileIndex $gameProfiles) -gameProfilesDir $gameProfiles `
            -datIndex $datIndex -profileSet $profileSet -DryRun $false -tpRootDir $tpRoot -subFolderMap @{} -BackupState @{ Backup = $null; Done = $true; Error = $null }
        return [pscustomobject]@{ Result = $result; Games = $games; Users = $userProfiles }
    }
    function Get-FxgCodes { param($Run) return @($Run.Result.Registered | ForEach-Object { [string]$_.Code } | Sort-Object) }

    $script:bankp = @{ bankp_bankp = 'bankp.zip'; bankp_bankpt = 'bankp.zip'; bankp_combh = 'combh.zip' }
}

Describe 'Profiles that share one launch ZIP' {
    It 'registers only the profile the Eggman list names for the ZIP, and lists the other as not registered' -ForEach @(
        @{ Layout = 'a loose ZIP'; File = 'bankp.zip' },
        @{ Layout = 'a ZIP in its own folder'; File = 'bankp\bankp.zip' }
    ) {
        $run = Invoke-FxgRegister -Profiles $script:bankp -Files @($File) -DatGames @(@{ Name = 'bankp'; Profile = 'bankp_bankp'; Profile2 = '' })
        Get-FxgCodes $run | Should -Be @('bankp_bankp')
        Test-Path -LiteralPath (Join-Path $run.Users 'bankp_bankpt.xml') | Should -BeFalse
        $left = @($run.Result.Ambiguous)
        $left.Count | Should -Be 1
        $left[0].Codes | Should -Be 'bankp_bankpt'
        $left[0].Reason | Should -Be 'sibling'
        $left[0].ClaimedBy | Should -Be 'bankp_bankp'
        $left[0].Exe | Should -BeLike '*\bankp.zip'
    }

    It 'registers both profiles when the list names both, also for a loose ZIP' -ForEach @(
        @{ Layout = 'a loose ZIP'; File = 'bankp.zip' },
        @{ Layout = 'a ZIP in its own folder'; File = 'bankp\bankp.zip' }
    ) {
        $run = Invoke-FxgRegister -Profiles $script:bankp -Files @($File) -DatGames @(@{ Name = 'bankp'; Profile = 'bankp_bankp'; Profile2 = 'bankp_bankpt' })
        Get-FxgCodes $run | Should -Be @('bankp_bankp', 'bankp_bankpt')
        @($run.Result.Registered | ForEach-Object { $_.GamePath } | Sort-Object -Unique).Count | Should -Be 1
        @($run.Result.Ambiguous).Count | Should -Be 0
    }

    It 'claims neither profile without a list, lists both as one choice, and still registers a ZIP only one profile names' {
        $run = Invoke-FxgRegister -Profiles $script:bankp -Files @('bankp.zip', 'combh.zip')
        Get-FxgCodes $run | Should -Be @('bankp_combh')
        @($run.Result.Ambiguous).Count | Should -Be 1
        $run.Result.Ambiguous[0].Codes | Should -Be 'bankp_bankp, bankp_bankpt'
        Test-Path -LiteralPath (Join-Path $run.Users 'bankp_bankp.xml') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $run.Users 'bankp_bankpt.xml') | Should -BeFalse
    }

    It 'does not list a sibling the player already registered' {
        $run = Invoke-FxgRegister -Profiles $script:bankp -Files @('bankp.zip') -DatGames @(@{ Name = 'bankp'; Profile = 'bankp_bankp'; Profile2 = '' }) -Existing @{ bankp_bankpt = 'D:\old\bankp.zip' }
        Get-FxgCodes $run | Should -Be @('bankp_bankp')
        @($run.Result.Ambiguous).Count | Should -Be 0
    }
}

Describe 'Mr. Jong: three profiles share one launch ZIP' {
    BeforeAll { $script:mrjong = @{ mrjong_mrjong = 'mrjong.zip'; mrjong_crazyblk = 'mrjong.zip'; mrjong_blkbustr = 'mrjong.zip' } }

    It 'claims none of the three without a list and lists all three as one choice' {
        $run = Invoke-FxgRegister -Profiles $script:mrjong -Files @('mrjong.zip')
        Get-FxgCodes $run | Should -BeNullOrEmpty
        @($run.Result.Ambiguous).Count | Should -Be 1
        $run.Result.Ambiguous[0].Codes | Should -Be 'mrjong_blkbustr, mrjong_crazyblk, mrjong_mrjong'
    }

    It 'registers only the game the list names and lists the other two as not registered' {
        $run = Invoke-FxgRegister -Profiles $script:mrjong -Files @('mrjong.zip') -DatGames @(@{ Name = 'mrjong'; Profile = 'mrjong_mrjong'; Profile2 = '' })
        Get-FxgCodes $run | Should -Be @('mrjong_mrjong')
        @($run.Result.Ambiguous | ForEach-Object { $_.Codes } | Sort-Object) | Should -Be @('mrjong_blkbustr', 'mrjong_crazyblk')
    }
}

Describe 'TeknoChi twin step without the Eggman list' {
    BeforeAll {
        $script:hotd = @{ HOTD3 = 'hod3xb.xbe'; TeknoChiTheHouseOfTheDeadIII = 'hod3xb.xbe' }
        $script:wmmt = @{ WMMT1 = 'V307.xbe'; WMMT1J = 'V307.xbe'; TeknoChiWanganMidnightMaximumTune = 'V307.xbe'; TeknoChiWanganMidnightMaximumTuneJapan = 'V307.xbe' }
        $script:wmmtNames = @{ WMMT1 = 'Wangan Midnight Maximum Tune'; TeknoChiWanganMidnightMaximumTune = 'Wangan Midnight Maximum Tune'; WMMT1J = 'Wangan Midnight Maximum Tune (Japan)'; TeknoChiWanganMidnightMaximumTuneJapan = 'Wangan Midnight Maximum Tune (Japan)' }
    }

    It 'gives the TeknoChi profile its older twin game file when there is no list at all' {
        $run = Invoke-FxgRegister -Profiles $script:hotd -Files @('The House of the Dead III\hod3xb.xbe') -MetadataNames @{ HOTD3 = 'The House of the Dead III'; TeknoChiTheHouseOfTheDeadIII = 'The House of the Dead III' }
        Get-FxgCodes $run | Should -Be @('HOTD3', 'TeknoChiTheHouseOfTheDeadIII')
        $paths = @($run.Result.Registered | ForEach-Object { $_.GamePath } | Sort-Object -Unique)
        $paths.Count | Should -Be 1
    }

    It 'fills only the Japan TeknoChi profile when the list names the Japan game' {
        $run = Invoke-FxgRegister -Profiles $script:wmmt -Files @('Wangan Midnight Maximum Tune (Japan)\V307.xbe') -MetadataNames $script:wmmtNames -DatGames @(@{ Name = 'Wangan Midnight Maximum Tune (Japan)'; Profile = 'WMMT1J'; Profile2 = '' })
        Get-FxgCodes $run | Should -Be @('TeknoChiWanganMidnightMaximumTuneJapan', 'WMMT1J')
        Test-Path -LiteralPath (Join-Path $run.Users 'TeknoChiWanganMidnightMaximumTune.xml') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $run.Users 'WMMT1.xml') | Should -BeFalse
    }

    It 'leaves Export and Japan both unresolved when the same file name cannot tell them apart' {
        $run = Invoke-FxgRegister -Profiles $script:wmmt -Files @('Maximum Tune Game\V307.xbe') -MetadataNames $script:wmmtNames
        Get-FxgCodes $run | Should -BeNullOrEmpty
        @($run.Result.Ambiguous).Count | Should -Be 1
        $run.Result.Ambiguous[0].Codes | Should -Be 'WMMT1, WMMT1J'
        @(Get-ChildItem -LiteralPath $run.Users -Filter '*.xml').Count | Should -Be 0
    }

    It 'does not copy the older game file into a TeknoChi profile that names a different launch file' {
        # The older profile was registered by hand with a file the TeknoChi profile does not name: the twin must not take that file.
        $root = Join-Path $TestDrive ('fxg-twin-' + [guid]::NewGuid().ToString('N'))
        $gameProfiles = Join-Path $root 'GameProfiles'; $userProfiles = Join-Path $root 'UserProfiles'
        New-Item -ItemType Directory -Path $gameProfiles, $userProfiles -Force | Out-Null
        foreach ($code in 'or2', 'TeknoChiOutRun2') {
            $type = if ($code -like 'TeknoChi*') { 'TeknoChi' } else { 'TeknosArcade' }
            [System.IO.File]::WriteAllText((Join-Path $gameProfiles ($code + '.xml')), ('<GameProfile><EmulatorType>{0}</EmulatorType><GamePath></GamePath><ExecutableName>outrun2.xbe</ExecutableName></GameProfile>' -f $type))
        }
        [System.IO.File]::WriteAllText((Join-Path $root 'Metadata.catalog.json'), '{"or2":{"game_name":"OutRun 2"},"TeknoChiOutRun2":{"game_name":"OutRun 2"}}')
        $handpicked = Join-Path $root 'Games\OutRun 2\handpicked.xbe'
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($handpicked))
        [System.IO.File]::WriteAllText($handpicked, 'x')
        [System.IO.File]::WriteAllText((Join-Path $userProfiles 'or2.xml'), ('<GameProfile><GamePath>{0}</GamePath><ExecutableName>outrun2.xbe</ExecutableName></GameProfile>' -f $handpicked))
        $script:fxgLog.Clear()
        Register-TpmTeknoChiTwins -Registered @() -Already @('or2') -SeenCodes @{} -ClaimedBy @{} -GameProfilesDir $gameProfiles -UserProfilesDir $userProfiles -DryRun $false `
            -MutationRecords (New-Object System.Collections.Generic.List[object]) -BackupState @{ Backup = $null; Done = $true; Error = $null }
        Test-Path -LiteralPath (Join-Path $userProfiles 'TeknoChiOutRun2.xml') | Should -BeFalse
        ($script:fxgLog -join "`n") | Should -Match 'TeknoChiOutRun2 was left alone because its game file is named outrun2.xbe, not handpicked.xbe'
    }

    It 'two games that share one game file both stay in the manual picker for that file' {
        $ambiguous = @(
            [pscustomobject]@{ Exe = 'D:\Games\MrJong\mrjong.exe'; Codes = 'mrjong_blkbustr'; Reason = 'sibling'; ClaimedBy = 'mrjong_blkbustr'; BestGuess = ''; BestScore = 0 },
            [pscustomobject]@{ Exe = 'D:\Games\MrJong\mrjong.exe'; Codes = 'mrjong_crazyblk'; Reason = 'sibling'; ClaimedBy = 'mrjong_blkbustr'; BestGuess = ''; BestScore = 0 }
        )
        $data = Get-TpmManualRegistrationData -Ambiguous $ambiguous -InstallFolder 'D:\Games'
        $data.Keys.Count | Should -Be 1
        $data['MrJong'].ProfileCount | Should -Be 2
        $data['MrJong'].Profiles | Should -Be 'mrjong_blkbustr, mrjong_crazyblk'
    }
}
