#Requires -Module Pester
# Sweep fix C, N12 items 1-8 (plain words): the screens for a manual registration choice, ReShade removal, the optional-step follow-up
# line and the Action Required report show game titles and plain sentences. Technical text (profile codes, file paths, exception text,
# internal status names) goes to the log only.
# The real product functions run with synthetic data; nothing touches TeknoParrot, LaunchBox, the registry or the network.
# What this CANNOT prove: how a real console paints the rows, and the LaunchBox restore and legacy restore screens (they need a full
# backup tree; their wording is pinned in the source by the older restore tests).

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:n12Ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'N12a bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'n12a-functions.ps1'
    ($script:n12Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:logPath = Join-Path $TestDrive 'n12a.log'
    $script:logWarnShown = $false
    $script:N12Titles = @{ CodeAlpha = 'Alpha Racer'; CodeBeta = 'Beta Racer' }
}

Describe 'Write-TpmPlainFailure' {
    It 'writes the plain text to the screen and the technical text only to the log' {
        # Mutation: print the Technical text on the screen (or drop it from the log) -> one of the two checks below fails.
        $script:n12Screen = New-Object System.Collections.Generic.List[string]
        $script:n12Log = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:n12Screen.Add([string]$Text) }
        Mock Write-Log { [void]$script:n12Log.Add([string]$msg) }
        Write-TpmPlainFailure -Text 'The thing could not finish.' -Technical 'System.IO.IOException: raw reason 0x80070020' -LogPrefix 'Thing failed' -Color Red
        @($script:n12Screen) | Should -Be @('The thing could not finish.')
        ($script:n12Screen -join "`n") | Should -Not -Match '0x80070020|IOException'
        @($script:n12Log) | Should -Be @('Thing failed: System.IO.IOException: raw reason 0x80070020')
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $NoEcho }
    }
    It 'writes no log line when there is no technical text' {
        Mock Write-TpmText {}
        Mock Write-Log {}
        Write-TpmPlainFailure -Text 'Plain only.'
        Should -Invoke Write-Log -Times 0 -Exactly
        Should -Invoke Write-TpmText -Times 1 -Exactly
    }
}

Describe 'The manual registration picker shows game titles' {
    BeforeEach {
        $script:n12Screen = New-Object System.Collections.Generic.List[string]
        $script:n12Log = New-Object System.Collections.Generic.List[string]
        $script:n12Prompts = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:n12Screen.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:n12Screen.Add([string]$Text) }
        Mock Write-Log { [void]$script:n12Log.Add([string]$msg) }
        Mock Get-TpmGameTitle { if ($script:N12Titles.ContainsKey($Code)) { $script:N12Titles[$Code] } else { $Code } }
        Mock ConvertTo-TpmRegistrationResult { 'done' }
        Mock Get-TpmRegistrationBackupEvidence { $null }
        Mock Close-TpmRegistrationLedgerOperations { }
        $script:n12Legacy = [pscustomobject]@{ Decisions = (New-Object System.Collections.Generic.List[object]) }
        $script:n12Result = [pscustomobject]@{ TechnicalDetails = $script:n12Legacy }
        $script:n12Data = @{ 'SomeFolder' = @{ Profiles = 'CodeAlpha,CodeBeta'; Exe = 'C:\Games\SomeFolder\game.exe'; Reason = '' } }
    }
    It 'lists the games by title, not by profile code, and keeps the full path out of the screen' {
        # Mutation: print $candidates[$i] again -> the rows show CodeAlpha and CodeBeta.
        Mock Read-HostSafe { [void]$script:n12Prompts.Add([string]$Prompt); '' }
        [void](Invoke-ManualRegistrationChoices -ManualRegData $script:n12Data -UserProfilesDir (Join-Path $TestDrive 'up') -GameProfilesDir (Join-Path $TestDrive 'gp') -InstallFolder (Join-Path $TestDrive 'games') -Result $script:n12Result -DryRun $true)
        $screen = $script:n12Screen -join "`n"
        $screen | Should -Match 'More than one TeknoParrot game fits the folder "SomeFolder"\.'
        $screen | Should -Match '1\. Alpha Racer'
        $screen | Should -Match '2\. Beta Racer'
        $screen | Should -Match 'Game file: game\.exe'
        $screen | Should -Not -Match 'CodeAlpha|CodeBeta|C:\\Games|Ambiguous registration|Executable:'
        @($script:n12Prompts) | Should -Be @('  Type the number of the right game, or press Enter to skip it for now')
        ($script:n12Log -join "`n") | Should -Match 'executable C:\\Games\\SomeFolder\\game\.exe'
    }
    It 'says in plain words that a wrong number changed nothing' {
        Mock Read-HostSafe { '9' }
        [void](Invoke-ManualRegistrationChoices -ManualRegData $script:n12Data -UserProfilesDir (Join-Path $TestDrive 'up') -GameProfilesDir (Join-Path $TestDrive 'gp') -InstallFolder (Join-Path $TestDrive 'games') -Result $script:n12Result -DryRun $true)
        ($script:n12Screen -join "`n") | Should -Match 'That number is not on the list\. Nothing was changed\.'
        ($script:n12Screen -join "`n") | Should -Not -Match 'Invalid choice'
    }
}

