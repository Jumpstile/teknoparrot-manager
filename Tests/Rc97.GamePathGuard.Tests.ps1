#Requires -Module Pester
# RC9.7 batch B3, #640: a profile must never be pointed at a file inside the folder of a game the Eggman list names as ANOTHER game
# (a Dragon Ball Zenkai profile on the Tekken 6 folder, because both use a file called EBOOT.BIN), and Library Health must warn about
# a profile that already is, without changing it or guessing the right file.
# What a player sees or loses: a wrong game starting under the right name, and a good registration being refused for no reason.
# Every test uses disposable folders under $TestDrive. Nothing here touches a real game folder, TeknoParrot install or UserProfiles.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Rc97 game path guard bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'tpm-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:PostgresRecoveryStatus = $null
    $script:logPath = Join-Path $TestDrive 'test.log'
    $script:logWarnShown = $false
    $script:FuzzyAutoThreshold = 0.72
    $script:Rc640OldDrive = @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'P', 'O', 'N', 'M' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) }) | Select-Object -First 1
    if (-not $script:Rc640OldDrive) { throw 'This test needs one unused drive letter.' }
    $script:FuzzyTieMargin = 0.1
    $script:RawThrillsPathLimits = @{}
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $script:Rc640T6Name = 'Tekken 6 (2007)[Namco System 357][TP]'
    $script:Rc640SdName = 'Super Dragon Ball Z (2005)[Namco System 256][TP]'
    $script:Rc640ZkName = 'Dragon Ball Zenkai Battle Royale (3.26.01)(2017-12-25)[Namco System 357][TP]'
    $script:Rc640Eboot = '\dev_hdd0\game\SCEEXE000\USRDIR\EBOOT.BIN'

    function Write-Rc640Text {
        param([string]$Path, [string]$Text)
        $parent = [System.IO.Path]::GetDirectoryName($Path)
        if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
    }
    function Get-Rc640Lines { return @($script:Rc640Log | Where-Object { $_ -like 'GamePath set:*' }) }

    # A games folder the way the tester's looks: Tekken 6 and Super Dragon Ball Z are two different games the list knows, "My Own Games" is a
    # folder the list has never heard of, and Dragon Ball Zenkai is on the list but not on disk. dbzenkai already has a profile saved.
    function New-Rc640Library {
        $root = Join-Path $TestDrive ('rc640-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $lib = [ordered]@{ Root = $root; Tp = (Join-Path $root 'TeknoParrot'); Games = (Join-Path $root 'Games') }
        $lib.Users = Join-Path $lib.Tp 'UserProfiles'
        $lib.Templates = Join-Path $lib.Tp 'GameProfiles'
        $lib.T6Exe = Join-Path (Join-Path $lib.Games $script:Rc640T6Name) $script:Rc640Eboot.TrimStart('\')
        $lib.SdExe = Join-Path (Join-Path $lib.Games $script:Rc640SdName) 'SDBZ.exe'
        $lib.CustomExe = Join-Path $lib.Games 'My Own Games\Zenkai\EBOOT.BIN'
        $lib.ZkExe = Join-Path (Join-Path $lib.Games $script:Rc640ZkName) $script:Rc640Eboot.TrimStart('\')
        foreach ($file in @($lib.T6Exe, $lib.SdExe, $lib.CustomExe)) { Write-Rc640Text $file 'game' }
        foreach ($code in @('dbzenkai', 'Tekken6', 'Tekken6Second')) {
            Write-Rc640Text (Join-Path $lib.Templates ($code + '.xml')) '<GameProfile><GamePath></GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>'
        }
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $script:Rc640OldDrive + ':\Old\EBOOT.BIN</GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>')
        $dat = @{}
        $dat[(Get-NormalizedGameKey $script:Rc640T6Name)] = [pscustomobject]@{ ProfileCode = 'Tekken6'; ProfileCode2 = 'Tekken6Second'; OriginalName = $script:Rc640T6Name; Executable = 'dev_hdd0\game\SCEEXE000\USRDIR\EBOOT.BIN' }
        $dat[(Get-NormalizedGameKey $script:Rc640SdName)] = [pscustomobject]@{ ProfileCode = 'sdbz'; OriginalName = $script:Rc640SdName; Executable = 'SDBZ.exe' }
        $dat[(Get-NormalizedGameKey $script:Rc640ZkName)] = [pscustomobject]@{ ProfileCode = 'dbzenkai'; OriginalName = $script:Rc640ZkName; Executable = 'dev_hdd0\game\SCEEXE000\USRDIR\EBOOT.BIN' }
        $lib.Dat = $dat
        return [pscustomobject]$lib
    }
    # The profile index Register-GamesLegacy reads: game file name -> the profiles that use it (code and template path).
    function New-Rc640RegisterIndex {
        param($Lib)
        return @{ 'eboot.bin' = @(foreach ($code in @('dbzenkai', 'Tekken6')) { [pscustomobject]@{ Code = $code; TemplatePath = (Join-Path $Lib.Templates ($code + '.xml')) } }) }
    }
    function New-Rc640Guard {
        param($Lib)
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($code in @('dbzenkai', 'Tekken6', 'Tekken6Second')) { [void]$set.Add($code) }
        return (New-TpmPathGuard -InstallFolder $Lib.Games -DatIndex $Lib.Dat -GameProfilesDir $Lib.Templates -ProfileSet $set)
    }
    function Invoke-Rc640Write {
        param($Lib, [string]$Code, [string]$ExePath, [bool]$DryRun = $false, [switch]$NoGuard, [string]$Match = 'exe-single')
        $pre = $null
        $attempted = $false
        $records = [pscustomobject]@{ Changed = (New-Object System.Collections.ArrayList); Failures = (New-Object System.Collections.ArrayList) }
        $guard = if ($NoGuard) { $null } else { New-Rc640Guard $Lib }
        Set-TpmRegistrationGamePath -TemplatePath (Join-Path $Lib.Templates ($Code + '.xml')) -ExePath $ExePath -UserProfile (Join-Path $Lib.Users ($Code + '.xml')) -DryRun $DryRun `
            -BackupState @{} -UserProfilesDir $Lib.Users -MutationRecords $records -PreWriteState ([ref]$pre) -WriteAttempted ([ref]$attempted) -PathGuard $guard -MatchKind $Match
    }
}

Describe 'Which game owns a folder' {
    BeforeEach { Mock Write-Log {} }

    It 'names the other game for a file in the Tekken 6 folder, and never takes the Super Dragon Ball Z folder for Zenkai' {
        $lib = New-Rc640Library
        $guard = New-Rc640Guard $lib
        $t6 = Get-TpmPathFolderGame -Path $lib.T6Exe -Context $guard
        $t6.Name | Should -Be 'Tekken 6'
        @($t6.Codes) | Should -Contain 'Tekken6'
        @($t6.Codes) | Should -Not -Contain 'dbzenkai'
        $sd = Get-TpmPathFolderGame -Path $lib.SdExe -Context $guard
        $sd.Name | Should -Be 'Super Dragon Ball Z'
        @($sd.Codes) | Should -Not -Contain 'dbzenkai'
    }

    It 'knows nothing, so nothing is judged, for <Name>' -TestCases @(
        @{ Name = 'a custom folder the list has never heard of'; Pick = 'Custom' }
        @{ Name = 'a file outside the games folder'; Pick = 'Outside' }
        @{ Name = 'a file straight in the games folder'; Pick = 'Root' }
        @{ Name = 'a run with no list loaded'; Pick = 'NoList' }
    ) {
        $lib = New-Rc640Library
        $guard = New-Rc640Guard $lib
        $path = switch ($Pick) {
            'Custom' { $lib.CustomExe }
            'Outside' { Join-Path $lib.Root 'Elsewhere\EBOOT.BIN' }
            'Root' { Join-Path $lib.Games 'EBOOT.BIN' }
            'NoList' { $lib.T6Exe }
        }
        if ($Pick -eq 'NoList') { $guard = New-TpmPathGuard -InstallFolder $lib.Games -DatIndex @{} }
        Get-TpmPathFolderGame -Path $path -Context $guard | Should -BeNullOrEmpty
    }

    It 'counts a second profile, an alternate and a local profile name the list code resolves to as the same game' {
        $lib = New-Rc640Library
        $t6Entry = $lib.Dat[(Get-NormalizedGameKey $script:Rc640T6Name)]
        $t6Entry | Add-Member -NotePropertyName Alternates -NotePropertyValue @([pscustomobject]@{ ProfileCode = 'Tekken6Old'; OriginalName = $script:Rc640T6Name }) -Force
        $codes = @((Get-TpmPathFolderGame -Path $lib.T6Exe -Context (New-Rc640Guard $lib)).Codes)
        $codes | Should -Contain 'Tekken6Second'
        $codes | Should -Contain 'Tekken6Old'
        $lib.Dat[(Get-NormalizedGameKey $script:Rc640ZkName)].ProfileCode = 'dbzenkaiv2'
        @((Get-TpmPathFolderGame -Path $lib.ZkExe -Context (New-Rc640Guard $lib)).Codes) | Should -Contain 'dbzenkai'
    }
}

Describe 'Registration never saves a file from another game''s folder' {
    BeforeEach {
        $script:Rc640Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:Rc640Log.Add([string]$msg) }
        Mock Confirm-TpmRegistrationSafetyBackup {}
    }

    It 'refuses dbzenkai into the Tekken 6 folder before anything is read or written, in a real run and in a preview (preview: <Preview>)' -TestCases @(
        @{ Preview = $false }
        @{ Preview = $true }
    ) {
        $lib = New-Rc640Library
        $profilePath = Join-Path $lib.Users 'dbzenkai.xml'
        $before = [System.IO.File]::ReadAllText($profilePath)
        { Invoke-Rc640Write -Lib $lib -Code 'dbzenkai' -ExePath $lib.T6Exe -DryRun $Preview } | Should -Throw -ExpectedMessage 'CROSS_GAME_FOLDER:*Tekken 6*'
        [System.IO.File]::ReadAllText($profilePath) | Should -BeExactly $before
        Should -Invoke Confirm-TpmRegistrationSafetyBackup -Times 0 -Exactly
        (Get-Rc640Lines).Count | Should -Be 0
    }

    It 'does not take the Super Dragon Ball Z folder for Zenkai' {
        $lib = New-Rc640Library
        { Invoke-Rc640Write -Lib $lib -Code 'dbzenkai' -ExePath $lib.SdExe } | Should -Throw -ExpectedMessage 'CROSS_GAME_FOLDER:*Super Dragon Ball Z*'
        [System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml')) | Should -Match ([regex]::Escape($script:Rc640OldDrive + ':\Old\EBOOT.BIN'))
    }

    It 'saves a file in a custom folder the list does not know, and logs exactly one GamePath set line with the old and the new path' {
        $lib = New-Rc640Library
        Invoke-Rc640Write -Lib $lib -Code 'dbzenkai' -ExePath $lib.CustomExe
        ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))).GameProfile.GamePath | Should -BeExactly $lib.CustomExe
        $lines = @(Get-Rc640Lines)
        $lines.Count | Should -Be 1
        $lines[0] | Should -BeExactly ("GamePath set: dbzenkai old='{0}:\Old\EBOOT.BIN' new='{1}' reason=registration match=exe-single" -f $script:Rc640OldDrive, $lib.CustomExe)
    }

    It 'saves a game in its own folder, and a second profile the list names for that folder, with or without the guard' {
        $lib = New-Rc640Library
        Invoke-Rc640Write -Lib $lib -Code 'Tekken6' -ExePath $lib.T6Exe
        Invoke-Rc640Write -Lib $lib -Code 'Tekken6Second' -ExePath $lib.T6Exe
        Invoke-Rc640Write -Lib $lib -Code 'Tekken6Second' -ExePath $lib.T6Exe -NoGuard -Match 'dat-second-profile'
        foreach ($code in @('Tekken6', 'Tekken6Second')) {
            ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users ($code + '.xml')))).GameProfile.GamePath | Should -BeExactly $lib.T6Exe
        }
        (Get-Rc640Lines).Count | Should -Be 3
    }

    It 'a preview of a good registration writes nothing and logs no GamePath set line' {
        $lib = New-Rc640Library
        $before = [System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))
        Invoke-Rc640Write -Lib $lib -Code 'dbzenkai' -ExePath $lib.CustomExe -DryRun $true
        [System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml')) | Should -BeExactly $before
        (Get-Rc640Lines).Count | Should -Be 0
    }

    It 'a profile that points into another game''s folder is moved to the game''s own folder once that folder exists, with one GamePath set line' {
        $lib = New-Rc640Library
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $lib.T6Exe + '</GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>')
        Write-Rc640Text $lib.ZkExe 'game'
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        [void]$set.Add('dbzenkai')
        $records = [pscustomobject]@{ Changed = (New-Object System.Collections.ArrayList); Failures = (New-Object System.Collections.ArrayList); Repointed = (New-Object System.Collections.ArrayList) }
        Mock Start-TpmRegistrationMapping { $null }
        Mock Complete-TpmRegistrationMapping {}
        Update-TpmProfileToOwnGameFolder -FolderName $script:Rc640ZkName -InstallBase $lib.Games -ExeFiles @(Get-Item -LiteralPath $lib.ZkExe) -DatIndex $lib.Dat -GameProfilesDir $lib.Templates -ProfileSet $set `
            -UserProfilesDir $lib.Users -GamePathIndex @{} -DryRun $false -RegistrationState $records -BackupState @{ Backup = [pscustomobject]@{ RootPath = (Join-Path $TestDrive 'backup') } }
        ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))).GameProfile.GamePath | Should -BeExactly $lib.ZkExe
        $lines = @(Get-Rc640Lines)
        $lines.Count | Should -Be 1
        $lines[0] | Should -BeExactly ("GamePath set: dbzenkai old='{0}' new='{1}' reason=own-folder match=profile-repoint" -f $lib.T6Exe, $lib.ZkExe)
    }
}

