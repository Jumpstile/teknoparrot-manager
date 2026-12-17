#Requires -Module Pester

# Revolution X (TeknoXUnit, profile xunit_revx) came in TeknoParrot 1.0.0.2380 with no game list (DAT) entry yet. The player must still get the game
# registered from its game file revx.zip and see its full name, from TeknoParrot's own profile and metadata alone. The fixture profile has the
# fields of the real profile that matter here: the emulator type, the game file, GunGame and the "Game Revision" DynamicDropdown.
BeforeAll {
    $sourcePath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Failed to parse TeknoParrot-Manager.ps1: $($parseErrors -join '; ')" }

    $wanted = @(
        'Register-GamesLegacy', 'Backfill-SecondaryExecutablePath', 'Confirm-TpmRegistrationSafetyBackup',
        'Set-SecondaryExecutablePath', 'Get-TpmMissingGameSetFiles', 'Get-TpmGameFileSet', 'Get-ExeAlternatives', 'Test-TpmGameMutationPath', 'Add-TpmUnavailableDriveGame',
        'Get-TpmTransactionField', 'Read-Xml', 'Get-PrimaryExecutableName', 'Get-NormalizedGameKey',
        'Get-DiceSimilarity', 'Get-TpmBaseTitleKey', 'Resolve-BestFuzzyMatch', 'Resolve-ProfileCode', 'Get-GameFiles',
        'Save-XmlMaybe', 'Get-TpmProfileWriteFingerprint', 'Resolve-TpmRegistrationSaveFailure',
        'New-TpmVerifiedUserProfilesBackup', 'Assert-TpmRegisteredGamePath', 'Set-TpmRegistrationGamePath',
        'Test-PathInside', 'Get-DatEntryForZipName', 'Get-TpmZipBaseName', 'Get-TpmBezelNumberText',
        'Get-TpmProfileFileExtensions', 'Get-TpmDatNamedProfileCodes', 'Register-TpmDatSecondProfiles', 'Register-TpmTeknoChiTwins', 'Get-TpmTeknoChiTwinTable', 'Get-TpmGameRulesSteps',
        'Build-ProfileIndex', 'Get-TpmDirectoryEntriesWithDiscoveryProgress',
        'Get-TpmGameTitle', 'Get-TpmTeknoParrotGameName', 'Get-TpmTeknoParrotMetadataFacts', 'Get-TpmGameDisplayLabel', 'Split-TpmRunTogetherGameName'
    )
    $functions = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $wanted }, $true))
    if (@($functions | ForEach-Object { $_.Name } | Sort-Object -Unique).Count -ne $wanted.Count) {
        throw ("Expected one definition of each of: {0}" -f ($wanted -join ', '))
    }
    $functionPath = Join-Path $TestDrive ('revx-functions-' + [guid]::NewGuid().ToString('N') + '.ps1')
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionPath -Encoding utf8
    . $functionPath

    $script:RawThrillsPathLimits = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1

    function Write-Log { param([string]$msg) }
    function Get-TpmGuideSetupExecutables { param($ProfileSet, $ProfileIndex) @{} }
    function Write-TpmCompactExtractionProgress {
        param([string]$Phase, [string]$Label, [int]$Current, [int]$Total, [datetime]$StartedAt, [switch]$Complete, [string]$Outcome = 'Final')
    }
    function Get-TpmRegisteredProfileFilesWithDiscoveryProgress {
        param([string]$UserProfilesDir, [string]$ProgressLabel, [string]$EnumerationErrorAction)
        return @(Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)
    }
    function Test-TpmRegistrationLedgerConfigured { return $false }
    function Test-TpmRegistrationLedgerStopped { return $false }
    function Start-TpmRegistrationMapping {
        param([string]$Folder, [string]$Code, [string]$Match, [string]$IntendedPath, [string]$TemplatePath, [bool]$DryRun = $false)
        return $null
    }
    function Complete-TpmRegistrationMapping { param([string]$MappingId, [string]$Outcome, [bool]$WriteAttempted = $false, [string]$Reason = '') }
    function Add-TpmRegistrationMappingFailure { param([string]$Folder, [string]$Code, [string]$Match, [string]$Reason, [string]$TemplatePath = '', [bool]$DryRun = $false) }

    $script:RevxProfile = @'
