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
        $script:screen = New-Object System.Collections.Generic.List[string]
        $script:events = New-Object System.Collections.Generic.List[string]
        $script:asked = New-Object System.Collections.Generic.List[string]
        $script:answers = New-Object System.Collections.Generic.Queue[string]
        foreach ($answer in $Answers) { $script:answers.Enqueue($answer) }
        $script:onAsk = $null
        $script:fakeRow = 2
        $script:fakeHeight = 30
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
        return (Get-ChildItem -LiteralPath $Folder -Filter '*.zip' | Sort-Object LastWriteTimeUtc | Select-Object -Last 1).FullName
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
        Mock Get-TpmSupportShortcutHeight { $script:fakeHeight }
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
        @{ Why = 'the main menu loop has not turned the shortcut on'; Ready = $false; HasLayout = $true }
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

    It 'does not offer the shortcut in the ReShade look picker' {
        # Who it protects: a player in the picker with the live preview window, where a package would hide the preview.
        $script:answers.Enqueue('?')
        Read-TpmReShadeTerminalInput -Prompt 'Pick a look' -PumpPreviewMessages $false | Should -Be '?'
        Should -Invoke Invoke-TpmSupportPackageNow -Times 0 -Exactly
        $function = $script:ProductionSource.Substring($script:ProductionSource.IndexOf('function Read-TpmReShadeTerminalInput'))
        $function = $function.Substring(0, $function.IndexOf("`r`nfunction ", 10))
        $calls = [regex]::Matches($function, 'Read-HostSafe \$Prompt[^\r\n]*')
        $calls.Count | Should -Be 4
        foreach ($call in $calls) { $call.Value | Should -Match '-NoSupportShortcut' }
    }
}

Describe 'The hint line shows again only when the last one is off screen' {
    BeforeEach {
        Initialize-ShortcutTest
        Mock Write-Host { $script:screen.Add((@($Object) -join ' ')) }
        Mock Get-TpmConsoleCursorPosition { if ($script:rowThrows) { throw 'no console' }; [pscustomobject]@{ Left = 0; Top = $script:fakeRow } }
        Mock Get-TpmSupportShortcutHeight { $script:fakeHeight }
    }

    It 'is printed the first time, not while it is still on screen, and again after the window is cleared or the hint scrolled away' {
        $hints = { @($script:screen | Where-Object { $_ -match 'Something wrong\? Type \? and press Enter to make a support package\.' }).Count }
        $script:fakeRow = 2;  Write-TpmSupportShortcutHint; (& $hints) | Should -Be 1
        $script:fakeRow = 9;  Write-TpmSupportShortcutHint; (& $hints) | Should -Be 1
        $script:fakeRow = 31; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 1
        $script:fakeRow = 32; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 2
        $script:fakeRow = 40; Write-TpmSupportShortcutHint; (& $hints) | Should -Be 2
        $script:fakeRow = 0;  Write-TpmSupportShortcutHint; (& $hints) | Should -Be 3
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
        Mock Get-TpmSupportShortcutHeight { $script:fakeHeight }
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

    It 'says the package could not be made, keeps the place, and asks the same question again' {
        # Who it protects: a tester whose package fails (disk full) and who still needs to finish the question they were on.
        $ctx = New-ParkedWorkflow
        Mock Invoke-TpmSupportPackageNow { throw 'disk full' }
        $script:answers.Enqueue('?'); $script:answers.Enqueue('N')
        $answer = Read-TpmWorkflowInput -Context $ctx -Prompt 'Go on? (Y/N)'
        $answer | Should -Be 'N'
        [object]::ReferenceEquals($script:ActiveTpmWorkflowStatus, $ctx) | Should -BeTrue
        $script:asked.Count | Should -Be 2
        $script:asked[1] | Should -Be $script:asked[0]
        Get-ScreenText | Should -Match 'The support package could not be made\. Your place is kept\.'
        Get-ScreenText | Should -Match 'You are back where you were\. Nothing was changed\.'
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
    It 'resolves ? to the support shortcut and every other command as before' {
        (Resolve-MainMenuCommand -InputText '?' -MaxNumber 18) | Should -Be 'S'
        (Resolve-MainMenuCommand -InputText ' ? ' -MaxNumber 18) | Should -Be 'S'
        foreach ($number in 1..18) { (Resolve-MainMenuCommand -InputText ([string]$number) -MaxNumber 18) | Should -Be ([string]$number) }
        foreach ($letter in 'H', 'h', 'L', 'l', 'Q', 'q') { (Resolve-MainMenuCommand -InputText $letter -MaxNumber 18) | Should -Be $letter.ToUpperInvariant() }
        (Resolve-MainMenuCommand -InputText '19' -MaxNumber 18) | Should -BeNullOrEmpty
        (Resolve-MainMenuCommand -InputText '??' -MaxNumber 18) | Should -BeNullOrEmpty
    }

    It 'tells the player about ? in Help, under Other, next to the support package line' {
        $lines = @(Get-MainMenuHelpLines)
        $other = [array]::IndexOf($lines, '  Other:')
        $questionLine = [array]::IndexOf($lines, '  ? Type ? and press Enter at any question to make a support package.')
        $questionLine | Should -BeGreaterThan $other
        $lines[$questionLine - 1] | Should -Match 'Create a support package\.'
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
