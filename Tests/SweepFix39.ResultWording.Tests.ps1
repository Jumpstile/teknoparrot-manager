#Requires -Module Pester
# Sweep fix 39: result wording that told the player something untrue, on the ReShade, dgVoodoo2, BepInEx and Action Required screens
# (the items of the fix 21 review, brought onto the current code).
# These tests drive the real product functions with synthetic files in $TestDrive; nothing touches TeknoParrot, LaunchBox, the registry,
# services or the network. Each It names the product change that makes it fail.
# What this CANNOT prove: how a real console paints the rows, and the menu bodies that call these functions. The one line that lives in
# top-level script code (the Action Required preview line) is checked in the parsed script itself.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:sf39Ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SWEEPFIX39 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'sf39-functions.ps1'
    ($script:sf39Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'sf39.log'
    $script:logWarnShown = $false

    function New-Sf39Root {
        param([string]$Name)
        $root = Join-Path $TestDrive ($Name + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($root)
        return $root
    }
    # Everything printed, as one string with white space collapsed (a sentence that wrapped over several rows reads as one sentence).
    function Get-Sf39Text {
        param($Rows)
        return ((@($Rows | ForEach-Object { ([string]$_).Trim() }) -join ' ') -replace '\s+', ' ')
    }
    # The result of a ReShade run with 10 games chosen: 8 ready at the first check, 6 set up, one kept by the player, one really skipped.
    function New-Sf39ReShadeResult {
        $selected = @(1..10 | ForEach-Object { 'Game{0:D3}' -f $_ })
        return [pscustomobject]@{
            SelectedItems = $selected; ChangedItems = @($selected | Select-Object -First 6); SkippedItems = @(); FailedItems = @()
            Deployed = 6; Errors = 0; ErrorCount = 0; KeptPrevious = 1
            ReadyAtCheck = 8; DeclinedItems = @()
            DroppedAfterCheck = @(
                [pscustomobject]@{ Game = 'Alpha Racer'; Id = 'Game007'; Kind = 'Kept'; Reason = 'You chose to keep the look this game already had.' }
                [pscustomobject]@{ Game = 'Beta Shooter'; Id = 'Game008'; Kind = 'Skipped'; Reason = 'saved game executable was not found' }
            )
        }
    }
    # A game folder with one game file and one profile that points at it (dgVoodoo2 fixtures).
    function Add-Sf39DgGame {
        param([string]$Code, [string]$Text)
        $game = Join-Path $script:sf39Fixture $Code
        [void][System.IO.Directory]::CreateDirectory($game)
        $exe = Join-Path $game 'game.exe'
        [System.IO.File]::WriteAllText($exe, $Text)
        [System.IO.File]::WriteAllText((Join-Path $script:sf39DgProfiles ($Code + '.xml')), ('<GameProfile><GamePath>' + [System.Security.SecurityElement]::Escape($exe) + '</GamePath></GameProfile>'))
        return $exe
    }
    # A Games folder for BepInEx. A game file that starts with ELF bytes is a Linux-style file: its 32-bit or 64-bit type cannot be read.
    function New-Sf39BepLibrary {
        $root = New-Sf39Root 'bep'
        $library = [pscustomobject]@{ Root = $root; Profiles = (Join-Path $root 'UserProfiles'); Games = (Join-Path $root 'Games'); Cache = (Join-Path $root 'BepCache') }
        foreach ($folder in @($library.Profiles, $library.Games)) { [void][System.IO.Directory]::CreateDirectory($folder) }
        return $library
    }
    function Add-Sf39BepGame {
        param($Library, [string]$Code, [string]$Label, [string]$FileName, [switch]$WithBepInEx, [switch]$FolderOnly, [switch]$ShimOnly)
        $dir = Join-Path $Library.Games $Code
        [void][System.IO.Directory]::CreateDirectory($dir)
        $exe = Join-Path $dir $FileName
        [System.IO.File]::WriteAllBytes($exe, ([byte[]](0x7F, 0x45, 0x4C, 0x46) + (New-Object byte[] 96)))
        if ($WithBepInEx) {
            [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'BepInEx\core'))
            [System.IO.File]::WriteAllText((Join-Path $dir 'BepInEx\core\BepInEx.dll'), 'fixture')
        }
        # A broken install: the BepInEx folder is there but its core file is not.
        if ($FolderOnly) { [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'BepInEx')) }
        # A left-over shim: winhttp.dll is there but there is no BepInEx folder.
        if ($ShimOnly) { [System.IO.File]::WriteAllText((Join-Path $dir 'winhttp.dll'), 'fixture') }
        [System.IO.File]::WriteAllText((Join-Path $Library.Profiles ($Code + '.xml')), ('<GameProfile><GameNameInternal>{0}</GameNameInternal><GamePath>{1}</GamePath></GameProfile>' -f $Label, [System.Security.SecurityElement]::Escape($exe)))
    }
}

