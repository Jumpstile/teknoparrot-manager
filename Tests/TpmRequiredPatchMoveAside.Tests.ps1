#Requires -Module Pester

# Dragon Dance: put DDrawCompat's ddraw.dll in the game folder and rename every other DLL there aside (add .tpm-off), all in one
# plan, so the game is never left half fixed. Who is helped: a player whose Dragon Dance needs exactly that. Nothing is deleted,
# every rename is undone by Undo, and a failure puts every file back. Synthetic files in TestDrive only; nothing real is run.
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $mainScriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $parseTokens = $null
    $parseErrors = $null
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainScriptPath, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Unable to parse manager helper source for move-aside tests.' }
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathLengthAllowed','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)
    function Write-Log { param([string]$msg) }
    # The question before installing is written with the product's text helpers; these stand-ins only record the sentences.
    function Write-TpmText { param([AllowEmptyString()][string]$Text, [string]$Color, [int]$HangingIndent, [switch]$BlankBefore, [switch]$BlankAfter) [void]$script:MaSaid.Add($Text) }
    function Format-TpmNameList { param([string[]]$Names) return ($Names -join ', ') }
    function Format-TpmCountNoun { param([int]$Count, [string]$Singular) return ('{0} {1}' -f $Count, $Singular) }
    function Format-TpmGameCount { param([int]$Count) return ('{0} game' -f $Count) }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    function Get-MaBytes { param([string]$Text) return ,[Text.Encoding]::ASCII.GetBytes($Text) }
    function Get-MaSha256 {
        param([Parameter(Mandatory)][byte[]]$Bytes)
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '') } finally { $sha.Dispose() }
    }
    function Get-MaDisk { param($Case, [string]$Name) return ,[IO.File]::ReadAllBytes((Join-Path $Case.Game $Name)) }
    function Get-MaRuns { param($Case) return @(Get-ChildItem -LiteralPath $Case.Inputs.RecoveryRoot -Directory -ErrorAction SilentlyContinue | Where-Object Name -Match '^[a-f0-9]{32}$') }
    function Read-MaReceipt { param([string]$Directory) return ([IO.File]::ReadAllText((Join-Path $Directory 'receipt.json')) | ConvertFrom-Json) }

    # A game folder: the game program, iDmacDrv32.dll, the DLLs named in -Dlls (name -> text), files that must never move, and the
    # player's DDrawCompat ZIP. -OldDdraw puts an older ddraw.dll there. -NoMoveAside makes the same recipe without the rename step.
    function New-MaCase {
        param([Parameter(Mandatory)][string]$Name, [hashtable]$Dlls = @{ 'a.dll' = 'dll a'; 'B.DLL' = 'dll b' }, [string]$OldDdraw = '', [switch]$NoMoveAside)
        $base = Join-Path $TestDrive $Name
        $game = Join-Path $base 'g'; $payload = Join-Path $base 'p'; $recovery = Join-Path $base 'r'; $protected = Join-Path $base 'x'; $src = Join-Path $base 's'; $temp = Join-Path $base 't'
        foreach ($directory in @($game, $payload, $recovery, $protected, $src, $temp, (Join-Path $game 'sub'))) { [void][IO.Directory]::CreateDirectory($directory) }
        $script:TpmOwnedLayout = [pscustomobject]@{ Root = $base; Temp = $temp }
        [IO.File]::WriteAllBytes((Join-Path $game 'game_liong.exe'), (Get-MaBytes 'synthetic program; never run'))
        [IO.File]::WriteAllBytes((Join-Path $game 'iDmacDrv32.dll'), (Get-MaBytes 'idmac dll'))
        foreach ($dll in $Dlls.Keys) { [IO.File]::WriteAllBytes((Join-Path $game $dll), (Get-MaBytes $Dlls[$dll])) }
        # Never moved: a file that is not a DLL, a long extension the *.dll search also finds (.dllx), and a DLL inside a subfolder.
        [IO.File]::WriteAllBytes((Join-Path $game 'readme.txt'), (Get-MaBytes 'readme'))
        [IO.File]::WriteAllBytes((Join-Path $game 'odd.dllx'), (Get-MaBytes 'not a dll'))
        [IO.File]::WriteAllBytes((Join-Path $game 'sub\inner.dll'), (Get-MaBytes 'inner dll'))
        if ($OldDdraw) { [IO.File]::WriteAllBytes((Join-Path $game 'ddraw.dll'), (Get-MaBytes $OldDdraw)) }
        $ddraw = Get-MaBytes 'DDrawCompat synthetic ddraw'
        $zip = [IO.Compression.ZipFile]::Open((Join-Path $src 'DDrawCompat-v0.7.2.zip'), [IO.Compression.ZipArchiveMode]::Create)
        try {
            $member = $zip.CreateEntry('ddraw.dll'); $stream = $member.Open(); try { $stream.Write($ddraw, 0, $ddraw.Length) } finally { $stream.Dispose() }
            $other = $zip.CreateEntry('readme.txt'); $stream = $other.Open(); try { $stream.Write((Get-MaBytes 'zip readme'), 0, 10) } finally { $stream.Dispose() }
        } finally { $zip.Dispose() }
        $operation = [ordered]@{ Type = 'CopyFolder'; DestinationRoot = 'Game'; Destination = ''; Files = @([pscustomobject]@{ Path = 'ddraw.dll'; Size = [int64]$ddraw.Length; Sha256 = (Get-MaSha256 $ddraw) }) }
        if (-not $NoMoveAside) { $operation['MoveAsideOtherDlls'] = @('iDmacDrv32.dll', 'ddraw.dll') }
        $entry = [pscustomobject]@{
            Id = 'ma.test'; ProfileId = 'MaTest'; Executable = 'game_liong.exe'; ExecutableSha256 = ''; SourceUrl = ''; SourceRevision = ''
            SourceRole = 'UserSelected'; SourceSet = 'DDrawCompat-v0.7.2.zip'; SourceEntry = ''; ExclusiveGroup = ''; Prerequisites = @()
            Operations = @([pscustomobject]$operation)
        }
        $content = [pscustomobject]@{ Schema = 3; Entries = @($entry) } | ConvertTo-Json -Depth 8
        return [pscustomobject]@{
            Entry = $entry; Game = $game; Src = $src; Ddraw = $ddraw; Base = $base
            Inputs = @{ CatalogContent = $content; CatalogSha256 = (Get-TpmPatchTextSha256 $content); PatchId = 'ma.test'; ProfileId = 'MaTest'; GameRoot = $game; PayloadRoot = $payload; RecoveryRoot = $recovery; ProtectedRoots = @($protected) }
        }
    }
    function Get-MaStagedInputs {
        param($Case)
        $stage = New-TpmRequiredPatchPayloadStage -Entry $Case.Entry -SourceRoot $Case.Src
        $inputs = @{} + $Case.Inputs
        $inputs.PayloadRoot = $stage.Root
        return $inputs
    }
    # Every file the setup made is exactly as it was: DLL names with their bytes, no ddraw.dll (or the old one), no .tpm-off file.
    function Assert-MaOriginal {
        param($Case, [hashtable]$Dlls = @{ 'a.dll' = 'dll a'; 'B.DLL' = 'dll b' }, [string]$OldDdraw = '')
        foreach ($dll in $Dlls.Keys) {
            (Get-MaDisk $Case $dll) | Should -Be (Get-MaBytes $Dlls[$dll])
            Test-Path -LiteralPath (Join-Path $Case.Game ($dll + '.tpm-off')) | Should -BeFalse
        }
        if ($OldDdraw) { (Get-MaDisk $Case 'ddraw.dll') | Should -Be (Get-MaBytes $OldDdraw) } else { Test-Path -LiteralPath (Join-Path $Case.Game 'ddraw.dll') | Should -BeFalse }
        (Get-MaDisk $Case 'iDmacDrv32.dll') | Should -Be (Get-MaBytes 'idmac dll')
    }
}

