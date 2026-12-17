#Requires -Module Pester

# A TeknoChi profile names no game file. When the player's game is registered under the older
# Chihiro profile, its TeknoChi twin must get the same game file, and nothing else.
# Which profile is the twin of which is worked out from the profiles' game file names and TeknoParrot's Metadata game names; the fake
# profiles and Metadata are built from the committed facts file Tests\TestData\teknochi-twin-facts.json (see TpmTwinFixture.ps1).
BeforeAll {
    $sourcePath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Failed to parse TeknoParrot-Manager.ps1: $($parseErrors -join '; ')" }

    $wanted = @(
        'Register-GamesLegacy', 'Backfill-SecondaryExecutablePath', 'Get-TpmDatNamedProfileCodes', 'Register-TpmDatSecondProfiles', 'Get-NormalizedGameKey',
        'Get-DiceSimilarity', 'Get-TpmBaseTitleKey', 'Resolve-BestFuzzyMatch', 'Resolve-ProfileCode', 'Get-GameFiles', 'Add-TpmUnavailableDriveGame',
        'Get-DatEntryForZipName', 'Get-TpmZipBaseName', 'Get-TpmBezelNumberText', 'Get-TpmProfileFileExtensions', 'Update-TpmProfileToOwnGameFolder', 'Test-TpmPathInOtherGameFolder',
        'Get-TpmTeknoChiTwinTable', 'Get-TpmGameRulesSteps', 'Register-TpmTeknoChiTwins', 'Test-TpmKnownTwinPair', 'Confirm-TpmRegistrationSafetyBackup', 'Set-SecondaryExecutablePath', 'Get-TpmMissingGameSetFiles',
        'Get-TpmGameFileSet', 'Get-ExeAlternatives', 'Test-TpmGameMutationPath', 'Get-TpmTransactionField', 'Read-Xml', 'Get-TpmTeknoParrotMetadataFacts',
        'Get-PrimaryExecutableName', 'Save-XmlMaybe', 'Get-TpmProfileWriteFingerprint', 'Resolve-TpmRegistrationSaveFailure',
        'Assert-TpmRegisteredGamePath', 'Set-TpmRegistrationGamePath', 'Test-PathInside', 'Get-TpmGameTitle', 'Get-TpmPathFolderGame', 'Get-TpmDatEntryForPathFolder'
    )
    $functions = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $wanted }, $true))
    if (@($functions | ForEach-Object { $_.Name } | Sort-Object -Unique).Count -ne $wanted.Count) {
        throw ("Expected one definition of each of: {0}" -f ($wanted -join ', '))
    }
    $functionPath = Join-Path $TestDrive ('teknochi-functions-' + [guid]::NewGuid().ToString('N') + '.ps1')
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionPath -Encoding utf8
    . $functionPath
    . (Join-Path $PSScriptRoot 'TpmTwinFixture.ps1')
    $script:TwinDir = Join-Path $TestDrive 'twin-facts\GameProfiles'
    New-TpmTwinFixtureProfiles -ProfilesDir $script:TwinDir

    function Write-Log { param([string]$msg) }
    function Test-TpmNoReparsePath { param([string]$Path) return $true }
    # The verified-backup builder has its own tests (Fix21A); here it only has to be called before the write.
    function New-TpmVerifiedUserProfilesBackup { param($UserProfilesDir, $Label) return @{ Verified = $true } }
    function Save-Xml { param([System.Xml.XmlDocument]$doc, [string]$path) $doc.Save($path) }
    function Test-TpmRegistrationLedgerStopped { return $false }
    function Start-TpmRegistrationMapping { param([string]$Folder, [string]$Code, [string]$Match, [string]$IntendedPath, [string]$TemplatePath, [bool]$DryRun = $false) return $null }
    function Complete-TpmRegistrationMapping { param([string]$MappingId, [string]$Outcome, [bool]$WriteAttempted = $false, [string]$Reason = '') }
    $script:RawThrillsPathLimits = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    function Write-TpmCompactExtractionProgress { param([string]$Phase, [string]$Label, [int]$Current, [int]$Total, [datetime]$StartedAt, [switch]$Complete, [string]$Outcome = 'Final') }
    function Get-TpmRegisteredProfileFilesWithDiscoveryProgress { param([string]$UserProfilesDir, [string]$ProgressLabel, [string]$EnumerationErrorAction) return @(Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File -ErrorAction SilentlyContinue) }
    function Test-TpmRegistrationLedgerConfigured { return $false }
    function Add-TpmRegistrationMappingFailure { param([string]$Folder, [string]$Code, [string]$Match, [string]$Reason, [string]$TemplatePath = '', [bool]$DryRun = $false) }

    # Registration pass 1 over one games folder, with TeknoParrot 1.0.0.2361 style templates: the TeknoChi profile names the same game file as the older profile.
    # The game list (DAT) holds one unrelated game and no entry for the folder, so the folder is matched by its game file alone.
    function Invoke-Pass1 { param([string]$Folder, [string]$GameFile, [hashtable]$Templates, [hashtable]$Names = @{})
        $root = Join-Path $TestDrive ('pass1-' + [guid]::NewGuid().ToString('N'))
        $games = Join-Path $root 'Games'; $users = Join-Path $root 'UserProfiles'; $tpl = Join-Path $root 'GameProfiles'; $tp = Join-Path $root 'TeknoParrot'
        New-Item -ItemType Directory -Path $games, $users, $tpl, $tp, (Join-Path $games $Folder) -Force | Out-Null
        Set-Content -LiteralPath (Join-Path (Join-Path $games $Folder) $GameFile) -Value 'x'
        $index = @{}
        foreach ($code in $Templates.Keys) {
            $path = Join-Path $tpl ($code + '.xml')
            Set-Content -LiteralPath $path -Value ('<GameProfile><EmulatorType>{1}</EmulatorType><GamePath></GamePath><ExecutableName>{0}</ExecutableName></GameProfile>' -f $Templates[$code], $(if ($code -like 'TeknoChi*') { 'TeknoChi' } else { 'cxbxr' })) -Encoding utf8
            $key = ([string]$Templates[$code]).ToLowerInvariant()
            if (-not $index.ContainsKey($key)) { $index[$key] = @() }
            $index[$key] += [pscustomobject]@{ Code = $code; TemplatePath = $path }
        }
        if ($Names.Count -gt 0) {
            $catalog = [ordered]@{}
            foreach ($code in $Names.Keys) { $catalog[$code] = [ordered]@{ game_name = [string]$Names[$code] } }
            [System.IO.File]::WriteAllText((Join-Path $root 'Metadata.catalog.json'), ($catalog | ConvertTo-Json -Depth 4))
        }
        $dat = @{}
        $dat[(Get-NormalizedGameKey 'Some Other Game')] = [pscustomobject]@{ ProfileCode = 'otherGame'; OriginalName = 'Some Other Game'; Executable = 'other.exe' }
        $output = @(Register-GamesLegacy -userProfilesDir $users -installFolder $games -profileIndex $index -gameProfilesDir $tpl -datIndex $dat -profileSet $null -tpRootDir $tp -subFolderMap @{} -DryRun $true)
        return $output[0]
    }

    function New-TwinScenario {
        $root = Join-Path $TestDrive ('twin-' + [guid]::NewGuid().ToString('N'))
        $s = [pscustomobject]@{
            Root = $root; Templates = (Join-Path $root 'GameProfiles'); Users = (Join-Path $root 'UserProfiles'); Games = (Join-Path $root 'Games')
            Registered = (New-Object System.Collections.ArrayList); Already = (New-Object System.Collections.ArrayList)
            Seen = @{}; Claimed = @{}
            Records = [pscustomobject]@{ Changed = (New-Object System.Collections.ArrayList); Failures = (New-Object System.Collections.ArrayList); Repointed = (New-Object System.Collections.ArrayList) }
        }
        New-Item -ItemType Directory -Path $s.Templates, $s.Users, $s.Games -Force | Out-Null
        New-TpmTwinFixtureProfiles -ProfilesDir $s.Templates
        # Player's user profile for an older code (they have the older profile registered already).
        # Games are named by version folder so two versions can sit side by side.
        return $s
    }
    function New-GameFile { param($S, [string]$Folder, [string]$Name)
        $p = Join-Path (Join-Path $S.Games $Folder) $Name
        New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
        Set-Content -LiteralPath $p -Value 'x'
        return $p
    }
    function Invoke-Twins { param($S, [bool]$DryRun = $false, $BackupState = @{ Backup = $null; Done = $false; Error = $null })
        Register-TpmTeknoChiTwins -Registered $S.Registered -Already $S.Already -SeenCodes $S.Seen -ClaimedBy $S.Claimed `
            -GameProfilesDir $S.Templates -UserProfilesDir $S.Users -DryRun $DryRun -MutationRecords $S.Records -BackupState $BackupState -ProfileGamePathBlank {
                param($Path)
                [string]::IsNullOrWhiteSpace((Read-Xml $Path).GameProfile.SelectSingleNode('GamePath').InnerText)
            }
    }
    function Get-SavedGamePath { param($S, [string]$Code) (Read-Xml (Join-Path $S.Users ($Code + '.xml'))).GameProfile.GamePath }
}

Describe 'TeknoChi twin registration' {
    It 'gives the twin the same game file as the older profile just registered' {
        $s = New-TwinScenario
        $exe = New-GameFile $s 'OutRun 2' 'outrun2.xbe'
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'or2'; GamePath = $exe })
        Invoke-Twins $s
        Get-SavedGamePath $s 'TeknoChiOutRun2' | Should -Be $exe
        @($s.Records.Failures).Count | Should -Be 0
    }

    It 'uses the older profile saved in an earlier run' {
        $s = New-TwinScenario
        $exe = New-GameFile $s 'OutRun 2' 'outrun2.xbe'
        Set-Content -LiteralPath (Join-Path $s.Users 'or2.xml') -Value ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f $exe) -Encoding utf8
        [void]$s.Already.Add('or2')
        Invoke-Twins $s
        Get-SavedGamePath $s 'TeknoChiOutRun2' | Should -Be $exe
    }

    It 'fills the Japan TeknoChi profile from the Japan game and writes no Export profile' {
        $s = New-TwinScenario
        $exe = New-GameFile $s 'WMMT2 Japan' 'V322.xbe'
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'WMMT2j'; GamePath = $exe })
        Invoke-Twins $s
        Get-SavedGamePath $s 'TeknoChiWanganMidnightMaximumTune2Japan' | Should -Be $exe
        Test-Path -LiteralPath (Join-Path $s.Users 'TeknoChiWanganMidnightMaximumTune2.xml') | Should -BeFalse
    }

    It 'gives the Export game and the Japan game each its own TeknoChi profile when both are registered' {
        $s = New-TwinScenario
        $export = New-GameFile $s 'WMMT2 Export' 'V322.xbe'
        $japan = New-GameFile $s 'WMMT2 Japan' 'V322.xbe'
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'WMMT2'; GamePath = $export })
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'WMMT2j'; GamePath = $japan })
        Invoke-Twins $s
        Get-SavedGamePath $s 'TeknoChiWanganMidnightMaximumTune2' | Should -Be $export
        Get-SavedGamePath $s 'TeknoChiWanganMidnightMaximumTune2Japan' | Should -Be $japan
    }

    It 'writes nothing when no older profile is registered' {
        $s = New-TwinScenario
        Invoke-Twins $s
        @(Get-ChildItem -LiteralPath $s.Users -Filter '*.xml').Count | Should -Be 0
    }

    It 'writes no TeknoChi file for a Japan game when TeknoParrot is too old to have the Japan profile' {
        $s = New-TwinScenario
        Remove-Item -LiteralPath (Join-Path $s.Templates 'TeknoChiWanganMidnightMaximumTuneJapan.xml')
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'WMMT1J'; GamePath = (New-GameFile $s 'WMMT1 Japan' 'V307.xbe') })
        Invoke-Twins $s
        @(Get-ChildItem -LiteralPath $s.Users -Filter '*.xml').Count | Should -Be 0
    }

    It 'knows a Japan game and its Japan TeknoChi profile as twins, and not the Export profile' {
        Test-TpmKnownTwinPair -CodeA 'WMMT1J' -CodeB 'TeknoChiWanganMidnightMaximumTuneJapan' -GameProfilesDir $script:TwinDir | Should -BeTrue
        Test-TpmKnownTwinPair -CodeA 'WMMT1J' -CodeB 'TeknoChiWanganMidnightMaximumTune' -GameProfilesDir $script:TwinDir | Should -BeFalse
    }

    It 'pairs each TeknoChi profile with the one older profile of the same game, and with no other profile that names the same game file' {
        # The game files golf.xbe, outrun2.xbe, V307.xbe and V322.xbe are each named by several profiles. Only the same game (and, for Wangan
        # Midnight, the same Export or Japan version) is a twin; the other combinations are different games, so registration must not fill one from the other.
        $twins = @{
            TeknoChiGolf2005 = 'SGC05'; TeknoChiGolfNextTours = 'SGC06'; TeknoChiOutRun2 = 'or2'; TeknoChiOutRun2SP = 'or2sp'
            TeknoChiWanganMidnightMaximumTune = 'WMMT1'; TeknoChiWanganMidnightMaximumTuneJapan = 'WMMT1J'
            TeknoChiWanganMidnightMaximumTune2 = 'WMMT2'; TeknoChiWanganMidnightMaximumTune2Japan = 'WMMT2j'
        }
        foreach ($key in $twins.Keys) { Test-TpmKnownTwinPair -CodeA $key -CodeB $twins[$key] -GameProfilesDir $script:TwinDir | Should -BeTrue }
        $notTwins = @(
            @('TeknoChiGolf2005', 'SGC06'), @('TeknoChiGolfNextTours', 'SGC05'),
            @('TeknoChiOutRun2', 'or2b'), @('TeknoChiOutRun2', 'or2sp'), @('TeknoChiOutRun2RevB', 'or2'), @('TeknoChiOutRun2RevB', 'or2b'),
            @('TeknoChiOutRun2RevB', 'or2sp'), @('TeknoChiOutRun2SP', 'or2'), @('TeknoChiOutRun2SP', 'or2b'),
            @('TeknoChiWanganMidnightMaximumTune', 'WMMT1J'), @('TeknoChiWanganMidnightMaximumTuneJapan', 'WMMT1'),
            @('TeknoChiWanganMidnightMaximumTune2', 'WMMT2j'), @('TeknoChiWanganMidnightMaximumTune2Japan', 'WMMT2')
        )
        foreach ($pair in $notTwins) { Test-TpmKnownTwinPair -CodeA $pair[0] -CodeB $pair[1] -GameProfilesDir $script:TwinDir | Should -BeFalse }
    }

    It 'works out exactly the 13 twin pairs from the profiles and Metadata, and none for the games that have no older profile' {
        $table = Get-TpmTeknoChiTwinTable -GameProfilesDir $script:TwinDir
        $pairs = @($table.Keys | ForEach-Object { $_ + '-' + (@($table[$_]) -join ',') } | Sort-Object)
        $expected = @(
            'TeknoChiCrazyTaxi-CTHR', 'TeknoChiGolf2005-SGC05', 'TeknoChiGolfNextTours-SGC06', 'TeknoChiGundam-GBOS', 'TeknoChiOllieKing-OllieKing', 'TeknoChiOutRun2-or2',
            'TeknoChiOutRun2SP-or2sp', 'TeknoChiTheHouseOfTheDeadIII-HOTD3', 'TeknoChiVirtuaCop3-vc3', 'TeknoChiWanganMidnightMaximumTune-WMMT1',
            'TeknoChiWanganMidnightMaximumTune2-WMMT2', 'TeknoChiWanganMidnightMaximumTune2Japan-WMMT2j', 'TeknoChiWanganMidnightMaximumTuneJapan-WMMT1J'
        )
        $pairs | Should -Be @($expected | Sort-Object)
        foreach ($code in 'TeknoChiGhostSquad', 'TeknoChiMJ2', 'TeknoChiMJ3', 'TeknoChiMJ3Evolution', 'TeknoChiOutRun2RevB', 'TeknoChiQuestOfD', 'TeknoChiQuestOfDTheBattleKingdom', 'TeknoChiQuestOfDVer302') {
            $table.Contains($code) | Should -BeFalse
        }
    }

    It 'pairs nothing without Metadata, and nothing when a second profile has the same game file and the same game name' {
        # Mutation: pair by game file alone -> OutRun 2 would pair with three profiles, and every profile here would pair.
        $bare = Join-Path $TestDrive 'twin-none\GameProfiles'
        New-TpmTwinFixtureProfiles -ProfilesDir $bare -NoMetadata
        (Get-TpmTeknoChiTwinTable -GameProfilesDir $bare).Count | Should -Be 0
        Test-TpmKnownTwinPair -CodeA 'TeknoChiOutRun2' -CodeB 'or2' -GameProfilesDir $bare | Should -BeFalse
        (Get-TpmTeknoChiTwinTable -GameProfilesDir (Join-Path $TestDrive 'no-such-folder')).Count | Should -Be 0

        $dup = Join-Path $TestDrive 'twin-dup\GameProfiles'
        New-TpmTwinFixtureProfiles -ProfilesDir $dup
        Set-Content -LiteralPath (Join-Path $dup 'or2copy.xml') -Value '<GameProfile><EmulatorType>cxbxr</EmulatorType><ExecutableName>outrun2.xbe</ExecutableName></GameProfile>' -Encoding utf8
        $catalogPath = Join-Path (Split-Path -Parent $dup) 'Metadata.catalog.json'
        $catalog = [System.IO.File]::ReadAllText($catalogPath) | ConvertFrom-Json
        $catalog | Add-Member -NotePropertyName or2copy -NotePropertyValue ([pscustomobject]@{ game_name = 'OutRun 2' })
        [System.IO.File]::WriteAllText($catalogPath, ($catalog | ConvertTo-Json -Depth 4))
        $table = Get-TpmTeknoChiTwinTable -GameProfilesDir $dup
        $table.Contains('TeknoChiOutRun2') | Should -BeFalse
        $table.Contains('TeknoChiOutRun2SP') | Should -BeTrue
    }

    It 'registers a game with no Metadata as separate games: the TeknoChi profile is not filled from the older one' {
        $s = New-TwinScenario
        Remove-Item -LiteralPath (Join-Path (Split-Path -Parent $s.Templates) 'Metadata.catalog.json') -ErrorAction SilentlyContinue
        $exe = New-GameFile $s 'OutRun 2' 'outrun2.xbe'
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'or2'; GamePath = $exe })
        Invoke-Twins $s
        @(Get-ChildItem -LiteralPath $s.Users -Filter '*.xml').Count | Should -Be 0
    }

    It 'keeps a TeknoChi profile the player already set up, byte for byte' {
        $s = New-TwinScenario
        $exe = New-GameFile $s 'OutRun 2' 'outrun2.xbe'
        $mine = Join-Path $s.Users 'TeknoChiOutRun2.xml'
        Set-Content -LiteralPath $mine -Value '<GameProfile><GamePath>D:\my\outrun2.xbe</GamePath></GameProfile>' -Encoding utf8
        $before = (Get-FileHash -LiteralPath $mine).Hash
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'or2'; GamePath = $exe })
        Invoke-Twins $s
        (Get-FileHash -LiteralPath $mine).Hash | Should -Be $before
    }

    It 'fills a blank twin from its older game and keeps the player settings' {
        $s = New-TwinScenario
        $exe = New-GameFile $s 'OutRun 2' 'outrun2.xbe'
        $mine = Join-Path $s.Users 'TeknoChiOutRun2.xml'
        [IO.File]::WriteAllText($mine, '<GameProfile><GamePath/><PlayerSetting>keep</PlayerSetting></GameProfile>')
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'or2'; GamePath = $exe })

        Invoke-Twins $s

        Get-SavedGamePath $s 'TeknoChiOutRun2' | Should -BeExactly $exe
        (Read-Xml $mine).GameProfile.PlayerSetting | Should -BeExactly 'keep'
    }

    It 'makes the safety backup before writing, and writes nothing when no backup state is given' {
        $s = New-TwinScenario
        $exe = New-GameFile $s 'OutRun 2' 'outrun2.xbe'
        [void]$s.Registered.Add([pscustomobject]@{ Code = 'or2'; GamePath = $exe })
        $state = @{ Backup = $null; Done = $false; Error = $null }
        Invoke-Twins $s -BackupState $state
        $state.Done | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $s.Users 'TeknoChiOutRun2.xml') | Should -BeTrue

        $t = New-TwinScenario
        $exe2 = New-GameFile $t 'OutRun 2' 'outrun2.xbe'
        [void]$t.Registered.Add([pscustomobject]@{ Code = 'or2'; GamePath = $exe2 })
        Invoke-Twins $t -BackupState $null 6>$null
        Test-Path -LiteralPath (Join-Path $t.Users 'TeknoChiOutRun2.xml') | Should -BeFalse
        @($t.Records.Failures).Count | Should -Be 1
    }

    It 'registers the older profile when both profiles name the same game file' {
        Mock Write-Host { }
        Mock Save-XmlMaybe { }
        $r = Invoke-Pass1 -Folder 'The House of the Dead III' -GameFile 'hod3xb.xbe' -Templates @{ HOTD3 = 'hod3xb.xbe'; TeknoChiTheHouseOfTheDeadIII = 'hod3xb.xbe' } -Names @{ HOTD3 = 'The House of the Dead III'; TeknoChiTheHouseOfTheDeadIII = 'The House of the Dead III' }
        $older = @($r.Registered | Where-Object { $_.Code -eq 'HOTD3' })
        $older.Count | Should -Be 1
        $older[0].GamePath | Should -BeLike '*hod3xb.xbe'
        $twin = @($r.Registered | Where-Object { $_.Code -eq 'TeknoChiTheHouseOfTheDeadIII' })
        $twin.Count | Should -Be 1
        $twin[0].GamePath | Should -BeExactly $older[0].GamePath
    }

    It 'registers a TeknoChi game that has no older profile from its own file' {
        Mock Write-Host { }
        Mock Save-XmlMaybe { }
        $r = Invoke-Pass1 -Folder 'Ghost Squad' -GameFile 'vsg.xbe' -Templates @{ TeknoChiGhostSquad = 'vsg.xbe' }
        $hit = @($r.Registered | Where-Object { $_.Code -eq 'TeknoChiGhostSquad' })
        $hit.Count | Should -Be 1
        $hit[0].GamePath | Should -BeLike '*vsg.xbe'
    }
}
