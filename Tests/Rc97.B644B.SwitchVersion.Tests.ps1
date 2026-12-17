#Requires -Module Pester

# B644B (#644 Part B): a game whose two versions share one TeknoParrot settings file (Minecraft Dungeons Arcade 3.07 and 5.00) can be
# switched with Rebuild. The folder is rebuilt from the other ZIP, the game path in the TeknoParrot settings follows (and the game's own
# file check is turned off when the game has that setting), and option 2 puts both back. Isolated fake ZIPs, folders and settings
# files under TestDrive only; run on the test PC by the coordinator.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'B644B bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'b644b-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    # Exactly one TpmProgress per session: an earlier test file can leave its own copy loaded.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC9.7'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC9.7'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:PostgresRecoveryResumeState = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'b644b.log'
    $script:logWarnShown = $false
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'),
        [System.StringComparer]::OrdinalIgnoreCase)
    # The real functions, so a mock can fail one call and let the next one through.
    $script:b644bRealWrite = ${function:Write-TpmAtomicTextFile}
    $script:b644bRealAssert = ${function:Assert-TpmRegisteredGamePath}
    $script:b644bRealExpand = ${function:Expand-ZipFileSafe}
    $script:V307 = 'Minecraft Dungeons Arcade (3.07)(2021)[Raw Thrills Linux PC][TP]'
    $script:V500 = 'Minecraft Dungeons Arcade (5.00)(2021)[Raw Thrills Linux PC][TP]'

    function New-B644bZip {
        param([string]$Path, [System.Collections.IDictionary]$Entries)
        $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
        try {
            $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $Entries.Keys) {
                    $entry = $archive.CreateEntry([string]$name)
                    $writer = New-Object IO.StreamWriter($entry.Open(), (New-Object Text.UTF8Encoding($false)))
                    try { $writer.Write([string]$Entries[$name]) } finally { $writer.Dispose() }
                }
            } finally { $archive.Dispose() }
        } finally { $stream.Dispose() }
    }

    # A settings file shaped like TeknoParrot's own (BOM, CRLF, one game path, the game's program names, a few options, controls).
    # Bypass = the value of the game's own file check setting; '' = the game has no such setting.
    function Get-B644bProfileText {
        param([string]$GamePath, [string]$Bypass = '0')
        $nl = "`r`n"
        $field = ''
        if ($Bypass -ne '') { $field = '    <FieldInformation>' + $nl + '      <CategoryName>Hacks</CategoryName>' + $nl + '      <FieldName>BypassFilesystemIntegrityTest</FieldName>' + $nl + '      <FieldType>Bool</FieldType>' + $nl + ('      <FieldValue>{0}</FieldValue>' -f $Bypass) + $nl + '    </FieldInformation>' + $nl }
        return ('<?xml version="1.0" encoding="utf-8"?>' + $nl +
            '<GameProfile xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">' + $nl +
            '  <GameNameInternal>Minecraft Dungeons Arcade</GameNameInternal>' + $nl +
            '  <GamePath>' + $GamePath.Replace('&', '&amp;') + '</GamePath>' + $nl +
            '  <GamePath2 />' + $nl +
            '  <ExecutableName>gamedump.exec2|gamedump.exec</ExecutableName>' + $nl +
            '  <ConfigValues>' + $nl +
            '    <FieldInformation>' + $nl + '      <CategoryName>Hacks</CategoryName>' + $nl + '      <FieldName>TPCheckAndFixBadDump</FieldName>' + $nl + '      <FieldType>Bool</FieldType>' + $nl + '      <FieldValue>0</FieldValue>' + $nl + '    </FieldInformation>' + $nl +
            $field +
            '    <FieldInformation>' + $nl + '      <CategoryName>Display</CategoryName>' + $nl + '      <FieldName>Windowed</FieldName>' + $nl + '      <FieldType>Bool</FieldType>' + $nl + '      <FieldValue>1</FieldValue>' + $nl + '    </FieldInformation>' + $nl +
            '  </ConfigValues>' + $nl +
            '  <JoystickButtons>' + $nl + '    <JoystickButtons>' + $nl + '      <ButtonName>Coin</ButtonName>' + $nl + '      <BindNameDi>Button 7</BindNameDi>' + $nl + '    </JoystickButtons>' + $nl + '  </JoystickButtons>' + $nl +
            '</GameProfile>' + $nl)
    }

    function Write-B644bProfile {
        param([string]$Path, [string]$GamePath, [string]$Bypass = '0')
        [IO.File]::WriteAllText($Path, (Get-B644bProfileText -GamePath $GamePath -Bypass $Bypass), [System.Text.UTF8Encoding]::new($true))
    }

    # Games = the install folder; the set-up folder holds 3.07 and the player's own save; the settings file points at it.
    # Entries500 = what the 5.00 ZIP holds (the program is in a different place, as in the real ZIP).
    function New-B644bFixture {
        param([string]$Bypass = '0', [System.Collections.IDictionary]$Entries500 = $null)
        $root = Join-Path $TestDrive ('b644b-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $fx = [pscustomobject]@{
            Root = $root; Games = (Join-Path $root 'Games'); Zips = (Join-Path $root 'Zips'); Profiles = (Join-Path $root 'UserProfiles')
            State = (Join-Path $root 'State'); Backups = (Join-Path $root 'Backups'); SyncState = (Join-Path $root 'Games\TeknoParrot-Manager.syncstate.json')
            KeptRoot = (Join-Path $root 'TPM-old-game-folders'); Folder = (Join-Path $root ('Games\' + $script:V307))
            ProfilePath = (Join-Path $root 'UserProfiles\Minecraft.xml')
        }
        New-Item -ItemType Directory -Path $fx.Games, $fx.Zips, $fx.Profiles, $fx.State, $fx.Backups, (Join-Path $fx.Folder 'data') -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State; Backups = $fx.Backups }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        [IO.File]::WriteAllText((Join-Path $fx.Folder 'gamedump.exec'), 'exec 3.07')
        [IO.File]::WriteAllText((Join-Path $fx.Folder 'data\level.bin'), 'level 3.07')
        [IO.File]::WriteAllText((Join-Path $fx.Folder 'save.dat'), 'my save')
        New-B644bZip -Path (Join-Path $fx.Zips ($script:V307 + '.zip')) -Entries ([ordered]@{ 'gamedump.exec' = 'exec 3.07'; 'data/level.bin' = 'level 3.07' })
        if ($null -eq $Entries500) { $Entries500 = [ordered]@{ 'pm/g7/minecraft/gamedump.exec' = 'exec 5.00'; 'pm/g7/minecraft/data/level.bin' = 'level 5.00' } }
        New-B644bZip -Path (Join-Path $fx.Zips ($script:V500 + '.zip')) -Entries $Entries500
        Write-B644bProfile -Path $fx.ProfilePath -GamePath (Join-Path $fx.Folder 'gamedump.exec') -Bypass $Bypass
        return $fx
    }

    function Get-B644bTreeDigest {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '<absent>' }
        $prefix = [IO.Path]::GetFullPath($Path).TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($prefix.Length)
            if ($_.PSIsContainer) { $relative + '|dir' } else { $relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n")
    }

    function Get-B644bProfileHash {
        param($Fixture)
        return (Get-FileHash -LiteralPath $Fixture.ProfilePath -Algorithm SHA256).Hash
    }

    function Get-B644bProfileValue {
        param($Fixture, [string]$XPath)
        return [string](Read-Xml $Fixture.ProfilePath).SelectSingleNode($XPath).InnerText
    }

    # The player picks the game from the list and then the 5.00 ZIP, and answers YES.
    function Invoke-B644bSwitch {
        param($Fixture)
        $game = @(Get-TpmRebuildGames -UserProfilesDir $Fixture.Profiles -InstallFolder $Fixture.Games)[0]
        return (Invoke-TpmRebuildOneGame -Game $game -InstallFolder $Fixture.Games -ZipSources @($Fixture.Zips) -SyncStatePath $Fixture.SyncState -UserProfilesDir $Fixture.Profiles)
    }

    # Both names read as one game and one TeknoParrot profile, as in the real game list.
    function Get-B644bDat {
        $dat = @{}
        foreach ($n in @($script:V307, $script:V500)) { $dat[(Get-NormalizedGameKey $n)] = [pscustomobject]@{ ProfileCode = 'Minecraft'; OriginalName = $n; Executable = 'gamedump.exec' } }
        return $dat
    }
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'B644B: Rebuild switches a game between two versions that share one TeknoParrot settings file' {
    BeforeEach {
        $script:b644bRows = @()
        $script:b644bPick = '5.00'
        $script:b644bLines = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { }
        Mock Write-TpmResetRestoreText { [void]$script:b644bLines.Add([string]$Text) }
        Mock Get-TpmFolderProcesses { @() }
        Mock Get-TpmDatFilesForGame { $null }
        Mock Read-TpmResetRestoreAnswer { 'YES' }
        Mock Read-TpmNumberedListChoice { $script:b644bRows = @($Rows); $pick = -1; for ($i = 0; $i -lt @($Rows).Count; $i++) { if (@($Rows)[$i] -like ('*' + $script:b644bPick + '*')) { $pick = $i } }; return $pick }
        Mock Expand-ZipFileSafe { & $script:b644bRealExpand @PesterBoundParameters }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'switches 3.07 to 5.00 and back: the folder and the game path both change, then option 2 puts both back exactly as they were' {
        # Mutation: swap the folder but leave the game path alone -> TeknoParrot looks for a program that is not there.
        $fx = New-B644bFixture
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx
        $oldProgram = Join-Path $fx.Folder 'gamedump.exec'
        $newProgram = Join-Path $fx.Folder 'pm\g7\minecraft\gamedump.exec'

        $result = Invoke-B644bSwitch -Fixture $fx

        $script:b644bRows.Count | Should -Be 2
        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.ReasonCode + ' | ' + [string]$result.Summary)
        $result.ReasonCode | Should -Be 'VERSION_SWITCHED'
        [IO.File]::ReadAllText($newProgram) | Should -BeExactly 'exec 5.00'
        Test-Path -LiteralPath $oldProgram | Should -BeFalse
        Get-B644bProfileValue $fx '/GameProfile/GamePath' | Should -BeExactly $newProgram
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $kept.Count | Should -Be 1
        Get-B644bTreeDigest $kept[0].Path | Should -BeExactly $folderBefore
        [string]$kept[0].Record.OldGamePath | Should -BeExactly $oldProgram
        [string]$kept[0].Record.NewGamePath | Should -BeExactly $newProgram

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles

        $back.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$back.ReasonCode + ' | ' + [string]$back.Summary)
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
    }

    It 'puts the old folder back when the new game path cannot be saved, leaves the settings as they were, and says nothing changed' {
        # Mutation: keep the swapped folder when the settings write fails -> the game path points at a program that is not there.
        $fx = New-B644bFixture
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx
        Mock Write-TpmAtomicTextFile { if ([string]$Path -like '*.xml') { throw 'simulated: the settings file is locked' }; & $script:b644bRealWrite @PesterBoundParameters }

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'ROLLED_BACK_VERIFIED' -Because ([string]$result.ReasonCode + ' | ' + [string]$result.Summary)
        $result.Summary | Should -Match 'nothing changed for your game'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
        $backup = @(Get-ChildItem -LiteralPath (Join-Path $fx.Profiles 'FullBackup') -Directory)
        $backup.Count | Should -Be 1
        $result.Summary | Should -Match ([regex]::Escape('A safe copy of your TeknoParrot settings from before is here: ' + $backup[0].FullName))
        # The rebuilt folder is kept aside, not deleted.
        $aside = @(Get-ChildItem -LiteralPath $fx.KeptRoot -Directory)
        $aside.Count | Should -Be 1
        [IO.File]::ReadAllText((Join-Path $aside[0].FullName 'pm\g7\minecraft\gamedump.exec')) | Should -BeExactly 'exec 5.00'
    }

    It 'puts the old folder and the settings back when the saved settings do not read back' {
        # Mutation: skip the read-back -> a settings file that holds something else is accepted.
        $fx = New-B644bFixture
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx
        $script:b644bAsserts = 0
        Mock Assert-TpmRegisteredGamePath { $script:b644bAsserts++; if ($script:b644bAsserts -eq 1) { throw 'simulated: the saved settings did not read back' }; & $script:b644bRealAssert @PesterBoundParameters }

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'ROLLED_BACK_VERIFIED' -Because ([string]$result.ReasonCode + ' | ' + [string]$result.Summary)
        $result.Summary | Should -Match 'nothing changed for your game'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
    }

    It 'stops before the folder is touched when the safety backup of the settings fails' {
        # Mutation: make the backup after the swap, or ignore its failure -> the folder moves with no safe copy of the settings.
        $fx = New-B644bFixture
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx
        Mock New-TpmVerifiedUserProfilesBackup { throw 'simulated: no room for the backup' }

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $result.ReasonCode | Should -Be 'STOPPED_BEFORE_CHANGE'
        $result.Summary | Should -Match '^Nothing was changed'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
        Test-Path -LiteralPath $fx.KeptRoot | Should -BeFalse
        Should -Invoke Expand-ZipFileSafe -Times 0 -Exactly
    }

    It 'refuses a ZIP with <Case> before any change, as it always did' -ForEach @(
        @{ Case = 'two programs named in the settings file'; Entries = ([ordered]@{ 'pm/g7/minecraft/gamedump.exec' = 'a'; 'other/gamedump.exec2' = 'b' }) }
        @{ Case = 'no program named in the settings file'; Entries = ([ordered]@{ 'pm/g7/minecraft/game.bin' = 'a' }) }
    ) {
        # Mutation: accept the first program that is found -> the game path could point at the wrong file.
        $fx = New-B644bFixture -Entries500 $Entries
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $result.ReasonCode | Should -Be 'AMBIGUOUS_EXTRACTION_ROOT'
        $result.Summary | Should -Match 'does not hold the game program'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
        Test-Path -LiteralPath $fx.KeptRoot | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fx.Profiles 'FullBackup') | Should -BeFalse
        Should -Invoke Expand-ZipFileSafe -Times 0 -Exactly
    }

    It 'changes only the game path and the file check setting: every other byte of the settings file stays the same' {
        # Mutation: save the whole settings file again from a parsed copy -> options and controls can change in form.
        $fx = New-B644bFixture
        $newProgram = Join-Path $fx.Folder 'pm\g7\minecraft\gamedump.exec'
        $expected = Join-Path $fx.Root 'expected.xml'
        Write-B644bProfile -Path $expected -GamePath $newProgram -Bypass '1'

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        (Get-FileHash -LiteralPath $fx.ProfilePath -Algorithm SHA256).Hash | Should -BeExactly (Get-FileHash -LiteralPath $expected -Algorithm SHA256).Hash
        Get-B644bProfileValue $fx "/GameProfile/ConfigValues/FieldInformation[FieldName='TPCheckAndFixBadDump']/FieldValue" | Should -Be '0'
    }

    It 'a game without the file check setting: only the game path changes and nothing is recorded for the setting' {
        # Mutation: add the setting when the game does not have it -> a setting the game never had appears in its file.
        $fx = New-B644bFixture -Bypass ''
        $newProgram = Join-Path $fx.Folder 'pm\g7\minecraft\gamedump.exec'
        $expected = Join-Path $fx.Root 'expected.xml'
        Write-B644bProfile -Path $expected -GamePath $newProgram -Bypass ''

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        (Get-FileHash -LiteralPath $fx.ProfilePath -Algorithm SHA256).Hash | Should -BeExactly (Get-FileHash -LiteralPath $expected -Algorithm SHA256).Hash
        $result.Summary | Should -Not -Match 'file check'
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $kept[0].Record.PSObject.Properties['OldBypassFilesystemIntegrityTest'] | Should -BeNullOrEmpty
    }

    It 'finds the file check setting whichever way the settings file orders its name, value and type (<Order>)' -ForEach @(
        @{ Order = 'name, value, type'; Block = "      <FieldName>BypassFilesystemIntegrityTest</FieldName>`r`n      <FieldValue>0</FieldValue>`r`n      <FieldType>Bool</FieldType>" }
        @{ Order = 'value, name, type'; Block = "      <FieldValue>0</FieldValue>`r`n      <FieldName>BypassFilesystemIntegrityTest</FieldName>`r`n      <FieldType>Bool</FieldType>" }
    ) {
        # Mutation: look for the value only after the name -> a settings file that orders them the other way cannot be switched.
        $fx = New-B644bFixture
        $text = Get-B644bProfileText -GamePath (Join-Path $fx.Folder 'gamedump.exec') -Bypass '0'
        $standard = "      <FieldName>BypassFilesystemIntegrityTest</FieldName>`r`n      <FieldType>Bool</FieldType>`r`n      <FieldValue>0</FieldValue>"
        $text.Contains($standard) | Should -BeTrue
        [IO.File]::WriteAllText($fx.ProfilePath, $text.Replace($standard, $Block), [System.Text.UTF8Encoding]::new($true))

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        Get-B644bProfileValue $fx "/GameProfile/ConfigValues/FieldInformation[FieldName='BypassFilesystemIntegrityTest']/FieldValue" | Should -Be '1'
        Get-B644bProfileValue $fx "/GameProfile/ConfigValues/FieldInformation[FieldName='TPCheckAndFixBadDump']/FieldValue" | Should -Be '0'
    }

    It 'does not switch when the settings file cannot be edited exactly (two game paths), and changes nothing' {
        # Mutation: edit the first game path it finds -> a settings file with two game paths is changed in the wrong place.
        $fx = New-B644bFixture
        $text = [IO.File]::ReadAllText($fx.ProfilePath)
        [IO.File]::WriteAllText($fx.ProfilePath, $text.Replace('  <GamePath2 />', '  <GamePath>X:\other\gamedump.exec</GamePath>'), [System.Text.UTF8Encoding]::new($true))
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $result.ReasonCode | Should -Be 'STOPPED_BEFORE_CHANGE'
        $result.Summary | Should -Match '^Nothing was changed'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
        Test-Path -LiteralPath $fx.KeptRoot | Should -BeFalse
        Should -Invoke Expand-ZipFileSafe -Times 0 -Exactly
    }

    It 'turns the game''s own file check off in the same save, records the old value, and option 2 puts the old value back' {
        # Mutation: record nothing for the setting -> option 2 leaves the check off for a game that had it on.
        $fx = New-B644bFixture -Bypass '0'
        $xpath = "/GameProfile/ConfigValues/FieldInformation[FieldName='BypassFilesystemIntegrityTest']/FieldValue"

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        Get-B644bProfileValue $fx $xpath | Should -Be '1'
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        [string]$kept[0].Record.OldBypassFilesystemIntegrityTest | Should -BeExactly '0'

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles

        $back.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$back.Summary)
        Get-B644bProfileValue $fx $xpath | Should -Be '0'
    }

    It 'a file check setting that was already on stays on after option 2, and nothing is recorded for it' {
        # Mutation: always write 0 back on undo -> a player who had the check off by choice loses that choice.
        $fx = New-B644bFixture -Bypass '1'
        $xpath = "/GameProfile/ConfigValues/FieldInformation[FieldName='BypassFilesystemIntegrityTest']/FieldValue"
        $profileBefore = Get-B644bProfileHash $fx

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        $result.Summary | Should -Not -Match 'turned off the game'
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $kept[0].Record.PSObject.Properties['OldBypassFilesystemIntegrityTest'] | Should -BeNullOrEmpty

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles

        $back.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$back.Summary)
        Get-B644bProfileValue $fx $xpath | Should -Be '1'
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
    }

    It 'the kept 5.00 copy can be put back later: option 2 on it switches the game path and the file check again' {
        # Mutation: keep the rebuilt copy with a plain record -> putting it back swaps the folder but leaves the game path on 3.07.
        $fx = New-B644bFixture
        $result = Invoke-B644bSwitch -Fixture $fx
        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        $afterSwitchProfile = Get-B644bProfileHash $fx
        $afterSwitchFolder = Get-B644bTreeDigest $fx.Folder
        $first = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)[0]
        (Restore-TpmRebuildKeptFolder -Kept $first -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles).Outcome | Should -Be 'SUCCEEDED'
        # The undo names its kept folder by the second; wait so the next one is named differently.
        Start-Sleep -Milliseconds 1200
        $copy = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $copy.Count | Should -Be 1

        $again = Restore-TpmRebuildKeptFolder -Kept $copy[0] -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles

        $again.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$again.Summary)
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $afterSwitchFolder
        Get-B644bProfileHash $fx | Should -BeExactly $afterSwitchProfile
    }

    It 'after the kept folder is deleted, Rebuild from the 3.07 ZIP switches back, and Rebuild from the ZIP the game was set up from changes no settings' {
        # Mutation: look for the registered program only at the first version's place -> a game that now holds 5.00 cannot be rebuilt or switched back.
        $fx = New-B644bFixture
        $newProgram = Join-Path $fx.Folder 'pm\g7\minecraft\gamedump.exec'
        $oldProgram = Join-Path $fx.Folder 'gamedump.exec'
        $result = Invoke-B644bSwitch -Fixture $fx
        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        $afterSwitchProfile = Get-B644bProfileHash $fx
        # The player deletes the kept 3.07 folder (Rebuild menu, option 3) to free the space.
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        (Remove-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games).Outcome | Should -Be 'SUCCEEDED'
        [IO.File]::WriteAllText((Join-Path $fx.Folder 'pm\g7\minecraft\gamelog.txt'), 'written by the game')

        $same = Invoke-B644bSwitch -Fixture $fx

        $same.ReasonCode | Should -Be 'REBUILT' -Because ([string]$same.Summary)
        Get-B644bProfileHash $fx | Should -BeExactly $afterSwitchProfile
        $script:b644bPick = '3.07'

        $back = Invoke-B644bSwitch -Fixture $fx

        $back.ReasonCode | Should -Be 'VERSION_SWITCHED' -Because ([string]$back.Summary)
        [IO.File]::ReadAllText($oldProgram) | Should -BeExactly 'exec 3.07'
        Test-Path -LiteralPath $newProgram | Should -BeFalse
        Get-B644bProfileValue $fx '/GameProfile/GamePath' | Should -BeExactly $oldProgram
    }

    It 'an undo that cannot save the settings says which part is back and where the safe copy is' {
        # Mutation: report success when only the folder came back -> the game path still points at the 5.00 program of a 3.07 folder.
        $fx = New-B644bFixture
        $result = Invoke-B644bSwitch -Fixture $fx
        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        $afterSwitchProfile = Get-B644bProfileHash $fx
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $folderBefore = Get-B644bTreeDigest $kept[0].Path
        Mock Write-TpmAtomicTextFile { if ([string]$Path -like '*.xml') { throw 'simulated: the settings file is locked' }; & $script:b644bRealWrite @PesterBoundParameters }

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles

        $back.Outcome | Should -Be 'ACTION_REQUIRED'
        $back.ReasonCode | Should -Be 'NEEDS_ATTENTION'
        $back.Summary | Should -Match '^Your old folder is back, but TeknoParrot Manager could not put the game path in TeknoParrot back'
        $back.Summary | Should -Match ([regex]::Escape((Join-Path $fx.Folder 'gamedump.exec')))
        $back.Summary | Should -Match 'A safe copy of your TeknoParrot settings from before is here: '
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $afterSwitchProfile
    }

    It 'an undo whose settings backup fails changes nothing' {
        # Mutation: swap the folders before the backup -> a failed backup leaves a half undone game.
        $fx = New-B644bFixture
        $result = Invoke-B644bSwitch -Fixture $fx
        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        $afterSwitchFolder = Get-B644bTreeDigest $fx.Folder
        $afterSwitchProfile = Get-B644bProfileHash $fx
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        Mock New-TpmVerifiedUserProfilesBackup { throw 'simulated: no room for the backup' }

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games -UserProfilesDir $fx.Profiles

        $back.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $back.Summary | Should -Match '^Nothing was changed'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $afterSwitchFolder
        Get-B644bProfileHash $fx | Should -BeExactly $afterSwitchProfile
        Test-Path -LiteralPath $kept[0].Path | Should -BeTrue
    }

    It 'an undo from a record made before this change (no old game path) works as it always did: folders only, settings untouched' {
        # Mutation: touch the settings on every undo -> a plain rebuild's undo makes a backup and rewrites a file it never changed.
        $fx = New-B644bFixture
        Remove-Item -LiteralPath (Join-Path $fx.Zips ($script:V500 + '.zip')) -Force
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx
        $result = Invoke-B644bSwitch -Fixture $fx
        $result.ReasonCode | Should -Be 'REBUILT' -Because ([string]$result.Summary)
        $kept = @(Get-TpmRebuildKeptFolders -InstallFolder $fx.Games)
        $kept[0].Record.PSObject.Properties['OldGamePath'] | Should -BeNullOrEmpty
        $kept[0].Record.PSObject.Properties['NewGamePath'] | Should -BeNullOrEmpty

        $back = Restore-TpmRebuildKeptFolder -Kept $kept[0] -InstallFolder $fx.Games

        $back.Outcome | Should -Be 'SUCCEEDED'
        $back.Summary | Should -Match '^Your old folder is back\. The rebuilt folder was not deleted\. It is kept here: '
        $back.Summary | Should -Not -Match 'game path'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
        Test-Path -LiteralPath (Join-Path $fx.Profiles 'FullBackup') | Should -BeFalse
    }

    It 'rebuilding several games never switches versions: a ZIP with the program elsewhere is refused and the settings are untouched' {
        # Mutation: pass the switch from the several-games path -> a screen that says "the settings are not changed" changes them.
        $fx = New-B644bFixture
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        $profileBefore = Get-B644bProfileHash $fx
        $game = @(Get-TpmRebuildGames -UserProfilesDir $fx.Profiles -InstallFolder $fx.Games)[0]
        $zip = Get-Item -LiteralPath (Join-Path $fx.Zips ($script:V500 + '.zip'))

        $result = Invoke-TpmRebuildOneGame -Game $game -InstallFolder $fx.Games -ZipSources @($fx.Zips) -SyncStatePath $fx.SyncState -UserProfilesDir $fx.Profiles -Batch -ZipFile $zip

        $result.ReasonCode | Should -Be 'AMBIGUOUS_EXTRACTION_ROOT'
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
        Get-B644bProfileHash $fx | Should -BeExactly $profileBefore
        Test-Path -LiteralPath (Join-Path $fx.Profiles 'FullBackup') | Should -BeFalse
    }

    It 'AutoSync never moves the game path: after a switch, AutoSync with the other version refuses safely and changes nothing' {
        # Mutation: let AutoSync accept a program in another place -> it would replace the 5.00 folder with 3.07 files while the game path still points at 5.00.
        $fx = New-B644bFixture
        $result = Invoke-B644bSwitch -Fixture $fx
        $result.Outcome | Should -Be 'SUCCEEDED' -Because ([string]$result.Summary)
        $afterSwitchFolder = Get-B644bTreeDigest $fx.Folder
        $afterSwitchProfile = Get-B644bProfileHash $fx
        $syncBefore = [IO.File]::ReadAllText($fx.SyncState)

        $sync = Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -DryRun $false -retroBat $false -datIndex (Get-B644bDat) -userProfilesDir $fx.Profiles

        $sync.Synced | Should -Be 0
        $sync.UnsafePathSkipped | Should -Be 1
        @($sync.RefusedNames) | Should -Contain $script:V307
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $afterSwitchFolder
        Get-B644bProfileHash $fx | Should -BeExactly $afterSwitchProfile
        [IO.File]::ReadAllText($fx.SyncState) | Should -BeExactly $syncBefore
    }

    It 'the screen before YES says the game will use the other ZIP, the old version is kept and option 2 puts it back; the result says it is done' {
        # Mutation: keep the old line "The TeknoParrot settings for this game are not changed" on a switch -> the screen says the opposite of what happens.
        $fx = New-B644bFixture

        $result = Invoke-B644bSwitch -Fixture $fx

        $screen = ($script:b644bLines -join "`n")
        $screen | Should -Match 'another version of the game'
        $screen | Should -Match 'The game will use this ZIP instead'
        $screen | Should -Match 'Your old version is kept\. In this menu, option 2 puts it back'
        $screen | Should -Match 'safe copy of your TeknoParrot settings'
        $screen | Should -Not -Match 'settings for this game are not changed'
        $result.Summary | Should -Match 'now uses the other ZIP'
        $result.Summary | Should -Match 'start it from its new place'
        $result.Summary | Should -Match 'old version is kept here'
        $result.Summary | Should -Match 'Option 2 in this menu puts it back'
        $result.Summary | Should -Match 'turned off the game''s own file check so it starts cleanly'
        ([regex]::Matches($result.Summary, 'keeps its old name')).Count | Should -Be 1
    }

    It 'the choice screen marks a ZIP that fails the program check as cannot be used here, and only that one' {
        # Mutation: mark every ZIP, or none -> the player picks a ZIP that fails, or cannot tell which ZIP works.
        $fx = New-B644bFixture
        $bad = [ordered]@{ 'pm/g7/minecraft/gamedump.exec' = 'a'; 'other/gamedump.exec' = 'b' }
        $badName = 'Minecraft Dungeons Arcade (6.00)(2021)[Raw Thrills Linux PC][TP]'
        New-B644bZip -Path (Join-Path $fx.Zips ($badName + '.zip')) -Entries $bad
        $folderBefore = Get-B644bTreeDigest $fx.Folder
        Mock Read-TpmNumberedListChoice { $script:b644bRows = @($Rows); return -1 }

        $result = Invoke-B644bSwitch -Fixture $fx

        $result.Outcome | Should -Be 'NO_OP'
        $script:b644bRows.Count | Should -Be 3
        @($script:b644bRows | Where-Object { $_ -like '*cannot be used here*' }).Count | Should -Be 1
        @($script:b644bRows | Where-Object { $_ -like '*6.00*cannot be used here*' }).Count | Should -Be 1
        @($script:b644bRows | Where-Object { $_ -like '*(5.00)*' -and $_ -notlike '*cannot be used here*' }).Count | Should -Be 1
        @($script:b644bRows | Where-Object { $_ -like '*(3.07)*' -and $_ -notlike '*cannot be used here*' }).Count | Should -Be 1
        Get-B644bTreeDigest $fx.Folder | Should -BeExactly $folderBefore
    }
}