Describe 'Library Health path repair never carries a bad path into another game''s folder' {
    BeforeEach {
        $script:Rc640Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:Rc640Log.Add([string]$msg) }
        Mock Write-Host {}
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'a library moved to a new drive: dbzenkai saved inside the Tekken 6 folder is not pointed at that folder again, and the profile stays as it was' {
        $lib = New-Rc640Library
        $profilePath = Join-Path $lib.Users 'dbzenkai.xml'
        Write-Rc640Text $profilePath ('<GameProfile><GamePath>' + $script:Rc640OldDrive + ':\Arcade Games\' + $script:Rc640T6Name + $script:Rc640Eboot + '</GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>')
        $before = [System.IO.File]::ReadAllText($profilePath)
        $index = @{ 'eboot.bin' = @('dbzenkai') }
        # Without the guard this is exactly how the bad path survives a move.
        (@((Repair-GamePaths -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex $index -DryRun:$true).Reports)[0]).Status | Should -BeExactly 'candidate'
        $guard = New-Rc640Guard $lib
        $report = @((Repair-GamePaths -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex $index -DryRun:$true -PathGuard $guard).Reports)[0]
        $report.Status | Should -BeExactly 'ambiguous'
        $report.Reason | Should -Match 'folder of another game \(Tekken 6\)'
        [void](Repair-GamePaths -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex $index -DryRun:$false -PathGuard $guard)
        [System.IO.File]::ReadAllText($profilePath) | Should -BeExactly $before
        (Get-Rc640Lines).Count | Should -Be 0
    }

    It 'a game that is in its own folder is still repaired, with one GamePath set line' {
        $lib = New-Rc640Library
        $old = $script:Rc640OldDrive + ':\Arcade Games\' + $script:Rc640T6Name + $script:Rc640Eboot
        Write-Rc640Text (Join-Path $lib.Users 'Tekken6.xml') ('<GameProfile><GamePath>' + $old + '</GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>')
        $tx = Repair-GamePaths -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex @{ 'eboot.bin' = @('Tekken6') } -DryRun:$false -PathGuard (New-Rc640Guard $lib)
        @($tx.Reports | Where-Object { $_.Code -eq 'Tekken6' })[0].Status | Should -BeExactly 'fixed'
        $lines = @(Get-Rc640Lines)
        $lines.Count | Should -Be 1
        $lines[0] | Should -BeExactly ("GamePath set: Tekken6 old='{0}' new='{1}' reason=repair match=exe-name-search" -f $old, $lib.T6Exe)
    }

    It 'a hand-picked file in a folder the list does not know is saved after the player says yes, with one GamePath set line' {
        $lib = New-Rc640Library
        $script:Rc640Pick = $lib.CustomExe
        Mock Read-PathWithBrowse { $script:Rc640Pick }
        Mock Read-TpmYesNo { 'Y' }
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Verified = $true; Path = (Join-Path $TestDrive 'backup'); Reason = '' } }
        $result = Invoke-LibraryHealthManualPathRepair -UserProfilesDir $lib.Users -GamesInstallFolder $lib.Games -BrokenGames @('dbzenkai') -PathGuard (New-Rc640Guard $lib)
        @($result.Mutation.ChangedItems) | Should -Contain 'dbzenkai'
        ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))).GameProfile.GamePath | Should -BeExactly $lib.CustomExe
        $lines = @(Get-Rc640Lines)
        $lines.Count | Should -Be 1
        $lines[0] | Should -BeExactly ("GamePath set: dbzenkai old='{0}:\Old\EBOOT.BIN' new='{1}' reason=manual-repair match=chosen-by-player" -f $script:Rc640OldDrive, $lib.CustomExe)
    }

    It 'the player picking the Tekken 6 file by hand for dbzenkai is refused too, and nothing is saved' {
        $lib = New-Rc640Library
        $profilePath = Join-Path $lib.Users 'dbzenkai.xml'
        $before = [System.IO.File]::ReadAllText($profilePath)
        $script:Rc640Pick = $lib.T6Exe
        Mock Read-PathWithBrowse { $script:Rc640Pick }
        Mock Read-TpmYesNo { throw 'Nothing is left to confirm, so no question may be asked.' }
        $result = Invoke-LibraryHealthManualPathRepair -UserProfilesDir $lib.Users -GamesInstallFolder $lib.Games -BrokenGames @('dbzenkai') -PathGuard (New-Rc640Guard $lib)
        @($result.Mutation.ChangedItems).Count | Should -Be 0
        @($result.Mutation.FailedItems) | Should -Contain 'dbzenkai'
        [System.IO.File]::ReadAllText($profilePath) | Should -BeExactly $before
    }
}