Describe 'ddraw.dll goes in and the other DLLs are renamed aside in one plan' {
    It 'places ddraw.dll, renames the other DLLs, and touches nothing else' {
        $case = New-MaCase 'ok'
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
        (Get-MaDisk $case 'iDmacDrv32.dll') | Should -Be (Get-MaBytes 'idmac dll')
        foreach ($pair in @(@('a.dll', 'dll a'), @('B.DLL', 'dll b'))) {
            Test-Path -LiteralPath (Join-Path $case.Game $pair[0]) | Should -BeFalse
            (Get-MaDisk $case ($pair[0] + '.tpm-off')) | Should -Be (Get-MaBytes $pair[1])
        }
        (Get-MaDisk $case 'readme.txt') | Should -Be (Get-MaBytes 'readme')
        (Get-MaDisk $case 'odd.dllx') | Should -Be (Get-MaBytes 'not a dll')
        (Get-MaDisk $case 'sub\inner.dll') | Should -Be (Get-MaBytes 'inner dll')
        Test-Path -LiteralPath (Join-Path $case.Game 'odd.dllx.tpm-off') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $case.Game 'sub\inner.dll.tpm-off') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $case.Game -Filter '.tpm-*').Count | Should -Be 0
    }

    It 'never renames iDmacDrv32.dll or ddraw.dll, whatever the letter case' {
        $case = New-MaCase 'keep' -Dlls @{ 'a.dll' = 'dll a' } -OldDdraw 'older ddraw'
        Rename-Item -LiteralPath (Join-Path $case.Game 'iDmacDrv32.dll') -NewName 'IDMACDRV32.DLL'
        $inputs = Get-MaStagedInputs $case
        [void](Invoke-TpmCatalogPatch @inputs -Confirm:$false)
        Test-Path -LiteralPath (Join-Path $case.Game 'IDMACDRV32.DLL') | Should -BeTrue
        @(Get-ChildItem -LiteralPath $case.Game -Filter '*.tpm-off' | ForEach-Object Name) | Should -Be @('a.dll.tpm-off')
    }

    It 'records the DLL names and hashes read at plan time in the receipt' {
        $case = New-MaCase 'receipt'
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $receipt = Read-MaReceipt $applied.RecoveryDirectory
        $receipt.State | Should -BeExactly 'Applied'
        $moves = @($receipt.Operations | Where-Object Type -CEQ 'MoveAside')
        @($moves.Target) | Should -Be @('a.dll', 'B.DLL')
        $moves[0].BeforeSha256 | Should -BeExactly (Get-MaSha256 (Get-MaBytes 'dll a'))
        $moves[1].BeforeSha256 | Should -BeExactly (Get-MaSha256 (Get-MaBytes 'dll b'))
        @($receipt.Operations).Count | Should -Be 3
    }

    It 'works when there are no other DLLs to rename' {
        $case = New-MaCase 'none' -Dlls @{}
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
        @((Read-MaReceipt $applied.RecoveryDirectory).Operations).Count | Should -Be 1
        $undone = Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false
        $undone.Status | Should -BeExactly 'Restored'
        Assert-MaOriginal $case -Dlls @{}
    }

    It 'does nothing when run again after it worked' {
        $case = New-MaCase 'rerun'
        $inputs = Get-MaStagedInputs $case
        [void](Invoke-TpmCatalogPatch @inputs -Confirm:$false)
        (Invoke-TpmCatalogPatch @inputs -Confirm:$false).Status | Should -BeExactly 'AlreadyApplied'
        @(Get-MaRuns $case).Count | Should -Be 1
    }

    It 'renames only the other DLLs when ddraw.dll is already there, and undo renames them back and keeps that ddraw.dll' {
        # Mutation: leave the "files already match" rows in the plan -> it is refused as a mixed state and the player's other DLLs are never renamed.
        # Mutation: undo still demands a copied file in the saved copy -> the renames can never be undone.
        # Mutation: drop the "files already match" rows even when a copied file is also on the rename list -> the patch file itself is renamed away and reported as installed.
        $case = New-MaCase 'mixed'
        [IO.File]::WriteAllBytes((Join-Path $case.Game 'ddraw.dll'), $case.Ddraw)
        $inputs = Get-MaStagedInputs $case
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Ready'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        foreach ($pair in @(@('a.dll', 'dll a'), @('B.DLL', 'dll b'))) {
            Test-Path -LiteralPath (Join-Path $case.Game $pair[0]) | Should -BeFalse
            (Get-MaDisk $case ($pair[0] + '.tpm-off')) | Should -Be (Get-MaBytes $pair[1])
        }
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
        $receipt = Read-MaReceipt $applied.RecoveryDirectory
        @($receipt.Operations).Count | Should -Be 2
        @($receipt.Operations | Where-Object Type -CEQ 'MoveAside').Count | Should -Be 2
        (Invoke-TpmCatalogPatch @inputs -Confirm:$false).Status | Should -BeExactly 'AlreadyApplied'
        @(Get-MaRuns $case).Count | Should -Be 1
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        foreach ($pair in @(@('a.dll', 'dll a'), @('B.DLL', 'dll b'))) {
            (Get-MaDisk $case $pair[0]) | Should -Be (Get-MaBytes $pair[1])
            Test-Path -LiteralPath (Join-Path $case.Game ($pair[0] + '.tpm-off')) | Should -BeFalse
        }
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
        (Read-MaReceipt $applied.RecoveryDirectory).State | Should -BeExactly 'Restored'
        # The end of the same rule: a recipe that copies a DLL but leaves it off its keep list would rename its own patch file. That is still refused, and nothing changes.
        $self = New-MaCase 'selfrename'
        [IO.File]::WriteAllBytes((Join-Path $self.Game 'ddraw.dll'), $self.Ddraw)
        $contradiction = $self.Entry | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $contradiction.Operations[0].MoveAsideOtherDlls = @('iDmacDrv32.dll')
        $selfInputs = Get-MaStagedInputs $self
        $selfInputs.CatalogContent = [pscustomobject]@{ Schema = 3; Entries = @($contradiction) } | ConvertTo-Json -Depth 8
        $selfInputs.CatalogSha256 = Get-TpmPatchTextSha256 $selfInputs.CatalogContent
        $selfPlan = Get-TpmPatchPlan @selfInputs
        $selfPlan.Status | Should -BeExactly 'Unavailable'
        $selfPlan.Reason | Should -BeExactly 'Duplicate target/payload.'
        (Get-MaDisk $self 'ddraw.dll') | Should -Be $self.Ddraw
        Test-Path -LiteralPath (Join-Path $self.Game 'ddraw.dll.tpm-off') | Should -BeFalse
    }
}

