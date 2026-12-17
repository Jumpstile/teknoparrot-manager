#Requires -Module Pester

# #645: type ? at almost any question to make a support package, then come back to the same question.
BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')

    $script:ProductionSource = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'))

    function Initialize-ShortcutTest {
        param([bool]$Ready = $true, [bool]$Busy = $false, [bool]$HasLayout = $true, [string[]]$Answers = @())
        $script:TpmSupportShortcutReady = $Ready
        $script:TpmSupportShortcutBusy = $Busy
        $script:TpmSupportHintRow = -1
        $script:TpmOwnedLayout = if ($HasLayout) { [pscustomobject]@{ Root = (Join-Path $TestDrive 'layout'); SupportPackages = (Join-Path $TestDrive 'layout\SupportPackages'); State = (Join-Path $TestDrive 'layout\State') } } else { $null }
        $script:ActiveTpmWorkflowStatus = $null
        # The shortcut passes the main script's roots to the package step; they are plain values here so a strict-mode run does not stop on an unset variable.
        $script:tpRoot = ''; $script:userProfilesDir = ''; $script:gamesInstallFolder = ''; $script:lbRoot = ''
        $script:TpmProgressModuleLoadedPath = $null
        $script:screen = New-Object System.Collections.Generic.List[string]
        $script:events = New-Object System.Collections.Generic.List[string]
        $script:asked = New-Object System.Collections.Generic.List[string]
        $script:answers = New-Object System.Collections.Generic.Queue[string]
        foreach ($answer in $Answers) { $script:answers.Enqueue($answer) }
        $script:onAsk = $null
        $script:fakeRow = 2
        $script:fakeTop = 0
        $script:rowThrows = $false
    }

    function New-ParkedWorkflow {
        param([string]$Activity = 'Looking at your ZIPs')
        $ctx = New-TpmWorkflowStatusContext -WorkflowKey 'AutoSync' -Title 'AutoSync' -Steps @('one', 'two') -ConsoleFacts ([pscustomobject]@{ NoRender = $true })
        Start-TpmWorkflowStatus -Context $ctx
        Start-TpmWorkflowStep -Context $ctx -StepId 'one' -Activity $Activity
        return $ctx
    }

    function Get-ScreenText { return ($script:screen -join "`n") }

    function Get-NewestSupportZip {
        param([string]$Folder)
        $newest = Get-ChildItem -LiteralPath $Folder -Filter '*.zip' | Sort-Object LastWriteTimeUtc | Select-Object -Last 1
        if (-not $newest) { throw ('No support ZIP was written to ' + $Folder) }
        return $newest.FullName
    }
}