Describe 'Manual choice while registering' {
    BeforeEach {
        $script:Rc640Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:Rc640Log.Add([string]$msg) }
        $script:Rc640Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:Rc640Said.Add([string]($Object -join ' ')) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Confirm-TpmRegistrationSafetyBackup {}
    }

    It 'refuses Zenkai for the Tekken 6 folder and saves nothing, then accepts Tekken 6 for the same folder' {
        $lib = New-Rc640Library
        Remove-Item -LiteralPath (Join-Path $lib.Users 'dbzenkai.xml') -Force
        $manual = @{ $script:Rc640T6Name = @{ Exe = $lib.T6Exe; Profiles = 'dbzenkai, Tekken6' } }
        $result = Register-Games -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex @{} -gameProfilesDir $lib.Templates -GameFolders @('missing-fixture-folder')
        Mock Read-Host { '1' }
        $result = Invoke-ManualRegistrationChoices -ManualRegData $manual -UserProfilesDir $lib.Users -GameProfilesDir $lib.Templates -InstallFolder $lib.Games -Result $result -PathGuard (New-Rc640Guard $lib)
        Test-Path -LiteralPath (Join-Path $lib.Users 'dbzenkai.xml') | Should -BeFalse
        $manual.Count | Should -Be 1
        ($script:Rc640Said -join "`n") | Should -Match 'That file is in the folder of another game \(Tekken 6\)'
        Mock Read-Host { '2' }
        $result = Invoke-ManualRegistrationChoices -ManualRegData $manual -UserProfilesDir $lib.Users -GameProfilesDir $lib.Templates -InstallFolder $lib.Games -Result $result -PathGuard (New-Rc640Guard $lib)
        ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users 'Tekken6.xml'))).GameProfile.GamePath | Should -BeExactly $lib.T6Exe
        $manual.Count | Should -Be 0
        @(Get-Rc640Lines).Count | Should -Be 1
    }
}

