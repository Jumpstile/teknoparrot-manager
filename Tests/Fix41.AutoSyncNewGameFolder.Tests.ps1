#Requires -Module Pester

# FIX41 P02: first-time AutoSync extraction of a ZIP whose game folder does not
# exist yet. Isolated fake ZIPs and folders under $TestDrive only; run on the test PC
# by the coordinator. Each It names the product change that makes it fail.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX41 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'fix41-autosync-functions.ps1'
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
    $script:logPath = Join-Path $TestDrive 'fix41-autosync.log'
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
    function New-Fix41Fixture {
        $root = Join-Path $TestDrive ('f41-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $fx = [pscustomobject]@{
            Root = $root; Games = (Join-Path $root 'Games'); Zips = (Join-Path $root 'Zips')
            Profiles = (Join-Path $root 'UserProfiles'); State = (Join-Path $root 'State')
            SyncState = (Join-Path $root 'Games\TeknoParrot-Manager.syncstate.json')
            Ledger = (Join-Path $root 'State\TPM-RegistrationLedger.json')
        }
        New-Item -ItemType Directory -Path $fx.Games, $fx.Zips, $fx.Profiles, $fx.State -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $fx.State }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        return $fx
    }

    function New-Fix41Zip {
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

    function New-Fix41GameZip {
        param($Fixture, [string]$Name)
        $zip = Join-Path $Fixture.Zips ($Name + '.zip')
        New-Fix41Zip -Path $zip -Entries ([ordered]@{ 'game.exe' = ('exe of ' + $Name); 'data/level.bin' = ('level of ' + $Name) })
        return $zip
    }

    function Invoke-Fix41AutoSync {
        param($Fixture, [bool]$DryRun = $false, [bool]$RetroBat = $false, [hashtable]$DatIndex = @{})
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -retroBat $RetroBat -datIndex $DatIndex -userProfilesDir $Fixture.Profiles)
    }

    function Get-Fix41TreeDigest {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '<absent>' }
        $prefix = [IO.Path]::GetFullPath($Path).TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($prefix.Length)
            if ($_.PSIsContainer) { $relative + '|dir' } else { $relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n")
    }

    function Get-Fix41Residue {
        param($Fixture)
        return @(Get-ChildItem -LiteralPath $Fixture.Root -Force -Filter '.tpm-autosync-*') +
            @(Get-ChildItem -LiteralPath $Fixture.Games -Force -Filter '*.extracting')
    }

    function Get-Fix41LedgerUnit {
        param($Fixture, [string]$SourceName)
        $read = Read-TpmRegistrationLedger -Path $Fixture.Ledger
        if ($read.Status -ne 'Ok') { throw ('Ledger was {0}' -f $read.Status) }
        $units = @(@($read.Document.Operations)[-1].Units)
        return @($units | Where-Object { [string]$_.Folder -eq $SourceName })[0]
    }

    # Result detail for -Because: shows which refusal or transaction failure produced an unexpected count or
    # outcome. Never throws, so a missing property cannot hide the real result.
    function Get-Fix41Diagnostic {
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
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    # The progress module was imported from this file's $TestDrive; do not leave it loaded for the next file.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'FIX41 P02 AutoSync first-time extraction into a new game folder' {
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'extracts a ZIP with no existing folder into a new verified folder, records it, and is up to date on the next run' {
        # Mutation: restore the refusal "no existing folder or profile identity confirms the extraction root"
        # whenever Resolve-ExtractedGameFolder returns nothing (Invoke-AutoSync) -> Synced 0, UnsafePathSkipped 1.
        $fx = New-Fix41Fixture
        $name = 'Alpha Game (1.00)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $target = Join-Path $fx.Games $name

        $first = Invoke-Fix41AutoSync -Fixture $fx

        $first.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $first)
        $first.Failed | Should -Be 0
        $first.UnsafePathSkipped | Should -Be 0
        @($first.SyncedNames) | Should -Be @($name)
        @($first.TransactionResults)[0].Outcome | Should -Be 'SUCCEEDED'
        [IO.File]::ReadAllText((Join-Path $target 'game.exe')) | Should -BeExactly ('exe of ' + $name)
        [IO.File]::ReadAllText((Join-Path $target 'data\level.bin')) | Should -BeExactly ('level of ' + $name)
        @(Get-ChildItem -LiteralPath $target -Recurse -File).Count | Should -Be 2
        $state = Get-Content -LiteralPath $fx.SyncState -Raw | ConvertFrom-Json
        [IO.Path]::GetFullPath([string]$state.$name.LocalPath) | Should -Be ([IO.Path]::GetFullPath($target))
        @(Get-Fix41Residue $fx).Count | Should -Be 0
        $unit = Get-Fix41LedgerUnit -Fixture $fx -SourceName $name
        [string]$unit.Extraction | Should -Be 'SUCCEEDED'
        [string]$unit.TargetFolder | Should -Be $name

        $digest = Get-Fix41TreeDigest $target
        $second = Invoke-Fix41AutoSync -Fixture $fx
        $second.Synced | Should -Be 0
        $second.UpToDate | Should -Be 1
        $second.UnsafePathSkipped | Should -Be 0
        Get-Fix41TreeDigest $target | Should -Be $digest
    }

    It 'previews a new ZIP as Would extract (new) and writes nothing' {
        # Mutation: same restored refusal in Invoke-AutoSync -> WouldSync 0 and a refusal line instead.
        $fx = New-Fix41Fixture
        $name = 'Bravo Game (2.00)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $before = Get-Fix41TreeDigest $fx.Root
        $script:fix41Host = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { $script:fix41Host.Add([string]$Object) }

        $preview = Invoke-Fix41AutoSync -Fixture $fx -DryRun $true

        $preview.WouldSync | Should -Be 1
        $preview.UnsafePathSkipped | Should -Be 0
        @($script:fix41Host | Where-Object { $_ -like '*Would extract (new) : Bravo Game (2.00)`[TP`]*' }).Count | Should -Be 1
        Get-Fix41TreeDigest $fx.Root | Should -Be $before
    }

    It 'creates a RetroBat-suffixed new folder that the next run recognizes' {
        # Mutation: name the new folder from the raw ZIP name without the RetroBat suffix
        # (FolderName = $rawName) -> the folder is not '<name>.teknoparrot'.
        $fx = New-Fix41Fixture
        $name = 'Charlie Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)

        $first = Invoke-Fix41AutoSync -Fixture $fx -RetroBat $true

        $first.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $first)
        Test-Path -LiteralPath (Join-Path $fx.Games ($name + '.teknoparrot\game.exe')) -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fx.Games $name) | Should -BeFalse
        $second = Invoke-Fix41AutoSync -Fixture $fx -RetroBat $true
        $second.UpToDate | Should -Be 1
        $second.Synced | Should -Be 0
    }

    It 'uses an empty pre-created folder with the ZIP name' {
        # Mutation: make Resolve-TpmAutoSyncNewGameFolder refuse every existing directory -> UnsafePathSkipped 1.
        $fx = New-Fix41Fixture
        $name = 'Delta Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        [void][IO.Directory]::CreateDirectory((Join-Path $fx.Games $name))

        $result = Invoke-Fix41AutoSync -Fixture $fx

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0
        Test-Path -LiteralPath (Join-Path $fx.Games ($name + '\game.exe')) -PathType Leaf | Should -BeTrue
        @(Get-Fix41Residue $fx).Count | Should -Be 0
    }

    It 'never merges into an existing non-empty folder that no identity confirmed' {
        # Mutation: drop the folder-map and non-empty checks in Resolve-TpmAutoSyncNewGameFolder
        # together with the -NewTarget guard in Invoke-TpmAutoSyncDirectoryTransaction -> the user folder is replaced.
        $fx = New-Fix41Fixture
        $name = 'Echo Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $userFolder = Join-Path $fx.Games $name
        [void][IO.Directory]::CreateDirectory($userFolder)
        [IO.File]::WriteAllText((Join-Path $userFolder 'user-notes.txt'), 'keep me')
        Mock Resolve-ExtractedGameFolder { $null }
        $before = Get-Fix41TreeDigest $fx.Games

        $result = Invoke-Fix41AutoSync -Fixture $fx

        $result.Synced | Should -Be 0
        $result.UnsafePathSkipped | Should -Be 1
        Get-Fix41TreeDigest $fx.Games | Should -Be $before
        [string](Get-Fix41LedgerUnit -Fixture $fx -SourceName $name).Reason | Should -Be 'UNPROVEN_EXTRACTION_ROOT'
    }

    It 'refuses a new folder name that an ambiguous existing alias answers to' {
        # Mutation: treat a $null (ambiguous) folder-map entry as "no folder" in Resolve-TpmAutoSyncNewGameFolder.
        $install = Join-Path $TestDrive ('f41-alias-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][IO.Directory]::CreateDirectory($install)
        $plan = Resolve-TpmAutoSyncNewGameFolder -RawZipName 'Foxtrot Game' -FolderName 'Foxtrot Game' -InstallFolder $install -FolderMap @{ 'Foxtrot Game' = $null }
        $plan.Path | Should -BeNullOrEmpty
        $plan.Reason | Should -Not -BeNullOrEmpty

        $clean = Resolve-TpmAutoSyncNewGameFolder -RawZipName 'Foxtrot Game' -FolderName 'Foxtrot Game' -InstallFolder $install -FolderMap @{}
        $clean.Reason | Should -BeNullOrEmpty
        $clean.Path | Should -Be ([IO.Path]::GetFullPath((Join-Path $install 'Foxtrot Game')))
    }

    It 'refuses folder names that Windows would alter or that are device names: <Name>' -ForEach @(
        @{ Name = 'Game.'; Expected = $false }
        @{ Name = 'Game '; Expected = $false }
        @{ Name = 'CON'; Expected = $false }
        @{ Name = 'nul.teknoparrot'; Expected = $false }
        @{ Name = 'LPT1'; Expected = $false }
        @{ Name = '..'; Expected = $false }
        @{ Name = 'a:b'; Expected = $false }
        @{ Name = 'Golf Game (1.0)[TP]'; Expected = $true }
        @{ Name = 'Console Classics'; Expected = $true }
    ) {
        # Mutation: drop the ConvertTo-SafeZipEntryRelativePath call (or its trailing dot/space or reserved-name
        # checks) from Test-TpmAutoSyncNewFolderName -> 'Game.' or 'CON' is accepted.
        Test-TpmAutoSyncNewFolderName -Name $Name | Should -Be $Expected
    }

    It 'leaves no half folder when extraction fails and a later run extracts the game cleanly' {
        # Mutation: extract straight into the target folder instead of the transaction staging folder
        # (Invoke-TpmAutoSyncDirectoryTransaction) -> the partial file remains in the games folder.
        $fx = New-Fix41Fixture
        $name = 'Hotel Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $script:fix41RealExpand = ${function:Expand-ZipFileSafe}
        $script:fix41FailExtraction = $true
        $script:fix41ExpandCalled = $false
        Mock Expand-ZipFileSafe {
            param([string]$ZipPath, [string]$DestDir, [string]$GameName, [hashtable]$EntryHashes)
            $script:fix41ExpandCalled = $true
            if (-not $script:fix41FailExtraction) { return (& $script:fix41RealExpand -ZipPath $ZipPath -DestDir $DestDir -GameName $GameName -EntryHashes $EntryHashes) }
            [IO.File]::WriteAllText((Join-Path $DestDir 'partial.bin'), 'half written')
            throw 'injected extraction failure'
        }

        $failed = Invoke-Fix41AutoSync -Fixture $fx

        # The test must exercise the injected staging failure, not an earlier unrelated failure.
        $script:fix41ExpandCalled | Should -BeTrue -Because ('the injected extraction failure was never reached: ' + (Get-Fix41Diagnostic $failed))
        $failed.Synced | Should -Be 0
        $failed.Failed | Should -Be 1
        @($failed.TransactionResults)[0].Outcome | Should -Be 'FAILED_BEFORE_MUTATION' -Because (Get-Fix41Diagnostic $failed)
        @($failed.TransactionResults)[0].ReasonCode | Should -Be 'STAGING_FAILED' -Because (Get-Fix41Diagnostic $failed)
        Test-Path -LiteralPath (Join-Path $fx.Games $name) | Should -BeFalse
        Test-Path -LiteralPath $fx.SyncState | Should -BeFalse
        @(Get-Fix41Residue $fx).Count | Should -Be 0
        [string](Get-Fix41LedgerUnit -Fixture $fx -SourceName $name).State | Should -Be 'FAILED_BEFORE_WRITE'

        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        $script:fix41FailExtraction = $false
        $retry = Invoke-Fix41AutoSync -Fixture $fx
        $retry.Synced | Should -Be 1
        $retry.UnsafePathSkipped | Should -Be 0
        Test-Path -LiteralPath (Join-Path $fx.Games ($name + '\game.exe')) -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fx.Games ($name + '\partial.bin')) | Should -BeFalse
    }

    It 'refuses a ZIP-slip entry for a new game and creates nothing' {
        # Mutation: remove the parent-traversal refusal in ConvertTo-SafeZipEntryRelativePath -> evil.txt escapes the games folder.
        $fx = New-Fix41Fixture
        $name = 'India Game (1.0)[TP]'
        New-Fix41Zip -Path (Join-Path $fx.Zips ($name + '.zip')) -Entries ([ordered]@{ 'game.exe' = 'exe'; '../evil.txt' = 'escape' })

        $result = Invoke-Fix41AutoSync -Fixture $fx

        $result.Synced | Should -Be 0
        $result.Failed | Should -Be 1
        Test-Path -LiteralPath (Join-Path $fx.Games $name) | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fx.Games 'evil.txt') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fx.Root 'evil.txt') | Should -BeFalse
        @(Get-Fix41Residue $fx).Count | Should -Be 0
    }

    It 'refuses a new folder when the transaction finds content that appeared after planning' {
        # Mutation: remove the -NewTarget content guard in Invoke-TpmAutoSyncDirectoryTransaction -> the folder is replaced.
        $fx = New-Fix41Fixture
        $name = 'Juliet Game (1.0)[TP]'
        $zip = New-Fix41GameZip -Fixture $fx -Name $name
        $target = Join-Path $fx.Games $name
        [void][IO.Directory]::CreateDirectory($target)
        [IO.File]::WriteAllText((Join-Path $target 'late-user-file.txt'), 'appeared later')
        $before = Get-Fix41TreeDigest $fx.Games

        $tx = Invoke-TpmAutoSyncDirectoryTransaction -ZipPath $zip -InstallFolder $fx.Games -TargetDir $target `
            -RawName $name -SyncStatePath $fx.SyncState -SyncState @{} -NewTarget

        $tx.TransactionResult.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $tx.TransactionResult.ReasonCode | Should -Be 'AMBIGUOUS_EXTRACTION_ROOT'
        $tx.FilesystemChanged | Should -BeFalse
        Get-Fix41TreeDigest $fx.Games | Should -Be $before
        Test-Path -LiteralPath $fx.SyncState | Should -BeFalse
    }

    It 'reports a failure before the pre-state capture as unchanged, not as an unknown product state' {
        # Mutation: compare the (still null) pre-state values in the transaction's failure branch without the
        # captured-state guard -> the comparison throws and the result is ACTION_REQUIRED / PRESTATE_CHANGED.
        $fx = New-Fix41Fixture
        $name = 'November Game (1.0)[TP]'
        $zip = New-Fix41GameZip -Fixture $fx -Name $name
        $target = Join-Path $fx.Games $name
        Mock Get-TpmAutoSyncSourceIdentity { throw 'injected preflight failure' }
        $before = Get-Fix41TreeDigest $fx.Root

        $tx = Invoke-TpmAutoSyncDirectoryTransaction -ZipPath $zip -InstallFolder $fx.Games -TargetDir $target `
            -RawName $name -SyncStatePath $fx.SyncState -SyncState @{} -NewTarget

        $tx.TransactionResult.Outcome | Should -Be 'FAILED_BEFORE_MUTATION'
        $tx.TransactionResult.ProductState | Should -Be 'UNCHANGED'
        $tx.FilesystemChanged | Should -BeFalse
        Get-Fix41TreeDigest $fx.Root | Should -Be $before
    }

    It 'restores a registered game whose folder is gone into a new folder, binding the registered executable' {
        # Mutation: keep throwing 'Registered executable path could not be verified.' for a missing registered
        # executable inside the new folder (Invoke-AutoSync registered-profile block) -> UnsafePathSkipped 1.
        $fx = New-Fix41Fixture
        $name = 'Kilo Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $dat = @{ (Get-NormalizedGameKey $name) = [pscustomobject]@{ ProfileCode = 'KILO'; OriginalName = $name; Executable = 'game.exe' } }
        $missingExe = Join-Path (Join-Path $fx.Games $name) 'game.exe'
        [IO.File]::WriteAllText((Join-Path $fx.Profiles 'KILO.xml'), ('<GameProfile><GamePath>' + $missingExe + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0
        Test-Path -LiteralPath $missingExe -PathType Leaf | Should -BeTrue
    }

    It 'refuses a new folder when the game is registered at an existing executable elsewhere' {
        # Mutation: remove the "registered outside the new game folder" refusal in Invoke-AutoSync -> the
        # transaction is invoked (Failed 1 instead of an early refusal) or a duplicate copy is created.
        $fx = New-Fix41Fixture
        $name = 'Lima Game (1.0)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $elsewhere = Join-Path $fx.Root 'Elsewhere\Lima'
        [void][IO.Directory]::CreateDirectory($elsewhere)
        $existingExe = Join-Path $elsewhere 'game.exe'
        [IO.File]::WriteAllText($existingExe, 'installed elsewhere')
        $dat = @{ (Get-NormalizedGameKey $name) = [pscustomobject]@{ ProfileCode = 'LIMA'; OriginalName = $name; Executable = 'game.exe' } }
        [IO.File]::WriteAllText((Join-Path $fx.Profiles 'LIMA.xml'), ('<GameProfile><GamePath>' + $existingExe + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 0
        $result.Failed | Should -Be 0
        $result.UnsafePathSkipped | Should -Be 1
        @($result.TransactionResults).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $fx.Games $name) | Should -BeFalse
        [IO.File]::ReadAllText($existingExe) | Should -BeExactly 'installed elsewhere'
    }

    It 'creates only one new folder when two ZIPs of the same game arrive in one run, in preview and for real' {
        # Mutation: drop the ClaimedKeys check in Resolve-TpmAutoSyncNewGameFolder (or never add claimed keys in
        # Invoke-AutoSync) -> both ZIPs create a folder for the same profile code in one run.
        $names = @('Mike Game (JPN)[TP]', 'Mike Game (USA)[TP]')
        $dat = @{}
        foreach ($n in $names) { $dat[(Get-NormalizedGameKey $n)] = [pscustomobject]@{ ProfileCode = 'MIKE'; OriginalName = $n; Executable = 'game.exe' } }

        $previewFx = New-Fix41Fixture
        foreach ($n in $names) { [void](New-Fix41GameZip -Fixture $previewFx -Name $n) }
        $preview = Invoke-Fix41AutoSync -Fixture $previewFx -DryRun $true -DatIndex $dat
        $preview.WouldSync | Should -Be 1
        $preview.UnsafePathSkipped | Should -Be 1

        $script:TpmOwnedLayout = $null
        $fx = New-Fix41Fixture
        foreach ($n in $names) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }
        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 1
        @(Get-ChildItem -LiteralPath $fx.Games -Directory).Count | Should -Be 1
    }

    It 'creates a folder for each of two different games whose names read the same without the year and tags, in preview and for real' {
        # Mutation: claim the lossy normalized name instead of the profile code (Get-TpmAutoSyncClaimKeys) -> the second game is refused.
        # Mutation: drop the Alternates lookup in Get-DatEntryForZipName -> the second ZIP is given the first game's profile code.
        $a = 'Oscar Game (2004)[Taito Type X][TP]'
        $b = 'Oscar Game (2011)[Taito NESICAxLive][TP]'
        $alternates = New-Object System.Collections.Generic.List[object]
        [void]$alternates.Add([pscustomobject]@{ ProfileCode = 'OSCARB'; OriginalName = $b; Executable = 'game.exe' })
        $dat = @{ (Get-NormalizedGameKey $a) = [pscustomobject]@{ ProfileCode = 'OSCARA'; OriginalName = $a; Executable = 'game.exe'; Alternates = $alternates } }

        $previewFx = New-Fix41Fixture
        foreach ($n in @($a, $b)) { [void](New-Fix41GameZip -Fixture $previewFx -Name $n) }
        $preview = Invoke-Fix41AutoSync -Fixture $previewFx -DryRun $true -DatIndex $dat
        $preview.WouldSync | Should -Be 2
        $preview.UnsafePathSkipped | Should -Be 0

        $script:TpmOwnedLayout = $null
        $fx = New-Fix41Fixture
        foreach ($n in @($a, $b)) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }
        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 2 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0
        @(Get-ChildItem -LiteralPath $fx.Games -Directory).Count | Should -Be 2
    }

    It 'the exact lookup gives each ZIP its own profile code' {
        $a = 'Oscar Game (2004)[Taito Type X][TP]'
        $b = 'Oscar Game (2011)[Taito NESICAxLive][TP]'
        $alternates = New-Object System.Collections.Generic.List[object]
        [void]$alternates.Add([pscustomobject]@{ ProfileCode = 'OSCARB'; OriginalName = $b })
        $dat = @{ (Get-NormalizedGameKey $a) = [pscustomobject]@{ ProfileCode = 'OSCARA'; OriginalName = $a; Alternates = $alternates } }
        (Get-DatEntryForZipName -RawZipName $a -DatIndex $dat).ProfileCode | Should -Be 'OSCARA'
        (Get-DatEntryForZipName -RawZipName $b -DatIndex $dat).ProfileCode | Should -Be 'OSCARB'
        (Get-DatEntryForZipName -RawZipName 'Oscar Game (2020)[Other][TP]' -DatIndex $dat).ProfileCode | Should -Be 'OSCARA'
    }

    It 'leaves a played game folder alone when the ZIP did not change' {
        # Mutation: remove the "-not $needsSync" skip in Invoke-AutoSync -> the folder is swapped for a fresh copy and the player's save and changed settings are gone.
        $fx = New-Fix41Fixture
        $name = 'November Game (1.00)[TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        $target = Join-Path $fx.Games $name
        (Invoke-Fix41AutoSync -Fixture $fx).Synced | Should -Be 1
        [IO.File]::WriteAllText((Join-Path $target 'save.dat'), 'my-save')
        [IO.File]::WriteAllText((Join-Path $target 'game.exe'), 'my-changed-settings')
        $digest = Get-Fix41TreeDigest $target

        $second = Invoke-Fix41AutoSync -Fixture $fx

        $second.UpToDate | Should -Be 1
        $second.Synced | Should -Be 0
        Get-Fix41TreeDigest $target | Should -Be $digest
    }
}

