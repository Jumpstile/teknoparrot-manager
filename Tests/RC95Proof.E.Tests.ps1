#Requires -Module Pester
# Issue 510: profile readers that feed later all-games steps leave out the games the validated list excluded.
# The fixture is synthetic: three profile files, one of them left out as ignored. Nothing touches TeknoParrot, UserProfiles, the registry or the network.
# What this CANNOT prove: that every direct reader in TeknoParrot-Manager.ps1 was routed; that is traced by hand in RESULT-RC95PRE.md.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95E bootstrap could not parse the production script.' }
    $selectFn = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'Select-TpmEligibleProfileFiles' }, $true)
    if ($selectFn.Count -ne 1) { throw 'RC95E bootstrap could not find Select-TpmEligibleProfileFiles.' }
    $functionFile = Join-Path $TestDrive 'rc95e-functions.ps1'
    $selectFn[0].Extent.Text | Set-Content -LiteralPath $functionFile -Encoding utf8
    . $functionFile
}

Describe 'Eligible profile files for later all-games steps' {
    BeforeEach {
        $script:TpmValidatedGameList = $null
        $dir = Join-Path $TestDrive 'UserProfiles'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $script:profiles = @('ProofAlpha01', 'ProofBeta02', 'ProofGamma03' | ForEach-Object { Get-Item -LiteralPath (New-Item -ItemType File -Path (Join-Path $dir ($_ + '.xml')) -Force).FullName })
    }

    It 'returns every profile file when no validated list exists' {
        $result = @(Select-TpmEligibleProfileFiles -Files $script:profiles)
        $result.Count | Should -Be 3
    }

    It 'drops a game the validated list left out and keeps the rest' {
        $excluded = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
        $excluded['ProofBeta02'] = [pscustomobject]@{ Code = 'ProofBeta02'; Reason = 'ignored'; Drive = ''; Label = 'Proof Beta' }
        $script:TpmValidatedGameList = [pscustomobject]@{ Eligible = @('ProofAlpha01', 'ProofGamma03'); Excluded = $excluded }
        $result = @(Select-TpmEligibleProfileFiles -Files $script:profiles)
        @($result | ForEach-Object { $_.BaseName }) | Should -Be @('ProofAlpha01', 'ProofGamma03')
    }
}
