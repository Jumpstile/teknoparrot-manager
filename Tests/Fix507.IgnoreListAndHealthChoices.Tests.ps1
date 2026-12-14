#Requires -Module Pester

# Issue 507: the Ignore list can be seen and turned back on one game at a time, the Library health check knows the list, the Fix / Remove /
# Skip / Ignore choices are there too, and Details tell the player what a game is (profile, platform, the file it needs, version unknown).
# Real folders under $TestDrive; a drive letter that does not exist on this PC stands for the old drive.
# What this CANNOT prove: a run against a real library or how a real console paints the screens.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX507 bootstrap could not parse the production script.' }
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'fix507-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    function Write-Log { param([string]$msg, [switch]$NoEcho) }

    $script:f507Old = @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', 'P', 'O', 'N', 'M' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) }) | Select-Object -First 1
    if (-not $script:f507Old) { throw 'FIX507 needs one unused drive letter.' }

    function New-F507Game {
        param([string]$Code, [string]$GamePath, [string]$Extra = '')
        [System.IO.File]::WriteAllText((Join-Path $script:f507Profiles ($Code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath>{1}</GameProfile>' -f [System.Security.SecurityElement]::Escape($GamePath), $Extra))
    }
    function New-F507GameFile {
        param([string]$Relative)
        $path = Join-Path $script:f507Games $Relative
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
        [System.IO.File]::WriteAllText($path, 'game')
        return $path
    }
}

Describe 'Ignore list, Library health and the per-game choices (issue 507)' {
    BeforeEach {
        Mock Write-Log {}
        $script:f507Said = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:f507Said.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:f507Said.Add([string]$Text) }
        Mock Write-TpmCompactExtractionProgress {}
        $script:f507Root = Join-Path $TestDrive ('h-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:f507Profiles = Join-Path $script:f507Root 'UserProfiles'
        $script:f507Games = Join-Path $script:f507Root 'Games'
        foreach ($folder in @($script:f507Profiles, $script:f507Games, (Join-Path $script:f507Root 'GameProfiles'))) { [void][System.IO.Directory]::CreateDirectory($folder) }
        $script:TpmOwnedLayout = Get-TpmOwnedLayout -TeknoParrotRoot $script:f507Root
        [void][System.IO.Directory]::CreateDirectory($script:TpmOwnedLayout.State)
        $script:TpmValidatedGameList = $null
        $script:TpmSessionSkippedGames = $null
        $script:tpRoot = $script:f507Root
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = 'NVIDIA'; Name = 'Test GPU' } }
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        $script:PostgresServiceName = 'FIX507-test-service-must-never-exist'
        $script:PostgresBinDir = Join-Path $script:f507Root 'pgsql'
        $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
        $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
    }
    AfterEach { $script:TpmOwnedLayout = $null; $script:TpmValidatedGameList = $null; $script:TpmSessionSkippedGames = $null }

    It 'the health check does not list an ignored game with a missing file as broken, counts it, names it in the summary and offers G' {
        New-F507Game -Code 'Hidden' -GamePath (Join-Path $script:f507Games 'Hidden\missing.exe')
        New-F507Game -Code 'Lost' -GamePath (Join-Path $script:f507Games 'Lost\missing.exe')
        New-F507Game -Code 'Ready' -GamePath (New-F507GameFile 'Ready\game.exe')
        Set-TpmIgnoredGames -Codes @('Hidden')
        $hiddenBefore = [System.IO.File]::ReadAllBytes((Join-Path $script:f507Profiles 'Hidden.xml'))

        $result = Invoke-LibraryHealthCheck -UserProfilesDir $script:f507Profiles -TpRoot $script:f507Root

        @($result.Broken) | Should -Be @('Lost')
        @($result.Ignored) | Should -Be @('Hidden')
        @($result.PathProblemDetails | ForEach-Object Code) | Should -Be @('Lost')
        @($result.Valid) | Should -Be @('Ready')
        (@(Get-TpmLibraryHealthSummaryLines -Result $result -Rows @(Get-TpmLibraryHealthRows -Result $result)) | ForEach-Object { $_.Text }) | Should -Contain '1 game on your Ignore list. They were not checked. Press G to see them or turn them back on.'
        # [R] and [M] work on the broken games only (the list the repair choices use is Broken plus drive games).
        @(@($result.Broken) + @($result.DriveUnavailable)) | Should -Not -Contain 'Hidden'
        [System.IO.File]::ReadAllBytes((Join-Path $script:f507Profiles 'Hidden.xml')) | Should -Be $hiddenBefore

        $script:f507Said.Clear()
        Mock Read-TpmChoice { 'B' }
        (Show-LibraryHealthNextActions -Result $result) | Should -BeExactly 'B'
        $script:f507Said | Should -Contain '[G] Games you ignored (1)'
        $script:f507Said | Should -Contain '[I] Choose for each game: fix, remove, skip or ignore'
        Should -Invoke Read-TpmChoice -ParameterFilter { $Choices -contains 'G' -and $Choices -contains 'I' -and $Prompt -eq '  Choose R, M, S, I, G, D, or B' } -Times 1 -Exactly
    }

    It 'does not show the G key or its line when the game check was not complete' {
        # Mutation: print the [G] line whenever games are ignored -> the menu shows a key it then refuses ("Invalid choice").
        New-F507Game -Code 'Hidden' -GamePath (Join-Path $script:f507Games 'Hidden\missing.exe')
        New-F507Game -Code 'Ready' -GamePath (New-F507GameFile 'Ready\game.exe')
        Set-TpmIgnoredGames -Codes @('Hidden')
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $script:f507Profiles -TpRoot $script:f507Root
        $result.DiscoveryComplete = $false
        $script:f507Said.Clear()
        Mock Read-TpmChoice { 'B' }
        (Show-LibraryHealthNextActions -Result $result) | Should -BeExactly 'B'
        $script:f507Said | Should -Not -Contain '[G] Games you ignored (1)'
        Should -Invoke Read-TpmChoice -ParameterFilter { $Choices -notcontains 'G' } -Times 1 -Exactly
    }

    It 'without an Ignore list the health menus keep their old keys and show no G line' {
        New-F507Game -Code 'Lost' -GamePath (Join-Path $script:f507Games 'Lost\missing.exe')
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $script:f507Profiles -TpRoot $script:f507Root
        @($result.Ignored).Count | Should -Be 0
        Mock Read-TpmChoice { 'B' }
        [void](Show-LibraryHealthNextActions -Result $result)
        @($script:f507Said | Where-Object { $_ -like '`[G`]*' }).Count | Should -Be 0
        Should -Invoke Read-TpmChoice -ParameterFilter { $Choices -notcontains 'G' } -Times 1 -Exactly
    }

    It 'when every game is on the Ignore list the health view says so, not "No games found"' {
        New-F507Game -Code 'Only' -GamePath (Join-Path $script:f507Games 'Only\missing.exe')
        Set-TpmIgnoredGames -Codes @('Only')

        $result = Invoke-LibraryHealthCheck -UserProfilesDir $script:f507Profiles -TpRoot $script:f507Root

        [int]$result.Registered | Should -Be 0
        @($result.Ignored) | Should -Be @('Only')
        $rows = @(Get-TpmLibraryHealthRows -Result $result)
        @($rows | ForEach-Object { $_.Text }) | Should -Contain 'Not checked - every game is on your Ignore list'
        @($rows | ForEach-Object { $_.Text }) | Should -Not -Contain 'No games found'
        (@(Get-TpmLibraryHealthSummaryLines -Result $result -Rows $rows) | ForEach-Object { $_.Text }) | Should -Contain '1 game on your Ignore list. They were not checked. Press G to see them or turn them back on.'
    }

    It 'the review turns one of three games back on, keeps the other two, and the next checked list takes the returned game in' {
        foreach ($code in @('One', 'Two', 'Three')) { New-F507Game -Code $code -GamePath (New-F507GameFile ($code + '\game.exe')) }
        Set-TpmIgnoredGames -Codes @('One', 'Two', 'Three')
        Mock Read-HostSafe { '2' }

        $back = @(Invoke-TpmIgnoredGamesReview -UserProfilesDir $script:f507Profiles)

        $back | Should -Be @('Three')   # the list is shown sorted: One, Three, Two
        @(Get-TpmIgnoredGames | Sort-Object) | Should -Be @('One', 'Two')
        $list = Set-TpmValidatedGameList -UserProfilesDir $script:f507Profiles
        @($list.Eligible) | Should -Be @('Three')
        $script:f507Said | Should -Contain '1 game back on. They are checked again from the next step.'
    }

    It 'Enter keeps every ignored game, A brings them all back, and a game that is no longer registered can come back too' {
        New-F507Game -Code 'Here' -GamePath (New-F507GameFile 'Here\game.exe')
        Set-TpmIgnoredGames -Codes @('Here', 'Gone')
        Mock Read-HostSafe { '' }
        @(Invoke-TpmIgnoredGamesReview -UserProfilesDir $script:f507Profiles).Count | Should -Be 0
        @(Get-TpmIgnoredGames | Sort-Object) | Should -Be @('Gone', 'Here')
        $script:f507Said | Should -Contain 'Nothing was changed.'
        @($script:f507Said | Where-Object { $_ -like '*Gone (no longer in TeknoParrot)*' }).Count | Should -Be 1

        Mock Read-HostSafe { 'A' }
        @(Invoke-TpmIgnoredGamesReview -UserProfilesDir $script:f507Profiles | Sort-Object) | Should -Be @('Gone', 'Here')
        @(Get-TpmIgnoredGames).Count | Should -Be 0
    }

    It 'turning a game back on rebuilds a checked list that exists, so a step takes it in at once' {
        New-F507Game -Code 'Back' -GamePath (New-F507GameFile 'Back\game.exe')
        Set-TpmIgnoredGames -Codes @('Back')
        [void](Set-TpmValidatedGameList -UserProfilesDir $script:f507Profiles)
        $script:TpmValidatedGameList.Excluded['Back'].Reason | Should -BeExactly 'ignored'
        Mock Read-HostSafe { 'A' }

        [void](Invoke-TpmIgnoredGamesReview -UserProfilesDir $script:f507Profiles)

        @($script:TpmValidatedGameList.Eligible) | Should -Be @('Back')
    }

    It 'Library health [I], then Remove on a game whose drive is not connected: backup made, registration gone, game files untouched' {
        $keptFile = New-F507GameFile 'Lost Game (Other Version)\game.exe'
        New-F507Game -Code 'Lost' -GamePath ($script:f507Old + ':\Games\Lost Game\game.exe') -Extra '<ExecutableName>game.exe</ExecutableName><EmulationProfile>TeknoParrot</EmulationProfile>'
        New-F507Game -Code 'Ready' -GamePath (New-F507GameFile 'Ready\game.exe')
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $script:f507Profiles -TpRoot $script:f507Root
        @($result.DriveUnavailable) | Should -Be @('Lost')
        $reports = @(Get-TpmHealthUnresolvedReports -Result $result -UserProfilesDir $script:f507Profiles)
        $reports.Count | Should -Be 1
        $reports[0].Status | Should -BeExactly 'drive-unavailable'
        $reports[0].Exe | Should -BeExactly 'game.exe'
        $reports[0].Platform | Should -BeExactly 'TeknoParrot'
        Mock Read-TpmChoice { 'R' }
        Mock Read-HostSafe { 'A' }
        Mock Read-TpmYesNo { 'Y' }

        $options = Invoke-TpmUnresolvedGameOptions -Reports $reports -UserProfilesDir $script:f507Profiles -GamesInstallFolder $script:f507Games -Interactive

        @($options.Removed) | Should -Be @('Lost')
        Test-Path -LiteralPath (Join-Path $script:f507Profiles 'Lost.xml') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:f507Profiles 'Ready.xml') | Should -BeTrue
        Test-Path -LiteralPath $keptFile | Should -BeTrue
        @(Get-ChildItem -LiteralPath (Join-Path $script:f507Profiles 'FullBackup') -Recurse -Filter 'Lost.xml' -File).Count | Should -Be 1
    }

    It 'Remove keeps a registration whose game file came back while the backup was being made' {
        # Mutation: no check right before the delete -> a game that works again loses its registration.
        $gameFile = Join-Path $script:f507Games 'Back\game.exe'
        New-F507Game -Code 'Back' -GamePath $gameFile
        $script:f507Reconnect = $gameFile
        Mock New-TpmVerifiedUserProfilesBackup {
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($script:f507Reconnect))
            [System.IO.File]::WriteAllText($script:f507Reconnect, 'game')
            [pscustomobject]@{ Verified = $true; Path = 'backup' }
        }

        $result = Remove-TpmGameRegistrations -UserProfilesDir $script:f507Profiles -Codes @('Back')

        @($result.Removed).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:f507Profiles 'Back.xml') | Should -BeTrue
        @($result.Failed | ForEach-Object { $_.Reason }) -join ' ' | Should -Match 'came back'
    }

    It 'Details give the profile, platform and the file the game needs, and say "unknown" when the folder name has no version' {
        $report = [pscustomobject]@{ Code = 'Tekken7FR'; Status = 'not-found'; PreviousPath = 'Q:\Games\Tekken 7 Fated Retribution\TekkenGame-Win64-Shipping.exe'; Reason = 'the game file was not found'; Exe = 'TekkenGame-Win64-Shipping.exe'; Platform = 'TeknoParrot' }

        $lines = @(Get-TpmRepairDetailBlocks -Reports @($report) | ForEach-Object { $_.Lines })

        $lines | Should -Contain '  Profile: Tekken7FR   Platform: TeknoParrot   Game file it needs: TekkenGame-Win64-Shipping.exe'
        $lines | Should -Contain '  Version: unknown (the saved folder name does not say which version)'
    }

    It 'Details do not say "unknown" for a version the saved folder name carries' {
        $report = [pscustomobject]@{ Code = 'Tekken7FR'; Status = 'not-found'; PreviousPath = 'Q:\Games\Tekken 7 Fated Retribution (1.06.00) (2016)\TekkenGame-Win64-Shipping.exe'; Reason = 'the game file was not found'; Exe = 'TekkenGame-Win64-Shipping.exe'; Platform = 'TeknoParrot' }

        @(Get-TpmRepairDetailBlocks -Reports @($report) | ForEach-Object { $_.Lines }) | Should -Not -Contain '  Version: unknown (the saved folder name does not say which version)'
    }

    It 'Details do not say "unknown" for a game the repair has just fixed' {
        $report = [pscustomobject]@{ Code = 'Tekken7FR'; Status = 'fixed'; PreviousPath = 'Q:\Games\Tekken 7 Fated Retribution\TekkenGame-Win64-Shipping.exe'; NewPath = 'G:\Games\Tekken 7 Fated Retribution\TekkenGame-Win64-Shipping.exe'; Exe = 'TekkenGame-Win64-Shipping.exe'; Platform = 'TeknoParrot' }

        @(Get-TpmRepairDetailBlocks -Reports @($report) | ForEach-Object { $_.Lines }) | Should -Not -Contain '  Version: unknown (the saved folder name does not say which version)'
    }

    It 'the repair puts the profile platform on each report it makes' {
        $new = New-F507GameFile 'Moved\Game One\game.exe'
        [System.IO.File]::WriteAllText((Join-Path $script:f507Profiles 'GameOne.xml'), ('<GameProfile><GamePath>{0}:\Old\Game One\game.exe</GamePath><ExecutableName>game.exe</ExecutableName><EmulationProfile>TestPlatform</EmulationProfile></GameProfile>' -f $script:f507Old))

        $reports = @((Repair-GamePaths -userProfilesDir $script:f507Profiles -installFolder $script:f507Games -profileIndex @{ 'game.exe' = @('GameOne') } -DryRun:$true).Reports)

        $reports.Count | Should -Be 1
        $reports[0].Platform | Should -BeExactly 'TestPlatform'
        $reports[0].Exe | Should -BeExactly 'game.exe'
    }

    It 'an Ignore list file that cannot be read is left as it is: adding or turning back on a game is refused with a plain message' {
        # Who loses: a player whose IgnoredGames.json has a typo (a missing bracket) and who ignores one more game; the old list was replaced by one game.
        # Mutation: read the list without -Strict in Set-TpmIgnoredGames -> the damaged file is replaced and its entries are lost.
        Set-TpmIgnoredGames -Codes @('Old1', 'Old2')
        $listPath = Get-TpmIgnoredGamesPath
        [System.IO.File]::WriteAllText($listPath, '{ "Schema": 1, "Games": [ "Old1", "Old2"')
        $damaged = [System.IO.File]::ReadAllBytes($listPath)

        { Set-TpmIgnoredGames -Codes @('New1') } | Should -Throw '*could not be read, so it was left as it is*'
        { Set-TpmIgnoredGames -Codes @('Old1') -Remove } | Should -Throw '*could not be read, so it was left as it is*'

        [System.IO.File]::ReadAllBytes($listPath) | Should -Be $damaged
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $listPath) -Filter 'IgnoredGames*' -File).Count | Should -Be 1
    }

    It 'Ignore in the unresolved games list on a damaged Ignore list says no game was ignored and keeps the file' {
        Set-TpmIgnoredGames -Codes @('Old1')
        $listPath = Get-TpmIgnoredGamesPath
        [System.IO.File]::WriteAllText($listPath, '{ "Games": [ "Old1"')
        $damaged = [System.IO.File]::ReadAllBytes($listPath)
        $row = [pscustomobject]@{ Code = 'Broken'; Status = 'not-found'; PreviousPath = ($script:f507Old + ':\Games\Broken\game.exe'); Reason = 'the game file was not found'; Exe = 'game.exe'; Platform = 'TeknoParrot' }
        $script:f507Choices = New-Object 'System.Collections.Generic.Queue[string]'
        $script:f507Choices.Enqueue('I')
        $script:f507Choices.Enqueue('S')
        Mock Read-TpmChoice { $script:f507Choices.Dequeue() }
        Mock Read-HostSafe { 'A' }
        $script:f507Logged = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:f507Logged.Add([string]$msg) }

        $options = Invoke-TpmUnresolvedGameOptions -Reports @($row) -UserProfilesDir $script:f507Profiles -GamesInstallFolder $script:f507Games -Interactive

        @($options.Ignored).Count | Should -Be 0
        # The screen says it in plain words; the reason is in the log only.
        @($script:f507Said | Where-Object { $_ -eq 'The ignore list could not be saved, so no game was ignored.' }).Count | Should -Be 1
        @($script:f507Said | Where-Object { $_ -like '*could not be read, so it was left as it is*' }).Count | Should -Be 0
        @($script:f507Logged | Where-Object { $_ -like '*the list was not saved*could not be read, so it was left as it is*' }).Count | Should -Be 1
        [System.IO.File]::ReadAllBytes($listPath) | Should -Be $damaged
    }

    It 'an Ignore list file with nothing in it (0 bytes) is an empty list, not a damaged one: a game can still be ignored' {
        # Who loses: a player whose IgnoredGames.json was cut to 0 bytes (a crash or a full disk while it was saved) and who then could not ignore any game.
        # Mutation: make Get-TpmIgnoredGames -Strict throw for empty text -> Set-TpmIgnoredGames refuses and the player has to find and delete the file.
        Set-TpmIgnoredGames -Codes @('Old1')
        $listPath = Get-TpmIgnoredGamesPath
        [System.IO.File]::WriteAllBytes($listPath, [byte[]]@())

        @(Get-TpmIgnoredGames -Strict).Count | Should -Be 0
        Set-TpmIgnoredGames -Codes @('New1')

        @(Get-TpmIgnoredGames -Strict) | Should -Be @('New1')
    }

    It 'an Ignore list file that is valid JSON but not a list TeknoParrot Manager made (a bare list, {}, Games that is not a list of game codes) is left as it is, and a list it made still works' {
        # Who loses: a player whose IgnoredGames.json holds their own list as a bare list ["Old1","Old2"] (or {"Games":"Old1"}) and who ignores one more game; the old games were dropped without a word.
        # Mutation: remove the shape check in Get-TpmIgnoredGames -Strict -> the file is replaced and Old1 and Old2 are lost.
        Set-TpmIgnoredGames -Codes @('Old1')
        $listPath = Get-TpmIgnoredGamesPath
        foreach ($content in @('[ "Old1", "Old2" ]', '{}', '{ "Codes": [ "Old1" ] }', '"Old1"', '{ "Games": "Old1" }', '{ "Games": null }', '{ "Games": { "a": 1 } }', '{ "Games": [ "Old1", 2 ] }', '[ { "Games": [ "Old1" ] } ]')) {
            [System.IO.File]::WriteAllText($listPath, $content)
            $before = [System.IO.File]::ReadAllBytes($listPath)
            { Set-TpmIgnoredGames -Codes @('New1') } | Should -Throw '*could not be read, so it was left as it is*' -Because $content
            [System.IO.File]::ReadAllBytes($listPath) | Should -Be $before -Because $content
        }
        [System.IO.File]::WriteAllText($listPath, '{ "Schema": 1, "Games": [] }')
        Set-TpmIgnoredGames -Codes @('New1')
        @(Get-TpmIgnoredGames -Strict) | Should -Be @('New1')
    }

    It 'a readable list keeps its games when another one is added, and a missing list file is created' {
        Set-TpmIgnoredGames -Codes @('Old1')
        Set-TpmIgnoredGames -Codes @('New1')
        @(Get-TpmIgnoredGames | Sort-Object) | Should -Be @('New1', 'Old1')
        Remove-Item -LiteralPath (Get-TpmIgnoredGamesPath) -Force
        Set-TpmIgnoredGames -Codes @('Fresh1')
        @(Get-TpmIgnoredGames) | Should -Be @('Fresh1')
    }
}
