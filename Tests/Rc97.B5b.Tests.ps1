#Requires -Module Pester

# RC9.7 batch B5b: Shining Force Cross Exlesia title movie fix, per-game messages (#351) and the dotted "Ver. C" shader ZIP name.
# Every case runs on disposable synthetic files in TestDrive; no real game file, game program or archive is read or run.
Describe 'Exlesia title movie fix: the recipe' {
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $script:ExlRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $script:ExlEnginePath = Join-Path $script:ExlRepoRoot 'scripts\TpmRequiredPatchEngine.ps1'
    $mainScriptPath = Join-Path $script:ExlRepoRoot 'TeknoParrot-Manager.ps1'
    $parseTokens = $null
    $parseErrors = $null
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainScriptPath, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Unable to parse manager helper source for the Elysion tests.' }
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathLengthAllowed','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup','Get-DetectedGpuVendor')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)

    # Hashes read from the real ZIP members (read-only) and the evidence file; copied here in upper case.
    $script:ExlOriginalSha256 = '0DE30BABFC41E780D0B1D468C8A3E6A7EA26ECDD9225D7868E287B01993C9D90'
    $script:ExlMovieFixedSha256 = '6990543469204CDDB062C7C963BBA929BD6E2ABB7DC5F273A1061DEB7C6D6DE4'
    $script:ExlMovieFixedSha1 = 'DF991C1B2345431AABF3A76265CF6285BF6397B8'
    $script:ExlRecipeId = 'shining-force-cross-exlesia-title-movie-self-executable'

    function Get-ExlBytesSha256 {
        param([Parameter(Mandatory)][byte[]]$Bytes)
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','') } finally { $sha.Dispose() }
    }
    function Get-ExlFileSha256 { param([Parameter(Mandatory)][string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

    # A synthetic game folder with a program file and the Exlesia recipe cloned from the bundled catalog and re-pinned to the synthetic bytes.
    function New-ExlCase {
        param([Parameter(Mandatory)][string]$Name, [byte[]]$ProgramBytes = $null)
        $root = Join-Path $TestDrive $Name
        $game = Join-Path $root 'g'; $payload = Join-Path $root 'p'; $recovery = Join-Path $root 'r'; $protected = Join-Path $root 'x'
        foreach ($directory in @($game,$payload,$recovery,$protected)) { [void][IO.Directory]::CreateDirectory($directory) }
        $originalBytes = [Text.Encoding]::ASCII.GetBytes('exlesia synthetic original program; never run')
        $movieBytes = [Text.Encoding]::ASCII.GetBytes('exlesia synthetic movie-fixed program; never run')
        $hashes = @{ Original = (Get-ExlBytesSha256 $originalBytes); Movie = (Get-ExlBytesSha256 $movieBytes) }
        [IO.File]::WriteAllBytes((Join-Path $payload 'movie.exe'), $movieBytes)
        [IO.File]::WriteAllBytes((Join-Path $game 'game.exe'), $(if ($ProgramBytes) { $ProgramBytes } else { $originalBytes }))
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ExlRepoRoot
        $found = @($catalog.Entries | Where-Object Id -CEQ $script:ExlRecipeId)
        if ($found.Count -ne 1) { throw 'Missing bundled Exlesia recipe.' }
        $entry = $found[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $entry.Id = 'fixture.exlesia.movie'
        $entry.ProfileId = 'SyntheticExlesia'
        $entry.Executable = 'game.exe'
        $entry.ExecutableSha256 = $hashes.Original
        $entry.Operations[0].Target = 'game.exe'
        $entry.Operations[0].BeforeSha256 = $hashes.Original
        $entry.Operations[0].AfterSha256 = $hashes.Movie
        $entry.Operations[0].Payload = 'movie.exe'
        $entry.Operations[0].PayloadSha256 = $hashes.Movie
        $content = [pscustomobject]@{Schema=3; Entries=@($entry)} | ConvertTo-Json -Depth 20
        $inputs = @{
            CatalogContent=$content; CatalogSha256=(Get-TpmPatchTextSha256 $content); ProfileId='SyntheticExlesia'; PatchId='fixture.exlesia.movie'
            GameRoot=$game; PayloadRoot=$payload; RecoveryRoot=$recovery; ProtectedRoots=@($protected)
        }
        return [pscustomobject]@{ Inputs = $inputs; Program = (Join-Path $game 'game.exe'); Recovery = $recovery; Hashes = $hashes }
    }
}

    It 'pins the real original and movie-fixed program hashes, its own source ZIP, and needs no exclusive group' {
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ExlRepoRoot
        $recipe = @($catalog.Entries | Where-Object Id -CEQ $script:ExlRecipeId)
        $recipe.Count | Should -Be 1
        $recipe = $recipe[0]
        $recipe.ProfileId | Should -BeExactly 'ShiningForceCrossExlesia'
        $recipe.Executable | Should -BeExactly 'project_f-ringedge-release.exe'
        $recipe.ExecutableSha256 | Should -BeExactly $script:ExlOriginalSha256
        $recipe.AllowExecutableSelfPatch | Should -BeTrue
        $recipe.Operations.Count | Should -Be 1
        $recipe.Operations[0].BeforeSha256 | Should -BeExactly $script:ExlOriginalSha256
        $recipe.Operations[0].AfterSha256 | Should -BeExactly $script:ExlMovieFixedSha256
        $recipe.SourceSha256 | Should -BeExactly $script:ExlMovieFixedSha256
        $recipe.SourceSha1 | Should -BeExactly $script:ExlMovieFixedSha1
        $recipe.SourceSize | Should -Be 31271424
        $recipe.SourceSet | Should -BeExactly 'Shining Force - Cross Exlesia Zenith Ver. 2.0 (3.10.00 Ver. D)(2015-01-23)(JPN)[Sega RingEdge][TP].zip'
        $recipe.SourceEntry | Should -BeExactly 'project_f-ringedge-release.moviefix.exe'
        [string]$recipe.ExclusiveGroup | Should -BeExactly ''
        # Like the Elysion fix, it is optional: "install patches for my registered games" skips it.
        Test-TpmRequiredPatchOptional -Entry $recipe | Should -BeTrue
    }

    It 'applies the movie fix with a verified backup, then undoes it back to the original hash' {
        $case = New-ExlCase 'apply-undo'
        $inputs = $case.Inputs
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Ready'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        Get-ExlFileSha256 $case.Program | Should -BeExactly $case.Hashes.Movie
        $receipt = [IO.File]::ReadAllText((Join-Path $applied.RecoveryDirectory 'receipt.json')) | ConvertFrom-Json
        Get-ExlFileSha256 $receipt.Operations[0].Backup | Should -BeExactly $case.Hashes.Original
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'AlreadyApplied'
        $undone = Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false
        $undone.Status | Should -BeExactly 'Restored'
        Get-ExlFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
    }

    It 'refuses a program that is not the exact Zenith original and writes nothing' {
        $unknown = [Text.Encoding]::ASCII.GetBytes('exlesia synthetic UNKNOWN program (another dump); never run')
        $case = New-ExlCase 'unknown-build' $unknown
        $inputs = $case.Inputs
        $plan = Get-TpmPatchPlan @inputs
        $plan.Status | Should -BeExactly 'Unavailable'
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw
        Get-ExlFileSha256 $case.Program | Should -BeExactly (Get-ExlBytesSha256 $unknown)
        @(Get-ChildItem -LiteralPath $case.Recovery -Directory -ErrorAction SilentlyContinue).Count | Should -Be 0
    }
}

Describe 'Exlesia registration: pass 3 picks the exe the guide names'  {
BeforeAll {
    $sourcePath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw "Failed to parse TeknoParrot-Manager.ps1: $($parseErrors -join '; ')"
    }

    $b5bWanted = @(
        'Register-GamesLegacy', 'Get-TpmGuideStandaloneGames', 'Get-TpmEggmanGameDataCachePath', 'Read-TpmSavedGuideRows', 'Get-TpmGuideText', 'Get-TpmGuideSetupExecutables',
        'Backfill-SecondaryExecutablePath',
        'Confirm-TpmRegistrationSafetyBackup',
        'Set-SecondaryExecutablePath', 'Get-TpmMissingGameSetFiles', 'Get-TpmGameFileSet', 'Get-ExeAlternatives',
        'Test-TpmGameMutationPath',
        'Add-TpmUnavailableDriveGame',
        'Get-TpmTransactionField',
        'Read-Xml',
        'Get-PrimaryExecutableName',
        'Get-NormalizedGameKey',
        'Get-DiceSimilarity',
        'Get-TpmBaseTitleKey', 'Resolve-BestFuzzyMatch', 'Get-TpmTeknoParrotNamesForCodes', 'Get-TpmTeknoParrotGameName', 'Get-TpmTeknoParrotMetadataFacts',
        'Resolve-ProfileCode',
        'Get-GameFiles',
        'Save-XmlMaybe', 'Get-TpmProfileWriteFingerprint', 'Resolve-TpmRegistrationSaveFailure',
        'New-TpmVerifiedUserProfilesBackup',
        'Assert-TpmRegisteredGamePath',
        'Set-TpmRegistrationGamePath', 'Get-DatEntryForZipName', 'Get-TpmZipBaseName', 'Get-TpmBezelNumberText',
        'Get-TpmProfileFileExtensions', 'Get-TpmDatNamedProfileCodes', 'Register-TpmDatSecondProfiles', 'Get-TpmTeknoChiTwinTable', 'Get-TpmGameRulesSteps', 'Register-TpmTeknoChiTwins',
        'Update-TpmProfileToOwnGameFolder', 'Test-TpmPathInOtherGameFolder', 'Test-PathInside',
        'Get-TpmGameTitle', 'Get-TpmGameTitleWithCode', 'Get-TpmGameDisplayLabel', 'Split-TpmRunTogetherGameName'
    )
    $functions = @(
        $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                $node.Name -in $b5bWanted
        }, $true)
    )
    $foundNames = @($functions | ForEach-Object { $_.Name } | Sort-Object -Unique)
    if ($functions.Count -ne $b5bWanted.Count -or $foundNames.Count -ne $b5bWanted.Count) {
        throw ("Expected exactly one definition of each of: {0}. Found: {1}" -f ($b5bWanted -join ', '), (($functions | ForEach-Object { $_.Name }) -join ', '))
    }
    $functionPath = Join-Path $TestDrive ('b5b-register-functions-' + [guid]::NewGuid().ToString('N') + '.ps1')
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" |
        Set-Content -LiteralPath $functionPath -Encoding utf8
    . $functionPath

    # Top-level production constants that AST function extraction never sees.
    $script:RawThrillsPathLimits = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1

    $script:b5bLog = New-Object System.Collections.Generic.List[string]
    $script:b5bHost = New-Object System.Collections.Generic.List[string]
    $script:b5bEvents = New-Object System.Collections.Generic.List[string]

    # Logging, compact progress and the registration evidence ledger are outside
    # this backup-gate test: keep them inert (no ledger configured, never stopped).
    function Write-Log {
        param([string]$msg)
        [void]$script:b5bLog.Add($msg)
    }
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
    function Complete-TpmRegistrationMapping {
        param([string]$MappingId, [string]$Outcome, [bool]$WriteAttempted = $false, [string]$Reason = '')
    }
    function Add-TpmRegistrationMappingFailure {
        param([string]$Folder, [string]$Code, [string]$Match, [string]$Reason, [string]$TemplatePath = '', [bool]$DryRun = $false)
    }

    function New-B5bFile {
        param([Parameter(Mandatory)][string]$Path, [string]$Text = 'fixture')
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
        return $Path
    }
    function New-B5bTemplate {
        param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Code, [string]$ExecutableName = '')
        $path = Join-Path $Dir ($Code + '.xml')
        [void](New-B5bFile -Path $path -Text ('<GameProfile><GamePath></GamePath><ExecutableName>{0}</ExecutableName></GameProfile>' -f $ExecutableName))
        return $path
    }

    function Invoke-B5bPass3 {
        param([Parameter(Mandatory)][string]$FolderName, [string[]]$Files, [string]$Code = 'ShiningForceCrossExlesia')
        $root = Join-Path $TestDrive ('b5b-reg-' + [guid]::NewGuid().ToString('N'))
        $games = Join-Path $root 'Games'; $userProfiles = Join-Path $root 'UserProfiles'; $gameProfiles = Join-Path $root 'GameProfiles'; $tpRoot = Join-Path $root 'TeknoParrot'
        New-Item -ItemType Directory -Path $games, $userProfiles, $gameProfiles, $tpRoot -Force | Out-Null
        foreach ($file in $Files) { [void](New-B5bFile -Path (Join-Path $games (Join-Path $FolderName $file))) }
        [void](New-B5bTemplate -Dir $gameProfiles -Code $Code -ExecutableName '')
        $profileSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$profileSet.Add($Code)
        $state = @{ Backup = $null; Done = $false; Error = $null }
        $result = @(Register-GamesLegacy -userProfilesDir $userProfiles -installFolder $games -profileIndex @{} -gameProfilesDir $gameProfiles -datIndex @{} -profileSet $profileSet -DryRun $false -tpRootDir $tpRoot -subFolderMap @{} -BackupState $state)
        return $result[0]
    }

    # A folder named like its profile code, with no profile file for that code in the TeknoParrot GameProfiles folder (the EFMM case).
    function Invoke-B5bPass3NoProfile {
        param([Parameter(Mandatory)][string]$Code)
        $root = Join-Path $TestDrive ('b5b-noprofile-' + [guid]::NewGuid().ToString('N'))
        $games = Join-Path $root 'Games'; $userProfiles = Join-Path $root 'UserProfiles'; $gameProfiles = Join-Path $root 'GameProfiles'; $tpRoot = Join-Path $root 'TeknoParrot'
        New-Item -ItemType Directory -Path $games, $userProfiles, $gameProfiles, $tpRoot -Force | Out-Null
        [void](New-B5bFile -Path (Join-Path $games ($Code + '\game.exe')))
        $profileSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$profileSet.Add($Code)
        $state = @{ Backup = $null; Done = $false; Error = $null }
        $result = @(Register-GamesLegacy -userProfilesDir $userProfiles -installFolder $games -profileIndex @{} -gameProfilesDir $gameProfiles -datIndex @{} -profileSet $profileSet -DryRun $false -tpRootDir $tpRoot -subFolderMap @{} -BackupState $state)
        return $result[0]
    }
    function New-B5bGuideCache {
        param([Parameter(Mandatory)][string]$Json)
        $path = Join-Path $TestDrive ('guide-' + [guid]::NewGuid().ToString('N') + '.json')
        [IO.File]::WriteAllText($path, $Json)
        return $path
    }

}

    BeforeEach {
        $script:b5bLog = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { }
        Mock Save-XmlMaybe { }
        Mock Assert-TpmRegisteredGamePath { }
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Required = $true; Attempted = $true; Created = $true; Succeeded = $true; Verified = $true; Path = 'fixture-verified-backup'; Reason = $null; Manifest = @() } }
        # The saved guide copy: the exe the guide names (setup_exe) is what pass 3 prefers for a profile with an empty ExecutableName.
        $script:b5bGuideRows = @([pscustomobject]@{ profile_name = 'ShiningForceCrossExlesia'; setup_exe = 'project_f-ringedge-release.exe'; variants = @() })
        Mock Read-TpmSavedGuideRows { $script:b5bGuideRows }
    }

    It 'registers project_f-ringedge-release.exe, not the movie-fixed copy or another exe, for the Exlesia profile' {
        $result = Invoke-B5bPass3 -FolderName 'Shining Force - Cross Exlesia' -Files @('mfetcher.exe', 'project_f-ringedge-release.moviefix.exe', 'project_f-ringedge-release.exe')
        @($result.Registered).Count | Should -Be 1
        $result.Registered[0].Code | Should -BeExactly 'ShiningForceCrossExlesia'
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly 'project_f-ringedge-release.exe'
    }

    It 'finds the exe through a variant row of the guide, and takes none from a guide row with a folder in its exe name or a different game' {
        # Mutation: take setup_exe from any row -> a folder path or another game's exe would be used.
        $script:b5bGuideRows = @(
            [pscustomobject]@{ profile_name = 'Other'; setup_exe = 'project_f-ringedge-release.moviefix.exe'; variants = @() }
            [pscustomobject]@{ profile_name = 'Parent'; setup_exe = 'sub/game.exe'; variants = @([pscustomobject]@{ profile_name = 'ShiningForceCrossExlesia'; setup_exe = 'project_f-ringedge-release.exe' }) }
        )
        $result = Invoke-B5bPass3 -FolderName 'Shining Force - Cross Exlesia' -Files @('mfetcher.exe', 'project_f-ringedge-release.moviefix.exe', 'project_f-ringedge-release.exe')
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly 'project_f-ringedge-release.exe'
        $script:b5bGuideRows = @([pscustomobject]@{ profile_name = 'ShiningForceCrossExlesia'; setup_exe = 'sub/project_f-ringedge-release.exe'; variants = @() })
        $result = Invoke-B5bPass3 -FolderName 'Shining Force - Cross Exlesia' -Files @('mfetcher.exe', 'project_f-ringedge-release.exe')
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly 'mfetcher.exe'
    }

    It 'gives today''s result with no saved guide copy: the first exe, not the Exlesia exe' {
        $script:b5bGuideRows = $null
        $result = Invoke-B5bPass3 -FolderName 'Shining Force - Cross Exlesia' -Files @('mfetcher.exe', 'project_f-ringedge-release.moviefix.exe', 'project_f-ringedge-release.exe')
        @($result.Registered).Count | Should -Be 1
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly 'mfetcher.exe'
    }

    # The three games of the real data where the old rule (the first exe the file system lists) took a settings tool, a loader or the wrong game exe. Which exe is listed
    # first is up to the file system and the engine, so only the guide's choice is asserted.
    It 'registers the exe the guide names for <Code>, not <Wrong> beside it' -ForEach @(
        @{ Code = 'AlpineRacer'; Folder = 'Alpine Racer'; Wrong = 'nvapi_alpine_settings.exe'; Right = 'sdaemon.exe' }
        @{ Code = 'DragonDanceNesica'; Folder = 'Dragon Dance Nesica'; Wrong = 'game.exe'; Right = 'game_liong.exe' }
        @{ Code = 'TetrisTheGrandMaster3TerrorInstinct'; Folder = 'Tetris The Grand Master 3 Terror Instinct'; Wrong = 'game-gloader.exe'; Right = 'game.exe' }
    ) {
        $script:b5bGuideRows = @([pscustomobject]@{ profile_name = $Code; setup_exe = $Right; variants = @() })
        $result = Invoke-B5bPass3 -FolderName $Folder -Files @($Wrong, $Right) -Code $Code
        @($result.Registered).Count | Should -Be 1
        $result.Registered[0].Code | Should -BeExactly $Code
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly $Right
    }

    It 'falls back to the first exe when the exe the guide names is not in the folder' {
        $result = Invoke-B5bPass3 -FolderName 'Shining Force - Cross Exlesia' -Files @('zz-other.exe')
        @($result.Registered).Count | Should -Be 1
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly 'zz-other.exe'
    }

    # The sequel-number check ignores a trailing "Ver. N.N" only for the codes in the exe table (Exlesia); every other rejection is unchanged.
    It 'registers a folder named like the real Zenith ZIP to Exlesia with its exe, and still rejects a Ver. suffix with a different sequel number for any other game' {
        $folder = 'Shining Force - Cross Exlesia Zenith Ver. 2.0 (3.10.00 Ver. D)(2015-01-23)(JPN)[Sega RingEdge][TP]'
        $result = Invoke-B5bPass3 -FolderName $folder -Files @('mfetcher.exe', 'project_f-ringedge-release.moviefix.exe', 'project_f-ringedge-release.exe')
        @($result.Registered).Count | Should -Be 1
        $result.Registered[0].Code | Should -BeExactly 'ShiningForceCrossExlesia'
        [IO.Path]::GetFileName($result.Registered[0].GamePath) | Should -BeExactly 'project_f-ringedge-release.exe'
        $other = Invoke-B5bPass3 -FolderName 'Cobalt Strike 2 Ver. 1.0' -Files @('cobalt.exe') -Code 'CobaltStrike'
        @($other.Registered).Count | Should -Be 0
        @($script:b5bLog | Where-Object { $_ -like "*rejected fuzzy candidate 'CobaltStrike'*different sequel number*" }).Count | Should -Be 1
    }

    It 'reads only the Standalone games from the saved guide copy, and nothing when the copy is missing or unreadable' {
        $cache = New-B5bGuideCache '[{"profile_name":"EFMM","archive_name":"Escape from Monster Manor (Standalone)(0.82)","tp_loader":"Standalone"},{"profile_name":"Other","archive_name":"Other","tp_loader":"TeknoParrot"},{"profile_name":"NoLoader","archive_name":"x"}]'
        Mock Get-TpmEggmanGameDataCachePath { $cache }
        $found = @(Get-TpmGuideStandaloneGames)
        $found.Count | Should -Be 1
        $found[0].profile_name | Should -BeExactly 'EFMM'
        Mock Get-TpmEggmanGameDataCachePath { Join-Path $TestDrive 'no-such-guide.json' }
        @(Get-TpmGuideStandaloneGames).Count | Should -Be 0
        $bad = New-B5bGuideCache 'not json {'
        Mock Get-TpmEggmanGameDataCachePath { $bad }
        @(Get-TpmGuideStandaloneGames).Count | Should -Be 0
    }

    It 'says a Standalone game runs on its own outside TeknoParrot, and never tells its owner to update TeknoParrot' {
        $cache = New-B5bGuideCache '[{"profile_name":"EFMM","archive_name":"EFMM","tp_loader":"Standalone"}]'
        Mock Get-TpmEggmanGameDataCachePath { $cache }
        $result = Invoke-B5bPass3NoProfile -Code 'EFMM'
        @($result.Registered).Count | Should -Be 0
        @($result.Unmatched) | Should -Contain 'EFMM'
        @($script:b5bLog | Where-Object { $_ -like "*'EFMM' runs on its own outside TeknoParrot*" }).Count | Should -Be 1
        @($script:b5bLog | Where-Object { $_ -like '*update TeknoParrot*' }).Count | Should -Be 0
    }

    It 'keeps today''s wording when the saved guide copy is missing' {
        Mock Get-TpmEggmanGameDataCachePath { Join-Path $TestDrive 'no-such-guide.json' }
        $result = Invoke-B5bPass3NoProfile -Code 'EFMM'
        @($result.Registered).Count | Should -Be 0
        @($script:b5bLog | Where-Object { $_ -like "*TeknoParrot has no game profile named 'EFMM'*update TeknoParrot*" }).Count | Should -Be 1
    }
}

