#Requires -Module Pester

# Issue 510: games the player chose to leave out (Ignore list, Skip) stay out of every later step, also in a new session and after a
# Library health repair. A game with a drive or file problem is still reported by the step itself (nothing is hidden that the player did not choose).
# Real folders under $TestDrive; a drive letter that does not exist on this PC stands for the old drive.
# What this CANNOT prove: a run against a real library or a real console.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX510 bootstrap could not parse the production script.' }
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'fix510-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    function Write-Log { param([string]$msg) }

    $script:f510Old = @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'P', 'O', 'N', 'M' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) }) | Select-Object -First 1
    if (-not $script:f510Old) { throw 'FIX510 needs one unused drive letter.' }

    # One registered game: its profile points at $GamePath ('' = a game file made under the games folder for it).
    function New-F510Game {
        param([string]$Code, [string]$GamePath, [string]$Extra = '')
        [System.IO.File]::WriteAllText((Join-Path $script:f510Profiles ($Code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath>{1}</GameProfile>' -f [System.Security.SecurityElement]::Escape($GamePath), $Extra))
    }
    function New-F510GameFile {
        param([string]$Relative)
        $path = Join-Path $script:f510Games $Relative
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
        [System.IO.File]::WriteAllText($path, 'game')
        return $path
    }
    function Get-F510Files { return @(Get-ChildItem -LiteralPath $script:f510Profiles -Filter '*.xml' -File) }
}

Describe 'Games the player chose to leave out stay out of later steps (issue 510)' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-Host {}
        Mock Write-TpmCompactExtractionProgress {}
        $script:f510Root = Join-Path $TestDrive ('g-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:f510Profiles = Join-Path $script:f510Root 'UserProfiles'
        $script:f510Games = Join-Path $script:f510Root 'Games'
        $state = Join-Path $script:f510Root 'State'
        foreach ($folder in @($script:f510Profiles, $script:f510Games, $state)) { [void][System.IO.Directory]::CreateDirectory($folder) }
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $state }
        $script:TpmValidatedGameList = $null
        $script:TpmSessionSkippedGames = $null
        $script:TpmLeftOutNoticeShown = $null
        $script:tpRoot = ''
        New-F510Game -Code 'Ready' -GamePath (New-F510GameFile 'Ready\game.exe')
        New-F510Game -Code 'Hidden' -GamePath (New-F510GameFile 'Hidden\game.exe')
        New-F510Game -Code 'Lost' -GamePath ($script:f510Old + ':\Games\Lost\game.exe')
    }
    AfterEach { $script:TpmOwnedLayout = $null; $script:TpmValidatedGameList = $null; $script:TpmSessionSkippedGames = $null; $script:TpmLeftOutNoticeShown = $null }

    It 'in a new session (no checked list) the GPU fix does not select an ignored game and leaves its profile untouched' {
        Set-TpmIgnoredGames -Codes @('Hidden')
        $field = '<ConfigValues><FieldInformation><FieldName>UseNvidiaFix</FieldName><FieldValue>1</FieldValue></FieldInformation></ConfigValues>'
        foreach ($code in @('Ready', 'Hidden')) {
            $path = Join-Path $script:f510Profiles ($code + '.xml')
            [System.IO.File]::WriteAllText($path, ([System.IO.File]::ReadAllText($path) -replace '</GameProfile>', ($field + '</GameProfile>')))
        }
        $hiddenBefore = [System.IO.File]::ReadAllBytes((Join-Path $script:f510Profiles 'Hidden.xml'))
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'NVIDIA'; Name = 'Test GPU' } }
        Mock Get-GpuFixFieldNames { [pscustomobject]@{ GameProfilesFound = $true; BoolFields = @('UseNvidiaFix'); DropdownFields = @() } }
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Required = $true; Attempted = $true; Created = $true; Succeeded = $true; Verified = $true; Path = 'backup-evidence'; Manifest = @(); FailureStage = $null; Reason = $null; ResiduePaths = @() } }

        $result = Invoke-GpuFixSetupLegacy -UserProfilesDir $script:f510Profiles -TpRoot $script:f510Root

        $result.Updated | Should -Be 1
        @($result.ChangedItems) | Should -Be @('Ready')
        [System.IO.File]::ReadAllBytes((Join-Path $script:f510Profiles 'Hidden.xml')) | Should -Be $hiddenBefore
        # A game that is neither ignored nor skipped is still seen without a list, and a game on a drive that is not connected is still reported by the step.
        @(Select-TpmEligibleProfileFiles -Files (Get-F510Files) | ForEach-Object BaseName) | Should -Be @('Lost', 'Ready')
    }

    It 'a game skipped in setup stays left out after a Library health repair that rebuilds the list' {
        $new = New-F510GameFile 'Moved\Lost\game.exe'
        [System.IO.File]::WriteAllText((Join-Path $script:f510Profiles 'Skipped.xml'), ('<GameProfile><GamePath>{0}</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $new))
        [System.IO.File]::WriteAllText((Join-Path $script:f510Profiles 'Lost.xml'), ('<GameProfile><GamePath>{0}:\Games\Lost\game.exe</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $script:f510Old))
        Mock Read-TpmChoice { 'S' }
        Mock Read-HostSafe { 'A' }
        $report = [pscustomobject]@{ Code = 'Skipped'; Status = 'not-found'; Reason = 'test'; PreviousPath = 'Z:\old\game.exe' }
        $options = Invoke-TpmUnresolvedGameOptions -Reports @($report) -UserProfilesDir $script:f510Profiles -GamesInstallFolder $script:f510Games -Interactive
        @($options.Skipped) | Should -Be @('Skipped')
        $null = Set-TpmValidatedGameList -UserProfilesDir $script:f510Profiles -SkipCodes @($options.Skipped)

        $plan = Repair-GamePaths -userProfilesDir $script:f510Profiles -installFolder $script:f510Games -profileIndex @{ 'game.exe' = @('Lost') } -DryRun:$false

        $plan.Fixed | Should -Be 1
        $script:TpmValidatedGameList | Should -Not -BeNullOrEmpty
        $script:TpmValidatedGameList.Excluded['Skipped'].Reason | Should -BeExactly 'skipped'
        @(Select-TpmEligibleProfileFiles -Files (Get-F510Files) | ForEach-Object BaseName) | Should -Not -Contain 'Skipped'
    }

    It 'a game skipped earlier and then fixed by a Library health repair is no longer left out, with or without a checked list' -ForEach @(
        @{ WithList = $true }
        @{ WithList = $false }
    ) {
        [System.IO.File]::WriteAllText((Join-Path $script:f510Profiles 'Lost.xml'), ('<GameProfile><GamePath>{0}:\Games\Lost\game.exe</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $script:f510Old))
        [void](New-F510GameFile 'Moved\Lost\game.exe')
        Set-TpmSessionSkippedGames -Codes @('Lost')
        if ($WithList) { $null = Set-TpmValidatedGameList -UserProfilesDir $script:f510Profiles; $script:TpmValidatedGameList.Excluded['Lost'].Reason | Should -BeExactly 'skipped' }
        @(Select-TpmEligibleProfileFiles -Files (Get-F510Files) | ForEach-Object BaseName) | Should -Not -Contain 'Lost' -Because 'it is skipped until it is fixed'

        $null = Repair-GamePaths -userProfilesDir $script:f510Profiles -installFolder $script:f510Games -profileIndex @{ 'game.exe' = @('Lost') } -DryRun:$false

        @(Select-TpmEligibleProfileFiles -Files (Get-F510Files) | ForEach-Object BaseName) | Should -Contain 'Lost'
        @(Get-TpmSessionSkippedGames) | Should -Not -Contain 'Lost'
    }

    It 'a Library health repair rebuilds the list: the repaired game becomes eligible and an ignored game stays out' {
        Set-TpmIgnoredGames -Codes @('Hidden')
        [void][System.IO.File]::WriteAllText((Join-Path $script:f510Profiles 'Lost.xml'), ('<GameProfile><GamePath>{0}:\Games\Lost\game.exe</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $script:f510Old))
        [void](New-F510GameFile 'Moved\Lost\game.exe')
        $before = Set-TpmValidatedGameList -UserProfilesDir $script:f510Profiles
        $before.Excluded['Lost'].Reason | Should -BeExactly 'drive'

        $null = Repair-GamePaths -userProfilesDir $script:f510Profiles -installFolder $script:f510Games -profileIndex @{ 'game.exe' = @('Lost') } -DryRun:$false

        $after = $script:TpmValidatedGameList
        @($after.Eligible) | Should -Contain 'Lost'
        $after.Excluded.ContainsKey('Lost') | Should -BeFalse
        $after.Excluded['Hidden'].Reason | Should -BeExactly 'ignored'
    }

    It 'a repair in a session that has no list does not build one (the steps keep reporting drive problems themselves)' {
        [void][System.IO.File]::WriteAllText((Join-Path $script:f510Profiles 'Lost.xml'), ('<GameProfile><GamePath>{0}:\Games\Lost\game.exe</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $script:f510Old))
        [void](New-F510GameFile 'Moved\Lost\game.exe')

        $null = Repair-GamePaths -userProfilesDir $script:f510Profiles -installFolder $script:f510Games -profileIndex @{ 'game.exe' = @('Lost') } -DryRun:$false

        $script:TpmValidatedGameList | Should -BeNullOrEmpty
    }

    It 'says "left out because you chose that" once across two steps' {
        Set-TpmIgnoredGames -Codes @('Hidden')
        $script:f510Said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:f510Said.Add([string]$Text) }

        [void](Select-TpmEligibleProfileFiles -Files (Get-F510Files))
        [void](Select-TpmEligibleProfileFiles -Files (Get-F510Files))

        @($script:f510Said | Where-Object { $_ -like '*left out because you chose that*' }).Count | Should -Be 1
        $script:f510Said[0] | Should -BeExactly '1 game left out because you chose that (Ignore list or skipped this time). Library health check (14) shows them.'
    }

    It 'says nothing when no game was left out by choice' {
        $script:f510Said = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:f510Said.Add([string]$Text) }

        @(Select-TpmEligibleProfileFiles -Files (Get-F510Files)).Count | Should -Be 3
        $script:f510Said.Count | Should -Be 0
    }

    It 'the compatibility check gives no warning for an ignored game whose game file is found' {
        $long = New-F510GameFile ('A very long folder name used to pass the path length limit of this game' + '\game.exe')
        New-F510Game -Code 'FNF' -GamePath $long
        $script:RawThrillsPathLimits = @{ 'FNF' = @{ Suggested = 'FNF' } }
        Mock Read-TpmSavedGuideRows { @([pscustomobject]@{ profile_name = 'FNF'; notes = '~64-character limit (old engine, strictest):'; variants = @() }) }
        $script:FileVersionPins = @{}
        $script:GpuIncompatibleGames = @{}
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = ''; Name = '' } }
        Mock Get-TpmGameRulesGpuCodes { @() }
        $long.Length | Should -BeGreaterThan 64

        @((Get-CompatibilityWarnings -UserProfilesDir $script:f510Profiles -TeknoParrotRoot $script:f510Root).PathTooLong).Count | Should -Be 1
        Set-TpmIgnoredGames -Codes @('FNF')
        @((Get-CompatibilityWarnings -UserProfilesDir $script:f510Profiles -TeknoParrotRoot $script:f510Root).PathTooLong).Count | Should -Be 0
    }
}
