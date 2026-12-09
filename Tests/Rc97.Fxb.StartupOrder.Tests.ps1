#Requires -Module Pester

# RC9.7 FXB: start-up order of the saved settings.
#   1. A player who says N to the remembered install's settings and picks a second install that already has its own saved settings is
#      asked about those settings before anything is written there.
#   2. The per-user locator is written only once settings exist at the new root (a failed or skipped save must not leave it pointing
#      at a root with no settings).
#   3. Nothing writes the settings file before the start-up restore point.
# The product is never run. The start-up statements are taken from the parsed script (AST) and run against fixtures under $TestDrive.
# The real per-user locator is never touched: its writer is mocked and TPM_TEST_CONFIG_LOCATOR_PATH points into $TestDrive.

BeforeAll {
    $script:FxbScriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $script:FxbAst = [System.Management.Automation.Language.Parser]::ParseFile($script:FxbScriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The production script could not be parsed.' }
    $functionFile = Join-Path $TestDrive 'fxb-functions.ps1'
    (@($script:FxbAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:fxbPreviousLocatorPath = [System.Environment]::GetEnvironmentVariable('TPM_TEST_CONFIG_LOCATOR_PATH')
    [System.Environment]::SetEnvironmentVariable('TPM_TEST_CONFIG_LOCATOR_PATH', (Join-Path $TestDrive 'never-the-real-locator\ConfigLocator.json'))

    # The statements of the script body (not inside a function), in order.
    function Get-FxbBodyStatements {
        return @($script:FxbAst.EndBlock.Statements | Where-Object { $_ -isnot [System.Management.Automation.Language.FunctionDefinitionAst] })
    }
    function Get-FxbCommandOffsets {
        param([string]$Name)
        $found = New-Object System.Collections.Generic.List[int]
        foreach ($statement in (Get-FxbBodyStatements)) {
            foreach ($command in @($statement.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ceq $Name }, $true))) { [void]$found.Add($command.Extent.StartOffset) }
        }
        return @($found.ToArray() | Sort-Object)
    }
    function Write-FxbText {
        param([string]$Path, [string]$Text)
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
    }
}

AfterAll {
    [System.Environment]::SetEnvironmentVariable('TPM_TEST_CONFIG_LOCATOR_PATH', $script:fxbPreviousLocatorPath)
}

Describe 'Start-up: a second install that already has saved settings is offered them' {
    BeforeAll {
        $offerAssign = @($script:FxbAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$tpmOfferSavedConfig' })
        if ($offerAssign.Count -ne 1) { throw 'Expected one $tpmOfferSavedConfig assignment.' }
        $offerBlock = @($offerAssign[0].Right.FindAll({ $args[0] -is [System.Management.Automation.Language.ScriptBlockExpressionAst] }, $true))[0].Extent.Text
        $script:fxbOfferBody = $offerBlock.Substring(1, $offerBlock.Length - 2)
        # The statement that offers the settings of the root the player has just chosen.
        $offers = @($script:FxbAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.IfStatementAst] -and $_.Clauses[0].Item2.Extent.Text -match '\$chosenRootConfig' })
        if ($offers.Count -ne 1) { throw 'Expected one statement that offers the chosen root''s settings.' }
        $script:fxbOfferText = $offers[0].Extent.Text
    function Invoke-FxbOffer {
        param([string]$ConfigPath, [string]$ChosenRoot, [bool]$FirstRun)
        $tpmOfferSavedConfig = [scriptblock]::Create($script:fxbOfferBody)
        $configPath = $ConfigPath
        $isTrueFirstRun = $FirstRun
        $configAccepted = $false
        $Unattended = $false
        $isPostgresRecoveryResume = $false
        $tpRoot = $ChosenRoot
        $gamesInstallFolder = $null
        $pendingApplyMode = $null
        $tpmPrintedAfterSavedSettings = $true
        $cfg = $null
        . ([scriptblock]::Create($script:fxbOfferText))
        return [pscustomobject]@{ Accepted = $configAccepted; Games = $gamesInstallFolder; ConfigPath = $configPath }
    }
    }
    BeforeEach {
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmText {}
        Mock Set-TpmConfigBaseline {}
        Mock Get-TpmConfigDocument { [ordered]@{} }
        $script:fxbRootA = Join-Path $TestDrive ('a-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:fxbRootB = Join-Path $TestDrive ('b-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:fxbConfigA = Get-TpmOwnedConfigPathForRoot -TeknoParrotRoot $script:fxbRootA
        $script:fxbConfigB = Get-TpmOwnedConfigPathForRoot -TeknoParrotRoot $script:fxbRootB
        Write-FxbText $script:fxbConfigA ([pscustomobject]@{ TeknoParrotRoot = $script:fxbRootA; GamesInstallFolder = 'D:\GamesA' } | ConvertTo-Json)
        Write-FxbText $script:fxbConfigB ([pscustomobject]@{ TeknoParrotRoot = $script:fxbRootB; GamesInstallFolder = 'D:\GamesB' } | ConvertTo-Json)
    }

    It 'asks about the second install''s own settings after the first install''s settings were turned down, and uses them on Y' {
        # Mutation: put "$isTrueFirstRun -and" back in front of the offer -> B's settings are never offered and the wizard asks for a staging folder that replaces B's saved one.
        Mock Read-TpmYesNo { 'Y' }
        $r = Invoke-FxbOffer -ConfigPath $script:fxbConfigA -ChosenRoot $script:fxbRootB -FirstRun $false
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Use these settings? (Y/N, D = show them)' }
        $r.Accepted | Should -BeTrue
        $r.Games | Should -BeExactly 'D:\GamesB'
        $r.ConfigPath | Should -BeExactly $script:fxbConfigB
    }

    It 'does not ask again when the player picks the same install whose settings were just turned down' {
        # Mutation: drop the "different settings file" check -> the player is asked the same question twice in a row.
        Mock Read-TpmYesNo { 'N' }
        $r = Invoke-FxbOffer -ConfigPath $script:fxbConfigA -ChosenRoot $script:fxbRootA -FirstRun $false
        Should -Invoke Read-TpmYesNo -Times 0 -Exactly
        $r.Accepted | Should -BeFalse
    }

    It 'still offers the chosen install''s settings on a true first run' {
        Mock Read-TpmYesNo { 'Y' }
        $legacyConfig = Join-Path $TestDrive ('no-settings-yet-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.json')
        $r = Invoke-FxbOffer -ConfigPath $legacyConfig -ChosenRoot $script:fxbRootB -FirstRun $true
        Should -Invoke Read-TpmYesNo -Times 1 -Exactly
        $r.Games | Should -BeExactly 'D:\GamesB'
    }
}

Describe 'Start-up: the locator is published only once settings exist at the new root' {
    BeforeAll {
        # From the restore point step to the end of the statement that publishes the locator.
        $locatorOffsets = @(Get-FxbCommandOffsets -Name 'Write-TpmConfigLocator')
        $restoreOffsets = @(Get-FxbCommandOffsets -Name 'Invoke-TpmStartupRestorePoint')
        if ($locatorOffsets.Count -ne 1 -or $restoreOffsets.Count -ne 1) { throw 'Expected one start-up locator write and one start-up restore point.' }
        $script:fxbLocatorAfterRestorePoint = ($locatorOffsets[0] -gt $restoreOffsets[0])
        $statements = @(Get-FxbBodyStatements)
        $startIndex = -1
        for ($i = 0; $i -lt $statements.Count; $i++) { if ($statements[$i].Extent.Text -eq '$startupRestorePointFailed = $false') { $startIndex = $i } }
        $endIndex = -1
        for ($i = 0; $i -lt $statements.Count; $i++) { if ($statements[$i].Extent.StartOffset -le $locatorOffsets[0] -and $statements[$i].Extent.EndOffset -ge $locatorOffsets[0]) { $endIndex = $i } }
        if ($startIndex -lt 0) { throw 'The start-up restore point statement was not found.' }
        $script:fxbSaveBlock = if ($script:fxbLocatorAfterRestorePoint -and $endIndex -ge $startIndex) { (@($statements[$startIndex..$endIndex] | ForEach-Object { $_.Extent.Text }) -join "`r`n") } else { '' }
    function Invoke-FxbSaveBlock {
        if (-not $script:fxbSaveBlock) { throw 'The locator is not published after the start-up restore point.' }
        $Unattended = $false
        $isPostgresRecoveryResume = $false
        $userProfilesDir = Join-Path $script:fxbRoot 'UserProfiles'
        $configPath = $script:fxbOwnedConfig
        $tpRoot = $script:fxbRoot
        $script:TpmOwnedLayout = [pscustomobject]@{ ConfigPath = $script:fxbOwnedConfig }
        . ([scriptblock]::Create($script:fxbSaveBlock))
    }
    }
    BeforeEach {
        Mock Write-Host {}
        Mock Write-Log {}
        Mock Write-TpmResetRestoreText {}
        $script:fxbPublished = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmConfigLocator { [void]$script:fxbPublished.Add([string]$TeknoParrotRoot); $true }
        $script:fxbRoot = Join-Path $TestDrive ('root-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:fxbOwnedConfig = Get-TpmOwnedConfigPathForRoot -TeknoParrotRoot $script:fxbRoot
    }
    It 'the locator is written after the start-up restore point and the settings save, not before' {
        # Mutation: write the locator back where it was, before the restore point -> a skipped or failed save leaves it pointing at a root with no settings.
        $script:fxbLocatorAfterRestorePoint | Should -BeTrue
    }
    It 'a skipped save (restore point failed) at a root with no settings leaves the locator alone' {
        Mock Invoke-TpmStartupRestorePoint { [pscustomobject]@{ Succeeded = $false; Created = $false; Reason = 'test'; RemovableCount = 0 } }
        Mock Save-Config { throw 'Save-Config must not run after a failed restore point.' }
        Invoke-FxbSaveBlock
        $script:fxbPublished.Count | Should -Be 0
    }
    It 'a failed settings save at a root with no settings leaves the locator alone' {
        Mock Invoke-TpmStartupRestorePoint { [pscustomobject]@{ Succeeded = $true; Created = $true; Reason = ''; RemovableCount = 0 } }
        Mock Save-Config { $false }
        Invoke-FxbSaveBlock
        $script:fxbPublished.Count | Should -Be 0
    }
    It 'a proven save publishes the locator for that root' {
        # Mutation: never publish -> the next start cannot offer these settings.
        Mock Invoke-TpmStartupRestorePoint { [pscustomobject]@{ Succeeded = $true; Created = $true; Reason = ''; RemovableCount = 0 } }
        Mock Save-Config { Write-FxbText $script:fxbOwnedConfig '{}'; $true }
        Invoke-FxbSaveBlock
        @($script:fxbPublished) | Should -Be @($script:fxbRoot)
    }
    It 'a skipped save at a root that already has settings still publishes the locator for it' {
        Write-FxbText $script:fxbOwnedConfig '{}'
        Mock Invoke-TpmStartupRestorePoint { [pscustomobject]@{ Succeeded = $false; Created = $false; Reason = 'test'; RemovableCount = 0 } }
        Mock Save-Config { throw 'Save-Config must not run after a failed restore point.' }
        Invoke-FxbSaveBlock
        @($script:fxbPublished) | Should -Be @($script:fxbRoot)
    }
}

Describe 'Start-up: a newer DAT is not saved before the start-up restore point' {
    It 'no settings write happens in the script body before the start-up restore point is made' {
        # Mutation: call Save-Config again right after the DAT update is accepted -> the settings document is written before root checks and before the restore point.
        $saves = @(Get-FxbCommandOffsets -Name 'Save-Config')
        $restore = @(Get-FxbCommandOffsets -Name 'Invoke-TpmStartupRestorePoint')
        $restore.Count | Should -Be 1
        $saves.Count | Should -BeGreaterThan 0
        $saves[0] | Should -BeGreaterThan $restore[0]
    }
}
