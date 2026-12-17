#Requires -Module Pester

# SWEEPFIX A / N1: the main-menu "Restore backup" route saves a checked restore point of the current game settings (and the
# TeknoParrot Manager settings file) before it replaces anything, so the player can go back to the settings they had a minute ago.
# Before, a good restore deleted its only copy (a %TEMP% rollback copy) and nothing was left to go back to.
# The step is opt-in (-SaveRestorePointFirst): Reset and Restore makes its own restore point and the controller undo only reverses its
# own change, so neither may make a second one.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs. Everything lives
# under TestDrive with synthetic files; TeknoParrot is never started or stopped (Wait-TpmForProcessClose is mocked). TEMP and TMP point
# into TestDrive while a test runs, so the %TEMP% rollback copy can be seen.
# Each It names the product change that makes it fail.

BeforeAll {
    $script:SfaN1ProductionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $source = [System.IO.File]::ReadAllText($script:SfaN1ProductionPath)
    $tokens = $null
    $parseErrors = $null
    $script:SfaN1Ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFixA N1 tests could not parse the production script.' }
    $functionText = @($script:SfaN1Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-sfa-n1-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    function Set-SfaN1File {
        param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Text)
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
    }
    function Get-SfaN1Sha {
        param([Parameter(Mandatory)][string]$Path)
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToUpperInvariant()
    }
    # A UserProfiles folder whose live CURRENT.xml differs from the one in a finished, checked backup; a settings file; a private temp folder.
    function New-SfaN1Fixture {
        $root = Join-Path $TestDrive ('sfa-n1-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $profiles = Join-Path $root 'UserProfiles'
        $privateTemp = Join-Path $root 'Temp'
        foreach ($dir in @($profiles, $privateTemp)) { [void][System.IO.Directory]::CreateDirectory($dir) }
        $config = Join-Path $root 'TeknoParrot-Manager.config.json'
        Set-SfaN1File -Path $config -Text '{"Marker":"settings-live"}'
        Set-SfaN1File -Path (Join-Path $profiles 'CURRENT.xml') -Text '<GameProfile><GameNameInternal>Backed up</GameNameInternal></GameProfile>'
        $backup = New-TpmVerifiedUserProfilesBackup -UserProfilesDir $profiles -Label 'Startup'
        if (-not [bool]$backup.Verified) { throw 'The fixture backup could not be made.' }
        $backupHash = Get-SfaN1Sha -Path (Join-Path ([string]$backup.Path) 'CURRENT.xml')
        Set-SfaN1File -Path (Join-Path $profiles 'CURRENT.xml') -Text '<GameProfile><GameNameInternal>Live settings from a minute ago</GameNameInternal></GameProfile>'
        return [pscustomobject]@{
            Root = $root; Profiles = $profiles; Config = $config; Points = (Join-Path $root 'RestorePoints'); PrivateTemp = $privateTemp
            BackupPath = [string]$backup.Path; BackupHash = $backupHash
            LiveFile = (Join-Path $profiles 'CURRENT.xml'); LiveHashBefore = (Get-SfaN1Sha -Path (Join-Path $profiles 'CURRENT.xml'))
        }
    }
    # The new lines are wrapped to the console width, so a sentence can sit on two screen lines: compare with one space between words.
    function Get-SfaN1Screen { return ((@($script:SfaN1Screen) -join ' ') -replace '\s+', ' ') }
}

Describe 'SweepFixA N1: Restore backup saves a restore point first' {
    BeforeEach {
        $script:SfaN1Screen = New-Object System.Collections.Generic.List[string]
        $script:SfaN1Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:SfaN1Log.Add([string]$msg) }
        Mock Write-Host { [void]$script:SfaN1Screen.Add(([string]($Object -join ' '))) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Wait-TpmForProcessClose { return $true }
        # The main-menu route lists the saved copies and asks for a number, then for the word YES.
        Mock Read-TpmNumberedListChoice { return 0 }
        Mock Read-HostSafe { return 'YES' }
        $script:SfaN1SavedTemp = $env:TEMP
        $script:SfaN1SavedTmp = $env:TMP
    }
    AfterEach {
        $env:TEMP = $script:SfaN1SavedTemp
        $env:TMP = $script:SfaN1SavedTmp
    }

    It 'saves a checked restore point of the settings from before the restore, then restores' {
        # Mutation: ignore -SaveRestorePointFirst in Invoke-RestoreBackupLegacy -> no restore point folder exists after the restore.
        $fx = New-SfaN1Fixture
        $env:TEMP = $fx.PrivateTemp; $env:TMP = $fx.PrivateTemp
        $configHash = Get-SfaN1Sha -Path $fx.Config

        $result = Invoke-RestoreBackup -userProfilesDir $fx.Profiles -SaveRestorePointFirst -ConfigPath $fx.Config -RestorePointsRoot $fx.Points

        $result.Outcome | Should -BeExactly 'SUCCEEDED'
        Get-SfaN1Sha -Path $fx.LiveFile | Should -BeExactly $fx.BackupHash
        $folders = @(Get-ChildItem -LiteralPath $fx.Points -Directory -Force | Where-Object { $_.Name -like 'RP_*' })
        $folders.Count | Should -Be 1
        $point = Read-TpmRestorePoint -Path $folders[0].FullName
        $point.Readable | Should -BeTrue
        $point.Kind | Should -BeExactly 'BeforeReset'
        # The point holds the settings the player had BEFORE the restore, and the settings file, and it still passes its own check afterwards.
        $entry = @($point.Record.Entries | Where-Object { $_.RelativePath -eq 'CURRENT.xml' })[0]
        $entry.Sha256 | Should -BeExactly $fx.LiveHashBefore
        $point.Record.Config.Sha256 | Should -BeExactly $configHash
        $check = Test-TpmRestorePoint -RestorePoint $point -UserProfilesDir $fx.Profiles
        $check.Valid | Should -BeTrue
        Get-SfaN1Sha -Path (Join-Path $check.BackupPath 'CURRENT.xml') | Should -BeExactly $fx.LiveHashBefore
        Get-SfaN1Screen | Should -Match 'A restore point of your settings from before this restore was saved\. Open Reset and Restore to go back to it\.'
        # The temporary rollback copy is still made and then removed after a good restore.
        @(Get-ChildItem -LiteralPath $fx.PrivateTemp -Force -Filter 'tpm-restore-rollback-*').Count | Should -Be 0
    }

    It 'changes nothing when the restore point cannot be saved, and keeps the raw reason off the screen' {
        # Mutation: carry on after a failed restore point -> the live file is replaced; print the reason on the screen -> the path shows.
        $fx = New-SfaN1Fixture
        $env:TEMP = $fx.PrivateTemp; $env:TMP = $fx.PrivateTemp
        Mock New-TpmRestorePoint { [pscustomobject]@{ Succeeded = $false; Verified = $false; Reason = "Access to the path 'C:\Private\Settings\RP_x' is denied." } }

        $result = Invoke-RestoreBackup -userProfilesDir $fx.Profiles -SaveRestorePointFirst -ConfigPath $fx.Config -RestorePointsRoot $fx.Points

        $result.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
        $result.ReasonCode | Should -BeExactly 'SAFETY_RESTORE_POINT_FAILED'
        Get-SfaN1Sha -Path $fx.LiveFile | Should -BeExactly $fx.LiveHashBefore
        @(Get-ChildItem -LiteralPath $fx.PrivateTemp -Force -Filter 'tpm-restore-rollback-*').Count | Should -Be 0
        Get-SfaN1Screen | Should -Match 'Nothing was changed\. TeknoParrot Manager could not first save a verified copy of your current settings\. The log says why\.'
        Get-SfaN1Screen | Should -Not -Match 'C:\\Private'
        $result.Summary | Should -Not -Match 'C:\\Private'
        (@($script:SfaN1Log) -join "`n") | Should -Match 'C:\\Private\\Settings\\RP_x'
    }

    It 'changes nothing when a real restore point cannot be written' {
        # Mutation: treat a failed New-TpmRestorePoint as a success -> the restore runs without a point.
        $fx = New-SfaN1Fixture
        $env:TEMP = $fx.PrivateTemp; $env:TMP = $fx.PrivateTemp
        # A file sits where the restore point folder must be created.
        Set-SfaN1File -Path $fx.Points -Text 'not a folder'

        $result = Invoke-RestoreBackup -userProfilesDir $fx.Profiles -SaveRestorePointFirst -ConfigPath $fx.Config -RestorePointsRoot $fx.Points

        $result.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
        $result.ReasonCode | Should -BeExactly 'SAFETY_RESTORE_POINT_FAILED'
        Get-SfaN1Sha -Path $fx.LiveFile | Should -BeExactly $fx.LiveHashBefore
        @(Get-ChildItem -LiteralPath $fx.PrivateTemp -Force -Filter 'tpm-restore-rollback-*').Count | Should -Be 0
    }

    It 'makes no restore point for the Reset and Restore route or the controller undo (no switch)' {
        # Mutation: make the restore point the default -> New-TpmRestorePoint is invoked and a second point is saved on those routes.
        $fx = New-SfaN1Fixture
        $env:TEMP = $fx.PrivateTemp; $env:TMP = $fx.PrivateTemp
        Mock New-TpmRestorePoint { throw 'must not be called' }

        $result = Invoke-RestoreBackup -userProfilesDir $fx.Profiles -SelectedBackupPath $fx.BackupPath -AlreadyConfirmed

        $result.Outcome | Should -BeExactly 'SUCCEEDED'
        Get-SfaN1Sha -Path $fx.LiveFile | Should -BeExactly $fx.BackupHash
        Should -Invoke New-TpmRestorePoint -Times 0 -Exactly
        (Test-Path -LiteralPath $fx.Points) | Should -BeFalse
        Get-SfaN1Screen | Should -Not -Match 'restore point'
    }

    It 'only the main-menu Restore backup call asks for the restore point' {
        # Mutation: pass -SaveRestorePointFirst from the Reset and Restore call or the controller undo call, or drop it from the main menu.
        $calls = @($script:SfaN1Ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-RestoreBackup'
                }, $true))
        $calls.Count | Should -BeGreaterThan 2
        $withSwitch = @($calls | Where-Object { $_.Extent.Text -match '-SaveRestorePointFirst' })
        $withSwitch.Count | Should -Be 1
        $withSwitch[0].Extent.Text | Should -Match '-ConfigPath'
        $withSwitch[0].Extent.Text | Should -Not -Match '-AlreadyConfirmed'
        $outer = $withSwitch[0].Parent
        while ($null -ne $outer -and -not ($outer -is [System.Management.Automation.Language.CommandAst] -and $outer.GetCommandName() -eq 'Invoke-TpmProgressGroup')) { $outer = $outer.Parent }
        $null -ne $outer | Should -BeTrue
        $outer.Extent.Text | Should -Match "-Title 'Restore backup'"
    }

    It 'a restore that stops after it changed files points to the restore point' {
        # Mutation: drop the restore point line from the ACTION_REQUIRED branches -> the screen only names the temporary folder.
        $fx = New-SfaN1Fixture
        $env:TEMP = $fx.PrivateTemp; $env:TMP = $fx.PrivateTemp
        Mock Test-TpmUserProfilesMatchInventory { return $true }
        Mock Test-TpmUserProfilesMatchInventory { return $false } -ParameterFilter { $ProgressLabel -eq 'UserProfiles restore verification' }

        $result = Invoke-RestoreBackup -userProfilesDir $fx.Profiles -SaveRestorePointFirst -ConfigPath $fx.Config -RestorePointsRoot $fx.Points

        $result.Outcome | Should -BeExactly 'ACTION_REQUIRED'
        Get-SfaN1Screen | Should -Match 'Your game settings from before the restore are also saved in a restore point\. Open Reset and Restore to put them back\.'
        # The temporary rollback copy is kept as before.
        @(Get-ChildItem -LiteralPath $fx.PrivateTemp -Force -Filter 'tpm-restore-rollback-*').Count | Should -Be 1
        @(Get-ChildItem -LiteralPath $fx.Points -Directory -Force | Where-Object { $_.Name -like 'RP_*' }).Count | Should -Be 1
    }
}