Describe 'Library Health warns about a profile that already points into another game''s folder' {
    BeforeEach {
        $script:Rc640Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:Rc640Said.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:Rc640Said.Add(([string]$Prefix + [string]$Text)) }
        Mock Write-Log { [void]$script:Rc640Said.Add([string]$msg) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'B' }
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        Mock Start-Service { throw 'Health Check must never start a service.' }
        Mock Stop-Service { throw 'Health Check must never stop a service.' }
        $script:PostgresServiceName = 'RC97-test-service-must-never-exist'
        $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
        $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
    }

    It 'warns for dbzenkai on the Tekken 6 file, leaves every profile byte for byte as it was, suggests no file, and does not flag a custom folder or a game in its own folder' {
        $lib = New-Rc640Library
        $script:PostgresBinDir = Join-Path $lib.Tp 'pgsql'
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $lib.T6Exe + '</GamePath></GameProfile>')
        Write-Rc640Text (Join-Path $lib.Users 'Tekken6.xml') ('<GameProfile><GamePath>' + $lib.T6Exe + '</GamePath></GameProfile>')
        Write-Rc640Text (Join-Path $lib.Users 'Tekken6Second.xml') ('<GameProfile><GamePath>' + $lib.CustomExe + '</GamePath></GameProfile>')
        $before = @{}
        foreach ($file in Get-ChildItem -LiteralPath $lib.Users -Filter '*.xml') { $before[$file.Name] = [System.IO.File]::ReadAllText($file.FullName) }
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $lib.Users -TpRoot $lib.Tp -PathGuard (New-Rc640Guard $lib)
        @($result.CrossGameFolder).Count | Should -Be 1
        $flagged = @($result.CrossGameFolder)[0]
        $flagged.Code | Should -BeExactly 'dbzenkai'
        $flagged.OtherGame | Should -Be 'Tekken 6'
        @($flagged.PSObject.Properties.Name | Sort-Object) | Should -Be @('Code', 'Label', 'OtherFolder', 'OtherGame', 'SavedPath')
        $row = @(Get-TpmLibraryHealthRows -Result $result | Where-Object { $_.Area -eq 'Game folders' })
        $row.Count | Should -Be 1
        $row[0].Text | Should -BeLike 'Needs attention - 1 game is set to a file inside another game''s folder.*'
        $row[0].Color | Should -Be 'Yellow'
        $block = @(Get-TpmLibraryHealthDetailBlocks -Result $result | Where-Object { $_.Heading -eq 'Game folders' })
        $block.Count | Should -Be 1
        ($block[0].Lines -join "`n") | Should -Match 'It may start the wrong game or not start\. Choose the right game file in TeknoParrotUI, or put the game in its own folder \(named like its ZIP\) and run Register only\.'
        ($block[0].Lines -join "`n") | Should -Not -Match 'Super Dragon Ball Z'
        foreach ($file in Get-ChildItem -LiteralPath $lib.Users -Filter '*.xml') { [System.IO.File]::ReadAllText($file.FullName) | Should -BeExactly $before[$file.Name] }
    }

    It 'adds no row when nothing points into another game''s folder, or when no list is loaded' {
        $lib = New-Rc640Library
        $script:PostgresBinDir = Join-Path $lib.Tp 'pgsql'
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $lib.T6Exe + '</GamePath></GameProfile>')
        $noList = Invoke-LibraryHealthCheck -UserProfilesDir $lib.Users -TpRoot $lib.Tp
        @($noList.CrossGameFolder).Count | Should -Be 0
        @(Get-TpmLibraryHealthRows -Result $noList | Where-Object { $_.Area -eq 'Game folders' }).Count | Should -Be 0
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $lib.CustomExe + '</GamePath></GameProfile>')
        @((Invoke-LibraryHealthCheck -UserProfilesDir $lib.Users -TpRoot $lib.Tp -PathGuard (New-Rc640Guard $lib)).CrossGameFolder).Count | Should -Be 0
    }
}