Describe 'Exlesia rules text' {
    BeforeAll {
        $script:b5bDecisions = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmGameSupportDecisions.json') -Raw | ConvertFrom-Json
        $script:b5bRules = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\game-data\TpmGameRules.json') -Raw | ConvertFrom-Json
    }

    It 'says TPM can apply the movie fix, and the signed rules no longer call the game broken' {
        $row = @($script:b5bDecisions.Profiles | Where-Object Profile -ceq 'ShiningForceCrossExlesia')
        $row.Count | Should -Be 1
        $row[0].Disposition | Should -BeExactly 'tpm-applies-patch'
        @($row[0].Signals) | Should -Contain 'recipe'
        @($row[0].Signals) | Should -Not -Contain 'broken'
        $row[0].Reason | Should -Match 'title-movie fix'
        @($script:b5bRules.Games | Where-Object Profile -ceq 'ShiningForceCrossExlesia').Count | Should -Be 0
        [int]$script:b5bRules.Version | Should -BeGreaterOrEqual 3
    }
}

Describe 'Per-game messages (#351)' {
    BeforeAll {
        $script:b5bDecisions = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmGameSupportDecisions.json') -Raw | ConvertFrom-Json
        $script:b5bRules = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\game-data\TpmGameRules.json') -Raw | ConvertFrom-Json
        $script:b5bChecks = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmThirdPartyChecks.json') -Raw | ConvertFrom-Json
    }

    It 'no longer says TPM ships a game profile, in either file (TPM ships none)' {
        @($script:b5bDecisions.Profiles | Where-Object { [string]$_.Reason -like "*shipped profile*" }).Count | Should -Be 0
        @($script:b5bRules.Games | Where-Object { [string]$_.Reason -like "*shipped profile*" }).Count | Should -Be 0
        @($script:b5bRules.Games | Where-Object { [string]$_.Reason -like "TeknoParrot's own profile already sets this*" }).Count | Should -Be 19
    }

    It 'shows the signed rules the same disposition and reason as the decisions for every game the rules carry' {
        $dataDispositions = @('guided', 'needs-own-archive', 'not-supported', 'register-only')
        $rows = @($script:b5bDecisions.Profiles | Where-Object { $_.Disposition -cin $dataDispositions -and $_.PSObject.Properties['Hand'] -and $_.Hand })
        $rows.Count | Should -Be @($script:b5bRules.Games).Count
        foreach ($row in $rows) {
            $rule = @($script:b5bRules.Games | Where-Object { $_.Profile -ceq $row.Profile })
            $rule.Count | Should -Be 1 -Because $row.Profile
            $rule[0].Disposition | Should -BeExactly $row.Disposition -Because $row.Profile
            $rule[0].Reason | Should -BeExactly $row.Reason -Because $row.Profile
        }
    }

    It 'tells the owner of the old Ghost Squad Evolution to use the Elfloader2 version, and the Elfloader2 owner what to do without sound' {
        $gsevo = @($script:b5bRules.Games | Where-Object Profile -ceq 'GSEVO')
        $gsevo.Count | Should -Be 1
        $gsevo[0].Reason | Should -Match 'Elfloader2'
        $sound = @($script:b5bChecks.Entries | Where-Object Profile -ceq 'GSEVOELF2')
        $sound.Count | Should -Be 1
        $sound[0].CanCheck | Should -BeFalse
        $sound[0].Message | Should -Match 'OpenAL 1\.1'
        $sound[0].Message | Should -Match 'never installs'
    }

    It 'says the screen-size games run as is, and GRID adds the LAN cabinet number' {
        foreach ($profile in @('Batman', 'GRID', 'JusticeLeague', 'SSASR')) {
            $rule = @($script:b5bRules.Games | Where-Object Profile -ceq $profile)
            $rule.Count | Should -Be 1 -Because $profile
            $rule[0].Reason | Should -Match '^Runs as is\. To change the screen size' -Because $profile
        }
        (@($script:b5bRules.Games | Where-Object Profile -ceq 'GRID')[0]).Reason | Should -Match 'cabinet number'
    }

    It 'gives EFMM a plain guide-derived decision that says it runs on its own outside TeknoParrot' {
        $row = @($script:b5bDecisions.Profiles | Where-Object Profile -ceq 'EFMM')
        $row.Count | Should -Be 1
        $row[0].Loader | Should -BeExactly 'Standalone'
        $row[0].Disposition | Should -BeExactly 'not-supported'
        $row[0].Reason | Should -Match 'runs on its own, outside TeknoParrot'
        # The row is guide-derived (no hand reason), so the signed rules file does not carry it: TPM reads the Standalone loader from the saved guide copy at run time.
        $row[0].PSObject.Properties['Hand'] | Should -BeNullOrEmpty
    }
}