Describe 'The ReShade removal screens' {
    BeforeEach {
        $script:n12Screen = New-Object System.Collections.Generic.List[string]
        $script:n12Log = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:n12Screen.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:n12Screen.Add([string]$Text) }
        Mock Write-Log { [void]$script:n12Log.Add([string]$msg) }
        Mock Get-TpmGameTitle { if ($script:N12Titles.ContainsKey($Code)) { $script:N12Titles[$Code] } else { $Code } }
    }
    It 'prints the status counts in plain words without ownership, metadata or ambiguity jargon' {
        # Mutation: restore one of the old labels ("verified TeknoParrot Manager-owned files", "malformed metadata", "unowned/ambiguous ...").
        $records = foreach ($status in @('Removable', 'ProtectedBundled', 'ProtectedAmbiguous', 'Changed', 'MissingPath', 'MalformedMetadata', 'AlreadyClean')) {
            [pscustomobject]@{ GameId = 'CodeAlpha'; Status = $status; Detail = 'raw detail'; RemovableFiles = @(); ProtectedFiles = @(); ChangedFiles = @() }
        }
        Mock Get-TpmReShadeRemovalScan { [pscustomobject]@{ Records = @($records); Reviewable = @() } }
        [void](Invoke-TpmReShadeRemoval -UserProfilesDir (Join-Path $TestDrive 'up'))
        $counts = @($script:n12Screen | Where-Object { $_ -match '^\s+\S.*: 1$' } | ForEach-Object { ($_ -replace ': 1$', '').Trim() })
        $counts | Should -Be @(
            'ReShade files TPM added and can remove'
            'files that came with the game (kept)'
            'files TPM cannot prove it added (kept)'
            'files TPM added that changed since (kept)'
            'game folders that are no longer there'
            'TPM records that could not be read'
            'games with nothing to remove'
        )
        ($counts -join "`n") | Should -Not -Match 'Manager-owned|metadata|ambiguous|unowned|bundled/preinstalled'
    }
    It 'shows the game title and file name in the preview and summary and keeps codes, paths and raw detail in the log' {
        $record = [pscustomobject]@{
            GameId = 'CodeAlpha'; Status = 'Removable'; Detail = 'raw detail text'; ChangedCount = 1
            ProfileFile = [System.IO.FileInfo]'C:\UP\CodeAlpha.xml'; TargetDir = 'C:\Games\Alpha'
            RemovableFiles = @([pscustomobject]@{ RelativeSource = 'sub\dxgi.dll'; DestinationPath = 'C:\Games\Alpha\dxgi.dll'; Kind = 'Hook' })
            ProtectedFiles = @([pscustomobject]@{ RelativeSource = ''; DestinationPath = 'C:\Games\Alpha\d3d9.dll'; Kind = 'Hook' })
            ChangedFiles = @([pscustomobject]@{ RelativeSource = ''; DestinationPath = 'C:\Games\Alpha\ReShade.ini'; Kind = 'Config' })
        }
        Mock Get-TpmReShadeRemovalScan { [pscustomobject]@{ Records = @($record); Reviewable = @($record) } }
        Mock Select-RegisteredGamesInteractive { @([System.IO.FileInfo]'C:\UP\CodeAlpha.xml') }
        Mock Find-TpmProtectedSourceRoot { $null }
        Mock Write-TpmSupportShortcutConfirmNote { }
        $script:n12Prompts = New-Object System.Collections.Generic.List[string]
        Mock Read-HostSafe { [void]$script:n12Prompts.Add([string]$Prompt); 'REMOVE' }
        Mock Remove-TpmReShadeOwnedDeployment { [pscustomobject]@{ GameId = 'CodeAlpha'; Status = 'ManualRecoveryRequired'; Detail = 'raw detail from the worker' } }
        [void](Invoke-TpmReShadeRemoval -UserProfilesDir (Join-Path $TestDrive 'up'))
        $screen = $script:n12Screen -join "`n"
        $screen | Should -Match 'Remove from Alpha Racer: dxgi\.dll'
        $screen | Should -Match 'Keep Alpha Racer: d3d9\.dll \(kept: TeknoParrot Manager did not add this file\)'
        $screen | Should -Match 'Keep Alpha Racer: ReShade\.ini \(kept: changed since TeknoParrot Manager added it\)'
        $screen | Should -Match 'Alpha Racer: TeknoParrot Manager could not finish removing ReShade\. These files need a check by hand: the log has the list\.'
        $screen | Should -Match 'Kept, cannot prove it added them\s*: 0 game\(s\)'
        $screen | Should -Match 'Undone, nothing lost\s*: 0 game\(s\)'
        $screen | Should -Not -Match 'CodeAlpha|\[Hook\]|\[Config\]|C:\\Games|-- protected|-- changed hash|manual recovery required|raw detail|Manager-owned|Rolled back safely'
        @($script:n12Prompts) | Should -Be @('  Type REMOVE to back up and remove the ReShade files TPM added. Anything else cancels.')
        ($script:n12Log -join "`n") | Should -Match 'raw detail from the worker'
        ($script:n12Log -join "`n") | Should -Match 'REMOVE CodeAlpha: sub\\dxgi\.dll \[Hook\]'
    }
}