Describe 'Register only fixes a profile that points into another game''s folder (the advice Library Health gives)' {
    BeforeEach {
        $script:Rc640Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:Rc640Log.Add([string]$msg) }
        Mock Write-Host {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Confirm-TpmRegistrationSafetyBackup {}
    }

    It 'moves dbzenkai from the Tekken 6 file to its own folder once that folder exists, and leaves the Tekken 6 file alone' {
        $lib = New-Rc640Library
        Remove-Item -LiteralPath $lib.CustomExe -Force
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $lib.T6Exe + '</GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>')
        Write-Rc640Text $lib.ZkExe 'game'
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($code in @('dbzenkai', 'Tekken6', 'Tekken6Second')) { [void]$set.Add($code) }
        $null = Register-GamesLegacy -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex (New-Rc640RegisterIndex $lib) -gameProfilesDir $lib.Templates `
            -datIndex $lib.Dat -profileSet $set -tpRootDir $lib.Tp -subFolderMap @{} -DryRun $false -BackupState @{ Backup = [pscustomobject]@{ RootPath = (Join-Path $TestDrive 'backup') } }
        ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))).GameProfile.GamePath | Should -BeExactly $lib.ZkExe
        $lines = @(Get-Rc640Lines | Where-Object { $_ -like 'GamePath set: dbzenkai *' })
        $lines.Count | Should -Be 1
        $lines[0] | Should -BeExactly ("GamePath set: dbzenkai old='{0}' new='{1}' reason=own-folder match=profile-repoint" -f $lib.T6Exe, $lib.ZkExe)
        [System.IO.File]::ReadAllText($lib.T6Exe) | Should -BeExactly 'game'
    }

    It 'leaves the profile as it is, and writes nothing for it, while the game has no folder of its own' {
        $lib = New-Rc640Library
        Remove-Item -LiteralPath $lib.CustomExe -Force
        Write-Rc640Text (Join-Path $lib.Users 'dbzenkai.xml') ('<GameProfile><GamePath>' + $lib.T6Exe + '</GamePath><ExecutableName>EBOOT.BIN</ExecutableName></GameProfile>')
        $before = [System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($code in @('dbzenkai', 'Tekken6', 'Tekken6Second')) { [void]$set.Add($code) }
        $null = Register-GamesLegacy -userProfilesDir $lib.Users -installFolder $lib.Games -profileIndex (New-Rc640RegisterIndex $lib) -gameProfilesDir $lib.Templates `
            -datIndex $lib.Dat -profileSet $set -tpRootDir $lib.Tp -subFolderMap @{} -DryRun $false -BackupState @{ Backup = [pscustomobject]@{ RootPath = (Join-Path $TestDrive 'backup') } }
        [System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml')) | Should -BeExactly $before
        @(Get-Rc640Lines | Where-Object { $_ -like 'GamePath set: dbzenkai *' }).Count | Should -Be 0
    }
}