Describe 'Type ? at a question: the same question comes back' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Read-Host {
            $script:asked.Add([string]$Prompt)
            if ($script:onAsk) { & $script:onAsk }
            if ($script:answers.Count -gt 0) { return $script:answers.Dequeue() }
            return $null
        }
        Mock Exit-TpmProcess { throw 'Input ended: the test ran out of answers.' }
        Mock Write-Host { $script:screen.Add((@($Object) -join ' ')) }
        Mock Write-TpmText { $script:screen.Add([string]$Text) }
        Mock Write-Log {}
        Mock Get-TpmConsoleCursorPosition { [pscustomobject]@{ Left = 0; Top = $script:fakeRow } }
        Mock Get-TpmSupportShortcutWindowTop { $script:fakeTop }
        Mock Invoke-TpmSupportPackageNow {}
        Mock Write-TpmSupportPackageIntro {}
        Mock Read-TpmSupportMenuChoice { '1' }
    }

    It 'makes the package once with no question first, says you are back, and asks the same <Kind> question again with the real answer' -ForEach @(
        @{ Kind = 'yes/no'; Answer = 'Y'; Expected = 'Y' }
        @{ Kind = 'choice'; Answer = 'b'; Expected = 'B' }
        @{ Kind = 'numbered list'; Answer = '2'; Expected = 1 }
    ) {
        # Who it protects: a tester at any question who types ? and must land on the same question, not on "Invalid choice".
        $script:answers.Enqueue('?'); $script:answers.Enqueue($Answer)
        $result = switch ($Kind) {
            'yes/no' { Read-TpmYesNo -Prompt '  Go on? (Y/N)' }
            'choice' { Read-TpmChoice -Prompt '  Choose A or B' -Choices @('A', 'B') }
            'numbered list' { Read-TpmNumberedListChoice -Rows @('first', 'second') -Prompt '  Choose a number' }
        }
        $result | Should -Be $Expected
        Should -Invoke Invoke-TpmSupportPackageNow -Times 1 -Exactly -ParameterFilter { $FromShortcut -and $StartedAt -eq 'a question' }
        Should -Invoke Write-TpmSupportPackageIntro -Times 0 -Exactly
        Should -Invoke Read-TpmSupportMenuChoice -Times 0 -Exactly
        $script:asked.Count | Should -Be 2
        $script:asked[1] | Should -Be $script:asked[0]
        Get-ScreenText | Should -Match 'You are back where you were\. Nothing was changed\.'
        Get-ScreenText | Should -Not -Match 'Invalid choice|Please choose'
    }

    It 'prints the hint line before the first question is asked' {
        $script:answers.Enqueue('x')
        Mock Write-Host { if ((@($Object) -join ' ') -match 'Something wrong\?') { $script:events.Add('HINT') } }
        Mock Read-Host { $script:events.Add('ASK'); return 'x' }
        Read-HostSafe -Prompt '  Question' | Should -Be 'x'
        ($script:events -join ',') | Should -Be 'HINT,ASK'
    }

    It 'leaves a plain answer alone: Enter still takes the default, and ? is only exactly ?' {
        $script:answers.Enqueue(''); $script:answers.Enqueue('?x')
        Read-HostSafe -Prompt '  Question' -Default 'N' | Should -Be 'N'
        Read-HostSafe -Prompt '  Question' | Should -Be '?x'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
    }

    It 'treats ? as an ordinary answer while a support package is being made' {
        # Who it protects: a tester who types ? in the package follow-up question must not start a second package inside the first.
        $script:TpmSupportShortcutBusy = $true
        $script:answers.Enqueue('?')
        Read-HostSafe -Prompt '  Choose O or B' | Should -Be '?'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
        Get-ScreenText | Should -Not -Match 'Something wrong'
    }

    It 'leaves ? as it is today when <Why>, and prints no hint' -ForEach @(
        @{ Why = 'start-up has not turned the shortcut on yet (TPM''s own folders do not exist)'; Ready = $false; HasLayout = $true }
        @{ Why = 'there is no TPM folder to write the ZIP to'; Ready = $true; HasLayout = $false }
    ) {
        # Who it protects: first-run questions and scheduled runs, which must behave exactly as before.
        Initialize-ShortcutTest -Ready $Ready -HasLayout $HasLayout -Answers @('?')
        Read-HostSafe -Prompt '  Question' | Should -Be '?'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
        Get-ScreenText | Should -Not -Match 'Something wrong'
    }

    It 'never turns the shortcut on for an unattended run' {
        Test-TpmInteractiveInput -Unattended | Should -BeFalse
    }

    It 'leaves ? alone and prints no hint when the caller says -NoSupportShortcut, even with the shortcut on' {
        $script:answers.Enqueue('?')
        Read-HostSafe -Prompt '  Question' -NoSupportShortcut | Should -Be '?'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
        Get-ScreenText | Should -Not -Match 'Something wrong'
    }

    It 'offers the shortcut in the ReShade look picker: ? and Enter makes the package once and asks the same question again' {
        # Who it protects: a player in the look picker who needs help. The picker used to take ? as a look name and say nothing.
        $script:answers.Enqueue('?'); $script:answers.Enqueue('B')
        Read-TpmReShadeTerminalInput -Prompt 'Pick a look' -PumpPreviewMessages $false | Should -Be 'B'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 1 -Exactly -ParameterFilter { $FromShortcut }
        $script:asked.Count | Should -Be 2
        $script:asked[1] | Should -Be $script:asked[0]
    }

    It 'does the same in the picker while it waits for typed keys (the live preview path), and returns a plain answer as typed' {
        # Who it protects: the same player with the preview window open. Mutation: take the ? handling out of the key loop -> ? is returned as the answer.
        Mock Test-TpmConsoleInputRedirected { $false }
        $script:keys = New-Object System.Collections.Generic.Queue[object]
        foreach ($key in @(
            [pscustomobject]@{ Key = [ConsoleKey]::Oem2; KeyChar = [char]'?' }, [pscustomobject]@{ Key = [ConsoleKey]::Enter; KeyChar = [char]13 }
            [pscustomobject]@{ Key = [ConsoleKey]::U; KeyChar = [char]'U' }, [pscustomobject]@{ Key = [ConsoleKey]::Enter; KeyChar = [char]13 })) { $script:keys.Enqueue($key) }
        Mock Test-TpmConsoleKeyAvailable { $script:keys.Count -gt 0 }
        Mock Read-TpmConsoleKey { $script:keys.Dequeue() }
        Read-TpmReShadeTerminalInput -Prompt '  Choice' -PumpPreviewMessages $true | Should -Be 'U'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 1 -Exactly -ParameterFilter { $FromShortcut }
        @($script:screen | Where-Object { $_ -eq '  Choice: ' }).Count | Should -Be 2
        Get-ScreenText | Should -Match 'You are back where you were\. Nothing was changed\.'
    }

    It 'leaves ? alone in the picker where the shortcut is off' {
        Initialize-ShortcutTest -Ready $false -Answers @('?')
        Read-TpmReShadeTerminalInput -Prompt 'Pick a look' -PumpPreviewMessages $false | Should -Be '?'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
    }
}