Describe 'ReShade result: games the player chose to keep' {
    BeforeEach {
        $script:sf39Root = New-Sf39Root 'reshade'
        $script:sf39Profiles = Join-Path $script:sf39Root 'UserProfiles'
        $script:sf39GameDir = Join-Path $script:sf39Root 'GameA'
        [void](New-Item -ItemType Directory -Path $script:sf39Profiles, $script:sf39GameDir -Force)
        $script:sf39Exe = Join-Path $script:sf39GameDir 'GameA.exe'
        [IO.File]::WriteAllText($script:sf39Exe, 'game')
        # GameA and GameC share one game file. Both already have another look from TeknoParrot Manager.
        foreach ($code in @('GameA', 'GameC')) {
            [IO.File]::WriteAllText((Join-Path $script:sf39Profiles ($code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f $script:sf39Exe))
        }
        $script:sf39Dll = Join-Path $script:sf39Root 'ReShade64.dll'
        [IO.File]::WriteAllText($script:sf39Dll, 'fixture-64')
        $script:TpmOwnedLayout = [pscustomobject]@{ Assets = (Join-Path $script:sf39Root 'Assets') }
        $script:sf39Answers = New-Object 'System.Collections.Generic.Queue[string]'
        $script:sf39Rows = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf39Rows.Add([string]$Object) }
        $script:sf39Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:sf39Log.Add($msg) }
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Get-TpmConsoleMetrics { [pscustomobject]@{ Width = 120; Left = 0; Top = 0; Height = 40; BufferWidth = 120; BufferHeight = 300 } }
        Mock Test-TpmNoReparsePath { $true }
        Mock Test-ReShadeDllSignature { [pscustomobject]@{ Status = 'UnknownError'; Signer = '(none)'; Thumbprint = ('C3' * 20) } }
        Mock Invoke-ReShadeUpdateIfAvailable { param($SourceDll, $InstalledVersion) [pscustomobject]@{ Updated = $false; SourceDll = $SourceDll } }
        Mock Read-TpmReShadeState { [pscustomobject]@{ Favorites = @() } }
        Mock Get-TpmReShadeHdrGate { [pscustomobject]@{ State = 'HIDDEN'; Visible = $false; Enabled = $false; Reason = 'test'; Fingerprint = '' } }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Show-TpmReShadeProfileGalleryWindow { [pscustomobject]@{ Available = $false; Reason = 'fixture' } }
        Mock Close-TpmReShadeProfileGallerySession {}
        Mock Read-TpmReShadeTerminalProfile { [pscustomobject]@{ Cancelled = $false; SelectedProfile = (Get-TpmReShadeProfile -ProfileId 'Original'); PreviewSession = $null } }
        Mock Read-TpmChoice {
            if ($script:sf39Answers.Count -eq 0) { throw ('unexpected extra question: ' + $Prompt) }
            return $script:sf39Answers.Dequeue()
        }
        Mock Read-HostSafe { return '' }
        Mock Select-RegisteredGamesInteractive { @(@('GameA', 'GameC') | ForEach-Object { Get-Item -LiteralPath (Join-Path $script:sf39Profiles ($_ + '.xml')) }) }
        Mock Get-TpmReShadeChooserOptions {
            [pscustomobject]@{
                Restore = [pscustomobject]@{ Found = $true; Valid = $true; Profile = [pscustomobject]@{ ProfileId = 'EarlierLook'; FriendlyName = 'Earlier Look' } }
                Remembered = [pscustomobject]@{ Found = $false; Valid = $false }
            }
        }
        Mock Get-TpmReShadeProfileOwnershipPath { Join-Path $script:sf39Root ($GameId + '.ownership.json') }
        Mock Get-ReShadeTargetInfo { [pscustomobject]@{ TargetDir = $script:sf39GameDir; DllName = 'dxgi.dll'; ApiDetected = $true } }
        Mock Get-ExeArchitecture { 'x64' }
        Mock Test-TpmGameMutationPath { [pscustomobject]@{ Valid = $true; ReasonCode = $null; Reason = 'valid'; ResolvedPath = $script:sf39Exe; GameDirectory = $script:sf39GameDir } }
        Mock Get-TpmReShadeOwnershipClassification { [pscustomobject]@{ Status = 'NoReShadePresent'; Detail = 'fixture' } }
        Mock Install-TpmReShadeProfileDeployment { throw 'fixture: nothing may be installed for a game the player chose to keep' }
    }
    AfterEach { $script:TpmOwnedLayout = $null }

    It 'says the games the player chose to keep kept their look, not that they were skipped at the last check' {
        # Mutation: record a kept game as "Skipped" in DroppedAfterCheck again -> the result says it was skipped at the last check, right before installing, for a choice the player made.
        foreach ($answer in @('Y', 'K', 'B')) { $script:sf39Answers.Enqueue($answer) }
        $result = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf39Profiles -SourceDll $script:sf39Dll
        Should -Invoke Install-TpmReShadeProfileDeployment -Times 0 -Exactly
        $result.Deployed | Should -Be 0
        $result.KeptPrevious | Should -Be 2
        (@($result.DroppedAfterCheck | ForEach-Object { [string]$_.Kind }) -join ',') | Should -BeExactly 'Kept,Kept'
        $script:sf39Rows.Clear()
        $null = Show-TpmReShadeSetupResult -Result $result
        $plain = Get-Sf39Text -Rows $script:sf39Rows
        $plain | Should -Match ([regex]::Escape('Of the 2 ready, 0 were set up, 2 kept the look you chose before.'))
        $plain | Should -Not -Match 'skipped at the last check'
        $plain | Should -Not -Match 'did not finish'
        (@(Get-TpmReShadeBulkDetailBlocks -Result $result | ForEach-Object { $_.Heading }) -join '|') | Should -Not -Match 'Skipped at the last check'
        (@($result.SummaryDetails) -join "`n") | Should -Not -Match 'Skipped at the last check'
        ($script:sf39Log -join "`n") | Should -Match 'ReShade: GameA kept as you chose'
        ($script:sf39Log -join "`n") | Should -Not -Match 'GameA.*skipped at the last check'
    }

    It 'still names a game that was really skipped at the last check, next to a game that was kept' {
        # Mutation: treat every game left out after the first check as kept (or as skipped) -> a real skip loses its name and reason, or a kept game is named as skipped.
        $result = New-Sf39ReShadeResult
        $text = (@(Get-TpmReShadeLastCheckRows -Result $result)) -join "`n"
        $text | Should -Match ([regex]::Escape('First check, before you confirmed: 8 ready, 2 left out.'))
        $text | Should -Match ([regex]::Escape('Of the 8 ready, 6 were set up and 1 were skipped at the last check, right before installing, 1 kept the look you chose before.'))
        $text | Should -Match ([regex]::Escape('- Beta Shooter: saved game executable was not found'))
        $text | Should -Not -Match ([regex]::Escape('Alpha Racer'))
        $details = @(Get-TpmReShadeBulkDetailBlocks -Result $result | Where-Object { $_.Heading -like 'Skipped at the last check*' })
        $details.Count | Should -Be 1
        $details[0].Heading | Should -BeExactly 'Skipped at the last check (1)'
        (@($details[0].Lines) -join '|') | Should -BeExactly 'Beta Shooter: saved game executable was not found'
    }

    It 'does not call a game "kept" when it was protected at the last check, even though the player chose to keep it' {
        # Mutation: decide "kept" from the player's choice alone (the K list) instead of from what the run did -> a game with ReShade files that TeknoParrot Manager did not install is reported as kept, and its protection is lost.
        $script:sf39OwnershipCalls = 0
        # The check before the questions (one call per game) finds no ReShade files. At the last check (calls 3 and 4) the first game has files that are not TeknoParrot Manager's.
        Mock Get-TpmReShadeOwnershipClassification {
            $script:sf39OwnershipCalls++
            if ($script:sf39OwnershipCalls -eq 3) { return [pscustomobject]@{ Status = 'UnknownUserOwnedConflict'; Detail = 'fixture: ReShade files that are not TeknoParrot Manager''s' } }
            return [pscustomobject]@{ Status = 'NoReShadePresent'; Detail = 'fixture' }
        }
        foreach ($answer in @('Y', 'K')) { $script:sf39Answers.Enqueue($answer) }
        $result = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf39Profiles -SourceDll $script:sf39Dll
        $script:sf39OwnershipCalls | Should -Be 4
        (@($result.DroppedAfterCheck | ForEach-Object { '{0}={1}' -f $_.Id, $_.Kind }) -join ',') | Should -BeExactly 'GameA=Protected,GameC=Kept'
        $result.Protected | Should -Be 1
        $result.KeptPrevious | Should -Be 1
    }
}