# #511, the tester's Tekken 7 case: the base game and Fated Retribution are both saved on the Fated Retribution Round 2 (4.20) file, because
# all three profiles share the file name TekkenGame-Win64-Shipping.exe. This fixture gives each folder its own list code. It is NOT proof of
# the real Eggman list: if the real list gives one shared code to all three folders, the warning cannot tell them apart (owner decision).
Describe 'Library Health warns about Tekken 7 and Tekken 7 Fated Retribution saved on the Round 2 file (#511)' {
    BeforeEach {
        $script:Rc640Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:Rc640Said.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:Rc640Said.Add(([string]$Prefix + [string]$Text)) }
        Mock Write-Log { [void]$script:Rc640Said.Add([string]$msg) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'B' }
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        Mock Start-Service { throw 'Health Check must never start a service.' }
        Mock Stop-Service { throw 'Health Check must never stop a service.' }
        $script:PostgresServiceName = 'RC97-test-service-must-never-exist'
        $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
        $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
    }

    It 'flags Tekken7 and Tekken7FR as set to the Round 2 folder, not Tekken7R2 itself, and changes no profile byte' {
        $root = Join-Path $TestDrive ('rc511-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $tp = Join-Path $root 'TeknoParrot'
        $users = Join-Path $tp 'UserProfiles'
        $templates = Join-Path $tp 'GameProfiles'
        $games = Join-Path $root 'Games'
        $script:PostgresBinDir = Join-Path $tp 'pgsql'
        $folders = [ordered]@{
            Tekken7   = 'Tekken 7 (1.2)(2015)[Namco ES3X][TP]'
            Tekken7FR = 'Tekken 7 Fated Retribution (1.06.00)(2016)[Namco ES3X][TP]'
            Tekken7R2 = 'Tekken 7 Fated Retribution Round 2 (4.20, TR2 15.01)(2019)[Namco ES3X][TP]'
        }
        $exeName = 'TekkenGame-Win64-Shipping.exe'
        $round2Exe = Join-Path (Join-Path $games $folders['Tekken7R2']) $exeName
        Write-Rc640Text $round2Exe 'game'
        $dat = @{}
        $set = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($code in $folders.Keys) {
            Write-Rc640Text (Join-Path $templates ($code + '.xml')) ('<GameProfile><GamePath></GamePath><ExecutableName>' + $exeName + '</ExecutableName></GameProfile>')
            Write-Rc640Text (Join-Path $users ($code + '.xml')) ('<GameProfile><GamePath>' + $round2Exe + '</GamePath><ExecutableName>' + $exeName + '</ExecutableName></GameProfile>')
            $dat[(Get-NormalizedGameKey $folders[$code])] = [pscustomobject]@{ ProfileCode = $code; OriginalName = $folders[$code]; Executable = $exeName }
            [void]$set.Add($code)
        }
        $before = @{}
        foreach ($file in Get-ChildItem -LiteralPath $users -Filter '*.xml') { $before[$file.Name] = [System.IO.File]::ReadAllText($file.FullName) }
        $guard = New-TpmPathGuard -InstallFolder $games -DatIndex $dat -GameProfilesDir $templates -ProfileSet $set
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $users -TpRoot $tp -PathGuard $guard
        @($result.CrossGameFolder | ForEach-Object { $_.Code } | Sort-Object) | Should -Be @('Tekken7', 'Tekken7FR')
        foreach ($flagged in @($result.CrossGameFolder)) { $flagged.OtherGame | Should -Be 'Tekken 7 Fated Retribution Round 2' }
        $row = @(Get-TpmLibraryHealthRows -Result $result | Where-Object { $_.Area -eq 'Game folders' })
        $row.Count | Should -Be 1
        $row[0].Text | Should -BeLike 'Needs attention - 2 games are set to a file inside another game''s folder.*'
        foreach ($file in Get-ChildItem -LiteralPath $users -Filter '*.xml') { [System.IO.File]::ReadAllText($file.FullName) | Should -BeExactly $before[$file.Name] }
    }
}