Describe 'Undo puts every DLL back and takes ddraw.dll out again' {
    It 'renames every DLL back and removes the ddraw.dll it placed' {
        $case = New-MaCase 'undo'
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $undone = Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false
        $undone.Status | Should -BeExactly 'Restored'
        Assert-MaOriginal $case
        (Read-MaReceipt $applied.RecoveryDirectory).State | Should -BeExactly 'Restored'
    }

    It 'puts the previous ddraw.dll back when there was one' {
        $case = New-MaCase 'undoold' -OldDdraw 'older ddraw'
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
        [void](Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false)
        Assert-MaOriginal $case -OldDdraw 'older ddraw'
    }

    It 'refuses to undo, and moves nothing, when a DLL name has been used again' {
        $case = New-MaCase 'taken'
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        [IO.File]::WriteAllBytes((Join-Path $case.Game 'a.dll'), (Get-MaBytes 'a new a.dll'))
        { Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false } | Should -Throw
        (Get-MaDisk $case 'a.dll') | Should -Be (Get-MaBytes 'a new a.dll')
        (Get-MaDisk $case 'a.dll.tpm-off') | Should -Be (Get-MaBytes 'dll a')
        (Get-MaDisk $case 'B.DLL.tpm-off') | Should -Be (Get-MaBytes 'dll b')
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
    }

    It 'refuses to undo when a renamed DLL was changed after the patch' {
        $case = New-MaCase 'edited'
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        [IO.File]::WriteAllBytes((Join-Path $case.Game 'B.DLL.tpm-off'), (Get-MaBytes 'edited by someone'))
        { Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false } | Should -Throw
        (Get-MaDisk $case 'B.DLL.tpm-off') | Should -Be (Get-MaBytes 'edited by someone')
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
    }
}