Describe 'The optional-step follow-up line' {
    It 'says the step did not finish, in plain words' {
        # Mutation: restore "did not finish as a verified success" -> the first Match fails.
        $result = [pscustomobject]@{ Succeeded = $false; Cancelled = $false; Deployed = 0; Reason = 'SOMETHING_ELSE' }
        $outcome = Get-TpmOptionalStepOutcome -Step DgVoodoo2 -Result $result
        $outcome.FollowUp | Should -Match '^dgVoodoo2 did not finish\. Some game files may already have changed\. Open dgVoodoo2 setup from the menu to see what happened, then try again\.$'
        $outcome.FollowUp | Should -Not -Match 'verified success'
    }
}

Describe 'The Action Required report for a missing TeknoParrot part' {
    It 'names the games by title, puts the fix first and keeps the contract text under Details' {
        # Mutation: restore the old block -> the report shows "EMULATOR COMPONENT NOT FOUND", the codes and "Contract" before any Details heading.
        Mock Get-TpmGameTitle { if ($script:N12Titles.ContainsKey($Code)) { $script:N12Titles[$Code] } else { $Code } }
        $warnings = [pscustomobject]@{
            PathTooLong = @(); DllMismatch = @(); GpuIncompatible = @(); BiosMissing = @()
            ExeMissing = @([pscustomobject]@{
                EmulatorType = 'pcsx2'; AffectedGames = @('CodeAlpha', 'CodeBeta'); ContractId = 'ecvf.pcsx2'; ContractStatus = 'active'
                DetectorMethod = 'file'; DetectorSource = 'contract'; Confidence = 'high'; ExpectedPath = 'C:\TP\Emu\pcsx2.exe'
            })
        }
        $report = New-TpmActionRequiredReportText -RunId 'fixture' -CompatibilityWarnings $warnings -GameNotesPath 'fixture-notes.txt'
        $report | Should -Match 'A TEKNOPARROT PART IS MISSING \(PCSX2\)'
        $report | Should -Match 'Games\s+: Alpha Racer and Beta Racer'
        $report | Should -Match 'Fix\s+: Open TeknoParrotUI and use its own update or repair screen\. Then run TeknoParrot Manager again\.'
        $report | Should -Not -Match 'CodeAlpha|CodeBeta|EMULATOR COMPONENT NOT FOUND|ECVF contract'
        $detailsAt = $report.IndexOf('Details:', [StringComparison]::Ordinal)
        $contractAt = $report.IndexOf('Contract :', [StringComparison]::Ordinal)
        $detailsAt | Should -BeGreaterThan -1
        $contractAt | Should -BeGreaterThan $detailsAt
        $report.IndexOf('  Games  :', [StringComparison]::Ordinal) | Should -BeLessThan $detailsAt
        $report | Should -Match 'Expected : C:\\TP\\Emu\\pcsx2\.exe'
    }
}
