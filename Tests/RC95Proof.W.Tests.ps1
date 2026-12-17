#Requires -Module Pester

# RC95PRW (#387): startup-file checks for RPCS3 firmware (PS3UPDAT.PUP, unpacked by "rpcs3.exe --headless --installfw") and Play! arcadedefs.
# Everything is made up under TestDrive. rpcs3.exe is never run: Start-Process is replaced by a stand-in that writes files like the real one
# and reports a crash exit code. Nothing is downloaded.
# What this CANNOT prove: a run with the real emulator, or the real prompt screens. The undo of a finished firmware install (receipt, checks,
# menu text) is covered by the last Describe; it uses fakes only.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95PRW bootstrap could not parse the production script.' }
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'rc95prw-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $progressDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressDirectory 'TpmProgress.psm1') -Force
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
    if ($assignment.Count -ne 1) { throw 'RC95PRW expected exactly one production assignment of $EmulatorBiosRequirements.' }
    $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $script:PupBytes = [System.Text.Encoding]::ASCII.GetBytes('synthetic firmware file, made up for the test ' * 20)
    $script:ZipName = '[EMU] Sony PlayStation 3 Firmware [TP]'

    function New-PrwRoot {
        param([Parameter(Mandatory)][string]$EmulatorType, [Parameter(Mandatory)][string]$Folder, [string]$Program = '', [string]$ExecutableName = '')
        $root = Join-Path $TestDrive ('prw-' + [guid]::NewGuid().ToString('N'))
        $profiles = Join-Path $root 'UserProfiles'
        $emulator = Join-Path $root $Folder
        New-Item -ItemType Directory -Path $profiles, $emulator -Force | Out-Null
        $exeXml = if ($ExecutableName) { '<ExecutableName>' + $ExecutableName + '</ExecutableName>' } else { '' }
        [System.IO.File]::WriteAllText((Join-Path $profiles 'SOMEGAME.xml'), ('<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulatorType>{0}</EmulatorType>{1}<GamePath>C:\Games\game.exe</GamePath></GameProfile>' -f $EmulatorType, $exeXml))
        if ($Program) { [System.IO.File]::WriteAllBytes((Join-Path $emulator $Program), [byte[]]@(77, 90)) }
        return [pscustomobject]@{ Root = $root; Profiles = $profiles; Emulator = $emulator; Flash = (Join-Path $emulator 'dev_flash'); Arcadedefs = (Join-Path $emulator 'arcadedefs') }
    }

    # A collection folder with the player's firmware zip and a Supplementary DAT that lists the PUP with size and every hash.
    function New-PrwCollection {
        $folder = Join-Path $TestDrive ('prw-coll-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $fs = [System.IO.File]::Create((Join-Path $folder ($script:ZipName + '.zip')))
        $za = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            $stream = $za.CreateEntry('PS3UPDAT.PUP').Open()
            try { $stream.Write($script:PupBytes, 0, $script:PupBytes.Length) } finally { $stream.Dispose() }
        } finally { $za.Dispose(); $fs.Dispose() }
        $temp = Join-Path $TestDrive ('prw-hash-' + [guid]::NewGuid().ToString('N') + '.bin')
        [System.IO.File]::WriteAllBytes($temp, $script:PupBytes)
        $rom = '<rom name="PS3UPDAT.PUP" size="{0}" crc="{1}" md5="{2}" sha1="{3}" />' -f $script:PupBytes.Length, (Get-Crc32 -Path $temp).ToLowerInvariant(), (Get-FileHash -LiteralPath $temp -Algorithm MD5).Hash.ToLowerInvariant(), (Get-FileHash -LiteralPath $temp -Algorithm SHA1).Hash.ToLowerInvariant()
        Remove-Item -LiteralPath $temp -Force
        $dat = Join-Path $folder 'Supplementary.dat'
        [System.IO.File]::WriteAllText($dat, ('<?xml version="1.0"?><datafile><game name="{0}">{1}</game></datafile>' -f $script:ZipName, $rom), (New-Object System.Text.UTF8Encoding $false))
        return [pscustomobject]@{ Folder = $folder; Dat = $dat }
    }

    function Get-PrwPlan {
        param([Parameter(Mandatory)]$Fixture, [Parameter(Mandatory)]$Collection)
        $warning = @((Get-CompatibilityWarnings -UserProfilesDir $Fixture.Profiles -TeknoParrotRoot $Fixture.Root).BiosMissing)
        $dat = Get-TpmEmuDatRomSets -SupplementaryDatPath $Collection.Dat
        return [pscustomobject]@{ Warning = $warning; Plan = (Get-TpmPrerequisiteFixPlan -Warning $warning[0] -SearchFolders @($Collection.Folder) -DatRoms $dat -TeknoParrotRoot $Fixture.Root) }
    }
}