Describe 'Issue 441: a profile that points at another game folder does not make this game count as extracted' {
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'extracts Additional Gain into its own folder when its profile points at the original game folder' {
        # Mutation: remove the Test-TpmPathInOtherGameFolder checks (Resolve-RegisteredGameFolder and the registered-profile block of
        # Invoke-AutoSync) -> Additional Gain resolves to the original folder and is never extracted (Synced 0, no folder of its own).
        $fx = New-Fix41Fixture
        $base = 'Delta Bride (2009)(JPN)[Board A][TP]'
        $addOn = 'Delta Bride - Additional Gain (2011)(JPN)[Board B][TP]'
        # The two names are different games for the exact lookup (no prefix matching).
        (Get-NormalizedGameKey $base) | Should -Not -Be (Get-NormalizedGameKey $addOn)
        $dat = @{
            (Get-NormalizedGameKey $base) = [pscustomobject]@{ ProfileCode = 'DELTABRIDE'; OriginalName = $base; Executable = 'game.exe' }
            (Get-NormalizedGameKey $addOn) = [pscustomobject]@{ ProfileCode = 'DELTAADDON'; OriginalName = $addOn; Executable = 'game.exe' }
        }
        [void](New-Fix41GameZip -Fixture $fx -Name $base)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat).Synced | Should -Be 1
        $baseFolder = Join-Path $fx.Games $base
        $baseExe = Join-Path $baseFolder 'game.exe'
        [IO.File]::WriteAllText($baseExe, 'played')
        $baseDigest = Get-Fix41TreeDigest $baseFolder
        # TeknoParrot's own UI pointed the add-on profile at the original game's file.
        [IO.File]::WriteAllText((Join-Path $fx.Profiles 'DELTAADDON.xml'), ('<GameProfile><GamePath>' + $baseExe + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))
        [void](New-Fix41GameZip -Fixture $fx -Name $addOn)

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0
        @($result.SyncedNames) | Should -Be @($addOn)
        [IO.File]::ReadAllText((Join-Path (Join-Path $fx.Games $addOn) 'game.exe')) | Should -BeExactly ('exe of ' + $addOn)
        Get-Fix41TreeDigest $baseFolder | Should -Be $baseDigest
    }

    It 'still treats a profile that points at a hand-renamed folder as that game''s folder' {
        $fx = New-Fix41Fixture
        $name = 'Echo Game (1.00)[TP]'
        $dat = @{ (Get-NormalizedGameKey $name) = [pscustomobject]@{ ProfileCode = 'ECHO'; OriginalName = $name; Executable = 'game.exe' } }
        $renamed = Join-Path $fx.Games 'EchoShort'
        [void][IO.Directory]::CreateDirectory($renamed)
        [IO.File]::WriteAllText((Join-Path $renamed 'game.exe'), 'installed')
        [IO.File]::WriteAllText((Join-Path $fx.Profiles 'ECHO.xml'), ('<GameProfile><GamePath>' + (Join-Path $renamed 'game.exe') + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))

        Resolve-RegisteredGameFolder -rawZipName $name -datIndex $dat -userProfilesDir $fx.Profiles -InstallFolder $fx.Games | Should -Be $renamed
    }

    It 'Register Games points the add-on profile at its own folder and leaves the original game alone' {
        # Mutation: remove the Update-TpmProfileToOwnGameFolder pass in Register-GamesLegacy -> the add-on profile keeps pointing at the
        # original game's exe (it only counts as "already registered") and the GamePath assertion fails.
        $fx = New-Fix41Fixture
        $base = 'Delta Bride (2009)(JPN)[Board A][TP]'
        $addOn = 'Delta Bride - Additional Gain (2011)(JPN)[Board B][TP]'
        $dat = @{
            (Get-NormalizedGameKey $base) = [pscustomobject]@{ ProfileCode = 'DELTABRIDE'; OriginalName = $base; Executable = 'game.exe' }
            (Get-NormalizedGameKey $addOn) = [pscustomobject]@{ ProfileCode = 'DELTAADDON'; OriginalName = $addOn; Executable = 'game.exe' }
        }
        $templates = Join-Path $fx.Root 'GameProfiles'
        [void][IO.Directory]::CreateDirectory($templates)
        $utf8 = New-Object Text.UTF8Encoding($false)
        foreach ($code in @('DELTABRIDE', 'DELTAADDON')) {
            [IO.File]::WriteAllText((Join-Path $templates ($code + '.xml')), '<GameProfile><ExecutableName>game.exe</ExecutableName><GamePath /></GameProfile>', $utf8)
        }
        $profileIndex = @{ 'game.exe' = @(
            [pscustomobject]@{ Code = 'DELTABRIDE'; TemplatePath = (Join-Path $templates 'DELTABRIDE.xml'); ExeName = 'game.exe' },
            [pscustomobject]@{ Code = 'DELTAADDON'; TemplatePath = (Join-Path $templates 'DELTAADDON.xml'); ExeName = 'game.exe' }) }
        [void](New-Fix41GameZip -Fixture $fx -Name $base)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat).Synced | Should -Be 1
        $baseFolder = Join-Path $fx.Games $base
        $baseExe = Join-Path $baseFolder 'game.exe'
        # Both profiles exist and both point at the original game's exe (TeknoParrot's own UI did that for the add-on).
        foreach ($code in @('DELTABRIDE', 'DELTAADDON')) {
            [IO.File]::WriteAllText((Join-Path $fx.Profiles ($code + '.xml')), ('<GameProfile><ExecutableName>game.exe</ExecutableName><GamePath>' + $baseExe + '</GamePath></GameProfile>'), $utf8)
        }
        [void](New-Fix41GameZip -Fixture $fx -Name $addOn)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat).Synced | Should -Be 1
        $addOnExe = Join-Path (Join-Path $fx.Games $addOn) 'game.exe'
        $baseDigest = Get-Fix41TreeDigest $baseFolder
        $baseProfileHash = (Get-FileHash -LiteralPath (Join-Path $fx.Profiles 'DELTABRIDE.xml') -Algorithm SHA256).Hash

        $result = Register-Games -userProfilesDir $fx.Profiles -installFolder $fx.Games -profileIndex $profileIndex -gameProfilesDir $templates `
            -datIndex $dat -profileSet $null -DryRun $false -tpRootDir '' -subFolderMap @{}

        ([xml][IO.File]::ReadAllText((Join-Path $fx.Profiles 'DELTAADDON.xml'))).GameProfile.GamePath | Should -BeExactly $addOnExe -Because ($result | Out-String)
        $result.Backup | Should -Not -BeNullOrEmpty
        # The original game's folder, files and profile are untouched.
        Get-Fix41TreeDigest $baseFolder | Should -Be $baseDigest
        (Get-FileHash -LiteralPath (Join-Path $fx.Profiles 'DELTABRIDE.xml') -Algorithm SHA256).Hash | Should -Be $baseProfileHash
        # The result screen names the re-point in one plain sentence; the old and new paths are under Details.
        $repointed = @($result.TechnicalDetails.MutationRecords.Repointed)
        $repointed.Count | Should -Be 1
        $recap = Get-TpmRegistrationRecap -NewlyRegistered 0 -Repointed $repointed
        $recap.Done | Should -Contain 'Pointed Delta Bride - Additional Gain at its own folder.'
        (@($recap.DetailBlocks | ForEach-Object { $_.Lines }) -join "`n") | Should -Match ([regex]::Escape($baseExe + ', now ' + $addOnExe))
    }

    It 'Register Games says so when the pointed profile loses a second game file that is not in its own folder' {
        # Mutation: drop SecondFileMissing from the Repointed record or its recap line -> a two-program game stops starting after the repoint and the result screen says all is well.
        $fx = New-Fix41Fixture
        $base = 'Delta Bride (2009)(JPN)[Board A][TP]'
        $addOn = 'Delta Bride - Additional Gain (2011)(JPN)[Board B][TP]'
        $dat = @{
            (Get-NormalizedGameKey $base) = [pscustomobject]@{ ProfileCode = 'DELTABRIDE'; OriginalName = $base; Executable = 'game.exe' }
            (Get-NormalizedGameKey $addOn) = [pscustomobject]@{ ProfileCode = 'DELTAADDON'; OriginalName = $addOn; Executable = 'game.exe' }
        }
        $templates = Join-Path $fx.Root 'GameProfiles'
        [void][IO.Directory]::CreateDirectory($templates)
        $utf8 = New-Object Text.UTF8Encoding($false)
        foreach ($code in @('DELTABRIDE', 'DELTAADDON')) {
            [IO.File]::WriteAllText((Join-Path $templates ($code + '.xml')), '<GameProfile><ExecutableName>game.exe</ExecutableName><GamePath /></GameProfile>', $utf8)
        }
        $profileIndex = @{ 'game.exe' = @(
            [pscustomobject]@{ Code = 'DELTABRIDE'; TemplatePath = (Join-Path $templates 'DELTABRIDE.xml'); ExeName = 'game.exe' },
            [pscustomobject]@{ Code = 'DELTAADDON'; TemplatePath = (Join-Path $templates 'DELTAADDON.xml'); ExeName = 'game.exe' }) }
        [void](New-Fix41GameZip -Fixture $fx -Name $base)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat).Synced | Should -Be 1
        $baseFolder = Join-Path $fx.Games $base
        $baseExe = Join-Path $baseFolder 'game.exe'
        $baseCompanion = Join-Path $baseFolder 'amdaemon.exe'
        [IO.File]::WriteAllText($baseCompanion, 'companion of the original game', $utf8)
        # Both profiles need a second program and both point at the original game's two files (TeknoParrot's own UI did that for the add-on).
        $twoFiles = '<HasTwoExecutables>true</HasTwoExecutables><ExecutableName>game.exe</ExecutableName><ExecutableName2>amdaemon.exe</ExecutableName2><GamePath>' + $baseExe + '</GamePath><GamePath2>' + $baseCompanion + '</GamePath2>'
        foreach ($code in @('DELTABRIDE', 'DELTAADDON')) {
            [IO.File]::WriteAllText((Join-Path $fx.Profiles ($code + '.xml')), ('<GameProfile>' + $twoFiles + '</GameProfile>'), $utf8)
        }
        [void](New-Fix41GameZip -Fixture $fx -Name $addOn)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat).Synced | Should -Be 1
        $addOnExe = Join-Path (Join-Path $fx.Games $addOn) 'game.exe'

        $result = Register-Games -userProfilesDir $fx.Profiles -installFolder $fx.Games -profileIndex $profileIndex -gameProfilesDir $templates `
            -datIndex $dat -profileSet $null -DryRun $false -tpRootDir '' -subFolderMap @{}

        $saved = [xml][IO.File]::ReadAllText((Join-Path $fx.Profiles 'DELTAADDON.xml'))
        $saved.GameProfile.GamePath | Should -BeExactly $addOnExe -Because ($result | Out-String)
        [string]$saved.GameProfile.GamePath2 | Should -BeExactly ''
        $repointed = @($result.TechnicalDetails.MutationRecords.Repointed)
        $repointed.Count | Should -Be 1
        $repointed[0].SecondFileMissing | Should -BeTrue
        $recap = Get-TpmRegistrationRecap -NewlyRegistered 0 -Repointed $repointed
        $recap.Status | Should -BeExactly 'Attention'
        $recap.Needs | Should -Contain 'Delta Bride - Additional Gain needs a second game file, but none was found in its new folder, so that setting was cleared. Open its settings in TeknoParrotUI and choose the second game file. The log has the old one.'
    }

    It 'words the missing second game file for one game, a preview and several games, and says nothing when it was found' {
        $missing = [pscustomobject]@{ Code = 'A'; Game = 'Delta Bride - Additional Gain'; OldPath = 'old'; NewPath = 'new'; BackupPath = ''; SecondFileMissing = $true }
        $found = [pscustomobject]@{ Code = 'B'; Game = 'Other Game'; OldPath = 'old'; NewPath = 'new'; BackupPath = ''; SecondFileMissing = $false }
        $one = Get-TpmRegistrationRecap -Repointed @($missing, $found)
        $one.Needs | Should -HaveCount 1
        $one.Needs[0] | Should -Match '^Delta Bride - Additional Gain needs a second game file, but none was found in its new folder, so that setting was cleared\. '
        (Get-TpmRegistrationRecap -Preview $true -Repointed @($missing)).Needs[0] | Should -Match 'so that setting would be cleared\. '
        $many = @(1..4 | ForEach-Object { [pscustomobject]@{ Code = "C$_"; Game = "Game $_"; OldPath = 'old'; NewPath = 'new'; BackupPath = ''; SecondFileMissing = $true } })
        (Get-TpmRegistrationRecap -Repointed $many).Needs[0] | Should -Match '^4 games need a second game file, but none was found in their new folders, so those settings were cleared: '
        (Get-TpmRegistrationRecap -Repointed @($found)).Status | Should -BeExactly 'Ok'
    }

    It 'tells the user in one plain sentence which games were pointed at their own folder, and what to do when that was not verified' {
        # Mutation: drop the Repointed/RepointFailed text from Get-TpmRegistrationRecap, or say "nothing was changed" for a write that could not be proven undone.
        $moved = [pscustomobject]@{ Code = 'A'; Game = 'Delta Bride - Additional Gain'; OldPath = 'C:\G\Delta Bride\game.exe'; NewPath = 'C:\G\Delta Bride - Additional Gain\game.exe'; BackupPath = 'C:\Saved\Run1' }
        $recap = Get-TpmRegistrationRecap -NewlyRegistered 0 -Repointed @($moved)
        $recap.Done | Should -Contain 'Pointed Delta Bride - Additional Gain at its own folder.'
        $recap.Status | Should -BeExactly 'Ok'
        $details = (@($recap.DetailBlocks | ForEach-Object { $_.Lines }) -join "`n")
        $details | Should -Match ([regex]::Escape('Delta Bride - Additional Gain: was C:\G\Delta Bride\game.exe, now C:\G\Delta Bride - Additional Gain\game.exe'))
        $details | Should -Match ([regex]::Escape('Saved copy of your profiles before the change: C:\Saved\Run1'))

        $many = @(1..5 | ForEach-Object { [pscustomobject]@{ Code = "C$_"; Game = "Game $_"; OldPath = 'old'; NewPath = 'new'; BackupPath = '' } })
        (Get-TpmRegistrationRecap -Repointed $many).Done | Should -Contain 'Pointed 5 games at their own folders: Game 1, Game 2, Game 3 and 2 more.'

        $unchanged = [pscustomobject]@{ Code = 'A'; Game = 'Delta Bride - Additional Gain'; WriteAttempted = $false; Reason = 'PROFILE_REPOINT_NOT_VERIFIED' }
        $notVerified = Get-TpmRegistrationRecap -RepointFailed @($unchanged)
        $notVerified.Status | Should -BeExactly 'Attention'
        $notVerified.Needs | Should -Contain 'Could not point Delta Bride - Additional Gain at its own folder. Nothing was changed for that game. Close TeknoParrotUI, then choose Register only again. The log has the reason.'
        $unsure = [pscustomobject]@{ Code = 'A'; Game = 'Delta Bride - Additional Gain'; WriteAttempted = $true; Reason = 'PROFILE_REPOINT_NOT_VERIFIED' }
        (@((Get-TpmRegistrationRecap -RepointFailed @($unsure)).Needs) -join ' ') | Should -Not -Match 'Nothing was changed'
    }
}