Describe 'dgVoodoo2 setup: a run that only skipped games' {
    BeforeEach {
        $script:sf39Fixture = New-Sf39Root 'dg'
        $script:sf39DgProfiles = Join-Path $script:sf39Fixture 'UserProfiles'
        $script:sf39DgSource = Join-Path $script:sf39Fixture 'Source'
        [void][System.IO.Directory]::CreateDirectory($script:sf39DgProfiles)
        [void][System.IO.Directory]::CreateDirectory($script:sf39DgSource)
        [System.IO.File]::WriteAllText((Join-Path $script:sf39DgSource 'D3D8.dll'), 'source D3D8 fixture')
        $script:TpmOwnedLayout = [pscustomobject]@{ Assets = (Join-Path $script:sf39Fixture 'Assets') }
        [void][System.IO.Directory]::CreateDirectory($script:TpmOwnedLayout.Assets)
        $script:sf39OldTemp = $env:TEMP
        $env:TEMP = $script:sf39Fixture
        $script:sf39Host = New-Object System.Collections.Generic.List[object]
        Mock Write-Host { [void]$script:sf39Host.Add([pscustomobject]@{ Text = [string]($Object -join ' '); Color = [string]$ForegroundColor }) }
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'A' }
        Mock Get-ConsoleContentWidth { return 120 }
    }
    AfterEach {
        $env:TEMP = $script:sf39OldTemp
        $script:TpmOwnedLayout = $null
    }

    It 'shows no red error and counts no error when it skipped a game and tried nothing' {
        # Mutation: take the "transaction did not complete" branch for a preflight that only skipped games -> a red ERROR line and Errors = 1 for a run where nothing was tried and nothing failed.
        [void](Add-Sf39DgGame -Code 'GLIDEGAME' -Text 'inert fixture: glide2x.dll')
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf39DgProfiles -SourceDir $script:sf39DgSource
        $result.Succeeded | Should -BeFalse
        $result.Reason | Should -BeExactly 'PREFLIGHT_INCOMPLETE'
        $result.Skipped | Should -Be 1
        $result.Errors | Should -Be 0
        @($script:sf39Host | Where-Object { $_.Color -eq 'Red' -or $_.Text -match 'ERROR' }).Count | Should -Be 0
        $view = Get-TpmDgVoodoo2ResultView -Result $result
        $view.Status | Should -BeExactly 'Attention'
        (@($view.Needs) -join ' ') | Should -Match ([regex]::Escape('1 game skipped (GLIDEGAME).'))
        # Mutation: treat a skipped-only run as a failure again -> menu 6 says "partial or blocked" and tells the player to doubt a rollback.
        $guidance = Get-DgVoodoo2FailureGuidance -Result $result
        $guidance.SkippedOnly | Should -BeTrue
        $guidance.DataSafety | Should -BeExactly 'Nothing was changed.'
    }

    It 'still shows the red error and counts it when the files could not be copied' {
        # Mutation: hide the error for every run that is not a clean success -> a real copy failure looks like a quiet skip.
        [void](Add-Sf39DgGame -Code 'D3D8GAME' -Text 'inert fixture: d3d8.dll')
        Mock Copy-Item { throw 'Injected staging copy failure' } -ParameterFilter { $Destination -like '*payload*' }
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf39DgProfiles -SourceDir $script:sf39DgSource
        $result.Succeeded | Should -BeFalse
        $result.Errors | Should -BeGreaterThan 0
        @($script:sf39Host | Where-Object { $_.Color -eq 'Red' -and $_.Text -match 'dgVoodoo2 file transaction did not complete' }).Count | Should -Be 1
        (Get-DgVoodoo2FailureGuidance -Result $result).SkippedOnly | Should -BeFalse
        (Get-DgVoodoo2FailureGuidance -Result $result).DataSafety | Should -Match 'do not assume failed operations were rolled back'
    }

    # Mutation: call any PREFLIGHT_INCOMPLETE run "nothing changed" -> a run that already copied files is called harmless, and an unfinished file step is not doubted.
    It 'keeps the careful failure for a run that copied a file, and for the run that could not check any game' {
        $copied = [pscustomobject]@{ Reason = 'PREFLIGHT_INCOMPLETE'; Errors = 0; Deployed = 1; MissingDevice = 0; MissingPath = 0; FailedDetails = @(); TransactionResult = [pscustomobject]@{ ProductState = 'INTENDED' } }
        (Get-DgVoodoo2FailureGuidance -Result $copied).SkippedOnly | Should -BeFalse
        (Get-DgVoodoo2FailureGuidance -Result $copied).DataSafety | Should -Match 'do not assume failed operations were rolled back'
        $unfinished = [pscustomobject]@{ Reason = 'PREFLIGHT_INCOMPLETE'; Errors = 0; Deployed = 0; MissingDevice = 0; MissingPath = 0; FailedDetails = @(); TransactionResult = [pscustomobject]@{ ProductState = 'UNKNOWN' } }
        (Get-DgVoodoo2FailureGuidance -Result $unfinished).SkippedOnly | Should -BeFalse
        $noGames = [pscustomobject]@{ Reason = 'NO_ELIGIBLE_GAMES'; Errors = 0; Deployed = 0; MissingDevice = 0; MissingPath = 0 }
        (Get-DgVoodoo2FailureGuidance -Result $noGames).SkippedOnly | Should -BeFalse
        (Get-DgVoodoo2FailureGuidance -Result $noGames).DataSafety | Should -BeExactly 'Nothing was changed.'
    }
}