Describe 'A failure puts every file back' {
    It 'changes nothing when the staged ddraw.dll is swapped before the install' {
        $case = New-MaCase 'swapped'
        $inputs = Get-MaStagedInputs $case
        [IO.File]::WriteAllBytes((Join-Path $inputs.PayloadRoot 'cf-0.tmp'), (Get-MaBytes 'tampered'))
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw
        Assert-MaOriginal $case
        @(Get-MaRuns $case).Count | Should -Be 0
    }

    It 'renames every DLL back and removes ddraw.dll when the last check fails' {
        $case = New-MaCase 'rollback' -OldDdraw 'older ddraw'
        $inputs = Get-MaStagedInputs $case
        $check = { param($State) if ($State -ceq 'published') { throw 'simulated failure after the files were changed' } }
        { Invoke-TpmCatalogPatch @inputs -ValidationAction $check -Confirm:$false } | Should -Throw '*simulated failure*'
        Assert-MaOriginal $case -OldDdraw 'older ddraw'
        $run = @(Get-MaRuns $case)
        (Read-MaReceipt $run[0].FullName).State | Should -BeExactly 'RolledBack'
    }

    It 'rolls back the ddraw.dll copy and the renames done so far when one rename fails part way' {
        $dlls = @{ 'a.dll' = 'dll a'; 'b.dll' = 'dll b'; 'c.dll' = 'dll c' }
        $case = New-MaCase 'midway' -Dlls $dlls
        $inputs = Get-MaStagedInputs $case
        # Someone drops c.dll.tpm-off in after the plan was checked but before the renames start (the second check point).
        $counter = @{ Calls = 0 }
        $game = $case.Game
        $check = { param($State) $counter.Calls++; if ($counter.Calls -eq 2) { [IO.File]::WriteAllBytes((Join-Path $game 'c.dll.tpm-off'), [Text.Encoding]::ASCII.GetBytes('foreign')) } }
        { Invoke-TpmCatalogPatch @inputs -ValidationAction $check -Confirm:$false } | Should -Throw
        (Get-MaDisk $case 'a.dll') | Should -Be (Get-MaBytes 'dll a')
        (Get-MaDisk $case 'b.dll') | Should -Be (Get-MaBytes 'dll b')
        (Get-MaDisk $case 'c.dll') | Should -Be (Get-MaBytes 'dll c')
        Test-Path -LiteralPath (Join-Path $case.Game 'a.dll.tpm-off') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $case.Game 'b.dll.tpm-off') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll') | Should -BeFalse
        (Get-MaDisk $case 'c.dll.tpm-off') | Should -Be (Get-MaBytes 'foreign')
        (Read-MaReceipt (@(Get-MaRuns $case)[0]).FullName).State | Should -BeExactly 'RolledBack'
    }
}

