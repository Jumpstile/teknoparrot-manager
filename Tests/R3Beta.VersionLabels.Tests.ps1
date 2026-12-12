#Requires -Module Pester

# R3-BETA: a beta build (label such as Beta1) is accepted, ordered and packaged like an RC build, and a stable build is checked correctly.
#   - Beta labels are accepted next to RC labels and the empty label of a stable release; anything else is refused.
#   - For one base version the order is Beta, then RC, then the stable release, and the main script and the updater module agree.
#   - The Tester Guide PDF is in the package for RC and Beta labels and never in a stable package.
#   - The package check accepts a stable build (v1.0, empty label), which used to be refused.
# Synthetic files only, under TestDrive. What this CANNOT prove: that GitHub offers a beta release to anyone (that is a release setting).

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    $source = [System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'TeknoParrot-Manager.ps1'))
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$null, [ref]$null)
    $wanted = @('Get-ManagerVersionIdentity', 'Get-ManagerVersionParts', 'Compare-ManagerVersionText')
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wanted -contains $args[0].Name }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-r3beta-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    Import-Module (Join-Path $script:repoRoot 'tools/TpmAutoUpdate.Core.psm1') -Force
    Import-Module (Join-Path $script:repoRoot 'scripts/TPMReleasePackage.Core.psm1') -Force
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
}

Describe 'Beta labels in the version functions (R3-BETA)' {
    It 'accepts Beta and RC labels and the empty label of a stable release, and refuses any other label' {
        Get-ManagerVersionIdentity -ScriptVersion '1.1' -ReleaseCandidateLabel 'Beta2' | Should -Be '1.1-BETA2'
        Get-ManagerVersionIdentity -ScriptVersion '1.0' -ReleaseCandidateLabel 'RC9.7' | Should -Be '1.0-RC9.7'
        Get-ManagerVersionIdentity -ScriptVersion '1.0' -ReleaseCandidateLabel '' | Should -Be '1.0'
        { Get-ManagerVersionIdentity -ScriptVersion '1.1' -ReleaseCandidateLabel 'Alpha1' } | Should -Throw
        { Get-ManagerVersionIdentity -ScriptVersion '1.1' -ReleaseCandidateLabel 'Beta' } | Should -Throw
    }

    It 'orders Beta before RC before the stable release, the same way in the main script and in the updater' {
        $line = @('1.0', 'v1.1-BETA1', 'v1.1-BETA1.1', 'v1.1-BETA2', 'v1.1-RC1', 'v1.1-RC1.1', 'v1.1')
        for ($i = 0; $i -lt $line.Count; $i++) {
            for ($j = 0; $j -lt $line.Count; $j++) {
                $expected = [Math]::Sign($i - $j)
                $because = '{0} versus {1}' -f $line[$i], $line[$j]
                Compare-ManagerVersionText -VersionTextA $line[$i] -VersionTextB $line[$j] | Should -Be $expected -Because $because
                Compare-TpmVersions -VersionTextA $line[$i] -VersionTextB $line[$j] | Should -Be $expected -Because $because
            }
        }
        Compare-ManagerVersionText -VersionTextA 'v1.1-beta1' -VersionTextB '1.1-BETA1' | Should -Be 0
        Compare-TpmVersions -VersionTextA 'v1.1-beta1' -VersionTextB '1.1-BETA1' | Should -Be 0
    }
}

Describe 'Beta labels in the release package (R3-BETA)' {
    AfterAll {
        # The package check loads TPMCertification.Contracts from the synthetic package source inside TestDrive. Unload every module
        # loaded from TestDrive, so a later test file in the same process (TPMCertification.Contracts.Tests) sees only the real copy.
        $testDriveRoot = [System.IO.Path]::GetFullPath($TestDrive).TrimEnd('\') + '\'
        $testDriveModules = @(Get-Module -All | Where-Object {
            $_.Path -and [System.IO.Path]::GetFullPath($_.Path).StartsWith($testDriveRoot, [System.StringComparison]::OrdinalIgnoreCase)
        })
        if ($testDriveModules.Count -gt 0) { $testDriveModules | Remove-Module -Force -ErrorAction Stop }
    }

    It 'puts the Tester Guide PDF in the package for Beta and RC labels and not for a stable build' {
        foreach ($case in @(@{ Label = 'Beta1'; Count = 1 }, @{ Label = 'RC9.7'; Count = 1 }, @{ Label = ''; Count = 0 })) {
            $folder = Join-Path $TestDrive ('label-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $folder 'TeknoParrot-Manager.ps1'), ('$ReleaseCandidateLabel = "{0}"' -f $case.Label))
            @(Get-TPMReleasePackageFileMapV1 -SourceRoot $folder | Where-Object ZipPath -ceq 'TeknoParrot-Manager-Tester-Guide.pdf').Count | Should -Be $case.Count -Because ('label "{0}"' -f $case.Label)
        }
    }

    It 'builds and accepts a stable package (v1.0, empty label) that carries no Tester Guide' {
        # Reuse the synthetic package source builder of the package tests (flat black screenshots, copies of the real files).
        $helperAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'TPMReleasePackage.Tests.ps1'), [ref]$null, [ref]$null)
        $helpers = @($helperAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and @('New-PackageSourceFixture', 'New-SyntheticTestOnlyPackageScreenshot', 'New-TinyTestPdf', 'Invoke-FixtureGit', 'Save-PackageFixtureCommit', 'Invoke-PackageBuilder') -contains $args[0].Name }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
        $helperFile = Join-Path $TestDrive 'tpm-r3beta-package-helpers.ps1'
        [System.IO.File]::WriteAllText($helperFile, $helpers, (New-Object System.Text.UTF8Encoding $false))
        . $helperFile
        $script:packageTestDriveRoot = [IO.Path]::GetFullPath($TestDrive)
        $script:syntheticPackagePngBytes = @{}
        $stableSource = Join-Path $TestDrive 'stable source'
        New-Item -ItemType Directory -Path $stableSource -Force | Out-Null
        New-PackageSourceFixture -Destination $stableSource -RepositoryRoot $script:repoRoot
        $mainScript = Join-Path $stableSource 'TeknoParrot-Manager.ps1'
        $text = [IO.File]::ReadAllText($mainScript)
        $text = [regex]::Replace($text, '(?m)^(\$ReleaseCandidateLabel\s*=\s*)"[^"]*"', '$1""')
        $text = [regex]::Replace($text, '(?m)^# TeknoParrot Manager  \|  v1\.0 \S+', '# TeknoParrot Manager  |  v1.0')
        [IO.File]::WriteAllText($mainScript, $text, (New-Object System.Text.UTF8Encoding $false))
        $zip = Join-Path $TestDrive 'stable package.zip'
        Invoke-PackageBuilder -OutputPath $zip -SourceRoot $stableSource -ExpectedDisplayVersion 'v1.0' | Out-Null
        (Test-TPMReleasePackageArchiveV1 -ZipPath $zip -SourceRoot $stableSource -ExpectedDisplayVersion 'v1.0').Valid | Should -BeTrue
        $archive = [System.IO.Compression.ZipFile]::OpenRead($zip)
        try { @($archive.Entries | Where-Object FullName -ceq 'TeknoParrot-Manager-Tester-Guide.pdf').Count | Should -Be 0 } finally { $archive.Dispose() }
    }
}