Describe 'BepInEx setup: a game that has no BepInEx' {
    BeforeEach {
        $script:sf39Rows = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf39Rows.Add([string]($Object -join ' ')) }
        Mock Write-Log {}
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Get-BepInExLatestRelease { throw 'release discovery must not run without a game that BepInEx can be set up for' }
        Mock Invoke-TpmDownload { throw 'download must not run' }
        Mock Read-HostSafe { throw 'the setup prompt must not run' }
    }

    It 'is left alone, not reported as skipped, when its game file cannot be read' {
        # Mutation: remove the "no BepInEx here" check from the inspection loop -> a Linux-style game with no BepInEx is reported as "Unknown or unreadable architecture" and "Skipped", and the menu shows the failure screen.
        $library = New-Sf39BepLibrary
        Add-Sf39BepGame -Library $library -Code 'LINDBERGH' -Label 'Lindbergh Game' -FileName 'game.elf'
        $result = Invoke-BepInExUpdateCheck -UserProfilesDir $library.Profiles -CacheDir $library.Cache -ApprovedGamesRoot $library.Games
        $result.Outcome | Should -BeExactly 'NO_OP'
        { Assert-TpmTransactionResult -Result $result } | Should -Not -Throw
        $result.Skipped | Should -Be 0
        $result.UnknownArchitecture | Should -Be 0
        @($result.TechnicalDetails.FailureRecords).Count | Should -Be 0
        (Get-Sf39Text -Rows $script:sf39Rows) | Should -Not -Match 'Unknown or unreadable architecture|Skipped:'
        Should -Invoke Get-BepInExLatestRelease -Times 0 -Exactly
    }

    It 'still reports a game that has BepInEx files, even a broken install or a left-over winhttp.dll, and a game file that cannot be read' {
        # Mutation: leave every game with an unreadable game file alone, BepInEx or not (or look only for BepInEx\core\BepInEx.dll, or only for a BepInEx folder) -> a game that already has BepInEx files is never told it needs a look.
        $library = New-Sf39BepLibrary
        Add-Sf39BepGame -Library $library -Code 'LINDBERGH' -Label 'Lindbergh Game' -FileName 'game.elf'
        Add-Sf39BepGame -Library $library -Code 'UNITYGAME' -Label 'Unity Game' -FileName 'game.exe' -WithBepInEx
        Add-Sf39BepGame -Library $library -Code 'HALFGAME' -Label 'Half Game' -FileName 'game.exe' -FolderOnly
        Add-Sf39BepGame -Library $library -Code 'SHIMGAME' -Label 'Shim Game' -FileName 'game.exe' -ShimOnly
        $result = Invoke-BepInExUpdateCheck -UserProfilesDir $library.Profiles -CacheDir $library.Cache -ApprovedGamesRoot $library.Games
        $result.Outcome | Should -BeExactly 'ACTION_REQUIRED'
        $result.Skipped | Should -Be 3
        $result.UnknownArchitecture | Should -Be 3
        (@($result.TechnicalDetails.FailureRecords | ForEach-Object { '{0}={1}' -f $_.Game, $_.ReasonKey } | Sort-Object) -join ',') | Should -BeExactly 'HALFGAME=UNKNOWN_ARCHITECTURE,SHIMGAME=UNKNOWN_ARCHITECTURE,UNITYGAME=UNKNOWN_ARCHITECTURE'
    }
}

Describe 'Action Required screen: a preview does not point at a saved report' {
    It 'says the details are in the log in a preview, and in the log and the saved report in a real run' {
        # Mutation: print "and the saved action report" in a preview again -> the screen points at a report that a preview never saves.
        $commands = @($script:sf39Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Write-Host' -and $node.Extent.Text -cmatch 'Technical details are in the log'
        }, $true))
        $commands.Count | Should -Be 1
        $message = $commands[0].CommandElements[1].Extent.Text
        $dryRunActive = $true
        (& ([scriptblock]::Create($message))) | Should -BeExactly '  Technical details are in the log.'
        $dryRunActive = $false
        (& ([scriptblock]::Create($message))) | Should -BeExactly '  Technical details are in the log and the saved action report.'
    }
}