Describe 'Elysion Ver. C ZIP name' {
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $script:VcRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $script:VcEnginePath = Join-Path $script:VcRepoRoot 'scripts\TpmRequiredPatchEngine.ps1'
    $mainScriptPath = Join-Path $script:VcRepoRoot 'TeknoParrot-Manager.ps1'
    $parseTokens = $null
    $parseErrors = $null
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainScriptPath, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Unable to parse manager helper source for the Ver. C ZIP tests.' }
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathLengthAllowed','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup','Get-DetectedGpuVendor')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)

    $script:VcDotted = 'Shining Force - Cross Elysion (2.06.00 Ver. C)(2012-12-29)(JPN)[Sega RingEdge][TP].zip'
    $script:VcPlain = 'Shining Force - Cross Elysion (2.06.00 Ver C)(2012-12-29)(JPN)[Sega RingEdge][TP].zip'
    $script:VcTight = 'Shining Force - Cross Elysion (2.06.00 Ver.C)(2012-12-29)(JPN)[Sega RingEdge][TP].zip'

    function Get-VcBytesHash {
        param([Parameter(Mandatory)][byte[]]$Bytes, [ValidateSet('SHA1','SHA256')][string]$Algorithm = 'SHA256')
        $hasher = [Security.Cryptography.HashAlgorithm]::Create($Algorithm)
        try { return [BitConverter]::ToString($hasher.ComputeHash($Bytes)).Replace('-','') } finally { $hasher.Dispose() }
    }
    function New-VcZip {
        param([string]$Path, [string]$Member, [byte[]]$Bytes)
        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        $stream = [IO.File]::Create($Path)
        try {
            $zip = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
            try { $entry = $zip.CreateEntry($Member).Open(); try { $entry.Write($Bytes, 0, $Bytes.Length) } finally { $entry.Dispose() } } finally { $zip.Dispose() }
        } finally { $stream.Dispose() }
    }
    function Copy-VcRecipe {
        param([Parameter(Mandatory)][string]$Id)
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:VcRepoRoot
        $found = @($catalog.Entries | Where-Object Id -CEQ $Id)
        if ($found.Count -ne 1) { throw ('Missing bundled recipe: ' + $Id) }
        return ($found[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json)
    }
    # The real AMD shader recipe, re-pinned to a synthetic shader file (the real hashes belong to a 3 GB ZIP that is never read here).
    function New-VcShaderRecipe {
        param([byte[]]$ShaderBytes, [string]$OldHash, [string]$ProgramHash)
        $recipe = Copy-VcRecipe 'shining-force-cross-elysion-shader-amd'
        $newHash = Get-VcBytesHash $ShaderBytes
        $recipe.ProfileId = 'SyntheticElysion'
        $recipe.Executable = 'game.exe'
        $recipe.ExecutableSha256 = $ProgramHash
        $recipe.PSObject.Properties.Remove('AlsoAcceptsExecutableSha256')
        $recipe.SourceSize = $ShaderBytes.Length
        $recipe.SourceSha1 = Get-VcBytesHash $ShaderBytes 'SHA1'
        $recipe.SourceSha256 = $newHash
        $recipe.Operations[0].BeforeSha256 = $OldHash
        $recipe.Operations[0].AfterSha256 = $newHash
        $recipe.Operations[0].PayloadSha256 = $newHash
        return $recipe
    }
}


    Describe 'Elysion shader recipes accept the dotted "Ver. C" ZIP name' {
        BeforeAll {
            $script:VcVerifiedAmdSha256 = '9078D9566E082AEE739B89724E0730CC35DA46DEE6EE4F9FFC6E24D22128A8CD'
            $script:VcVerifiedNvidiaSha256 = '830163BAAD73FFD15FE8206FE2682D2193D3074874349A487068771FEE0B4C98'
        }
        BeforeEach {
            $script:VcSource = Join-Path $TestDrive ('src-' + [guid]::NewGuid().ToString('N'))
            $script:VcTemp = Join-Path $TestDrive ('tmp-' + [guid]::NewGuid().ToString('N'))
            foreach ($directory in @($script:VcSource, $script:VcTemp)) { [void][IO.Directory]::CreateDirectory($directory) }
            $script:TpmOwnedLayout = [pscustomobject]@{ Root = $TestDrive; Temp = $script:VcTemp }
        }
        AfterEach { $script:TpmOwnedLayout = $null }

        It 'lists all three ZIP spellings (Ver C, Ver. C, Ver.C) for both shader recipes and keeps the member hashes the real ZIP members were checked against' {
            foreach ($id in @('shining-force-cross-elysion-shader-amd', 'shining-force-cross-elysion-shader-nvidia')) {
                $recipe = Copy-VcRecipe $id
                $choices = @(Get-TpmRequiredPatchSourceChoices -Entry $recipe)
                ($choices | ForEach-Object { $_.SourceSet }) | Should -Be @($script:VcPlain, $script:VcDotted, $script:VcTight)
                @($choices | ForEach-Object { $_.SourceEntry } | Select-Object -Unique).Count | Should -Be 1
            }
            (Copy-VcRecipe 'shining-force-cross-elysion-shader-amd').SourceSha256 | Should -BeExactly $script:VcVerifiedAmdSha256
            (Copy-VcRecipe 'shining-force-cross-elysion-shader-nvidia').SourceSha256 | Should -BeExactly $script:VcVerifiedNvidiaSha256
        }

        It 'finds and stages the shader from a folder that holds only the dotted ZIP' {
            $shader = [Text.Encoding]::ASCII.GetBytes('synthetic AMD shader')
            $recipe = New-VcShaderRecipe -ShaderBytes $shader -OldHash (Get-VcBytesHash ([Text.Encoding]::ASCII.GetBytes('old'))) -ProgramHash (Get-VcBytesHash ([Text.Encoding]::ASCII.GetBytes('prog')))
            New-VcZip -Path (Join-Path $script:VcSource $script:VcDotted) -Member 'rom/shader.farc.AMD' -Bytes $shader
            (Find-TpmRequiredPatchSourceChoice -Entry $recipe -Folder $script:VcSource).SourceSet | Should -BeExactly $script:VcDotted
            $stage = New-TpmRequiredPatchPayloadStage -Entry $recipe -SourceRoot $script:VcSource
            [IO.Path]::GetFileName([string]$stage.SourceArchive) | Should -BeExactly $script:VcDotted
        }

        It 'refuses a dotted ZIP whose shader member is different, and leaves nothing behind' {
            $shader = [Text.Encoding]::ASCII.GetBytes('synthetic AMD shader')
            $recipe = New-VcShaderRecipe -ShaderBytes $shader -OldHash (Get-VcBytesHash ([Text.Encoding]::ASCII.GetBytes('old'))) -ProgramHash (Get-VcBytesHash ([Text.Encoding]::ASCII.GetBytes('prog')))
            New-VcZip -Path (Join-Path $script:VcSource $script:VcDotted) -Member 'rom/shader.farc.AMD' -Bytes ([Text.Encoding]::ASCII.GetBytes('a different shader file'))
            { New-TpmRequiredPatchPayloadStage -Entry $recipe -SourceRoot $script:VcSource } | Should -Throw
            @(Get-ChildItem -LiteralPath $script:VcTemp -Force -ErrorAction SilentlyContinue).Count | Should -Be 0
        }

        # The one test that must pass before this ships: a shader fix applied under the older patch list can still be undone under the new one.
        It 'still undoes a shader fix that was applied before the dotted ZIP name was added' {
            $root = Join-Path $TestDrive ('undo-' + [guid]::NewGuid().ToString('N'))
            $game = Join-Path $root 'g'; $payload = Join-Path $root 'p'; $recovery = Join-Path $root 'r'; $protected = Join-Path $root 'x'
            foreach ($directory in @((Join-Path $game 'rom'),$payload,$recovery,$protected)) { [void][IO.Directory]::CreateDirectory($directory) }
            $program = [Text.Encoding]::ASCII.GetBytes('elysion synthetic program; never run')
            $oldShader = [Text.Encoding]::ASCII.GetBytes('synthetic NVIDIA shader')
            $newShader = [Text.Encoding]::ASCII.GetBytes('synthetic AMD shader')
            [IO.File]::WriteAllBytes((Join-Path $game 'game.exe'), $program)
            [IO.File]::WriteAllBytes((Join-Path $game 'rom\shader.farc'), $oldShader)
            [IO.File]::WriteAllBytes((Join-Path $payload 'amd.new'), $newShader)
            $recipe = New-VcShaderRecipe -ShaderBytes $newShader -OldHash (Get-VcBytesHash $oldShader) -ProgramHash (Get-VcBytesHash $program)
            $recipe.Id = 'fixture.elysion.amd'
            $recipe.Operations[0].Payload = 'amd.new'
            $recipe.Operations[0].Target = 'rom/shader.farc'
            $withAlternate = $recipe | ConvertTo-Json -Depth 20 | ConvertFrom-Json
            $recipe.PSObject.Properties.Remove('AlternateSources')
            $older = [pscustomobject]@{Schema=3; Entries=@($recipe)} | ConvertTo-Json -Depth 20
            $newer = [pscustomobject]@{Schema=3; Entries=@($withAlternate)} | ConvertTo-Json -Depth 20
            $newer | Should -Not -BeExactly $older
            $evidence = [pscustomobject]@{ Adapters=@([pscustomobject]@{Name='AMD Radeon synthetic fixture'}); ActiveAdapterIndex=0; ActiveAdapterName='AMD Radeon synthetic fixture'; ActiveGpuConfidence='INFERRED'; MultiGpuAmbiguous=$false }
            $base = @{ ProfileId='SyntheticElysion'; PatchId='fixture.elysion.amd'; GameRoot=$game; PayloadRoot=$payload; RecoveryRoot=$recovery; ProtectedRoots=@($protected) }
            $applyInputs = $base.Clone(); $applyInputs.CatalogContent = $older; $applyInputs.CatalogSha256 = Get-TpmPatchTextSha256 $older; $applyInputs.HardwareEvidence = $evidence
            $applied = Invoke-TpmCatalogPatch @applyInputs -Confirm:$false
            $applied.Status | Should -BeExactly 'Applied'
            (Get-FileHash -LiteralPath (Join-Path $game 'rom\shader.farc') -Algorithm SHA256).Hash | Should -BeExactly (Get-VcBytesHash $newShader)
            $undoInputs = $base.Clone(); $undoInputs.CatalogContent = $newer; $undoInputs.CatalogSha256 = Get-TpmPatchTextSha256 $newer
            $undone = Undo-TpmCatalogPatch @undoInputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false
            $undone.Status | Should -BeExactly 'Restored'
            (Get-FileHash -LiteralPath (Join-Path $game 'rom\shader.farc') -Algorithm SHA256).Hash | Should -BeExactly (Get-VcBytesHash $oldShader)
        }

        # The two fixes a person installs one after the other from the same dotted ZIP: movie first, then the shader (which must accept the movie-fixed program), and both undo.
        It 'applies the movie fix and then the AMD shader fix from the one dotted ZIP, and undoes both back to the original files' {
            $originalProgram = [Text.Encoding]::ASCII.GetBytes('elysion synthetic original program; never run')
            $movieProgram = [Text.Encoding]::ASCII.GetBytes('elysion synthetic movie-fixed program; never run')
            $oldShader = [Text.Encoding]::ASCII.GetBytes('synthetic NVIDIA shader')
            $amdShader = [Text.Encoding]::ASCII.GetBytes('synthetic AMD shader')
            $originalHash = Get-VcBytesHash $originalProgram
            $movieHash = Get-VcBytesHash $movieProgram
            $oldShaderHash = Get-VcBytesHash $oldShader
            $amdHash = Get-VcBytesHash $amdShader

            # The source folder holds ONLY the dotted ZIP, with both members the two recipes read.
            $zipPath = Join-Path $script:VcSource $script:VcDotted
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $zipStream = [IO.File]::Create($zipPath)
            try {
                $zip = New-Object IO.Compression.ZipArchive($zipStream, [IO.Compression.ZipArchiveMode]::Create)
                try {
                    foreach ($member in @(@{ Name = 'project_f-ringedge-release.moviefix.exe'; Bytes = $movieProgram }, @{ Name = 'rom/shader.farc.AMD'; Bytes = $amdShader })) {
                        $memberStream = $zip.CreateEntry($member.Name).Open()
                        try { $memberStream.Write($member.Bytes, 0, $member.Bytes.Length) } finally { $memberStream.Dispose() }
                    }
                } finally { $zip.Dispose() }
            } finally { $zipStream.Dispose() }
            @(Get-ChildItem -LiteralPath $script:VcSource -File).Count | Should -Be 1

            # The real recipes, re-pinned to the synthetic bytes the same way New-VcShaderRecipe does it.
            $movie = Copy-VcRecipe 'shining-force-cross-elysion-title-movie-self-executable'
            $movie.Id = 'fixture.elysion.movie'
            $movie.ProfileId = 'SyntheticElysion'
            $movie.Executable = 'game.exe'
            $movie.ExecutableSha256 = $originalHash
            $movie.SourceSize = $movieProgram.Length
            $movie.SourceSha1 = Get-VcBytesHash $movieProgram 'SHA1'
            $movie.SourceSha256 = $movieHash
            $movie.Operations[0].Target = 'game.exe'
            $movie.Operations[0].BeforeSha256 = $originalHash
            $movie.Operations[0].AfterSha256 = $movieHash
            $movie.Operations[0].PayloadSha256 = $movieHash
            $shader = New-VcShaderRecipe -ShaderBytes $amdShader -OldHash $oldShaderHash -ProgramHash $originalHash
            $shader.Id = 'fixture.elysion.amd'
            $shader | Add-Member -NotePropertyName AlsoAcceptsExecutableSha256 -NotePropertyValue @($movieHash)

            $root = Join-Path $TestDrive ('both-' + [guid]::NewGuid().ToString('N'))
            $game = Join-Path $root 'g'; $recovery = Join-Path $root 'r'; $protected = Join-Path $root 'x'
            foreach ($directory in @((Join-Path $game 'rom'),$recovery,$protected)) { [void][IO.Directory]::CreateDirectory($directory) }
            [IO.File]::WriteAllBytes((Join-Path $game 'game.exe'), $originalProgram)
            [IO.File]::WriteAllBytes((Join-Path $game 'rom\shader.farc'), $oldShader)
            $programPath = Join-Path $game 'game.exe'
            $shaderPath = Join-Path $game 'rom\shader.farc'

            $movieStage = New-TpmRequiredPatchPayloadStage -Entry $movie -SourceRoot $script:VcSource
            $shaderStage = New-TpmRequiredPatchPayloadStage -Entry $shader -SourceRoot $script:VcSource
            [IO.Path]::GetFileName([string]$movieStage.SourceArchive) | Should -BeExactly $script:VcDotted
            [IO.Path]::GetFileName([string]$shaderStage.SourceArchive) | Should -BeExactly $script:VcDotted

            $catalogContent = [pscustomobject]@{Schema=3; Entries=@($movie,$shader)} | ConvertTo-Json -Depth 20
            $evidence = [pscustomobject]@{ Adapters=@([pscustomobject]@{Name='AMD Radeon synthetic fixture'}); ActiveAdapterIndex=0; ActiveAdapterName='AMD Radeon synthetic fixture'; ActiveGpuConfidence='INFERRED'; MultiGpuAmbiguous=$false }
            $movieInputs = @{ CatalogContent=$catalogContent; CatalogSha256=(Get-TpmPatchTextSha256 $catalogContent); ProfileId='SyntheticElysion'; PatchId='fixture.elysion.movie'; GameRoot=$game; PayloadRoot=$movieStage.Root; RecoveryRoot=$recovery; ProtectedRoots=@($protected) }
            $shaderInputs = $movieInputs.Clone(); $shaderInputs.PatchId = 'fixture.elysion.amd'; $shaderInputs.PayloadRoot = $shaderStage.Root; $shaderInputs.HardwareEvidence = $evidence

            $appliedMovie = Invoke-TpmCatalogPatch @movieInputs -Confirm:$false
            $appliedMovie.Status | Should -BeExactly 'Applied'
            (Get-FileHash -LiteralPath $programPath -Algorithm SHA256).Hash | Should -BeExactly $movieHash
            $appliedShader = Invoke-TpmCatalogPatch @shaderInputs -Confirm:$false
            $appliedShader.Status | Should -BeExactly 'Applied'
            (Get-FileHash -LiteralPath $shaderPath -Algorithm SHA256).Hash | Should -BeExactly $amdHash
            (Get-FileHash -LiteralPath $programPath -Algorithm SHA256).Hash | Should -BeExactly $movieHash

            # Undo in the reverse order; undo is never given the graphics card evidence.
            $undoShaderInputs = $shaderInputs.Clone(); $undoShaderInputs.Remove('HardwareEvidence')
            (Undo-TpmCatalogPatch @undoShaderInputs -RecoveryDirectory $appliedShader.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
            (Get-FileHash -LiteralPath $shaderPath -Algorithm SHA256).Hash | Should -BeExactly $oldShaderHash
            (Get-FileHash -LiteralPath $programPath -Algorithm SHA256).Hash | Should -BeExactly $movieHash
            (Undo-TpmCatalogPatch @movieInputs -RecoveryDirectory $appliedMovie.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
            (Get-FileHash -LiteralPath $programPath -Algorithm SHA256).Hash | Should -BeExactly $originalHash
            (Get-FileHash -LiteralPath $shaderPath -Algorithm SHA256).Hash | Should -BeExactly $oldShaderHash
        }
    }
}
