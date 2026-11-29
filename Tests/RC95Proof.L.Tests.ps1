#Requires -Module Pester
# RC95L: thumbnail profile discovery leaves out the games the validated list excluded.
# Two checks: (1) every thumbnail discovery call in TeknoParrot-Manager.ps1 passes -EligibleOnly (parsed script);
# (2) the real picture-check chain (Get-TpmGamesWithoutPicture -> Get-TpmRegisteredProfileFilesWithDiscoveryProgress -> Select-TpmEligibleProfileFiles)
# skips an excluded profile on a synthetic folder in TestDrive.
# Synthetic only: nothing runs the product script, touches UserProfiles, the registry or the network.
# What this CANNOT prove: that the thumbnail download itself finishes; the directory-listing progress wrapper is replaced by a plain Get-ChildItem stub.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95L bootstrap could not parse the production script.' }

    function Get-RC95LFunction {
        param([string]$Name)
        $found = $script:ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq $Name }, $true)
        if ($found.Count -ne 1) { throw ('RC95L bootstrap could not find ' + $Name + '.') }
        return $found[0]
    }

    function Get-RC95LDiscoveryCalls {
        param([string]$FunctionName)
        $fn = Get-RC95LFunction -Name $FunctionName
        return @($fn.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] -and $args[0].GetCommandName() -eq 'Get-TpmRegisteredProfileFilesWithDiscoveryProgress' }, $true))
    }

    $script:thumbnailCallOwners = @('Invoke-ThumbnailDownload', 'Get-TpmGamesWithoutPicture')
    $script:discoveryFn = Get-RC95LFunction -Name 'Get-TpmRegisteredProfileFilesWithDiscoveryProgress'

    $functionFile = Join-Path $TestDrive 'rc95l-functions.ps1'
    $pieces = @('Select-TpmEligibleProfileFiles', 'Get-TpmRegisteredProfileFilesWithDiscoveryProgress', 'Get-TpmGamesWithoutPicture') | ForEach-Object { (Get-RC95LFunction -Name $_).Extent.Text }
    Set-Content -LiteralPath $functionFile -Value ($pieces -join "`r`n`r`n") -Encoding utf8
    . $functionFile

    # Stubs for the progress output and the directory listing. The listing stub returns the same files a plain Get-ChildItem would.
    function Write-TpmCompactExtractionProgress { param($Phase, $Label, $Current, $Total, $StartedAt) }
    function Get-TpmDirectoryEntriesWithDiscoveryProgress {
        param($DirectoryPath, $ProgressLabel, $Filter, $EnumerationErrorAction, [switch]$IncludeDirectories)
        return @(Get-ChildItem -LiteralPath $DirectoryPath -Filter $Filter -File -ErrorAction SilentlyContinue)
    }
}

Describe 'Thumbnail profile discovery leaves out ineligible games' {
    BeforeEach {
        $script:TpmValidatedGameList = $null
        $script:root = Join-Path $TestDrive ('case-' + [guid]::NewGuid().ToString('N'))
        $script:profilesDir = Join-Path $script:root 'UserProfiles'
        $script:iconsDir = Join-Path $script:root 'Icons'
        New-Item -ItemType Directory -Path $script:profilesDir, $script:iconsDir -Force | Out-Null
        foreach ($code in 'ProofAlpha01', 'ProofBeta02', 'ProofGamma03') {
            Set-Content -LiteralPath (Join-Path $script:profilesDir ($code + '.xml')) -Value '<GameProfile />' -Encoding utf8
        }
        $excluded = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
        $excluded['ProofBeta02'] = [pscustomobject]@{ Code = 'ProofBeta02'; Reason = 'ignored'; Drive = ''; Label = 'Proof Beta' }
        $script:TpmValidatedGameList = [pscustomobject]@{ Eligible = @('ProofAlpha01', 'ProofGamma03'); Excluded = $excluded }
    }

    It 'passes -EligibleOnly at every thumbnail discovery call' {
        foreach ($owner in $script:thumbnailCallOwners) {
            $calls = @(Get-RC95LDiscoveryCalls -FunctionName $owner)
            $calls.Count | Should -BeGreaterThan 0 -Because ($owner + ' calls the profile discovery helper')
            foreach ($call in $calls) {
                $names = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
                $names | Should -Contain 'EligibleOnly' -Because ($owner + ' must skip games the validated list excluded')
            }
        }
    }

    It 'the picture check skips an excluded game and lists the eligible ones with no picture' {
        $missing = @(Get-TpmGamesWithoutPicture -UserProfilesDir $script:profilesDir -TpRoot $script:root)
        @($missing | ForEach-Object { $_.BaseName }) | Should -Be @('ProofAlpha01', 'ProofGamma03')
    }
}