Describe 'The hint line shows again only when the last one is off screen' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Write-Host { $script:screen.Add((@($Object) -join ' ')) }
        Mock Get-TpmConsoleCursorPosition { if ($script:rowThrows) { throw 'no console' }; [pscustomobject]@{ Left = 0; Top = $script:fakeRow } }
        Mock Get-TpmSupportShortcutWindowTop { $script:fakeTop }
    }

    It 'is printed the first time, not while it is still on screen, and again after the window is cleared, full, or the hint scrolled away' {
        $hints = { @($script:screen | Where-Object { $_ -match 'Something wrong\? Type \? and press Enter to make a support package\.' }).Count }
        $script:fakeRow = 2;  Write-TpmSupportShortcutHint; (& $hints) | Should -Be 1
        $script:fakeRow = 9;  Write-TpmSupportShortcutHint; (& $hints) | Should -Be 1
        $script:fakeRow = 31; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 1
        # The window scrolled: its top is now below the row of the last hint (row 2), so the hint is gone.
        $script:fakeTop = 10; $script:fakeRow = 40; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 2
        # A full buffer keeps the cursor on the same row: not provably still there, so it shows again.
        $script:fakeRow = 40; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 3
        # The window was cleared: the cursor is above the last hint.
        $script:fakeTop = 0; $script:fakeRow = 0; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 4
    }

    It 'is printed anyway when the console cannot say where the cursor is' {
        $script:rowThrows = $true
        Write-TpmSupportShortcutHint
        Write-TpmSupportShortcutHint
        @($script:screen | Where-Object { $_ -match 'Something wrong' }).Count | Should -Be 2
    }
}

Describe 'Invoke-TpmSupportPackageNow: one step for menu 17 and the shortcut' {
    BeforeEach {
        Initialize-ShortcutTest
        $script:busySeen = $null
        $script:onSeen = $null
        Mock Write-Host {}
        Mock Write-TpmText {}
        Mock Write-Log {}
        Mock Write-TpmUnhandledErrorsToLog {}
        Mock Invoke-TpmProgressGroup { & $Action }
        Mock New-TpmSupportPackage { $script:busySeen = $script:TpmSupportShortcutBusy; $script:onSeen = (Test-TpmSupportShortcutOn); [pscustomobject]@{ Succeeded = $true; PackagePath = (Join-Path $TestDrive 'layout\SupportPackages\a.zip') } }
        Mock Write-TpmSupportPackageResult {}
        Mock Invoke-TpmSupportPackageFollowUp {}
    }

    It 'keeps the shortcut off while the package is made and on again after, with the go-back label only for the shortcut' {
        Invoke-TpmSupportPackageNow -Layout $script:TpmOwnedLayout -FromShortcut -StartedAt 'a question'
        $script:busySeen | Should -BeTrue
        $script:onSeen | Should -BeFalse
        $script:TpmSupportShortcutBusy | Should -BeFalse
        Should -Invoke Invoke-TpmSupportPackageFollowUp -Times 1 -Exactly -ParameterFilter { $BackLabel -eq 'Go back to where you were' }
        Invoke-TpmSupportPackageNow -Layout $script:TpmOwnedLayout
        Should -Invoke Invoke-TpmSupportPackageFollowUp -Times 1 -Exactly -ParameterFilter { $BackLabel -ne 'Go back to where you were' }
    }

    It 'lets go of the busy flag when making the package throws' {
        Mock New-TpmSupportPackage { throw 'disk full' }
        { Invoke-TpmSupportPackageNow -Layout $script:TpmOwnedLayout -FromShortcut } | Should -Throw
        $script:TpmSupportShortcutBusy | Should -BeFalse
    }
}

