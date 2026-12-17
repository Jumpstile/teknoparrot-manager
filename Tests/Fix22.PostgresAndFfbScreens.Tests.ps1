#Requires -Module Pester

# Things a player reads that must be true:
#   - the PostgreSQL backup-failure menu does not offer [I] Reinitialize while the safety copy is unverified (the rebuild refuses without it)
#   - the Force feedback ending does not say FFB Blaster is on for games that were just switched to the plugin
#   - the Force feedback ending says so when old plugin files were removed, not "no game needed a change"
#   - Library Health does not call FFB Blaster being off a problem (it needs a paid membership that cannot be checked)
# Only the function definitions are loaded. Synthetic folders in $TestDrive only.

BeforeAll {
    $script:Tree = (Split-Path -Parent $PSScriptRoot)
    $scriptPath = Join-Path $script:Tree 'TeknoParrot-Manager.ps1'
    $tokens = $null; $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errs)
    if ($errs.Count -gt 0) { throw 'parse failed' }
    $fa = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    $fx = Join-Path $TestDrive 'fn.ps1'
    ($fa | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $fx -Encoding utf8
    $pm = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($pm)
    Copy-Item -LiteralPath (Join-Path $script:Tree 'scripts\TpmProgress.psm1') -Destination $pm -Force
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $fx
    . (Join-Path $script:Tree 'Tests\TpmExtractedScriptState.ps1')
    . (Join-Path $script:Tree 'Tests\FfbPluginTestKit.ps1')
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the','of','a','an','and'), [System.StringComparer]::OrdinalIgnoreCase)
    $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
    $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
    $script:RawThrillsPathLimits = @{}
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false

    # One registered game that the plugin supports, with FFB Blaster on or off in its profile.
    function New-F22FfbLibrary {
        param([Parameter(Mandatory)][string]$Name)
        $root = Join-Path $TestDrive $Name
        $up = Join-Path $root 'UserProfiles'; $tp = Join-Path $root 'TeknoParrot'
        $gd = Join-Path $root 'OverlapGame'; $cache = Join-Path $root 'FFBPlugin'
        New-Item -ItemType Directory -Path $up, (Join-Path $tp 'GameProfiles'), $gd, $cache -Force | Out-Null
        $exe = Join-Path $gd 'overlap.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes('MZ-overlap'))
        $xml = "<GameProfile><EmulationProfile>Daytona3</EmulationProfile><GamePath>$exe</GamePath><ConfigValues><FieldInformation><CategoryName>FFB Blaster</CategoryName><FieldName>Enable</FieldName><FieldType>Bool</FieldType><FieldValue>1</FieldValue></FieldInformation></ConfigValues></GameProfile>"
        $enc = New-Object System.Text.UTF8Encoding $false
        [IO.File]::WriteAllText((Join-Path $up 'Overlap.xml'), $xml, $enc)
        [IO.File]::WriteAllText((Join-Path $tp 'GameProfiles\Canonical.xml'), $xml, $enc)
        return [pscustomobject]@{ Up = $up; Tp = $tp; Cache = $cache; GameDir = $gd; Xml = $xml; Profile = (Join-Path $up 'Overlap.xml') }
    }

    # The release is fake and nothing is downloaded. The overlap question gets $script:F22OverlapAnswer; "Go ahead?" gets Y.
    function Install-F22PluginMocks {
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Get-FFBPluginLatestRelease { New-FfbTestRelease }
        Mock Get-FFBPluginGameMap { [ordered]@{ OverlapGame = 'd3d9.dll' } }
        Mock Invoke-FFBPluginDownload { param([string]$destDir, [object]$Release) New-FFBDownloadFixtureResult -destDir $destDir -Release $Release }
        Mock Get-ExeArchitecture { 'x64' }
        Mock Read-TpmYesNo { if ($Prompt -match 'Go ahead') { 'Y' } else { $script:F22OverlapAnswer } }
    }
}

