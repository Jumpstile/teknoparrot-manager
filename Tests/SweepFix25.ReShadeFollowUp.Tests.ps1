#Requires -Module Pester
# Sweep fix 25: follow-up to the ReShade and dgVoodoo2 result-screen fix (sweep fix 15).
#   F: a dgVoodoo2 run that could not check any game says "Nothing was changed.", so its callers must not add "Some game files may
#      already have changed" (registration run) or "do not assume failed operations were rolled back" (menu 6).
#   G: a ReShade hook the player put in place after TeknoParrot Manager installed ReShade is the player's file. Setup leaves it alone,
#      the first check calls the game protected, and Replace saves an undo copy of it first, labeled as the player's own ReShade
#      (undo request owner Other, operation Adopt). A hook that cannot be read is never treated as ours (it is reported as not checked
#      safely). For a file TeknoParrot Manager installed and nobody changed, Remove, Undo and an update by TeknoParrot Manager itself
#      behave as before: the Remove and Undo group pins that, and the last group runs Replace and Undo with the real deployment.
#   A: no product change. The result screen of a damaged native-CRT profile never says "Nothing was changed.", because a real run counts
#      such a game as deployed first. One test pins that screen.
# These tests drive the real product functions with synthetic files in $TestDrive; nothing touches TeknoParrot, LaunchBox, the registry,
# services or the network. Each It names the product change that makes it fail.
# What this CANNOT prove: the menu 5 and menu 6 bodies that call these functions (they are not functions), and how a real console paints the rows.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:sf25Ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SWEEPFIX25 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'sf25-functions.ps1'
    ($script:sf25Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'sf25.log'
    $script:logWarnShown = $false

    function New-Sf25Root {
        param([string]$Name)
        $root = Join-Path $TestDrive ($Name + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($root)
        return $root
    }
    # Everything printed, as one string with white space collapsed (a sentence that wrapped over several rows reads as one sentence).
    function Get-Sf25Text {
        param($Rows)
        return ((@($Rows | ForEach-Object { ([string]$_).Trim() }) -join ' ') -replace '\s+', ' ')
    }
    function Set-Sf25Text {
        param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Text)
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        [System.IO.File]::WriteAllBytes($Path, (New-Object System.Text.UTF8Encoding $false).GetBytes($Text))
    }
    function Get-Sf25Hash {
        param([Parameter(Mandatory)][string]$Path)
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
    # A game TeknoParrot Manager installed ReShade into: the game file, its own copy of the hook (dxgi.dll), a ReShade.ini and the ownership
    # record that lists both files with their hashes. -HookText is what TeknoParrot Manager put in dxgi.dll (an earlier ReShade than the
    # source DLL when it differs from the source text).
    function New-Sf25Game {
        param([Parameter(Mandatory)][string]$Root, [string]$Id = 'GameR', [string]$HookText = 'MZ-tpm-reshade-runtime', [string]$ManifestPath = '')
        $profiles = Join-Path $Root 'UserProfiles'
        $dir = Join-Path $Root ('Games\' + $Id)
        $exe = Join-Path $dir ($Id + '.exe')
        $hook = Join-Path $dir 'dxgi.dll'
        $ini = Join-Path $dir 'ReShade.ini'
        $source = Join-Path $Root 'ReShade64.dll'
        if ([string]::IsNullOrWhiteSpace($ManifestPath)) { $ManifestPath = Join-Path $Root ($Id + '.ownership.json') }
        Set-Sf25Text -Path $exe -Text 'MZ-fixture-game'
        Set-Sf25Text -Path $source -Text 'MZ-tpm-reshade-runtime'
        Set-Sf25Text -Path $hook -Text $HookText
        Set-Sf25Text -Path $ini -Text ("; TPM-managed approved ReShade profile: Original`r`n[OVERLAY]`r`nTutorialProgress=4`r`n")
        Set-Sf25Text -Path (Join-Path $profiles ($Id + '.xml')) -Text ('<GameProfile><GameNameInternal>Fixture {0}</GameNameInternal><GamePath>{1}</GamePath><EmulatorType>Default</EmulatorType></GameProfile>' -f $Id, $exe)
        $hookHash = Get-Sf25Hash -Path $hook
        $iniHash = Get-Sf25Hash -Path $ini
        $manifest = [pscustomobject]@{ SchemaVersion = 1; EffectId = 'ReShadeProfile.Original'; PinnedRevision = 'TPM-PROFILE'; RuntimeVersion = ''; RuntimeSHA256 = $hookHash; Files = @(
            [pscustomobject]@{ RelativeSource = 'dxgi.dll'; DestinationPath = $hook; ExpectedSHA256 = $hookHash; ActualSHA256 = $hookHash; TPMManaged = $true; Kind = 'ReShadeDll' }
            [pscustomobject]@{ RelativeSource = 'ReShade.ini'; DestinationPath = $ini; ExpectedSHA256 = $iniHash; ActualSHA256 = $iniHash; TPMManaged = $true; Kind = 'ReShadePreset' }
        ) }
        Save-TpmReShadeOwnershipManifest -Manifest $manifest -Path $ManifestPath
        return [pscustomobject]@{
            Root = $Root; Id = $Id; Profiles = $profiles; Dir = $dir; Exe = $exe; Hook = $hook; Ini = $ini; SourceDll = $source
            ManifestPath = $ManifestPath; ProfileFile = (Get-Item -LiteralPath (Join-Path $profiles ($Id + '.xml')))
        }
    }
    # The ownership check as setup runs it for one game. -CurrentHash is the hash of the ReShade file TeknoParrot Manager would install now.
    function Get-Sf25Class {
        param([Parameter(Mandatory)]$Game, [string]$CurrentHash = '', $Manifest = $null)
        if ($null -eq $Manifest) { $Manifest = Read-TpmReShadeOwnershipManifest -Path $Game.ManifestPath }
        return (Get-TpmReShadeOwnershipClassification -HookPath $Game.Hook -TargetRoot $Game.Dir -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -CurrentRuntimeSHA256 $CurrentHash -Manifest $Manifest)
    }
    # The result object of Invoke-ReShadeSetup in a run whose games were installed.
    function New-Sf25ReShadeResult {
        param([int]$Deployed = 0, [string[]]$Unverified = @(), [string[]]$NativeNeedsRestore = @())
        return [pscustomobject]@{
            Deployed = $Deployed; Protected = 0; Unsafe = 0; MissingPath = 0; MissingDevice = 0; Unsupported = 0; KeptPrevious = 0; ErrorCount = 0
            UnverifiedItems = $Unverified; NativeCrtNeedsRestoreItems = $NativeNeedsRestore; UndoReceiptCheckItems = @(); SelectedProfileName = 'Fast CRT'
            ProtectedRecords = @(); ProtectedDetails = @(); UnsafeDetails = @(); SummaryDetails = @(); DetailNotes = @(); SelectedProfileTechniques = ''
        }
    }
}

Describe 'A. ReShade result screen: a damaged native-CRT game profile is never called "nothing changed"' {
    BeforeEach {
        $script:sf25Rows = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:sf25Rows.Add([string]$Object) }
        Mock Write-Log {}
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Read-HostSafe { return '' }
    }

    It 'shows the done line and the red damaged-profile line, and never "Nothing was changed.", for a game ReShade was installed in but whose profile may be damaged' {
        # What a real run produces: the game counts as deployed (ReShade went in) before its game profile is touched, and as unconfirmed after the failed turn-off.
        # No product change: this pins the lines so they cannot disagree. Mutation: print the plain "Nothing was changed." headline for a deployed game.
        $null = Show-TpmReShadeSetupResult -Result (New-Sf25ReShadeResult -Deployed 1 -Unverified @('Game9') -NativeNeedsRestore @('Game9'))
        $plain = Get-Sf25Text -Rows $script:sf25Rows
        $plain | Should -Match ([regex]::Escape('Done: Fast CRT applied to 1 game.'))
        $plain | Should -Match ([regex]::Escape('The game profile of 1 game may be damaged. Use Restore backup now.'))
        $plain | Should -Not -Match ([regex]::Escape('Nothing was changed'))
    }
}

Describe 'F. dgVoodoo2: a run that could not check any game changed nothing, and the callers say so' {
    BeforeEach {
        $script:sf25Fixture = New-Sf25Root 'dg'
        $script:sf25DgProfiles = Join-Path $script:sf25Fixture 'UserProfiles'
        $script:sf25DgSource = Join-Path $script:sf25Fixture 'Source'
        [void][System.IO.Directory]::CreateDirectory($script:sf25DgProfiles)
        [void][System.IO.Directory]::CreateDirectory($script:sf25DgSource)
        [System.IO.File]::WriteAllText((Join-Path $script:sf25DgSource 'D3D8.dll'), 'source D3D8 fixture')
        $script:TpmOwnedLayout = [pscustomobject]@{ Assets = (Join-Path $script:sf25Fixture 'Assets') }
        [void][System.IO.Directory]::CreateDirectory($script:TpmOwnedLayout.Assets)
        $script:sf25OldTemp = $env:TEMP
        $env:TEMP = $script:sf25Fixture
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'Q' }
        Mock Get-ConsoleContentWidth { return 120 }
    }
    AfterEach {
        $env:TEMP = $script:sf25OldTemp
        $script:TpmOwnedLayout = $null
    }

    # The two ways the real setup returns NO_ELIGIBLE_GAMES: no game file is saved for any game, or every saved game file is missing.
    It 'does not say game files may already have changed after a run that could not check any game: <Case>' -ForEach @(
        @{ Case = 'no game file is saved'; ProfileXml = '<GameProfile><GameNameInternal>No game file saved</GameNameInternal></GameProfile>' }
        @{ Case = 'the saved game file is missing'; ProfileXml = $null }
    ) {
        # Mutation: choose "Some game files may already have changed." for every dgVoodoo2 run that did not succeed -> the registration summary alarms about files nobody wrote.
        $text = if ($null -ne $ProfileXml) { $ProfileXml } else { '<GameProfile><GamePath>' + (Join-Path $script:sf25Fixture 'gone\game.exe') + '</GamePath></GameProfile>' }
        [System.IO.File]::WriteAllText((Join-Path $script:sf25DgProfiles 'ONE.xml'), $text)
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf25DgProfiles -SourceDir $script:sf25DgSource
        $result.Succeeded | Should -BeFalse
        $result.Reason | Should -BeExactly 'NO_ELIGIBLE_GAMES'
        $outcome = Get-TpmOptionalStepOutcome -Step DgVoodoo2 -Result $result
        $outcome.Done | Should -BeFalse
        $outcome.FollowUp | Should -Match '^dgVoodoo2 did not finish\. Nothing was changed\. Open dgVoodoo2 setup from the menu'
        $outcome.FollowUp | Should -Not -Match 'verified success'
        $outcome.FollowUp | Should -Not -Match 'may already have changed'
    }

    It 'still warns that game files may already have changed when a dgVoodoo2 run failed or returned nothing' {
        # Mutation: drop the warning for every failed dgVoodoo2 run -> a half-copied deployment is described as untouched.
        $failed = [pscustomobject]@{ Succeeded = $false; Cancelled = $false; Deployed = 1; Errors = 1; Reason = 'DEPLOYMENT_ERRORS' }
        (Get-TpmOptionalStepOutcome -Step DgVoodoo2 -Result $failed).FollowUp | Should -Match 'Some game files may already have changed\.'
        (Get-TpmOptionalStepOutcome -Step DgVoodoo2 -Result $null).FollowUp | Should -Match 'Some game files may already have changed\.'
    }

    It 'tells menu 6 that nothing was changed, with no rollback doubt, after a run that could not check any game: <Case>' -ForEach @(
        @{ Case = 'no game file is saved'; ProfileXml = '<GameProfile><GameNameInternal>No game file saved</GameNameInternal></GameProfile>' }
        @{ Case = 'the saved game file is missing'; ProfileXml = $null }
    ) {
        # Mutation: keep the "do not assume failed operations were rolled back" data-safety sentence for NO_ELIGIBLE_GAMES -> the failure footer doubts a rollback that never had anything to undo.
        $text = if ($null -ne $ProfileXml) { $ProfileXml } else { '<GameProfile><GamePath>' + (Join-Path $script:sf25Fixture 'gone\game.exe') + '</GamePath></GameProfile>' }
        [System.IO.File]::WriteAllText((Join-Path $script:sf25DgProfiles 'ONE.xml'), $text)
        $result = Invoke-DgVoodoo2Setup -UserProfilesDir $script:sf25DgProfiles -SourceDir $script:sf25DgSource
        $result.Reason | Should -BeExactly 'NO_ELIGIBLE_GAMES'
        (Get-DgVoodoo2FailureGuidance -Result $result).DataSafety | Should -BeExactly 'Nothing was changed.'
    }

    It 'keeps the careful data-safety sentence in menu 6 for a run that really failed' {
        # Mutation: say "Nothing was changed." for every failed dgVoodoo2 run -> a failed copy that may have changed files is called untouched.
        $failed = [pscustomobject]@{ Succeeded = $false; Cancelled = $false; Deployed = 1; Errors = 1; Reason = 'DEPLOYMENT_ERRORS'; MissingDevice = 0; MissingPath = 0 }
        (Get-DgVoodoo2FailureGuidance -Result $failed).DataSafety | Should -Match 'do not assume failed operations were rolled back'
        (Get-DgVoodoo2FailureGuidance -Result $null).DataSafety | Should -Match 'do not assume failed operations were rolled back'
    }
}