<?xml version="1.0" encoding="utf-8"?>
<GameProfile>
  <GamePath />
  <GameNameInternal>Revolution X</GameNameInternal>
  <EmulationProfile>TeknoXUnit</EmulationProfile>
  <EmulatorType>TeknoXUnit</EmulatorType>
  <ExecutableName>revx.zip</ExecutableName>
  <GunGame>true</GunGame>
  <ConfigValues>
    <FieldInformation>
      <CategoryName>General</CategoryName>
      <FieldName>Game Revision</FieldName>
      <FieldValue>xunit_revx</FieldValue>
      <FieldType>DynamicDropdown</FieldType>
    </FieldInformation>
  </ConfigValues>
</GameProfile>
'@
    $script:RevxMetadata = '{"game_name":"Revolution X","game_genre":"Shooter","icon_name":"","platform":"Midway X-Unit","release_year":"1994","general_issues":"Select revx.zip."}'

    # A TeknoParrot folder with only the Revolution X profile (and, when asked, its metadata) and a games folder holding the given folders.
    function New-RevxLibrary {
        param([string[]]$GameFolders, [switch]$WithMetadata)
        $root = Join-Path $TestDrive ('revx-' + [guid]::NewGuid().ToString('N'))
        $paths = [pscustomobject]@{ Root = $root; Games = (Join-Path $root 'Games'); Users = (Join-Path $root 'UserProfiles'); Tp = (Join-Path $root 'TeknoParrot'); Profiles = (Join-Path (Join-Path $root 'TeknoParrot') 'GameProfiles') }
        New-Item -ItemType Directory -Path $paths.Games, $paths.Users, $paths.Profiles -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $paths.Profiles 'xunit_revx.xml'), $script:RevxProfile)
        if ($WithMetadata) {
            New-Item -ItemType Directory -Path (Join-Path $paths.Tp 'Metadata') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path (Join-Path $paths.Tp 'Metadata') 'xunit_revx.json'), $script:RevxMetadata)
        }
        foreach ($folder in $GameFolders) {
            New-Item -ItemType Directory -Path (Join-Path $paths.Games $folder) -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path (Join-Path $paths.Games $folder) 'revx.zip'), 'fixture')
        }
        return $paths
    }
}

Describe 'Revolution X without a game list entry' {
    BeforeEach {
        Mock Write-Host { }
        Mock Save-XmlMaybe { }
    }

    It 'registers a folder that holds revx.zip under the TeknoXUnit profile, with no game list' {
        $lib = New-RevxLibrary -GameFolders @('Revolution X (1994)[Midway X Unit][TP]')
        $index = Build-ProfileIndex -gameProfilesDir $lib.Profiles
        $r = @(Register-GamesLegacy -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex $index `
            -gameProfilesDir $lib.Profiles -datIndex @{} -profileSet @('xunit_revx') -tpRootDir $lib.Tp -subFolderMap @{} -DryRun $true)[0]
        (@($r.Registered | ForEach-Object { $_.Code }) -join ',') | Should -BeExactly 'xunit_revx'
        @($r.Registered)[0].GamePath | Should -BeLike '*\Revolution X (1994)`[Midway X Unit`]`[TP`]\revx.zip'
        @($r.Ambiguous).Count | Should -Be 0
        @($r.Unmatched).Count | Should -Be 0
    }

    It 'shows the full game name, not the profile code, from TeknoParrot''s metadata or else the profile itself' -ForEach @(@{ WithMetadata = $true }, @{ WithMetadata = $false }) {
        $lib = New-RevxLibrary -GameFolders @() -WithMetadata:$WithMetadata
        Get-TpmGameTitle -Code 'xunit_revx' -TpRoot $lib.Tp | Should -BeExactly 'Revolution X'
    }
}