Describe 'The ? shortcut keeps the player''s place' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Read-Host {
            $script:asked.Add([string]$Prompt)
            if ($script:onAsk) { & $script:onAsk }
            if ($script:answers.Count -gt 0) { return $script:answers.Dequeue() }
            return $null
        }
        Mock Exit-TpmProcess { throw 'Input ended: the test ran out of answers.' }
        Mock Write-Host { $script:screen.Add((@($Object) -join ' ')) }
        Mock Write-TpmText { $script:screen.Add([string]$Text) }
        $script:logged = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { $script:logged.Add([string]$msg) }
        Mock Get-TpmConsoleCursorPosition { [pscustomobject]@{ Left = 0; Top = $script:fakeRow } }
        Mock Get-TpmSupportShortcutWindowTop { $script:fakeTop }
        Mock Invoke-TpmProgressGroup { & $Action }
        Mock Write-TpmSupportPackageResult {}
        Mock Invoke-TpmSupportPackageFollowUp {}
    }

    It 'makes a real package at a workflow question without "A workflow is already active", changes nothing about the workflow or its saved record, and puts no folder path in the ZIP or the log' {
        # Who it protects: a tester in the middle of AutoSync who asks for a package, gets back to the same question with nothing changed, and shares the ZIP without exposing a private folder.
        $f = New-SupportFixture
        $stateDir = Join-Path $f.Script 'State'
        $script:TpmOwnedLayout = [pscustomobject]@{ Root = $f.Script; SupportPackages = $f.Output; State = $stateDir; Reports = (Join-Path $f.Script 'Reports'); Logs = (Join-Path $f.Script 'Logs') }
        $script:tpRoot = $f.Tp; $script:userProfilesDir = $f.Profiles; $script:gamesInstallFolder = $f.Games; $script:lbRoot = ''
        Save-TpmLastWorkflowRecord -Snapshot ([pscustomobject]@{ WorkflowId = 'wf-0'; RunId = 'run-0'; WorkflowKey = 'RegisterOnly'; Title = 'Register'; Lifecycle = 'Completed'; State = 'Succeeded'; Sequence = 3; Completed = @() })
        $recordPath = Join-Path $stateDir 'TPM-LastWorkflow.json'
        $recordHash = (Get-FileHash -LiteralPath $recordPath -Algorithm SHA256).Hash
        $latest = [pscustomobject]@{ WorkflowId = 'wf-0'; RunId = 'run-0'; WorkflowKey = 'RegisterOnly'; State = 'Succeeded'; Sequence = 3 }
        $script:LatestTpmWorkflowResult = $latest
        $ctx = New-ParkedWorkflow -Activity 'Looking at D:\Private\Bezels'
        $script:placeSeen = New-Object System.Collections.Generic.List[string]
        $script:onAsk = { $script:placeSeen.Add(('{0}|{1}|{2}|{3}' -f $ctx.Sequence, $ctx.State, $ctx.ActiveStepId, [object]::ReferenceEquals($script:ActiveTpmWorkflowStatus, $ctx))) }
        $script:answers.Enqueue('?'); $script:answers.Enqueue('Y')
        $prompt = 'Use the bezel folder D:\Private\Bezels? (Y/N)'

        $answer = Read-TpmWorkflowInput -Context $ctx -Prompt $prompt

        $answer | Should -Be 'Y'
        $script:asked.Count | Should -Be 2
        $script:placeSeen.Count | Should -Be 2
        $script:placeSeen[1] | Should -Be $script:placeSeen[0]
        $script:placeSeen[1] | Should -Match '\|True$'
        [object]::ReferenceEquals($script:ActiveTpmWorkflowStatus, $ctx) | Should -BeTrue
        $ctx.Closed | Should -BeFalse
        $ctx.ActiveStepId | Should -Be 'one'
        [object]::ReferenceEquals($script:LatestTpmWorkflowResult, $latest) | Should -BeTrue
        (Get-FileHash -LiteralPath $recordPath -Algorithm SHA256).Hash | Should -Be $recordHash

        $zip = Get-NewestSupportZip -Folder $f.Output
        $zip | Should -Not -BeNullOrEmpty
        $json = Get-SupportZipText $zip 'metadata/workflow-result.json'
        $manifest = Get-SupportZipText $zip 'MANIFEST.txt'
        $evidence = $json | ConvertFrom-Json
        $evidence.StartedFrom.Place | Should -Be 'Shortcut'
        $evidence.StartedFrom.At | Should -Be 'a question'
        $evidence.StartedFrom.Workflow.WorkflowKey | Should -Be 'AutoSync'
        $evidence.StartedFrom.Workflow.ActiveStepId | Should -Be 'one'
        $manifest | Should -Match '(?m)Started from: the \? shortcut, during AutoSync / [^/]+ / step 1 of 2, at a question\r?$'
        # Neither file, and no log line, may carry the path or any part of it (the question and the activity both showed it).
        foreach ($text in @($json, $manifest, ($script:logged -join "`n"))) { $text | Should -Not -Match 'Bezels|D:.Private' }
        ($script:logged -join "`n") | Should -Match 'Support shortcut used at a question \(AutoSync, step one\)\.'
    }

    It 'says in plain words that the package could not be made, keeps the place, asks the same question again, and shows the technical detail only behind D' {
        # Who it protects: a tester whose package fails (disk full): plain words first, the technical text only when asked for.
        $ctx = New-ParkedWorkflow
        Mock Invoke-TpmSupportPackageNow { throw 'disk full' }
        $script:answers.Enqueue('?'); $script:answers.Enqueue(''); $script:answers.Enqueue('N')
        $answer = Read-TpmWorkflowInput -Context $ctx -Prompt 'Go on? (Y/N)'
        $answer | Should -Be 'N'
        [object]::ReferenceEquals($script:ActiveTpmWorkflowStatus, $ctx) | Should -BeTrue
        $script:asked.Count | Should -Be 3
        $script:asked[2] | Should -Be $script:asked[0]
        $script:asked[1] | Should -Match '\[D\] Details'
        Get-ScreenText | Should -Match 'The support package could not be made\. Your place is kept\.'
        Get-ScreenText | Should -Match 'You are back where you were\. Nothing was changed\.'
        Get-ScreenText | Should -Not -Match 'disk full'
        ($script:logged -join "`n") | Should -Match 'could not be made -- disk full'
    }

    It 'shows the technical detail when D is pressed' {
        $ctx = New-ParkedWorkflow
        Mock Invoke-TpmSupportPackageNow { throw 'disk full' }
        $script:answers.Enqueue('?'); $script:answers.Enqueue('d'); $script:answers.Enqueue('N')
        Read-TpmWorkflowInput -Context $ctx -Prompt 'Go on? (Y/N)' | Should -Be 'N'
        Get-ScreenText | Should -Match 'disk full'
    }
}