Describe 'G. ReShade ownership check: a hook the player put in place is the player''s file' {
    BeforeEach {
        Mock Write-Log {}
        $script:sf25Root = New-Sf25Root 'own'
    }

    It 'calls the ReShade file TeknoParrot Manager installed, unchanged, its own' {
        # Control: the normal install keeps its owned status. Mutation: call every recorded game protected.
        $game = New-Sf25Game -Root $script:sf25Root
        (Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll)).Status | Should -BeExactly 'TPMOwnedCurrent'
    }

    It 'calls a ReShade file the player put in place after the install the player''s own, so setup asks' {
        # Mutation: report TPMOwnedStaleOutdated again for a live hook that no longer matches its recorded hash -> the first check says ready and setup replaces it without asking.
        $game = New-Sf25Game -Root $script:sf25Root
        Set-Sf25Text -Path $game.Hook -Text 'MZ-players-own-reshade'
        $class = Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll)
        $class.Status | Should -BeExactly 'UnknownUserOwnedConflict'
    }

    It 'does not count a ReShade.ini that ReShade rewrote itself as the player replacing the hook' {
        # Control. Mutation: apply the hash rule to every recorded file, not the DLL only -> every game ReShade has run in turns protected.
        $game = New-Sf25Game -Root $script:sf25Root
        Set-Sf25Text -Path $game.Ini -Text "[GENERAL]`r`nPerformanceMode=0`r`n[OVERLAY]`r`nTutorialProgress=4`r`n"
        (Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll)).Status | Should -BeExactly 'TPMOwnedStaleOutdated'
    }

    It 'still calls a game its own and updatable when TeknoParrot Manager has a newer ReShade file than the one it installed' {
        # Control. Mutation: compare the live hook with the new ReShade file instead of the recorded hash -> every game that can be updated turns protected.
        $game = New-Sf25Game -Root $script:sf25Root -HookText 'MZ-tpm-reshade-runtime-v1'
        $class = Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll)
        $class.Status | Should -BeExactly 'TPMOwnedStaleOutdated'
    }

    It 'never treats a ReShade file it cannot read as its own, and says it could not be checked safely' {
        # Mutation: call an unreadable live hook TPMOwnedStaleOutdated (the old "-not $liveRuntimeHash" branch) -> a file that cannot be checked is counted as ours and called ready.
        $game = New-Sf25Game -Root $script:sf25Root
        $lock = [System.IO.File]::Open($game.Hook, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
        try { $class = Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll) } finally { $lock.Dispose() }
        $class.Status | Should -BeExactly 'MalformedNeedsReview'
        $class.Status | Should -Not -Match '^TPMOwned'
        $class.Detail | Should -Match 'could not be read'
    }

    It 'never counts a record with an empty recorded hash as its own' {
        # Control: an entry with no recorded hash is refused as not trusted. Mutation: treat an empty recorded hash as "matches" -> a damaged record owns whatever is there.
        $game = New-Sf25Game -Root $script:sf25Root
        $manifest = Read-TpmReShadeOwnershipManifest -Path $game.ManifestPath
        $damaged = @($manifest.Files | Where-Object { $_.Kind -eq 'ReShadeDll' })[0]
        $damaged.ExpectedSHA256 = ''
        $class = Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll) -Manifest $manifest
        $class.Status | Should -BeExactly 'MalformedNeedsReview'
        $class.Status | Should -Not -Match '^TPMOwned'
    }

    It 'leaves a game whose ReShade file is gone as its own, because nothing of the player''s is in the way' {
        # Control. Mutation: protect a recorded game whose hook is missing -> a player who deleted dxgi.dll to turn ReShade off is told a ReShade TeknoParrot Manager did not install is there.
        $game = New-Sf25Game -Root $script:sf25Root
        Remove-Item -LiteralPath $game.Hook -Force
        (Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll)).Status | Should -BeExactly 'TPMOwnedStaleOutdated'
    }
}

