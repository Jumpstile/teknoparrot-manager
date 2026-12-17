#Requires -Module Pester

# RC9.5 lane B: proof for the AutoSync staging difference message (#467) and every option for an unresolved game (#507).
# Synthetic folders under $TestDrive only. Prompts, the Ignore list and profile removal are mocked; the manual repair (Fix) runs for real on a disposable profile.
# Each game folder is created and must still exist after the option runs: no option may delete game files.
# What this CANNOT prove: a run on the tester's real library, or the real prompt screens.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95PROOF B bootstrap could not parse the production script.' }
    $functions = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'rc95proof-b-functions.ps1'
    ($functions | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    function Write-Log { param([string]$msg) }
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Rest) }

    function New-ProofBFile {
        param([string]$Relative)
        $path = Join-Path $script:proofBGames $Relative
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
        [System.IO.File]::WriteAllText($path, 'game')
        return $path
    }
}

Describe 'RC95 lane B #467: the AutoSync staging difference names the first difference' {
    BeforeAll {
        $script:entryA = [pscustomobject]@{ RelativePath = 'a.bin'; IsDirectory = $false; Length = [int64]3; Sha256 = 'AA' }
        $script:inventory = [pscustomobject]@{ Entries = @($script:entryA) }
        $script:manifest = { param($items) [pscustomobject]@{ Readable = $true; Exists = $true; IsDirectory = $true; Error = $null; Items = $items } }
    }

    It 'names an extra file that is not in the ZIP' {
        $extra = [pscustomobject]@{ RelativePath = 'x.bin'; IsDirectory = $false; Length = [int64]1; Sha256 = 'XX' }
        $difference = ''
        (Test-TpmDirectoryAgainstZipInventory -Manifest (& $script:manifest @($script:entryA, $extra)) -Inventory $script:inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Be "the ZIP lists 1 items and the folder has 2; not in the ZIP: 'x.bin'"
    }

    It 'names a file whose size differs from the ZIP' {
        $bigger = [pscustomobject]@{ RelativePath = 'a.bin'; IsDirectory = $false; Length = [int64]5; Sha256 = 'AA' }
        $difference = ''
        (Test-TpmDirectoryAgainstZipInventory -Manifest (& $script:manifest @($bigger)) -Inventory $script:inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Be "'a.bin' differs from the ZIP (3 bytes expected, 5 found)"
    }

    It 'names a file of the same size whose content differs' {
        $changed = [pscustomobject]@{ RelativePath = 'a.bin'; IsDirectory = $false; Length = [int64]3; Sha256 = 'BB' }
        $difference = ''
        (Test-TpmDirectoryAgainstZipInventory -Manifest (& $script:manifest @($changed)) -Inventory $script:inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Be "'a.bin' differs from the ZIP (3 bytes expected, 3 found, same size but different content)"
    }

    It 'names a path that is a file in the ZIP but a folder on disk' {
        $folder = [pscustomobject]@{ RelativePath = 'a.bin'; IsDirectory = $true; Length = [int64]0; Sha256 = '' }
        $difference = ''
        (Test-TpmDirectoryAgainstZipInventory -Manifest (& $script:manifest @($folder)) -Inventory $script:inventory -Difference ([ref]$difference)) | Should -BeFalse
        $difference | Should -Be "file/folder mismatch: 'a.bin'"
    }
}

Describe 'RC95 lane B #507: every option for an unresolved game keeps the game files' {
    BeforeAll {
        $script:proofBGames = Join-Path $TestDrive 'Games'
        $script:proofBProfiles = Join-Path $TestDrive 'Profiles'
        [void][System.IO.Directory]::CreateDirectory($script:proofBProfiles)
        $script:proofBRow = [pscustomobject]@{ Code = 'ProofGame'; Status = 'not-found'; PreviousPath = (Join-Path $TestDrive 'Old\Proof Game (1.00)[TP]\proof.exe'); Reason = 'Game file was not found in the folder searched'; CandidatePaths = @() }
    }
    BeforeEach {
        $script:proofBSaid = New-Object System.Collections.Generic.List[string]
        $script:proofBGameFile = New-ProofBFile 'Proof Game (1.00)[TP]\proof.exe'
        Mock Write-TpmText { $script:proofBSaid.Add([string]$Text) }
        Mock Write-Host { }
        Mock Write-Log { }
    }

    It 'skip: leaves the game out of this run and changes nothing' {
        Mock Read-TpmChoice { 'S' }
        Mock Read-HostSafe { '1' }
        Mock Set-TpmIgnoredGames { throw 'skip must not touch the Ignore list' }
        Mock Remove-TpmGameRegistrations { throw 'skip must not remove a registration' }
        $result = Invoke-TpmUnresolvedGameOptions -Reports @($script:proofBRow) -UserProfilesDir $script:proofBProfiles -GamesInstallFolder $script:proofBGames -Interactive
        @($result.Skipped) | Should -Be @('ProofGame')
        @($result.Fixed).Count | Should -Be 0
        Test-Path -LiteralPath $script:proofBGameFile | Should -BeTrue
    }

    It 'labels every choice, shows the rejected version, and skips all only after two blank answers' {
        $old = Join-Path $TestDrive 'Old'
        $wrongFolder = [IO.Path]::GetDirectoryName((New-ProofBFile 'Sky Sprint (3.04)[TP]\bin\sprint.exe'))
        $profiles = @(
            @{ Code = 'SkySprint'; OldPath = (Join-Path $old 'Sky Sprint (1.02)[TP]\bin\sprint.exe'); File = 'sprint.exe' }
            @{ Code = 'MazeRun'; OldPath = (Join-Path $old 'Maze Run (2.00)[TP]\maze.exe'); File = 'maze.exe' }
        )
        foreach ($entry in $profiles) {
            $xml = '<GameProfile><GamePath>{0}</GamePath><ExecutableName>{1}</ExecutableName></GameProfile>' -f $entry.OldPath, $entry.File
            [IO.File]::WriteAllText((Join-Path $script:proofBProfiles ($entry.Code + '.xml')), $xml)
        }
        $reports = @((Repair-GamePaths -UserProfilesDir $script:proofBProfiles -InstallFolder $script:proofBGames -ProfileIndex @{} -DryRun:$true).Reports)
        [void](Write-TpmRepairOutcomeSummary -Reports $reports)
        $summary = $script:proofBSaid -join "`n"
        $summary | Should -Match 'Wrong version found.*SkySprint'
        $summary | Should -Match 'Game file was not found.*MazeRun'

        $script:proofBReplies = [System.Collections.Generic.Queue[string]]::new()
        foreach ($reply in 'D', '', '') { $script:proofBReplies.Enqueue($reply) }
        Mock Read-Host {
            if ($script:proofBReplies.Count -eq 0) { throw 'Unexpected repair prompt.' }
            $script:proofBReplies.Dequeue()
        }
        $blocks = @(Get-TpmRepairDetailBlocks -Reports $reports -InstallFolder $script:proofBGames)
        $result = Invoke-TpmUnresolvedGameOptions -Reports $reports -UserProfilesDir $script:proofBProfiles -GamesInstallFolder $script:proofBGames -DetailBlocks $blocks -Interactive
        @($result.Skipped | Sort-Object) | Should -Be @('MazeRun', 'SkySprint')
        $screen = $script:proofBSaid -join "`n"
        $screen | Should -Match '(?m)^\[F\] Fix: .+ \(one, some, or all\)\.$'
        $screen | Should -Match '(?m)^\[R\] Remove: .+ \(one, some, or all\)\.$'
        $screen | Should -Match '(?m)^\[S\] Skip: .+ \(one, some, or all\)\.$'
        $screen | Should -Match '(?m)^\[I\] Ignore: .+ \(one, some, or all\)\.$'
        $screen | Should -Match '(?m)^\[D\] Details: See all repair results\.$'
        $screen | Should -Match '(?m)^Expected version: 1\.02$'
        # The screen hides the user's profile folder as <user>, so check the found version and the game's own folder name.
        $screen | Should -Match ('(?m)^Found version: 3\.04; folder: .*' + [regex]::Escape('Sky Sprint (3.04)[TP]\bin') + '$')
        $screen | Should -Match 'Old saved path:'
        $screen | Should -Match 'Game file found: yes\. Right version: no\. Ready: no\.'
        $screen | Should -Match 'Game file found: no\. Right version: unknown\. Ready: no\.'
        $followUp = New-TpmActionRequiredReportText -NotFound $reports -RunId 'test'
        $sections = $followUp -split 'WRONG GAME VERSION FOUND'
        $sections[0] | Should -Match '(?s)EXTRACT THESE GAMES FIRST.*\bMazeRun\b'
        $sections[0] | Should -Not -Match '\bSkySprint\b'
        $sections[1] | Should -Match '(?s)Find the right version.*\bSkySprint\b'
    }

    It 'ignore: adds the game to the Ignore list and keeps its files' {
        Mock Read-TpmChoice { 'I' }
        Mock Read-HostSafe { '1' }
        $script:proofBIgnored = @()
        Mock Set-TpmIgnoredGames { $script:proofBIgnored = @($Codes) }
        $result = Invoke-TpmUnresolvedGameOptions -Reports @($script:proofBRow) -UserProfilesDir $script:proofBProfiles -GamesInstallFolder $script:proofBGames -Interactive
        $script:proofBIgnored | Should -Be @('ProofGame')
        @($result.Ignored) | Should -Be @('ProofGame')
        Test-Path -LiteralPath $script:proofBGameFile | Should -BeTrue
    }

    It 'fix: a game saved by hand is reported as fixed and keeps its files' {
        # The real manual repair is run (only its questions are mocked), so its result has the real shape: the saved games are under Mutation.
        # F once, then S: a game that is still listed is skipped, so the test fails instead of asking for F for ever.
        $script:proofBChoices = @('F')
        Mock Read-TpmChoice { if ($script:proofBChoices.Count -gt 0) { $script:proofBChoices[0]; $script:proofBChoices = @($script:proofBChoices | Select-Object -Skip 1) } else { 'S' } }
        Mock Read-HostSafe { '1' }
        Mock Read-TpmYesNo { 'Y' }
        Mock Read-PathWithBrowse { $script:proofBGameFile }
        $profilePath = Join-Path $script:proofBProfiles 'ProofGame.xml'
        [IO.File]::WriteAllText($profilePath, ('<GameProfile><GamePath>{0}</GamePath><ExecutableName>proof.exe</ExecutableName></GameProfile>' -f $script:proofBRow.PreviousPath))
        $result = Invoke-TpmUnresolvedGameOptions -Reports @($script:proofBRow) -UserProfilesDir $script:proofBProfiles -GamesInstallFolder $script:proofBGames -Interactive
        @($result.Fixed) | Should -Be @('ProofGame')
        (Read-Xml -Path $profilePath).GameProfile.GamePath | Should -Be ([IO.Path]::GetFullPath($script:proofBGameFile))
        Test-Path -LiteralPath $script:proofBGameFile | Should -BeTrue
    }

    It 'remove: takes the registration out and says no game file was touched' {
        Mock Read-TpmChoice { 'R' }
        Mock Read-HostSafe { '1' }
        Mock Read-TpmYesNo { 'Y' }
        Mock Remove-TpmGameRegistrations { [pscustomobject]@{ Removed = @('ProofGame'); Failed = @(); Backup = [pscustomobject]@{ Path = 'C:\Backup' } } }
        $result = Invoke-TpmUnresolvedGameOptions -Reports @($script:proofBRow) -UserProfilesDir $script:proofBProfiles -GamesInstallFolder $script:proofBGames -Interactive
        @($result.Removed) | Should -Be @('ProofGame')
        ($script:proofBSaid -join "`n") | Should -Match 'No game file was touched'
        Test-Path -LiteralPath $script:proofBGameFile | Should -BeTrue
    }

    It 'remove: a "no" answer removes nothing' {
        $script:proofBChoices = @('R', 'S')
        Mock Read-TpmChoice { $script:proofBChoices[0]; $script:proofBChoices = @($script:proofBChoices | Select-Object -Skip 1) }
        Mock Read-HostSafe { '1' }
        Mock Read-TpmYesNo { 'N' }
        Mock Remove-TpmGameRegistrations { throw 'a no answer must not remove a registration' }
        $result = Invoke-TpmUnresolvedGameOptions -Reports @($script:proofBRow) -UserProfilesDir $script:proofBProfiles -GamesInstallFolder $script:proofBGames -Interactive
        @($result.Removed).Count | Should -Be 0
        Test-Path -LiteralPath $script:proofBGameFile | Should -BeTrue
    }
}

Describe 'RC95 lane B #495: all 21 TeknoChi profiles are checked in the TeknoChi folder and get the Chihiro startup files from the cxbxr folder' {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
        $source = [System.IO.File]::ReadAllText((Resolve-Path $scriptPath).Path)
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw 'RC95PROOF B #495 could not parse the production script.' }
        $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
        if ($assignment.Count -ne 1) { throw 'RC95PROOF B #495 expected exactly one production assignment of $EmulatorBiosRequirements.' }
        $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
        $script:RawThrillsPathLimits = @{}
        $script:FileVersionPins = @{}
        $script:GpuIncompatibleGames = @{}
        $script:ScriptVersion = 'test'
        $script:tpRoot = $null
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $script:proofRoot = Join-Path $TestDrive 'teknochi'
        $script:proofProfiles = Join-Path $script:proofRoot 'UserProfiles'
        [void][System.IO.Directory]::CreateDirectory($script:proofProfiles)
        # A real TeknoParrot install has the Chihiro emulator folder and, since 1.0.0.2355, the TeknoChi folder; without them the check correctly reports the emulator as missing.
        [void][System.IO.Directory]::CreateDirectory((Join-Path $script:proofRoot 'cxbxr'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $script:proofRoot 'TeknoChi'))
        $script:teknoCodes = 1..21 | ForEach-Object { 'ProofTeknoChi{0:D2}' -f $_ }
        foreach ($code in $script:teknoCodes) {
            $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><GameNameInternal>{0}</GameNameInternal><GamePath></GamePath><EmulatorType>TeknoChi</EmulatorType><EmulationProfile>TeknoChi</EmulationProfile><ExecutableName>game.zip</ExecutableName><DevOnly>true</DevOnly></GameProfile>' -f $code
            [System.IO.File]::WriteAllText((Join-Path $script:proofProfiles ($code + '.xml')), $xml)
        }
    }

    It 'the production table checks the TeknoChi folder and uses the startup files of the cxbxr row, which stay in the cxbxr folder' {
        $row = $script:EmulatorBiosRequirements['TeknoChi']
        @($row['EmulatorFolders']) | Should -Be @('TeknoChi')
        $row['NewEmulator'] | Should -BeTrue
        $row['StartupFilesOf'] | Should -BeExactly 'cxbxr'
        $table = Get-TpmPrerequisiteTable
        $built = $table['TeknoChi']
        @($built['EmulatorFolders']) | Should -Be @('TeknoChi')
        @($built['FilesFolders']) | Should -Be @('cxbxr')
        $built['NewEmulator'] | Should -BeTrue
        $files = { param($requirement) (@(Get-TpmPrerequisiteFileSpecs -Requirement $requirement) | ForEach-Object { $_.RelativeDir + '\' + $_.Name }) -join ',' }
        (& $files $built) | Should -Not -BeNullOrEmpty
        (& $files $built) | Should -BeExactly (& $files $table['cxbxr'])
    }

    It 'all 21 TeknoChi profiles are read as TeknoChi and none is missing an emulator or not available' {
        $report = Get-TpmGameTypeReport -Profiles @(Get-ChildItem -LiteralPath $script:proofProfiles -Filter '*.xml') -TeknoParrotRoot $script:proofRoot
        @(Get-ChildItem -LiteralPath $script:proofProfiles -Filter '*.xml').Count | Should -Be 21
        @($report.EmulatorMissing).Count | Should -Be 0
        @($report.NotAvailable).Count | Should -Be 0
    }

    It 'the startup-file check expects the cxbxr files for TeknoChi: every missing file is under the cxbxr folder, none under the TeknoChi folder' {
        $found = @(Get-TpmMissingPrerequisites -Profiles @(Get-ChildItem -LiteralPath $script:proofProfiles -Filter '*.xml') -TeknoParrotRoot $script:proofRoot)
        $found.Count | Should -Be 1
        $found[0].EmulatorType | Should -BeExactly 'TeknoChi'
        $found[0].AffectedGames.Count | Should -Be 21
        @($found[0].MissingItems).Count | Should -Be 4
        $cxbxr = (Join-Path $script:proofRoot 'cxbxr') + '\'
        @($found[0].MissingItems | Where-Object { -not ([string]$_.Path).StartsWith($cxbxr, [System.StringComparison]::OrdinalIgnoreCase) }).Count | Should -Be 0
    }
}

Describe 'RC95 lane B #510: a game on the Ignore list is absent from the list every later step uses' {
    BeforeAll {
        $script:proofEligRoot = Join-Path $TestDrive 'eligible'
        $script:proofEligProfiles = Join-Path $script:proofEligRoot 'UserProfiles'
        $script:proofEligGames = Join-Path $script:proofEligRoot 'Games'
        [void][System.IO.Directory]::CreateDirectory($script:proofEligProfiles)
        [void][System.IO.Directory]::CreateDirectory($script:proofEligGames)
        $okFile = Join-Path $script:proofEligGames 'ok.exe'
        $ignoredFile = Join-Path $script:proofEligGames 'ignored.exe'
        [System.IO.File]::WriteAllText($okFile, 'game')
        [System.IO.File]::WriteAllText($ignoredFile, 'game')
        foreach ($pair in @(@('ProofOk', $okFile), @('ProofIgnored', $ignoredFile))) {
            $xml = '<GameProfile><GamePath>{0}</GamePath><ExecutableName>game.exe</ExecutableName></GameProfile>' -f $pair[1]
            [System.IO.File]::WriteAllText((Join-Path $script:proofEligProfiles ($pair[0] + '.xml')), $xml)
        }
    }
    AfterEach { Clear-TpmValidatedGameList }

    It 'a game on the Ignore list is left out and named as ignored; an ordinary game stays eligible' {
        Mock Get-TpmIgnoredGames { @('ProofIgnored') }
        Mock Get-TpmGameExactLabel { [string]$Code }
        $list = Set-TpmValidatedGameList -UserProfilesDir $script:proofEligProfiles
        @($list.Eligible) | Should -Be @('ProofOk')
        $list.Excluded.ContainsKey('ProofIgnored') | Should -BeTrue
        $list.Excluded['ProofIgnored'].Reason | Should -BeExactly 'ignored'
    }

    It 'a later step that filters by the validated list never sees the ignored game' {
        Mock Get-TpmIgnoredGames { @('ProofIgnored') }
        Mock Get-TpmGameExactLabel { [string]$Code }
        [void](Set-TpmValidatedGameList -UserProfilesDir $script:proofEligProfiles)
        $files = @(Get-ChildItem -LiteralPath $script:proofEligProfiles -Filter '*.xml')
        $later = @(Select-TpmEligibleProfileFiles -Files $files | ForEach-Object BaseName)
        $later | Should -Be @('ProofOk')
    }
}
