#Requires -Module Pester

# RC9.7 FXH item H0: the real result of the manual path repair keeps its lists under Mutation (ChangedItems, FailedItems, SkippedItems);
# it has none at its top level. The unresolved games chooser ("Saved by hand: N") and Library Health [M] ("saved N profile(s)") must read
# them from there, or a profile that was saved is counted as 0 and its game stays in the list.
# What a player loses: a game fixed by hand reads "Saved by hand: 0", stays on the unresolved list, and the player fixes it again.
# The result in every test below comes from the real Invoke-LibraryHealthManualPathRepair run on disposable profile folders under $TestDrive.
# Only the questions to the player (file picker, yes/no, which games) are answered by mocks.
# What this CANNOT prove: the real file browser, or how a real console paints the screens.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:fxhAst = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FXH bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'fxh-functions.ps1'
    ($script:fxhAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:DisplayVersion = 'v1.0 RC9.7'
    $script:logPath = Join-Path $TestDrive 'fxh.log'
    $script:logWarnShown = $false
    function Write-Log { param([string]$msg) }

    # The body of the Library Health [M] branch, run once. It sits in the script body (not in a function), so it is cut out of the real script.
    $menuBranch = @($script:fxhAst.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text -like "*`$healthChoice -eq 'M'*"
    }, $true))
    if ($menuBranch.Count -ne 1) { throw 'FXH expected exactly one Library Health [M] branch in the production script.' }
    $script:fxhMenuBranchText = 'foreach ($fxhOnce in 1) ' + $menuBranch[0].Clauses[0].Item2.Extent.Text

    # One game folder with game.exe per code, and one profile per code whose saved path is missing (as in a library that moved).
    # Outside holds a game.exe per code that is NOT inside the games folder, so picking it is refused.
    function New-FxhLibrary {
        param([string[]]$Codes)
        $root = Join-Path $TestDrive ('fxh-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $lib = [ordered]@{ Root = $root; Profiles = (Join-Path $root 'UserProfiles'); Games = (Join-Path $root 'Games'); Exes = @{}; OutsideExes = @{}; ProfilePaths = @{} }
        $outside = Join-Path $root 'Outside'
        foreach ($folder in @($lib.Profiles, $lib.Games, $outside)) { [void][System.IO.Directory]::CreateDirectory($folder) }
        foreach ($code in $Codes) {
            $exe = Join-Path (Join-Path $lib.Games $code) 'game.exe'
            $outsideExe = Join-Path (Join-Path $outside $code) 'game.exe'
            foreach ($file in @($exe, $outsideExe)) {
                [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($file))
                [System.IO.File]::WriteAllText($file, 'game')
            }
            $profilePath = Join-Path $lib.Profiles ($code + '.xml')
            [System.IO.File]::WriteAllText($profilePath, '<GameProfile><GamePath>C:\missing\game.exe</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>')
            $lib.Exes[$code] = $exe
            $lib.OutsideExes[$code] = $outsideExe
            $lib.ProfilePaths[$code] = $profilePath
        }
        return [pscustomobject]$lib
    }
    function New-FxhUnresolvedRow {
        param([string]$Code)
        return [pscustomobject]@{ Code = $Code; Status = 'not-found'; PreviousPath = 'C:\missing\game.exe'; Reason = 'the game file was not found'; Exe = 'game.exe'; Platform = 'TeknoParrot' }
    }
}

Describe 'The real manual repair result keeps its lists under Mutation' {
    It 'has no lists at its top level, so a reader must use Mutation (this is the shape the two screens are written against)' {
        $script:fxhSaid = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:fxhSaid.Add([string]$msg) }
        Mock Write-Host { [void]$script:fxhSaid.Add([string]($Object -join ' ')) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-TpmYesNo { 'Y' }
        $lib = New-FxhLibrary -Codes @('AGAME')
        $script:fxhLib = $lib
        Mock Read-PathWithBrowse { $script:fxhLib.Exes['AGAME'] }

        $result = Invoke-LibraryHealthManualPathRepair -UserProfilesDir $lib.Profiles -GamesInstallFolder $lib.Games -BrokenGames @('AGAME')

        $result.Outcome | Should -BeExactly 'SUCCEEDED' -Because ($script:fxhSaid -join ' / ')
        @($result.Mutation.ChangedItems) | Should -Be @('AGAME')
        $result.PSObject.Properties.Name | Should -Not -Contain 'ChangedItems'
        $result.PSObject.Properties.Name | Should -Not -Contain 'FailedItems'
        $result.PSObject.Properties.Name | Should -Not -Contain 'SkippedItems'
    }
}