Describe 'RC95PRW #387: RPCS3 firmware check' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
        Mock Start-Sleep { }
        $script:prwFiles = 1100
        $script:prwMarker = $true
        # Stand-in for "rpcs3.exe --headless --installfw <file>": writes dev_flash like the real one, then reports a crash exit code.
        Mock Start-Process {
            $script:prwStarts++
            $script:prwArgs = @($ArgumentList)
            $flash = Join-Path $WorkingDirectory 'dev_flash'
            $external = Join-Path $flash 'sys\external'
            New-Item -ItemType Directory -Path $external -Force | Out-Null
            if ($script:prwMarker) { [System.IO.File]::WriteAllText((Join-Path $external 'liblv2.sprx'), 'x') }
            1..$script:prwFiles | ForEach-Object { [System.IO.File]::WriteAllText((Join-Path $flash ('f{0}.bin' -f $_)), 'x') }
            return [pscustomobject]@{ HasExited = -not $script:prwNeverExits; ExitCode = -1073740791; Id = 0 }
        }
        $script:prwStarts = 0
        $script:prwArgs = @()
        $script:prwNeverExits = $false
    }

    It 'asks for 1000 files and gives the emulator 10 minutes' {
        $via = $script:EmulatorBiosRequirements['RPCS3']['InstallVia']
        $via['MinFileCount'] | Should -Be 1000
        $via['MaxMinutes'] | Should -Be 10
    }

    It 'reports a missing marker file, and nothing once it is there' {
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $found = @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing)
        $found.Count | Should -Be 1
        @($found[0].MissingFiles) | Should -Be @('liblv2.sprx')
        $external = Join-Path $fixture.Flash 'sys\external'
        New-Item -ItemType Directory -Path $external -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $external 'liblv2.sprx'), 'x')
        @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing).Count | Should -Be 0
    }

    It 'never fires for a game of another emulator type, even with an RPCS3 folder present' {
        $fixture = New-PrwRoot -EmulatorType 'TeknoModel3' -Folder 'RPCS3'
        @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing | Where-Object { $_.EmulatorType -eq 'RPCS3' }).Count | Should -Be 0
    }

    It 'installs headless and succeeds on the file count and marker even though the emulator crashes as it closes' {
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $found = Get-PrwPlan -Fixture $fixture -Collection (New-PrwCollection)
        $result = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $fixture.Root
        $result.Outcome | Should -Be 'SUCCEEDED'
        $result.Complete | Should -BeTrue
        $script:prwArgs[0] | Should -Be '--headless'
        $script:prwArgs[1] | Should -Be '--installfw'
        (Test-Path -LiteralPath (Join-Path $fixture.Flash 'sys\external\liblv2.sprx')) | Should -BeTrue
    }

    It 'fails with 600 files (below the 1000 floor) and removes the partial dev_flash it created, saying so' {
        $script:prwFiles = 600
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $found = Get-PrwPlan -Fixture $fixture -Collection (New-PrwCollection)
        $result = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $fixture.Root
        $result.Complete | Should -BeFalse
        $result.ReasonCode | Should -Be 'FIRMWARE_INSTALL_INCOMPLETE'
        (Test-Path -LiteralPath $fixture.Flash) | Should -BeFalse
        ($result.Reasons -join ' ') | Should -Match 'half-finished firmware folder that this run created was removed'
    }

    It 'a run that hit the time limit is not a success, even with the file count and marker; the new dev_flash is removed' {
        # Mutation: drop the finished check from the success test -> a run stopped by the time limit reports SUCCEEDED and keeps a half-written firmware folder.
        $script:prwNeverExits = $true
        Mock Stop-Process { }
        $via = $script:EmulatorBiosRequirements['RPCS3']['InstallVia']
        $savedMinutes = $via['MaxMinutes']
        $via['MaxMinutes'] = 0
        try {
            $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
            $found = Get-PrwPlan -Fixture $fixture -Collection (New-PrwCollection)
            $result = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $fixture.Root
        } finally { $via['MaxMinutes'] = $savedMinutes }
        $result.Outcome | Should -Be 'FAILED_AFTER_MUTATION'
        $result.Complete | Should -BeFalse
        $result.ReasonCode | Should -Be 'FIRMWARE_INSTALL_INCOMPLETE'
        ($result.Reasons -join ' ') | Should -Match 'did not finish in time'
        (Test-Path -LiteralPath $fixture.Flash) | Should -BeFalse
    }

    It 'a finished run stays a success when the emulator keeps running; the emulator is stopped' {
        $script:prwNeverExits = $true
        Mock Stop-Process { }
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $found = Get-PrwPlan -Fixture $fixture -Collection (New-PrwCollection)
        $result = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $fixture.Root
        $result.Outcome | Should -Be 'SUCCEEDED'
        $result.ReasonCode | Should -Be 'FIRMWARE_INSTALLED'
        Should -Invoke Stop-Process -Times 1 -Exactly
        (Test-Path -LiteralPath $fixture.Flash) | Should -BeTrue
    }

    It 'fails without the marker file, whatever the file count' {
        $script:prwMarker = $false
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $found = Get-PrwPlan -Fixture $fixture -Collection (New-PrwCollection)
        $result = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $fixture.Root
        $result.Complete | Should -BeFalse
        (Test-Path -LiteralPath $fixture.Flash) | Should -BeFalse
    }

    It 'never writes into a dev_flash that is already there: it starts nothing and keeps the player''s files' {
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        New-Item -ItemType Directory -Path $fixture.Flash -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $fixture.Flash 'mine.txt'), 'the player''s own file')
        $found = Get-PrwPlan -Fixture $fixture -Collection (New-PrwCollection)
        $result = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $fixture.Root
        $result.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $result.ReasonCode | Should -Be 'FIRMWARE_FOLDER_EXISTS'
        $script:prwStarts | Should -Be 0
        [System.IO.File]::ReadAllText((Join-Path $fixture.Flash 'mine.txt')) | Should -Be 'the player''s own file'
        (Test-Path -LiteralPath (Join-Path $fixture.Flash 'f1.bin')) | Should -BeFalse
    }

    It 'changes nothing when the player declines the question' {
        $fixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $collection = New-PrwCollection
        $warning = @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing)
        Mock Read-TpmChoice { 'N' }
        [void](Invoke-TpmPrerequisiteReview -Warnings $warning -TpRoot $fixture.Root -SearchFolders @($collection.Folder) -SupplementaryDatPath $collection.Dat -Interactive)
        $script:prwStarts | Should -Be 0
        (Test-Path -LiteralPath $fixture.Flash) | Should -BeFalse
    }
}