Describe 'Fix from the unresolved games chooser has the same other-game-folder check as manual repair' {
    BeforeEach {
        $script:Rc640Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:Rc640Log.Add([string]$msg) }
        $script:Rc640Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:Rc640Said.Add([string]$Object) }
        Mock Write-TpmText {}
        Mock Write-TpmCompactExtractionProgress {}
        # F (Fix) for the game, then S (Skip) so the list ends; every question about which games is answered A (all).
        $script:Rc640Choices = New-Object 'System.Collections.Generic.Queue[string]'
        $script:Rc640Choices.Enqueue('F')
        $script:Rc640Choices.Enqueue('S')
        Mock Read-TpmChoice { $script:Rc640Choices.Dequeue() }
        Mock Read-HostSafe { 'A' }
        $script:Rc640ChooserRow = [pscustomobject]@{ Code = 'dbzenkai'; Status = 'not-found'; PreviousPath = ($script:Rc640OldDrive + ':\Old\EBOOT.BIN'); Reason = 'the game file was not found'; Exe = 'EBOOT.BIN'; Platform = 'TeknoParrot' }
    }

    It 'refuses the Tekken 6 file for dbzenkai, saves nothing and asks no question' {
        # Mutation: do not hand the guard on to the manual repair -> the other game's file is saved for dbzenkai.
        $lib = New-Rc640Library
        $profilePath = Join-Path $lib.Users 'dbzenkai.xml'
        $before = [System.IO.File]::ReadAllText($profilePath)
        $script:Rc640Pick = $lib.T6Exe
        Mock Read-PathWithBrowse { $script:Rc640Pick }
        Mock Read-TpmYesNo { throw 'Nothing is left to confirm, so no question may be asked.' }

        $null = Invoke-TpmUnresolvedGameOptions -Reports @($script:Rc640ChooserRow) -UserProfilesDir $lib.Users -GamesInstallFolder $lib.Games -Interactive -PathGuard (New-Rc640Guard $lib)

        @($script:Rc640Said | Where-Object { $_ -like '*that file is in the folder of another game (Tekken 6*' }).Count | Should -Be 1
        [System.IO.File]::ReadAllText($profilePath) | Should -BeExactly $before
    }

    It 'still saves a hand-picked file from a folder the list does not know' {
        # Mutation: refuse every hand-picked file once the guard is given -> a good repair is refused for no reason.
        $lib = New-Rc640Library
        $script:Rc640Pick = $lib.CustomExe
        Mock Read-PathWithBrowse { $script:Rc640Pick }
        Mock Read-TpmYesNo { 'Y' }
        Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Verified = $true; Path = (Join-Path $TestDrive 'backup'); Reason = '' } }
        # (the queue still holds F then S: the list is shown again after a save)

        $null = Invoke-TpmUnresolvedGameOptions -Reports @($script:Rc640ChooserRow) -UserProfilesDir $lib.Users -GamesInstallFolder $lib.Games -Interactive -PathGuard (New-Rc640Guard $lib)

        @($script:Rc640Said | Where-Object { $_ -like '*in the folder of another game*' }).Count | Should -Be 0
        ([xml][System.IO.File]::ReadAllText((Join-Path $lib.Users 'dbzenkai.xml'))).GameProfile.GamePath | Should -BeExactly $lib.CustomExe
    }

    It 'both screens that open the chooser (Library health I, and the list after registration) hand it the guard' {
        # Mutation: drop -PathGuard from one of the two calls -> that screen accepts a file from another game's folder again.
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$parseErrors)
        $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ceq 'Invoke-TpmUnresolvedGameOptions' }, $true) | Where-Object {
            $inFunction = $false
            for ($parent = $_.Parent; $null -ne $parent; $parent = $parent.Parent) { if ($parent -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $inFunction = $true; break } }
            -not $inFunction
        })
        $calls.Count | Should -Be 2
        foreach ($call in $calls) { @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'PathGuard' }).Count | Should -Be 1 }
    }
}
