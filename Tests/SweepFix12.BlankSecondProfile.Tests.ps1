#Requires -Module Pester

# Sweep fix 12 (item F): a second profile the game list names, whose saved profile has a blank GamePath, is not "already registered".
# It gets the game file like a first profile with a blank path does. Tiny made-up profiles, list and game folder under TestDrive.
# What this CANNOT prove: a run against a real library.

BeforeAll {
    $sourcePath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Failed to parse TeknoParrot-Manager.ps1: $($parseErrors -join '; ')" }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionPath = Join-Path $TestDrive 'sweepfix12f-functions.ps1'
    [System.IO.File]::WriteAllText($functionPath, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionPath

    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:RawThrillsPathLimits = @{}
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)
    function Write-Log { param([string]$msg) }
    function Write-Host { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Test-TpmRegistrationLedgerConfigured { return $false }
    function Test-TpmRegistrationLedgerStopped { return $false }
    function Start-TpmRegistrationMapping { param([Parameter(ValueFromRemainingArguments)]$Ignored) return $null }
    function Complete-TpmRegistrationMapping { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Add-TpmRegistrationMappingFailure { param([Parameter(ValueFromRemainingArguments)]$Ignored) }
    function Get-TpmRegisteredProfileFilesWithDiscoveryProgress {
        param([string]$UserProfilesDir, [string]$ProgressLabel, [string]$EnumerationErrorAction)
        return @(Get-ChildItem -LiteralPath $UserProfilesDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)
    }

    $root = Join-Path $TestDrive 'sweepfix12f'
    $gameProfiles = Join-Path $root 'GameProfiles'; $userProfiles = Join-Path $root 'UserProfiles'
    $games = Join-Path $root 'Games'; $tpRoot = Join-Path $root 'TeknoParrot'
    New-Item -ItemType Directory -Path $gameProfiles, $userProfiles, $games, $tpRoot -Force | Out-Null
    $profileSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($pair in @(@('FIRSTP', 'first.exe'), @('SECONDP', 'second.exe'))) {
        [System.IO.File]::WriteAllText((Join-Path $gameProfiles ($pair[0] + '.xml')), ('<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath></GamePath><EmulatorType>Test</EmulatorType><ExecutableName>{0}</ExecutableName></GameProfile>' -f $pair[1]))
        [void]$profileSet.Add($pair[0])
    }
    # The player already has a profile for the second part, but its GamePath is blank.
    [System.IO.File]::WriteAllText((Join-Path $userProfiles 'SECONDP.xml'), '<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath></GamePath><EmulatorType>Test</EmulatorType><ExecutableName>second.exe</ExecutableName></GameProfile>')
    $folder = Join-Path $games 'Two Part Game'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $folder 'first.exe'), 'x')
    [System.IO.File]::WriteAllText((Join-Path $folder 'second.exe'), 'x')
    $datPath = Join-Path $root 'collection.dat'
    [System.IO.File]::WriteAllText($datPath, '<?xml version="1.0"?><datafile><header><name>fixture</name><TPUISchemaVersion>1</TPUISchemaVersion></header><game name="Two Part Game"><description></description><GameProfile>FIRSTP</GameProfile><GameProfile2>SECONDP</GameProfile2><Executable>first.exe</Executable><Executable2></Executable2><TestMenuExecutable></TestMenuExecutable><rom name="x" size="1" crc="00000000"/></game></datafile>', (New-Object System.Text.UTF8Encoding $false))

    $script:sf12fResult = Register-GamesLegacy -userProfilesDir $userProfiles -installFolder $games -profileIndex (Build-ProfileIndex $gameProfiles) -gameProfilesDir $gameProfiles `
        -datIndex (Build-DatIndex $datPath -Quiet) -profileSet $profileSet -DryRun $false -tpRootDir $tpRoot -subFolderMap @{} -BackupState @{ Backup = $null; Done = $true; Error = $null }
    $script:sf12fUserProfiles = $userProfiles
    $script:sf12fFolder = $folder
}

Describe 'A blank second profile gets its game file (sweep fix 12, item F)' {
    It 'registers the second profile instead of counting it as already registered' {
        @($script:sf12fResult.Registered | Where-Object { $_.Code -eq 'SECONDP' }).Count | Should -Be 1
        @($script:sf12fResult.Already) | Should -Not -Contain 'SECONDP'
        (Read-Xml -Path (Join-Path $script:sf12fUserProfiles 'SECONDP.xml')).GameProfile.GamePath | Should -BeExactly (Join-Path $script:sf12fFolder 'second.exe')
    }
}
