#Requires -Module Pester
# Sweep fix 15: ReShade and dgVoodoo2 screens and questions that told the player something untrue or skipped a promised question.
# These tests drive the real product functions with synthetic files in $TestDrive; nothing touches TeknoParrot, LaunchBox, the registry,
# services or the network. Each It names the product change that makes it fail.
# What this CANNOT prove: how a real console paints the rows, and the menu bodies that call these functions.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:sf15Ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SWEEPFIX15 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'sf15-functions.ps1'
    ($script:sf15Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'sf15.log'
    $script:logWarnShown = $false

    function New-Sf15Root {
        param([string]$Name)
        $root = Join-Path $TestDrive ($Name + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($root)
        return $root
    }
    # Everything printed, as one string with white space collapsed (a sentence that wrapped over several rows reads as one sentence).
    function Get-Sf15Text {
        param($Rows)
        return ((@($Rows | ForEach-Object { ([string]$_).Trim() }) -join ' ') -replace '\s+', ' ')
    }
    # The result object of Invoke-ReShadeSetup in a run that finished no game.
    function New-Sf15ReShadeResult {
        param([int]$ErrorCount = 0, [string[]]$Unverified = @(), [string[]]$CheckItems = @())
        return [pscustomobject]@{
            Deployed = 0; Protected = 0; Unsafe = 0; MissingPath = 0; MissingDevice = 0; Unsupported = 0; KeptPrevious = 0; ErrorCount = $ErrorCount
            UnverifiedItems = $Unverified; UndoReceiptCheckItems = $CheckItems; SelectedProfileName = 'Fast CRT'; ProtectedRecords = @(); ProtectedDetails = @()
            UnsafeDetails = @(); SummaryDetails = @(); DetailNotes = @(); SelectedProfileTechniques = ''
        }
    }
    # A game folder with one game file and one profile that points at it. A second profile may point at the same file.
    function Add-Sf15DgGame {
        param([string]$Code, [string]$Text, [string]$Folder = '')
        if ([string]::IsNullOrWhiteSpace($Folder)) { $Folder = $Code }
        $game = Join-Path $script:sf15Fixture $Folder
        [void][System.IO.Directory]::CreateDirectory($game)
        $exe = Join-Path $game 'game.exe'
        if (-not (Test-Path -LiteralPath $exe)) { [System.IO.File]::WriteAllText($exe, $Text) }
        [System.IO.File]::WriteAllText((Join-Path $script:sf15DgProfiles ($Code + '.xml')), ('<GameProfile><GamePath>' + [System.Security.SecurityElement]::Escape($exe) + '</GamePath></GameProfile>'))
        return $exe
    }
}

Describe 'ReShade result: a game that could not be confirmed is not called unchanged' {
    BeforeEach {
        $script:sf15Rows = New-Object System.Collections.Generic.List[string]
        $script:sf15Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf15Rows.Add([string]$Object) }
        Mock Write-Log { [void]$script:sf15Log.Add([string]$msg) }
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Read-HostSafe { return '' }
    }

    It 'does not say nothing was changed when no game was finished and a game could not be confirmed' {
        # Mutation: print the plain "Nothing was changed." line again for Deployed = 0 with an unverified game -> the screen denies a change it cannot rule out.
        $null = Show-TpmReShadeSetupResult -Result (New-Sf15ReShadeResult -Unverified @('Game9'))
        $plain = Get-Sf15Text -Rows $script:sf15Rows
        $plain | Should -Not -Match ([regex]::Escape('Nothing was changed'))
        $plain | Should -Match ([regex]::Escape('No game was finished. Some games may have changed: check them before you play.'))
        $plain | Should -Match ([regex]::Escape('Problem: TeknoParrot Manager could not confirm the files in 1 game.'))
    }

    It 'still says nothing was changed when no game was finished and nothing is unconfirmed' {
        # Mutation: drop the "Nothing was changed." line for a plain failed run -> the player is not told that their games are as they were.
        $null = Show-TpmReShadeSetupResult -Result (New-Sf15ReShadeResult -ErrorCount 1)
        $plain = Get-Sf15Text -Rows $script:sf15Rows
        $plain | Should -Match ([regex]::Escape('Nothing was changed.'))
        $plain | Should -Match ([regex]::Escape('Problem: 1 game could not be changed.'))
    }

    It 'keeps the half-changed warning when a failed rollback left a game half changed' {
        # Mutation: let the unconfirmed branch come first -> the "see Undo in Details" warning for a failed rollback is lost.
        $null = Show-TpmReShadeSetupResult -Result (New-Sf15ReShadeResult -Unverified @('Game9') -CheckItems @('Game9'))
        (Get-Sf15Text -Rows $script:sf15Rows) | Should -Match ([regex]::Escape('No game was finished. Some games may be half changed: check them before you play (see Undo in Details).'))
    }

    It 'does not say failed games were left unchanged without naming the games it could not confirm (Details and the log)' {
        # Mutation: use the plain "skipped and failed games were left unchanged." data-safety line for an unverified game again.
        $null = Show-TpmReShadeSetupResult -Result (New-Sf15ReShadeResult -Unverified @('Game9'))
        $log = $script:sf15Log -join "`n"
        $log | Should -Match ([regex]::Escape('Data safety: TeknoParrot Manager did not claim success for every selected game. Skipped and failed games were left unchanged, except the games it could not confirm. Check those before you play.'))
        $log | Should -Not -Match ([regex]::Escape('Data safety: TeknoParrot Manager did not claim success for every selected game; skipped and failed games were left unchanged.'))
    }

    It 'keeps the plain data-safety line when a game failed and nothing is unconfirmed' {
        # Mutation: show the "could not confirm" sentence for every incomplete run -> a clean rollback is described as unconfirmed.
        $null = Show-TpmReShadeSetupResult -Result (New-Sf15ReShadeResult -ErrorCount 1)
        ($script:sf15Log -join "`n") | Should -Match ([regex]::Escape('Data safety: TeknoParrot Manager did not claim success for every selected game; skipped and failed games were left unchanged.'))
    }
}