Describe 'Issue 441: two games that share a name start are both unpacked, and a failed unpack says why' {
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'unpacks the Additional Gain folder when the EXAMU folder of the same game is there too' {
        # Mutation: refuse or fail a folder whose name has " - " in it or whose name starts like another folder -> Synced 1, Failed 1.
        $fx = New-Fix41Fixture
        $examu = 'Daemon Bride (2009)(JPN)[EXAMU eX-BOARD][TP]'
        $gain = 'Daemon Bride - Additional Gain (2011)(JPN)[Taito NESiCAxLive][TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $examu)
        [void](New-Fix41GameZip -Fixture $fx -Name $gain)

        $run = Invoke-Fix41AutoSync -Fixture $fx

        $run.Synced | Should -Be 2 -Because (Get-Fix41Diagnostic $run)
        $run.Failed | Should -Be 0
        Test-Path -LiteralPath (Join-Path $fx.Games ($examu + '\game.exe')) -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fx.Games ($gain + '\game.exe')) -PathType Leaf | Should -BeTrue
    }

    It 'writes the real reason to the log and tells the user which game could not be unpacked' {
        # Mutation: drop the log line or the failure note in Invoke-AutoSync -> the user sees only a failed count and nothing says why.
        $fx = New-Fix41Fixture
        $name = 'Daemon Bride - Additional Gain (2011)(JPN)[Taito NESiCAxLive][TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $name)
        Mock Expand-ZipFileSafe { throw 'injected unpack failure' }

        $run = Invoke-Fix41AutoSync -Fixture $fx

        $run.Failed | Should -Be 1 -Because (Get-Fix41Diagnostic $run)
        @($run.FailedNames) | Should -Contain $name
        @($run.RefusedNames).Count | Should -Be 0
        $note = @($run.FailureNotes)[0]
        $note | Should -Match ([regex]::Escape($name))
        $note | Should -Match 'could not be unpacked'
        $note | Should -Match 'run AutoSync again'
        [IO.File]::ReadAllText($script:logPath) | Should -Match ('could not finish .*Additional Gain.*STAGING_FAILED.*injected unpack failure')
    }

    It 'does not name a supplementary ZIP that was refused for not matching the list as a ZIP that could not be unpacked' {
        # Mutation: add the refused ZIP to FailedNames again -> the end screen names it under "could not be unpacked" next to the ZIP that really failed.
        $fx = New-Fix41Fixture
        $refused = 'Supplement Game (1.00)[TP]'
        $broken = 'Daemon Bride - Additional Gain (2011)(JPN)[Taito NESiCAxLive][TP]'
        [void](New-Fix41GameZip -Fixture $fx -Name $refused)
        [void](New-Fix41GameZip -Fixture $fx -Name $broken)
        # The list describes a game file this ZIP does not hold; the other ZIP is not on the list, so it is unpacked (and that unpack fails).
        $script:TpmSuppLaunchFiles = @{ $refused = [pscustomobject]@{ Name = 'listed.exe'; Size = '3'; Crc = ''; Md5 = ''; Sha1 = 'aa'; Sha256 = '' } }
        Mock Expand-ZipFileSafe { throw 'injected unpack failure' }

        try { $run = Invoke-Fix41AutoSync -Fixture $fx } finally { $script:TpmSuppLaunchFiles = $null }

        $run.Failed | Should -Be 1 -Because (Get-Fix41Diagnostic $run)
        @($run.FailedNames) | Should -Be @($broken)
        $refusedNotes = @($run.FailureNotes | Where-Object { $_.Contains($refused) })
        $refusedNotes.Count | Should -Be 1
        $refusedNotes[0] | Should -Match 'is not the exact version the supplementary list describes'
        Test-Path -LiteralPath (Join-Path $fx.Games $refused) | Should -BeFalse
    }

    It 'refuses an existing game folder that is a link on purpose instead of counting a failed unpack' {
        # Mutation: remove the path-safety check for an existing game folder in Invoke-AutoSync -> the transaction refuses it later and the run counts a failed unpack ("Check that the ZIP opens ...").
        $fx = New-Fix41Fixture
        $name = 'Linked Game (1.00)[TP]'
        $real = Join-Path $fx.Root 'RealGameFolder'
        [void][IO.Directory]::CreateDirectory($real)
        [IO.File]::WriteAllText((Join-Path $real 'game.exe'), 'old exe')
        $link = Join-Path $fx.Games $name
        $made = & cmd.exe /d /c ('mklink /J "{0}" "{1}"' -f $link, $real) 2>&1
        if ($LASTEXITCODE -ne 0 -or -not [IO.Directory]::Exists($link)) { Set-ItResult -Skipped -Because ('a junction could not be created here: ' + ($made -join ' ')); return }
        try {
            [void](New-Fix41GameZip -Fixture $fx -Name $name)

            $run = Invoke-Fix41AutoSync -Fixture $fx

            $run.Failed | Should -Be 0 -Because (Get-Fix41Diagnostic $run)
            $run.UnsafePathSkipped | Should -Be 1
            @($run.RefusedNames) | Should -Be @($name)
            @($run.FailedNames).Count | Should -Be 0
            [IO.File]::ReadAllText((Join-Path $real 'game.exe')) | Should -BeExactly 'old exe'
            @(Get-ChildItem -LiteralPath $real -Force).Count | Should -Be 1
            @(Get-Fix41Residue $fx).Count | Should -Be 0
            $refusal = @(([IO.File]::ReadAllText($script:logPath) -split "`r?`n") | Where-Object { $_.Contains('AutoSync: refused unproven extraction root for ') -and $_.Contains($name) })
            $refusal.Count | Should -Be 1
            $refusal[0].EndsWith('the install folder or the game folder failed the path safety check') | Should -BeTrue
        } finally { [IO.Directory]::Delete($link) }
    }
}

