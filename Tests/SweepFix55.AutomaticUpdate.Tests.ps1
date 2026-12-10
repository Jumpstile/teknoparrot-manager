#Requires -Module Pester

# Self-update: after a typed Y (Y/N/V question, see Fix435.UpdateChoices) TPM installs a newer release and then starts the new version itself.
#   startup check - a newer release is installed after a typed Y; nothing is shown when offline, already current, or on a bad answer
#   menu 16       - the same question and install, one result line, and one pause before the menu redraws (the redraw clears the screen)
#   handler       - restart is decided by ProductState: an installed update restarts even when cleanup left files; only UNKNOWN stops
#   safety        - a folder TPM cannot write to and a second window that is already updating stop the update before any download
# The product is never run: function definitions and two named top-level statements (the startup hook and the menu 16 block) are
# taken from the parsed script (AST) and run against synthetic fixtures in $TestDrive. The release query, the installer and the
# child TPM process are mocks. What this CANNOT prove: a real restart on a real PC, a real GitHub download, a real second window.
# Each It names the product change that makes it fail.

BeforeAll {
    # The real New-Object, for the default mock in BeforeEach (Pester 6 throws for a call that no filtered mock matches).
    $script:AuRealNewObject = Get-Command New-Object -CommandType Cmdlet
    $script:AuScriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $script:AuAst = [System.Management.Automation.Language.Parser]::ParseFile($script:AuScriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The production script could not be parsed.' }
    $functionNodes = @($script:AuAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'au-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($functionNodes | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    # Values the production script sets in its body (function extraction never runs them).
    $ScriptVersion = '1.0'
    $ReleaseCandidateLabel = 'RC9.5'
    $DisplayVersion = 'v1.0 RC9.5'
    $DryRun = $false

    # The progress bar is not under test. A plain function runs the action inside the caller's scope chain; a Mock body would not see $ScriptPath.
    function Invoke-TpmProgressGroup { param([string]$Title, [scriptblock]$Action) & $Action }

    function Get-AuTopLevelIf {
        param([string]$ConditionText)
        $found = @($script:AuAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -ceq $ConditionText }, $true))
        if ($found.Count -ne 1) { throw ('Expected one if-statement "{0}", found {1}.' -f $ConditionText, $found.Count) }
        return $found[0].Extent.Text
    }
    # The two blocks run as written; only the script folder and the exit are replaced so the test process is never ended.
    $script:AuHookText = (Get-AuTopLevelIf -ConditionText '$checkForUpdatesOnStartup -and -not $Unattended -and -not $isPostgresRecoveryResume').Replace('$PSScriptRoot', '$auScriptRoot').Replace('exit $startupUpdateExitCode', '$script:AuExitCode = $startupUpdateExitCode; continue')
    $script:AuMenuText = (Get-AuTopLevelIf -ConditionText '$mode -eq "CheckForUpdates"').Replace('$PSScriptRoot', '$auScriptRoot').Replace('exit $updateExitCode', '$script:AuExitCode = $updateExitCode; continue')

    # The temporary-folder decision is one assignment above the hook's if-block (it is not inside the block the tests run). It runs here as
    # written, with only the script folder replaced, so a wrong or inverted computation fails a test.
    function Get-AuTopLevelAssignment {
        param([string]$VariableText)
        $found = @($script:AuAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -ceq $VariableText }, $true))
        if ($found.Count -ne 1) { throw ('Expected one assignment to {0}, found {1}.' -f $VariableText, $found.Count) }
        return $found[0].Extent.Text
    }
    $script:AuTempGuardText = (Get-AuTopLevelAssignment -VariableText '$runningFromTemp').Replace('$PSScriptRoot', '$auScriptRoot')
    function Get-AuRunningFromTemp {
        param([string]$Root)
        $auScriptRoot = $Root
        . ([scriptblock]::Create($script:AuTempGuardText))
        return $runningFromTemp
    }

    # Runs one extracted block with the given variables. A "continue" in the block (as in the menu loop) ends the foreach.
    function Invoke-AuBlock {
        param([string]$Text, [hashtable]$Variables)
        foreach ($key in $Variables.Keys) { Set-Variable -Name $key -Value $Variables[$key] }
        $script:AuExitCode = $null
        foreach ($once in 1) { . ([scriptblock]::Create($Text)) }
        return $script:AuExitCode
    }
    function Invoke-AuStartup {
        param([string]$Root, [bool]$OptIn = $true, [string]$UpdatedFrom = '')
        $script:TpmUpdatedFrom = $UpdatedFrom
        return Invoke-AuBlock -Text $script:AuHookText -Variables @{ checkForUpdatesOnStartup = $OptIn; Unattended = $false; isPostgresRecoveryResume = $false; runningFromTemp = $false; auScriptRoot = $Root }
    }
    function Invoke-AuMenu {
        param([string]$Root)
        return Invoke-AuBlock -Text $script:AuMenuText -Variables @{ mode = 'CheckForUpdates'; auScriptRoot = $Root }
    }

    function New-AuRelease {
        param([string]$Tag = 'v1.0-RC9.6', [string]$Digest = ('sha256:' + ('0' * 64)))
        return [pscustomobject]@{ TagName = $Tag; Name = $Tag; Body = 'Notes.'; AssetName = 'x.zip'; DownloadUrl = "https://github.com/Jumpstile/teknoparrot-manager/releases/download/$Tag/x.zip"; SizeBytes = 1; Digest = $Digest }
    }

    # A ZIP that holds TeknoParrot-Manager.ps1 and, when ExtraFiles is given (relative path -> text), those files too: a multi-file release.
    function New-AuZipBytes {
        param([string]$ScriptText, [hashtable]$ExtraFiles = @{})
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $folder = Join-Path ([System.IO.Path]::GetTempPath()) ('au-zip-' + [guid]::NewGuid().ToString('N'))
        $zipPath = $folder + '.zip'
        [void][System.IO.Directory]::CreateDirectory($folder)
        try {
            [System.IO.File]::WriteAllText((Join-Path $folder 'TeknoParrot-Manager.ps1'), $ScriptText, (New-Object System.Text.UTF8Encoding $false))
            foreach ($extraName in $ExtraFiles.Keys) {
                $extraPath = Join-Path $folder $extraName
                [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($extraPath))
                [System.IO.File]::WriteAllText($extraPath, [string]$ExtraFiles[$extraName], (New-Object System.Text.UTF8Encoding $false))
            }
            [System.IO.Compression.ZipFile]::CreateFromDirectory($folder, $zipPath)
            return , ([System.IO.File]::ReadAllBytes($zipPath))
        } finally {
            Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        }
    }

    # Valid transaction results shaped like the ones Invoke-ManagerUpdateInstall returns for each ending.
    function New-AuInstallResult {
        param([ValidateSet('Installed', 'InstalledCleanupLeft', 'RolledBack', 'Failed', 'Unknown')][string]$Kind, [string]$Tag = 'v1.0-RC9.6')
        $backup = [pscustomobject]@{ Required = $true; Attempted = $true; Created = $true; Verified = $true; RootPath = $null; Items = @('manager-script'); FailureStage = $null; FailureCode = $null }
        $cleanupDone = [pscustomobject]@{ Attempted = $true; Completed = $true; ResiduePresent = $false; ResiduePaths = @(); ResidueItems = @(); Error = $null }
        $details = [pscustomobject]@{ ReleaseTag = $Tag }
        $result = switch ($Kind) {
            'Installed' {
                New-TpmManagerUpdateTransactionResult -Outcome 'SUCCEEDED' -ProductState 'INTENDED' -Summary 'The update was installed and verified.' -Backup $backup -Cleanup $cleanupDone `
                    -MutationStarted:$true -MutationCompleted:$true -FinalAttempted:$true -FinalPassed:$true -FinalChecks @('Installed manager script exists.') -ReasonCode 'UPDATE_INSTALLED_VERIFIED' -TechnicalDetails $details
            }
            'InstalledCleanupLeft' {
                $cleanupLeft = [pscustomobject]@{ Attempted = $true; Completed = $false; ResiduePresent = $false; ResiduePaths = @(); ResidueItems = @(); Error = 'A file could not be cleaned up.' }
                New-TpmManagerUpdateTransactionResult -Outcome 'ACTION_REQUIRED' -ProductState 'INTENDED' -Summary 'The update was installed and verified, but TeknoParrot Manager could not complete all cleanup checks.' -Backup $backup -Cleanup $cleanupLeft `
                    -MutationStarted:$true -MutationCompleted:$true -FinalAttempted:$true -FinalPassed:$true -FinalChecks @('Installed manager script exists.') -ReasonCode 'UPDATE_INSTALLED_VERIFIED' -TechnicalDetails $details
            }
            'RolledBack' {
                $rollback = [pscustomobject]@{ Attempted = $true; Completed = $true; Verified = $true; Items = @('manager-script'); EvidenceRoot = $null; FailedItems = @(); Errors = @() }
                New-TpmManagerUpdateTransactionResult -Outcome 'ROLLED_BACK_VERIFIED' -ProductState 'UNCHANGED' -Summary 'The update was not installed. TeknoParrot Manager restored the previous manager file.' -Backup $backup -Cleanup $cleanupDone -Rollback $rollback `
                    -MutationStarted:$true -FinalAttempted:$true -FinalPassed:$true -FinalChecks @('The original manager script was restored.') -ReasonCode 'UPDATE_ROLLBACK_VERIFIED' -TechnicalDetails $details
            }
            'Failed' {
                New-TpmManagerUpdateTransactionResult -Outcome 'FAILED_BEFORE_MUTATION' -ProductState 'UNCHANGED' -Summary 'The update was not installed. Your current TeknoParrot Manager was not changed.' -ReasonCode 'UPDATE_DOWNLOAD_FAILED' -TechnicalDetails $details
            }
            'Unknown' {
                $rollbackFailed = [pscustomobject]@{ Attempted = $true; Completed = $false; Verified = $false; Items = @('manager-script'); EvidenceRoot = $null; FailedItems = @('manager-script'); Errors = @('not proven') }
                New-TpmManagerUpdateTransactionResult -Outcome 'ACTION_REQUIRED' -ProductState 'UNKNOWN' -Summary 'The update needs attention. TeknoParrot Manager could not confirm which of its files are active.' -Backup $backup -Cleanup $cleanupDone -Rollback $rollbackFailed `
                    -MutationStarted:$true -FinalAttempted:$false -FinalPassed:$false -ReasonCode 'UPDATE_ROLLBACK_UNVERIFIED' -TechnicalDetails $details
            }
        }
        if (-not (Test-TpmTransactionResult -Result $result)) { throw "The $Kind fixture is not a valid transaction result." }
        return $result
    }

    # A stand-in for the named mutex: records how often it was released and disposed. The abandoned one is a real .NET object, so its
    # exception reaches the product the same way an exception of a real Mutex does (a script method would wrap it differently).
    if (-not ('TpmTestAbandonedLock' -as [type])) {
        Add-Type -TypeDefinition @'
public class TpmTestAbandonedLock {
    public int Released;
    public int Disposed;
    public bool WaitOne(int milliseconds) { throw new System.Threading.AbandonedMutexException(); }
    public void ReleaseMutex() { Released++; }
    public void Dispose() { Disposed++; }
}
'@
    }
    function New-AuFakeLock {
        param([bool]$Free = $true, [bool]$Abandoned = $false)
        if ($Abandoned) { return [TpmTestAbandonedLock]::new() }
        $lock = [pscustomobject]@{ Free = $Free; Released = 0; Disposed = 0 }
        $lock | Add-Member -MemberType ScriptMethod -Name WaitOne -Value { param($Milliseconds) return $this.Free }
        $lock | Add-Member -MemberType ScriptMethod -Name ReleaseMutex -Value { $this.Released++ }
        $lock | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed++ }
        return $lock
    }

    # The Y/N/V question screen is tested in Fix435.UpdateChoices; these tests are about what follows the answer.
    function Get-AuScreenWithoutQuestion {
        return @($script:AuScreen | Where-Object { $_ -notmatch '^(A new version of TeknoParrot Manager is ready\.|You have: |New version: |[YNVD] = )' })
    }

    # What the player sees of menu 16 apart from its header and "Checking for updates...".
    function Get-AuMenuResultLines {
        return @(Get-AuScreenWithoutQuestion | Where-Object { $_ -notin @('', '--------------------------------------------', ' Check for Updates', '  Checking for updates...') })
    }
}

