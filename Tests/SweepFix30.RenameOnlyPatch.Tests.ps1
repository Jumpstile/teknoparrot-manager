#Requires -Module Pester

# A program patch whose bytes are already in the game program (patched by hand) still has its DLL renamed. The question before installing
# and its details must say only that: the program is not fixed again, and it is not "the exact original version".
# The production script is parsed and only its function definitions are dot-sourced, plus the patch engine. Synthetic files in TestDrive only.
BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The production script could not be parsed.' }
    $functionFile = Join-Path $TestDrive 'sweepfix30-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    [void](Get-TpmSupportNativeType)

    function ConvertTo-S30Hex { param([byte[]]$Bytes) return (($Bytes | ForEach-Object { $_.ToString('X2') }) -join ' ') }

    # A game folder with a 4096-byte synthetic program, a recipe that fixes two spots in it and renames ddraw.dll, and the real plan for it.
    # -Start picks the program the folder starts with: the exact Original, or the Patched one (as if the player fixed it by hand).
    function New-S30Case {
        param([Parameter(Mandatory)][string]$Name, [ValidateSet('Original', 'Patched')][string]$Start = 'Original')
        $base = Join-Path $TestDrive $Name
        $game = Join-Path $base 'g'
        foreach ($directory in @($game, (Join-Path $base 'p'), (Join-Path $base 'r'), (Join-Path $base 'x'))) { [void][IO.Directory]::CreateDirectory($directory) }
        $random = New-Object Random 11
        $original = New-Object byte[] 4096
        $random.NextBytes($original)
        $patched = [byte[]]$original.Clone()
        $patches = @()
        foreach ($run in @(@(0x100, 20), @(0x200, 1))) {
            $old = [byte[]]$original[$run[0]..($run[0] + $run[1] - 1)]
            $new = [byte[]]@($old | ForEach-Object { $_ -bxor 0xFF })
            [Array]::Copy($new, 0, $patched, $run[0], $new.Length)
            $patches += @([pscustomobject]@{ Offset = ('{0:X}' -f $run[0]); Old = (ConvertTo-S30Hex $old); New = (ConvertTo-S30Hex $new) })
        }
        $operation = [pscustomobject]@{ Type = 'PatchBytes'; Target = 'game.exe'; Size = 4096; BeforeCrc32 = (Get-TpmPatchCrc32 $original); AfterCrc32 = (Get-TpmPatchCrc32 $patched); Patches = $patches }
        $move = [pscustomobject]@{ Type = 'MoveAsideFile'; Target = 'ddraw.dll' }
        $entry = [pscustomobject]@{
            Id = 's30.test'; ProfileId = 'S30Test'; BuildName = 'Sweep Game (1.0)[TP]'; Executable = 'game.exe'; ExecutableSha256 = ''
            SourceUrl = ''; SourceRevision = ''; ExclusiveGroup = ''; Prerequisites = @(); Operations = @($operation, $move)
        }
        [IO.File]::WriteAllBytes((Join-Path $game 'game.exe'), $(if ($Start -ceq 'Patched') { $patched } else { $original }))
        [IO.File]::WriteAllBytes((Join-Path $game 'ddraw.dll'), [Text.Encoding]::ASCII.GetBytes('synthetic ddraw; never run'))
        $content = [pscustomobject]@{ Schema = 3; Entries = @($entry) } | ConvertTo-Json -Depth 8
        $plan = Get-TpmPatchPlan -CatalogContent $content -CatalogSha256 (Get-TpmPatchTextSha256 $content) -PatchId 's30.test' -ProfileId 'S30Test' `
            -GameRoot $game -PayloadRoot (Join-Path $base 'p') -RecoveryRoot (Join-Path $base 'r') -ProtectedRoots @((Join-Path $base 'x'))
        return [pscustomobject]@{ Plan = $plan; Candidate = [pscustomobject]@{ Entry = $entry; Plan = $plan } }
    }

    function Get-S30Text { return ((@($script:S30Screen | ForEach-Object { $_ }) -join ' ') -replace '\s+', ' ') }
}

Describe 'The question before installing a program patch' {
    BeforeEach {
        $script:S30Screen = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-Host { [void]$script:S30Screen.Add([string]($Object -join ' ')) }
        Mock Write-Log {}
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Test-TpmInteractiveInput { return $true }
    }

    It 'says only that a DLL will be renamed when the program already has the fix' {
        # Mutation: build the text from the recipe alone -> "will fix a few spots" and "the exact original version" for a program that is already fixed.
        $case = New-S30Case 'patched' -Start Patched
        $case.Plan.Status | Should -BeExactly 'Ready'
        Write-TpmRequiredPatchPlan -Candidates @($case.Candidate)
        $text = Get-S30Text
        $text | Should -Match 'The game program already has the fix\. TeknoParrot Manager will add \.tpm-off to the name of ddraw\.dll, so the game does not use it\.'
        $text | Should -Match 'undo puts everything back'
        $text | Should -Not -Match 'fix a few spots'
        $blocks = @(Get-TpmRequiredPatchPlanBlocks -Candidates @($case.Candidate))
        $details = (@($blocks[0].Lines) -join "`n")
        $details | Should -Match 'the game program already has the fix'
        $details | Should -Not -Match 'exact original version'
    }

    It 'still says it will fix the program when the program is the exact original' {
        # Mutation: treat every program patch as already done -> the player is not told that the program is changed.
        $case = New-S30Case 'original'
        $case.Plan.Status | Should -BeExactly 'Ready'
        Write-TpmRequiredPatchPlan -Candidates @($case.Candidate)
        $text = Get-S30Text
        $text | Should -Match 'will fix a few spots inside the game program \(game\.exe\)'
        $text | Should -Match 'If ddraw\.dll is in the game folder, it gets \.tpm-off added to its name'
        $text | Should -Not -Match 'already has the fix'
        $blocks = @(Get-TpmRequiredPatchPlanBlocks -Candidates @($case.Candidate))
        $details = (@($blocks[0].Lines) -join "`n")
        $details | Should -Match 'exact original version, byte for byte'
        $details | Should -Not -Match 'already has the fix'
    }
}
