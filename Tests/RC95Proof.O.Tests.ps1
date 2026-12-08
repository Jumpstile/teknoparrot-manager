#Requires -Module Pester
# RC95O: the profile readers that list game files leave out the games the validated list excluded.
# Behavior checks on a synthetic folder in TestDrive: Get-TpmBezelGames and Invoke-CursorHideSetup.
# Parse checks (AST) for the other readers: Get-TpmReShadeRemovalScan, Invoke-TpmRegionSetup, Write-ControlsStatus, Invoke-TpmControlAuditScreen.
# Synthetic only: nothing runs the product script, touches UserProfiles, the registry or the network.
# What this CANNOT prove: that the four parse-checked readers skip an excluded game at run time; their screens were not run.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95O bootstrap could not parse the production script.' }

    function Get-RC95OFunction {
        param([string]$Name)
        $found = $script:ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq $Name }, $true)
        if ($found.Count -ne 1) { throw ('RC95O bootstrap could not find ' + $Name + '.') }
        return $found[0]
    }

    $functionFile = Join-Path $TestDrive 'rc95o-functions.ps1'
    $pieces = @('Select-TpmEligibleProfileFiles', 'Get-TpmIgnoredGames', 'Get-TpmIgnoredGamesPath', 'Get-TpmSessionSkippedGames', 'Get-TpmRegisteredProfileFilesWithDiscoveryProgress', 'Get-TpmBezelGames', 'Invoke-CursorHideSetup') | ForEach-Object { (Get-RC95OFunction -Name $_).Extent.Text }
    Set-Content -LiteralPath $functionFile -Value ($pieces -join "`r`n`r`n") -Encoding utf8
    . $functionFile

    # Stubs: progress output, the directory listing, and the helpers the two functions call. None of them touches the real machine.
    function Write-TpmCompactExtractionProgress { param($Phase, $Label, $Current, $Total, $StartedAt, [switch]$Complete, $Outcome) }
    function Get-TpmDirectoryEntriesWithDiscoveryProgress {
        param($DirectoryPath, $ProgressLabel, $Filter, $EnumerationErrorAction, [switch]$IncludeDirectories)
        return @(Get-ChildItem -LiteralPath $DirectoryPath -Filter $Filter -File -ErrorAction SilentlyContinue)
    }
    function Write-Log { param($Message) }
    function Read-Xml { param($Path) $doc = New-Object System.Xml.XmlDocument; $doc.Load([string]$Path); return $doc }
    function ConvertTo-XPathStringLiteral { param($Value) return ("'" + [string]$Value + "'") }
    function Get-XmlChildText { param($Node, $Name) return '' }
    function Get-TpmTeknoParrotGameName { param($TpRoot, $ProfileCode) return '' }
    function Test-TpmGameMutationPath { param($GamePath, [switch]$RequireLeaf, $ProtectedRoots) return [pscustomobject]@{ Valid = $true; CanonicalPath = [string]$GamePath; GameDirectory = 'C:\Synthetic\Game'; ReasonCode = '' } }
    function Get-ReShadeTargetInfo { param($Doc, $GamePath, $ExeDir) return [pscustomobject]@{ TargetDir = 'C:\Synthetic\Game'; DllName = 'dxgi.dll' } }
    function Get-NormalizedGameKey { param($Text) return [string]$Text }
    function Get-TpmBaseTitleKey { param($Text) return [string]$Text }
    function Get-TpmBezelNumberText { param($Title) return '' }
    function New-TpmProfileTransactionResult { param($WorkflowKey, $OperationKey, $Outcome, $ProductState, $Summary, $Items, $ReasonCode, $FinalChecks) return [pscustomobject]@{ Outcome = $Outcome; Items = @($Items) } }
}

