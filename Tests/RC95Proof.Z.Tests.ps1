#Requires -Module Pester

# Issue 352: a game in the list whose profile TeknoParrot does not have (the player's TeknoParrot is too old) must be skipped
# quietly: not a failure, nothing written for it, counted and listed by name, and the words must say "update TeknoParrot",
# never blame the player's account, subscription or archive, and never say the game is broken.
# The test builds a fake install with one game that has a profile and one that does not, and runs the real registration.
# What this CANNOT prove: how the real console paints the screen.

BeforeAll {
    $sourcePath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Failed to parse TeknoParrot-Manager.ps1: $($parseErrors -join '; ')" }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionPath = Join-Path $TestDrive 'rc95-functions.ps1'
    [System.IO.File]::WriteAllText($functionPath, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionPath

    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:RawThrillsPathLimits = @{}
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)
    $script:rc95Log = New-Object System.Collections.Generic.List[string]
    function Write-Log { param([string]$msg) [void]$script:rc95Log.Add($msg) }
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

    $root = Join-Path $TestDrive 'rc95'
    $gameProfiles = Join-Path $root 'GameProfiles'; $userProfiles = Join-Path $root 'UserProfiles'
    $games = Join-Path $root 'Games'; $tpRoot = Join-Path $root 'TeknoParrot'
    New-Item -ItemType Directory -Path $gameProfiles, $userProfiles, $games, $tpRoot -Force | Out-Null
    # Only the first game has a profile template in this fake TeknoParrot.
    [System.IO.File]::WriteAllText((Join-Path $gameProfiles 'HaveTpl.xml'), '<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath></GamePath><EmulatorType>TeknoParrot</EmulatorType><ExecutableName>havegame.exe</ExecutableName></GameProfile>')
    $profileSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    [void]$profileSet.Add('HaveTpl')
    # Two profiles share one game file name, so the folder below is told apart by the list, which names a profile TeknoParrot does not have.
    foreach ($shared in @('ShareAlpha', 'ShareBeta')) {
        [System.IO.File]::WriteAllText((Join-Path $gameProfiles ($shared + '.xml')), '<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath></GamePath><EmulatorType>TeknoParrot</EmulatorType><ExecutableName>shared.exe</ExecutableName></GameProfile>')
        [void]$profileSet.Add($shared)
    }
    $dat = '<?xml version="1.0"?><datafile><header><name>fixture</name><TPUISchemaVersion>1</TPUISchemaVersion></header>' +
        '<game name="Have Template Game"><description></description><GameProfile>HaveTpl</GameProfile><GameProfile2></GameProfile2><Executable>havegame.exe</Executable><Executable2></Executable2><TestMenuExecutable></TestMenuExecutable><rom name="x" size="1" crc="00000000"/></game>' +
        '<game name="Brand New Missing Game"><description></description><GameProfile>NoTplYet</GameProfile><GameProfile2></GameProfile2><Executable>newgame.exe</Executable><Executable2></Executable2><TestMenuExecutable></TestMenuExecutable><rom name="x" size="1" crc="00000000"/></game>' +
        '<game name="Zebra Unknown Title"><description></description><GameProfile>NoTplShared</GameProfile><GameProfile2></GameProfile2><Executable>shared.exe</Executable><Executable2></Executable2><TestMenuExecutable></TestMenuExecutable><rom name="x" size="1" crc="00000000"/></game>' +
        '</datafile>'
    $datPath = Join-Path $root 'collection.dat'
    [System.IO.File]::WriteAllText($datPath, $dat, (New-Object System.Text.UTF8Encoding $false))
    foreach ($pair in @(@('Have Template Game', 'havegame.exe'), @('Brand New Missing Game', 'newgame.exe'), @('Zebra Unknown Title', 'shared.exe'))) {
        $dir = Join-Path $games $pair[0]
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $dir $pair[1]), 'x')
    }

    $profileIndex = Build-ProfileIndex $gameProfiles
    $datIndex = Build-DatIndex $datPath -Quiet
    $script:rc95Result = Register-GamesLegacy -userProfilesDir $userProfiles -installFolder $games -profileIndex $profileIndex -gameProfilesDir $gameProfiles `
        -datIndex $datIndex -profileSet $profileSet -DryRun $false -tpRootDir $tpRoot -subFolderMap @{} -BackupState @{ Backup = $null; Done = $true; Error = $null }
    $script:rc95Root = $root
    $script:rc95Games = $games
    $script:rc95UserProfiles = $userProfiles
    $script:rc95GameProfiles = $gameProfiles
    $script:rc95BadWords = '(?i)subscription|account|archive is|broken|corrupt|damaged'
}

Describe 'A game whose profile is not in the installed TeknoParrot is skipped with a plain reason (issue 352)' {
    It 'registers the game that has a profile and counts it' {
        @($script:rc95Result.Registered).Count | Should -Be 1
        @($script:rc95Result.Registered | Where-Object { ([string]$_.GamePath).StartsWith((Join-Path $script:rc95Games 'Have Template Game') + '\') }).Count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $script:rc95UserProfiles 'HaveTpl.xml') | Should -BeTrue
    }

    It 'skips the games without a profile: listed by name, counted, not a failure, not a manual-registration item' {
        @($script:rc95Result.Unmatched).Count | Should -Be 2
        # Same when the game file name is shared by several profiles and the list names the missing one.
        $script:rc95Result.Unmatched | Should -Contain 'Zebra Unknown Title'
        $script:rc95Result.Unmatched | Should -Contain 'Brand New Missing Game'
        @($script:rc95Result.MutationRecords.Failures).Count | Should -Be 0
        @($script:rc95Result.Ambiguous).Count | Should -Be 0
    }

    It 'writes nothing for the skipped game: no profile, no other file, and its folder is untouched' {
        @(Get-ChildItem -LiteralPath $script:rc95UserProfiles -Recurse -File | ForEach-Object Name) -join ',' | Should -BeExactly 'HaveTpl.xml'
        @(Get-ChildItem -LiteralPath $script:rc95GameProfiles -File | ForEach-Object Name | Sort-Object) -join ',' | Should -BeExactly 'HaveTpl.xml,ShareAlpha.xml,ShareBeta.xml'
        @(Get-ChildItem -LiteralPath (Join-Path $script:rc95Games 'Zebra Unknown Title') -Recurse -File | ForEach-Object Name) -join ',' | Should -BeExactly 'shared.exe'
        @(Get-ChildItem -LiteralPath (Join-Path $script:rc95Root 'TeknoParrot') -Recurse -File).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath (Join-Path $script:rc95Games 'Brand New Missing Game') -Recurse -File | ForEach-Object Name) -join ',' | Should -BeExactly 'newgame.exe'
    }

    It 'logs the skip with the profile code and the game name' {
        $line = @($script:rc95Log | Where-Object { $_ -like '*NoTplYet*' -and $_ -like '*Brand New Missing Game*' })
        $line.Count | Should -BeGreaterThan 0
        $line[0] | Should -Match 'not in TeknoParrot'
        @($script:rc95Log | Where-Object { $_ -like '*NoTplShared*' -and $_ -like '*Zebra Unknown Title*' -and $_ -like '*not in TeknoParrot*' }).Count | Should -BeGreaterThan 0
    }

    It 'shows the count on the result screen without blaming the player or calling the game broken' {
        $recap = Get-TpmRegistrationRecap -NewlyRegistered 1 -NotInTeknoParrot @($script:rc95Result.Unmatched).Count -ThumbnailsRequested $false
        $recap.Needs | Should -Contain '2 game folders were not recognized by TeknoParrot.'
        (($recap.Needs + $recap.Done) -join ' ') | Should -Not -Match $script:rc95BadWords
    }

    It 'lists the game by name in the saved action list and tells the player to update TeknoParrot' {
        $text = New-TpmActionRequiredReportText -Result $script:rc95Result
        $text | Should -Match 'Brand New Missing Game'
        $text | Should -Match 'Zebra Unknown Title'
        $text | Should -Match 'TeknoParrot is up to date'
        $text | Should -Not -Match $script:rc95BadWords
    }
}
