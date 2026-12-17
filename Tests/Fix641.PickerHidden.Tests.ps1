#Requires -Module Pester

# Issue 641: the AutoSync game list hides games that already have a folder. The screen says how many, the log names each one,
# and a game left out of a run says whether the overrides file or the player left it out. Disposable folders under $TestDrive only.
BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX641 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'fix641-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    # Exactly one TpmProgress per session: an earlier test file can leave its own copy (from a removed $TestDrive)
    # loaded, so the first real extraction here would start from that foreign module state.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:PostgresRecoveryResumeState = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'fix641-autosync.log'
    $script:logWarnShown = $false
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'),
        [System.StringComparer]::OrdinalIgnoreCase)

    # Root\Games is the install folder (as configured), Root\Zips the source,
    # Root\State the owned State folder that enables the registration ledger.
    function New-Fix641Fixture {
        $root = Join-Path $TestDrive ('f641-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $fx = [pscustomobject]@{
            Root = $root; Games = (Join-Path $root 'Games'); Zips = (Join-Path $root 'Zips')
            Profiles = (Join-Path $root 'UserProfiles'); State = (Join-Path $root 'State')
            SyncState = (Join-Path $root 'Games\TeknoParrot-Manager.syncstate.json')
            Ledger = (Join-Path $root 'State\TPM-RegistrationLedger.json'); Backups = (Join-Path $root 'Backups')
        }
        New-Item -ItemType Directory -Path $fx.Games, $fx.Zips, $fx.Profiles, $fx.State -Force | Out-Null
        New-Item -ItemType Directory -Path $fx.Backups -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State; Backups = $fx.Backups }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        return $fx
    }

    function New-Fix641Zip {
        param([string]$Path, [System.Collections.IDictionary]$Entries)
        $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew)
        try {
            $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $Entries.Keys) {
                    $entry = $archive.CreateEntry([string]$name)
                    $writer = New-Object IO.StreamWriter($entry.Open(), (New-Object Text.UTF8Encoding($false)))
                    try { $writer.Write([string]$Entries[$name]) } finally { $writer.Dispose() }
                }
            } finally { $archive.Dispose() }
        } finally { $stream.Dispose() }
    }

    function Invoke-Fix641AutoSync {
        param($Fixture, [bool]$DryRun = $false, [bool]$RetroBat = $false, [hashtable]$DatIndex = @{})
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -retroBat $RetroBat -datIndex $DatIndex -userProfilesDir $Fixture.Profiles)
    }

    function Get-Fix641TreeDigest {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '<absent>' }
        $prefix = [IO.Path]::GetFullPath($Path).TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($prefix.Length)
            if ($_.PSIsContainer) { $relative + '|dir' } else { $relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n")
    }

    function Get-Fix641Residue {
        param($Fixture)
        return @(Get-ChildItem -LiteralPath $Fixture.Root -Force -Filter '.tpm-autosync-*') +
            @(Get-ChildItem -LiteralPath $Fixture.Games -Force -Filter '*.extracting')
    }

    function Get-Fix641LedgerUnit {
        param($Fixture, [string]$SourceName)
        $read = Read-TpmRegistrationLedger -Path $Fixture.Ledger
        if ($read.Status -ne 'Ok') { throw ('Ledger was {0}' -f $read.Status) }
        $units = @(@($read.Document.Operations)[-1].Units)
        return @($units | Where-Object { [string]$_.Folder -eq $SourceName })[0]
    }

    # Result detail for -Because: shows which refusal or transaction failure produced an unexpected count or
    # outcome. Never throws, so a missing property cannot hide the real result.
    function Get-Fix641Diagnostic {
        param($Result)
        try {
            $parts = New-Object System.Collections.Generic.List[string]
            foreach ($name in @('Synced', 'Failed', 'UnsafePathSkipped', 'Skipped', 'UpToDate', 'WouldSync', 'EvidenceRefused', 'EvidenceMessage', 'EvidenceStopped')) {
                if ($Result -is [System.Collections.IDictionary] -and $Result.Contains($name)) { [void]$parts.Add(('{0}={1}' -f $name, $Result[$name])) }
            }
            foreach ($tx in @($Result.TransactionResults)) {
                if ($null -eq $tx) { continue }
                $technical = Get-TpmTransactionField -Object $tx -Name 'TechnicalDetails'
                $cleanup = Get-TpmTransactionField -Object $tx -Name 'Cleanup'
                [void]$parts.Add(('tx: Outcome={0} Reason={1} Stage={2} Error={3} Errors={4} Residue={5}' -f
                    (Get-TpmTransactionField -Object $tx -Name 'Outcome'),
                    (Get-TpmTransactionField -Object $tx -Name 'ReasonCode'),
                    (Get-TpmTransactionField -Object $technical -Name 'Stage'),
                    (Get-TpmTransactionField -Object $technical -Name 'Error'),
                    (@(Get-TpmTransactionField -Object $tx -Name 'Errors' -Default @()) -join ' | '),
                    (@(Get-TpmTransactionField -Object $cleanup -Name 'ResiduePaths' -Default @()) -join ';')))
            }
            return ($parts -join '; ')
        } catch { return ('diagnostic unavailable: ' + $_.Exception.Message) }
    }
    function Get-Fix641Log { return [IO.File]::ReadAllText($script:logPath) }
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'The game list says which games it hid (issue 641)' {
    BeforeEach {
        Mock Write-Host { }
        Mock Write-Log { Add-Content -LiteralPath $script:logPath -Value $msg }
        $script:logPath = Join-Path $TestDrive ('log641-' + [guid]::NewGuid().ToString('N') + '.txt')
        New-Item -ItemType File -Path $script:logPath -Force | Out-Null
    }
    AfterEach { $script:TpmOwnedLayout = $null; $script:TpmRegistrationLedger = $null }

    It 'says how many installed games are not shown and logs each one with its folder, in both pickers' {
        # Mutation: drop the hidden-row list -> no "hid" line, and the screen count line is not the plain one.
        $fx = New-Fix641Fixture
        foreach ($n in @('Dragon Dance', 'Other One', 'Other Two')) { New-Fix641Zip -Path (Join-Path $fx.Zips ($n + '.zip')) -Entries ([ordered]@{ 'a.txt' = 'x' }) }
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.Games 'Dragon Dance'))
        [IO.File]::WriteAllText((Join-Path $fx.Games 'Dragon Dance\a.txt'), 'x')
        $picked = Select-GamesInteractive -zipSource $fx.Zips -installFolder $fx.Games -datIndex @{} -userProfilesDir $fx.Profiles -SelectAll
        @($picked) | Should -Not -Contain 'Dragon Dance'
        Should -Invoke Write-Host -ParameterFilter { $Object -match '^  1 game\(s\) are already installed and are not shown\. To add them to TeknoParrot, choose Register only\.$' }
        Get-Fix641Log | Should -Match "Picker: hid 'Dragon Dance' -- already extracted at .*Dragon Dance"
        $supp = Join-Path $fx.Root 'Supp'
        [void][IO.Directory]::CreateDirectory($supp)
        New-Fix641Zip -Path (Join-Path $supp 'Supp Game.zip') -Entries ([ordered]@{ 'a.txt' = 'x' })
        Set-Content -LiteralPath $script:logPath -Value ''
        $combined = Select-GamesInteractiveCombined -zipSourceMain $fx.Zips -zipSourceSupp $supp -installFolder $fx.Games -datIndex @{} -userProfilesDir $fx.Profiles -SelectAll
        @($combined.Main) | Should -Not -Contain 'Dragon Dance'
        Get-Fix641Log | Should -Match "Picker: hid 'Dragon Dance' -- already extracted at"
    }

    It 'logs at most 200 hidden games and then how many more' {
        Write-TpmPickerHiddenGames -Rows @(1..205 | ForEach-Object { [pscustomobject]@{ Name = "G$_"; Folder = "F$_" } })
        @((Get-Fix641Log) -split "`r?`n" | Where-Object { $_ -match 'Picker: hid ' }).Count | Should -Be 200
        Get-Fix641Log | Should -Match '\(\+5 more hidden games not listed\)'
    }

    It 'a game left out by the only-these-games file says so; a game the player did not pick says "you did not pick it"' {
        # Mutation: use the overrides wording for both -> the player is sent to a file they never edited.
        $fx = New-Fix641Fixture
        New-Fix641Zip -Path (Join-Path $fx.Zips 'Left Out.zip') -Entries ([ordered]@{ 'a.txt' = 'x' })
        New-Fix641Zip -Path (Join-Path $fx.Zips 'Wanted.zip') -Entries ([ordered]@{ 'a.txt' = 'x' })
        [void](Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -onlySync @('Wanted') -datIndex @{} -userProfilesDir $fx.Profiles -DryRun $true)
        Get-Fix641Log | Should -Match "skipped 'Left Out' -- you did not pick it this time"
        Get-Fix641Log | Should -Not -Match 'only-these-games'
        [void](Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -onlySync @('Wanted') -OnlySyncSource 'Overrides' -datIndex @{} -userProfilesDir $fx.Profiles -DryRun $true)
        Get-Fix641Log | Should -Match "skipped 'Left Out' -- it is not on your only-these-games list"
    }
}