Describe 'The package shows where it was started from' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Write-Host {}
        Mock Write-TpmText {}
        Mock Write-Log {}
        Mock Write-TpmUnhandledErrorsToLog {}
        Mock Invoke-TpmProgressGroup { & $Action }
        Mock Write-TpmSupportPackageResult {}
        Mock Invoke-TpmSupportPackageFollowUp {}
    }

    It 'says the main menu, with no prompt or workflow, and leaves every other workflow-result.json field as it was' {
        # Who it protects: whoever reads a package from menu 17 and must not be told it came from the shortcut.
        $f = New-SupportFixture
        $layout = [pscustomobject]@{ Root = $f.Script; SupportPackages = $f.Output; State = (Join-Path $f.Script 'State') }
        Invoke-TpmSupportPackageNow -Layout $layout -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $zip = Get-NewestSupportZip -Folder $f.Output
        $evidence = (Get-SupportZipText $zip 'metadata/workflow-result.json') | ConvertFrom-Json
        $evidence.StartedFrom.Place | Should -Be 'MainMenu'
        $evidence.StartedFrom.At | Should -BeNullOrEmpty
        $evidence.StartedFrom.Workflow | Should -BeNullOrEmpty
        ($evidence.PSObject.Properties.Name -join ',') | Should -Be 'SchemaVersion,RunId,LatestWorkflow,SupportWorkflowAtArchiveSnapshot,StartedFrom'
        $evidence.SchemaVersion | Should -Be 1
        $evidence.SupportWorkflowAtArchiveSnapshot.WorkflowKey | Should -Be 'SupportPackage'
        (Get-SupportZipText $zip 'MANIFEST.txt') | Should -Match '(?m)^Started from: the main menu\r?$'
    }
}

Describe 'Main menu: ? and the help lines' {
    BeforeEach { Initialize-ShortcutTest }

    It 'resolves ? to the support shortcut and every other command as before' {
        (Resolve-MainMenuCommand -InputText '?' -MaxNumber 18) | Should -Be 'S'
        (Resolve-MainMenuCommand -InputText ' ? ' -MaxNumber 18) | Should -Be 'S'
        foreach ($number in 1..18) { (Resolve-MainMenuCommand -InputText ([string]$number) -MaxNumber 18) | Should -Be ([string]$number) }
        foreach ($letter in 'H', 'h', 'L', 'l', 'Q', 'q') { (Resolve-MainMenuCommand -InputText $letter -MaxNumber 18) | Should -Be $letter.ToUpperInvariant() }
        (Resolve-MainMenuCommand -InputText '19' -MaxNumber 18) | Should -BeNullOrEmpty
        (Resolve-MainMenuCommand -InputText '??' -MaxNumber 18) | Should -BeNullOrEmpty
    }

    It 'treats ? as an invalid choice, not the shortcut, wherever the shortcut is off: <Why>' -ForEach @(
        @{ Why = 'redirected or unattended input (the loop did not turn it on)'; Ready = $false; Busy = $false; HasLayout = $true }
        @{ Why = 'a support package is being made'; Ready = $true; Busy = $true; HasLayout = $true }
        @{ Why = 'there is no TPM folder to write the ZIP to'; Ready = $true; Busy = $false; HasLayout = $false }
    ) {
        # Who it protects: a scripted run (piped ? then Q) that must never get a ZIP by accident, nor lose its next answer to a package question.
        Initialize-ShortcutTest -Ready $Ready -Busy $Busy -HasLayout $HasLayout
        (Resolve-MainMenuCommand -InputText '?' -MaxNumber 18) | Should -BeNullOrEmpty
        (Resolve-MainMenuCommand -InputText 'Q' -MaxNumber 18) | Should -Be 'Q'
    }

    It 'tells the player about ? in Help only where it works, under Other, next to the support package line, saying most questions' {
        $lines = @(Get-MainMenuHelpLines -SupportShortcut)
        $other = [array]::IndexOf($lines, '  Other:')
        $questionLine = [array]::IndexOf($lines, '  ? Type ? and press Enter at most questions to make a support package.')
        $questionLine | Should -BeGreaterThan $other
        $lines[$questionLine - 1] | Should -Match 'Create a support package\.'
        (@(Get-MainMenuHelpLines) -join "`n") | Should -Not -Match 'Type \?'
        ($lines -join "`n") | Should -Not -Match 'any question'
    }

    It 'still shows the full Create Support Package screen for option 17, and ? goes straight to the shortcut' {
        # The main menu body is not a function, so this reads the source. Who it protects: option 17 users, whose screen must not change.
        $source = $script:ProductionSource
        $block = $source.Substring($source.IndexOf('if ($mode -eq "Support") {'), 2500)
        $block.IndexOf('Write-TpmSupportPackageIntro') | Should -BeGreaterThan 0
        $block.IndexOf('Read-TpmSupportMenuChoice') | Should -BeGreaterThan $block.IndexOf('Write-TpmSupportPackageIntro')
        $block.IndexOf('Invoke-TpmSupportPackageNow') | Should -BeGreaterThan $block.IndexOf('Read-TpmSupportMenuChoice')
        $start = $source.IndexOf("if (`$modeChoice -eq 'S') {")
        $handler = $source.Substring($start, $source.IndexOf("if (`$modeChoice -eq 'H') {") - $start)
        $handler | Should -Match 'Invoke-TpmSupportShortcut'
        $handler | Should -Not -Match 'Intro|Read-TpmSupportMenuChoice'
    }
}

Describe 'No future clash with the ? shortcut' {
    It 'has no Read-TpmChoice that lists ? as one of its choices' {
        # Who it protects: a later screen that uses ? as its own choice would never get it; the shortcut would take it.
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$errors)
        $offenders = New-Object System.Collections.Generic.List[string]
        $calls = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Read-TpmChoice' }, $true)
        $calls.Count | Should -BeGreaterThan 10
        foreach ($call in $calls) {
            $elements = @($call.CommandElements)
            for ($i = 0; $i -lt $elements.Count - 1; $i++) {
                if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$i].ParameterName -eq 'Choices') {
                    $strings = $elements[$i + 1].FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)
                    if (@($strings | Where-Object { $_.Value -eq '?' }).Count -gt 0) { [void]$offenders.Add(('line {0}' -f $call.Extent.StartLineNumber)) }
                }
            }
        }
        ($offenders -join '; ') | Should -Be ''
    }
}

