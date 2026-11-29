#Requires -Module Pester

# RC95 lane H behavioral proof: #470 (profiles come from the local GameProfiles folder, with no web request) and
# #386 (learned-controls and baseline screen text uses American spelling).
# What this CANNOT prove: that no other code path ever contacts the old address (source-text tests in Fix470 cover the text only),
# or how a rendered console window looks. Synthetic data only; nothing touches real user folders.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95 lane H tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:H386FunctionFile = Join-Path $TestDrive 'rc95-h-functions.ps1'
    [System.IO.File]::WriteAllText($script:H386FunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:H386FunctionFile
    function script:New-HStateFolder { $d = Join-Path $TestDrive ('h-' + [guid]::NewGuid().ToString('N').Substring(0, 8)); [void][System.IO.Directory]::CreateDirectory($d); return $d }
}

Describe 'Issue 470: profiles are read from the local GameProfiles folder with no web request' {
    It 'lists the profile files in a local folder and makes no web request' {
        $dir = Join-Path $TestDrive 'GameProfiles'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'Sample.xml'), '<GameProfile />')
        Mock Invoke-WebRequest { throw 'web request made' }
        Mock Invoke-RestMethod { throw 'web request made' }
        Mock Write-TpmCompactExtractionProgress { }
        $entries = @(Get-TpmDirectoryEntriesWithDiscoveryProgress -DirectoryPath $dir -ProgressLabel 'RC95 lane H test')
        $entries.Name | Should -Contain 'Sample.xml'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }
}

Describe 'Issue 386: learned-controls and baseline screen text uses American spelling' {
    It 'the learned-controls, LearnedArcade and Xbox screen lines have no British spellings' {
        $cabinet = Read-TpmCabinetState -StateRoot (New-HStateFolder)
        $lines = @(Get-TpmLearnedControlLines -Cabinet $cabinet) +
            @(Get-TpmBaselineSummaryLines -Baseline (New-TpmBaseline -Preset 'LearnedArcade') -Cabinet $cabinet) +
            @(Get-TpmBaselineSummaryLines -Baseline (New-TpmBaseline -Preset 'Xbox') -Cabinet $cabinet)
        $text = $lines -join "`n"
        $text | Should -Not -BeNullOrEmpty
        $text | Should -Not -Match '(?i)\b(colour|behaviour|normalis|recognis|labelled|licence|centre|initialis|organis)'
    }
}
