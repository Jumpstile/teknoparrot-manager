#Requires -Module Pester

# Block King: the JConfig patch ZIP holds a game.exe that replaces the original game.exe. The catalog entry is the
# real one; the install tests swap its two real hashes for hashes of small made-up files, so nothing real is needed.
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $mainScriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $parseTokens = $null
    $parseErrors = $null
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainScriptPath, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Unable to parse manager helper source for Block King tests.' }
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup','Test-TpmPathLengthAllowed')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)

    $script:BkCatalog = Read-TpmRequiredPatchCatalog -ProgramRoot ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))
    $script:BkReal = @(($script:BkCatalog.Content | ConvertFrom-Json).Entries | Where-Object { $_.ProfileId -ceq 'BlockKing' })
    $script:BkRealBefore = '787EEE7408B1F94F9D3481CDA8BD8A88BB28EF0F55E74CB666F8AED5C49124FB'
    $script:BkRealAfter = '5F2324174C0A7E9B3895EFE167593F252B7B934894ACF2BF39417469308A3AEB'

    function Get-BkHash { param([Parameter(Mandatory)][string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

    # A game folder with a made-up "original" game.exe, a made-up patch game.exe, and the real entry with its two hashes swapped.
    function New-BkCase {
        param([Parameter(Mandatory)][string]$Name)
        $root = Join-Path $TestDrive $Name
        $game = Join-Path $root 'g'; $payload = Join-Path $root 'p'; $recovery = Join-Path $root 'r'; $protected = Join-Path $root 'x'
        foreach ($directory in @($game, $payload, (Join-Path $payload 'payload'), $recovery, $protected)) { [void][IO.Directory]::CreateDirectory($directory) }
        $exe = Join-Path $game 'game.exe'
        [IO.File]::WriteAllBytes($exe, [Text.Encoding]::ASCII.GetBytes('original game program for the test'))
        [IO.File]::WriteAllBytes((Join-Path $payload 'payload\game.exe'), [Text.Encoding]::ASCII.GetBytes('patched JConfig program for the test!'))
        $beforeHash = Get-BkHash $exe
        $afterHash = Get-BkHash (Join-Path $payload 'payload\game.exe')
        $text = ($script:BkReal[0] | ConvertTo-Json -Depth 8).Replace($script:BkRealBefore, $beforeHash).Replace($script:BkRealAfter, $afterHash)
        $entry = $text | ConvertFrom-Json
        $content = [pscustomobject]@{ Schema = 3; Entries = @($entry) } | ConvertTo-Json -Depth 8
        $inputs = @{
            CatalogContent = $content; CatalogSha256 = (Get-TpmPatchTextSha256 $content); PatchId = $entry.Id; ProfileId = 'BlockKing'
            GameRoot = $game; PayloadRoot = $payload; RecoveryRoot = $recovery; ProtectedRoots = @($protected)
        }
        return [pscustomobject]@{ Inputs = $inputs; Game = $game; Exe = $exe; Recovery = $recovery; BeforeHash = $beforeHash; AfterHash = $afterHash }
    }
}

Describe 'The Block King patch recipe in the catalog' {
    It 'replaces only game.exe, for the exact original game.exe, from the player''s own ZIP' {
        $script:BkReal.Count | Should -Be 1
        $entry = $script:BkReal[0]
        $entry.Executable | Should -BeExactly 'game.exe'
        $entry.ExecutableSha256 | Should -BeExactly $script:BkRealBefore
        $entry.SourceSet | Should -BeExactly 'GekiToDensetsu (Block King Ball Shooter)(JConfig).zip'
        $entry.SourceEntry | Should -BeExactly 'game.exe'
        $entry.SourceSize | Should -Be 3454976
        $entry.SourceSha256 | Should -BeExactly $script:BkRealAfter
        $entry.AllowExecutableSelfPatch | Should -BeTrue
        @($entry.Operations).Count | Should -Be 1
        $entry.Operations[0].Type | Should -BeExactly 'ReplaceFile'
        $entry.Operations[0].Target | Should -BeExactly 'game.exe'
        $entry.Operations[0].BeforeSha256 | Should -BeExactly $script:BkRealBefore
        $entry.Operations[0].AfterSha256 | Should -BeExactly $script:BkRealAfter
    }

    It 'every program pin in the catalog is a full 64-character SHA-256 (a short pin could never match)' {
        foreach ($entry in @(($script:BkCatalog.Content | ConvertFrom-Json).Entries)) {
            if ($entry.ExecutableSha256) { $entry.ExecutableSha256 | Should -Match '^[A-Fa-f0-9]{64}$' -Because $entry.Id }
        }
    }
}

Describe 'Installing the Block King game.exe' {
    It 'replaces game.exe, saves the original, and Undo puts the original back' {
        $case = New-BkCase 'bk1'
        $inputs = $case.Inputs
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Ready'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        Get-BkHash $case.Exe | Should -BeExactly $case.AfterHash
        $receipt = [IO.File]::ReadAllText((Join-Path $applied.RecoveryDirectory 'receipt.json')) | ConvertFrom-Json
        Get-BkHash $receipt.Operations[0].Backup | Should -BeExactly $case.BeforeHash
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        Get-BkHash $case.Exe | Should -BeExactly $case.BeforeHash
        @(Get-ChildItem -LiteralPath $case.Game -Force).Name | Should -Be @('game.exe')
    }

    It 'refuses a game.exe that is not the exact original and changes nothing' {
        $case = New-BkCase 'bk2'
        [IO.File]::WriteAllBytes($case.Exe, [Text.Encoding]::ASCII.GetBytes('some other game program'))
        $changed = Get-BkHash $case.Exe
        $inputs = $case.Inputs
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Unavailable'
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw
        Get-BkHash $case.Exe | Should -BeExactly $changed
        @(Get-ChildItem -LiteralPath $case.Recovery -Force).Count | Should -Be 0
    }

    It 'puts the original game.exe back when the install fails part way' {
        $case = New-BkCase 'bk3'
        $inputs = $case.Inputs
        $fail = { param($state) if ($state -ceq 'published') { throw 'simulated failure after publication' } }
        { Invoke-TpmCatalogPatch @inputs -ValidationAction $fail -Confirm:$false } | Should -Throw '*simulated failure after publication*'
        Get-BkHash $case.Exe | Should -BeExactly $case.BeforeHash
        @(Get-ChildItem -LiteralPath $case.Game -Force).Name | Should -Be @('game.exe')
    }
}
