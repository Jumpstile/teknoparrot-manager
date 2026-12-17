#Requires -Module Pester

# Issue 637 (and 514): a game with two identical folders, one the profile uses and one the saved sync state names. AutoSync asks the
# player which one to use, never changes the other, and counts games it did not pick apart from refusals. Disposable folders under $TestDrive only.
BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX637 bootstrap could not parse the production script.' }
    $script:F637Ast = $ast
    $functionFile = Join-Path $TestDrive 'fix637-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
    # Exactly one TpmProgress per session: an earlier test file can leave its own copy (from a removed $TestDrive)
    # loaded, so the first real extraction here would start from that foreign module state.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    Mock Get-TpmResetRestoreLineWidth { 240 }   # Write-TpmText wraps at the window width; these screens are checked unwrapped, as before
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ScriptVersion = '1.0'
    $script:ReleaseCandidateLabel = 'RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:PostgresRecoveryStatus = $null
    $script:PostgresRecoveryResumeState = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'fix637-autosync.log'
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
    function New-Fix637Fixture {
        $root = Join-Path $TestDrive ('f637-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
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

    function New-Fix637Zip {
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

    function Invoke-Fix637AutoSync {
        param($Fixture, [bool]$DryRun = $false, [bool]$RetroBat = $false, [hashtable]$DatIndex = @{})
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -retroBat $RetroBat -datIndex $DatIndex -userProfilesDir $Fixture.Profiles)
    }

    function Get-Fix637TreeDigest {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '<absent>' }
        $prefix = [IO.Path]::GetFullPath($Path).TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $relative = $_.FullName.Substring($prefix.Length)
            if ($_.PSIsContainer) { $relative + '|dir' } else { $relative + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n")
    }

    function Get-Fix637Residue {
        param($Fixture)
        return @(Get-ChildItem -LiteralPath $Fixture.Root -Force -Filter '.tpm-autosync-*') +
            @(Get-ChildItem -LiteralPath $Fixture.Games -Force -Filter '*.extracting')
    }

    function Get-Fix637LedgerUnit {
        param($Fixture, [string]$SourceName)
        $read = Read-TpmRegistrationLedger -Path $Fixture.Ledger
        if ($read.Status -ne 'Ok') { throw ('Ledger was {0}' -f $read.Status) }
        $units = @(@($read.Document.Operations)[-1].Units)
        return @($units | Where-Object { [string]$_.Folder -eq $SourceName })[0]
    }

    # Result detail for -Because: shows which refusal or transaction failure produced an unexpected count or
    # outcome. Never throws, so a missing property cannot hide the real result.
    function Get-Fix637Diagnostic {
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
    # Two copies of the same game. Games\Golf Game (1.0)[TP] (folder 2) is what the saved sync state names; Games\Golf Old Name (folder 1) is where the profile's game file is.
    function New-Fix637Golf {
        param($Fixture, [string]$ZipName = 'Golf Game (1.0)[TP]')
        $entries = [ordered]@{ 'game.exe' = 'exe bytes'; 'data/level.bin' = 'level bytes'; 'readme.txt' = 'hello' }
        New-Fix637Zip -Path (Join-Path $Fixture.Zips ($ZipName + '.zip')) -Entries $entries
        $folder2 = Join-Path $Fixture.Games $ZipName
        $folder1 = Join-Path $Fixture.Games 'Golf Old Name'
        foreach ($folder in @($folder1, $folder2)) {
            foreach ($name in $entries.Keys) {
                $path = Join-Path $folder ($name -replace '/', '\')
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
                [IO.File]::WriteAllText($path, [string]$entries[$name])
            }
        }
        $dat = @{ (Get-NormalizedGameKey $ZipName) = [pscustomobject]@{ ProfileCode = 'GOLF'; OriginalName = $ZipName; Executable = 'game.exe' } }
        # First run, no profile yet: AutoSync saves folder 2 in its sync state.
        $first = Invoke-Fix637AutoSync -Fixture $Fixture -DatIndex $dat
        if ($first.Failed -ne 0 -or $first.UnsafePathSkipped -ne 0) { throw ('fixture setup failed: ' + (Get-Fix637Diagnostic $first)) }
        $profile = Join-Path $Fixture.Profiles 'GOLF.xml'
        [IO.File]::WriteAllText($profile, ('<GameProfile><GamePath>' + (Join-Path $folder1 'game.exe') + '</GamePath></GameProfile>'), (New-Object Text.UTF8Encoding($false)))
        return [pscustomobject]@{ Folder1 = $folder1; Folder2 = $folder2; Dat = $dat; Name = $ZipName; Profile = $profile }
    }
    function Invoke-Fix637Choice {
        param($Fixture, $Golf, [hashtable]$Choice, [bool]$DryRun = $false)
        return (Invoke-AutoSync -zipSource $Fixture.Zips -installFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -DryRun $DryRun -datIndex $Golf.Dat -userProfilesDir $Fixture.Profiles -FolderChoice $Choice)
    }

    # What the top-level AutoSync code does after its summary: the folder choice step. Each It mocks the player's answer.
    function Invoke-Fix637ChoiceStep {
        param($Fixture, $Sync, $SyncSupp = $null, [string]$ZipSource = '', [string]$ZipSourceSupplementary = '', [hashtable]$DatIndex = @{}, [bool]$DryRun = $false, [switch]$Unattended)
        if (-not $ZipSource) { $ZipSource = $Fixture.Zips }
        Invoke-TpmAutoSyncFolderChoices -sync $Sync -syncSupp $SyncSupp -zipSource $ZipSource -zipSourceSupplementary $ZipSourceSupplementary `
            -dryRunActive $DryRun -Unattended:$Unattended -gamesInstallFolder $Fixture.Games -syncStatePath $Fixture.SyncState `
            -noSyncList @() -autoSyncTargetGames @() -retroBat $false -datIndex $DatIndex -userProfilesDir $Fixture.Profiles `
            -autoSyncRebuildInvalidState $false -autoSyncInvalidStateCopy ''
    }
}

AfterAll {
    $script:TpmOwnedLayout = $null
    $script:TpmRegistrationLedger = $null
    $script:TpmRegistrationLedgerStopLatch = $null
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $script:TpmProgressModuleImported = $false
    $script:TpmProgressModuleLoadedPath = ''
}

Describe 'AutoSync with a game that has two folders (issue 637)' {
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
    }

    It 'refuses without a choice, names the two folders, and counts it once as a conflict, not as skipped' {
        # Mutation: put "$skipped++" back on the refusal -> Skipped is 1.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $result = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}
        $result.Synced | Should -Be 0
        $result.Skipped | Should -Be 0 -Because (Get-Fix637Diagnostic $result)
        @($result.FolderConflicts).Count | Should -Be 1
        $result.FolderConflicts[0].Name | Should -Be $golf.Name
        $result.FolderConflicts[0].ProfileFolder | Should -Be $golf.Folder1
        $result.FolderConflicts[0].SavedFolder | Should -Be $golf.Folder2
        $result.FolderConflicts[0].UsedByTeknoParrot | Should -BeTrue
    }

    It 'choosing folder 1 (the profile folder) checks only folder 1, repairs the saved state to it and leaves folder 2 byte-identical' {
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $before2 = Get-Fix637TreeDigest $golf.Folder2
        $result = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{ $golf.Name = $golf.Folder1 }
        $result.Failed | Should -Be 0 -Because (Get-Fix637Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-Fix637Diagnostic $result)
        @($result.FolderConflicts).Count | Should -Be 0
        Get-Fix637TreeDigest $golf.Folder2 | Should -Be $before2
        $state = Get-Content -LiteralPath $fx.SyncState -Raw | ConvertFrom-Json
        $state.($golf.Name).LocalPath | Should -Be $golf.Folder1
        # The choice sticks: the next run does not ask again.
        @((Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}).FolderConflicts).Count | Should -Be 0
    }

    It 'choosing folder 2 works on folder 2 only: folder 1 stays byte-identical and the profile still points at folder 1 (TeknoParrot keeps using folder 1)' {
        # This is the proven outcome for "choose 2": AutoSync checks folder 2; it never writes the profile, so the game path does not move.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $before1 = Get-Fix637TreeDigest $golf.Folder1
        $profileBefore = (Get-FileHash -LiteralPath $golf.Profile -Algorithm SHA256).Hash
        $result = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{ $golf.Name = $golf.Folder2 }
        $result.Failed | Should -Be 0 -Because (Get-Fix637Diagnostic $result)
        $result.UnsafePathSkipped | Should -Be 0 -Because (Get-Fix637Diagnostic $result)
        Get-Fix637TreeDigest $golf.Folder1 | Should -Be $before1
        (Get-FileHash -LiteralPath $golf.Profile -Algorithm SHA256).Hash | Should -Be $profileBefore
        ([xml](Get-Content -LiteralPath $golf.Profile -Raw)).GameProfile.GamePath | Should -Be (Join-Path $golf.Folder1 'game.exe')
    }

    It 'ignores a chosen path that is neither of the two folders: the refusal stays and nothing is written' {
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $other = Join-Path $fx.Games 'Some Other Folder'
        [void][IO.Directory]::CreateDirectory($other)
        $before1 = Get-Fix637TreeDigest $golf.Folder1
        $before2 = Get-Fix637TreeDigest $golf.Folder2
        $stateBefore = [IO.File]::ReadAllText($fx.SyncState)
        $result = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{ $golf.Name = $other }
        $result.UnsafePathSkipped | Should -Be 1
        @($result.RefusedNames) | Should -Contain $golf.Name
        Get-Fix637TreeDigest $golf.Folder1 | Should -Be $before1
        Get-Fix637TreeDigest $golf.Folder2 | Should -Be $before2
        [IO.File]::ReadAllText($fx.SyncState) | Should -BeExactly $stateBefore
    }

    It 'a preview lists the conflict and writes nothing' {
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $before = (Get-Fix637TreeDigest $fx.Games)
        $result = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{} -DryRun $true
        @($result.FolderConflicts).Count | Should -Be 1
        Get-Fix637TreeDigest $fx.Games | Should -Be $before
    }

    It 'prints "Not picked" for games left out of the picked list and does not count them as skipped (325 not picked, 1 conflict)' {
        # Mutation: count not-picked games with $skipped++ -> Skipped is 325.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        foreach ($n in 1..325) { New-Fix637Zip -Path (Join-Path $fx.Zips ('Other Game {0:D3}.zip' -f $n)) -Entries ([ordered]@{ 'a.txt' = 'x' }) }
        $picked = Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -onlySync @($golf.Name) -datIndex $golf.Dat -userProfilesDir $fx.Profiles
        $picked.NotPicked | Should -Be 325
        $picked.Skipped | Should -Be 0
        @($picked.FolderConflicts).Count | Should -Be 1
    }
}

Describe 'The folder choice screen (issue 637)' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
    }

    It 'compares two copies as Same, and as Different when one file differs or is missing' {
        $a = Join-Path $TestDrive ('cmpA-' + [guid]::NewGuid().ToString('N'))
        $b = Join-Path $TestDrive ('cmpB-' + [guid]::NewGuid().ToString('N'))
        foreach ($d in @($a, $b)) { [void][IO.Directory]::CreateDirectory((Join-Path $d 'sub')); [IO.File]::WriteAllText((Join-Path $d 'one.txt'), 'same'); [IO.File]::WriteAllText((Join-Path $d 'sub\two.txt'), 'deep') }
        Compare-TpmGameFolders -FolderA $a -FolderB $b | Should -Be 'Same'
        [IO.File]::WriteAllText((Join-Path $b 'one.txt'), 'sAme')
        Compare-TpmGameFolders -FolderA $a -FolderB $b | Should -Be 'Different'
        [IO.File]::WriteAllText((Join-Path $b 'one.txt'), 'same')
        Remove-Item -LiteralPath (Join-Path $b 'sub\two.txt')
        Compare-TpmGameFolders -FolderA $a -FolderB $b | Should -Be 'Different'
    }

    It 'says it could not compare every file when the listing is cut short, and never says the folders look the same' {
        # Mutation: ignore the Incomplete flag -> "Same" for folders nested deeper than the bound.
        $a = Join-Path $TestDrive ('deepA-' + [guid]::NewGuid().ToString('N'))
        $b = Join-Path $TestDrive ('deepB-' + [guid]::NewGuid().ToString('N'))
        foreach ($d in @($a, $b)) { [void][IO.Directory]::CreateDirectory((Join-Path $d 'x')); [IO.File]::WriteAllText((Join-Path $d 'x\f.txt'), 'f') }
        $cut = $false
        [void](Get-TpmSupportBoundedFiles -Root $a -MaxDepth 0 -MaximumEntries 100 -Incomplete ([ref]$cut))
        $cut | Should -BeTrue
        $cut = $false
        [void](Get-TpmSupportBoundedFiles -Root $a -MaxDepth 5 -MaximumEntries 100 -Incomplete ([ref]$cut))
        $cut | Should -BeFalse
    }

    It 'says it could not compare every file when the entry limit leaves files out' {
        # Mutation: stop at the entry limit without setting Incomplete -> "Same" although files were never read.
        $a = Join-Path $TestDrive ('capA-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($a)
        foreach ($n in 1..5) { [IO.File]::WriteAllText((Join-Path $a ('f{0}.txt' -f $n)), 'f') }
        $cut = $false
        [void](Get-TpmSupportBoundedFiles -Root $a -MaxDepth 0 -MaximumEntries 3 -Incomplete ([ref]$cut))
        $cut | Should -BeTrue
        $cut = $false
        [void](Get-TpmSupportBoundedFiles -Root $a -MaxDepth 0 -MaximumEntries 5 -Incomplete ([ref]$cut))
        $cut | Should -BeFalse
    }

    It 'Enter picks folder 1 only when the folders look the same; with a difference a number must be typed' {
        $a = Join-Path $TestDrive ('defA-' + [guid]::NewGuid().ToString('N'))
        $b = Join-Path $TestDrive ('defB-' + [guid]::NewGuid().ToString('N'))
        foreach ($d in @($a, $b)) { [void][IO.Directory]::CreateDirectory($d); [IO.File]::WriteAllText((Join-Path $d 'one.txt'), 'same') }
        $conflict = [pscustomobject]@{ Name = 'Golf'; ProfileFolder = $a; SavedFolder = $b; UsedByTeknoParrot = $true }
        Mock Read-TpmChoice { return '1' }
        [void](Read-TpmFolderChoice -Conflict $conflict)
        Should -Invoke Read-TpmChoice -Times 1 -Exactly -ParameterFilter { $Default -eq '1' }
        [IO.File]::WriteAllText((Join-Path $b 'one.txt'), 'diff')
        [void](Read-TpmFolderChoice -Conflict $conflict)
        Should -Invoke Read-TpmChoice -Times 1 -Exactly -ParameterFilter { $Default -eq '' }
    }

    It 'returns the chosen folder, or nothing for C, and promises that TeknoParrot keeps folder 1 only when the profile uses it' {
        $a = Join-Path $TestDrive ('pickA-' + [guid]::NewGuid().ToString('N'))
        $b = Join-Path $TestDrive ('pickB-' + [guid]::NewGuid().ToString('N'))
        foreach ($d in @($a, $b)) { [void][IO.Directory]::CreateDirectory($d); [IO.File]::WriteAllText((Join-Path $d 'one.txt'), 'same') }
        $conflict = [pscustomobject]@{ Name = 'Golf'; ProfileFolder = $a; SavedFolder = $b; UsedByTeknoParrot = $true }
        Mock Read-TpmChoice { return '2' }
        Read-TpmFolderChoice -Conflict $conflict | Should -Be $b
        Should -Invoke Write-Host -ParameterFilter { $Object -match 'TeknoParrot keeps using folder 1' }
        Should -Invoke Write-Host -ParameterFilter { $Object -match 'AutoSync will ask again next time' }
        Should -Invoke Write-Host -ParameterFilter { $Object -match 'change the game''s path in TeknoParrotUI' }
        Mock Read-TpmChoice { return '1' }
        Read-TpmFolderChoice -Conflict $conflict | Should -Be $a
        Mock Read-TpmChoice { return 'C' }
        Read-TpmFolderChoice -Conflict $conflict | Should -BeNullOrEmpty
        $conflict.UsedByTeknoParrot = $false
    }

    It 'does not promise anything about TeknoParrot when the profile does not use folder 1' {
        $a = Join-Path $TestDrive ('noprA-' + [guid]::NewGuid().ToString('N'))
        $b = Join-Path $TestDrive ('noprB-' + [guid]::NewGuid().ToString('N'))
        foreach ($d in @($a, $b)) { [void][IO.Directory]::CreateDirectory($d); [IO.File]::WriteAllText((Join-Path $d 'one.txt'), 'same') }
        $conflict = [pscustomobject]@{ Name = 'Golf'; ProfileFolder = $a; SavedFolder = $b; UsedByTeknoParrot = $false }
        Mock Read-TpmChoice { return '2' }
        [void](Read-TpmFolderChoice -Conflict $conflict)
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'TeknoParrot keeps using' }
        Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'ask again next time' }
    }
}

Describe 'The folder choice step AutoSync runs after its summary (issue 637)' {
    BeforeEach {
        $script:F637Screen = New-Object System.Collections.Generic.List[string]
        $script:F637Log = New-Object System.Collections.Generic.List[string]
        $script:F637Answer = '1'
        Mock Write-Host { [void]$script:F637Screen.Add([string]$Object) }
        Mock Write-Log { [void]$script:F637Log.Add([string]$msg) }
        Mock Test-TpmInteractiveInput { -not [bool]$Unattended }
        Mock Read-HostSafe { $script:F637Answer }
        Mock Invoke-TpmProgressGroup { & $Action }
    }
    AfterEach {
        $script:TpmOwnedLayout = $null
        $script:TpmRegistrationLedger = $null
    }

    It 'answer 1 checks the game in folder 1: the refusal is gone, folder 2 is byte-identical and the saved state names folder 1' {
        # Who gets hurt: a player who picks the folder TeknoParrot uses and still sees the game refused in the recap.
        # Mutation: leave out the UnsafePathSkipped, RefusedNames or FailureNotes fold -> the run keeps the refusal that asked.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $sync = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}
        $sync.UnsafePathSkipped | Should -Be 1
        $before2 = Get-Fix637TreeDigest $golf.Folder2
        $script:F637Answer = '1'
        $script:F637Screen.Clear()
        Invoke-Fix637ChoiceStep -Fixture $fx -Sync $sync -DatIndex $golf.Dat
        Should -Invoke Read-HostSafe -Times 1 -Exactly
        $sync.Failed | Should -Be 0 -Because (Get-Fix637Diagnostic $sync)
        $sync.UnsafePathSkipped | Should -Be 0
        @($sync.RefusedNames) | Should -Not -Contain $golf.Name
        @($sync.FailureNotes).Count | Should -Be 0
        @($sync.FolderConflicts).Count | Should -Be 0
        Get-Fix637TreeDigest $golf.Folder2 | Should -Be $before2
        (Get-Content -LiteralPath $fx.SyncState -Raw | ConvertFrom-Json).($golf.Name).LocalPath | Should -Be $golf.Folder1
        ($script:F637Screen -join "`n") | Should -Match 'Folder choice: extracted 0, up to date 1, failed 0\.'
    }

    It 'answer C keeps the refusal and writes nothing: no second AutoSync pass, folders, saved state and profile unchanged' {
        # Who gets hurt: a player who cancels and finds a folder changed anyway.
        # Mutation: run the extra pass although nothing was chosen -> the mocked pass throws.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $sync = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}
        $gamesBefore = Get-Fix637TreeDigest $fx.Games
        $profileBefore = (Get-FileHash -LiteralPath $golf.Profile -Algorithm SHA256).Hash
        Mock Invoke-AutoSync { throw 'The extra AutoSync pass must not run when the player cancels.' }
        $script:F637Answer = 'C'
        Invoke-Fix637ChoiceStep -Fixture $fx -Sync $sync -DatIndex $golf.Dat
        Should -Invoke Read-HostSafe -Times 1 -Exactly
        $sync.UnsafePathSkipped | Should -Be 1
        @($sync.RefusedNames) | Should -Contain $golf.Name
        @($sync.FolderConflicts).Count | Should -Be 1
        Get-Fix637TreeDigest $fx.Games | Should -Be $gamesBefore
        (Get-FileHash -LiteralPath $golf.Profile -Algorithm SHA256).Hash | Should -Be $profileBefore
    }

    It 'a preview says you will be asked when you run AutoSync for real, asks nothing and writes nothing' {
        # Mutation: ask in a preview -> Read-HostSafe is called and the extra pass runs.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $sync = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{} -DryRun $true
        $gamesBefore = Get-Fix637TreeDigest $fx.Games
        Mock Invoke-AutoSync { throw 'A preview must not run the extra AutoSync pass.' }
        $script:F637Screen.Clear()
        Invoke-Fix637ChoiceStep -Fixture $fx -Sync $sync -DatIndex $golf.Dat -DryRun $true
        Should -Invoke Read-HostSafe -Times 0 -Exactly
        ($script:F637Screen -join "`n") | Should -Match 'you will be asked which folder to use when you run AutoSync for real'
        Get-Fix637TreeDigest $fx.Games | Should -Be $gamesBefore
    }

    It 'an unattended run says nobody is here to answer, asks nothing and keeps the refusal' {
        # Mutation: pass no -Unattended to Test-TpmInteractiveInput -> a scheduled run waits for an answer nobody gives.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $sync = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}
        Mock Invoke-AutoSync { throw 'An unattended run must not run the extra AutoSync pass.' }
        $script:F637Screen.Clear()
        Invoke-Fix637ChoiceStep -Fixture $fx -Sync $sync -DatIndex $golf.Dat -Unattended
        Should -Invoke Read-HostSafe -Times 0 -Exactly
        ($script:F637Screen -join "`n") | Should -Match 'nobody is here to answer'
        $sync.UnsafePathSkipped | Should -Be 1
    }

    It 'a run that stopped early has no folder conflict, so nobody is asked and no game is shown as needing a choice: <Case>' -ForEach @(
        @{ Case = 'no ZIP in the folder'; BadState = $false }
        @{ Case = 'the sync-state file cannot be read'; BadState = $true }
    ) {
        # Who gets hurt: a player with an empty ZIP folder, or a damaged sync-state file, who runs AutoSync by hand. A missing list counted as one
        # conflict, and the choice screen was handed a null game.
        # Mutation: take FolderConflicts = @() out of the early returns of Invoke-AutoSync.
        $fx = New-Fix637Fixture
        if ($BadState) { [IO.File]::WriteAllText($fx.SyncState, '{ this is not json') }
        $early = Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -datIndex @{} -userProfilesDir $fx.Profiles
        @($early.FolderConflicts).Count | Should -Be 0
        $script:F637Screen.Clear()
        Invoke-Fix637ChoiceStep -Fixture $fx -Sync $early
        Should -Invoke Read-HostSafe -Times 0 -Exactly
        ($script:F637Screen -join "`n") | Should -Not -Match 'Preview|nobody is here|Folder choice'
    }

    It 'folds what the extra pass reports into the run: failed names, transaction results and both evidence flags' {
        # Who gets hurt: a player whose chosen game failed in the extra pass. The recap counted the failure but could not name the game or say that the record failed.
        # Mutation: leave out any of the four fold lines (FailedNames, TransactionResults, EvidenceStopped, EvidenceRefused).
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $sync = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}
        $script:F637Extra = @{
            Synced = 0; SyncedNames = @(); UpToDate = 0; Failed = 1; Skipped = 0; NotPicked = 0; UnsafePathSkipped = 0; WouldSync = 0
            FolderConflicts = @(); RefusedNames = @(); FailureNotes = @(("'{0}': could not be unpacked." -f $golf.Name))
            FailedNames = @($golf.Name); TransactionResults = @('extra-pass-transaction'); EvidenceStopped = $true; EvidenceRefused = $true
        }
        Mock Invoke-AutoSync { $script:F637Extra }
        $script:F637Answer = '1'
        Invoke-Fix637ChoiceStep -Fixture $fx -Sync $sync -DatIndex $golf.Dat
        $sync.Failed | Should -Be 1
        @($sync.FailedNames) | Should -Contain $golf.Name
        @($sync.TransactionResults) | Should -Contain 'extra-pass-transaction'
        $sync.EvidenceStopped | Should -BeTrue
        $sync.EvidenceRefused | Should -BeTrue
        @($sync.FailureNotes) | Should -Be @(("'{0}': could not be unpacked." -f $golf.Name))
        @($sync.RefusedNames) | Should -Not -Contain $golf.Name
    }

    It 'checks the game in the ZIP folder of the run that asked: <Which>' -ForEach @(
        @{ Which = 'collection run' }
        @{ Which = 'supplementary run' }
    ) {
        # Who gets hurt: a player whose game sits in the supplementary ZIP folder; the extra pass looked in the wrong folder and found no ZIP.
        # Mutation: give the supplementary run the main ZIP folder (or the other way round).
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        $asked = Invoke-Fix637Choice -Fixture $fx -Golf $golf -Choice @{}
        $script:F637MainZips = Join-Path $fx.Root 'main-zips'
        $script:F637SuppZips = Join-Path $fx.Root 'supplementary-zips'
        $script:F637Extra = @{
            Synced = 0; SyncedNames = @(); UpToDate = 1; Failed = 0; Skipped = 0; NotPicked = 0; UnsafePathSkipped = 0; WouldSync = 0
            FolderConflicts = @(); RefusedNames = @(); FailureNotes = @(); FailedNames = @(); TransactionResults = @(); EvidenceStopped = $false
        }
        Mock Invoke-AutoSync { $script:F637Extra }
        if ($Which -eq 'collection run') {
            Invoke-Fix637ChoiceStep -Fixture $fx -Sync $asked -ZipSource $script:F637MainZips -ZipSourceSupplementary $script:F637SuppZips -DatIndex $golf.Dat
            Should -Invoke Invoke-AutoSync -Times 1 -Exactly -ParameterFilter { $zipSource -eq $script:F637MainZips }
        } else {
            Invoke-Fix637ChoiceStep -Fixture $fx -Sync $null -SyncSupp $asked -ZipSource $script:F637MainZips -ZipSourceSupplementary $script:F637SuppZips -DatIndex $golf.Dat
            Should -Invoke Invoke-AutoSync -Times 1 -Exactly -ParameterFilter { $zipSource -eq $script:F637SuppZips }
        }
        $asked.UpToDate | Should -Be 1
        $asked.UnsafePathSkipped | Should -Be 0
    }

    It 'the summary does not count a game with two folders as an unsafe path refusal: <Case>' -ForEach @(
        @{ Case = 'one game with two folders'; Unsafe = 1; Conflicts = 1; Shown = $false }
        @{ Case = 'two folders and one real refusal'; Unsafe = 2; Conflicts = 1; Shown = $true }
        @{ Case = 'one real refusal'; Unsafe = 1; Conflicts = 0; Shown = $true }
    ) {
        # Who gets hurt: a player whose one game has two folders. The red "Unsafe path refusals : 1 (refused before extraction)" next to "Needs your choice : 1" was untrue.
        # Mutation: print UnsafePathSkipped as it is again, in the collection or the supplementary block.
        foreach ($name in @('sync', 'syncSupp')) {
            $script:F637Needle = '[int]$' + $name + '.UnsafePathSkipped -gt @($' + $name + '.FolderConflicts).Count'
            $found = @($script:F637Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -and $args[0].Clauses[0].Item1.Extent.Text -ceq $script:F637Needle }, $true))
            $found.Count | Should -Be 1 -Because ('the summary line for ' + $name)
            $run = @{ UnsafePathSkipped = $Unsafe; FolderConflicts = @(for ($i = 0; $i -lt $Conflicts; $i++) { [pscustomobject]@{ Name = ('game' + $i) } }) }
            Set-Variable -Name $name -Value $run
            $script:F637Screen.Clear()
            . ([scriptblock]::Create($found[0].Extent.Text))
            $line = @($script:F637Screen | Where-Object { $_ -like '*Unsafe path refusals*' })
            if ($Shown) {
                $line.Count | Should -Be 1
                $line[0] | Should -Match 'Unsafe path refusals : 1 '
            } else {
                $line.Count | Should -Be 0
            }
        }
    }

    It 'the extra pass for a folder choice does not log every other ZIP as "you did not pick it this time" again' {
        # Who gets hurt: a person reading the log after a folder choice: hundreds of "not picked" lines for games that were never part of that pass.
        # Mutation: log the line whatever FolderChoice holds.
        $fx = New-Fix637Fixture
        $golf = New-Fix637Golf -Fixture $fx
        foreach ($n in 1..3) { New-Fix637Zip -Path (Join-Path $fx.Zips ('Other Game {0:D3}.zip' -f $n)) -Entries ([ordered]@{ 'a.txt' = 'x' }) }
        $script:F637Log.Clear()
        [void](Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -onlySync @($golf.Name) -datIndex $golf.Dat -userProfilesDir $fx.Profiles)
        @($script:F637Log | Where-Object { $_ -like '*you did not pick it this time*' }).Count | Should -Be 3
        $script:F637Log.Clear()
        [void](Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $fx.SyncState -onlySync @($golf.Name) -datIndex $golf.Dat -userProfilesDir $fx.Profiles -FolderChoice @{ $golf.Name = $golf.Folder1 })
        @($script:F637Log | Where-Object { $_ -like '*you did not pick it this time*' }).Count | Should -Be 0
        @($script:F637Log | Where-Object { $_ -like '*the player chose*' }).Count | Should -Be 1
    }
}