Describe 'ReShade workflow end: the data-safety line of a run with an unconfirmed game' {
    BeforeEach {
        Mock Write-Log {}
        Mock Render-TpmWorkflowStatus {}
        $script:ActiveTpmWorkflowStatus = $null
        $script:sf15Context = New-TpmWorkflowStatusContext -WorkflowKey 'ReShadeSetup' -Title 'ReShade setup' -Steps @(
            @{ Id = 'inspect'; Label = 'Check the ReShade source' }
            @{ Id = 'acquire'; Label = 'Download and verify the official installer' }
            @{ Id = 'apply'; Label = 'Install the selected visual enhancement' }
            @{ Id = 'verify'; Label = 'Verify the result' }
        )
        [void](Start-TpmWorkflowStatus -Context $script:sf15Context)
        [void](Start-TpmWorkflowStep -Context $script:sf15Context -StepId 'inspect' -Activity 'Checking ReShade files')
    }
    AfterEach { $script:ActiveTpmWorkflowStatus = $null }

    It 'says the games it could not confirm are the exception to "left unchanged"' {
        # Mutation: use the plain "skipped and failed games were left unchanged." line for an unverified game again.
        $result = [pscustomobject]@{ ReasonCode = 'DEPLOYMENT_UNVERIFIED'; ErrorCount = 0; UnverifiedItems = @('Game0'); Deployed = 0 }
        (Set-TpmReShadeSetupWorkflowEnd -Context $script:sf15Context -Result $result -Summary 'The summary.') | Should -BeFalse
        $script:sf15Context.Failure.DataSafety | Should -BeExactly 'TeknoParrot Manager did not claim success for every selected game. Skipped and failed games were left unchanged, except the games it could not confirm. Check those before you play.'
    }
}

