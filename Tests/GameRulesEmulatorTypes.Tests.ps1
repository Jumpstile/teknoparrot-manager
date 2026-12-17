#Requires -Module Pester

# Emulator types update (data only, signed). A signed file can add a game type or correct a plain row of the emulator table, so a new
# TeknoParrot game type needs no new TeknoParrot Manager version. Every bad file or bad network ends the same way: the table already
# in use stays, nothing is saved, nothing is printed, nothing throws. Everything is synthetic and lives under TestDrive: made-up types,
# a TEST KEY PAIR that is generated at test time and thrown away (never the owner's key), and a mocked network call. The product script
# is parsed and only the game-rules functions, the folder-name check and the table are loaded; no top-level product code runs.
# What this CANNOT prove: that GitHub serves the files the way the mock does, or how a real console paints the Health Check rows.

# Discovery-time copy (the -ForEach cases below are built before BeforeAll runs); BeforeAll defines the run-time copy.
function New-EtJson {
    param([int]$Version = 2, [string]$Rows = '[{"Type":"TeknoBrandNew","Folders":["BrandNew"],"NewEmulator":true},{"Type":"Dolphin","Folders":["MyDolphin"]}]', [string]$Format = 'TpmEmulatorTypesV1', [string]$Extra = '')
    return ('{{"Format":"{0}","Version":{1},"EmulatorTypes":{2}{3}}}' -f $Format, $Version, $Rows, $Extra)
}

BeforeAll {
    $script:EtProduction = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:EtProduction, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Emulator types tests could not parse the production script.' }
    $names = @('Get-TpmVerifiedGameRules', 'Test-TpmPlainFolderName', 'Get-TpmPrerequisiteTable', 'Get-TpmGameRulesSteps', 'Write-TpmText', 'Split-TextForMenuWidth', 'Get-TpmResetRestoreLineWidth', 'Get-ConsoleContentWidth')
    $functionText = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and ($n.Name -like '*TpmGameRule*' -or $n.Name -in $names) }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $file = Join-Path $TestDrive 'emulator-types-functions.ps1'
    [System.IO.File]::WriteAllText($file, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $file
    function Write-Log { param([string]$msg) }   # stand-in so the product logger can be mocked; the real one is not loaded
    $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
    if ($assignment.Count -ne 1) { throw 'Emulator types tests expected exactly one production assignment of $EmulatorBiosRequirements.' }
    $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))

    $script:TpmGameRulesMaxBytes = 1048576
    $script:TpmGameRulesMaxSignatureBytes = 4096
    $script:TpmGameRulesTimeoutSec = 15
    $script:TpmGameRulesBundledVersion = 1
    $script:TpmGameRulesTypesMaxBytes = 65536
    $script:TpmGameRulesTypesBundledVersion = 1
    $script:TpmGameRulesOverlay = $null
    $script:TpmGameRulesTypesOverlay = $null
    $script:EtBase = 'https://raw.githubusercontent.com/Jumpstile/teknoparrot-manager/game-data-live/'

    # TEST KEY PAIR ONLY: generated here, never saved, never the owner's key.
    $script:EtKey = New-Object System.Security.Cryptography.RSACryptoServiceProvider(2048)
    $script:EtPublicXml = $script:EtKey.ToXmlString($false)
    $script:EtOtherKey = New-Object System.Security.Cryptography.RSACryptoServiceProvider(2048)

    function New-EtJson {
        param([int]$Version = 2, [string]$Rows = '[{"Type":"TeknoBrandNew","Folders":["BrandNew"],"NewEmulator":true},{"Type":"Dolphin","Folders":["MyDolphin"]}]', [string]$Format = 'TpmEmulatorTypesV1', [string]$Extra = '')
        return ('{{"Format":"{0}","Version":{1},"EmulatorTypes":{2}{3}}}' -f $Format, $Version, $Rows, $Extra)
    }
    function ConvertTo-EtBytes { param([string]$Text) return ,[System.Text.Encoding]::ASCII.GetBytes($Text) }
    function New-EtSignature { param([byte[]]$Bytes, $Key = $script:EtKey) return ,[System.Text.Encoding]::ASCII.GetBytes([System.Convert]::ToBase64String($Key.SignData($Bytes, 'SHA256'))) }
    function Set-EtNetwork {
        param([byte[]]$Data, [byte[]]$Sig, [switch]$Fail, [int]$RulesStatus = 404)
        $script:EtData = $Data; $script:EtSig = $Sig; $script:EtFail = [bool]$Fail; $script:EtRulesStatus = $RulesStatus
    }
    function Get-EtTreeNames { param([string]$Root) if (-not (Test-Path -LiteralPath $Root)) { return '' }; return (@(Get-ChildItem -LiteralPath $Root -Recurse -Force | ForEach-Object { $_.FullName.Substring($Root.Length) } | Sort-Object) -join ',') }
    function Invoke-EtUpdate {
        param([string]$Root)
        Invoke-TpmGameRulesTypesUpdate -Root $Root -PublicKeyXml $script:EtPublicXml -BaseUrl $script:EtBase
    }
    function Invoke-EtStartup {
        param([string]$Root, [bool]$Enabled = $true)
        [void][System.IO.Directory]::CreateDirectory($Root)
        [System.IO.File]::WriteAllText((Join-Path $Root 'notice-shown.txt'), 'shown')
        return (Invoke-TpmGameRulesStartup -Enabled $Enabled -Root $Root -PublicKeyXml $script:EtPublicXml -BaseUrl $script:EtBase -BundledVersion 1)
    }
}

