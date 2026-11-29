#Requires -Module Pester

# RC95 lane R: the Rabbids Hollywood DLL recipe may replace a different Assembly-CSharp.dll, but never loses it.
# Who is helped: a player whose game folder already holds some other Assembly-CSharp.dll. The old file is renamed to
# Assembly-CSharp.dll.tpm-off (never deleted), the catalog DLL is placed, and Undo puts the old file back.
# Synthetic files in TestDrive only; no real game, TeknoParrot or LaunchBox folder is touched.
# What this CANNOT prove: a real process kill between the two steps (a failed second step is simulated by making the rename fail).

Describe 'Rabbids Assembly-CSharp.dll true overwrite with a restorable original' {
    BeforeAll {
        $programRoot = Split-Path -Parent $PSScriptRoot
        . (Join-Path $programRoot 'scripts\TpmRequiredPatchEngine.ps1')
        $parseErrors = $null
        $mainAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $programRoot 'TeknoParrot-Manager.ps1'), [ref]$null, [ref]$parseErrors)
        if ($parseErrors.Count) { throw 'Unable to parse manager helper source.' }
        foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','Test-TpmPathLengthAllowed','New-ManagerUpdateBackup')) {
            $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
            if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
            . ([scriptblock]::Create($functionAst.Extent.Text))
        }
        [void](Get-TpmSupportNativeType)
        function Write-Log { param([string]$msg) }
        function Read-RcReceipt { param([string]$Directory) return ([IO.File]::ReadAllText((Join-Path $Directory 'receipt.json')) | ConvertFrom-Json) }
        function Get-RcRuns { param([string]$Recovery) return @(Get-ChildItem -LiteralPath $Recovery -Directory -ErrorAction SilentlyContinue | Where-Object Name -Match '^[a-f0-9]{32}$') }
        $script:RcRealMove = ${function:Move-TpmPatchCreationHandle}
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $programRoot
        $rabbidsEntry = $catalog.Entries | Where-Object Id -CEQ 'rabbids-hollywood-trigger-crosshairs-restore'
    }

    BeforeEach {
        $entry = $rabbidsEntry | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $game = Join-Path $caseRoot 'game'
        $stage = Join-Path $caseRoot 'stage'
        $recovery = Join-Path $caseRoot 'recovery'
        $exe = Join-Path $game $entry.Executable
        $target = Join-Path $game 'Game_Data\Managed\Assembly-CSharp.dll'
        $aside = $target + '.tpm-off'
        $payload = Join-Path $stage $entry.Operations[0].Payload
        foreach ($folder in @((Split-Path -Parent $target), (Split-Path -Parent $payload), $recovery)) {
            [void][IO.Directory]::CreateDirectory($folder)
        }
        $script:TpmOwnedLayout = [pscustomobject]@{ Root = $caseRoot; Temp = (Join-Path $caseRoot 'temp') }
        [IO.File]::WriteAllText($exe, 'synthetic game program')
        [IO.File]::WriteAllText($payload, 'synthetic catalog DLL')
        $oldText = 'the old synthetic DLL the player already had'
        $entry.ExecutableSha256 = (Get-FileHash -LiteralPath $exe).Hash
        $entry.SourceSize = (Get-Item -LiteralPath $payload).Length
        $entry.SourceSha1 = (Get-FileHash -LiteralPath $payload -Algorithm SHA1).Hash
        $entry.SourceSha256 = (Get-FileHash -LiteralPath $payload).Hash
        $entry.Operations[0].AfterSha256 = $entry.SourceSha256
        $entry.Operations[0].PayloadSha256 = $entry.SourceSha256
        $content = @{ Schema = 3; Entries = @($entry) } | ConvertTo-Json -Depth 12
        $inputs = @{
            CatalogContent = $content; CatalogSha256 = (Get-TpmPatchTextSha256 $content)
            PatchId = $entry.Id; ProfileId = 'RabbidsHollywood'; GameRoot = $game
            PayloadRoot = $stage; RecoveryRoot = $recovery; ProtectedRoots = @((Join-Path $caseRoot 'protected'))
        }
        $script:RcMoveCalls = 0
    }

    It 'places the catalog DLL when none is there, and Undo removes it again' {
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -Be 'Applied'
        (Get-FileHash -LiteralPath $target).Hash | Should -Be $entry.SourceSha256
        Test-Path -LiteralPath $aside | Should -BeFalse
        (Read-RcReceipt $applied.RecoveryDirectory).Operations[0].Type | Should -BeExactly 'CreateFile'
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -Be 'Restored'
        Test-Path -LiteralPath $target | Should -BeFalse
    }

    It 'keeps a different DLL as .tpm-off, places the catalog DLL, tells the player how to get it back, and Undo restores it' {
        [IO.File]::WriteAllText($target, $oldText)
        $oldHash = (Get-FileHash -LiteralPath $target).Hash
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -Be 'Applied'
        $applied.LeftoverNote | Should -BeLike '*Assembly-CSharp.dll.tpm-off*Undo*'
        (Get-FileHash -LiteralPath $target).Hash | Should -Be $entry.SourceSha256
        (Get-FileHash -LiteralPath $aside).Hash | Should -Be $oldHash
        $receipt = Read-RcReceipt $applied.RecoveryDirectory
        $receipt.State | Should -BeExactly 'Applied'
        $receipt.Operations[0].Type | Should -BeExactly 'ReplaceAside'
        $receipt.Operations[0].BeforeSha256 | Should -Be $oldHash
        $receipt.Operations[0].AfterSha256 | Should -Be $entry.SourceSha256
        (Invoke-TpmCatalogPatch @inputs -Confirm:$false).Status | Should -Be 'AlreadyApplied'
        $undone = Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false
        $undone.Status | Should -Be 'Restored'
        [IO.File]::ReadAllText($target) | Should -Be $oldText
        Test-Path -LiteralPath $aside | Should -BeFalse
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $target) -Force | ForEach-Object Name) | Should -Be @('Assembly-CSharp.dll')
        (Read-RcReceipt $applied.RecoveryDirectory).State | Should -BeExactly 'Restored'
    }

    It 'leaves the exact catalog DLL and an unrelated .tpm-off file alone' {
        [IO.File]::Copy($payload, $target)
        [IO.File]::WriteAllText($aside, 'someone else')
        [IO.File]::SetLastWriteTimeUtc($target, [datetime]::new(2001, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
        $before = [IO.File]::GetLastWriteTimeUtc($target)
        (Invoke-TpmCatalogPatch @inputs -Confirm:$false).Status | Should -Be 'AlreadyApplied'
        [IO.File]::GetLastWriteTimeUtc($target) | Should -Be $before
        [IO.File]::ReadAllText($aside) | Should -Be 'someone else'
        @(Get-RcRuns $recovery).Count | Should -Be 0
    }

    It 'refuses when the .tpm-off name is already taken and changes nothing' {
        [IO.File]::WriteAllText($target, $oldText)
        [IO.File]::WriteAllText($aside, 'a file that is not ours')
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*already exists in the game folder*'
        [IO.File]::ReadAllText($target) | Should -Be $oldText
        [IO.File]::ReadAllText($aside) | Should -Be 'a file that is not ours'
        @(Get-RcRuns $recovery).Count | Should -Be 0
    }

    It 'puts the old DLL back when placing the new one fails after the old one was renamed' {
        [IO.File]::WriteAllText($target, $oldText)
        Mock Move-TpmPatchCreationHandle {
            $script:RcMoveCalls++
            if ($script:RcMoveCalls -eq 2) { throw 'simulated stop before the new file is placed' }
            & $script:RcRealMove -Handle $Handle -Destination $Destination
        }
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*simulated stop*'
        [IO.File]::ReadAllText($target) | Should -Be $oldText
        Test-Path -LiteralPath $aside | Should -BeFalse
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $target) -Force | ForEach-Object Name) | Should -Be @('Assembly-CSharp.dll')
        $runs = @(Get-RcRuns $recovery)
        $runs.Count | Should -Be 1
        (Read-RcReceipt $runs[0].FullName).State | Should -BeExactly 'RolledBack'
    }

    It 'leaves the old DLL recoverable under its .tpm-off name when even the put-back fails' {
        [IO.File]::WriteAllText($target, $oldText)
        Mock Move-TpmPatchCreationHandle {
            $script:RcMoveCalls++
            if ($script:RcMoveCalls -ge 2) { throw 'simulated stop, and nothing can be renamed any more' }
            & $script:RcRealMove -Handle $Handle -Destination $Destination
        }
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*requires attention*'
        [IO.File]::ReadAllText($aside) | Should -Be $oldText
        Test-Path -LiteralPath $target | Should -BeFalse
        $runs = @(Get-RcRuns $recovery)
        $runs.Count | Should -Be 1
        (Read-RcReceipt $runs[0].FullName).State | Should -BeExactly 'Prepared'
    }

    It 'never deletes the old DLL when Undo fails part way' {
        [IO.File]::WriteAllText($target, $oldText)
        $oldHash = (Get-FileHash -LiteralPath $target).Hash
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        Mock Move-TpmPatchCreationHandle {
            $script:RcMoveCalls++
            if ($script:RcMoveCalls -eq 2) { throw 'simulated stop while the old file is being put back' }
            & $script:RcRealMove -Handle $Handle -Destination $Destination
        }
        { Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false } | Should -Throw '*simulated stop*'
        (Get-FileHash -LiteralPath $aside).Hash | Should -Be $oldHash
        (Get-FileHash -LiteralPath $target).Hash | Should -Be $entry.SourceSha256
        (Read-RcReceipt $applied.RecoveryDirectory).State | Should -BeExactly 'Applied'
    }

    It 'refuses Undo when the placed DLL was changed afterward and keeps both files' {
        [IO.File]::WriteAllText($target, $oldText)
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        [IO.File]::WriteAllText($target, 'edited by the player after the patch')
        { Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false } | Should -Throw '*Grouped target conflict*'
        [IO.File]::ReadAllText($target) | Should -Be 'edited by the player after the patch'
        [IO.File]::ReadAllText($aside) | Should -Be $oldText
    }

    It 'still refuses a different file for every other recipe' {
        $other = $entry | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $other.Id = 'some-other-create-recipe'
        $otherContent = @{ Schema = 3; Entries = @($other) } | ConvertTo-Json -Depth 12
        $otherInputs = @{} + $inputs
        $otherInputs.CatalogContent = $otherContent
        $otherInputs.CatalogSha256 = (Get-TpmPatchTextSha256 $otherContent)
        $otherInputs.PatchId = $other.Id
        [IO.File]::WriteAllText($target, $oldText)
        { Invoke-TpmCatalogPatch @otherInputs -Confirm:$false } | Should -Throw '*Grouped target conflict*'
        [IO.File]::ReadAllText($target) | Should -Be $oldText
        Test-Path -LiteralPath $aside | Should -BeFalse
        @(Get-RcRuns $recovery).Count | Should -Be 0
    }
}