Describe 'ReShade setup: the one-by-one question and the cancel line' {
    BeforeEach {
        $script:sf15Root = New-Sf15Root 'reshade'
        $script:sf15Profiles = Join-Path $script:sf15Root 'UserProfiles'
        $script:sf15GameDir = Join-Path $script:sf15Root 'GameA'
        [void](New-Item -ItemType Directory -Path $script:sf15Profiles, $script:sf15GameDir -Force)
        $script:sf15ExeA = Join-Path $script:sf15GameDir 'GameA.exe'
        $script:sf15ExeB = Join-Path (Join-Path $script:sf15Root 'GameB') 'GameB.exe'
        [IO.File]::WriteAllText($script:sf15ExeA, 'game')
        # GameB is registered but its game file is not there, so it cannot be changed. GameC shares the file of GameA, so it can.
        foreach ($pair in @(@('GameA', $script:sf15ExeA), @('GameB', $script:sf15ExeB), @('GameC', $script:sf15ExeA))) {
            [IO.File]::WriteAllText((Join-Path $script:sf15Profiles ($pair[0] + '.xml')), ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f $pair[1]))
        }
        $script:sf15Dll = Join-Path $script:sf15Root 'ReShade64.dll'
        [IO.File]::WriteAllText($script:sf15Dll, 'fixture-64')
        $script:TpmOwnedLayout = [pscustomobject]@{ Assets = (Join-Path $script:sf15Root 'Assets') }
        $script:sf15Selected = @('GameA', 'GameB')
        $script:sf15Updated = $false
        $script:sf15Answers = New-Object 'System.Collections.Generic.Queue[string]'
        $script:sf15Prompts = New-Object System.Collections.Generic.List[string]
        $script:sf15Rows = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf15Rows.Add([string]$Object) }
        Mock Write-Log {}
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Get-TpmConsoleMetrics { [pscustomobject]@{ Width = 120; Left = 0; Top = 0; Height = 40; BufferWidth = 120; BufferHeight = 300 } }
        Mock Test-TpmNoReparsePath { $true }
        Mock Test-ReShadeDllSignature { [pscustomobject]@{ Status = 'UnknownError'; Signer = '(none)'; Thumbprint = ('C3' * 20) } }
        Mock Invoke-ReShadeUpdateIfAvailable { param($SourceDll, $InstalledVersion) [pscustomobject]@{ Updated = $script:sf15Updated; SourceDll = $SourceDll } }
        Mock Read-TpmReShadeState { [pscustomobject]@{ Favorites = @() } }
        Mock Get-TpmReShadeHdrGate { [pscustomobject]@{ State = 'HIDDEN'; Visible = $false; Enabled = $false; Reason = 'test'; Fingerprint = '' } }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Show-TpmReShadeProfileGalleryWindow { [pscustomobject]@{ Available = $false; Reason = 'fixture' } }
        Mock Close-TpmReShadeProfileGallerySession {}
        Mock Read-TpmReShadeTerminalProfile { [pscustomobject]@{ Cancelled = $false; SelectedProfile = (Get-TpmReShadeProfile -ProfileId 'Original'); PreviewSession = $null } }
        Mock Read-TpmChoice {
            [void]$script:sf15Prompts.Add([string]$Prompt)
            if ($script:sf15Answers.Count -eq 0) { throw ('unexpected extra question: ' + $Prompt) }
            return $script:sf15Answers.Dequeue()
        }
        Mock Select-RegisteredGamesInteractive { @($script:sf15Selected | ForEach-Object { Get-Item -LiteralPath (Join-Path $script:sf15Profiles ($_ + '.xml')) }) }
        Mock Get-TpmReShadeChooserOptions { [pscustomobject]@{ Restore = [pscustomobject]@{ Found = $false; Valid = $false }; Remembered = [pscustomobject]@{ Found = $false; Valid = $false } } }
        Mock Get-TpmReShadeProfileOwnershipPath { Join-Path $script:sf15Root ($GameId + '.ownership.json') }
        Mock Get-ReShadeTargetInfo { [pscustomobject]@{ TargetDir = $script:sf15GameDir; DllName = 'dxgi.dll'; ApiDetected = $true } }
        Mock Get-ExeArchitecture { 'x64' }
        Mock Test-TpmGameMutationPath {
            if ($GamePath -eq $script:sf15ExeA) { return [pscustomobject]@{ Valid = $true; ReasonCode = $null; Reason = 'valid'; ResolvedPath = $script:sf15ExeA; GameDirectory = $script:sf15GameDir } }
            return [pscustomobject]@{ Valid = $false; ReasonCode = 'GAME_PATH_MISSING'; Reason = 'not found'; ResolvedPath = ''; GameDirectory = '' }
        }
        Mock Get-TpmReShadeOwnershipClassification { [pscustomobject]@{ Status = 'NoReShadePresent'; Detail = 'fixture' } }
        Mock Install-TpmReShadeProfileDeployment { throw 'fixture: the install stops here' }
    }
    AfterEach { $script:TpmOwnedLayout = $null }

    It 'asks Yes or No about the only game that can be changed, and installs nothing when the answer is No' {
        # Mutation: ask the one-by-one question only when more than one game can be changed (the old "-gt 1") -> S installs the only ready game without the promised question.
        foreach ($answer in @('S', 'N')) { $script:sf15Answers.Enqueue($answer) }
        $result = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf15Profiles -SourceDll $script:sf15Dll
        $script:sf15Prompts.Count | Should -Be 2
        $script:sf15Prompts[1] | Should -BeLike '*Install for*(game 1 of 1) Y = Yes, install it. N = No, skip this game. B = Go back. Just pressing Enter means Y.'
        $result.Cancelled | Should -BeTrue
        $result.Reason | Should -BeExactly 'USER_CANCELLED'
        Should -Invoke Install-TpmReShadeProfileDeployment -Times 0 -Exactly
        (Get-Sf15Text -Rows $script:sf15Rows) | Should -Match ([regex]::Escape('Asking only about the 1 game that can be changed. The other 1 will be left alone.'))
    }

    It 'installs the only game that can be changed when the answer is Yes' {
        # Mutation: ignore the answer for a single game -> the choice is asked and then not used.
        foreach ($answer in @('S', 'Y')) { $script:sf15Answers.Enqueue($answer) }
        $null = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf15Profiles -SourceDll $script:sf15Dll
        $script:sf15Prompts.Count | Should -Be 2
        Should -Invoke Install-TpmReShadeProfileDeployment -Times 1 -Exactly
    }

    It 'goes back to the choices from the only question instead of asking it again and again' {
        # Mutation: loop on the single question after Back -> a third question about the same game, and the setup never leaves it.
        foreach ($answer in @('S', 'B', 'B')) { $script:sf15Answers.Enqueue($answer) }
        $result = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf15Profiles -SourceDll $script:sf15Dll
        $script:sf15Prompts.Count | Should -Be 3
        $script:sf15Prompts[0] | Should -BeLike '*Choice, default Y*'
        $script:sf15Prompts[1] | Should -BeLike '*Install for*'
        $script:sf15Prompts[2] | Should -BeLike '*Choice, default Y*'
        $result.Cancelled | Should -BeTrue
        Should -Invoke Install-TpmReShadeProfileDeployment -Times 0 -Exactly
    }

    It 'asks no one-by-one question when only one game was selected (there is no S choice to promise it)' {
        # Mutation: ask whenever one game can be changed, even for a single selected game -> a question nobody offered, and Back has nowhere to go.
        $script:sf15Selected = @('GameA')
        $null = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf15Profiles -SourceDll $script:sf15Dll
        $script:sf15Prompts.Count | Should -Be 0
        Should -Invoke Install-TpmReShadeProfileDeployment -Times 1 -Exactly
    }

    It 'says what is true when the player cancels after a newer ReShade was downloaded: <Case>' -ForEach @(
        @{ Case = 'at the look list'; Answers = @(); LookCancel = $true; Said = 'ReShade setup canceled. ' }
        @{ Case = 'at the question about which games to change'; Answers = @('B'); LookCancel = $false; Said = 'ReShade setup canceled. ' }
        @{ Case = 'by going back from the first one-by-one question'; Answers = @('S', 'B', 'B'); LookCancel = $false; Said = 'Back to the choices. ' }
        @{ Case = 'by answering No for every game one by one'; Answers = @('S', 'N', 'N'); LookCancel = $false; Said = 'ReShade setup canceled. ' }
    ) {
        # Mutation: print "No game files were changed." after the update again -> the newer ReShade that was just saved in TeknoParrot Manager's folder is denied.
        $script:sf15Updated = $true
        $script:sf15Selected = @('GameA', 'GameC')
        if ($LookCancel) { Mock Read-TpmReShadeTerminalProfile { [pscustomobject]@{ Cancelled = $true; SelectedProfile = $null; PreviewSession = $null } } }
        foreach ($answer in $Answers) { $script:sf15Answers.Enqueue($answer) }
        $null = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf15Profiles -SourceDll $script:sf15Dll
        $plain = Get-Sf15Text -Rows $script:sf15Rows
        $plain | Should -Match ([regex]::Escape($Said + 'Your games were not changed. The newer ReShade stays saved in TeknoParrot Manager''s own folder.')) -Because $Case
        $plain | Should -Not -Match ([regex]::Escape('No game files were changed')) -Because $Case
    }

    It 'keeps the short "No game files were changed." line when no newer ReShade was downloaded' {
        # Mutation: always print the longer sentence -> the documented cancel line and the guides no longer match the screen.
        $script:sf15Selected = @('GameA', 'GameC')
        $script:sf15Answers.Enqueue('B')
        $null = Invoke-ReShadeSetupLegacy -UserProfilesDir $script:sf15Profiles -SourceDll $script:sf15Dll
        $plain = Get-Sf15Text -Rows $script:sf15Rows
        $plain | Should -Match ([regex]::Escape('ReShade setup canceled. No game files were changed.'))
        $plain | Should -Not -Match ([regex]::Escape('newer ReShade'))
    }
}