Describe 'Two games that read the same without year and tags are both unpacked' {
    BeforeAll {
        $script:QrA = 'Quebec Racing (2008)[Alpha Board][TP]'
        $script:QrB = 'Quebec Racing (2010)[Beta Board][TP]'
        $alternates = New-Object System.Collections.Generic.List[object]
        [void]$alternates.Add([pscustomobject]@{ ProfileCode = 'QRB'; OriginalName = $script:QrB; Executable = 'game.exe' })
        $script:QrDat = @{ (Get-NormalizedGameKey $script:QrA) = [pscustomobject]@{ ProfileCode = 'QRA'; OriginalName = $script:QrA; Executable = 'game.exe'; Alternates = $alternates } }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'gives the second game its own folder and leaves the first game alone' {
        # Mutation: drop the other-game check in Resolve-ExtractedGameFolder -> the second ZIP is aimed at the first game's folder and is not unpacked into its own.
        $fx = New-Fix41Fixture
        [void](New-Fix41GameZip -Fixture $fx -Name $script:QrA)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $script:QrDat).Synced | Should -Be 1
        $folderA = Join-Path $fx.Games $script:QrA
        $digestA = Get-Fix41TreeDigest $folderA
        [void](New-Fix41GameZip -Fixture $fx -Name $script:QrB)

        $preview = Invoke-Fix41AutoSync -Fixture $fx -DryRun $true -DatIndex $script:QrDat
        $preview.WouldSync | Should -Be 1
        $run = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $script:QrDat

        $run.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $run)
        $run.UnsafePathSkipped | Should -Be 0
        [IO.File]::ReadAllText((Join-Path $fx.Games ($script:QrB + '\game.exe'))) | Should -BeExactly ('exe of ' + $script:QrB)
        Get-Fix41TreeDigest $folderA | Should -Be $digestA
    }

    It 'does not treat a saved folder of the other game as proof that this ZIP was unpacked' {
        # Mutation: trust the saved LocalPath without the other-game check in Invoke-AutoSync -> the second ZIP is skipped or aimed at the first game's folder.
        $fx = New-Fix41Fixture
        [void](New-Fix41GameZip -Fixture $fx -Name $script:QrA)
        (Invoke-Fix41AutoSync -Fixture $fx -DatIndex $script:QrDat).Synced | Should -Be 1
        $folderA = Join-Path $fx.Games $script:QrA
        $digestA = Get-Fix41TreeDigest $folderA
        $zipB = New-Fix41GameZip -Fixture $fx -Name $script:QrB
        # A saved record for the second ZIP that names the first game's folder, with the ZIP's own size and time.
        $state = Get-Content -LiteralPath $fx.SyncState -Raw | ConvertFrom-Json
        $entry = $state.($script:QrA) | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $entry.NasSize = [int64](Get-Item -LiteralPath $zipB).Length
        $entry.NasLastModified = (Get-Item -LiteralPath $zipB).LastWriteTimeUtc.ToString('o')
        $state | Add-Member -NotePropertyName $script:QrB -NotePropertyValue $entry
        [IO.File]::WriteAllText($fx.SyncState, ($state | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))

        $run = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $script:QrDat

        $run.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $run)
        Test-Path -LiteralPath (Join-Path $fx.Games ($script:QrB + '\game.exe')) -PathType Leaf | Should -BeTrue
        Get-Fix41TreeDigest $folderA | Should -Be $digestA
        [IO.File]::ReadAllText($script:logPath) | Should -Match 'saved folder for .*Beta Board.* belongs to another game'
    }
}