Describe 'G. ReShade first check and setup with a hook the player replaced' {
    BeforeEach {
        $script:sf25Root = New-Sf25Root 'flow'
        $script:sf25Paths = @{}
        $script:sf25Rows = New-Object System.Collections.Generic.List[string]
        $script:sf25Installs = New-Object System.Collections.Generic.List[object]
        $script:TpmOwnedLayout = [pscustomobject]@{ Assets = (Join-Path $script:sf25Root 'Assets'); State = (Join-Path $script:sf25Root 'State') }
        Mock Write-Host { [void]$script:sf25Rows.Add([string]$Object) }
        Mock Write-Log {}
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Get-TpmConsoleMetrics { [pscustomobject]@{ Width = 120; Left = 0; Top = 0; Height = 40; BufferWidth = 120; BufferHeight = 300 } }
        Mock Test-TpmNoReparsePath { $true }
        Mock Assert-TpmNoReparseWriteTarget {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Get-ExeArchitecture { 'x64' }
        Mock Get-TpmReShadeGameLabel { [string]$Fallback }
        Mock Get-TpmReShadeProfileOwnershipPath { $script:sf25Paths[[string]$GameId] }
        Mock Get-ReShadeTargetInfo { param($ExeDir) [pscustomobject]@{ TargetDir = $ExeDir; DllName = 'dxgi.dll'; ApiDetected = $true } }
        Mock Test-TpmGameMutationPath { param($GamePath) [pscustomobject]@{ Valid = $true; ReasonCode = $null; Reason = 'valid'; ResolvedPath = $GamePath; GameDirectory = [IO.Path]::GetDirectoryName($GamePath) } }
        Mock Test-ReShadeDllSignature { [pscustomobject]@{ Status = 'UnknownError'; Signer = '(none)'; Thumbprint = ('C3' * 20) } }
        Mock Invoke-ReShadeUpdateIfAvailable { param($SourceDll, $InstalledVersion) [pscustomobject]@{ Updated = $false; SourceDll = $SourceDll } }
        Mock Read-TpmReShadeState { [pscustomobject]@{ Favorites = @() } }
        Mock Get-TpmReShadeHdrGate { [pscustomobject]@{ State = 'HIDDEN'; Visible = $false; Enabled = $false; Reason = 'test'; Fingerprint = '' } }
        Mock Show-TpmReShadeProfileGalleryWindow { [pscustomobject]@{ Available = $false; Session = $null; Reason = 'fixture' } }
        Mock Close-TpmReShadeProfileGallerySession {}
        Mock Read-TpmReShadeTerminalProfile { [pscustomobject]@{ Cancelled = $false; SelectedProfile = (Get-TpmReShadeProfile -ProfileId 'Original'); PreviewSession = $null } }
        Mock Test-TpmInteractiveInput { $false }
        Mock Read-HostSafe { return '' }
        Mock Read-TpmChoice { return 'B' }
        Mock Get-TpmReShadeChooserOptions { [pscustomobject]@{ Restore = [pscustomobject]@{ Found = $false; Valid = $false }; Remembered = [pscustomobject]@{ Found = $false; Valid = $false } } }
        Mock Select-RegisteredGamesInteractive { @($script:sf25Game.ProfileFile) }
        Mock Add-TpmReShadeProfileHistory {}
        Mock Test-TpmReShadeDeploymentVerified { $true }
        # A stand-in for the deployment that does what the real one does around the receipt (the receipt first, then the write) and records
        # how it was called. The real deployment is exercised in the tests of the next group.
        Mock Install-TpmReShadeProfileDeployment {
            param($GamePath, $OwnershipPath, $UndoReceipt, $AllowUserOwnedOverwrite)
            [void]$script:sf25Installs.Add([pscustomobject]@{ GamePath = $GamePath; AllowUserOwnedOverwrite = [bool]$AllowUserOwnedOverwrite; Request = $UndoReceipt })
            $dir = [IO.Path]::GetDirectoryName($GamePath)
            $hook = Join-Path $dir 'dxgi.dll'
            $undo = New-TpmReShadeUndoReceipt -Request $UndoReceipt -Paths @($hook, $OwnershipPath) -Roots @($dir, [IO.Path]::GetDirectoryName($OwnershipPath))
            [IO.File]::WriteAllText($hook, 'MZ-tpm-reshade-runtime')
            [pscustomobject]@{ Succeeded = $true; State = 'INSTALLED'; TargetDir = $dir; DllName = 'dxgi.dll'; PresetApplied = $false; PresetSource = $null; ApiDetected = $true; UndoReceipt = $undo }
        }
    }
    AfterEach { $script:TpmOwnedLayout = $null }

    It 'counts a replaced hook as protected, an unreadable one as not checked safely, and a game TeknoParrot Manager owns as ready, also after TeknoParrot Manager updated its own ReShade file' {
        # Mutation: leave the classification as it was -> the first check promises the replaced and the unreadable hook ("ready") and the bulk run replaces the replaced one without asking.
        $own = New-Sf25Game -Root $script:sf25Root -Id 'OwnCurrent'
        $updatable = New-Sf25Game -Root $script:sf25Root -Id 'OwnUpdatable' -HookText 'MZ-tpm-reshade-runtime-v1'
        $replaced = New-Sf25Game -Root $script:sf25Root -Id 'Replaced'
        $locked = New-Sf25Game -Root $script:sf25Root -Id 'Locked'
        Set-Sf25Text -Path $replaced.Hook -Text 'MZ-players-own-reshade'
        foreach ($game in @($own, $updatable, $replaced, $locked)) { $script:sf25Paths[$game.Id] = $game.ManifestPath }
        $lock = [System.IO.File]::Open($locked.Hook, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
        try {
            $summary = Get-TpmReShadeApplyPreflight -SelectedGames @($own.ProfileFile, $updatable.ProfileFile, $replaced.ProfileFile, $locked.ProfileFile) -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -SourceDll $own.SourceDll
        } finally { $lock.Dispose() }
        $byId = @{}
        foreach ($record in @($summary.Records)) { $byId[[string]$record.Id] = [string]$record.Status }
        $byId['Replaced'] | Should -BeExactly 'Protected'
        $byId['Locked'] | Should -BeExactly 'Unsafe'
        $byId['OwnCurrent'] | Should -BeExactly 'Ready'
        $byId['OwnUpdatable'] | Should -BeExactly 'Ready'
        $summary.Protected | Should -Be 1
        $summary.Unsafe | Should -Be 1
        $summary.Ready | Should -Be 2
    }

    It 'leaves the player''s replaced hook alone in a normal run, and the result screen asks about it' {
        # Mutation: install over the replaced hook in a normal run -> the player's file is overwritten without a question.
        $game = New-Sf25Game -Root $script:sf25Root
        Set-Sf25Text -Path $game.Hook -Text 'MZ-players-own-reshade'
        $playerHash = Get-Sf25Hash -Path $game.Hook
        $script:sf25Paths[$game.Id] = $game.ManifestPath
        $script:sf25Game = $game
        $result = Invoke-ReShadeSetupLegacy -UserProfilesDir $game.Profiles -SourceDll $game.SourceDll
        $script:sf25Installs.Count | Should -Be 0
        $result.Protected | Should -Be 1
        $result.Deployed | Should -Be 0
        (Get-Sf25Hash -Path $game.Hook) | Should -BeExactly $playerHash
        @(Get-TpmReShadeUndoEntries).Count | Should -Be 0
        $script:sf25Rows.Clear()
        $null = Show-TpmReShadeSetupResult -Result $result
        $plain = Get-Sf25Text -Rows $script:sf25Rows
        $plain | Should -Match ([regex]::Escape('left alone to protect your own setup'))
        $plain | Should -Match ([regex]::Escape('[A] Replace that game with TeknoParrot Manager''s ReShade'))
        $plain | Should -Match ([regex]::Escape('[B] Leave them as they are'))
    }

    It 'replaces the player''s hook only on Replace, with the permission flag and an undo copy that puts the player''s file back' {
        # Mutation: do not pass -AllowUserOwnedOverwrite for the replaced hook (or save no undo request) -> Replace offers the key and then cannot replace, or replaces with nothing to undo.
        $game = New-Sf25Game -Root $script:sf25Root
        Set-Sf25Text -Path $game.Hook -Text 'MZ-players-own-reshade'
        $playerHash = Get-Sf25Hash -Path $game.Hook
        $script:sf25Paths[$game.Id] = $game.ManifestPath
        $script:sf25Game = $game
        $result = Invoke-ReShadeSetupLegacy -Action Adopt -UserProfilesDir $game.Profiles -SourceDll $game.SourceDll
        $script:sf25Installs.Count | Should -Be 1
        $script:sf25Installs[0].AllowUserOwnedOverwrite | Should -BeTrue
        $script:sf25Installs[0].Request.OwnerBefore | Should -BeExactly 'Other'
        $script:sf25Installs[0].Request.Operation | Should -BeExactly 'Adopt'
        $result.Deployed | Should -Be 1
        $result.Adopted | Should -Be 1
        (Get-Sf25Hash -Path $game.Hook) | Should -Not -BeExactly $playerHash
        $entry = @(Get-TpmReShadeUndoEntries)[0]
        $entry.OwnerBefore | Should -BeExactly 'Other'
        (Invoke-TpmReShadeUndo -Entry $entry).Status | Should -BeExactly 'Undone'
        (Get-Sf25Hash -Path $game.Hook) | Should -BeExactly $playerHash
    }

    It 'still updates a game TeknoParrot Manager owns in a normal run, with no permission flag' {
        # Control. Mutation: protect every recorded game -> a normal update of TeknoParrot Manager's own install is refused.
        $game = New-Sf25Game -Root $script:sf25Root -HookText 'MZ-tpm-reshade-runtime-v1'
        $script:sf25Paths[$game.Id] = $game.ManifestPath
        $script:sf25Game = $game
        $result = Invoke-ReShadeSetupLegacy -UserProfilesDir $game.Profiles -SourceDll $game.SourceDll
        $script:sf25Installs.Count | Should -Be 1
        $script:sf25Installs[0].AllowUserOwnedOverwrite | Should -BeFalse
        $script:sf25Installs[0].Request.Operation | Should -BeExactly 'Update'
        $result.Protected | Should -Be 0
        $result.Deployed | Should -Be 1
    }
}

Describe 'G. Remove and Undo for a ReShade install that TeknoParrot Manager made and nobody changed' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Write-Host {}
        Mock Get-ExeArchitecture { 'x64' }
        $script:sf25Root = New-Sf25Root 'ru'
        $script:sf25State = Join-Path $script:sf25Root 'State'
    }

    It 'Remove still removes TeknoParrot Manager''s own files and its record' {
        # Control. Mutation: let the new hash rule reach the removal scan -> a normal install is no longer removable.
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'Gone' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'Gone' -ManifestPath $manifestPath
        $scan = Get-TpmReShadeRemovalScan -UserProfilesDir $game.Profiles -StateRoot $script:sf25State
        $record = @($scan.Records | Where-Object { $_.GameId -eq 'Gone' })[0]
        $record.Status | Should -BeExactly 'Removable'
        @($record.RemovableFiles).Count | Should -Be 2
        $removed = Remove-TpmReShadeOwnedDeployment -ScanRecord $record -UserProfilesDir $game.Profiles -BackupRoot (Join-Path $script:sf25Root 'Backup') -StateRoot $script:sf25State -ConfirmRemoval
        $removed.Status | Should -BeExactly 'Removed'
        Test-Path -LiteralPath $game.Hook | Should -BeFalse
        Test-Path -LiteralPath $game.Ini | Should -BeFalse
        Test-Path -LiteralPath $manifestPath | Should -BeFalse
    }

    It 'Undo still puts a game back to no ReShade after a plain TeknoParrot Manager install' {
        # Control. Mutation: let the new hash rule change the undo check -> a normal install can no longer be undone.
        $dir = Join-Path $script:sf25Root 'Games\Undo'
        $exe = Join-Path $dir 'Undo.exe'
        $source = Join-Path $script:sf25Root 'ReShade64.dll'
        Set-Sf25Text -Path $exe -Text 'MZ-fixture-game'
        Set-Sf25Text -Path $source -Text 'MZ-tpm-reshade-runtime'
        $ownership = Join-Path $script:sf25State 'Deployments\undo.json'
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'Undo' -GameName 'Undo Game' -Status 'NoReShadePresent' -Manifest $null -ProfileId 'Original'
        $request.StateRoot = $script:sf25State
        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -GamePath $exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $source -CacheRoot (Join-Path $dir 'cache') -OwnershipPath $ownership -CanonicalPreset -UndoReceipt $request
        $result.Succeeded | Should -BeTrue -Because ($result | ConvertTo-Json -Depth 3)
        Test-Path -LiteralPath (Join-Path $dir 'dxgi.dll') | Should -BeTrue
        (Complete-TpmReShadeUndoReceipt -Undo $result.UndoReceipt) | Should -BeExactly 'Ready'
        $entry = @(Get-TpmReShadeUndoEntries -StateRoot $script:sf25State | Where-Object { $_.GameId -eq 'Undo' })[0]
        $entry.OwnerBefore | Should -BeExactly 'None'
        (Invoke-TpmReShadeUndo -Entry $entry).Status | Should -BeExactly 'Undone'
        Test-Path -LiteralPath (Join-Path $dir 'dxgi.dll') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $dir 'ReShade.ini') | Should -BeFalse
        Test-Path -LiteralPath $ownership | Should -BeFalse
    }

    It 'a game whose ReShade file TeknoParrot Manager updated itself is its own again, and can be updated without a permission flag' {
        # Control. Mutation: protect a recorded game whose live hook differs from the new ReShade file -> TeknoParrot Manager can no longer update its own installs.
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'Upd' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'Upd' -HookText 'MZ-tpm-reshade-runtime-v1' -ManifestPath $manifestPath
        $newHash = Get-Sf25Hash -Path $game.SourceDll
        (Get-Sf25Class -Game $game -CurrentHash $newHash).Status | Should -BeExactly 'TPMOwnedStaleOutdated'
        $manifest = Read-TpmReShadeOwnershipManifest -Path $manifestPath
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'Upd' -GameName 'Upd Game' -Status 'TPMOwnedStaleOutdated' -Manifest $manifest -ProfileId 'Original'
        $request.StateRoot = $script:sf25State
        $request.Operation | Should -BeExactly 'Update'
        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -CanonicalPreset -UndoReceipt $request
        $result.Succeeded | Should -BeTrue -Because ($result | ConvertTo-Json -Depth 3)
        (Get-Sf25Hash -Path $game.Hook) | Should -BeExactly $newHash
        (Get-Sf25Class -Game $game -CurrentHash $newHash).Status | Should -BeExactly 'TPMOwnedCurrent'
    }

    # DELIBERATE BEHAVIOR CHANGE (sweep fix N2): this used to pin a COLLISION when the player's ReShade.ini changed after TeknoParrot Manager
    # wrote it, so a new look never applied once ReShade had saved its own settings. Now the player's settings are carried forward, only the
    # look's own lines are replaced, and Undo puts the old file back byte for byte.
    It 'keeps the player settings when it applies a look over a changed ReShade.ini' {
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'OwnIni' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'OwnIni' -ManifestPath $manifestPath
        Set-Sf25Text -Path $game.Ini -Text "[GENERAL]`r`nPerformanceMode=1`r`n[INPUT]`r`nKeyOverlay=36,0,0,0`r`n[Old.fx]`r`nX=1`r`n"
        $before = Get-Sf25Hash -Path $game.Ini
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'OwnIni' -GameName 'Own Ini' -Status 'TPMOwnedStaleOutdated' -Manifest (Read-TpmReShadeOwnershipManifest -Path $manifestPath) -ProfileId 'Original'
        $request.StateRoot = $script:sf25State

        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -CanonicalPreset -UndoReceipt $request

        $result.Succeeded | Should -BeTrue -Because ($result | ConvertTo-Json -Depth 3)
        $result.State | Should -Not -BeExactly 'COLLISION'
        $text = [IO.File]::ReadAllText($game.Ini)
        $text | Should -Match '(?m)^PerformanceMode=1\r?$'
        $text | Should -Match '(?m)^KeyOverlay=36,0,0,0\r?$'
        $text | Should -Match '(?m)^Techniques=\r?$'
        $text | Should -Not -Match '\[Old\.fx\]'
        $text | Should -Match '(?m)^TutorialProgress=4\r?$'
        (Complete-TpmReShadeUndoReceipt -Undo $result.UndoReceipt) | Should -BeExactly 'Ready'
        $entry = @(Get-TpmReShadeUndoEntries -StateRoot $script:sf25State | Where-Object { $_.GameId -eq 'OwnIni' })[0]
        (Invoke-TpmReShadeUndo -Entry $entry).Status | Should -BeExactly 'Undone'
        (Get-Sf25Hash -Path $game.Ini) | Should -BeExactly $before
    }

    It 'applies a different look over a changed ReShade.ini and keeps the player settings' {
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'NewLook' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'NewLook' -ManifestPath $manifestPath
        Set-Sf25Text -Path $game.Ini -Text "[GENERAL]`r`nPerformanceMode=1`r`n[INPUT]`r`nKeyOverlay=36,0,0,0`r`n[Old.fx]`r`nX=1`r`n"
        $levels = Get-TpmReShadeProfile -ProfileId 'Levels'
        $gen = Join-Path $script:sf25Root 'gen.ini'
        [IO.File]::WriteAllText($gen, (New-TpmReShadePresetContent -ProfileDefinition $levels))
        Mock Install-TpmReShadeApprovedEffect { [pscustomobject]@{ Succeeded = $true; State = 'PREPARED'; StagingRoot = (New-Sf25Root 'effect'); Files = @() } }
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'NewLook' -GameName 'New Look' -Status 'TPMOwnedStaleOutdated' -Manifest (Read-TpmReShadeOwnershipManifest -Path $manifestPath) -ProfileId 'Levels'
        $request.StateRoot = $script:sf25State

        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition $levels -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -PresetPath $gen -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -UndoReceipt $request

        $result.Succeeded | Should -BeTrue -Because ($result | ConvertTo-Json -Depth 3)
        $text = [IO.File]::ReadAllText($game.Ini)
        $levelsTechniques = @([IO.File]::ReadAllLines($gen) | Where-Object { $_ -match '^Techniques=\S' })[0]
        $levelsTechniques | Should -Not -BeNullOrEmpty
        @($text -split "`r?`n" | Where-Object { $_ -match '^Techniques=' }) | Should -Be @($levelsTechniques)
        $text | Should -Match '(?m)^PerformanceMode=1\r?$'
        $text | Should -Match '(?m)^KeyOverlay=36,0,0,0\r?$'
        $text | Should -Not -Match '\[Old\.fx\]'
    }

    It 'still protects a ReShade.ini that TeknoParrot Manager has no record of' {
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'NoRec' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'NoRec' -ManifestPath $manifestPath
        $manifest = Read-TpmReShadeOwnershipManifest -Path $manifestPath
        $manifest.Files = @($manifest.Files | Where-Object { [string]$_.RelativeSource -ine 'ReShade.ini' })
        Save-TpmReShadeOwnershipManifest -Manifest $manifest -Path $manifestPath
        Set-Sf25Text -Path $game.Ini -Text "[GENERAL]`r`nPerformanceMode=1`r`n"
        $before = Get-Sf25Hash -Path $game.Ini
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'NoRec' -GameName 'No Record' -Status 'TPMOwnedStaleOutdated' -Manifest (Read-TpmReShadeOwnershipManifest -Path $manifestPath) -ProfileId 'Original'
        $request.StateRoot = $script:sf25State

        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -CanonicalPreset -UndoReceipt $request

        $result.State | Should -BeExactly 'COLLISION'
        $result.Reason | Should -BeExactly 'USER_OWNED_CONTENT_PRESERVED'
        (Get-Sf25Hash -Path $game.Ini) | Should -BeExactly $before
    }

    It 'still protects a changed ReShade DLL and leaves ReShade.ini alone too' {
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'DllChg' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'DllChg' -ManifestPath $manifestPath
        Set-Sf25Text -Path $game.Ini -Text "[GENERAL]`r`nPerformanceMode=1`r`n"
        Set-Sf25Text -Path $game.Hook -Text 'MZ-players-own-reshade'
        $before = @{ Hook = (Get-Sf25Hash -Path $game.Hook); Ini = (Get-Sf25Hash -Path $game.Ini) }
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'DllChg' -GameName 'Dll Changed' -Status 'TPMOwnedStaleOutdated' -Manifest (Read-TpmReShadeOwnershipManifest -Path $manifestPath) -ProfileId 'Original'
        $request.StateRoot = $script:sf25State

        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -CanonicalPreset -UndoReceipt $request

        $result.State | Should -BeExactly 'COLLISION'
        (Get-Sf25Hash -Path $game.Hook) | Should -BeExactly $before.Hook
        (Get-Sf25Hash -Path $game.Ini) | Should -BeExactly $before.Ini
    }

    It 'keeps the player settings when only the first-run tutorial flag must change' {
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'Tutorial' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'Tutorial' -ManifestPath $manifestPath
        Set-Sf25Text -Path $game.Ini -Text "[GENERAL]`r`nPerformanceMode=1`r`n[OVERLAY]`r`nTutorialProgress=0`r`n"
        Mock Install-TpmReShadeApprovedEffect { [pscustomobject]@{ Succeeded = $true; State = 'PREPARED'; StagingRoot = (New-Sf25Root 'effect'); Files = @() } }
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'Tutorial' -GameName 'Tutorial Game' -Status 'TPMOwnedStaleOutdated' -Manifest (Read-TpmReShadeOwnershipManifest -Path $manifestPath) -ProfileId 'FastCrt'
        $request.StateRoot = $script:sf25State

        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'FastCrt') -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -UndoReceipt $request

        $result.Succeeded | Should -BeTrue -Because ($result | ConvertTo-Json -Depth 3)
        [IO.File]::ReadAllText($game.Ini) | Should -Match '(?m)^PerformanceMode=1\r?$'
        [IO.File]::ReadAllText($game.Ini) | Should -Match '(?m)^TutorialProgress=4\r?$'
    }
}