Describe 'PostgreSQL backup-failure menu while the safety copy is unverified' {
    It 'does not offer the rebuild, which would only refuse (password failure <Auth>, rejected <Rejected>)' -TestCases @(
        @{ Auth = $true; Rejected = $true }
        @{ Auth = $true; Rejected = $false }
        @{ Auth = $false; Rejected = $false }
    ) {
        param($Auth, $Rejected)
        # Mutation: show [I] again while the safety copy is unverified -> the player types YES and is told "nothing was rebuilt", on every try.
        $menu = Get-TpmPostgresBackupFailureChoices -AuthFailure $Auth -PasswordRejected $Rejected -EvidenceUnavailable $true
        $menu.Choices | Should -Not -Contain 'I'
        ($menu.Lines -join "`n") | Should -Not -Match 'Reinitialize'
        $menu.Choices | Should -Contain 'B'
        $menu.Notice | Should -Match 'rebuild'
        (Get-TpmPostgresBackupFailureChoices -AuthFailure $Auth -PasswordRejected $Rejected -EvidenceUnavailable $false).Choices | Should -Contain 'I'
    }
}

Describe 'Force feedback ending after the plugin took a game over from FFB Blaster' {
    It 'does not say FFB Blaster is on for a game that was just switched to the plugin' {
        # Mutation: count the games from the native step only -> the ending says "FFB Blaster is on for 1 game." although the plugin step switched it off.
        $lib = New-F22FfbLibrary -Name 'b9'
        Install-F22PluginMocks
        $script:F22OverlapAnswer = 'N'
        $plugin = Invoke-FFBPluginSetup -UserProfilesDir $lib.Up -CacheDir $lib.Cache -TpRoot $lib.Tp -NativeEnabledCodes @('Overlap')
        $plugin.Deployed | Should -Be 1
        (Read-Xml $lib.Profile).SelectSingleNode('/GameProfile/ConfigValues/FieldInformation/FieldValue').InnerText | Should -Be '0'

        $native = [pscustomobject]@{ Outcome = 'SUCCEEDED'; Mutation = [pscustomobject]@{ CompletedItems = @('Overlap') }; Backup = [pscustomobject]@{ RootPath = 'C:\Safety\copy' } }
        $view = Get-TpmFfbSetupEndingView -NativeResult $native -Plugin $plugin -PluginChosen $true

        ($view.Done -join ' ') | Should -Not -Match 'FFB Blaster is on'
        $view.Done | Should -Contain 'FFB Blaster was switched off for 1 game. You chose the free plugin instead.'
        $view.Done | Should -Contain 'The free FFB plugin was added for 1 game.'
        (@($view.DetailBlocks | ForEach-Object { $_.Heading }) -join ' ') | Should -Not -Match 'FFB Blaster was turned on'
    }

    It 'counts and lists only the games that stay on FFB Blaster' {
        $native = [pscustomobject]@{ Outcome = 'SUCCEEDED'; Mutation = [pscustomobject]@{ CompletedItems = @('GameA', 'GameB', 'GameC') }; Backup = $null }
        $plugin = [pscustomobject]@{ Deployed = 2; NoOp = $false; NativeSwitched = @('GameA', 'GameB') }
        $view = Get-TpmFfbSetupEndingView -NativeResult $native -Plugin $plugin -PluginChosen $true
        $view.Done | Should -Contain 'FFB Blaster is on for 1 game.'
        $detail = (@($view.DetailBlocks | ForEach-Object { $_.Heading; $_.Lines }) -join ' ')
        $detail | Should -Match 'GameC'
        $detail | Should -Not -Match 'GameA|GameB'
    }
}

