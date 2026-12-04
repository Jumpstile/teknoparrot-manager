#Requires -Module Pester

# A patch for a game that needs no program file must not be blocked before planning (the game path is empty),
# and the "older patch list" message must only appear when no saved copy matches the current list.
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'), [ref]$null, [ref]$null)
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathLengthAllowed','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)

    function Get-Fix13Sha {
        param([Parameter(Mandatory)][byte[]]$Bytes)
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','') } finally { $sha.Dispose() }
    }

    # One ReplaceFile patch; AfterText changes the recipe, so two cases model an older and a current patch list.
    function New-Fix13Case {
        param([Parameter(Mandatory)][string]$Name, [string]$AfterText = 'settings after')
        $root = Join-Path $TestDrive $Name
        $game = Join-Path $root 'g'; $payload = Join-Path $root 'p'; $recovery = Join-Path $root 'r'; $protected = Join-Path $root 'x'
        foreach ($directory in @((Join-Path $game 'd'),$payload,$recovery,$protected)) { [void][IO.Directory]::CreateDirectory($directory) }
        $exeBytes = [Text.Encoding]::ASCII.GetBytes('synthetic executable; never run')
        [IO.File]::WriteAllBytes((Join-Path $game 's.exe'), $exeBytes)
        $beforeBytes = [Text.Encoding]::ASCII.GetBytes('settings before')
        $afterBytes = [Text.Encoding]::ASCII.GetBytes($AfterText)
        [IO.File]::WriteAllBytes((Join-Path $game 'd\s.ini'), $beforeBytes)
        [IO.File]::WriteAllBytes((Join-Path $payload 's.new'), $afterBytes)
        $replace = [pscustomobject]@{Type='ReplaceFile'; Target='d/s.ini'; BeforeSha256=(Get-Fix13Sha $beforeBytes); AfterSha256=(Get-Fix13Sha $afterBytes); Payload='s.new'; PayloadSha256=(Get-Fix13Sha $afterBytes)}
        $entry = [pscustomobject]@{
            Id='fix13.patch'; ProfileId='Fix13'; Executable='s.exe'; ExecutableSha256=(Get-Fix13Sha $exeBytes)
            SourceUrl='https://example.invalid/fix13'; SourceRevision=('B' * 40); ExclusiveGroup=''; Operations=@($replace)
        }
        $content = [pscustomobject]@{Schema=3; Entries=@($entry)} | ConvertTo-Json -Depth 8
        $inputs = @{
            CatalogContent=$content; CatalogSha256=(Get-TpmPatchTextSha256 $content); PatchId=$entry.Id; ProfileId='Fix13'
            GameRoot=$game; PayloadRoot=$payload; RecoveryRoot=$recovery; ProtectedRoots=@($protected)
        }
        return [pscustomobject]@{ Inputs=$inputs; Entry=$entry }
    }
}

Describe 'Test-TpmRequiredPatchBuild for a game with no program file' {
    It 'accepts an empty game path for a folder-copy recipe with no program hash and records no result' {
        $entry = [pscustomobject]@{ Id='fix13.copy'; ProfileId='Fix13'; ExecutableSha256=''; Operations=@([pscustomobject]@{ Type='CopyFolder' }) }
        $results = New-Object System.Collections.Generic.List[object]
        Test-TpmRequiredPatchBuild -Entry $entry -GamePath '' -Entries @($entry) -Results $results | Should -BeTrue
        $results.Count | Should -Be 0
    }
}

Describe 'Resolve-TpmOlderListReason with several saved copies' {
    It 'keeps the real message when one saved copy matches the current list' {
        $oldList = New-Fix13Case 'old' 'other after'
        $current = New-Fix13Case 'cur'
        $oldInputs = $oldList.Inputs; $currentInputs = $current.Inputs
        $oldRun = Invoke-TpmCatalogPatch @oldInputs -Confirm:$false
        $currentRun = Invoke-TpmCatalogPatch @currentInputs -Confirm:$false
        $dirs = @($oldRun.RecoveryDirectory, $currentRun.RecoveryDirectory)
        Resolve-TpmOlderListReason -Message 'Grouped target conflict.' -Operations @($current.Entry.Operations) -RecoveryDirectory $dirs | Should -BeExactly 'Grouped target conflict.'
    }
    It 'still says older patch list when every saved copy differs from the current list' {
        $oldList = New-Fix13Case 'old2' 'other after'
        $current = New-Fix13Case 'cur2'
        $oldInputs = $oldList.Inputs
        $oldRun = Invoke-TpmCatalogPatch @oldInputs -Confirm:$false
        Resolve-TpmOlderListReason -Message 'Grouped target conflict.' -Operations @($current.Entry.Operations) -RecoveryDirectory @($oldRun.RecoveryDirectory) | Should -BeExactly 'This saved copy was made by an older patch list.'
    }
}
