<#
Refuses game data that is not newer than what is already published. Owner tool; the "Game data publish" workflow runs it before it publishes.

Usage:  .\scripts\Test-TpmGameDataIsNewer.ps1 -DataPath game-data\TpmGameRules.json     (run it inside the repository)

It looks for the same file name on the game-data-live branch of origin (the address TeknoParrot Manager reads) and compares the two:
  - no published file with that name yet, or the very same bytes: fine (nothing changes for that file);
  - a higher Version: fine;
  - a lower Version, or the same Version with other content: refused. TeknoParrot Manager only takes a higher version, so an old file
    would give a new player old data in place of the newer data that is live now.
If GitHub cannot be asked, or the published file cannot be read, it refuses too: nothing is published on a guess.
It writes nothing in the repository and publishes nothing.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$DataPath,
    [string]$Remote = 'origin',
    [string]$Branch = 'game-data-live'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$dataFullPath = (Resolve-Path -LiteralPath $DataPath).Path
$name = [System.IO.Path]::GetFileName($dataFullPath)
$newVersion = [int64]([System.IO.File]::ReadAllText($dataFullPath) | ConvertFrom-Json).Version

# git writes progress text to stderr and the exit code is the answer, so stderr is ignored (Windows PowerShell 5.1 would turn it into an error).
$ErrorActionPreference = 'Continue'
$PSNativeCommandUseErrorActionPreference = $false
$heads = @(& git ls-remote --heads $Remote $Branch 2>$null)
if ($LASTEXITCODE -ne 0) { throw ('GitHub could not be asked which game data is published, so {0} was not published.' -f $name) }
if ($heads.Count -eq 0) { Write-Host ('Nothing is published on {0} yet, so there is nothing to compare {1} with.' -f $Branch, $name); $global:LASTEXITCODE = 0; return }
& git fetch --quiet $Remote $Branch 2>$null
if ($LASTEXITCODE -ne 0) { throw ('The published game data could not be read from {0}, so {1} was not published.' -f $Branch, $name) }
$publishedId = @(& git rev-parse --verify --quiet ('FETCH_HEAD:' + $name) 2>$null)
if ($LASTEXITCODE -ne 0 -or $publishedId.Count -ne 1) { Write-Host ('{0} is not on {1} yet, so there is nothing to compare it with.' -f $name, $Branch); $global:LASTEXITCODE = 0; return }
$newId = @(& git hash-object --no-filters -- $dataFullPath 2>$null)
if ($LASTEXITCODE -ne 0 -or $newId.Count -ne 1) { throw ('{0} could not be checked, so it was not published.' -f $name) }
if ([string]$newId[0] -ceq [string]$publishedId[0]) { Write-Host ('{0} is the same as the published file, so nothing changes for it.' -f $name); return }

$publishedText = (@(& git show ('FETCH_HEAD:' + $name) 2>$null) -join "`n")
try { $publishedVersion = [int64]($publishedText | ConvertFrom-Json -ErrorAction Stop).Version }
catch { throw ('The published {0} could not be read, so the new file was not published. Look at the {1} branch.' -f $name, $Branch) }

if ($newVersion -gt $publishedVersion) { Write-Host ('{0}: version {1} replaces the published version {2}.' -f $name, $newVersion, $publishedVersion); return }
if ($newVersion -eq $publishedVersion) { throw ('{0} has the same version ({1}) as the published file but other content, so it was not published. Raise the version, sign it again and publish.' -f $name, $newVersion) }
throw ('{0} is version {1}, but version {2} is already published, so it was not published. TeknoParrot Manager only takes a higher version. Build the file again with a version higher than {2}.' -f $name, $newVersion, $publishedVersion)
