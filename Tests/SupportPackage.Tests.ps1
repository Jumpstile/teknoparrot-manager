#Requires -Module Pester

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Support package test bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'tpm-support-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'test.log'
    $script:logWarnShown = $false
    if (-not (Get-Command Get-MpThreatDetection -ErrorAction SilentlyContinue)) { function global:Get-MpThreatDetection { } }
    # The real validation report and Windows Security lookup take about 10 seconds per package; they have their own tests.
    Mock Get-MpThreatDetection { @() }
    Mock Get-TpmValidationReport { [pscustomobject]@{ Result = 'Pass' } }

    function New-SupportFixture {
        $root = Join-Path $TestDrive ('support-' + [guid]::NewGuid().ToString('N'))
        $scriptRoot = Join-Path $root 'Scripts'
        $tpRoot = Join-Path $root 'TeknoParrot'
        $gamesRoot = Join-Path $root 'Games'
        $profiles = Join-Path $tpRoot 'UserProfiles'
        $output = Join-Path $scriptRoot 'SupportPackages'
        New-Item -ItemType Directory -Path $scriptRoot,$tpRoot,$gamesRoot,$profiles,$output -Force | Out-Null
        return [pscustomobject]@{ Root=$root; Script=$scriptRoot; Tp=$tpRoot; Games=$gamesRoot; Profiles=$profiles; Output=$output }
    }

    function Write-SupportText {
        param([string]$Path,[string]$Text)
        $parent = [System.IO.Path]::GetDirectoryName($Path)
        if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path,$Text,(New-Object System.Text.UTF8Encoding($false)))
    }

    function Add-SupportGame {
        param($Fixture,[string]$Code='TMNT')
        $gameRoot = Join-Path $Fixture.Games $Code
        New-Item -ItemType Directory -Path $gameRoot -Force | Out-Null
        $exe = Join-Path $gameRoot ($Code + '.exe')
        [System.IO.File]::WriteAllBytes($exe,[byte[]](1,2,3,4))
        Write-SupportText -Path (Join-Path $Fixture.Profiles ($Code + '.xml')) -Text ('<GameProfile><GamePath>' + $exe + '</GamePath></GameProfile>')
        return $gameRoot
    }

    function Get-SupportZipEntries {
        param([string]$Path)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try { return @($zip.Entries | ForEach-Object { $_.FullName -replace '\\','/' }) } finally { $zip.Dispose() }
    }

    function Get-SupportZipText {
        param([string]$Path,[string]$EntryName)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try {
            $canonicalEntryName = $EntryName -replace '\\','/'
            $entry = @($zip.Entries | Where-Object { (($_.FullName -replace '\\','/') -eq $canonicalEntryName) }) | Select-Object -First 1
            if (-not $entry) { return $null }
            $reader = New-Object System.IO.StreamReader($entry.Open())
            try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
    }

    # Frozen reference for 'Support text check gives the same answers, faster' below: the support text check exactly as it was in commit de54264
    # (TeknoParrot-Manager.ps1 lines 3521-3559), with only the function name changed. It is the yardstick, never product code. Do not edit or reformat it.
function Test-ReferenceSupportTextContent {
    param([Parameter(Mandatory)][AllowEmptyCollection()][byte[]]$Bytes)
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0x4d -and $Bytes[1] -eq 0x5a) { return [pscustomobject]@{ Safe = $false; Reason = 'PE/DOS executable signature (MZ)'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 4 -and (($Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4b -and $Bytes[2] -eq 0x03 -and $Bytes[3] -eq 0x04) -or ($Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4b -and $Bytes[2] -eq 0x05 -and $Bytes[3] -eq 0x06) -or ($Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4b -and $Bytes[2] -eq 0x07 -and $Bytes[3] -eq 0x08))) { return [pscustomobject]@{ Safe = $false; Reason = 'ZIP archive signature (PK)'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 6 -and $Bytes[0] -eq 0x37 -and $Bytes[1] -eq 0x7a -and $Bytes[2] -eq 0xbc -and $Bytes[3] -eq 0xaf -and $Bytes[4] -eq 0x27 -and $Bytes[5] -eq 0x1c) { return [pscustomobject]@{ Safe = $false; Reason = '7z archive signature'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 6 -and $Bytes[0] -eq 0x52 -and $Bytes[1] -eq 0x61 -and $Bytes[2] -eq 0x72 -and $Bytes[3] -eq 0x21 -and $Bytes[4] -eq 0x1a -and $Bytes[5] -eq 0x07) { return [pscustomobject]@{ Safe = $false; Reason = 'RAR archive signature'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0x1f -and $Bytes[1] -eq 0x8b) { return [pscustomobject]@{ Safe = $false; Reason = 'gzip archive signature'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 4 -and $Bytes[0] -eq 0x4d -and $Bytes[1] -eq 0x53 -and $Bytes[2] -eq 0x43 -and $Bytes[3] -eq 0x46) { return [pscustomobject]@{ Safe = $false; Reason = 'CAB archive signature'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 4 -and $Bytes[0] -eq 0x7f -and $Bytes[1] -eq 0x45 -and $Bytes[2] -eq 0x4c -and $Bytes[3] -eq 0x46) { return [pscustomobject]@{ Safe = $false; Reason = 'ELF executable signature'; Encoding = $null; Text = $null } }
    if ($Bytes.Length -ge 4 -and $Bytes[0] -eq 0xd0 -and $Bytes[1] -eq 0xcf -and $Bytes[2] -eq 0x11 -and $Bytes[3] -eq 0xe0) { return [pscustomobject]@{ Safe = $false; Reason = 'OLE compound binary signature'; Encoding = $null; Text = $null } }
    $encoding = $null
    $offset = 0
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xef -and $Bytes[1] -eq 0xbb -and $Bytes[2] -eq 0xbf) {
        $encoding = New-Object System.Text.UTF8Encoding($true, $true)
        $offset = 3
        $encodingName = 'UTF-8 BOM'
    } elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xff -and $Bytes[1] -eq 0xfe) {
        $encoding = New-Object System.Text.UnicodeEncoding($false, $true, $true)
        $offset = 2
        $encodingName = 'UTF-16 LE BOM'
    } elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xfe -and $Bytes[1] -eq 0xff) {
        $encoding = New-Object System.Text.UnicodeEncoding($true, $true, $true)
        $offset = 2
        $encodingName = 'UTF-16 BE BOM'
    } else {
        $encoding = New-Object System.Text.UTF8Encoding($false, $true)
        $encodingName = 'UTF-8'
        $nulCount = @($Bytes | Where-Object { $_ -eq 0 }).Count
        if ($nulCount -gt 0) { return [pscustomobject]@{ Safe = $false; Reason = 'Material NUL-byte content without a text BOM'; Encoding = $null; Text = $null } }
    }
    try {
        $text = $encoding.GetString($Bytes, $offset, $Bytes.Length - $offset)
        $controlCount = @([char[]]$text | Where-Object { [int]$_ -lt 32 -and [int]$_ -notin @(9,10,13,27) }).Count
        if ($controlCount -gt 0) { return [pscustomobject]@{ Safe = $false; Reason = 'Material binary/control-byte content'; Encoding = $null; Text = $null } }
        return [pscustomobject]@{ Safe = $true; Reason = 'text'; Encoding = $encodingName; Text = $text }
    } catch {
        return [pscustomobject]@{ Safe = $false; Reason = 'Invalid or materially non-text encoding'; Encoding = $null; Text = $null }
    }
}
}

Describe 'New-TpmSupportPackage' {
    It 'collects TPM diagnostics into one support ZIP' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') 'TPM failure: password=topsecret'
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager-ActionItems.txt') 'Controls: Not verified'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        $entries | Should -Contain 'MANIFEST.txt'
        $entries | Should -Contain 'metadata/userprofiles-health.json'
        (Get-SupportZipText $r.PackagePath 'README.txt') | Should -Match 'TeknoParrot version TPM found: not found'
        @($entries | Where-Object { ($_ -replace '\\','/') -like 'diagnostics/tpm-*' }).Count | Should -BeGreaterThan 0
    }

    It 'lists XML problems without including profile content' {
        $f = New-SupportFixture
        [IO.File]::WriteAllText((Join-Path $f.Profiles 'Good.xml'), '<GameProfile/>', [Text.UTF8Encoding]::new($true))
        Write-SupportText (Join-Path $f.Profiles 'Corrupt.xml') "<GameProfile><PrivateProfileTag></GameProfile>`r`n"
        Write-SupportText (Join-Path $f.Profiles 'Empty.xml') ''
        [IO.File]::WriteAllText((Join-Path $f.Profiles 'WrongRoot.xml'), '<OtherRoot/>', [Text.Encoding]::Unicode)
        Write-SupportText (Join-Path $f.Profiles 'unfinished.tmp') 'not collected'
        $large = [IO.File]::Create((Join-Path $f.Profiles 'Large.xml'))
        try { $large.SetLength(16MB + 1) } finally { $large.Dispose() }

        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles
        $r.Succeeded | Should -BeTrue
        $json = Get-SupportZipText $r.PackagePath 'metadata/userprofiles-health.json'
        $json | Should -Not -Match 'PrivateProfileTag|not collected|[A-Z]:\\\\'
        $health = $json | ConvertFrom-Json
        $health.Summary.Total | Should -Be 5
        $health.Summary.Healthy | Should -Be 1
        $health.Summary.Problems | Should -Be 4
        $health.Summary.Utf8Bom | Should -Be 1
        $health.Summary.TemporaryFiles | Should -Be 1
        $health.HealthyCodes | Should -Contain 'Good'
        $corrupt = $health.Problems | Where-Object Code -eq 'Corrupt'
        $corrupt.ParsesAsXml | Should -BeFalse
        $corrupt.ParseLine | Should -Be 1
        $corrupt.ParsePosition | Should -BeGreaterThan 0
        $corrupt.ParseMessage | Should -Not -BeNullOrEmpty
        $corrupt.EndsWithGameProfile | Should -BeTrue
        ($health.Problems | Where-Object Code -eq 'Empty').Empty | Should -BeTrue
        $wrongRoot = $health.Problems | Where-Object Code -eq 'WrongRoot'
        $wrongRoot.ParsesAsXml | Should -BeTrue
        $wrongRoot.RootElement | Should -Be 'OtherRoot'
        $wrongRoot.FirstFourBytesHex | Should -Be 'FFFE3C00'
        $wrongRoot.ZeroBytes | Should -Be 12
        ($health.Problems | Where-Object Code -eq 'Large').Problem | Should -Match 'larger than 16 MB'
    }

    It 'has no limit on how many games it checks' {
        # Who it protects: a tester with a large library whose broken game sorts late in the alphabet.
        $f = New-SupportFixture
        foreach ($index in 1..3) { [void](Add-SupportGame $f ('P{0:D3}' -f $index)) }
        foreach ($index in 4..204) {
            Write-SupportText (Join-Path $f.Profiles ('P{0:D3}.xml' -f $index)) '<GameProfile/>'
        }
        Write-SupportText (Join-Path $f.Profiles 'P205.xml') '<GameProfile>'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $r.ProfileInventory.DispositionCounts.SNAPSHOT_INCLUDED | Should -Be 3
        @($r.ProfileInventory.Profiles).Count | Should -Be 205
        $r.ProfileInventory.Contains('OmittedByCollectionLimit') | Should -BeFalse
        @($r.ProfileInventory.Profiles | Where-Object { $_.Reason -like 'COLLECTION_LIMIT*' }).Count | Should -Be 0
        $health = (Get-SupportZipText $r.PackagePath 'metadata/userprofiles-health.json') | ConvertFrom-Json
        $health.Summary.Total | Should -Be 205
        $health.HealthyCodes | Should -HaveCount 204
        $health.HealthyCodes | Should -Contain 'P204'
        $health.Problems.Code | Should -Be 'P205'
        $health.Problems.ParsesAsXml | Should -BeFalse
        $health.Problems.EndsWithGameProfile | Should -BeFalse
    }
    It 'packages FFB provenance evidence with the support diagnostics' {
        $f = New-SupportFixture
        $evidencePath = Join-Path $f.Script 'Reports\TPM-FFB-Plugin-Evidence.json'
        Write-SupportText $evidencePath '{"SourceRevision":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","SourceFiles":[{"FileName":"MAME64.dll","Sha256":"BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"}],"SelectedGames":["FixtureGame"]}'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entry = @((Get-SupportZipEntries $r.PackagePath) | Where-Object { $_ -like '*TPM-FFB-Plugin-Evidence*' })
        $entry | Should -HaveCount 1
        $text = Get-SupportZipText $r.PackagePath $entry[0]
        $text | Should -Match 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
        $text | Should -Match 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'
        $text | Should -Match 'FixtureGame'
    }
    It 'records Action Required freshness in the packaged manifest' {
        $f = New-SupportFixture
        $actionPath = Join-Path $f.Script 'TeknoParrot-Manager-ActionItems.txt'
        $logPath = Join-Path $f.Script 'TeknoParrot-Manager.log'
        Write-SupportText $actionPath 'Action item from an earlier run'
        Write-SupportText $logPath 'Current TPM run'
        # "Older than this run" means older than the time this process started, so the old report is dated before that (not a fixed 10 minutes ago, which a long test run overtakes).
        $now = [DateTime]::UtcNow
        [System.IO.File]::SetLastWriteTimeUtc($actionPath, (Get-Process -Id $PID).StartTime.ToUniversalTime().AddMinutes(-10))
        [System.IO.File]::SetLastWriteTimeUtc($logPath, $now)
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match 'Action Required evidence status: stale'
        $manifest | Should -Match 'Action Required report is older than the latest TeknoParrot Manager run'
        $manifest | Should -Match 'Action Required remediation: rerun the affected workflow'
        $manifest | Should -Match 'let TeknoParrot Manager finish its report'
    }

    It 'collects allowlisted TeknoParrot diagnostics including ParrotPatcher_Log.txt' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Tp 'ParrotPatcher_Log.txt') 'launcher error'
        Mock Get-TpmInstalledTeknoParrotVersion { '1.0.0.2346' }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -TeknoParrotRoot $f.Tp -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        @((Get-SupportZipEntries $r.PackagePath) | Where-Object { ($_ -replace '\\','/') -like 'diagnostics/tekno-*' }).Count | Should -BeGreaterThan 0
        $readme = Get-SupportZipText $r.PackagePath 'README.txt'
        $readme | Should -Match 'TeknoParrot version TPM found: 1\.0\.0\.2346'
        $readme | Should -Match 'TPM version label: v1\.0 RC8'
        $readme | Should -Match 'userprofiles-health\.json lists the XML check results'
    }

    It 'names TeknoParrot Manager in full in the support package prose and keeps the key lines' {
        # Mutation: put "TPM" back into any README sentence, the README title or the windows-events/outside-games headers -> this fails.
        $f = New-SupportFixture
        Mock Get-TpmInstalledTeknoParrotVersion { '1.0.0.2346' }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -TeknoParrotRoot $f.Tp -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $readmeLines = @((Get-SupportZipText $r.PackagePath 'README.txt') -split "`r?`n")
        $readmeLines[0] | Should -BeExactly 'TeknoParrot Manager Support Package'
        $readmeLines[1] | Should -BeExactly 'TeknoParrot version TPM found: 1.0.0.2346'
        $readmeLines[2] | Should -Match '^TPM version label: '
        @($readmeLines | Select-Object -Skip 3 | Where-Object { $_ -cmatch '\bTPM\b' }) | Should -BeNullOrEmpty
        ((Get-TpmSupportWindowsEventText -Events @()).Text -split "`r?`n")[0] | Should -BeExactly 'Windows Application events from the last 7 days that name TeknoParrot, TeknoParrot Manager or one of your registered games.'
        @((Get-TpmSupportOutsideGamesText -Games @()) -split "`r?`n" | Where-Object { $_ -cmatch '\bTPM\b' }) | Should -BeNullOrEmpty
    }

    It 'collects game-local BepInEx LogOutput.log' {
        $f = New-SupportFixture
        $game = Add-SupportGame $f
        Write-SupportText (Join-Path $game 'BepInEx\LogOutput.log') 'BepInEx startup failed'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        @($entries | Where-Object { ($_ -replace '\\','/') -eq 'diagnostics/game-TMNT-BepInEx_LogOutput.log' }).Count | Should -Be 1
    }

    It 'generates metadata-only plugin inventories' {
        $f = New-SupportFixture
        $game = Add-SupportGame $f
        New-Item -ItemType Directory -Path (Join-Path $game 'BepInEx\plugins'),(Join-Path $game 'TMNT_Data\Plugins\x86_64') -Force | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $game 'BepInEx\plugins\TMNTTPPlugin.dll'),[byte[]](1,2,3))
        [System.IO.File]::WriteAllBytes((Join-Path $game 'TMNT_Data\Plugins\x86_64\OrenVid.dll'),[byte[]](4,5,6))
        $script:supportProgressCalls = New-Object System.Collections.Generic.List[object]
        Mock Write-TpmCompactExtractionProgress {
            [void]$script:supportProgressCalls.Add([pscustomobject]@{ Label=$Label; Current=$Current; Total=$Total; Complete=[bool]$Complete })
        }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        $inventoryEntry = @($entries | Where-Object { ($_ -replace '\\','/') -like 'metadata/inventory-TMNT.tsv' })
        $inventory = Get-SupportZipText $r.PackagePath $inventoryEntry[0]
        $inventory | Should -Match 'TMNTTPPlugin.dll'
        $inventory | Should -Match 'OrenVid.dll'
        $inventoryRows = @($inventory -split "`r?`n" | Where-Object { $_ -match '\.dll\t' })
        @($inventoryRows | Where-Object { $_ -like 'BepInEx/plugins/TMNTTPPlugin.dll*' }).Count | Should -Be 1
        @($inventoryRows | Where-Object { $_ -like 'TMNT_Data/Plugins/x86_64/OrenVid.dll*' }).Count | Should -Be 1
        $entries | Where-Object { $_ -match '\.(dll|exe)$' } | Should -BeNullOrEmpty
        @($script:supportProgressCalls | Where-Object { $_.Label -eq 'Support profile scan' -and $_.Total -eq 1 -and -not $_.Complete }).Count | Should -Be 1
        @($script:supportProgressCalls | Where-Object { $_.Label -eq 'Support profile scan' -and $_.Complete }).Count | Should -Be 1
        $pluginProgress = @($script:supportProgressCalls | Where-Object { $_.Label -eq 'Support plugin inventory' -and $_.Current -gt 0 -and -not $_.Complete })
        (@($pluginProgress | ForEach-Object Current) -join ',') | Should -Be '1,2,3'
        @($pluginProgress | Where-Object Total -ne 0).Count | Should -Be 0
        @($script:supportProgressCalls | Where-Object { $_.Label -eq 'Support plugin inventory' -and $_.Complete }).Count | Should -Be 1
        @($script:supportProgressCalls | Where-Object { $_.Label -eq 'Support package ZIP' -and $_.Complete }).Count | Should -Be 1
    }

    It 'does not collect forbidden binaries or arbitrary game content' {
        $f = New-SupportFixture
        $game = Add-SupportGame $f
        [System.IO.File]::WriteAllBytes((Join-Path $game 'game.dll'),[byte[]](1,2,3))
        [System.IO.File]::WriteAllBytes((Join-Path $game 'game.exe'),[byte[]](4,5,6))
        Write-SupportText (Join-Path $game 'ROM.zip') 'not a real archive'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        @((Get-SupportZipEntries $r.PackagePath) | Where-Object { $_ -match '\.(dll|exe|zip)$' }).Count | Should -Be 0
    }

    It 'excludes credential and recovery-state files' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script '.pgpass') 'localhost:5432:*:postgres:secret'
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.config.json') '{"password":"secret"}'
        Write-SupportText (Join-Path $f.Script '.tpm-postgres-recovery-12345678901234567890123456789012.json') 'secret'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        $entries | Where-Object { $_ -match 'pgpass|config|recovery' } | Should -BeNullOrEmpty
    }

    It 'redacts common credentials and user-profile paths from text' {
        $f = New-SupportFixture
        $secret = 'password=topsecret token=abc123 postgres://user:pw@host/db C:\Users\PrivateUser\private'
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') $secret
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'diagnostics/tpm-*' })
        $entries | Should -HaveCount 1
        $entries[0] | Should -Be 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt'
        $text = Get-SupportZipText $r.PackagePath $entries[0]
        $text | Should -Match 'password=<redacted>'
        $text | Should -Match '<user-profile>'
        $text | Should -Not -Match 'topsecret|abc123|user:pw|PrivateUser'
        $r.RedactionCount | Should -BeGreaterThan 0
    }

    It 'succeeds when optional diagnostics are absent and records them as not present' {
        $f = New-SupportFixture
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $r.Partial | Should -BeFalse
        @($r.Records | Where-Object Status -eq 'NotPresent').Count | Should -BeGreaterThan 0
    }

    It 'creates a partial package when one registered profile is malformed' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Profiles 'Broken.xml') '<not xml'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $r.Partial | Should -BeTrue
        @($r.Records | Where-Object Status -eq 'CollectionFailed').Count | Should -BeGreaterThan 0
    }

    It 'reports ZIP creation failure without claiming success' {
        $f = New-SupportFixture
        $badOutput = Join-Path $f.Root 'not-a-folder'
        Write-SupportText $badOutput 'file'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $badOutput
        $r.Succeeded | Should -BeFalse
        $r.PackagePath | Should -BeNullOrEmpty
        $r.Errors.Count | Should -BeGreaterThan 0
    }

    It 'cleans workflow status on both success and failure' {
        $f = New-SupportFixture
        $success = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $success.StatusContext.Closed | Should -BeTrue
        $script:ActiveTpmWorkflowStatus | Should -BeNullOrEmpty
        $badOutput = Join-Path $f.Root 'bad-output'
        Write-SupportText $badOutput 'file'
        $failure = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $badOutput
        $failure.StatusContext.Closed | Should -BeTrue
        $script:ActiveTpmWorkflowStatus | Should -BeNullOrEmpty
    }

    It 'keeps status rows usable at narrow and wide widths' {
        $ctx = New-TpmWorkflowStatusContext -WorkflowKey 'SupportPackage' -Title 'Create support package' -Steps @('tpm','tekno','game','redact','zip') -ConsoleFacts ([pscustomobject]@{NoRender=$true})
        Start-TpmWorkflowStatus $ctx
        Start-TpmWorkflowStep $ctx -StepId 'tpm' -Activity 'Collecting TPM diagnostics'
        $narrow = Format-TpmWorkflowStatusRows -Snapshot (Get-TpmWorkflowStatusSnapshot $ctx) -Width 24
        $wide = Format-TpmWorkflowStatusRows -Snapshot (Get-TpmWorkflowStatusSnapshot $ctx) -Width 120
        $narrow.Count | Should -BeGreaterThan 0
        $wide.Count | Should -BeGreaterThan 0
        Stop-TpmWorkflowStatus $ctx
        Close-TpmWorkflowStatus $ctx
    }

    It 'uses safe deterministic package names and avoids collisions' {
        $f = New-SupportFixture
        $one = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $two = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $one.Succeeded | Should -BeTrue
        $two.Succeeded | Should -BeTrue
        [System.IO.Path]::GetFileName($one.PackagePath) | Should -Match '^TeknoParrotManager-Support-\d{8}-\d{6}(-\d{3})?\.zip$'
        # The time in the name is the PC's own clock, the one the user sees (a UTC name is hours off on any PC outside UTC).
        $nameStamp = [regex]::Match([System.IO.Path]::GetFileName($one.PackagePath), '\d{8}-\d{6}').Value
        $named = [datetime]::ParseExact($nameStamp, 'yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
        [Math]::Abs(($named - (Get-Date)).TotalMinutes) | Should -BeLessThan 5
        $one.PackagePath | Should -Not -Be $two.PackagePath
    }

    It 'rejects an unapproved game path without collecting outside files' {
        $f = New-SupportFixture
        $outside = Join-Path $f.Root 'Outside'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Write-SupportText (Join-Path $outside 'BepInEx\LogOutput.log') 'outside secret'
        Write-SupportText (Join-Path $f.Profiles 'Outside.xml') ('<GameProfile><GamePath>' + (Join-Path $outside 'game.exe') + '</GamePath></GameProfile>')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $r.Records | Where-Object { $_.Source -eq 'Game:Outside' } | Select-Object -ExpandProperty Status | Should -Contain 'IntentionallyExcluded'
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Not -Match 'outside secret'
    }

    It 'keeps the newest part of a main log that is over the size limit' {
        $f = New-SupportFixture
        $filler = ('x' * 98) + "`r`n"
        $text = 'OLDEST-MARKER' + "`r`n" + ($filler * 110000) + 'NEWEST-MARKER' + "`r`n"
        $text.Length | Should -BeGreaterThan 10485760
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') $text
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $r.Records | Where-Object Source -eq 'TPM:TeknoParrot-Manager.log' | Select-Object -ExpandProperty Status | Should -Be 'Collected'
        $entry = @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'diagnostics/tpm-*' })
        $entry | Should -HaveCount 1
        $logText = Get-SupportZipText $r.PackagePath $entry[0]
        $logText | Should -Match 'NEWEST-MARKER'
        $logText | Should -Not -Match 'OLDEST-MARKER'
        $logText | Should -Match 'Older lines were left out'
    }

    It 'keeps the newest part of a TeknoParrot log and of a game log that are over the size limit, and still hides passwords' {
        # Mutation: leave KeepNewest off for these logs -> the failure log is left out of the ZIP completely.
        $f = New-SupportFixture
        $gameRoot = Add-SupportGame -Fixture $f -Code 'TMNT'
        $filler = ('x' * 98) + "`r`n"
        $text = 'OLDEST-MARKER' + "`r`n" + ($filler * 110000) + 'password=topsecret NEWEST-MARKER' + "`r`n"
        $text.Length | Should -BeGreaterThan 10485760
        Write-SupportText (Join-Path $f.Tp 'TeknoParrotUI.log') $text
        Write-SupportText (Join-Path $gameRoot 'BepInEx\LogOutput.log') $text
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $r.Partial | Should -BeFalse
        $entries = @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'diagnostics/tekno-*TeknoParrotUI.log.txt' -or $_ -like 'diagnostics/game-*LogOutput.log' })
        $entries | Should -HaveCount 2 -Because (($r.Records | ForEach-Object { '{0}={1}' -f $_.Source, $_.Status }) -join '; ')
        foreach ($entry in $entries) {
            $logText = Get-SupportZipText $r.PackagePath $entry
            $logText | Should -Match 'NEWEST-MARKER'
            $logText | Should -Not -Match 'OLDEST-MARKER'
            $logText | Should -Not -Match 'topsecret'
            $logText | Should -Match 'Older lines were left out'
        }
    }

    It 'marks the package partial and names the file when a present diagnostic file still cannot be included' {
        # Mutation: treat an oversize file that is not kept as an intended exclusion -> the package says nothing is missing.
        $f = New-SupportFixture
        $filler = ('x' * 98) + "`r`n"
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-TeknoParrotUI-Troubleshooting.txt') ($filler * 110000)
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $r.Partial | Should -BeTrue
        ($r.PartialReasons -join ' ') | Should -Match 'TeknoParrotUI:Troubleshooting intake was found but left out because it is over the size limit'
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'PARTIAL EVIDENCE: TeknoParrotUI:Troubleshooting intake was found'
    }

    It 'uses the structured no-render fallback for redirected, unattended, and certification facts' {
        foreach ($property in @('InputRedirected','OutputRedirected','Unattended','Certification')) {
            $facts = [pscustomobject]@{ NoRender = $false; Unattended = $false; InputRedirected = $false; OutputRedirected = $false; Certification = $false; CanCursor = $true; Width = 120; Height = 30; BufferWidth = 120; BufferHeight = 30 }
            $facts.$property = $true
            (Get-TpmWorkflowConsoleCapability -Facts $facts).Mode | Should -Be 'None'
        }
    }

    It 'keeps the support manifest free of absolute development paths' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') 'path=C:\Users\PrivateUser\private W:\ROMS\secret'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Not -Match 'C:\\Users\\PrivateUser|W:\\ROMS'
    }

    It 'opens both the logs folder and the reports folder, so the saved action list can be found' {
        # Mutation: open only the logs folder -> the report TPM just said it saved is never shown.
        $logs = Join-Path $TestDrive 'open-logs'; $reports = Join-Path $TestDrive 'open-reports'
        [void](New-Item -ItemType Directory -Path $logs, $reports -Force)
        $script:m2Opened = New-Object System.Collections.Generic.List[string]
        Mock Start-Process { [void]$script:m2Opened.Add([string]$ArgumentList) }
        $r = Open-TpmLogsAndReports -LogsPath $logs -ReportsPath $reports
        $r.Succeeded | Should -BeTrue
        @($script:m2Opened) | Should -Be @(('"' + $logs + '"'), ('"' + $reports + '"'))
    }
    It 'gives Explorer the folder path in quotes so a folder name with a space opens the right folder (audit 24)' {
        # Mutation: pass the bare path -> Windows PowerShell 5.1 splits "My Reports" into two arguments and Explorer opens another folder.
        $folder = Join-Path $TestDrive 'folder with spaces'
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $script:m2OpenArgs = $null
        Mock Start-Process { $script:m2OpenArgs = $ArgumentList }
        $r = Open-TpmOwnedFolder -Path $folder
        $r.Succeeded | Should -BeTrue
        ($script:m2OpenArgs -join ' ') | Should -BeExactly ('"' + $folder + '"')
    }
    It 'labels a report older than this run and older than the log Stale (audit 25)' {
        # Mutation: hard-code Current for every report -> a weeks-old health report is shown as current evidence.
        $f = New-SupportFixture
        $reportPath = Join-Path $f.Script 'TeknoParrot-Manager-HealthCheck.txt'
        $logPath = Join-Path $f.Script 'TeknoParrot-Manager.log'
        Write-SupportText $reportPath 'Health check from long ago'
        Write-SupportText $logPath 'Current TPM run'
        [System.IO.File]::SetLastWriteTimeUtc($reportPath, [DateTime]::UtcNow.AddDays(-10))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'Evidence class counts: Current=\d+; Stale=1;'
    }
    It 'keeps a report written in this run Current even when the log is written after it (audit 25)' {
        # Mutation: call a report Stale just because the log is newer -> a report made seconds ago in this run is labeled old.
        $f = New-SupportFixture
        $reportPath = Join-Path $f.Script 'TeknoParrot-Manager-HealthCheck.txt'
        $logPath = Join-Path $f.Script 'TeknoParrot-Manager.log'
        Write-SupportText $reportPath 'Health check made in this run'
        Write-SupportText $logPath 'Log lines written after the report'
        [System.IO.File]::SetLastWriteTimeUtc($logPath, [DateTime]::UtcNow.AddMinutes(1))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'Evidence class counts: Current=\d+; Stale=0;'
    }
    It 'does not print the stale Action Required warning for a report written in this run (FIXM2B)' {
        # Mutation: bring back the log-only rule for the manifest line -> the package says stale and tells the user to rerun a workflow that just ran.
        $f = New-SupportFixture
        $reportPath = Join-Path $f.Script 'TeknoParrot-Manager-ActionItems.txt'
        $logPath = Join-Path $f.Script 'TeknoParrot-Manager.log'
        Write-SupportText $reportPath 'Action items made in this run'
        Write-SupportText $logPath 'Log lines written after the report'
        [System.IO.File]::SetLastWriteTimeUtc($logPath, [DateTime]::UtcNow.AddMinutes(1))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match 'Action Required evidence status: current'
        $manifest | Should -Not -Match 'WARNING: Action Required report is older'
    }
    It 'rejects executable and archive signatures but accepts valid UTF-8 and BOM text' {
        foreach ($bytes in @(
            ,([byte[]](0x4d,0x5a,1,2))
            ,([byte[]](0x50,0x4b,0x03,0x04,1,2))
            ,([byte[]](0x37,0x7a,0xbc,0xaf,0x27,0x1c,1))
            ,([byte[]](0x52,0x61,0x72,0x21,0x1a,0x07,1))
            ,([byte[]](0x1f,0x8b,1,2))
            ,([byte[]](0,1,2,0,3))
        )) {
            (Test-TpmSupportTextContent -Bytes $bytes).Safe | Should -BeFalse
        }
        # An empty log file is valid (not a failure to read it).
        (Test-TpmSupportTextContent -Bytes (New-Object byte[] 0)).Safe | Should -BeTrue
        $utf8 = New-Object System.Text.UTF8Encoding($true)
        (Test-TpmSupportTextContent -Bytes ([byte[]]($utf8.GetPreamble() + $utf8.GetBytes('valid text')))).Safe | Should -BeTrue
        $utf16 = New-Object System.Text.UnicodeEncoding($false,$true,$true)
        $decoded = Test-TpmSupportTextContent -Bytes ([byte[]]($utf16.GetPreamble() + $utf16.GetBytes('unicode text')))
        $decoded.Safe | Should -BeTrue
        $decoded.Text | Should -Be 'unicode text'
    }

    It 'records unsafe content instead of staging allowlisted binary masquerades' {
        $f = New-SupportFixture
        [IO.File]::WriteAllBytes((Join-Path $f.Script 'TeknoParrot-Manager.log'),[byte[]](0x4d,0x5a,1,2))
        [IO.File]::WriteAllBytes((Join-Path $f.Tp 'ParrotPatcher_Log.txt'),[byte[]](0x50,0x4b,0x03,0x04,1,2))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -TeknoParrotRoot $f.Tp -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        @($r.Records | Where-Object Status -eq 'RejectedUnsafeContent').Count | Should -BeGreaterThan 1
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'RejectedUnsafeContent'
        # windows-events.txt is written by TPM itself from Windows events; it is not a copy of any allowlisted file.
        @((Get-SupportZipEntries $r.PackagePath) | Where-Object { $_ -like 'diagnostics/*.txt' -and $_ -ne 'diagnostics/windows-events.txt' }).Count | Should -Be 0
    }

    It 'redacts every dynamic manifest field before insertion' {
        $records = New-Object System.Collections.Generic.List[object]
        [void]$records.Add([pscustomobject]@{Source='Authorization: Bearer abc';Status='CollectionFailed';Destination='C:\Users\PrivateUser\secret';Detail='api_key=one';EvidenceClass='Current'})
        $errors = New-Object System.Collections.Generic.List[string]
        [void]$errors.Add('postgresql://user:pw@host/db token=two')
        $manifest = Get-TpmSupportManifestText -Records $records -Errors $errors -GameCodes ([string[]]@()) -AffectedGameSummary 'password=leaked-secret UNC=\\server\share'
        $manifest | Should -Not -Match '\babc\b|\bone\b|pw@host|\btwo\b|leaked-secret|PrivateUser|server\\share'
        $manifest | Should -Match 'Affected game scope:'
        $manifest | Should -Match 'Collection or packaging failures:'
    }

    It 'rejects a source when the reparse safety check changes before open' {
        $f = New-SupportFixture
        $source = Join-Path $f.Script 'TeknoParrot-Manager.log'
        Write-SupportText $source 'safe text'
        $stage = Join-Path $f.Root 'stage'
        New-Item -ItemType Directory -Path $stage -Force | Out-Null
        $records = New-Object System.Collections.Generic.List[object]
        $script:safetyChecks = 0
        Mock Test-TpmNoReparsePath { $script:safetyChecks++; return ($script:safetyChecks -eq 1) }
        Copy-TpmSupportTextFile -Records $records -SourcePath $source -AllowedRoot $f.Script -SourceLabel 'TPM:race' -StageDirectory $stage -DestinationName 'race.txt'
        $records[0].Status | Should -Be 'RejectedUnsafeContent'
        Test-Path -LiteralPath (Join-Path $stage 'race.txt') | Should -BeFalse
    }

    It 'fails closed for a reparse-backed destination when the platform can create a junction' {
        $f = New-SupportFixture
        $outside = Join-Path $f.Root 'outside'
        Remove-Item -LiteralPath $f.Output -Recurse -Force
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        try { New-Item -ItemType Junction -Path $f.Output -Target $outside -ErrorAction Stop | Out-Null } catch { Set-ItResult -Skipped -Because 'Windows junction creation was unavailable'; return }
        try {
            $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
            $r.Succeeded | Should -BeFalse
            $r.PackagePath | Should -BeNullOrEmpty
        } finally {
            Remove-Item -LiteralPath $f.Output -Force -ErrorAction SilentlyContinue
        }
    }

    It 'reports staging cleanup failure without clean success and without calling the evidence partial' {
        $f = New-SupportFixture
        Mock Remove-TpmSupportStageDirectory { return $false }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeFalse
        $r.Partial | Should -BeFalse
        $r.PackagePath | Should -Not -BeNullOrEmpty
        if ($r.PackagePath) { Remove-Item -LiteralPath $r.PackagePath -Force -ErrorAction SilentlyContinue }
    }

    It 'shows the temporary-folder result, not the partial one, when only the temporary ZIP could not be removed' {
        # Mutation: set Partial when the temporary ZIP cannot be deleted -> a complete package is shown as "partial - some information could not be collected".
        $f = New-SupportFixture
        $script:SupportRealHandle = Get-Command Open-TpmSupportOwnedHandle -CommandType Function
        Mock Open-TpmSupportOwnedHandle { & $script:SupportRealHandle @PesterBoundParameters }
        Mock Open-TpmSupportOwnedHandle { throw 'simulated: the temporary ZIP is locked' } -ParameterFilter { $Path -like '*tpm-support-*.zip' }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        try {
            $r.PackagePath | Should -Not -BeNullOrEmpty
            $r.Partial | Should -BeFalse
            $r.Succeeded | Should -BeFalse
            @($r.LeftoverTempPaths) | Should -BeLike '*tpm-support-*.zip'
            Mock Write-TpmOutcome { $script:supportOutcomeTitle = $Title; $script:supportOutcomeNext = $Next }
            Write-TpmSupportPackageResult -Result $r -Unattended
            $script:supportOutcomeTitle | Should -Be 'The support ZIP is ready, but a temporary folder could not be removed.'
            $script:supportOutcomeTitle | Should -Not -Match 'partial'
        } finally {
            if ($r.PackagePath) { Remove-Item -LiteralPath $r.PackagePath -Force -ErrorAction SilentlyContinue }
            foreach ($left in @($r.LeftoverTempPaths)) { Remove-Item -LiteralPath $left -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'publishes workflow completion only after the support ZIP is promoted' {
        $f = New-SupportFixture
        $events = New-Object System.Collections.Generic.List[object]
        $sink = {
            param($event)
            $packageExists = (Get-ChildItem -LiteralPath $f.Output -Filter '*.zip' -File -ErrorAction SilentlyContinue | Measure-Object).Count -gt 0
            [void]$events.Add([pscustomobject]@{ EventKind=[string]$event.EventKind; PackageExists=$packageExists })
        }.GetNewClosure()
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -EventSink $sink
        $r.Succeeded | Should -BeTrue
        @($events | Where-Object { $_.EventKind -eq 'WorkflowStarted' }).Count | Should -Be 1
        @($events | Where-Object { $_.EventKind -eq 'StepStarted' }).Count | Should -Be 5
        $finished = @($events | Where-Object { $_.EventKind -eq 'WorkflowCompleted' })
        $finished | Should -HaveCount 1
        $finished[0].PackageExists | Should -BeTrue
        $events[$events.Count - 1].EventKind | Should -Be 'WorkflowClosed'
        $r.SupportWorkflowResult.Lifecycle | Should -Be 'Finished'
        $r.StatusContext.Closed | Should -BeTrue
    }
    It 'links collected evidence and workflow results to one session RunId' {
        $f = New-SupportFixture
        $runId = '11111111111111111111111111111111'
        $script:TpmSessionRunId = $runId
        $script:LatestTpmWorkflowResult = [pscustomobject]@{
            WorkflowId = '22222222222222222222222222222222'
            RunId = $runId
            WorkflowKey = 'AutoSync'
            Lifecycle = 'Finished'
            State = 'Finished'
            Sequence = 9
        }
        (New-TpmActionRequiredReportText -RunId $runId) | Should -Match ("Run ID: " + $runId)
        $controlsPath = Join-Path $f.Script 'controls-generated.txt'
        Write-ControlsStatus -userProfilesDir $f.Profiles -outputPath $controlsPath -RunId $runId | Should -Be 0
        [System.IO.File]::ReadAllText($controlsPath) | Should -Match ("Run ID    : " + $runId)
        Write-Log 'session linkage check'
        [System.IO.File]::ReadAllText($script:logPath) | Should -Match ("RunId=" + $runId)
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') "[2026-09-04 12:00:00] [RunId=$runId] workflow complete"
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager-ActionItems.txt') "Action Required`r`nRun ID: $runId"
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager-controls.txt') "Controls Status`r`nRun ID    : $runId"
        $events = New-Object System.Collections.Generic.List[object]
        $sink = { param($event) [void]$events.Add($event) }.GetNewClosure()
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -EventSink $sink
        $r.Succeeded | Should -BeTrue
        $r.RunId | Should -Be $runId
        @($events | Where-Object { $_.RunId -ne $runId }).Count | Should -Be 0
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match ("Run ID: " + $runId)
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match $runId
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-02-TeknoParrot-Manager-controls.txt') | Should -Match $runId
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-03-TeknoParrot-Manager-ActionItems.txt') | Should -Match $runId
        $workflowEvidence = Get-SupportZipText $r.PackagePath 'metadata/workflow-result.json' | ConvertFrom-Json
        $workflowEvidence.RunId | Should -Be $runId
        $workflowEvidence.LatestWorkflow.RunId | Should -Be $runId
        $workflowEvidence.SupportWorkflowAtArchiveSnapshot.RunId | Should -Be $runId
        $workflowEvidence.SupportWorkflowAtArchiveSnapshot.Lifecycle | Should -Be 'Running'
        $workflowEvidence.SupportWorkflowAtArchiveSnapshot.State | Should -Be 'Working'
        $r.SupportWorkflowResult.Lifecycle | Should -Be 'Finished'
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'Support workflow snapshot at archive creation: SupportPackage / Working'
    }
    It 'writes only relative safe ZIP entry names' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') 'diagnostic'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        foreach ($entry in @(Get-SupportZipEntries $r.PackagePath)) {
            $entry | Should -Not -Match '(^|[\\/])\.\.([\\/]|$)'
            $entry | Should -Not -Match '^[A-Za-z]:[\\/]'
            $entry | Should -Not -Match '^[/\\]'
        }
    }

    It 'does not read profiles from a reparse-backed profiles root' {
        $f = New-SupportFixture
        Add-SupportGame $f | Out-Null
        Mock Test-TpmNoReparsePath { param([string]$Path) return ($Path -ne $f.Profiles) }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        ($r.Records | Where-Object Source -eq 'Registered game diagnostics').Status | Should -Be 'IntentionallyExcluded'
    }
    It 'rejects a real source-parent junction substituted before object validation consumes it' {
        $f = New-SupportFixture
        $logs = Join-Path $f.Tp 'Logs'
        $outside = Join-Path $f.Root 'outside-source'
        $source = Join-Path $logs 'TeknoParrot.log'
        $stage = Join-Path $f.Root 'stage-source'
        New-Item -ItemType Directory -Path $logs,$outside,$stage -Force | Out-Null
        Write-SupportText $source 'approved source'
        Write-SupportText (Join-Path $outside 'TeknoParrot.log') 'outside source secret'
        $realSafety = ${function:Test-TpmNoReparsePath}
        $script:safetyCalls = 0
        Mock Test-TpmNoReparsePath {
            $script:safetyCalls++
            $safe = & $realSafety -Path $Path
            if ($script:safetyCalls -eq 2) {
                Remove-Item -LiteralPath $logs -Recurse -Force
                New-Item -ItemType Junction -Path $logs -Target $outside -ErrorAction Stop | Out-Null
            }
            return $safe
        }
        $records = New-Object System.Collections.Generic.List[object]
        Copy-TpmSupportTextFile -Records $records -SourcePath $source -AllowedRoot $logs -SourceLabel 'race-source' -StageDirectory $stage -DestinationName 'race.txt'
        $records[0].Status | Should -Be 'RejectedUnsafeContent'
        Test-Path -LiteralPath (Join-Path $stage 'race.txt') | Should -BeFalse
        (Test-Path -LiteralPath (Join-Path $outside 'TeknoParrot.log')) | Should -BeTrue
    }

    It 'rejects a real profile-parent junction substituted before XML parsing' {
        $f = New-SupportFixture
        $outside = Join-Path $f.Root 'outside-profile'
        $profile = Join-Path $f.Profiles 'TMNT.xml'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Write-SupportText $profile '<GameProfile><GamePath>approved.exe</GamePath></GameProfile>'
        Write-SupportText (Join-Path $outside 'TMNT.xml') '<GameProfile><GamePath>outside.exe</GamePath></GameProfile>'
        $realSafety = ${function:Test-TpmNoReparsePath}
        $script:profileSafetyCalls = 0
        Mock Test-TpmNoReparsePath {
            $script:profileSafetyCalls++
            $safe = & $realSafety -Path $Path
            if ($script:profileSafetyCalls -eq 2) {
                Remove-Item -LiteralPath $f.Profiles -Recurse -Force
                New-Item -ItemType Junction -Path $f.Profiles -Target $outside -ErrorAction Stop | Out-Null
            }
            return $safe
        }
        $caught = $null
        try { Open-TpmSupportSafeFileStream -SourcePath $profile -AllowedRoot $f.Profiles -MaximumBytes 16777216 | Out-Null } catch { $caught = $_ }
        $caught | Should -Not -BeNullOrEmpty
        $caught.Exception.Message | Should -Match 'identity|escaped|root'
    }

    It 'does not hash a plugin reached through a substituted real junction' {
        $f = New-SupportFixture
        $game = Add-SupportGame $f
        $pluginRoot = Join-Path $game 'BepInEx\plugins'
        $outside = Join-Path $f.Root 'outside-plugin'
        $outsideDll = Join-Path $outside 'Evil.dll'
        $stage = Join-Path $f.Root 'stage-plugin'
        New-Item -ItemType Directory -Path $pluginRoot,$outside,$stage -Force | Out-Null
        [IO.File]::WriteAllBytes($outsideDll,[byte[]](1,2,3,4,5))
        $expectedHash = (-join ((New-Object Security.Cryptography.SHA256Managed).ComputeHash([IO.File]::ReadAllBytes($outsideDll)) | ForEach-Object { $_.ToString('x2') }))
        $realSafety = ${function:Test-TpmNoReparsePath}
        $script:pluginSafetyCalls = 0
        Mock Test-TpmNoReparsePath {
            $script:pluginSafetyCalls++
            $safe = & $realSafety -Path $Path
            if ($script:pluginSafetyCalls -eq 3) {
                Remove-Item -LiteralPath $pluginRoot -Recurse -Force
                New-Item -ItemType Junction -Path $pluginRoot -Target $outside -ErrorAction Stop | Out-Null
            }
            return $safe
        }
        $records = New-Object System.Collections.Generic.List[object]
        Get-TpmSupportPluginInventory -GameRoot $game -GameCode 'TMNT' -Records $records -StageDirectory $stage
        Test-Path -LiteralPath (Join-Path $stage 'metadata\inventory-TMNT.tsv') | Should -BeFalse
        $script:pluginSafetyCalls | Should -BeGreaterOrEqual 3
    }

    It 'keeps both plugin inventories when two game codes have the same safe name' {
        # Mutation: write every inventory to metadata\inventory-<safe name>.tsv without checking for an existing file -> the second game replaces the first game's evidence.
        $f = New-SupportFixture
        $stage = Join-Path $f.Root 'stage-twin'
        New-Item -ItemType Directory -Path (Join-Path $stage 'metadata') -Force | Out-Null
        $records = New-Object System.Collections.Generic.List[object]
        foreach ($code in @('Akai Katana', 'Akai_Katana')) {
            $game = Join-Path $f.Root ('twin-' + $code.Length + '-' + $code.Replace(' ', '-'))
            New-Item -ItemType Directory -Path (Join-Path $game 'BepInEx\plugins') -Force | Out-Null
            [IO.File]::WriteAllBytes((Join-Path $game 'BepInEx\plugins\Only.dll'), [byte[]](1, 2, 3))
            Get-TpmSupportPluginInventory -GameRoot $game -GameCode $code -Records $records -StageDirectory $stage
        }
        @(Get-ChildItem -LiteralPath (Join-Path $stage 'metadata') -Filter 'inventory-*.tsv').Count | Should -Be 2
        @($records | Where-Object { $_.Status -eq 'Collected' } | ForEach-Object Destination | Select-Object -Unique).Count | Should -Be 2
    }

    It 'rejects destination substitution between authorization and promotion' {
        $f = New-SupportFixture
        $outside = Join-Path $f.Root 'outside-destination'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $realSafety = ${function:Test-TpmNoReparsePath}
        $script:outputSafetyCalls = 0
        Mock Test-TpmNoReparsePath {
            $safe = & $realSafety -Path $Path
            if ([IO.Path]::GetFullPath($Path) -eq [IO.Path]::GetFullPath($f.Output)) {
                $script:outputSafetyCalls++
                if ($script:outputSafetyCalls -eq 2) {
                    Remove-Item -LiteralPath $f.Output -Recurse -Force
                    New-Item -ItemType Junction -Path $f.Output -Target $outside -ErrorAction Stop | Out-Null
                }
            }
            return $safe
        }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeFalse
        $r.Partial | Should -BeFalse
        @((Get-ChildItem -LiteralPath $outside -Filter '*.zip' -File -ErrorAction SilentlyContinue)).Count | Should -Be 0
    }

    It 'reports per-entry discovery and removal while cleaning a nested owned support stage' {
        $f = New-SupportFixture
        $stage = Join-Path $f.Root 'owned-stage-progress'
        New-Item -ItemType Directory -Path (Join-Path $stage 'diagnostics\nested'),(Join-Path $stage 'metadata') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $stage 'diagnostics\one.log'), 'one')
        [IO.File]::WriteAllText((Join-Path $stage 'diagnostics\nested\two.log'), 'two')
        [IO.File]::WriteAllText((Join-Path $stage 'metadata\report.txt'), 'report')
        [IO.File]::WriteAllText((Join-Path $stage 'MANIFEST.txt'), 'manifest')
        [IO.File]::WriteAllText((Join-Path $stage 'README.txt'), 'readme')
        $script:supportCleanupProgress = New-Object System.Collections.Generic.List[object]
        Mock Write-TpmCompactExtractionProgress {
            [void]$script:supportCleanupProgress.Add([pscustomobject]@{
                Label=$Label; Current=$Current; Total=$Total; Complete=[bool]$Complete
            })
        }

        Remove-TpmSupportStageDirectory -Path $stage | Should -BeTrue

        Test-Path -LiteralPath $stage | Should -BeFalse
        $discovery = @($script:supportCleanupProgress | Where-Object { $_.Label -eq 'Support staging cleanup discovery' })
        @($discovery | Where-Object { -not $_.Complete -and $_.Total -eq 0 }).Count | Should -Be 4
        @($discovery | Where-Object { $_.Complete -and $_.Current -eq 4 -and $_.Total -eq 0 }).Count | Should -Be 1
        $removal = @($script:supportCleanupProgress | Where-Object { $_.Label -eq 'Support staging cleanup removal' })
        @($removal | Where-Object { -not $_.Complete -and $_.Total -eq 0 }).Count | Should -Be 8
        @($removal | Where-Object { $_.Complete -and $_.Current -eq 8 -and $_.Total -eq 0 }).Count | Should -Be 1
    }

    It 'preserves residue when a staging child becomes a real junction' {
        $f = New-SupportFixture
        $stage = Join-Path $f.Root 'owned-stage'
        $outside = Join-Path $f.Root 'outside-stage'
        New-Item -ItemType Directory -Path (Join-Path $stage 'diagnostics'),(Join-Path $stage 'metadata'),$outside -Force | Out-Null
        Write-SupportText (Join-Path $stage 'MANIFEST.txt') 'manifest'
        New-Item -ItemType Junction -Path (Join-Path $stage 'diagnostics') -Target $outside -ErrorAction Stop | Out-Null
        $script:supportCleanupFailureProgress = New-Object System.Collections.Generic.List[object]
        Mock Write-TpmCompactExtractionProgress {
            [void]$script:supportCleanupFailureProgress.Add([pscustomobject]@{
                Label=$Label; Current=$Current; Total=$Total; Complete=[bool]$Complete
            })
        }
        $removed = Remove-TpmSupportStageDirectory -Path $stage
        $removed | Should -BeFalse
        Test-Path -LiteralPath $stage | Should -BeTrue
        Test-Path -LiteralPath $outside | Should -BeTrue
        @($script:supportCleanupFailureProgress | Where-Object { $_.Label -eq 'Support staging cleanup discovery' -and $_.Complete -and $_.Current -eq 0 -and $_.Total -eq 0 }).Count | Should -Be 1
        @($script:supportCleanupFailureProgress | Where-Object { $_.Label -eq 'Support staging cleanup removal' -and $_.Complete -and $_.Current -eq 1 -and $_.Total -eq 0 }).Count | Should -Be 1
    }

    It 'returns false instead of throwing when the staging folder cannot be opened for cleanup' {
        # Mutation: open the folder outside the guarded block -> the error escapes New-TpmSupportPackage's finally and the result is never returned.
        $f = New-SupportFixture
        $stage = Join-Path $f.Root 'stage-open-fails'
        New-Item -ItemType Directory -Path $stage -Force | Out-Null
        Mock Open-TpmSupportOwnedHandle { throw 'simulated: access denied' }
        { Remove-TpmSupportStageDirectory -Path $stage } | Should -Not -Throw
        Remove-TpmSupportStageDirectory -Path $stage | Should -BeFalse
        Test-Path -LiteralPath $stage | Should -BeTrue
    }
    It 'includes explanatory README and concise manifest summary without duplicate extensions' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager-controls.txt') 'controls'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = @(Get-SupportZipEntries $r.PackagePath)
        $entries | Should -Contain 'README.txt'
        $readme = Get-SupportZipText $r.PackagePath 'README.txt'
        $readme | Should -Match 'diagnostics'
        $readme | Should -Match 'metadata'
        $readme | Should -Match 'plugin DLL'
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match 'Games considered:'
        $manifest | Should -Match 'Optional diagnostics not found:'
        $entries | Where-Object { $_ -match '\.txt\.txt$' } | Should -BeNullOrEmpty
    }
    It 'preserves both diagnostics when destination names collide' {
        $f = New-SupportFixture
        $stage = Join-Path $f.Root 'collision-stage'
        New-Item -ItemType Directory -Path $stage -Force | Out-Null
        $first = Join-Path $f.Root 'first-a.txt'
        $second = Join-Path $f.Root 'first-b.txt'
        Write-SupportText $first 'first contents'
        Write-SupportText $second 'second contents'
        $records = New-Object System.Collections.Generic.List[object]
        Copy-TpmSupportTextFile -Records $records -SourcePath $first -AllowedRoot $f.Root -SourceLabel 'first' -StageDirectory $stage -DestinationName 'first_.txt'
        Copy-TpmSupportTextFile -Records $records -SourcePath $second -AllowedRoot $f.Root -SourceLabel 'second' -StageDirectory $stage -DestinationName 'first_.txt'
        $collected = @($records | Where-Object Status -eq 'Collected')
        $collected.Count | Should -Be 2
        Test-Path -LiteralPath (Join-Path $stage 'first_.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $stage 'first_-02.txt') | Should -BeTrue
        [IO.File]::ReadAllText($first) | Should -Be 'first contents'
        [IO.File]::ReadAllText($second) | Should -Be 'second contents'
        $collected.Destination | Should -Contain 'first_.txt'
        $collected.Destination | Should -Contain 'first_-02.txt'
        $collected.Destination | ForEach-Object { $_ | Should -Not -Match '(^|[\\/])\.\.([\\/]|$)' }
    }
    It 'collects redacted affected-game profile snapshots with diagnostic fields' {
        $f = New-SupportFixture
        $game = Add-SupportGame $f
        $profile = '<GameProfile>' +
            '<GameName>TMNT</GameName>' +
            '<GamePath>' + (Join-Path $game 'TMNT.exe') + '</GamePath>' +
            '<EmulationProfile>RawThrills</EmulationProfile>' +
            '<ConfigValues><FieldInformation><CategoryName>Postgres</CategoryName><FieldName>DbName</FieldName><FieldType>String</FieldType><FieldValue>GameDB01</FieldValue></FieldInformation>' +
            '<FieldInformation><CategoryName>Postgres</CategoryName><FieldName>Pass</FieldName><FieldType>String</FieldType><FieldValue>do-not-share</FieldValue></FieldInformation></ConfigValues>' +
            '<JoystickButtons><JoystickButtons><ButtonName>Start</ButtonName><InputMapping>JOY1_BUTTON1</InputMapping><AnalogType>Digital</AnalogType></JoystickButtons>' +
            '<JoystickButtons><ButtonName>Coin</ButtonName><InputMapping>JOY1_BUTTON2</InputMapping><AnalogType>Digital</AnalogType></JoystickButtons></JoystickButtons>' +
            '</GameProfile>'
        Write-SupportText (Join-Path $f.Profiles 'TMNT.xml') $profile
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $snapshot = Get-SupportZipText $r.PackagePath 'metadata/profile-TMNT.txt'
        $snapshot | Should -Match 'GameName = TMNT'
        $snapshot | Should -Match 'GameDB01'
        $snapshot | Should -Match 'Button=Start; Mapping=JOY1_BUTTON1'
        $snapshot | Should -Match 'Button=Coin; Mapping=JOY1_BUTTON2'
        $snapshot | Should -Not -Match 'Button=; Mapping='
        $snapshot | Should -Match 'Value=<redacted-field>'
        $snapshot | Should -Not -Match 'do-not-share|<GameProfile>'
        ($r.Records | Where-Object Source -eq 'Game:TMNT:redacted profile snapshot').EvidenceClass | Should -Be 'Current'
        # Mutation: count every metadata\ file as a plugin inventory -> the profile snapshot above is reported as a collected plugin inventory although the game has no plugin folder.
        $r.Summary.PluginInventoriesCollected | Should -Be 0
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'Plugin inventory files: 0'
    }

    It 'names the leftover temporary folder under Details when its cleanup fails' {
        # Mutation: leave the staging folder out of the result -> the screen says "press D to see which one" and Details never names it.
        $f = New-SupportFixture
        Add-SupportGame $f | Out-Null
        Mock Remove-TpmSupportStageDirectory { $false }
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        try {
            $r.Succeeded | Should -BeFalse
            [string]::IsNullOrWhiteSpace([string]$r.PackagePath) | Should -BeFalse
            @($r.LeftoverTempPaths).Count | Should -Be 1
            @($r.LeftoverTempPaths)[0] | Should -BeLike '*tpm-support-stage-*'
            Mock Write-TpmOutcome { $script:supportOutcomeBlocks = $DetailBlocks }
            Write-TpmSupportPackageResult -Result $r -Unattended
            (@($script:supportOutcomeBlocks | ForEach-Object { $_.Lines }) -join "`n") | Should -Match ([regex]::Escape([string]@($r.LeftoverTempPaths)[0]))
        } finally {
            foreach ($left in @($r.LeftoverTempPaths)) { Remove-Item -LiteralPath $left -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'labels current, stale, and ambient evidence in manifest order' {
        $f = New-SupportFixture
        Add-SupportGame $f | Out-Null
        $actionPath = Join-Path $f.Script 'TeknoParrot-Manager-ActionItems.txt'
        $logPath = Join-Path $f.Script 'TeknoParrot-Manager.log'
        Write-SupportText $actionPath 'older action'
        Write-SupportText $logPath 'current manager run'
        Write-SupportText (Join-Path $f.Tp 'TeknoParrotUI.log') 'ambient TPUI diagnostic'
        # Older than this process's start (see the Action Required freshness test above), not a fixed 10 minutes before now.
        $now = [DateTime]::UtcNow
        [IO.File]::SetLastWriteTimeUtc($actionPath, (Get-Process -Id $PID).StartTime.ToUniversalTime().AddMinutes(-10))
        [IO.File]::SetLastWriteTimeUtc($logPath, $now)
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        ($r.Records | Where-Object Source -eq 'TPM:TeknoParrot-Manager-ActionItems.txt').EvidenceClass | Should -Be 'Stale'
        ($r.Records | Where-Object Source -eq 'TeknoParrot:TeknoParrotUI.log').EvidenceClass | Should -Be 'Ambient'
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match 'Evidence classes: Current'
        $currentIndex = $manifest.IndexOf('[Collected/Current]')
        $staleIndex = $manifest.IndexOf('[Collected/Stale]')
        $ambientIndex = $manifest.IndexOf('[Collected/Ambient]')
        $currentIndex | Should -BeGreaterOrEqual 0
        $staleIndex | Should -BeGreaterThan $currentIndex
        $ambientIndex | Should -BeGreaterThan $staleIndex
    }
    It 'marks game-local plugin evidence as ambient metadata and preserves current-run separation' {
        $f = New-SupportFixture
        $game = Add-SupportGame $f
        New-Item -ItemType Directory -Path (Join-Path $game 'BepInEx\plugins') -Force | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $game 'BepInEx\plugins\GamePlugin.dll'), [byte[]](1,2,3))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        ($r.Records | Where-Object Source -eq 'Game:TMNT:plugin inventory').EvidenceClass | Should -Be 'Ambient'
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match 'Ambient = supplied or discovered without current-run provenance'
        $manifest | Should -Match 'Game:TMNT:plugin inventory'
        $manifest | Should -Not -Match 'GamePlugin\.dll'
    }

    It 'collects the exact TeknoParrotUI troubleshooting intake file safely' {
        $f = New-SupportFixture
        $intakeName = 'TeknoParrot-Manager-TeknoParrotUI-Troubleshooting.txt'
        # FIX110 (S-20): the one supported location is the managed Reports folder; the package README names it.
        Write-SupportText (Join-Path $f.Script ('Reports\' + $intakeName)) 'TPUI diagnostic password=secret'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $intake = Get-SupportZipText $r.PackagePath 'diagnostics/tpui-troubleshooting.txt'
        $intake | Should -Match 'password=<redacted>'
        $intake | Should -Not -Match 'secret'
        $manifest = Get-SupportZipText $r.PackagePath 'MANIFEST.txt'
        $manifest | Should -Match 'TeknoParrotUI:Troubleshooting intake'
        (Get-SupportZipText $r.PackagePath 'README.txt') | Should -Match $intakeName
    }
}

Describe 'Support text check gives the same answers, faster' {
    BeforeAll {
        # Returns a short description of the first difference between the reference and the product check, or nothing when all four answer fields agree.
        function Compare-SupportTextAnswer {
            param([string]$Name, [byte[]]$Bytes)
            $expected = Test-ReferenceSupportTextContent -Bytes $Bytes
            $actual = Test-TpmSupportTextContent -Bytes $Bytes
            foreach ($field in 'Safe', 'Reason', 'Encoding', 'Text') {
                if (-not [object]::Equals($expected.$field, $actual.$field)) { return ('{0}: {1} differs (reference "{2}", product "{3}")' -f $Name, $field, $expected.$field, $actual.$field) }
            }
        }
    }

    It 'gives the same answers as the reference on named signature, BOM, NUL, control-byte and encoding cases' {
        $ascii = [System.Text.Encoding]::ASCII
        $utf8Bom = [byte[]](0xEF, 0xBB, 0xBF); $utf16Le = [byte[]](0xFF, 0xFE); $utf16Be = [byte[]](0xFE, 0xFF)
        $cases = [ordered]@{
            'empty'                           = [byte[]]@()
            'MZ'                              = [byte[]](0x4D, 0x5A, 1, 2)
            'PK 03 04'                        = [byte[]](0x50, 0x4B, 0x03, 0x04, 1)
            'PK 05 06'                        = [byte[]](0x50, 0x4B, 0x05, 0x06, 1)
            'PK 07 08'                        = [byte[]](0x50, 0x4B, 0x07, 0x08, 1)
            'PK near miss'                    = [byte[]](0x50, 0x4B, 0x03, 0x05)
            '7z'                              = [byte[]](0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, 1)
            'RAR'                             = [byte[]](0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 1)
            'gzip'                            = [byte[]](0x1F, 0x8B, 1, 2)
            'CAB'                             = [byte[]](0x4D, 0x53, 0x43, 0x46, 1)
            'ELF'                             = [byte[]](0x7F, 0x45, 0x4C, 0x46, 1)
            'OLE'                             = [byte[]](0xD0, 0xCF, 0x11, 0xE0, 1)
            'UTF-8 BOM only'                  = $utf8Bom
            'UTF-8 BOM text'                  = [byte[]]($utf8Bom + $ascii.GetBytes('valid text'))
            'UTF-8 BOM then NUL'              = [byte[]]($utf8Bom + $ascii.GetBytes('a') + [byte]0 + $ascii.GetBytes('b'))
            'UTF-16 LE BOM only'              = $utf16Le
            'UTF-16 LE BOM text'              = [byte[]]($utf16Le + [System.Text.Encoding]::Unicode.GetBytes('unicode text'))
            'UTF-16 BE BOM text'              = [byte[]]($utf16Be + [System.Text.Encoding]::BigEndianUnicode.GetBytes('unicode text'))
            'UTF-16 LE BOM control char'      = [byte[]]($utf16Le + [System.Text.Encoding]::Unicode.GetBytes('a' + [char]1 + 'b'))
            'UTF-16 LE BOM lone surrogate'    = [byte[]]($utf16Le + 0x00 + 0xD8)
            'UTF-16 LE BOM odd length'        = [byte[]]($utf16Le + 0x41)
            'NUL at start'                    = [byte[]](0x00, 0x61, 0x62)
            'NUL in the middle'               = [byte[]](0x61, 0x00, 0x62)
            'NUL at end'                      = [byte[]](0x61, 0x62, 0x00)
            'NUL only'                        = [byte[]](0x00)
            'DEL in text'                     = $ascii.GetBytes('abc' + [char]0x7F + 'def')
            'invalid UTF-8 (C3 28)'           = [byte[]](0x61, 0xC3, 0x28)
            'invalid UTF-8 overlong'          = [byte[]](0xC0, 0xAF)
            'invalid UTF-8 lone continuation' = [byte[]](0x80)
            'invalid UTF-8 truncated'         = [byte[]](0x61, 0xE2, 0x82)
            'multi-byte UTF-8 text'           = [System.Text.Encoding]::UTF8.GetBytes('caf' + [char]0xE9 + ' ' + [char]0x65E5 + [char]0x672C)
            'tab, LF, CR and ESC in text'     = $ascii.GetBytes("a`tb`nc`rd" + [char]27 + 'e')
        }
        foreach ($code in 0x80..0x9F) { $cases[('C1 U+{0:X4} as UTF-8' -f $code)] = [System.Text.Encoding]::UTF8.GetBytes('a' + [char]$code + 'b') }
        foreach ($code in 0..31) {
            $cases[('control 0x{0:X2} alone' -f $code)] = [byte[]]@($code)
            $cases[('control 0x{0:X2} in text' -f $code)] = [byte[]]($ascii.GetBytes('abc') + [byte]$code + $ascii.GetBytes('def'))
        }
        $mismatches = New-Object System.Collections.Generic.List[string]
        foreach ($name in $cases.Keys) {
            $found = Compare-SupportTextAnswer -Name $name -Bytes ([byte[]]$cases[$name])
            if ($found) { [void]$mismatches.Add($found) }
        }
        $cases.Count | Should -BeGreaterThan 100
        $mismatches.Count | Should -Be 0 -Because ($mismatches -join '; ')
    }

    It 'gives the same answers as the reference on 300 seeded random inputs' {
        $random = New-Object System.Random 468
        $boms = @([byte[]](0xEF, 0xBB, 0xBF), [byte[]](0xFF, 0xFE), [byte[]](0xFE, 0xFF))
        $mismatches = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt 300; $i++) {
            $length = $random.Next(0, 513)
            $bytes = New-Object byte[] $length
            if ($i % 3 -eq 0) {
                $random.NextBytes($bytes)
            } else {
                # Printable ASCII with a few control bytes mixed in; every third input also gets a UTF-8 or UTF-16 BOM in front.
                for ($j = 0; $j -lt $length; $j++) { $bytes[$j] = [byte]$random.Next(32, 127) }
                foreach ($k in 0..$random.Next(0, 4)) { if ($length -gt 0) { $bytes[$random.Next(0, $length)] = [byte]$random.Next(0, 32) } }
                if ($i % 3 -eq 2) { $bytes = [byte[]]($boms[$random.Next(0, 3)] + $bytes) }
            }
            $found = Compare-SupportTextAnswer -Name ('case {0}' -f $i) -Bytes $bytes
            if ($found) {
                $firstBytes = if ($bytes.Length -gt 0) { [BitConverter]::ToString($bytes, 0, [Math]::Min(32, $bytes.Length)) } else { '(empty)' }
                [void]$mismatches.Add(('{0}; first bytes {1}' -f $found, $firstBytes))
            }
        }
        $mismatches.Count | Should -Be 0 -Because ($mismatches -join '; ')
    }

    It 'treats byte 0x<Hex> inside plain text as the product intends' -ForEach @(
        foreach ($code in 0..31) {
            @{ Code = $code; Hex = ('{0:X2}' -f $code); Safe = ($code -in 9, 10, 13, 27); Reason = $(if ($code -eq 0) { 'Material NUL-byte content without a text BOM' } else { 'Material binary/control-byte content' }) }
        }
    ) {
        # Tab, line feed, carriage return and escape are text; NUL has its own reason; every other control byte is binary content.
        $bytes = [byte[]]([System.Text.Encoding]::ASCII.GetBytes('abc') + [byte]$Code + [System.Text.Encoding]::ASCII.GetBytes('def'))
        $answer = Test-TpmSupportTextContent -Bytes $bytes
        $answer.Safe | Should -Be $Safe
        if (-not $Safe) { $answer.Reason | Should -BeExactly $Reason }
    }

    It 'checks 4 MB of plain text in under 15 seconds' {
        # In Windows PowerShell 5.1 the old byte-by-byte check took 86 s for 4 MB of plain text and the new check took 0.5 s
        # (measured on a PC with other work running). The limit is generous on purpose so a slow CI runner does not fail it.
        $line = [System.Text.Encoding]::ASCII.GetBytes(('x' * 98) + "`r`n")
        $bytes = New-Object byte[] ($line.Length * 42000)
        for ($i = 0; $i -lt 42000; $i++) { [Array]::Copy($line, 0, $bytes, $i * $line.Length, $line.Length) }
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $answer = Test-TpmSupportTextContent -Bytes $bytes
        $watch.Stop()
        $answer.Safe | Should -BeTrue
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 15 -Because 'the check must not look at each byte through the PowerShell pipeline'
    }
}