Describe 'R94Z: a different edition of a game gets its own folder, and a failed unpack names the game and the difference' {
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
        $script:TpmRegistrationLedgerStopLatch = $null
    }

    It 'unpacks an edition whose profile code reads like the original game name, in preview and for real' {
        # Mutation: claim the normalized profile code again (Get-TpmAutoSyncClaimKeys) -> the edition is refused as "another ZIP in this run already created a new folder".
        $original = 'Echo Bunko - Climax (1.30.01)(2014-12-15)[Sega RingEdge 2,APM2][TP]'
        $ignition = 'Echo Bunko - Climax Ignition (2.32.00)(2015)[Sega RingEdge 2,APM2][TP]'
        $edition = 'Echo Bunko - Climax (APM3 Edition)(2.32)(2021)[Sega ALLS][TP]'
        $dat = @{}
        $dat[(Get-NormalizedGameKey $original)] = [pscustomobject]@{ ProfileCode = 'EchoClimax'; OriginalName = $original; Executable = 'game.exe' }
        $dat[(Get-NormalizedGameKey $ignition)] = [pscustomobject]@{ ProfileCode = 'EchoClimaxIgnition'; OriginalName = $ignition; Executable = 'game.exe' }
        $dat[(Get-NormalizedGameKey $edition)] = [pscustomobject]@{ ProfileCode = 'EchoBunkoClimax'; OriginalName = $edition; Executable = 'game.exe' }
        # The setup that failed for a tester: the edition's profile code normalizes to the original game's name.
        (Get-NormalizedGameKey 'EchoBunkoClimax') | Should -Be (Get-NormalizedGameKey $original)

        $previewFx = New-Fix41Fixture
        foreach ($n in @($original, $ignition, $edition)) { [void](New-Fix41GameZip -Fixture $previewFx -Name $n) }
        $preview = Invoke-Fix41AutoSync -Fixture $previewFx -DryRun $true -DatIndex $dat
        $preview.WouldSync | Should -Be 3
        $preview.UnsafePathSkipped | Should -Be 0

        $script:TpmOwnedLayout = $null
        $fx = New-Fix41Fixture
        foreach ($n in @($original, $ignition, $edition)) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }
        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 3 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0
        foreach ($n in @($original, $ignition, $edition)) {
            [IO.File]::ReadAllText((Join-Path $fx.Games ($n + '\game.exe'))) | Should -BeExactly ('exe of ' + $n)
        }
    }

    It 'still refuses a second ZIP of the very same game in one run' {
        # Mutation: claim nothing for a game the list names -> both ZIPs of one game create a folder.
        $a = 'Echo Bunko - Climax (1.30.01)(2014-12-15)[Sega RingEdge 2,APM2][TP]'
        $b = 'Echo Bunko - Climax (1.31.00)(2015-02-01)[Sega RingEdge 2,APM2][TP]'
        $dat = @{}
        foreach ($n in @($a, $b)) { $dat[(Get-NormalizedGameKey $n)] = [pscustomobject]@{ ProfileCode = 'EchoClimax'; OriginalName = $n; Executable = 'game.exe' } }
        $fx = New-Fix41Fixture
        foreach ($n in @($a, $b)) { [void](New-Fix41GameZip -Fixture $fx -Name $n) }

        $result = Invoke-Fix41AutoSync -Fixture $fx -DatIndex $dat

        $result.Synced | Should -Be 1 -Because (Get-Fix41Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 1
        @($result.RefusedNames) | Should -Contain $b
        @($result.FailedNames) | Should -Not -Contain $b
        # The log keeps the full technical reason for the refusal (the screen says it in plain words).
        $refusalLines = @(([IO.File]::ReadAllText($script:logPath) -split "`r?`n") | Where-Object { $_.Contains('AutoSync: refused unproven extraction root for ') -and $_.Contains($b) })
        $refusalLines.Count | Should -BeGreaterThan 0
        $refusalLines[-1].EndsWith('no existing folder or profile identity confirms the extraction root and no new folder can be created: another ZIP in this run already created a new folder for the same game') | Should -BeTrue
        @(Get-ChildItem -LiteralPath $fx.Games -Directory).Count | Should -Be 1
    }

    It 'names the first difference in the log when the unpacked files do not match the ZIP, and rolls nothing into the game folder' {
        # Mutation: drop the difference text from the staging error -> the log only says the folder "did not match" with no file named.
        $fx = New-Fix41Fixture
        $name = 'Echo Racing USA (2017-12-21)[Sega PC][TP]'
        $zip = New-Fix41GameZip -Fixture $fx -Name $name
        Mock Expand-ZipFileSafe {
            # Stands in for a scanner that cuts a file short while it is unpacked: the checksums are the ZIP's, the file on disk is not.
            $archive = [IO.Compression.ZipFile]::OpenRead($ZipPath)
            try {
                foreach ($entry in $archive.Entries) {
                    $target = Join-Path $DestDir ($entry.FullName.Replace('/', '\'))
                    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
                    $reader = New-Object IO.BinaryReader($entry.Open())
                    try { $bytes = $reader.ReadBytes([int]$entry.Length) } finally { $reader.Dispose() }
                    $sha = [Security.Cryptography.SHA256]::Create()
                    try { $EntryHashes[$entry.FullName.Replace('/', '\').ToLowerInvariant()] = (-join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') })).ToUpperInvariant() } finally { $sha.Dispose() }
                    [IO.File]::WriteAllBytes($target, [byte[]]($bytes | Select-Object -First ($bytes.Length - 2)))
                }
            } finally { $archive.Dispose() }
        }

        $run = Invoke-Fix41AutoSync -Fixture $fx

        $run.Failed | Should -Be 1 -Because (Get-Fix41Diagnostic $run)
        @($run.FailedNames) | Should -Contain $name
        [IO.File]::ReadAllText($script:logPath) | Should -Match "did not match the complete ZIP inventory \('(game\.exe|data\\level\.bin)' differs from the ZIP \(\d+ bytes expected, \d+ found\)\)" -Because (Get-Fix41Diagnostic $run)
        Test-Path -LiteralPath (Join-Path $fx.Games $name) | Should -BeFalse
    }

    It 'reports a missing file, an extra file and an unreadable folder in plain words' {
        $inventory = [pscustomobject]@{ Entries = @(
            [pscustomobject]@{ RelativePath = 'a.bin'; IsDirectory = $false; Length = [int64]3; Sha256 = 'AA' },
            [pscustomobject]@{ RelativePath = 'b.bin'; IsDirectory = $false; Length = [int64]3; Sha256 = 'BB' }) }
        $manifest = { param($items) [pscustomobject]@{ Readable = $true; Exists = $true; IsDirectory = $true; Error = $null; Items = $items } }
        $a = [pscustomobject]@{ RelativePath = 'a.bin'; IsDirectory = $false; Length = [int64]3; Sha256 = 'AA' }
        $c = [pscustomobject]@{ RelativePath = 'c.bin'; IsDirectory = $false; Length = [int64]3; Sha256 = 'CC' }
        $difference = ''
        (Test-TpmDirectoryAgainstZipInventory -Manifest (& $manifest @($a, $c)) -Inventory $inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Match "missing: 'b\.bin'"
        (Test-TpmDirectoryAgainstZipInventory -Manifest (& $manifest @($a)) -Inventory $inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Match "ZIP lists 2 items and the folder has 1; missing: 'b\.bin'"
        $unreadable = [pscustomobject]@{ Readable = $false; Exists = $true; IsDirectory = $true; Error = 'Access to the path is denied.'; Items = @() }
        (Test-TpmDirectoryAgainstZipInventory -Manifest $unreadable -Inventory $inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Match 'could not be read completely: Access to the path is denied'
    }
}
