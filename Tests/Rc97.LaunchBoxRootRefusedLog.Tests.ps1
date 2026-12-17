#Requires -Module Pester

# Rc97 LB2: when TPM refuses the LaunchBox folder, the log says which check refused it (no folder, missing folder, or a link/unreadable
# drive). The screen text stays the same and nothing is written in LaunchBox in these cases.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# What this CANNOT prove: the exact words of a real drive failure.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'LB2 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:Lb2FunctionFile = Join-Path $TestDrive 'tpm-lb2-functions.ps1'
    [System.IO.File]::WriteAllText($script:Lb2FunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:Lb2FunctionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
}

Describe 'Rc97 LB2: a refused LaunchBox folder is explained in the log' {
    BeforeEach {
        $script:Lb2Log = [System.Collections.Generic.List[string]]::new()
        Mock Write-Log { $script:Lb2Log.Add([string]$msg) }
    }

    It '<Name>: fails with the same screen text, logs the reason and writes nothing' -TestCases @(
        @{ Name = 'blank folder'; Kind = 'blank'; Expect = 'no folder was given' }
        @{ Name = 'missing folder'; Kind = 'missing'; Expect = 'the folder does not exist' }
        @{ Name = 'folder behind a link'; Kind = 'link'; Expect = 'is a link (reparse point)' }
    ) {
        # Mutation: remove the added log lines -> no line says why the folder was refused.
        $dir = Join-Path $TestDrive ('lb2-' + [guid]::NewGuid().ToString('N'))
        $given = switch ($Kind) {
            'blank' { '' }
            'missing' { Join-Path $dir 'NoSuchLaunchBox' }
            'link' { [void][System.IO.Directory]::CreateDirectory($dir); $dir }
        }
        if ($Kind -eq 'link') { Mock Test-TpmNoReparsePath { $false } }
        $before = if (Test-Path -LiteralPath $dir) { @(Get-ChildItem -LiteralPath $dir -Recurse -Force).Count } else { 0 }
        $r = Invoke-LaunchBoxDirectWrite -userProfilesDir (Join-Path $dir 'UserProfiles') -tpRoot (Join-Path $dir 'TP') -lbRoot $given -platformNames @('TeknoParrot') -BackupRoot (Join-Path $dir 'Backups')
        $r.Outcome | Should -BeExactly 'FAILED'
        $r.Summary | Should -BeExactly 'LaunchBox setup was refused before library writes.'
        @($r.Errors) | Should -Contain 'Choose a safe existing LaunchBox root.'
        ($script:Lb2Log -join "`n") | Should -Match ([regex]::Escape($Expect))
        $after = if (Test-Path -LiteralPath $dir) { @(Get-ChildItem -LiteralPath $dir -Recurse -Force).Count } else { 0 }
        $after | Should -Be $before
    }
}