Describe 'Bezel list leaves out ineligible games' {
    BeforeEach {
        $script:TpmValidatedGameList = $null
        $script:profilesDir = Join-Path (Join-Path $TestDrive ('bezel-' + [guid]::NewGuid().ToString('N'))) 'UserProfiles'
        New-Item -ItemType Directory -Path $script:profilesDir -Force | Out-Null
        foreach ($code in 'ProofAlpha01', 'ProofBeta02', 'ProofGamma03') {
            Set-Content -LiteralPath (Join-Path $script:profilesDir ($code + '.xml')) -Value '<GameProfile><GamePath>C:\Synthetic\Game\game.exe</GamePath></GameProfile>' -Encoding utf8
        }
        $excluded = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
        $excluded['ProofBeta02'] = [pscustomobject]@{ Code = 'ProofBeta02'; Reason = 'ignored'; Drive = ''; Label = 'Proof Beta' }
        $script:TpmValidatedGameList = [pscustomobject]@{ Eligible = @('ProofAlpha01', 'ProofGamma03'); Excluded = $excluded }
    }

    It 'skips the excluded game' {
        $result = Get-TpmBezelGames -UserProfilesDir $script:profilesDir
        @($result.Games | ForEach-Object ProfileId) | Should -Be @('ProofAlpha01', 'ProofGamma03')
    }

    It 'keeps every game when no validated list was built' {
        $script:TpmValidatedGameList = $null
        $result = Get-TpmBezelGames -UserProfilesDir $script:profilesDir
        @($result.Games | ForEach-Object ProfileId).Count | Should -Be 3
    }
}

Describe 'Cursor-hide check leaves out ineligible games' {
    BeforeEach {
        $script:TpmValidatedGameList = $null
        $script:profilesDir = Join-Path (Join-Path $TestDrive ('cursor-' + [guid]::NewGuid().ToString('N'))) 'UserProfiles'
        New-Item -ItemType Directory -Path $script:profilesDir -Force | Out-Null
        # Every file is a lightgun game with the cursor already hidden, so the result is NO_OP and lists the eligible games.
        $gun = '<GameProfile><GunGame>true</GunGame><ConfigValues><FieldInformation><FieldName>HideCursor</FieldName><FieldValue>1</FieldValue></FieldInformation></ConfigValues></GameProfile>'
        foreach ($code in 'ProofAlpha01', 'ProofBeta02', 'ProofGamma03') {
            Set-Content -LiteralPath (Join-Path $script:profilesDir ($code + '.xml')) -Value $gun -Encoding utf8
        }
        $excluded = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
        $excluded['ProofBeta02'] = [pscustomobject]@{ Code = 'ProofBeta02'; Reason = 'ignored'; Drive = ''; Label = 'Proof Beta' }
        $script:TpmValidatedGameList = [pscustomobject]@{ Eligible = @('ProofAlpha01', 'ProofGamma03'); Excluded = $excluded }
    }

    It 'reports only the eligible games' {
        $result = Invoke-CursorHideSetup -UserProfilesDir $script:profilesDir
        $result.Outcome | Should -Be 'NO_OP'
        @($result.Items) | Should -Be @('ProofAlpha01', 'ProofGamma03')
    }
}

Describe 'Every profile reader asks for the eligible list' {
    It 'passes -EligibleOnly at each profile listing call' {
        foreach ($owner in 'Get-TpmReShadeRemovalScan', 'Invoke-TpmRegionSetup', 'Invoke-CursorHideSetup', 'Write-ControlsStatus', 'Invoke-TpmControlAuditScreen', 'Get-TpmBezelGames') {
            $fn = Get-RC95OFunction -Name $owner
            $calls = @($fn.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] -and $args[0].GetCommandName() -eq 'Get-TpmRegisteredProfileFilesWithDiscoveryProgress' }, $true))
            $calls.Count | Should -BeGreaterThan 0 -Because ($owner + ' lists profile files')
            foreach ($call in $calls) {
                $names = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
                $names | Should -Contain 'EligibleOnly' -Because ($owner + ' must skip games the validated list excluded')
            }
        }
    }
}