Describe 'Join-TpmReShadeLookWithPlayerSettings' {
    It 'puts the new look first and keeps only the player settings sections' {
        $look = "PresetName=A`r`nTechniques=Levels@Levels.fx`r`n[Levels.fx]`r`nLevels_BlackPoint=16`r`n"
        $player = "PresetName=B`r`nTechniques=Old@Old.fx`r`n[GENERAL]`r`nPerformanceMode=1`r`n[Old.fx]`r`nX=1`r`n[Levels.fx]`r`nLevels_BlackPoint=0`r`n"
        $joined = Join-TpmReShadeLookWithPlayerSettings -LookContent $look -PlayerContent $player
        @($joined -split "`r?`n" | Where-Object { $_ -match '^Techniques=' }) | Should -Be @('Techniques=Levels@Levels.fx')
        $joined | Should -Not -Match 'PresetName=B'
        $joined | Should -Match '(?m)^\[GENERAL\]\r?$'
        $joined | Should -Match '(?m)^PerformanceMode=1\r?$'
        $joined | Should -Not -Match '\[Old\.fx\]'
        @([regex]::Matches($joined, '(?m)^\[Levels\.fx\]\r?$')).Count | Should -Be 1
        $joined | Should -Match 'Levels_BlackPoint=16'
        $joined | Should -Not -Match 'Levels_BlackPoint=0'
        $joined | Should -Match "\r\n$"
    }

    It 'returns the look with one closing line break when the player text is empty' {
        Join-TpmReShadeLookWithPlayerSettings -LookContent "PresetName=A`r`nTechniques=X@X.fx" -PlayerContent '' | Should -BeExactly "PresetName=A`r`nTechniques=X@X.fx`r`n"
    }
}

