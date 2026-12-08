#Requires -Module Pester

BeforeAll {
    $sourcePath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $script:Rc95Ast = [System.Management.Automation.Language.Parser]::ParseFile($sourcePath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Could not parse TeknoParrot Manager.' }
    $functions = $script:Rc95Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    $functionFile = Join-Path $TestDrive 'rc95-functions.ps1'
    [IO.File]::WriteAllText($functionFile, (($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    # Execute only selected production statements, in source order, against the fixture.
    function Get-Rc95Statements {
        param([scriptblock]$Predicate)
        $nodes = @($script:Rc95Ast.FindAll($Predicate, $true) | Sort-Object { $_.Extent.StartOffset })
        return [scriptblock]::Create(($nodes.Extent.Text -join "`r`n").Replace('$PSScriptRoot', '$TestDrive'))
    }
}

Describe 'Managed log at startup' {
    It 'uses the default 10 MB cap, keeps one previous log, and keeps logging when rotation is blocked (<Blocked>)' -ForEach @(
        @{ Blocked = $false }, @{ Blocked = $true }
    ) {
        $startup = Get-Rc95Statements {
            param($n)
            ($n -is [System.Management.Automation.Language.PipelineAst] -and
                $n.Extent.Text -match '^(\[void\]\(Invoke-TpmLogRotation\b|Write-Log "Validated\. tpRoot=)') -or
            ($n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left.Extent.Text -ceq '$logPath' -and $n.Right.Extent.Text -ceq '$script:TpmOwnedLayout.LogPath')
        }
        $folder = Join-Path $TestDrive "logs-$Blocked"
        [void][IO.Directory]::CreateDirectory($folder)
        $current = Join-Path $folder 'TeknoParrot-Manager.log'
        $previous = Join-Path $folder 'TeknoParrot-Manager.previous.log'
        [IO.File]::WriteAllText($current, ('a' * (10MB + 1)))
        if ($Blocked) { [void][IO.Directory]::CreateDirectory($previous) }
        else { [IO.File]::WriteAllText($previous, 'older run') }
        $script:TpmOwnedLayout = [pscustomobject]@{ LogPath = $current }
        $logPath = Join-Path $TestDrive 'legacy-startup.log'
        $tpRoot = $folder; $gamesInstallFolder = $folder

        . $startup

        $text = [IO.File]::ReadAllText($current)
        $text | Should -Match 'Validated\. tpRoot='
        if ($Blocked) {
            $text.StartsWith('aaaa') | Should -BeTrue
            Test-Path -LiteralPath $previous -PathType Container | Should -BeTrue
        } else {
            $text.StartsWith('[') | Should -BeTrue
            (Get-Item -LiteralPath $previous).Length | Should -Be (10MB + 1)
            @(Get-ChildItem -LiteralPath $folder).Count | Should -Be 2
        }
    }
}

Describe 'Startup prompt order' {
    It 'checks for a manager update before asking whether to use saved settings' {
        $startup = Get-Rc95Statements {
            param($n)
            ($n -is [System.Management.Automation.Language.IfStatementAst] -and
                $n.Clauses[0].Item1.Extent.Text -ceq '$checkForUpdatesOnStartup -and -not $Unattended -and -not $isPostgresRecoveryResume') -or
            ($n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -ceq '$tpmOfferSavedConfig') -or
            ($n -is [System.Management.Automation.Language.PipelineAst] -and $n.Extent.Text -ceq '. $tpmOfferSavedConfig' -and
                $n.Parent -is [System.Management.Automation.Language.NamedBlockAst])
        }
        $configPath = Join-Path $TestDrive 'config.json'
        @{ TeknoParrotRoot = (Join-Path $TestDrive 'emulator'); GamesInstallFolder = (Join-Path $TestDrive 'games') } |
            ConvertTo-Json | Set-Content -LiteralPath $configPath -Encoding Ascii
        $script:Rc95Calls = [Collections.Generic.List[string]]::new()
        Mock Invoke-StartupUpdateCheck {
            $script:Rc95Calls.Add('update')
            [pscustomobject]@{ Outcome = 'NO_OP'; ReasonCode = 'UPDATE_ALREADY_CURRENT' }
        }
        Mock Test-TpmTransactionResult { $true }
        Mock Read-TpmYesNo { $script:Rc95Calls.Add('settings'); 'N' }
        Mock Show-TpmStartupSummary {}
        Mock Write-TpmText {}
        Mock Write-Host {}
        Mock Write-Log {}
        $checkForUpdatesOnStartup = $true; $Unattended = $false; $isPostgresRecoveryResume = $false

        . $startup

        ($script:Rc95Calls -join ',') | Should -BeExactly 'update,settings'
    }
}

Describe 'AutoSync with no newly extracted games' {
    It 'shows and saves action items only when something needs the player (<NeedsAction>)' -ForEach @(
        @{ NeedsAction = $false }, @{ NeedsAction = $true }
    ) {
        $reporting = Get-Rc95Statements {
            param($n)
            ($n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left.Extent.Text -in @('$skipAutoSyncRegistration', '$testAnyAction', '$registrationNextSteps')) -or
            ($n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left.Extent.Text -ceq '$hasAnyAction' -and
                @($n.Parent.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] } | ForEach-Object { $_.Left.Extent.Text }) -ccontains '$testAnyAction') -or
            ($n -is [System.Management.Automation.Language.IfStatementAst] -and
                $n.Clauses[0].Item1.Extent.Text -in @('$skipAutoSyncRegistration', '$hasAnyAction'))
        }
        $actionPath = Join-Path $TestDrive "action-$NeedsAction.txt"
        $script:TpmOwnedLayout = [pscustomobject]@{ ActionItemsPath = $actionPath }
        $script:Rc95Shown = [Collections.Generic.List[string]]::new()
        Mock Write-Host { param($Object) $script:Rc95Shown.Add([string]$Object) }
        Mock Write-TpmText { $script:Rc95Shown.Add([string]$Text) }
        Mock Write-Log {}
        Mock Close-TpmRegistrationLedgerOperations {}
        Mock Invoke-TpmProgressGroup { throw 'AutoSync must not register already extracted games.' }
        $mode = 'AutoSync'; $registrationFolders = @(); $dryRunActive = $false
        $manualRegData = @{}; $amb2 = @(); $nf = @(); $controlReadinessItems = @()
        $compatWarnings = @{ PathTooLong = @(); DllMismatch = @(); GpuIncompatible = @(); BiosMissing = @(); ExeMissing = @() }
        $onboardingFollowUp = [Collections.Generic.List[string]]::new()
        $action = 'Registration: reconnect the game drive.'
        if ($NeedsAction) { $onboardingFollowUp.Add($action) }
        $gameNotesWritten = $false; $rsSetupDone = $false; $dgSetupDone = $false

        . $reporting

        $result.Outcome | Should -Be 'NO_OP'
        $screen = (@($script:Rc95Shown.ToArray()) + @($registrationNextSteps.Next) + @($registrationNextSteps.DetailBlocks | ForEach-Object { $_.Lines })) -join "`n"
        if ($NeedsAction) {
            $screen | Should -Match 'ACTION REQUIRED'
            $screen | Should -Match ([regex]::Escape($actionPath))
            $screen | Should -Match ([regex]::Escape($action))
            [IO.File]::ReadAllText($actionPath) | Should -Match ([regex]::Escape($action))
        } else {
            $screen | Should -Not -Match 'ACTION REQUIRED|Action items saved to'
            $screen | Should -Not -Match ([regex]::Escape($actionPath))
            Test-Path -LiteralPath $actionPath | Should -BeFalse
        }
    }
}
