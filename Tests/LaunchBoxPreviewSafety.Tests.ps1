#Requires -Module Pester

# RC9.7 menu 3 fix: a LaunchBox preview saves nothing (the folder is saved only after approval), and its wording is true.
# Only the functions these tests need are loaded from the production script. Folders are made up under TestDrive.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'LaunchBox preview safety tests could not parse the production script.' }
    $wanted = @('Read-PathWithBrowse', 'Test-TpmLooksLikeLaunchBox', 'Get-TpmSavedLaunchBoxFolder', 'Set-TpmLaunchBoxFolder', 'Save-TpmLaunchBoxFolderApproved', 'Read-TpmLaunchBoxFolder', 'Confirm-TpmLaunchBoxChange', 'Get-TpmConfigDocument', 'Get-TpmLaunchBoxPreviewNote', 'Get-TpmLaunchBoxAddedCount', 'Format-TpmGameCount', 'Format-TpmCountNoun', 'Get-TpmLaunchBoxPlainTitle')
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -in $wanted }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $file = Join-Path $TestDrive 'tpm-lbpreview-functions.ps1'
    [System.IO.File]::WriteAllText($file, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $file

    function Save-Config { $true }
    function Write-TpmText { param([string]$Text, [string]$Color) }
    function Read-TpmChoice { param([string]$Prompt, [string[]]$Choices, [string]$Default) }
    function Read-TpmYesNo { param([string]$Prompt, [string]$Default, [string]$AnswerKind, [scriptblock]$DetailsAction) }
    function Wait-TpmForProcessClose { param([string[]]$ProcessNames, [string]$FriendlyName) }
    function Write-TpmLaunchBoxWriteNotice {}

    function New-FakeLaunchBox {
        param([string]$Name)
        $dir = Join-Path $TestDrive $Name
        [void](New-Item -ItemType Directory -Path $dir -Force)
        Set-Content -LiteralPath (Join-Path $dir 'LaunchBox.exe') -Value 'x'
        return $dir
    }
}

Describe 'LaunchBox preview saves nothing until the user approves' {
    BeforeEach {
        $script:lbRoot = $null
        $script:lbRootSaved = $null
        $script:SavedCount = 0
        Mock Save-Config { $script:SavedCount++; $true }
        Mock Read-TpmChoice { 'S' }
        Mock Wait-TpmForProcessClose { $true }
    }

    It 'a preview-only run saves no folder and keeps the saved one' {
        $old = New-FakeLaunchBox 'LbOld'
        $new = New-FakeLaunchBox 'LbNew'
        $script:lbRoot = $old
        $script:lbRootSaved = $old
        Mock Read-PathWithBrowse { $new }
        Mock Read-TpmYesNo { 'N' }
        (Read-TpmLaunchBoxFolder) | Should -BeExactly $new
        Confirm-TpmLaunchBoxChange -Result ([pscustomobject]@{ Reason = 'PREVIEW'; WouldChangeFiles = 1 }) -Kind 'Link' | Should -BeFalse
        $script:SavedCount | Should -Be 0
        $script:lbRootSaved | Should -BeExactly $old
    }

    It 'an approved change saves the folder once, after the user says yes' {
        $old = New-FakeLaunchBox 'LbSavedBefore'
        $new = New-FakeLaunchBox 'LbApproved'
        $script:lbRoot = $new
        $script:lbRootSaved = $old
        Mock Read-TpmYesNo { 'Y' }
        Confirm-TpmLaunchBoxChange -Result ([pscustomobject]@{ Reason = 'PREVIEW'; WouldChangeFiles = 1 }) -Kind 'Link' | Should -BeTrue
        $script:lbRootSaved | Should -BeExactly $new
        $script:SavedCount | Should -Be 1
    }

    It 'the config document keeps the saved folder until approval, then holds the approved folder' {
        $old = New-FakeLaunchBox 'LbCfgOld'
        $new = New-FakeLaunchBox 'LbCfgNew'
        $script:lbRoot = $old
        $script:lbRootSaved = $old
        Mock Read-PathWithBrowse { $new }
        (Read-TpmLaunchBoxFolder) | Should -BeExactly $new
        (Get-TpmConfigDocument).LaunchBoxRoot | Should -BeExactly $old
        Save-TpmLaunchBoxFolderApproved
        (Get-TpmConfigDocument).LaunchBoxRoot | Should -BeExactly $new
    }

    It 'a preview run leaves the real settings and ConfigLocator files byte-identical' {
        $old = New-FakeLaunchBox 'LbHashOld'
        $new = New-FakeLaunchBox 'LbHashNew'
        $locator = Join-Path $TestDrive 'ConfigLocator.json'
        $script:HashSettings = Join-Path $TestDrive 'TeknoParrot-Manager.config.json'
        Set-Content -LiteralPath $locator -Value '{"Schema":1,"TeknoParrotRoot":"x"}'
        Set-Content -LiteralPath $script:HashSettings -Value '{"LaunchBoxRoot":"saved"}'
        # The saver is simulated: if a preview ever called it, the settings file would change.
        Mock Save-Config { $script:SavedCount++; Set-Content -LiteralPath $script:HashSettings -Value 'written by the saver'; $true }
        Mock Read-PathWithBrowse { $new }
        Mock Read-TpmYesNo { 'N' }
        $script:lbRoot = $old
        $script:lbRootSaved = $old
        $hash = { param($p) (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
        $locatorBefore = & $hash $locator
        $settingsBefore = & $hash $script:HashSettings
        (Read-TpmLaunchBoxFolder) | Should -BeExactly $new
        Confirm-TpmLaunchBoxChange -Result ([pscustomobject]@{ Reason = 'PREVIEW'; WouldChangeFiles = 1 }) -Kind 'Link' | Should -BeFalse
        (& $hash $locator) | Should -BeExactly $locatorBefore
        (& $hash $script:HashSettings) | Should -BeExactly $settingsBefore
        $script:SavedCount | Should -Be 0
    }
}

Describe 'LaunchBox preview wording is true' {
    It 'says games and LaunchBox were not changed, and never "Nothing was changed"' {
        $preview = [pscustomobject]@{ Reason = 'PREVIEW'; Outcome = 'PREVIEW'; WouldChangeFiles = 2; Results = @{ Games = 3 } }
        $title = Get-TpmLaunchBoxPlainTitle -Result $preview
        $title | Should -BeExactly 'Preview: LaunchBox would get 3 games. Games and LaunchBox were not changed.'
        $title | Should -Not -Match 'Nothing was changed'
    }

    It 'uses the same true sentence when the preview adds no game entries' {
        $preview = [pscustomobject]@{ Reason = 'PREVIEW'; Outcome = 'PREVIEW'; WouldChangeFiles = 1; Results = @{} }
        Get-TpmLaunchBoxPlainTitle -Result $preview | Should -BeExactly 'Preview: LaunchBox files would be updated. Games and LaunchBox were not changed.'
    }
}