Describe 'G. Replace over a hook the player put in place, with the real deployment and the real undo' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Write-Host {}
        Mock Get-ExeArchitecture { 'x64' }
        $script:sf25Root = New-Sf25Root 'rep'
        $script:sf25State = Join-Path $script:sf25Root 'State'
    }

    It 'Replace over a hook the player put in place saves the player''s files first, marks them as the player''s own, and Undo puts them back byte for byte' {
        # The real deployment and the real undo, not a stand-in. Mutation: classify the replaced hook as TPMOwnedStaleOutdated again -> the undo request says the files were TeknoParrot Manager's own,
        # so the receipt that holds the player's ReShade is not marked as theirs (OwnerBefore Other) and is not kept out of the automatic clean-up of old receipts.
        $manifestPath = Get-TpmReShadeProfileOwnershipPath -GameId 'Rep' -StateRoot $script:sf25State
        $game = New-Sf25Game -Root $script:sf25Root -Id 'Rep' -ManifestPath $manifestPath
        Set-Sf25Text -Path $game.Hook -Text 'MZ-players-own-reshade'
        $before = @{ Hook = (Get-Sf25Hash -Path $game.Hook); Ini = (Get-Sf25Hash -Path $game.Ini); Record = (Get-Sf25Hash -Path $manifestPath) }
        $class = Get-Sf25Class -Game $game -CurrentHash (Get-Sf25Hash -Path $game.SourceDll)
        $class.Status | Should -BeExactly 'UnknownUserOwnedConflict'
        $manifest = Read-TpmReShadeOwnershipManifest -Path $manifestPath
        $request = Get-TpmReShadeSetupUndoRequest -GameId 'Rep' -GameName 'Rep Game' -Status $class.Status -Manifest $manifest -ProfileId 'Original'
        $request.StateRoot = $script:sf25State
        $request.OwnerBefore | Should -BeExactly 'Other'
        $result = Install-TpmReShadeProfileDeployment -ProfileDefinition (Get-TpmReShadeProfile -ProfileId 'Original') -GamePath $game.Exe -Doc ([xml]'<GameProfile><EmulatorType>Default</EmulatorType></GameProfile>') -SourceDll $game.SourceDll -SourceVersion '6.0.0' -CacheRoot (Join-Path $script:sf25Root 'cache') -OwnershipPath $manifestPath -CanonicalPreset -AllowUserOwnedOverwrite -UndoReceipt $request
        $result.Succeeded | Should -BeTrue -Because ($result | ConvertTo-Json -Depth 3)
        (Get-Sf25Hash -Path $game.Hook) | Should -BeExactly (Get-Sf25Hash -Path $game.SourceDll)
        (Complete-TpmReShadeUndoReceipt -Undo $result.UndoReceipt) | Should -BeExactly 'Ready'
        $entry = @(Get-TpmReShadeUndoEntries -StateRoot $script:sf25State | Where-Object { $_.GameId -eq 'Rep' })[0]
        $entry.OwnerBefore | Should -BeExactly 'Other'
        [bool]$entry.Receipt.HoldsOriginal | Should -BeTrue
        (Invoke-TpmReShadeUndo -Entry $entry).Status | Should -BeExactly 'Undone'
        (Get-Sf25Hash -Path $game.Hook) | Should -BeExactly $before.Hook
        (Get-Sf25Hash -Path $game.Ini) | Should -BeExactly $before.Ini
        (Get-Sf25Hash -Path $manifestPath) | Should -BeExactly $before.Record
    }
}
