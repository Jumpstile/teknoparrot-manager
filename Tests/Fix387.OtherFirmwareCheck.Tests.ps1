#Requires -Module Pester

# Issue 387 (regression only): the startup-file check used to cover only PCSX2x6 and Chihiro. On this branch the table also covers
# RPCS3 firmware (marker liblv2.sprx) and Play! (per-game arcadedef). This pins what the user sees: a game on RPCS3
# whose firmware is missing is reported (not shown as ready), and is not reported once the firmware marker file is there.
# Synthetic files only, under TestDrive. Mutation: remove the RPCS3 entry from the table -> the first test fails.

BeforeAll {
    $script:F387ProductionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $source = [System.IO.File]::ReadAllText($script:F387ProductionPath)
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX387 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-fix387-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][System.IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    $script:F387Ast = $ast
    $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
    if ($assignment.Count -ne 1) { throw 'FIX387 tests expected exactly one production assignment of $EmulatorBiosRequirements.' }
    $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:ScriptVersion = 'test'
    $script:tpRoot = $null

    function New-F387Root {
        param([string[]]$Games = @('Tekken6'))
        $root = Join-Path $TestDrive ('f387-' + [guid]::NewGuid().ToString('N'))
        $profiles = Join-Path $root 'UserProfiles'
        New-Item -ItemType Directory -Path $profiles -Force | Out-Null
        foreach ($game in $Games) {
            [System.IO.File]::WriteAllText((Join-Path $profiles ($game + '.xml')), '<?xml version="1.0" encoding="utf-8"?><GameProfile><EmulatorType>RPCS3</EmulatorType><GamePath>C:\Games\game.exe</GamePath></GameProfile>')
        }
        New-Item -ItemType Directory -Path (Join-Path $root 'RPCS3') -Force | Out-Null
        return [pscustomobject]@{ Root = $root; Profiles = $profiles; Rpcs3 = (Join-Path $root 'RPCS3') }
    }
}

