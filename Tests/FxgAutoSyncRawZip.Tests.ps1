#Requires -Module Pester

# A raw MAME ZIP such as bankp.zip is already the game file TeknoParrot starts. AutoSync must not unpack it (that would destroy the one file
# the profile needs); it says so and leaves the ZIP alone. A collection archive that merely has the same name and holds the launch ZIP
# inside is still handled as before. Fake ZIPs and folders under TestDrive only.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FXG bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'fxg-autosync-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    $progressModuleDirectory = Join-Path $TestDrive 'scripts'
    [void][IO.Directory]::CreateDirectory($progressModuleDirectory)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\TpmProgress.psm1') -Destination (Join-Path $progressModuleDirectory 'TpmProgress.psm1') -Force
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
    $script:logPath = Join-Path $TestDrive 'fxg-autosync.log'
    $script:logWarnShown = $false
    $script:RawThrillsPathLimits = @{}
    $script:FileVersionPins = @{}
    $script:GpuIncompatibleGames = @{}
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)

    function New-FxgZip {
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

    function Invoke-FxgAutoSync {
        param([System.Collections.IDictionary]$Entries, [bool]$DryRun)
        $root = Join-Path $TestDrive ('fxg-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
        $games = Join-Path $root 'Games'; $zips = Join-Path $root 'Zips'; $users = Join-Path $root 'UserProfiles'; $profiles = Join-Path $root 'GameProfiles'; $state = Join-Path $root 'State'
        New-Item -ItemType Directory -Path $games, $zips, $users, $profiles, $state -Force | Out-Null
        $script:TpmOwnedLayout = [pscustomobject]@{ State = $state }
        $script:TpmRegistrationLedger = $null
        $script:TpmSessionRunId = $null
        $script:TpmRegistrationLedgerStopLatch = $null
        $script:TpmLaunchFileIndex = $null
        [System.IO.File]::WriteAllText((Join-Path $profiles 'bankp_bankp.xml'), '<GameProfile><GamePath></GamePath><EmulatorType>TeknosArcade</EmulatorType><ExecutableName>bankp.zip</ExecutableName></GameProfile>')
        $zip = Join-Path $zips 'bankp.zip'
        New-FxgZip -Path $zip -Entries $Entries
        $before = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        $output = @(Invoke-AutoSync -zipSource $zips -installFolder $games -syncStatePath (Join-Path $games 'TeknoParrot-Manager.syncstate.json') `
            -DryRun $DryRun -datIndex @{} -userProfilesDir $users -GameProfilesDir $profiles  6>&1)
        $result = $output | Where-Object { $_ -is [hashtable] } | Select-Object -Last 1
        $messages = (@($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData }) -join "`n")
        return [pscustomobject]@{ Result = $result; Games = $games; Zip = $zip; ZipBefore = $before; Messages = $messages }
    }
}

Describe 'AutoSync and a ZIP that is already the game file' {
    It 'leaves a raw game ZIP alone, creates no folder, and does not count it as extracted' -ForEach @(@{ DryRun = $true }, @{ DryRun = $false }) {
        $run = Invoke-FxgAutoSync -Entries ([ordered]@{ 'bp_a.bin' = 'rom a'; 'bp_b.bin' = 'rom b' }) -DryRun $DryRun
        $run.Result.Synced | Should -Be 0
        $run.Result.WouldSync | Should -Be 0
        $run.Result.Skipped | Should -Be 1
        $run.Messages | Should -Match 'already the game file'
        $run.Messages | Should -Match 'Register only'
        @(Get-ChildItem -LiteralPath $run.Games -Force | Where-Object { $_.Name -notlike 'TeknoParrot-Manager.*' }).Count | Should -Be 0
        (Get-FileHash -LiteralPath $run.Zip -Algorithm SHA256).Hash | Should -Be $run.ZipBefore
    }

    It 'still handles a collection archive that holds the launch ZIP inside' {
        $run = Invoke-FxgAutoSync -Entries ([ordered]@{ 'Bank Panic/bankp.zip' = 'inner game zip' }) -DryRun $true
        $run.Result.Skipped | Should -Be 0
        $run.Result.WouldSync | Should -Be 1
    }
}
