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

function Get-SupportAllZipText {
    param([string]$Path)
    $all = New-Object System.Text.StringBuilder
    foreach ($name in (Get-SupportZipEntries $Path)) { if ($name -notmatch "/$") { [void]$all.AppendLine($name); [void]$all.AppendLine([string](Get-SupportZipText $Path $name)) } }
    return $all.ToString()
}

if (-not (Get-Command Get-MpThreatDetection -ErrorAction SilentlyContinue)) { function global:Get-MpThreatDetection { } }
# The real validation report and Windows Security lookup take about 10 seconds per package; they have their own tests.
Mock Get-MpThreatDetection { @() }
Mock Get-TpmValidationReport { [pscustomobject]@{ Result = ([string]"Pass") } }