Describe 'The startup-file check covers more than PCSX2x6 and Chihiro (issue 387)' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
    }

    It 'knows PCSX2x6, Chihiro, RPCS3 and Play!' {
        foreach ($type in @('Pcsx2x6', 'cxbxr', 'RPCS3', 'Play')) {
            $script:EmulatorBiosRequirements.ContainsKey($type) | Should -BeTrue -Because $type
        }
    }

    It 'reports an RPCS3 game whose firmware is missing, naming the game and the missing file' {
        $fixture = New-F387Root -Games @('Tekken6', 'ttt2')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        $found = @($result.BiosMissing)
        $found.Count | Should -Be 1
        $found[0].EmulatorType | Should -Be 'RPCS3'
        @($found[0].MissingFiles) | Should -Be @('liblv2.sprx')
        @($found[0].AffectedGames) | Should -Be @('Tekken6', 'ttt2')
        $found[0].ExpectedDir | Should -Be (Join-Path $fixture.Rpcs3 'dev_flash\sys\external')
        $result.StartupFilesLine | Should -BeNullOrEmpty
    }

    It 'does not report the game once the firmware marker file is in place' {
        $fixture = New-F387Root
        $dir = Join-Path $fixture.Rpcs3 'dev_flash\sys\external'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $dir 'liblv2.sprx') -Force | Out-Null
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        @($result.BiosMissing).Count | Should -Be 0
        $result.StartupFilesLine | Should -Be 'Startup files for your games that need them: all there (1 ready).'
    }

    It 'counts ready games and names Sega Chihiro only when it is the only ready kind' {
        $fixture = New-F387Root -Games @('Tekken6', 'ttt2')
        $chi = Join-Path $fixture.Root 'cxbxr'
        $chiFiles = Join-Path $chi 'TeknoParrot\EmuMediaBoard\Chihiro'
        $pcsxFiles = Join-Path $fixture.Root 'pcsx2x6\TeknoParrot\bios'
        $rpcsFiles = Join-Path $fixture.Rpcs3 'dev_flash\sys\external'
        [void][System.IO.Directory]::CreateDirectory($chiFiles)
        [void][System.IO.Directory]::CreateDirectory($pcsxFiles)
        [void][System.IO.Directory]::CreateDirectory($rpcsFiles)
        foreach ($name in @('ic10_g24lc64.bin', 'pc20_g24lc64.bin', 'ic11_24lc024.bin')) {
            [System.IO.File]::WriteAllText((Join-Path $chiFiles $name), 'fixture')
        }
        foreach ($name in @('r27v1602f.7d', 'r27v1602f.8g')) {
            [System.IO.File]::WriteAllText((Join-Path $pcsxFiles $name), 'fixture')
        }
        [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $chiFiles) 'fpr21042_m29w160et.bin'), 'fixture')
        [System.IO.File]::WriteAllText((Join-Path $rpcsFiles 'liblv2.sprx'), 'fixture')
        [System.IO.File]::WriteAllText((Join-Path $fixture.Profiles 'ExampleChi.xml'), '<GameProfile><EmulatorType>TeknoChi</EmulatorType><GamePath>C:\Games\game.exe</GamePath></GameProfile>')
        [System.IO.File]::WriteAllText((Join-Path $fixture.Profiles 'ExamplePcsx.xml'), '<GameProfile><EmulatorType>Pcsx2x6</EmulatorType><GamePath>C:\Games\game.exe</GamePath></GameProfile>')

        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        $result.StartupFilesLine | Should -Be 'Startup files for your games that need them: all there (4 ready).'

        Remove-Item -LiteralPath (Join-Path $rpcsFiles 'liblv2.sprx')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        # A kind that is still missing (RPCS3) means the line must not say "all there" for the games that need them.
        $result.StartupFilesLine | Should -BeNullOrEmpty
        $result.BiosMissing.EmulatorType | Should -Be 'RPCS3'
        $result.BiosMissing.MissingFiles | Should -Be 'liblv2.sprx'

        Remove-Item -LiteralPath (Join-Path $pcsxFiles 'r27v1602f.7d')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        # Chihiro is the only kind with all its files, but two other kinds are missing: no "all there" line, not even the Chihiro one (issue 616).
        $result.StartupFilesLine | Should -BeNullOrEmpty
        $result.BiosMissing.Count | Should -Be 2
    }

    It 'does not say all startup files are there while another kind is missing (sweep fix 12, item G)' {
        $fixture = New-F387Root -Games @('Tekken6')
        $pcsxFiles = Join-Path $fixture.Root 'pcsx2x6\TeknoParrot\bios'
        [void][System.IO.Directory]::CreateDirectory($pcsxFiles)
        foreach ($name in @('r27v1602f.7d', 'r27v1602f.8g')) { [System.IO.File]::WriteAllText((Join-Path $pcsxFiles $name), 'fixture') }
        [System.IO.File]::WriteAllText((Join-Path $fixture.Profiles 'ExamplePcsx.xml'), '<GameProfile><EmulatorType>Pcsx2x6</EmulatorType><GamePath>C:\Games\game.exe</GamePath></GameProfile>')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        @($result.BiosMissing).Count | Should -Be 1
        $result.StartupFilesLine | Should -BeNullOrEmpty
    }

    It 'does not say Sega Chihiro startup files are all there while another kind is missing (issue 616)' {
        # The Chihiro files are all there. The one RPCS3 game has no firmware.
        $fixture = New-F387Root -Games @('Tekken6')
        $chiFiles = Join-Path $fixture.Root 'cxbxr\TeknoParrot\EmuMediaBoard\Chihiro'
        [void][System.IO.Directory]::CreateDirectory($chiFiles)
        foreach ($name in @('ic10_g24lc64.bin', 'pc20_g24lc64.bin', 'ic11_24lc024.bin')) { [System.IO.File]::WriteAllText((Join-Path $chiFiles $name), 'fixture') }
        [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $chiFiles) 'fpr21042_m29w160et.bin'), 'fixture')
        [System.IO.File]::WriteAllText((Join-Path $fixture.Profiles 'ExampleChi.xml'), '<GameProfile><EmulatorType>TeknoChi</EmulatorType><GamePath>C:\Games\game.exe</GamePath></GameProfile>')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        @($result.BiosMissing).Count | Should -Be 1
        $result.StartupFilesLine | Should -BeNullOrEmpty
        # With only Chihiro games left and nothing missing, the Chihiro line is true.
        Remove-Item -LiteralPath (Join-Path $fixture.Profiles 'Tekken6.xml')
        $result = Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root
        @($result.BiosMissing).Count | Should -Be 0
        $result.StartupFilesLine | Should -Be 'Startup files for your Sega Chihiro games: all there.'
    }

    It 'wants the iDmacDrv32.dll that the BlazBlue Chronophantasma repair puts in, not the one the 2.03 files ship (BB1)' {
        $assignment = @($script:F387Ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$FileVersionPins' })
        $assignment.Count | Should -Be 1
        $script:FileVersionPins = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
        try {
            $fixture = New-F387Root -Games @()
            $gameDir = Join-Path $fixture.Root 'game'
            [void][System.IO.Directory]::CreateDirectory($gameDir)
            [System.IO.File]::WriteAllText((Join-Path $gameDir 'game.exe'), 'x')
            [System.IO.File]::WriteAllText((Join-Path $gameDir 'iDmacDrv32.dll'), 'x')
            [System.IO.File]::WriteAllText((Join-Path $fixture.Profiles 'BBCP.xml'), ('<GameProfile><EmulatorType>Lindbergh</EmulatorType><GamePath>' + (Join-Path $gameDir 'game.exe') + '</GamePath></GameProfile>'))
            Mock Get-Crc32 { 'F1FF8CC9' }
            @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).DllMismatch).Count | Should -Be 0
            Mock Get-Crc32 { 'BCB0E7FE' }
            $bad = @((Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).DllMismatch)
            $bad.Count | Should -Be 1
            $bad[0].Code | Should -Be 'BBCP'
            $bad[0].Required | Should -Be 'F1FF8CC9'
        } finally { $script:FileVersionPins = @{} }
    }

    It 'says nothing when no games are registered' {
        $fixture = New-F387Root -Games @()
        (Get-CompatibilityWarnings -UserProfilesDir $fixture.Profiles -TeknoParrotRoot $fixture.Root).StartupFilesLine | Should -BeNullOrEmpty
    }
}