Describe 'Emulator types update' {
    BeforeEach {
        $script:EtRoot = Join-Path $TestDrive ('types-' + [guid]::NewGuid().ToString('N'))
        $script:TpmGameRulesTypesOverlay = $null
        $script:TpmGameRulesOverlay = $null
        $script:EtLog = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { [void]$script:EtLog.Add([string]$msg) }
        Mock Write-Host { }
        $script:EtCalls = New-Object System.Collections.Generic.List[string]
        Set-EtNetwork -Data $null -Sig $null
        Mock Invoke-TpmGameRulesHttpRequest {
            [void]$script:EtCalls.Add($Url)
            if ($script:EtFail) { throw 'No such host is known.' }
            $name = $Url.Substring($Url.LastIndexOf('/') + 1)
            if ($name -like 'TpmGameRules.json*') { return [pscustomobject]@{ Status = $script:EtRulesStatus; Location = ''; Bytes = [byte[]]@() } }
            $bytes = switch ($name) { 'TpmEmulatorTypes.json' { $script:EtData } 'TpmEmulatorTypes.json.sig' { $script:EtSig } default { $null } }
            if ($null -eq $bytes) { return [pscustomobject]@{ Status = 404; Location = ''; Bytes = [byte[]]@() } }
            return [pscustomobject]@{ Status = 200; Location = ''; Bytes = $bytes }
        }
    }

    It 'checks a plain folder name with <Ending>' -ForEach @(
        @{ Ending = 'no line break'; Suffix = ''; Plain = $true }
        @{ Ending = 'a trailing LF'; Suffix = "`n"; Plain = $false }
        @{ Ending = 'a trailing CR+LF'; Suffix = "`r`n"; Plain = $false }
    ) {
        (Test-TpmPlainFolderName ('Name' + $Suffix)) | Should -Be $Plain
    }

    It 'a signed types file adds a new type, gives a type a folder, and says nothing on screen' {
        $data = ConvertTo-EtBytes (New-EtJson -Version 2)
        Set-EtNetwork -Data $data -Sig (New-EtSignature $data)
        $before = (Get-TpmPrerequisiteTable)['Dolphin']['EmulatorFolders']
        $before | Should -Be 'CrediarDolphin'
        $null = Invoke-EtStartup -Root $script:EtRoot
        $table = Get-TpmPrerequisiteTable
        $table.ContainsKey('TeknoBrandNew') | Should -BeTrue
        @($table['TeknoBrandNew']['EmulatorFolders']) | Should -Be @('BrandNew')
        $table['TeknoBrandNew']['NewEmulator'] | Should -BeTrue
        @($table['Dolphin']['EmulatorFolders']) | Should -Be @('MyDolphin')
        Should -Invoke Write-Host -Times 0 -Exactly
        (Get-EtTreeNames $script:EtRoot) | Should -Be '\emulator-types.json,\emulator-types.sig,\notice-shown.txt'
    }

    It 'a signed row with an empty folder list says the type has no folder to check, and SameAs copies a built-in row' {
        $rows = '[{"Type":"TeknoBrandNew","Folders":[]},{"Type":"TeknoChiNext","SameAs":"cxbxr"},{"Type":"TeknoGhost","SameAs":"NoSuchType"}]'
        $data = ConvertTo-EtBytes (New-EtJson -Version 2 -Rows $rows)
        Set-EtNetwork -Data $data -Sig (New-EtSignature $data)
        Invoke-EtUpdate -Root $script:EtRoot
        $table = Get-TpmPrerequisiteTable
        $table['TeknoBrandNew'].Contains('EmulatorFolders') | Should -BeFalse
        [object]::ReferenceEquals($table['TeknoChiNext'], $script:EmulatorBiosRequirements['cxbxr']) | Should -BeTrue
        $table.ContainsKey('TeknoGhost') | Should -BeFalse
    }

    It 'keeps the built-in table and says nothing for <Problem>' -ForEach @(
        @{ Problem = 'a signature by another key'; Kind = 'otherkey'; Json = (New-EtJson) }
        @{ Problem = 'one byte changed after signing'; Kind = 'tamper'; Json = (New-EtJson) }
        @{ Problem = 'an unknown field'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew","Run":"calc.exe"}]') }
        @{ Problem = 'an unknown top-level field'; Kind = 'signed'; Json = (New-EtJson -Extra ',"Run":"calc.exe"') }
        @{ Problem = 'a Type with a trailing LF'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew\n"}]') }
        @{ Problem = 'a Type with a trailing CR+LF'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew\r\n"}]') }
        @{ Problem = 'a SameAs type with a trailing LF'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew","SameAs":"cxbxr\n"}]') }
        @{ Problem = 'a folder with ..'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew","Folders":["..\\Evil"]}]') }
        @{ Problem = 'a folder with a backslash'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew","Folders":["a\\b"]}]') }
        @{ Problem = 'a folder that is a device name'; Kind = 'signed'; Json = (New-EtJson -Rows '[{"Type":"TeknoBrandNew","Folders":["NUL"]}]') }
        @{ Problem = 'a Format other than V1'; Kind = 'signed'; Json = (New-EtJson -Format 'TpmEmulatorTypesV2') }
        @{ Problem = 'more than 500 rows'; Kind = 'many'; Json = '' }
        @{ Problem = 'a file over 65536 bytes'; Kind = 'big'; Json = '' }
        @{ Problem = 'a version that is not higher than the built-in one'; Kind = 'signed'; Json = (New-EtJson -Version 1) }
        @{ Problem = 'a network failure'; Kind = 'fail'; Json = (New-EtJson) }
        @{ Problem = 'a file that is not published (404)'; Kind = 'none'; Json = '' }
    ) {
        $text = $Json
        if ($Kind -eq 'many') { $text = New-EtJson -Rows ('[' + ((0..500 | ForEach-Object { '{"Type":"Tx' + $_ + '"}' }) -join ',') + ']') }
        if ($Kind -eq 'big') { $text = (New-EtJson) + (' ' * 70000) }
        $data = ConvertTo-EtBytes $text
        $sig = New-EtSignature $data $(if ($Kind -eq 'otherkey') { $script:EtOtherKey } else { $script:EtKey })
        if ($Kind -eq 'tamper') { $data = [byte[]]$data.Clone(); $data[$data.Length - 3] = [byte][char]'x' }
        if ($Kind -eq 'none') { Set-EtNetwork -Data $null -Sig $null } else { Set-EtNetwork -Data $data -Sig $sig -Fail:($Kind -eq 'fail') }

        Invoke-EtUpdate -Root $script:EtRoot

        $table = Get-TpmPrerequisiteTable
        $table.ContainsKey('TeknoBrandNew') | Should -BeFalse
        @($table['Dolphin']['EmulatorFolders']) | Should -Be @('CrediarDolphin')
        $script:TpmGameRulesTypesOverlay | Should -BeNullOrEmpty
        (Get-EtTreeNames $script:EtRoot) | Should -Be ''
        Should -Invoke Write-Host -Times 0 -Exactly
    }

    It 'never replaces a built-in row that names startup files' {
        $rows = '[{"Type":"cxbxr","Folders":["Evil"]},{"Type":"Pcsx2x6","Folders":["Evil"]}]'
        $data = ConvertTo-EtBytes (New-EtJson -Version 2 -Rows $rows)
        Set-EtNetwork -Data $data -Sig (New-EtSignature $data)
        Invoke-EtUpdate -Root $script:EtRoot
        $script:TpmGameRulesTypesOverlay.Count | Should -Be 2
        $table = Get-TpmPrerequisiteTable
        [object]::ReferenceEquals($table['cxbxr'], $script:EmulatorBiosRequirements['cxbxr']) | Should -BeTrue
        @($table['cxbxr']['EmulatorFolders']) | Should -Be @('cxbxr')
        ($table['cxbxr'].Contains('Files') -or $table['cxbxr'].Contains('RequiredFiles')) | Should -BeTrue
        [object]::ReferenceEquals($table['Pcsx2x6'], $script:EmulatorBiosRequirements['Pcsx2x6']) | Should -BeTrue
    }

    It 'ignores a signed row for TeknoChi: it keeps the TeknoChi folder, NewEmulator and the cxbxr startup files' {
        $rows = '[{"Type":"TeknoChi","Folders":["Evil"],"NewEmulator":false}]'
        $data = ConvertTo-EtBytes (New-EtJson -Version 2 -Rows $rows)
        Set-EtNetwork -Data $data -Sig (New-EtSignature $data)
        Invoke-EtUpdate -Root $script:EtRoot
        $script:TpmGameRulesTypesOverlay.Count | Should -Be 1
        $row = (Get-TpmPrerequisiteTable)['TeknoChi']
        @($row['EmulatorFolders']) | Should -Be @('TeknoChi')
        $row['NewEmulator'] | Should -BeTrue
        @($row['FilesFolders']) | Should -Be @('cxbxr')
        $row.Contains('Files') | Should -BeTrue
    }

    It 'keeps the last good saved copy when the new copy cannot be saved' {
        $v2 = ConvertTo-EtBytes (New-EtJson -Version 2)
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2)
        Invoke-EtUpdate -Root $script:EtRoot
        (Get-TpmPrerequisiteTable).ContainsKey('TeknoBrandNew') | Should -BeTrue
        $v3 = ConvertTo-EtBytes (New-EtJson -Version 3 -Rows '[{"Type":"TeknoOtherNew","Folders":["OtherNew"]}]')
        Set-EtNetwork -Data $v3 -Sig (New-EtSignature $v3)
        Mock Move-Item { throw 'The file is in use.' } -ParameterFilter { $LiteralPath -like '*emulator-types.sig.*.tmp' }
        Invoke-EtUpdate -Root $script:EtRoot
        (Get-EtTreeNames $script:EtRoot) | Should -Be '\emulator-types.json,\emulator-types.sig'
        [System.IO.File]::ReadAllBytes((Join-Path $script:EtRoot 'emulator-types.json')) | Should -Be $v2
        $table = Get-TpmPrerequisiteTable
        $table.ContainsKey('TeknoBrandNew') | Should -BeTrue
        $table.ContainsKey('TeknoOtherNew') | Should -BeFalse
    }

    It 'ignores a saved copy that was changed on disk' {
        $v2 = ConvertTo-EtBytes (New-EtJson -Version 2)
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2)
        Invoke-EtUpdate -Root $script:EtRoot
        [System.IO.File]::WriteAllText((Join-Path $script:EtRoot 'emulator-types.json'), (New-EtJson -Version 9 -Rows '[{"Type":"TeknoEvil","Folders":["Evil"]}]'), [System.Text.Encoding]::ASCII)
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2) -Fail
        Invoke-EtUpdate -Root $script:EtRoot
        $table = Get-TpmPrerequisiteTable
        $table.ContainsKey('TeknoEvil') | Should -BeFalse
        $table.ContainsKey('TeknoBrandNew') | Should -BeFalse
    }

    It 'uses the saved copy and makes no request when the network is down' {
        $v2 = ConvertTo-EtBytes (New-EtJson -Version 2)
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2)
        Invoke-EtUpdate -Root $script:EtRoot
        $script:TpmGameRulesTypesOverlay = $null
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2) -Fail
        Invoke-EtUpdate -Root $script:EtRoot
        (Get-TpmPrerequisiteTable).ContainsKey('TeknoBrandNew') | Should -BeTrue
        Should -Invoke Write-Host -Times 0 -Exactly
    }

    It 'makes no types request and uses no saved types when GameRulesUpdate is off' {
        $v2 = ConvertTo-EtBytes (New-EtJson -Version 2)
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2)
        Invoke-EtUpdate -Root $script:EtRoot
        (Get-TpmPrerequisiteTable).ContainsKey('TeknoBrandNew') | Should -BeTrue
        $script:EtCalls.Clear()
        $null = Invoke-EtStartup -Root $script:EtRoot -Enabled $false
        $script:EtCalls.Count | Should -Be 0
        $script:TpmGameRulesTypesOverlay | Should -BeNullOrEmpty
        (Get-TpmPrerequisiteTable).ContainsKey('TeknoBrandNew') | Should -BeFalse
    }

    It 'does not ask for the types file when the game rules download just failed, but still uses the saved types' {
        $v2 = ConvertTo-EtBytes (New-EtJson -Version 2)
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2)
        Invoke-EtUpdate -Root $script:EtRoot
        $script:TpmGameRulesTypesOverlay = $null
        $script:EtCalls.Clear()
        Set-EtNetwork -Data $v2 -Sig (New-EtSignature $v2) -RulesStatus 500
        $result = Invoke-EtStartup -Root $script:EtRoot
        $result.Outcome | Should -Be 'Failed'
        @($script:EtCalls | Where-Object { $_ -like '*TpmEmulatorTypes*' }).Count | Should -Be 0
        @($script:EtCalls | Where-Object { $_ -like '*TpmGameRules.json' }).Count | Should -Be 1
        (Get-TpmPrerequisiteTable).ContainsKey('TeknoBrandNew') | Should -BeTrue
    }
}