Describe 'A rename that is not safe is refused before anything changes' {
    It 'refuses when a .tpm-off name is already taken, with a plain message' {
        $case = New-MaCase 'collision'
        [IO.File]::WriteAllBytes((Join-Path $case.Game 'a.dll.tpm-off'), (Get-MaBytes 'someone else'))
        $inputs = Get-MaStagedInputs $case
        $plan = Get-TpmPatchPlan @inputs
        $plan.Status | Should -BeExactly 'Unavailable'
        $plan.Reason | Should -BeExactly 'TeknoParrot Manager will not rename "a.dll" because "a.dll.tpm-off" already exists in the game folder. Nothing was changed.'
        (Get-TpmRequiredPatchPlainReason -Status 'BLOCKED' -Reason $plan.Reason) | Should -BeLike 'A DLL file in the game folder could not be renamed*nothing was changed*'
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*already exists in the game folder*'
        (Get-MaDisk $case 'a.dll.tpm-off') | Should -Be (Get-MaBytes 'someone else')
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll') | Should -BeFalse
        (Get-MaDisk $case 'B.DLL') | Should -Be (Get-MaBytes 'dll b')
    }

    It 'refuses when a DLL is locked by another program' {
        $case = New-MaCase 'locked'
        $inputs = Get-MaStagedInputs $case
        $lock = New-Object IO.FileStream((Join-Path $case.Game 'a.dll'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $plan = Get-TpmPatchPlan @inputs
            $plan.Status | Should -BeExactly 'Unavailable'
            $plan.Reason | Should -BeLike '*"a.dll" is in use or cannot be read, so it was not renamed*Nothing was changed.'
            { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw
        } finally { $lock.Dispose() }
        Assert-MaOriginal $case
    }

    It 'refuses a DLL that is a link (reparse point)' {
        $case = New-MaCase 'link'
        $outside = Join-Path $case.Base 'outside.dll'
        [IO.File]::WriteAllBytes($outside, (Get-MaBytes 'outside'))
        try { [void](New-Item -ItemType SymbolicLink -Path (Join-Path $case.Game 'z.dll') -Target $outside -ErrorAction Stop) }
        catch { Set-ItResult -Skipped -Because 'this account cannot create a file symbolic link here'; return }
        $inputs = Get-MaStagedInputs $case
        $plan = Get-TpmPatchPlan @inputs
        $plan.Status | Should -BeExactly 'Unavailable'
        $plan.Reason | Should -BeLike '*"z.dll" because it is a shortcut or link*Nothing was changed.'
        (Get-MaDisk $case 'a.dll') | Should -Be (Get-MaBytes 'dll a')
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll') | Should -BeFalse
    }
}

Describe 'Recipes without the rename step and older receipts are not affected' {
    It 'leaves every DLL alone when the recipe has no MoveAsideOtherDlls, and undo still works' {
        $case = New-MaCase 'plain' -NoMoveAside
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        @((Read-MaReceipt $applied.RecoveryDirectory).Operations | Where-Object Type -CEQ 'MoveAside').Count | Should -Be 0
        (Get-MaDisk $case 'a.dll') | Should -Be (Get-MaBytes 'dll a')
        Test-Path -LiteralPath (Join-Path $case.Game 'a.dll.tpm-off') | Should -BeFalse
        [void](Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false)
        Assert-MaOriginal $case
    }

    It 'refuses a recipe whose keep list is not a list of DLL names, or is not in the game folder' {
        $case = New-MaCase 'badkeep'
        $bad = $case.Entry | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $bad.Operations[0].MoveAsideOtherDlls = @('..\evil.dll')
        $content = [pscustomobject]@{ Schema = 3; Entries = @($bad) } | ConvertTo-Json -Depth 8
        $inputs = Get-MaStagedInputs $case
        $inputs.CatalogContent = $content
        $inputs.CatalogSha256 = Get-TpmPatchTextSha256 $content
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Unavailable'
        Assert-MaOriginal $case
    }
}

Describe 'The receipt stays small with many DLLs' {
    It 'renames 40 DLLs, undoes them, and the receipt is far under the size limit' {
        $dlls = @{}
        foreach ($i in 1..40) { $dlls[('lib{0:D2}.dll' -f $i)] = ('dll number ' + $i) }
        $case = New-MaCase 'many' -Dlls $dlls
        $inputs = Get-MaStagedInputs $case
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        @(Get-ChildItem -LiteralPath $case.Game -Filter '*.tpm-off').Count | Should -Be 40
        $size = (Get-Item -LiteralPath (Join-Path $applied.RecoveryDirectory 'receipt.json')).Length
        Write-Host ('Receipt with 40 renamed DLLs plus ddraw.dll: {0} bytes (limit {1}).' -f $size, $script:TpmReceiptMaxBytes)
        $size | Should -BeLessThan 100000
        [void](Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false)
        Assert-MaOriginal $case -Dlls $dlls
        $restored = (Get-Item -LiteralPath (Join-Path $applied.RecoveryDirectory 'receipt.json')).Length
        Write-Host ('Same receipt after Undo: {0} bytes.' -f $restored)
    }

    It 'refuses more DLLs than the limit and changes nothing' {
        $dlls = @{}
        foreach ($i in 1..($script:TpmMoveAsideMaxFiles + 1)) { $dlls[('lib{0:D3}.dll' -f $i)] = 'x' }
        $case = New-MaCase 'toomany' -Dlls $dlls
        $inputs = Get-MaStagedInputs $case
        $plan = Get-TpmPatchPlan @inputs
        $plan.Status | Should -BeExactly 'Unavailable'
        $plan.Reason | Should -BeLike '*will not rename more than*'
        Assert-MaOriginal $case -Dlls $dlls
    }
}

Describe 'The patch menu check lets the ddraw.dll plan install' {
    It 'installs ddraw.dll and renames the other DLLs when the menu check runs' {
        $case = New-MaCase 'menu'
        $stage = New-TpmRequiredPatchPayloadStage -Entry $case.Entry -SourceRoot $case.Src
        $inputs = @{} + $case.Inputs
        $inputs.PayloadRoot = $stage.Root
        $menuCheck = { param($validationState) Assert-TpmRequiredPatchStagedPayloadUnchanged -Stage $stage }
        $applied = Invoke-TpmCatalogPatch @inputs -ValidationAction $menuCheck -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        (Get-MaDisk $case 'ddraw.dll') | Should -Be $case.Ddraw
        Test-Path -LiteralPath (Join-Path $case.Game 'a.dll.tpm-off') | Should -BeTrue
    }
}

Describe 'The question before installing says only what will really happen' {
    BeforeEach { $script:MaSaid = New-Object 'System.Collections.Generic.List[string]' }

    It 'says the DLLs are only renamed when ddraw.dll is already there, and "also" renamed when it is copied too' {
        # Mutation: always print the "will also rename" sentence -> a player whose ddraw.dll is already in place is told about a copy that does not happen.
        # Mutation: always print the "only rename" sentence -> a player whose ddraw.dll is about to be copied is not told about it.
        $placed = New-MaCase 'say-placed'
        [IO.File]::WriteAllBytes((Join-Path $placed.Game 'ddraw.dll'), $placed.Ddraw)
        $placedInputs = Get-MaStagedInputs $placed
        Write-TpmRequiredPatchPlan -Candidates @([pscustomobject]@{ Entry = $placed.Entry; Plan = (Get-TpmPatchPlan @placedInputs) })
        $text = $script:MaSaid -join "`n"
        $text | Should -Match 'The patch files are already in the game folder\. TeknoParrot Manager will only add \.tpm-off to the names of the other DLL files, so the game does not use them\. Nothing is deleted, and undo renames them back\.'
        $text | Should -Not -Match 'will also rename'
        $script:MaSaid.Clear()
        $fresh = New-MaCase 'say-fresh'
        $freshInputs = Get-MaStagedInputs $fresh
        Write-TpmRequiredPatchPlan -Candidates @([pscustomobject]@{ Entry = $fresh.Entry; Plan = (Get-TpmPatchPlan @freshInputs) })
        $text = $script:MaSaid -join "`n"
        $text | Should -Match 'TeknoParrot Manager will also rename the other DLL files in the game folder by adding \.tpm-off to their names'
        $text | Should -Not -Match 'already in the game folder'
    }
}