Describe 'Force feedback ending after old plugin files were removed' {
    It 'says the old files were removed, not that no game needed a change' {
        # Mutation: leave out the removal count -> the ending says "The free FFB plugin: no game needed a change." after the files were deleted.
        $lib = New-F22FfbLibrary -Name 'b10'
        Install-F22PluginMocks
        $script:F22OverlapAnswer = 'N'
        $first = Invoke-FFBPluginSetup -UserProfilesDir $lib.Up -CacheDir $lib.Cache -TpRoot $lib.Tp -NativeEnabledCodes @('Overlap')
        $first.Deployed | Should -Be 1
        $hook = Join-Path $lib.GameDir 'd3d9.dll'
        Test-Path -LiteralPath $hook | Should -BeTrue

        # FFB Blaster is on again and this time the player keeps it, so the plugin files TeknoParrot Manager added earlier are removed.
        [IO.File]::WriteAllText($lib.Profile, $lib.Xml, (New-Object System.Text.UTF8Encoding $false))
        $script:F22OverlapAnswer = 'Y'
        $second = Invoke-FFBPluginSetup -UserProfilesDir $lib.Up -CacheDir $lib.Cache -TpRoot $lib.Tp -NativeEnabledCodes @('Overlap')
        $second.Succeeded | Should -BeTrue
        $second.Deployed | Should -Be 0
        Test-Path -LiteralPath $hook | Should -BeFalse

        $native = [pscustomobject]@{ Outcome = 'NO_OP'; Mutation = $null }
        $view = Get-TpmFfbSetupEndingView -NativeResult $native -Plugin $second -PluginChosen $true
        $view.Done | Should -Contain 'The old free FFB plugin files were removed from 1 game. FFB Blaster stays on.'
        $view.Done | Should -Not -Contain 'The free FFB plugin: no game needed a change.'
    }

    It 'still says no game needed a change when nothing was removed' {
        $plugin = [pscustomobject]@{ Deployed = 0; NoOp = $true; SkippedCollision = 0; NativeCleaned = 0; NativeSwitched = @() }
        $view = Get-TpmFfbSetupEndingView -NativeResult $null -Plugin $plugin -PluginChosen $true
        $view.Done | Should -Contain 'The free FFB plugin: no game needed a change.'
    }

    It 'shows both lines when the plugin went into one game and old files were removed from another' {
        # Mutation: restore the exclusive elseif chain -> the removal line disappears whenever the plugin was added.
        $plugin = [pscustomobject]@{ Deployed = 1; NoOp = $false; SkippedCollision = 0; NativeCleaned = 1; NativeSwitched = @() }
        $view = Get-TpmFfbSetupEndingView -NativeResult $null -Plugin $plugin -PluginChosen $true
        $view.Done | Should -Contain 'The free FFB plugin was added for 1 game.'
        $view.Done | Should -Contain 'The old free FFB plugin files were removed from 1 game. FFB Blaster stays on.'
    }
}

Describe 'Library Health when FFB Blaster is off' {
    It 'is a note and not a warning, because FFB Blaster needs a paid membership that cannot be checked' {
        # Mutation: show "Needs attention" for it again -> every check says "Some things need attention." and a player with no membership can never clear it.
        $result = [pscustomobject]@{
            DiscoveryComplete = $true; Registered = 2; Valid = @('A', 'B'); Broken = @(); Empty = @()
            GpuFixNeeded = @(); FfbBlasterNeeded = @('A', 'B'); DgVoodoo2Needed = @(); DetectedGpuVendor = 'Intel'
            PostgresInventoryStatus = 'Complete'; PostgresNeeded = @(); PostgresConfigured = 0
        }
        $rows = @(Get-TpmLibraryHealthRows -Result $result)
        $row = @($rows | Where-Object Area -eq 'Force feedback')
        $row.Count | Should -Be 1
        $row[0].Text | Should -BeExactly 'Note - FFB Blaster is off for 2 games. Paid members: use menu 9'
        $summary = @(Get-TpmLibraryHealthSummaryLines -Result $result -Rows $rows | ForEach-Object { [string]$_.Text })
        $summary | Should -Not -Contain 'Some things need attention.'
        $summary | Should -Contain 'Everything looks fine.'
    }
}
