#Requires -Module Pester

Describe 'Rabbids Assembly-CSharp.dll restore' {
    BeforeAll {
        $programRoot = Split-Path -Parent $PSScriptRoot
        . (Join-Path $programRoot 'scripts\TpmRequiredPatchEngine.ps1')
        $parseErrors = $null
        $mainAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $programRoot 'TeknoParrot-Manager.ps1'), [ref]$null, [ref]$parseErrors)
        if ($parseErrors.Count) { throw 'Unable to parse manager helper source.' }
        foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','Test-TpmPathLengthAllowed')) {
            $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
            if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
            . ([scriptblock]::Create($functionAst.Extent.Text))
        }
        [void](Get-TpmSupportNativeType)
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
        $payload = Join-Path $stage $entry.Operations[0].Payload
        foreach ($folder in @((Split-Path -Parent $target), (Split-Path -Parent $payload), $recovery)) {
            [void][IO.Directory]::CreateDirectory($folder)
        }
        [IO.File]::WriteAllText($exe, 'synthetic game program')
        [IO.File]::WriteAllText($payload, 'synthetic catalog DLL')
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
    }

    It 'leaves the exact Rabbids DLL in place without a new receipt' {
        [IO.File]::Copy($payload, $target)
        [IO.File]::SetLastWriteTimeUtc($target, [datetime]::new(2001, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
        $before = [IO.File]::GetLastWriteTimeUtc($target)
        (Invoke-TpmCatalogPatch @inputs -Confirm:$false).Status | Should -Be 'AlreadyApplied'
        (Get-FileHash -LiteralPath $target).Hash | Should -Be $entry.SourceSha256
        [IO.File]::GetLastWriteTimeUtc($target) | Should -Be $before
        @(Get-ChildItem -LiteralPath $recovery -Force).Count | Should -Be 0
    }

    It 'refuses an unknown Rabbids DLL and explains that it was left alone' {
        [IO.File]::WriteAllText($target, 'unknown synthetic DLL')
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*Grouped target conflict*'
        $plan = Get-TpmPatchPlan @inputs
        (Get-TpmRequiredPatchPlainReason -Status 'BLOCKED' -Reason $plan.Reason) |
            Should -Be 'A file in the game folder is different from what the patch expects. It was left alone.'
        [IO.File]::ReadAllText($target) | Should -Be 'unknown synthetic DLL'
        @(Get-ChildItem -LiteralPath $recovery -Force).Count | Should -Be 0
    }
}

Describe 'Standalone update backup' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '..\tools\TpmAutoUpdate.Core.psm1') -Force
    }

    BeforeEach {
        $install = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($install)
        $scriptPath = Join-Path $install 'manager.ps1'
        [IO.File]::WriteAllBytes($scriptPath, [byte[]](0, 10, 13, 65, 255))
    }

    It 'backs up the only file replaced by the standalone updater and restores its exact bytes' {
        $originalHash = (Get-FileHash -LiteralPath $scriptPath).Hash
        $backup = New-TpmUpdateBackup -Path $scriptPath
        (Get-FileHash -LiteralPath $backup).Hash | Should -Be $originalHash
        [IO.File]::WriteAllText($scriptPath, 'synthetic replacement')
        Copy-Item -LiteralPath $backup -Destination $scriptPath -Force -ErrorAction Stop
        (Get-FileHash -LiteralPath $scriptPath).Hash | Should -Be $originalHash
    }

    It 'does not copy through a junction beside or above the selected file' {
        $outside = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($outside)
        $outsideFile = Join-Path $outside 'outside.ps1'
        [IO.File]::WriteAllText($outsideFile, 'must not be copied or changed')
        $junction = Join-Path $install 'linked'
        [void](New-Item -ItemType Junction -Path $junction -Target $outside -ErrorAction Stop)
        try {
            $backup = New-TpmUpdateBackup -Path $scriptPath
            @(Get-ChildItem -LiteralPath (Split-Path -Parent $backup) -Force).Name | Should -Be 'manager.ps1'
            { New-TpmUpdateBackup -Path (Join-Path $junction 'outside.ps1') } | Should -Throw '*reparse point*'
            @(Get-ChildItem -LiteralPath $outside -Force).Name | Should -Be 'outside.ps1'
            [IO.File]::ReadAllText($outsideFile) | Should -Be 'must not be copied or changed'
        } finally {
            [IO.Directory]::Delete($junction)
        }
    }

    It 'reports an exclusively locked input and creates no backup file' {
        $lock = [IO.File]::Open($scriptPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            { New-TpmUpdateBackup -Path $scriptPath } | Should -Throw '*manager.ps1*'
            @(Get-ChildItem -LiteralPath $install -Filter 'manager.ps1' -File -Recurse -Force).Count | Should -Be 1
        } finally {
            $lock.Dispose()
        }
    }
}