Describe 'B644B: the words about the other version follow the same program check' {
    BeforeEach {
        $script:b644bText = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:b644bText.Add([string]$Text) }
        Mock Write-Host { }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'AutoSync: a second version whose program is in a different place gets the Restore backup pointer, because Rebuild can switch to it' {
        # Mutation: keep the old same-place-only test -> Minecraft, the game this was built for, is told it cannot be switched.
        $fx = New-B644bFixture
        Remove-Item -LiteralPath $fx.Folder -Recurse -Force
        Remove-Item -LiteralPath $fx.ProfilePath -Force

        $sync = Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -DryRun $false -retroBat $false -datIndex (Get-B644bDat) -userProfilesDir $fx.Profiles

        $sync.Synced | Should -Be 1
        $note = (@($sync.FailureNotes) -join "`n")
        $note | Should -Match 'Restore backup and choose 5 \(Rebuild one game from its ZIP\)'
        $note | Should -Not -Match 'cannot switch'
    }

    It 'AutoSync: a second version that fails the program check is told it cannot be switched yet, with no Rebuild pointer' {
        # Mutation: always add the Rebuild pointer -> the player is sent to a Rebuild that refuses the ZIP.
        $fx = New-B644bFixture -Entries500 ([ordered]@{ 'pm/g7/minecraft/gamedump.exec' = 'a'; 'other/gamedump.exec' = 'b' })
        Remove-Item -LiteralPath $fx.Folder -Recurse -Force
        Remove-Item -LiteralPath $fx.ProfilePath -Force

        $sync = Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -DryRun $false -retroBat $false -datIndex (Get-B644bDat) -userProfilesDir $fx.Profiles

        $sync.Synced | Should -Be 1
        $note = (@($sync.FailureNotes) -join "`n")
        $note | Should -Match 'cannot switch this game between versions yet'
        $note | Should -Not -Match 'Rebuild'
        $note | Should -Not -Match 'Restore backup'
    }

    It 'game list: a hidden version that fails the program check is named but gets no Rebuild pointer' {
        # Mutation: always add the Rebuild pointer in Get-TpmOtherVersionHiddenNote.
        $fx = New-B644bFixture -Entries500 ([ordered]@{ 'pm/g7/minecraft/game.bin' = 'a' })

        $null = Select-GamesInteractive -zipSource $fx.Zips -installFolder $fx.Games -datIndex (Get-B644bDat) -userProfilesDir $fx.Profiles

        $lines = @($script:b644bText | Where-Object { $_ -like '*is not shown because*' })
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match 'cannot switch this game between versions yet'
        $lines[0] | Should -Not -Match 'Rebuild'
    }
}