Describe 'Fix in the unresolved games chooser counts what was really saved' {
    BeforeEach {
        $script:fxhSaid = New-Object System.Collections.Generic.List[string]
        Mock Write-Log {}
        Mock Write-Host { [void]$script:fxhSaid.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:fxhSaid.Add([string]$Text) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-TpmYesNo { 'Y' }
        # F (Fix) first; whatever is asked after that is S (Skip), so a game that is still listed ends the loop instead of hanging it.
        $script:fxhChoices = New-Object 'System.Collections.Generic.Queue[string]'
        $script:fxhChoices.Enqueue('F')
        Mock Read-TpmChoice { if ($script:fxhChoices.Count -gt 0) { $script:fxhChoices.Dequeue() } else { 'S' } }
        Mock Read-HostSafe { 'A' }
        $script:TpmSessionSkippedGames = $null
    }

    It 'a profile saved by hand is counted ("Saved by hand: 1 game."), is returned as fixed, and the game leaves the list' {
        # Mutation: read ChangedItems from the top of the result (where the real result has none) -> "Saved by hand: 0", Fixed empty, the list is shown again.
        $lib = New-FxhLibrary -Codes @('AGAME')
        $script:fxhLib = $lib
        Mock Read-PathWithBrowse { $script:fxhLib.Exes['AGAME'] }

        $options = Invoke-TpmUnresolvedGameOptions -Reports @(New-FxhUnresolvedRow 'AGAME') -UserProfilesDir $lib.Profiles -GamesInstallFolder $lib.Games -Interactive

        @($options.Fixed) | Should -Be @('AGAME') -Because ($script:fxhSaid -join ' / ')
        $script:fxhSaid | Should -Contain '  Saved by hand: 1 game.'
        @($script:fxhSaid | Where-Object { $_ -like '*Could not save*' }) | Should -BeNullOrEmpty
        (Read-Xml -Path $lib.ProfilePaths['AGAME']).GameProfile.GamePath | Should -Be ([System.IO.Path]::GetFullPath($lib.Exes['AGAME']))
        Should -Invoke Read-TpmChoice -Times 1 -Exactly
    }

    It 'with one game saved and one refused it says which one was not saved, and only the refused one stays listed' {
        # Mutation: read FailedItems from the top of the result -> the refused game is not named (or an empty "Could not save:" line is printed).
        $lib = New-FxhLibrary -Codes @('AGAME', 'BGAME')
        $script:fxhLib = $lib
        Mock Read-PathWithBrowse { if ([string]$Prompt -match 'AGAME') { $script:fxhLib.Exes['AGAME'] } else { $script:fxhLib.OutsideExes['BGAME'] } }

        $options = Invoke-TpmUnresolvedGameOptions -Reports @((New-FxhUnresolvedRow 'AGAME'), (New-FxhUnresolvedRow 'BGAME')) -UserProfilesDir $lib.Profiles -GamesInstallFolder $lib.Games -Interactive

        @($options.Fixed) | Should -Be @('AGAME')
        @($options.Skipped) | Should -Be @('BGAME')
        @($script:fxhSaid | Where-Object { $_ -eq '  Saved by hand: 1 game.' }).Count | Should -Be 1
        @($script:fxhSaid | Where-Object { $_ -eq '  Could not save: BGAME' }).Count | Should -Be 1
        Should -Invoke Read-TpmChoice -Times 2 -Exactly
    }

    It 'when the player picks nothing it says 0 and keeps the game listed' {
        $lib = New-FxhLibrary -Codes @('AGAME')
        Mock Read-PathWithBrowse { '' }

        $options = Invoke-TpmUnresolvedGameOptions -Reports @(New-FxhUnresolvedRow 'AGAME') -UserProfilesDir $lib.Profiles -GamesInstallFolder $lib.Games -Interactive

        @($options.Fixed).Count | Should -Be 0
        @($options.Skipped) | Should -Be @('AGAME')
        @($script:fxhSaid | Where-Object { $_ -eq '  Saved by hand: 0 games.' }).Count | Should -Be 1
        @($script:fxhSaid | Where-Object { $_ -like '*Could not save*' }).Count | Should -Be 0
    }
}

Describe 'Library Health [M] counts what was really saved' {
    BeforeEach {
        $script:fxhSaid = New-Object System.Collections.Generic.List[string]
        Mock Write-Log {}
        Mock Write-Host { [void]$script:fxhSaid.Add([string]($Object -join ' ')) }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-TpmYesNo { 'Y' }
        Mock Read-HostSafe { '' }
    }

    It 'says how many profiles were saved, which game was left alone and which one could not be saved' {
        # Mutation: read ChangedItems / SkippedItems / FailedItems from the top of the result -> "saved 0 profile(s)" and neither game is named.
        $lib = New-FxhLibrary -Codes @('AGAME', 'BGAME', 'CGAME')
        $script:fxhLib = $lib
        # A is saved, B is left alone (Enter at the file picker), C is refused (its file is outside the games folder).
        Mock Read-PathWithBrowse {
            if ([string]$Prompt -match 'AGAME') { $script:fxhLib.Exes['AGAME'] }
            elseif ([string]$Prompt -match 'BGAME') { '' }
            else { $script:fxhLib.OutsideExes['CGAME'] }
        }
        $userProfilesDir = $lib.Profiles
        $gamesInstallFolder = $lib.Games
        $gameProfilesDir = Join-Path $lib.Root 'GameProfiles'
        $healthResult = [pscustomobject]@{ Broken = @('AGAME', 'BGAME', 'CGAME') }
        $datIndex = @{}
        $profileSet = $null

        & ([scriptblock]::Create($script:fxhMenuBranchText))

        @($script:fxhSaid | Where-Object { $_ -eq '  Some path repairs were saved and some were not.' }).Count | Should -Be 1
        ($script:fxhSaid -join ' ') | Should -Not -Match 'PARTIAL_APPLIED|NO_OP|SUCCEEDED|outcome:' -Because 'the raw outcome code is for the log only'
        @($script:fxhSaid | Where-Object { $_ -eq '  Manual path repair saved 1 profile(s).' }).Count | Should -Be 1
        @($script:fxhSaid | Where-Object { $_ -eq '  Left unchanged: BGAME' }).Count | Should -Be 1
        @($script:fxhSaid | Where-Object { $_ -eq '  Could not save: CGAME' }).Count | Should -Be 1
        (Read-Xml -Path $lib.ProfilePaths['AGAME']).GameProfile.GamePath | Should -Be ([System.IO.Path]::GetFullPath($lib.Exes['AGAME']))
    }

    It 'says "saved 0" and names nothing when the player leaves every game unchanged' {
        $lib = New-FxhLibrary -Codes @('AGAME')
        Mock Read-PathWithBrowse { '' }
        $userProfilesDir = $lib.Profiles
        $gamesInstallFolder = $lib.Games
        $gameProfilesDir = Join-Path $lib.Root 'GameProfiles'
        $healthResult = [pscustomobject]@{ Broken = @('AGAME') }
        $datIndex = @{}
        $profileSet = $null

        & ([scriptblock]::Create($script:fxhMenuBranchText))

        @($script:fxhSaid | Where-Object { $_ -eq '  No path was changed.' }).Count | Should -Be 1
        ($script:fxhSaid -join ' ') | Should -Not -Match 'PARTIAL_APPLIED|NO_OP|SUCCEEDED|outcome:' -Because 'the raw outcome code is for the log only'
        @($script:fxhSaid | Where-Object { $_ -eq '  Manual path repair saved 0 profile(s).' }).Count | Should -Be 1
        @($script:fxhSaid | Where-Object { $_ -eq '  Left unchanged: AGAME' }).Count | Should -Be 1
        @($script:fxhSaid | Where-Object { $_ -like '*Could not save*' }).Count | Should -Be 0
    }
}