Describe 'Automatic self-update' {
    BeforeEach {
        $script:AuScreen = New-Object System.Collections.Generic.List[string]
        $script:AuLog = New-Object System.Collections.Generic.List[string]
        $script:AuLock = New-AuFakeLock -Free $true
        $script:AuChild = $null
        Mock Write-Host { [void]$script:AuScreen.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:AuScreen.Add([string]$Text) }
        Mock Write-Log { [void]$script:AuLog.Add([string]$msg) }
        Mock Read-TpmChoice { 'Y' }   # the player types Y; tests about the question itself are in Fix435.UpdateChoices
        Mock Read-TpmYesNo { throw 'No question may be asked.' }
        Mock Read-HostSafe { '' }
        Mock Test-TpmInteractiveInput { $true }
        Mock Get-TpmManagerUpdateSkipPath { Join-Path $TestDrive 'no-skip\skipped-release.json' }
        Mock Start-TpmChildAndWait { $script:AuChild = [pscustomobject]@{ FilePath = $FilePath; Arguments = $Arguments; UpdatedFrom = $env:TPM_UPDATED_FROM }; return 0 }
        # Every other New-Object call still runs for real: Pester 6 throws for a call no filter matches when there is no default mock.
        Mock New-Object { & $script:AuRealNewObject @PesterBoundParameters }
        Mock New-Object { $script:AuLock } -ParameterFilter { $TypeName -eq 'System.Threading.Mutex' }
        $script:AuRoot = Join-Path $TestDrive ('au-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($script:AuRoot)
        $script:AuScript = Join-Path $script:AuRoot 'TeknoParrot-Manager.ps1'
        [System.IO.File]::WriteAllText($script:AuScript, '$ScriptVersion = "1.0"', (New-Object System.Text.UTF8Encoding $false))
    }

    AfterEach {
        Remove-Item -LiteralPath 'Env:\TPM_UPDATED_FROM' -ErrorAction SilentlyContinue
        $script:TpmUpdatedFrom = ''
    }

    Context 'The startup update check installs a newer release after a typed Y' {
        It 'asks Y/N/V once and, on Y, runs the install once and shows "Updating TeknoParrot Manager to"' {
            # Mutation: drop the question (an update would install with no answer), or install on any answer but Y.
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Read-TpmChoice { 'Y' }
            Mock Invoke-ManagerUpdateInstall { New-AuInstallResult -Kind Installed }
            $null = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke Read-TpmChoice -Times 1 -Exactly
            Should -Invoke Read-TpmYesNo -Times 0 -Exactly
            Should -Invoke Invoke-ManagerUpdateInstall -Times 1 -Exactly
            $script:AuScreen | Should -Contain '  Updating TeknoParrot Manager to v1.0 RC9.6...'
            $script:AuScreen | Should -Contain '  TeknoParrot Manager updated to v1.0 RC9.6. Restarting.'
        }

        It 'shows nothing when GitHub cannot be reached and logs the reason' {
            # Mutation: print the old yellow "could not check" Summary at startup -> every offline start shows a warning nobody asked for.
            Mock Get-ManagerUpdateRelease { $null }
            $code = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke Write-Host -Times 0 -Exactly
            $code | Should -BeNullOrEmpty
            ($script:AuLog -join "`n") | Should -Match 'reason=UPDATE_RELEASE_UNAVAILABLE'
        }

        It 'shows nothing when TPM is already current' {
            # Mutation: print "No update needed" or a blank line when already current.
            Mock Get-ManagerUpdateRelease { New-AuRelease -Tag 'v1.0-RC9.5' }
            $code = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke Write-Host -Times 0 -Exactly
            Should -Invoke Write-TpmText -Times 0 -Exactly
            $code | Should -BeNullOrEmpty
            ($script:AuLog -join "`n") | Should -Match 'already current'
        }

        It 'shows nothing when GitHub gives an answer that is not a version' {
            # Mutation: show the Summary of UPDATE_RELEASE_VERSION_INVALID at startup.
            Mock Get-ManagerUpdateRelease { New-AuRelease -Tag 'not-a-version' }
            $code = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke Write-Host -Times 0 -Exactly
            $code | Should -BeNullOrEmpty
            ($script:AuLog -join "`n") | Should -Match 'reason=UPDATE_RELEASE_VERSION_INVALID'
        }

        It 'does not check at all when the player turned the startup check off' {
            # Mutation: drop $checkForUpdatesOnStartup from the condition of the startup hook.
            Mock Invoke-StartupUpdateCheck { throw 'The check must not run.' }
            $code = Invoke-AuStartup -Root $script:AuRoot -OptIn $false
            Should -Invoke Invoke-StartupUpdateCheck -Times 0 -Exactly
            $code | Should -BeNullOrEmpty
        }

        It 'does not check on the one run that an update has just started' {
            # Mutation: ignore TPM_UPDATED_FROM in the hook -> a broken release that keeps looking newer would update and restart in a loop.
            Mock Invoke-StartupUpdateCheck { throw 'The check must not run.' }
            $code = Invoke-AuStartup -Root $script:AuRoot -UpdatedFrom 'v1.0 RC9.4'
            Should -Invoke Invoke-StartupUpdateCheck -Times 0 -Exactly
            $code | Should -BeNullOrEmpty
            ($script:AuLog -join "`n") | Should -Match 'skipped -- this run started right after an update from v1\.0 RC9\.4'
        }

        It 'does not check when TPM runs from a temporary folder (opened from inside a ZIP)' {
            # Mutation: drop $runningFromTemp from the hook -> an update would change a throwaway copy and repeat on every start.
            Mock Invoke-StartupUpdateCheck { throw 'The check must not run.' }
            $script:TpmUpdatedFrom = ''
            $code = Invoke-AuBlock -Text $script:AuHookText -Variables @{ checkForUpdatesOnStartup = $true; Unattended = $false; isPostgresRecoveryResume = $false; runningFromTemp = $true; auScriptRoot = $script:AuRoot }
            Should -Invoke Invoke-StartupUpdateCheck -Times 0 -Exactly
            $code | Should -BeNullOrEmpty
            ($script:AuLog -join "`n") | Should -Match 'skipped -- TPM is running from a temporary folder'
        }
    }

    Context 'Menu 16 installs a newer release after a typed Y and keeps its result readable' {
        It 'asks Y/N/V once and installs the newer release on Y' {
            # Mutation: install without the question in Invoke-CheckForUpdates.
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Read-TpmChoice { 'Y' }
            Mock Invoke-ManagerUpdateInstall { New-AuInstallResult -Kind Installed }
            $code = Invoke-AuMenu -Root $script:AuRoot
            Should -Invoke Read-TpmYesNo -Times 0 -Exactly
            Should -Invoke Read-TpmChoice -Times 1 -Exactly
            Should -Invoke Invoke-ManagerUpdateInstall -Times 1 -Exactly
            $code | Should -Be 0
            # The new TPM starts at once: no "Press Enter" stands between the update and the restart.
            Should -Invoke Read-HostSafe -Times 0 -Exactly
        }

        It 'says only "You have the newest version" when TPM is current, then pauses once so the menu redraw does not wipe it' {
            # Mutation: print "No update needed." again, or drop the pause (the main menu clears the screen when it redraws).
            Mock Get-ManagerUpdateRelease { New-AuRelease -Tag 'v1.0-RC9.5' }
            $null = Invoke-AuMenu -Root $script:AuRoot
            @(Get-AuMenuResultLines) | Should -BeExactly @('You have the newest version (v1.0 RC9.5).')
            Should -Invoke Read-HostSafe -Times 1 -Exactly -ParameterFilter { $Prompt -eq '  Press Enter to return to menu' }
        }

        It 'says only that it could not check when GitHub cannot be reached' {
            # Mutation: bring back the long yellow "Could not check for updates (GitHub was unreachable ...)" line, or print the Summary as well.
            Mock Get-ManagerUpdateRelease { $null }
            $null = Invoke-AuMenu -Root $script:AuRoot
            @(Get-AuMenuResultLines) | Should -BeExactly @('  TeknoParrot Manager could not check for updates right now. Your current version is unchanged.')
        }
    }

    Context 'After an install, TPM starts the new version itself' {
        It 'starts the same PowerShell once with the loop guard set, and passes the new copy''s exit code on' {
            # Mutation: start the child without TPM_UPDATED_FROM, with another program, or return 0 instead of the child's code.
            Mock Start-TpmChildAndWait { $script:AuChild = [pscustomobject]@{ FilePath = $FilePath; Arguments = $Arguments; UpdatedFrom = $env:TPM_UPDATED_FROM }; return 7 }
            $code = Complete-TpmManagerUpdate -Result (New-AuInstallResult -Kind Installed) -Caller Startup -ScriptPath $script:AuScript -TargetDisplay 'v1.0 RC9.6'
            Should -Invoke Start-TpmChildAndWait -Times 1 -Exactly
            $code | Should -Be 7
            $script:AuChild.UpdatedFrom | Should -BeExactly 'v1.0 RC9.5'
            $script:AuChild.FilePath | Should -BeExactly (Get-Process -Id $PID).Path
            $script:AuChild.Arguments | Should -BeExactly ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $script:AuScript)
            # Nothing is asked and nothing waits for Enter on the way to the restart.
            Should -Invoke Read-HostSafe -Times 0 -Exactly
            $script:AuScreen | Should -Contain '  TeknoParrot Manager updated to v1.0 RC9.6. Restarting.'
        }

        It 'passes -DryRun on, and only that' {
            # Mutation: drop the DryRun switch -> a preview run would restart into a real run.
            $DryRun = $true
            $null = Complete-TpmManagerUpdate -Result (New-AuInstallResult -Kind Installed) -Caller Menu -ScriptPath $script:AuScript -TargetDisplay 'v1.0 RC9.6'
            $script:AuChild.Arguments | Should -BeExactly ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -DryRun' -f $script:AuScript)
        }

        It 'says so and exits 0 when the new copy cannot be started, and clears the loop guard' {
            # Mutation: let the start error escape (a crash after a good update), or leave TPM_UPDATED_FROM set.
            Mock Start-TpmChildAndWait { throw 'cannot start' }
            $code = Complete-TpmManagerUpdate -Result (New-AuInstallResult -Kind Installed) -Caller Startup -ScriptPath $script:AuScript -TargetDisplay 'v1.0 RC9.6'
            $code | Should -Be 0
            $script:AuScreen | Should -Contain '  TeknoParrot Manager updated. Please start it again.'
            $env:TPM_UPDATED_FROM | Should -BeNullOrEmpty
        }

        It 'restarts when the update is installed but cleanup left something behind, and shows the Summary first' {
            # Mutation: decide by Outcome (ACTION_REQUIRED) instead of ProductState -> a good update ends on an error screen.
            Mock Start-TpmChildAndWait { return 3 }
            $result = New-AuInstallResult -Kind InstalledCleanupLeft
            $result.Outcome | Should -BeExactly 'ACTION_REQUIRED'
            $result.ProductState | Should -BeExactly 'INTENDED'
            $code = Complete-TpmManagerUpdate -Result $result -Caller Startup -ScriptPath $script:AuScript -TargetDisplay 'v1.0 RC9.6'
            $code | Should -Be 3
            Should -Invoke Start-TpmChildAndWait -Times 1 -Exactly
            $script:AuScreen[0] | Should -Match 'could not complete all cleanup checks'
            $script:AuScreen | Should -Contain '  TeknoParrot Manager updated to v1.0 RC9.6. Restarting.'
            ($script:AuScreen -join "`n") | Should -Not -Match 'Restart TeknoParrot Manager'
        }

        It 'stops with exit code 1, shows where the backup is and how to copy it back, and never starts the new copy, when the files could not be proven' {
            # Mutation: continue (or restart) when ProductState is UNKNOWN -> old code would run over files that may be mixed; print only the Summary again -> a dead end with no folder and no next step.
            $code = Complete-TpmManagerUpdate -Result (New-AuInstallResult -Kind Unknown) -Caller Startup -ScriptPath $script:AuScript -TargetDisplay 'v1.0 RC9.6'
            $code | Should -Be 1
            Should -Invoke Start-TpmChildAndWait -Times 0 -Exactly
            @($script:AuScreen) | Should -BeExactly @(
                '  The update needs attention. TeknoParrot Manager could not confirm which of its files are active.'
                '  Your backup is in the UpdateBackups folder:'
                ('  ' + (Join-Path $script:AuRoot 'UpdateBackups'))
                '  If TeknoParrot Manager does not start, open the newest TeknoParrotManager_'
                '  folder inside UpdateBackups and copy its files back over the program folder'
                '  (same folder names), then start it again.'
            )
        }

        It 'prints one plain line and carries on when nothing was installed (<Kind>, <Caller>)' -TestCases @(
            @{ Kind = 'RolledBack'; Caller = 'Startup' }, @{ Kind = 'RolledBack'; Caller = 'Menu' }
            @{ Kind = 'Failed'; Caller = 'Startup' }, @{ Kind = 'Failed'; Caller = 'Menu' }
        ) {
            # Mutation: print the long Summary, print nothing, or exit/restart after a failed update.
            $code = Complete-TpmManagerUpdate -Result (New-AuInstallResult -Kind $Kind) -Caller $Caller -ScriptPath $script:AuScript -TargetDisplay 'v1.0 RC9.6'
            $code | Should -BeNullOrEmpty
            @($script:AuScreen) | Should -BeExactly @('  TeknoParrot Manager could not update this time. Your current version is unchanged.')
            Should -Invoke Start-TpmChildAndWait -Times 0 -Exactly
        }
    }

    Context 'A folder TPM cannot write to stops the update before any download' {
        BeforeEach {
            $script:AuLockedRoot = Join-Path $TestDrive ('au-locked-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            [void][System.IO.Directory]::CreateDirectory($script:AuLockedRoot)
            $script:AuLockedScript = Join-Path $script:AuLockedRoot 'TeknoParrot-Manager.ps1'
            [System.IO.File]::WriteAllText($script:AuLockedScript, '$ScriptVersion = "1.0"', (New-Object System.Text.UTF8Encoding $false))
            # A real unwritable folder: the current user is denied the right to create files in it.
            $script:AuDeny = New-Object System.Security.AccessControl.FileSystemAccessRule(([System.Security.Principal.WindowsIdentity]::GetCurrent().User), 'CreateFiles', 'Deny')
            $acl = Get-Acl -LiteralPath $script:AuLockedRoot
            $acl.AddAccessRule($script:AuDeny)
            Set-Acl -LiteralPath $script:AuLockedRoot -AclObject $acl
            { [System.IO.File]::WriteAllBytes((Join-Path $script:AuLockedRoot 'probe.tmp'), [byte[]]@()) } | Should -Throw -Because 'the fixture folder must really refuse new files'
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Invoke-ManagerUpdateInstall { throw 'The installer must not run.' }
            Mock Invoke-TpmDownload { throw 'Nothing may be downloaded.' }
        }
        AfterEach {
            $acl = Get-Acl -LiteralPath $script:AuLockedRoot
            [void]$acl.RemoveAccessRule($script:AuDeny)
            Set-Acl -LiteralPath $script:AuLockedRoot -AclObject $acl
        }

        It 'is silent at startup, logs the reason and starts the normal TPM' {
            # Mutation: skip the write test -> the ZIP is downloaded on every start and only then the update fails.
            $code = Invoke-AuStartup -Root $script:AuLockedRoot
            $code | Should -BeNullOrEmpty
            Should -Invoke Invoke-ManagerUpdateInstall -Times 0 -Exactly
            Should -Invoke Invoke-TpmDownload -Times 0 -Exactly
            Should -Invoke Write-Host -Times 0 -Exactly
            ($script:AuLog -join "`n") | Should -Match 'reason=UPDATE_FOLDER_NOT_WRITABLE'
        }

        It 'tells the player in menu 16 in one plain line' {
            # Mutation: print the generic "could not update this time" line, or stay silent in the menu.
            $null = Invoke-AuMenu -Root $script:AuLockedRoot
            Should -Invoke Invoke-ManagerUpdateInstall -Times 0 -Exactly
            Should -Invoke Invoke-TpmDownload -Times 0 -Exactly
            @(Get-AuMenuResultLines) | Should -BeExactly @('  TeknoParrot Manager cannot update itself here because its folder is read-only. Move it to a folder you can write to.')
        }
    }

    Context 'A second TPM window that is already updating stops this update' {
        BeforeEach {
            $script:AuLock = New-AuFakeLock -Free $false
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Invoke-ManagerUpdateInstall { throw 'The installer must not run.' }
        }

        It 'is silent at startup and logs the reason' {
            # Mutation: ignore the result of WaitOne -> both windows replace the same files at once.
            $code = Invoke-AuStartup -Root $script:AuRoot
            $code | Should -BeNullOrEmpty
            Should -Invoke Invoke-ManagerUpdateInstall -Times 0 -Exactly
            Should -Invoke Write-Host -Times 0 -Exactly
            ($script:AuLog -join "`n") | Should -Match 'reason=UPDATE_ANOTHER_WINDOW_UPDATING'
            $script:AuLock.Disposed | Should -Be 1
        }

        It 'tells the player in menu 16 in one plain line' {
            # Mutation: print the generic "could not update this time" line, or stay silent in the menu.
            $null = Invoke-AuMenu -Root $script:AuRoot
            Should -Invoke Invoke-ManagerUpdateInstall -Times 0 -Exactly
            @(Get-AuMenuResultLines) | Should -BeExactly @('  Another TeknoParrot Manager window is updating right now. Try again in a minute.')
        }

        It 'uses the one shared lock name' {
            # Mutation: change the name (a window of another TPM copy would no longer be seen) or use a Global name.
            $null = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke New-Object -Times 1 -Exactly -ParameterFilter { $TypeName -eq 'System.Threading.Mutex' -and $ArgumentList[1] -ceq 'Local\TeknoParrotManager-SelfUpdate' }
        }
    }

    Context 'The real installer shows no lines of its own' {
        It 'installs a single-script release, shows only the two update lines, and restarts into it' {
            # Mutation: print "Update installed and verified. Restart TeknoParrot Manager to use it." (or any other line) from the installer -> the player is told to restart by hand just before TPM restarts itself.
            $newScript = "# TeknoParrot Manager`n`$ScriptVersion = '1.0'`n`$ReleaseCandidateLabel = 'RC9.6'`n"
            $script:AuZip = New-AuZipBytes -ScriptText $newScript
            $digest = 'sha256:' + (Get-FileHash -InputStream ([System.IO.MemoryStream]::new($script:AuZip)) -Algorithm SHA256).Hash
            $release = New-AuRelease -Digest $digest
            Mock Get-ManagerUpdateRelease { $release }.GetNewClosure()
            Mock Invoke-TpmDownload { [System.IO.File]::WriteAllBytes($DestinationPath, $script:AuZip); return $true }
            $code = Invoke-AuStartup -Root $script:AuRoot
            [System.IO.File]::ReadAllText($script:AuScript) | Should -BeExactly $newScript
            @(Get-AuScreenWithoutQuestion) | Should -BeExactly @('  Updating TeknoParrot Manager to v1.0 RC9.6...', '  TeknoParrot Manager updated to v1.0 RC9.6. Restarting.')
            Should -Invoke Start-TpmChildAndWait -Times 1 -Exactly
            $code | Should -Be 0
        }

        It 'asks the download for no speed line' {
            # Mutation: drop -Quiet from the update's Invoke-TpmDownload call -> "Downloaded with HttpClient: N MB in Xs (Y MB/s)" shows during every automatic update.
            Mock Invoke-TpmDownload { return $false }
            $result = Invoke-ManagerUpdateInstall -ScriptPath $script:AuScript -Release (New-AuRelease)
            $result.ReasonCode | Should -BeExactly 'UPDATE_DOWNLOAD_FAILED'
            Should -Invoke Invoke-TpmDownload -Times 1 -Exactly -ParameterFilter { $Quiet }
            @($script:AuScreen).Count | Should -Be 0
        }
    }

    Context 'An update that was cut off earlier gives no warning after a later update finished and was checked' {
        It 'keeps the old folder, and the restarted TeknoParrot Manager shows no "did not finish" notice' {
            # Mutation: leave the superseded marker out of the install -> after "Restarting." the new TeknoParrot Manager says "Some files may be a mix of old and new versions"
            # and points at the backup the update has just made; copying that backup back puts old files over the verified update.
            Mock Write-TpmCompactExtractionProgress {}
            $script:Unattended = $false
            $oldMain = "# TeknoParrot Manager`n`$ScriptVersion = '1.0'`n`$ReleaseCandidateLabel = 'RC9.5'`n"
            $newMain = "# TeknoParrot Manager`n`$ScriptVersion = '1.0'`n`$ReleaseCandidateLabel = 'RC9.6'`n"
            [System.IO.File]::WriteAllText($script:AuScript, $oldMain, (New-Object System.Text.UTF8Encoding $false))
            # What an update that was cut off leaves: its folder with a marker nobody holds open and a file it had moved aside.
            $cutOff = Join-Path $script:AuRoot ('tpm-update-staging-' + [guid]::NewGuid().ToString('N'))
            [void][System.IO.Directory]::CreateDirectory($cutOff)
            [System.IO.File]::WriteAllText((Join-Path $cutOff '.tpm-update-running'), '')
            [System.IO.File]::WriteAllText((Join-Path $cutOff 'moved-aside.txt'), 'the only copy')
            [System.IO.Directory]::SetCreationTimeUtc($cutOff, [datetime]::UtcNow.AddMinutes(-10))

            # With no update in between, the notice is shown (this keeps the check below honest).
            Write-TpmInterruptedUpdateNotice -ProgramDir $script:AuRoot
            ($script:AuScreen -join "`n") | Should -Match 'An earlier update of TeknoParrot Manager did not finish\.'
            $script:AuScreen.Clear()

            $script:AuZip = New-AuZipBytes -ScriptText $newMain -ExtraFiles @{ 'scripts/Module.psm1' = 'new module' }
            $digest = 'sha256:' + (Get-FileHash -InputStream ([System.IO.MemoryStream]::new($script:AuZip)) -Algorithm SHA256).Hash
            $release = New-AuRelease -Digest $digest
            Mock Get-ManagerUpdateRelease { $release }.GetNewClosure()
            Mock Invoke-TpmDownload { [System.IO.File]::WriteAllBytes($DestinationPath, $script:AuZip); return $true }
            $code = Invoke-AuStartup -Root $script:AuRoot
            $code | Should -Be 0
            Should -Invoke Start-TpmChildAndWait -Times 1 -Exactly
            [System.IO.File]::ReadAllText((Join-Path $script:AuRoot 'scripts\Module.psm1')) | Should -BeExactly 'new module'

            # What the restarted TeknoParrot Manager does next: nothing to say. Nothing was deleted: the old folder keeps its file.
            $script:AuScreen.Clear()
            Write-TpmInterruptedUpdateNotice -ProgramDir $script:AuRoot
            @($script:AuScreen).Count | Should -Be 0
            [System.IO.File]::ReadAllText((Join-Path $cutOff 'moved-aside.txt')) | Should -BeExactly 'the only copy'
            @(Get-ChildItem -LiteralPath $cutOff -Force | ForEach-Object { $_.Name } | Sort-Object) | Should -BeExactly @('.tpm-update-running', '.tpm-update-superseded', 'moved-aside.txt')
        }
    }

    Context 'The startup check skips a copy that runs from the temporary folder (opened from inside a ZIP)' {
        BeforeEach {
            $script:AuOldTmp = $env:TMP
            $script:AuOldTemp = $env:TEMP
            $script:AuTempBase = Join-Path $TestDrive ('tmpguard-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            $script:AuTempDir = Join-Path $script:AuTempBase 'A Long Temp Folder'
            [void][System.IO.Directory]::CreateDirectory((Join-Path $script:AuTempDir 'Temp1_TeknoParrot-Manager.zip\TeknoParrot-Manager'))
        }
        AfterEach {
            $env:TMP = $script:AuOldTmp
            $env:TEMP = $script:AuOldTemp
        }

        It 'skips a copy inside the temporary folder, and not one in a folder that only starts with the same letters' {
            # Mutation: invert the test, or compare without the trailing separator that GetTempPath() adds -> a ZIP-opened copy updates a throwaway folder on every start, or a real install in a look-alike folder never updates.
            $env:TMP = $script:AuTempDir
            $env:TEMP = $script:AuTempDir
            (Get-AuRunningFromTemp -Root (Join-Path $script:AuTempDir 'Temp1_TeknoParrot-Manager.zip\TeknoParrot-Manager')) | Should -BeTrue
            (Get-AuRunningFromTemp -Root (Join-Path $script:AuTempBase 'A Long Temp Folder 2\TeknoParrot Manager')) | Should -BeFalse
            (Get-AuRunningFromTemp -Root (Join-Path $script:AuTempBase 'Programs\TeknoParrot Manager')) | Should -BeFalse
        }

        It 'still finds the copy when Windows spells the temporary folder in its short (8.3) form' {
            # Mutation: compare with $env:TEMP as set (the short spelling) instead of GetTempPath() -> a ZIP-opened copy of a player with a long user name is taken for a real install.
            $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($script:AuTempDir).ShortPath
            if ($short -ieq $script:AuTempDir) { Set-ItResult -Skipped -Because 'this drive does not make short (8.3) names'; return }
            $env:TMP = $short
            $env:TEMP = $short
            (Get-AuRunningFromTemp -Root (Join-Path $script:AuTempDir 'Temp1_TeknoParrot-Manager.zip\TeknoParrot-Manager')) | Should -BeTrue
        }
    }

    Context 'The update lock is always given back' {
        It 'releases the lock after an install' {
            # Mutation: leave out ReleaseMutex -> the next update in this window (or after a crash of it) finds the lock taken.
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Invoke-ManagerUpdateInstall { New-AuInstallResult -Kind Failed }
            $null = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke Invoke-ManagerUpdateInstall -Times 1 -Exactly
            $script:AuLock.Released | Should -Be 1
            $script:AuLock.Disposed | Should -Be 1
        }

        It 'releases the lock when the install throws' {
            # Mutation: take ReleaseMutex out of the finally block.
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Invoke-ManagerUpdateInstall { throw 'install blew up' }
            { Invoke-StartupUpdateCheck -ScriptPath $script:AuScript } | Should -Throw
            $script:AuLock.Released | Should -Be 1
            $script:AuLock.Disposed | Should -Be 1
        }

        It 'takes over a lock that a killed TPM left behind instead of failing the start' {
            # Mutation: let the abandoned-lock error escape -> every start crashes after a TPM window was killed mid-update.
            $script:AuLock = New-AuFakeLock -Abandoned $true
            Mock Get-ManagerUpdateRelease { New-AuRelease }
            Mock Invoke-ManagerUpdateInstall { New-AuInstallResult -Kind Installed }
            $null = Invoke-AuStartup -Root $script:AuRoot
            Should -Invoke Invoke-ManagerUpdateInstall -Times 1 -Exactly
            $script:AuLock.Released | Should -Be 1
        }
    }
}

# The restart wait: the parent TPM waits for the new copy in one blocking call and ignores Ctrl+C only for itself while it waits.
# These run the real Start-TpmChildAndWait (every test above replaces it). Tests 3 and 3b send a real Ctrl+C inside their own
# new console, so the Pester window never receives it. What this CANNOT prove: the exact exit code a launcher shows after a Ctrl+C.
Describe 'Restart wait and Ctrl+C' {
    BeforeAll {
        $script:CtrlHostExe = (Get-Process -Id $PID).Path

        # Runs harness.ps1 in a new hidden console. harness.ps1 dot-sources the extracted product functions, runs the real
        # Start-TpmChildAndWait against child.ps1, writes result.txt and exits with the child's code.
        function Invoke-CtrlCHarness {
            param([string]$ChildBody, [string]$BeforeSend = '')
            $folder = Join-Path $TestDrive ('ctrl-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            [void][System.IO.Directory]::CreateDirectory($folder)
            $utf8 = New-Object System.Text.UTF8Encoding $false
            $childPath = Join-Path $folder 'child.ps1'
            $harnessPath = Join-Path $folder 'harness.ps1'
            $childHead = @'
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class ChildCtrl { [DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add); [DllImport("kernel32.dll")] public static extern bool GenerateConsoleCtrlEvent(uint ev, uint pg); }'
'@
            $sendCtrlC = 'Set-Content -LiteralPath (Join-Path $PSScriptRoot ''sending.txt'') -Value ''x''; $sent = [ChildCtrl]::GenerateConsoleCtrlEvent(0, 0); if (-not $sent) { Set-Content -LiteralPath (Join-Path $PSScriptRoot ''nosignal.txt'') -Value ''x''; exit 99 }'
            # The new copy sends its key only after the waiting window has said it ignores Ctrl+C (ready.txt, written by the harness at the moment the product makes that call),
            # so the test does not depend on who gets going first. If that call never happens the wait ends after 60 s and the key is sent anyway, so a missing ignore still fails the test.
            $waitReady = '$ready = Join-Path $PSScriptRoot ''ready.txt''; $clock = [System.Diagnostics.Stopwatch]::StartNew(); while (-not (Test-Path -LiteralPath $ready) -and $clock.Elapsed.TotalSeconds -lt 60) { Start-Sleep -Milliseconds 50 }'
            [System.IO.File]::WriteAllText($childPath, (($childHead, $BeforeSend, $waitReady, $sendCtrlC, $ChildBody) -join "`r`n"), $utf8)
            $harness = @'
# Ctrl+C must work in this console even if the test host was started ignoring it; otherwise the test could pass without the fix.
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class HarnessCtrl { [DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add); }'
[void][HarnessCtrl]::SetConsoleCtrlHandler([IntPtr]::Zero, $false)
. '@FUNCTIONS@'
# Same Windows call as the product's, but it also writes ready.txt when the window starts ignoring Ctrl+C.
$realNative = Get-TpmConsoleCtrlNative
Add-Type -TypeDefinition 'using System; public static class HarnessReadyNative { public static System.Reflection.MethodInfo Real; public static bool SetConsoleCtrlHandler(IntPtr h, bool add) { bool r = (bool)Real.Invoke(null, new object[] { h, add }); if (r && add && h == IntPtr.Zero) System.IO.File.WriteAllText(@"@READY@", "x"); return r; } }'
[HarnessReadyNative]::Real = $realNative.GetMethod('SetConsoleCtrlHandler')
function Get-TpmConsoleCtrlNative { return [HarnessReadyNative] }
function Write-Log { param([string]$msg) Add-Content -LiteralPath '@LOG@' -Value $msg }
$code = Start-TpmChildAndWait -FilePath '@HOST@' -Arguments '-NoProfile -File "@CHILD@"'
Set-Content -LiteralPath '@RESULT@' -Value "returned $code"
exit $code
'@
            $harness = $harness.Replace('@FUNCTIONS@', (Join-Path $TestDrive 'au-functions.ps1')).Replace('@LOG@', (Join-Path $folder 'harness.log')).Replace('@HOST@', $script:CtrlHostExe).Replace('@CHILD@', $childPath).Replace('@RESULT@', (Join-Path $folder 'result.txt')).Replace('@READY@', (Join-Path $folder 'ready.txt'))
            [System.IO.File]::WriteAllText($harnessPath, $harness, $utf8)

            # Start-Process -Wait would also wait for leftover grandchildren, so wait on the harness process alone.
            $proc = Start-Process -FilePath $script:CtrlHostExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $harnessPath)) -PassThru -WindowStyle Hidden
            $finished = $proc.WaitForExit(240000)
            if (-not $finished) { try { $proc.Kill() } catch { } }
            $exitCode = if ($finished) { $proc.ExitCode } else { $null }
            $proc.Dispose()
            return [pscustomobject]@{
                Finished  = $finished
                ExitCode  = $exitCode
                Result    = if (Test-Path -LiteralPath (Join-Path $folder 'result.txt')) { (Get-Content -LiteralPath (Join-Path $folder 'result.txt') -Raw).Trim() } else { $null }
                NoSignal  = Test-Path -LiteralPath (Join-Path $folder 'nosignal.txt')
                Ready     = Test-Path -LiteralPath (Join-Path $folder 'ready.txt')
                Sending   = Test-Path -LiteralPath (Join-Path $folder 'sending.txt')
                Survived  = Test-Path -LiteralPath (Join-Path $folder 'survived.txt')
                Folder    = $folder
            }
        }
    }

    It 'passes on the exit code of the real new copy' {
        # Mutation: lose the exit code, or return before the child ends -> the parent reports 0 or a wrong code to the launcher.
        $code = Start-TpmChildAndWait -FilePath $script:CtrlHostExe -Arguments '-NoProfile -Command "exit 7"'
        $code | Should -Be 7
    }

    It 'still waits and passes on the exit code when the Windows call cannot be compiled' {
        # Mutation: let a missing type throw, or skip the wait when it is missing -> the restart fails or the window leaves early.
        Mock Get-TpmConsoleCtrlNative { return $null }
        $code = Start-TpmChildAndWait -FilePath $script:CtrlHostExe -Arguments '-NoProfile -Command "exit 7"'
        $code | Should -Be 7
        Should -Invoke Get-TpmConsoleCtrlNative -Times 1 -Exactly
    }

    It 'logs and returns the code of a new copy that handled a real Ctrl+C, instead of being stopped itself' {
        # Mutation: take out the ignore (or keep the old function) -> the Ctrl+C stops the waiting window; result.txt is never written.
        # The new copy ignores the key BEFORE it sends it. Sending first and ignoring afterwards is a race: the key can reach the new copy
        # between the two statements and stop it (exit code not 0), which happens when that copy is slowed down, for example on a PC short of memory.
        $r = Invoke-CtrlCHarness -BeforeSend '[void][ChildCtrl]::SetConsoleCtrlHandler([IntPtr]::Zero, $true)' -ChildBody @'
Start-Sleep -Milliseconds 1500
exit 0
'@
        if ($r.NoSignal) { Set-ItResult -Skipped -Because 'Windows could not send Ctrl+C on this machine'; return }
        $r.Ready | Should -BeTrue -Because 'the waiting window must have started ignoring Ctrl+C before the key was sent, or this run proves nothing'
        $r.Sending | Should -BeTrue -Because 'the new copy must have reached the point of sending the key'
        $r.Finished | Should -BeTrue
        $r.ExitCode | Should -Be 0
        $r.Result | Should -Be 'returned 0'
    }

    It 'still lets the new copy be stopped by Ctrl+C while the waiting window carries on' {
        # Mutation: set the ignore BEFORE the start -> the new copy inherits it, survives the Ctrl+C and writes survived.txt.
        $r = Invoke-CtrlCHarness -ChildBody @'
Start-Sleep -Seconds 5
Set-Content -LiteralPath (Join-Path $PSScriptRoot 'survived.txt') -Value 'x'
'@
        if ($r.NoSignal) { Set-ItResult -Skipped -Because 'Windows could not send Ctrl+C on this machine'; return }
        $r.Ready | Should -BeTrue -Because 'the waiting window must have started ignoring Ctrl+C before the key was sent, or this run proves nothing'
        $r.Sending | Should -BeTrue -Because 'the new copy must have reached the point of sending the key'
        $r.Finished | Should -BeTrue
        $r.Survived | Should -BeFalse
        $r.Result | Should -Not -BeNullOrEmpty
    }
}