Describe 'RC95PRW #387: Play! arcadedef check' {
    BeforeEach { Mock Write-Log { } }

    It 'reports a Play! game whose arcadedef is missing, and nothing once the file is in place' {
        $fixture = New-PrwRoot -EmulatorType 'Play' -Folder 'Play' -ExecutableName 'akaievo.zip'
        $found = @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing)
        $found.Count | Should -Be 1
        @($found[0].MissingFiles) | Should -Be @('akaievo.arcadedef')
        New-Item -ItemType Directory -Path $fixture.Arcadedefs -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $fixture.Arcadedefs 'akaievo.arcadedef'), 'x')
        @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing).Count | Should -Be 0
    }

    It 'never fires for a game of another emulator type, even with a Play folder present' {
        $fixture = New-PrwRoot -EmulatorType 'TeknoModel3' -Folder 'Play' -ExecutableName 'akaievo.zip'
        @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).BiosMissing | Where-Object { $_.EmulatorType -eq 'Play' }).Count | Should -Be 0
    }
}

Describe 'RC95PRY #387: undo of a finished firmware install' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
        Mock Start-Sleep { }
        $script:prwFiles = 1100
        $script:prwMarker = $true
        Mock Start-Process {
            $flash = Join-Path $WorkingDirectory 'dev_flash'
            $external = Join-Path $flash 'sys\external'
            New-Item -ItemType Directory -Path $external -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $external 'liblv2.sprx'), 'x')
            1..$script:prwFiles | ForEach-Object { [System.IO.File]::WriteAllText((Join-Path $flash ('f{0}.bin' -f $_)), 'x') }
            return [pscustomobject]@{ HasExited = $true; ExitCode = -1073740791; Id = 0 }
        }
        # A finished install, with a second emulator folder and a file of the player's beside it.
        $script:pryFixture = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $script:pryPlay = Join-Path $script:pryFixture.Root 'Play'
        New-Item -ItemType Directory -Path (Join-Path $script:pryPlay 'arcadedefs') -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:pryPlay 'arcadedefs\mine.arcadedef'), 'other emulator')
        [System.IO.File]::WriteAllText((Join-Path $script:pryFixture.Emulator 'config.yml'), 'the player''s own setting')
        $found = Get-PrwPlan -Fixture $script:pryFixture -Collection (New-PrwCollection)
        $script:pryResult = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $script:pryFixture.Root
        $script:pryEntries = @(Get-TpmFirmwareReceipts -TpRoot $script:pryFixture.Root)
    }

    It 'writes a receipt for the folder it made when the install succeeds' {
        $script:pryResult.Outcome | Should -Be 'SUCCEEDED'
        $script:pryEntries.Count | Should -Be 1
        $receipt = $script:pryEntries[0].Receipt
        $receipt.FlashFolder | Should -Be $script:pryFixture.Flash
        $receipt.FileCount | Should -Be 1101
        (Test-TpmFirmwareReceipt -Receipt $receipt -TpRoot $script:pryFixture.Root).Ok | Should -BeTrue
    }

    It 'writes no receipt when the install fails' {
        $script:prwFiles = 20
        $other = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $found = Get-PrwPlan -Fixture $other -Collection (New-PrwCollection)
        $failed = Invoke-TpmPrerequisiteInstall -Plan $found.Plan -TpRoot $other.Root
        $failed.Complete | Should -BeFalse
        @(Get-TpmFirmwareReceipts -TpRoot $other.Root).Count | Should -Be 0
    }

    It 'removes only the dev_flash folder it made and leaves other folders and files alone' {
        $undo = Undo-TpmFirmwareInstall -ReceiptPath $script:pryEntries[0].Path -TpRoot $script:pryFixture.Root
        $undo.Outcome | Should -Be 'SUCCEEDED'
        (Test-Path -LiteralPath $script:pryFixture.Flash) | Should -BeFalse
        (Test-Path -LiteralPath (Join-Path $script:pryFixture.Emulator 'rpcs3.exe')) | Should -BeTrue
        [System.IO.File]::ReadAllText((Join-Path $script:pryFixture.Emulator 'config.yml')) | Should -Be 'the player''s own setting'
        [System.IO.File]::ReadAllText((Join-Path $script:pryPlay 'arcadedefs\mine.arcadedef')) | Should -Be 'other emulator'
        (Test-Path -LiteralPath $script:pryFixture.Profiles) | Should -BeTrue
        @(Get-TpmFirmwareReceipts -TpRoot $script:pryFixture.Root).Count | Should -Be 0
    }

    It 'refuses when the folder was not made by TeknoParrot Manager (its creation time does not match)' {
        (Get-Item -LiteralPath $script:pryFixture.Flash).CreationTimeUtc = [datetime]::UtcNow.AddDays(-30)
        $undo = Undo-TpmFirmwareInstall -ReceiptPath $script:pryEntries[0].Path -TpRoot $script:pryFixture.Root
        $undo.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $undo.ReasonCode | Should -Be 'NOT_CREATED_BY_TPM'
        $undo.Summary | Should -Match 'not made by TeknoParrot Manager'
        (Test-Path -LiteralPath (Join-Path $script:pryFixture.Flash 'f1.bin')) | Should -BeTrue
    }

    It 'refuses when the folder changed after the install (a file added)' {
        [System.IO.File]::WriteAllText((Join-Path $script:pryFixture.Flash 'player-added.txt'), 'x')
        $undo = Undo-TpmFirmwareInstall -ReceiptPath $script:pryEntries[0].Path -TpRoot $script:pryFixture.Root
        $undo.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $undo.ReasonCode | Should -Be 'CHANGED_SINCE'
        (Test-Path -LiteralPath (Join-Path $script:pryFixture.Flash 'player-added.txt')) | Should -BeTrue
    }

    It 'refuses when the receipt is missing' {
        Remove-Item -LiteralPath $script:pryEntries[0].Path -Force
        $undo = Undo-TpmFirmwareInstall -ReceiptPath $script:pryEntries[0].Path -TpRoot $script:pryFixture.Root
        $undo.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $undo.ReasonCode | Should -Be 'RECEIPT_MISSING'
        (Test-Path -LiteralPath (Join-Path $script:pryFixture.Flash 'f1.bin')) | Should -BeTrue
    }

    It 'refuses a stale receipt from another TeknoParrot folder' {
        $other = New-PrwRoot -EmulatorType 'RPCS3' -Folder 'RPCS3' -Program 'rpcs3.exe'
        $undo = Undo-TpmFirmwareInstall -ReceiptPath $script:pryEntries[0].Path -TpRoot $other.Root
        $undo.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $undo.ReasonCode | Should -Be 'RECEIPT_STALE'
        (Test-Path -LiteralPath (Join-Path $script:pryFixture.Flash 'f1.bin')) | Should -BeTrue
    }

    It 'says how many files and about how many MB will go before it asks, and does nothing unless the answer is YES' {
        $script:pryScreen = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmResetRestoreHeader { }
        Mock Write-TpmResetRestoreResult { }
        Mock Write-TpmResetRestoreText { [void]$script:pryScreen.Add([string]$Text) }
        Mock Read-TpmNumberedListChoice { 0 }
        Mock Read-TpmResetRestoreAnswer { 'no' }
        Invoke-TpmFirmwareUndoMenu -TpRoot $script:pryFixture.Root
        ($script:pryScreen -join "`n") | Should -Match '1101 files, about 1 MB, will be removed'
        (Test-Path -LiteralPath (Join-Path $script:pryFixture.Flash 'f1.bin')) | Should -BeTrue
        Mock Read-TpmResetRestoreAnswer { 'YES' }
        Invoke-TpmFirmwareUndoMenu -TpRoot $script:pryFixture.Root
        (Test-Path -LiteralPath $script:pryFixture.Flash) | Should -BeFalse
    }
}
