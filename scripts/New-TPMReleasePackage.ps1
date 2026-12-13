#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$OutputPath,

    [string]$SourceRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$ExpectedDisplayVersion = 'v1.0 RC9.7',

    [string]$SourceCommit = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$sourceRootFull = [System.IO.Path]::GetFullPath($SourceRoot)
if (-not (Test-Path -LiteralPath $sourceRootFull -PathType Container)) { throw "PACKAGE_SOURCE_ROOT_MISSING: $sourceRootFull" }
$outputFull = [System.IO.Path]::GetFullPath($OutputPath)
if ([System.IO.Path]::GetExtension($outputFull) -cne '.zip') { throw 'PACKAGE_OUTPUT_EXTENSION_INVALID: output must use .zip' }
$outputParent = [System.IO.Path]::GetDirectoryName($outputFull)
if (-not (Test-Path -LiteralPath $outputParent -PathType Container)) { throw "PACKAGE_OUTPUT_DIRECTORY_MISSING: $outputParent" }
$rootPrefix = $sourceRootFull.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
if ($outputFull.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'PACKAGE_OUTPUT_INSIDE_SOURCE: write the package outside the source tree' }
if (Test-Path -LiteralPath $outputFull) { throw "PACKAGE_OUTPUT_EXISTS: refusing to overwrite '$outputFull'" }

$modulePath = Join-Path $PSScriptRoot 'TPMReleasePackage.Core.psm1'
Import-Module $modulePath -Force -ErrorAction Stop
$fileMap = @(Get-TPMReleasePackageFileMapV1 -SourceRoot $sourceRootFull)
Assert-TPMReleasePackageRequiredScreenshotSourceV1 -SourceRoot $sourceRootFull
# The commit is the git HEAD of a clean source folder. A caller that already knows the approved commit may pass it, but it must be that HEAD: a SHA
# that belongs to another checkout, or a folder with a change that is not committed, would stamp the package with a commit its files were not built from.
if ($SourceCommit -and $SourceCommit -cnotmatch '^[0-9a-f]{40}$') { throw 'PACKAGE_SOURCE_COMMIT_INVALID: SourceCommit must be a 40-character lowercase commit SHA' }
$sourceHead = Get-TPMReleasePackageSourceCommitV1 -SourceRoot $sourceRootFull
if (-not $SourceCommit) { $SourceCommit = $sourceHead }
elseif ($SourceCommit -cne $sourceHead) { throw 'PACKAGE_SOURCE_COMMIT_MISMATCH: -SourceCommit is not the commit that the source folder is on, so no package was built. Check out that commit in the source folder, or leave -SourceCommit out.' }
$directoryEntries = @(Get-TPMReleasePackageDirectoryEntriesV1 -FileMap $fileMap)
$temporaryPath = Join-Path $outputParent ('.tpm-package-{0}.tmp' -f [guid]::NewGuid().ToString('N'))
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

try {
    $archive = [System.IO.Compression.ZipFile]::Open($temporaryPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($directory in $directoryEntries) { $archive.CreateEntry($directory) | Out-Null }
        foreach ($item in $fileMap) {
            if ($null -ne $item.PSObject.Properties['Generated']) { continue }
            $sourcePath = Join-Path $sourceRootFull ($item.SourcePath.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
            if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) { throw "PACKAGE_SOURCE_FILE_MISSING: '$($item.SourcePath)'" }
            if ([System.IO.Path]::GetExtension([string]$item.ZipPath) -ieq '.md' -and [System.IO.File]::ReadAllText($sourcePath).Contains('[SCREENSHOT:')) {
                throw "PACKAGE_DOCUMENTATION_PLACEHOLDER: '$($item.ZipPath)' contains an unresolved screenshot placeholder"
            }
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $sourcePath, $item.ZipPath, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
        # Which package this is and which commit it was built from, so a support package can name them.
        $identityJson = [ordered]@{
            PackageId = ('tpm-{0}-{1}' -f (($ExpectedDisplayVersion -replace '[^A-Za-z0-9.]+', '-').Trim('-')), $SourceCommit.Substring(0, 12))
            SourceCommit = $SourceCommit
            ScriptSha256 = (Get-FileHash -LiteralPath (Join-Path $sourceRootFull 'TeknoParrot-Manager.ps1') -Algorithm SHA256).Hash
        } | ConvertTo-Json
        $identityEntry = $archive.CreateEntry('TPM-PackageIdentity.json', [System.IO.Compression.CompressionLevel]::Optimal)
        $identityStream = $identityEntry.Open()
        try {
            $identityWriter = New-Object System.IO.StreamWriter($identityStream, (New-Object System.Text.UTF8Encoding($false)))
            try { $identityWriter.Write($identityJson) } finally { $identityWriter.Dispose() }
        } finally { $identityStream.Dispose() }
    } finally { $archive.Dispose() }

    $validation = Test-TPMReleasePackageArchiveV1 -ZipPath $temporaryPath -SourceRoot $sourceRootFull -ExpectedDisplayVersion $ExpectedDisplayVersion
    [System.IO.File]::Move($temporaryPath, $outputFull)
    return [pscustomobject]@{
        ZipPath = $outputFull
        EntryCount = $validation.EntryCount
        FileCount = $validation.FileCount
        CrosshairPngCount = $validation.CrosshairPngCount
        PathLeakCount = $validation.PathLeakCount
        ExpectedVersion = $validation.ExpectedVersion
        Valid = $validation.Valid
    }
} finally {
    if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) { Remove-Item -LiteralPath $temporaryPath -Force }
}