Describe 'Typed-word questions (YES, REMOVE): ? is still the shortcut and never confirms' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Read-Host {
            $script:asked.Add([string]$Prompt)
            if ($script:answers.Count -gt 0) { return $script:answers.Dequeue() }
            return $null
        }
        Mock Exit-TpmProcess { throw 'Input ended: the test ran out of answers.' }
        Mock Write-Host { $script:screen.Add((@($Object) -join ' ')) }
        Mock Write-TpmText { $script:screen.Add([string]$Text) }
        Mock Write-Log {}
        Mock Get-TpmConsoleCursorPosition { [pscustomobject]@{ Left = 0; Top = $script:fakeRow } }
        Mock Get-TpmSupportShortcutWindowTop { $script:fakeTop }
        Mock Invoke-TpmSupportPackageNow {}
    }

    It 'says in words that ? makes a package and asks again, then returns only the word that was typed' {
        # Who it protects: a player who types ? at a Type YES question: it must not confirm, must not loop without a word, and must not leave "any other answer cancels" standing as the whole truth.
        $script:answers.Enqueue('?'); $script:answers.Enqueue('YES')
        $answer = Read-TpmResetRestoreAnswer -Intro 'Any answer other than YES cancels, and nothing is changed.' -Prompt 'Type YES to put it back'
        $answer | Should -Be 'YES'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 1 -Exactly
        $script:asked.Count | Should -Be 2
        $script:asked[1] | Should -Be $script:asked[0]
        Get-ScreenText | Should -Match 'Typing \? makes a support package and asks this question again\. It never confirms\.'
        Get-ScreenText | Should -Match 'You are back where you were'
    }

    It 'cancels (does not confirm) when ? is followed by Enter' {
        $script:answers.Enqueue('?'); $script:answers.Enqueue('')
        (Confirm-TpmReShadeUndoWord -Word 'YES' -Prompt 'Type YES to undo it' -LogText 'game') | Should -BeFalse
        Should -Invoke Invoke-TpmSupportPackageNow -Times 1 -Exactly
        Get-ScreenText | Should -Match 'Canceled\. Nothing was changed\.'
    }

    It 'does not mention ? where the shortcut is off, and ? is then just not the word' {
        Initialize-ShortcutTest -Ready $false -Answers @('?')
        $answer = Read-TpmResetRestoreAnswer -Intro 'Any answer other than YES cancels, and nothing is changed.' -Prompt 'Type YES to put it back'
        $answer | Should -Be '?'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
        Get-ScreenText | Should -Not -Match 'Typing \?'
    }

    It 'puts the same note in front of every other typed-word question that reads with Read-HostSafe' {
        # The REMOVE, reinitialize and PostgreSQL restore questions are inside large functions; this reads the source so none can lose its note.
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$errors)
        $asks = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Read-HostSafe' -and @($node.CommandElements).Count -gt 1 -and $node.CommandElements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $node.CommandElements[1].Value -match '^\s*Type (YES|REMOVE)\b' }, $true))
        $asks.Count | Should -Be 3
        foreach ($ask in $asks) {
            $statement = $ask
            while ($statement.Parent -isnot [System.Management.Automation.Language.NamedBlockAst] -and $statement.Parent -isnot [System.Management.Automation.Language.StatementBlockAst]) { $statement = $statement.Parent }
            $siblings = @($statement.Parent.Statements)
            $siblings[[array]::IndexOf($siblings, $statement) - 1].Extent.Text | Should -Be 'Write-TpmSupportShortcutConfirmNote'
        }
    }
}

Describe 'A failed log write never puts the raw error on the screen' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Read-Host {
            $script:asked.Add([string]$Prompt)
            if ($script:answers.Count -gt 0) { return $script:answers.Dequeue() }
            return $null
        }
        Mock Exit-TpmProcess { throw 'Input ended: the test ran out of answers.' }
        Mock Write-Host { $script:screen.Add((@($Object) -join ' ')) }
        Mock Write-TpmText { $script:screen.Add([string]$Text) }
        Mock Get-TpmConsoleCursorPosition { [pscustomobject]@{ Left = 0; Top = $script:fakeRow } }
        Mock Get-TpmSupportShortcutWindowTop { $script:fakeTop }
        Mock Invoke-TpmSupportPackageNow { throw 'disk full' }
        $script:logPath = $TestDrive
        $script:logWarnShown = $false
    }
    AfterEach { $script:logPath = Join-Path $TestDrive 'test.log' }

    It 'keeps the failure text off the screen until D, even though the log cannot be written' {
        # Who it protects: a tester whose disk is full or read-only: the package fails AND the log cannot take the line.
        Write-Log 'probe: this one is echoed because the log cannot be written'
        Get-ScreenText | Should -Match 'UNLOGGED'
        Get-ScreenText | Should -Match 'could not be opened for writing'
        Get-ScreenText | Should -Not -Match 'Access to the path|denied|UnauthorizedAccess'
        $script:screen.Clear()
        $script:answers.Enqueue('?'); $script:answers.Enqueue(''); $script:answers.Enqueue('N')
        Read-HostSafe -Prompt '  Go on? (Y/N)' | Should -Be 'N'
        Get-ScreenText | Should -Match 'The support package could not be made\. Your place is kept\.'
        Get-ScreenText | Should -Not -Match 'disk full'
    }
}