Describe 'dgVoodoo2 setup: results that say only what is true' {
    BeforeEach {
        $script:sf15Fixture = New-Sf15Root 'dg'
        $script:sf15DgProfiles = Join-Path $script:sf15Fixture 'UserProfiles'
        $script:sf15DgSource = Join-Path $script:sf15Fixture 'Source'
        [void][System.IO.Directory]::CreateDirectory($script:sf15DgProfiles)
        [void][System.IO.Directory]::CreateDirectory($script:sf15DgSource)
        [System.IO.File]::WriteAllText((Join-Path $script:sf15DgSource 'D3D8.dll'), 'source D3D8 fixture')
        $script:TpmOwnedLayout = [pscustomobject]@{ Assets = (Join-Path $script:sf15Fixture 'Assets') }
        [void][System.IO.Directory]::CreateDirectory($script:TpmOwnedLayout.Assets)
        $script:sf15OldTemp = $env:TEMP
        $env:TEMP = $script:sf15Fixture
        $script:sf15Host = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf15Host.Add([string]($Object -join ' ')) }
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'A' }
        Mock Get-ConsoleContentWidth { return 120 }
    }
    AfterEach {
        $env:TEMP = $script:sf15OldTemp
        $script:TpmOwnedLayout = $null
    }

    It 'skips a game whose old graphics files are not in the dgVoodoo2 folder, and adds nothing to its folder' {
        # Mutation: deploy all available DLLs when none match the detected ones (the old fallback) -> an unrelated D3D8.dll goes into a Glide game and the title calls it set up. Mutation: keep the title "No game needed a new dgVoodoo2 file." for a run that skipped a game that did need files.
        $exe = Add-Sf15DgGame -Code 'GLIDEGAME' -Text 'inert fixture: glide2x.dll'
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeFalse
        $result.Deployed | Should -Be 0
        $result.Skipped | Should -Be 1
        @($result.SkipDetails).Count | Should -Be 1
        $result.SkipDetails[0].ReasonCode | Should -BeExactly 'DLL_NOT_IN_SOURCE'
        $result.SkipDetails[0].Reason | Should -BeExactly 'The dgVoodoo2 files this game needs are not in your dgVoodoo2 folder, so nothing was added.'
        Test-Path -LiteralPath (Join-Path (Split-Path -Parent $exe) 'D3D8.dll') | Should -BeFalse
        $view = Get-TpmDgVoodoo2ResultView -Result $result
        $view.Title | Should -BeExactly 'No dgVoodoo2 file was added. Nothing was changed.'
        $view.Title | Should -Not -Match 'No game needed'
        (@($view.Needs) -join ' ') | Should -Match ([regex]::Escape('1 game skipped (GLIDEGAME). The dgVoodoo2 files this game needs are not in your dgVoodoo2 folder, so nothing was added.'))
        ($script:sf15Host -join ' ') | Should -Not -Match ([regex]::Escape('deploying all available'))
    }

    It 'still adds the matching DLL to a game whose old graphics file is in the dgVoodoo2 folder' {
        # Mutation: skip every game that has a detected API -> the normal case no longer gets its file.
        $exe = Add-Sf15DgGame -Code 'D3D8GAME' -Text 'inert fixture: d3d8.dll'
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeTrue
        $result.Deployed | Should -Be 1
        Test-Path -LiteralPath (Join-Path (Split-Path -Parent $exe) 'D3D8.dll') | Should -BeTrue
    }

    It 'does not call a game that shares its folder "already done" when the files for that folder did not go in' {
        # Mutation: list every game that shares a folder as already done, whatever happened to the files -> a failed install is reported as done for the second game.
        [void](Add-Sf15DgGame -Code 'PROFA' -Text 'inert fixture: d3d8.dll' -Folder 'SHARED')
        [void](Add-Sf15DgGame -Code 'PROFB' -Text 'inert fixture: d3d8.dll' -Folder 'SHARED')
        Mock Copy-Item { throw 'Injected staging copy failure' } -ParameterFilter { $Destination -like '*payload*' }
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeFalse
        $result.Errors | Should -BeGreaterThan 0
        $rows = @(Get-TpmDgVoodoo2GameOutcomes -Result $result)
        @($rows | Where-Object { $_.Game -eq 'PROFA' })[0].Outcome | Should -BeExactly 'failed'
        @($rows | Where-Object { $_.Game -eq 'PROFB' })[0].Outcome | Should -BeExactly 'failed'
        (@($rows | ForEach-Object { $_.Reason }) -join ' ') | Should -Not -Match ([regex]::Escape('already done'))
        $view = Get-TpmDgVoodoo2ResultView -Result $result
        (@($view.Needs) -join ' ') | Should -Not -Match ([regex]::Escape('already done'))
        (@($view.Needs) -join ' ') | Should -Match ([regex]::Escape('2 games failed (PROFA and PROFB).'))
    }

    It 'still says a game that shares its folder is already done when the files went in' {
        # Mutation: drop the shared-folder row on success too -> the second game of a folder is no longer explained.
        $exe = Add-Sf15DgGame -Code 'PROFA' -Text 'inert fixture: d3d8.dll' -Folder 'SHARED'
        [void](Add-Sf15DgGame -Code 'PROFB' -Text 'inert fixture: d3d8.dll' -Folder 'SHARED')
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeTrue
        Test-Path -LiteralPath (Join-Path (Split-Path -Parent $exe) 'D3D8.dll') | Should -BeTrue
        $rows = @(Get-TpmDgVoodoo2GameOutcomes -Result $result)
        @($rows | Where-Object { $_.Game -eq 'PROFA' })[0].Outcome | Should -BeExactly 'changed'
        $shared = @($rows | Where-Object { $_.Game -eq 'PROFB' })[0]
        $shared.Outcome | Should -BeExactly 'shared'
        $shared.Reason | Should -Match 'Shares its folder with .*PROFA.*, already done\.'
    }

    It 'does not fail a shared-folder game whose folder already had every file because another folder failed' {
        # Mutation: mark every shared-folder game as failed when the transaction fails -> a game that was already complete is reported as not finished.
        $doneExe = Add-Sf15DgGame -Code 'DONEA' -Text 'inert fixture: d3d8.dll' -Folder 'DONE'
        [void](Add-Sf15DgGame -Code 'DONEB' -Text 'inert fixture: d3d8.dll' -Folder 'DONE')
        [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $doneExe) 'D3D8.dll'), 'already there')
        [void](Add-Sf15DgGame -Code 'NEWC' -Text 'inert fixture: d3d8.dll' -Folder 'NEW')
        Mock Copy-Item { throw 'Injected staging copy failure' } -ParameterFilter { $Destination -like '*payload*' }
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeFalse
        $rows = @(Get-TpmDgVoodoo2GameOutcomes -Result $result)
        @($rows | Where-Object { $_.Game -eq 'NEWC' })[0].Outcome | Should -BeExactly 'failed'
        @($rows | Where-Object { $_.Game -eq 'DONEA' })[0].Outcome | Should -BeExactly 'already'
        @($rows | Where-Object { $_.Game -eq 'DONEB' })[0].Outcome | Should -BeExactly 'shared'
    }

    It 'does not say no setup is needed when not one game could be checked' {
        # Mutation: remove the "could not check any game" branch -> NOT_NEEDED with a green "No dgVoodoo2 setup is needed right now." for games nobody looked at.
        [System.IO.File]::WriteAllText((Join-Path $script:sf15DgProfiles 'NOPATH.xml'), '<GameProfile><GameNameInternal>No game file saved</GameNameInternal></GameProfile>')
        Mock Read-Host { 'Q' }
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeFalse
        $result.Reason | Should -BeExactly 'NO_ELIGIBLE_GAMES'
        $result.Deployed | Should -Be 0
        $result.Skipped | Should -Be 1
        $text = ($script:sf15Host -join ' ') -replace '\s+', ' '
        $text | Should -Not -Match ([regex]::Escape('No dgVoodoo2 setup is needed'))
        $text | Should -Match ([regex]::Escape('No game could be checked, so TeknoParrot Manager cannot tell if any game needs dgVoodoo2.'))
        $text | Should -Match ([regex]::Escape('Nothing was changed. Start each game once in TeknoParrot or register it again, then run dgVoodoo2 setup again.'))
    }

    It 'still says no setup is needed when games were checked and none of them needs dgVoodoo2' {
        # Mutation: take the "could not check any game" branch for every run with no game to set up -> a checked library is told it could not be checked.
        [void](Add-Sf15DgGame -Code 'MODERN' -Text 'inert executable fixture with no legacy imports')
        [System.IO.File]::WriteAllText((Join-Path $script:sf15DgProfiles 'NOPATH.xml'), '<GameProfile><GameNameInternal>No game file saved</GameNameInternal></GameProfile>')
        Mock Read-Host { 'Q' }
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf15DgProfiles -SourceDir $script:sf15DgSource
        $result.Succeeded | Should -BeTrue
        $result.Reason | Should -BeExactly 'NOT_NEEDED'
        ($script:sf15Host -join ' ') | Should -Match ([regex]::Escape('No dgVoodoo2 setup is needed right now.'))
    }
}