Describe 'The shortcut is turned on at start-up, once TPM''s own folders exist, and again by the main loop' {
    BeforeAll {
        # Neither the start-up code nor the loop can be run in-process, so these tests read them.
        $tokens = $null; $errors = $null
        $script:ShortcutAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$errors)
    }

    It 'sets Ready from Test-TpmInteractiveInput -Unattended in the main loop and forgets the hint row, before the first menu question' {
        # Removing the Ready assignment would leave the shortcut off for every player; the child-process test below covers the off state.
        $ast = $script:ShortcutAst
        $menuAsk = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Read-MainMenuChoiceResponsive' -and $node.Extent.Text -match 'Enter 1-' }, $true))[0]
        $loop = $menuAsk
        while ($null -ne $loop -and $loop -isnot [System.Management.Automation.Language.WhileStatementAst]) { $loop = $loop.Parent }
        $loop | Should -Not -BeNullOrEmpty
        $assignments = @($loop.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:TpmSupportShortcutReady' }, $true))
        $assignments.Count | Should -Be 1
        $assignments[0].Right.Extent.Text | Should -Be 'Test-TpmInteractiveInput -Unattended:$Unattended'
        $assignments[0].Extent.StartOffset | Should -BeLessThan $menuAsk.Extent.StartOffset
        $hintReset = @($loop.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:TpmSupportHintRow' }, $true))
        $hintReset.Count | Should -Be 1
        $hintReset[0].Extent.StartOffset | Should -BeLessThan $menuAsk.Extent.StartOffset
    }

    It 'also sets it once at start-up: after the owned folders are made and the tidy-up offer is over, before the first start-up question that follows' {
        # Who it protects: a player stuck at a start-up question after TPM's folders exist (for example the TeknoParrot update notice): ? must work there.
        # It must not work earlier: before the folders exist there is no place for the ZIP, and the tidy-up offer is asked while its files are still being moved.
        $ast = $script:ShortcutAst
        $assignments = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:TpmSupportShortcutReady' }, $true))
        $assignments.Count | Should -Be 3 -Because 'the declaration at the top, start-up and the main loop'
        $startup = @($assignments | Where-Object {
            $node = $_.Parent
            while ($null -ne $node -and $node -isnot [System.Management.Automation.Language.WhileStatementAst] -and $node -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $node = $node.Parent }
            $null -eq $node -and $_.Right.Extent.Text -eq 'Test-TpmInteractiveInput -Unattended:$Unattended'
        })
        $startup.Count | Should -Be 1
        $folders = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:TpmOwnedLayout' -and $node.Right.Extent.Text -like 'Initialize-TpmOwnedLayout*' }, $true))
        $folders.Count | Should -Be 1
        $tidyUp = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-TpmOwnedMigration' }, $true))
        $tidyUp.Count | Should -Be 1
        $notice = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Show-TpmTeknoParrotUpdateNotice' }, $true))
        $notice.Count | Should -Be 1
        $startup[0].Extent.StartOffset | Should -BeGreaterThan $folders[0].Extent.StartOffset
        $startup[0].Extent.StartOffset | Should -BeGreaterThan $tidyUp[0].Extent.StartOffset
        $startup[0].Extent.StartOffset | Should -BeLessThan $notice[0].Extent.StartOffset
    }
}

Describe 'Main menu with piped input: ? is an invalid choice, not a support package' {
    BeforeDiscovery {
        $script:MenuHosts = @(@{ Name = 'Windows PowerShell 5.1'; Exe = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') })
        $pwshCommand = Get-Command -Name pwsh.exe -ErrorAction SilentlyContinue
        if ($pwshCommand) { $script:MenuHosts += @{ Name = 'PowerShell 7'; Exe = $pwshCommand.Source } }
    }

    It '<Name>: the real product at the main menu takes ? as an invalid choice, makes no ZIP, and the next piped answer Q still quits' -ForEach $script:MenuHosts {
        # Who it protects: a script or tester piping answers ("?" then "Q"): the old dispatch made a ZIP and the O/B question after it used up the Q.
        $fixtureRoot = Join-Path $TestDrive ('menu-' + [guid]::NewGuid().ToString('N'))
        $scriptsRoot = Join-Path $fixtureRoot 'scripts'
        $tpRoot = Join-Path $fixtureRoot 'tp'
        $localAppData = Join-Path $fixtureRoot 'localappdata'
        New-Item -ItemType Directory -Path $scriptsRoot, (Join-Path $tpRoot 'UserProfiles'), (Join-Path $tpRoot 'GameProfiles'), $localAppData -Force | Out-Null
        $repoScripts = Join-Path $PSScriptRoot '..\scripts'
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1') -Destination $fixtureRoot
        foreach ($name in 'TpmRequiredPatchEngine.ps1', 'TpmRequiredPatchRecipes.json', 'TpmProgress.psm1') { Copy-Item -LiteralPath (Join-Path $repoScripts $name) -Destination $scriptsRoot }
        [System.IO.File]::WriteAllText((Join-Path $tpRoot 'TeknoParrotUi.exe'), '')
        # No update check and no game-rules download: the child must never use the network.
        $config = [ordered]@{ TeknoParrotRoot = $tpRoot; GamesInstallFolder = $tpRoot; CheckForUpdatesOnStartup = $false; GameRulesUpdate = $false }
        [System.IO.File]::WriteAllText((Join-Path $fixtureRoot 'TeknoParrot-Manager.config.json'), ($config | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
        $stdinPath = Join-Path $fixtureRoot 'stdin.txt'
        # The saved-settings question (Y) , the DAT index offer (N, never download) and the offer to tidy its own files (N) come first; then the main menu gets ? and Q.
        [System.IO.File]::WriteAllText($stdinPath, "Y`r`nN`r`nN`r`n?`r`nQ`r`n")
        $stdoutPath = Join-Path $fixtureRoot 'stdout.txt'
        $stderrPath = Join-Path $fixtureRoot 'stderr.txt'

        # The product writes ConfigLocator.json under the user's real local data folder, and changing LOCALAPPDATA does not move it. This test never runs the child
        # unless the product can be told to write its locator into the fixture; the real per-user ConfigLocator.json must not be touched by a test run.
        [System.IO.File]::ReadAllText((Join-Path $fixtureRoot 'TeknoParrot-Manager.ps1')) | Should -Match 'TPM_TEST_CONFIG_LOCATOR_PATH' -Because 'without the override the child would write the real ConfigLocator.json'
        $fixtureLocator = Join-Path $fixtureRoot 'locator\ConfigLocator.json'
        $savedLocalAppData = $env:LOCALAPPDATA
        $savedLocator = $env:TPM_TEST_CONFIG_LOCATOR_PATH
        $env:LOCALAPPDATA = $localAppData
        $env:TPM_TEST_CONFIG_LOCATOR_PATH = $fixtureLocator
        try {
            $process = Start-Process -FilePath $Exe -ArgumentList @('-NoProfile', '-File', (Join-Path $fixtureRoot 'TeknoParrot-Manager.ps1')) -WorkingDirectory $fixtureRoot -RedirectStandardInput $stdinPath -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -NoNewWindow -PassThru
            [void]$process.Handle
            if (-not $process.WaitForExit(120000)) { try { $process.Kill() } catch {}; throw 'The product did not end within 120 seconds.' }
            $process.WaitForExit()
        } finally { $env:LOCALAPPDATA = $savedLocalAppData; $env:TPM_TEST_CONFIG_LOCATOR_PATH = $savedLocator }

        $stdout = if (Test-Path -LiteralPath $stdoutPath) { [System.IO.File]::ReadAllText($stdoutPath) } else { '' }
        $childLog = Join-Path $fixtureRoot 'TeknoParrot-Manager.log'
        $tail = $stdout.Substring([Math]::Max(0, $stdout.Length - 1500)) + $(if (Test-Path -LiteralPath $childLog) { "`n--- log ---`n" + ((Get-Content -LiteralPath $childLog -Tail 12) -join "`n") } else { '' })
        $process.ExitCode | Should -Be 0 -Because ('the Q after the ? must reach the main menu and quit. Output ended: ' + $tail)
        Test-Path -LiteralPath $fixtureLocator | Should -BeFalse -Because 'the answer N kept the settings in the script folder, so no settings file exists in the managed folder and no settings locator is saved'
        @(Get-ChildItem -LiteralPath $fixtureRoot -Recurse -Filter '*.zip' -File -ErrorAction SilentlyContinue).Count | Should -Be 0
        $stdout | Should -Match 'Invalid choice\. Enter 1-\d+\. Commands: H = Help, L = View Log, Q = Quit\.' -Because ('the notice must not offer ? where it does not work. Output ended: ' + $tail)
        $stdout | Should -Not -Match 'You are back where you were|Support package created|Input ended unexpectedly'
    }
}

Describe 'The shortcut flag when only some functions are loaded' {
    It 'is off, not an error, when the flag was never set, even under strict mode' {
        # Who it protects: every test or fixture that loads Read-HostSafe without the main script's variables; strict mode made them fail on an unset flag.
        Remove-Variable -Name TpmSupportShortcutReady -Scope Script -ErrorAction SilentlyContinue
        Set-StrictMode -Version Latest
        try { Test-TpmSupportShortcutOn | Should -BeFalse } finally { Set-StrictMode -Off }
    }
}

Describe 'The settings locator path' {
    It 'follows TPM_TEST_CONFIG_LOCATOR_PATH when a test sets it, and is the per-user folder otherwise' {
        $saved = $env:TPM_TEST_CONFIG_LOCATOR_PATH
        try {
            $env:TPM_TEST_CONFIG_LOCATOR_PATH = (Join-Path $TestDrive 'own\ConfigLocator.json')
            Get-TpmConfigLocatorPath | Should -Be (Join-Path $TestDrive 'own\ConfigLocator.json')
            $env:TPM_TEST_CONFIG_LOCATOR_PATH = $null
            Get-TpmConfigLocatorPath | Should -Match 'TeknoParrotManager\\State\\ConfigLocator\.json$'
        } finally { $env:TPM_TEST_CONFIG_LOCATOR_PATH = $saved }
    }
}
