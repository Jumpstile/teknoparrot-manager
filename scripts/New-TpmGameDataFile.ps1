<#
Builds the game data files for one release: the game-rules file (TpmGameRulesV1) from scripts\TpmGameSupportDecisions.json and, when scripts\TpmGameSupportRows.json
exists, the game support file (TpmGameSupportV1) from the rows written there by hand. Owner tool. Run it, then sign each result with scripts\Sign-TpmGameData.ps1.
It reads files and writes the two data files; nothing else. It never downloads anything. Both files get the same -Version number.

What goes in (data only; see docs\GAME-RULES-UPDATE.md):
  Games       one row per game whose decision is guided / needs-own-archive / not-supported / register-only AND is a human decision (Hand: a hand reason
              in the overrides file). The other games get their support level from the saved guide at run time (Get-TpmGuideSupportLevel), so the
              signed file carries only the reviewed exceptions.
              Decisions that TPM backs with code (tpm-applies-patch, tpm-checks-files, tpm-warns) are NOT included: data cannot add code.
  GpuWarnings the games the decisions file marks as not working on a graphics card maker (Status NO, Action warning).
Rows that do not pass the same plain-text rules TPM enforces are skipped and listed, never silently changed.
The file is written as ASCII with LF line endings and no BOM, exactly the bytes that get signed.

The game support file (see docs\ADDING-NEW-GAMES.md): the six lists (PathLimits, FileVersionPins, GpuWarnings, ThirdPartyNotes, Recipes, Steps) are copied from the rows file, because a short
folder name, a file's CRC or a recipe hash is a human choice or a measurement and is never guessed. Each row is checked with the same strict rules TPM uses (taken from TeknoParrot-Manager.ps1).
Anything unfinished or wrong is printed as "needs owner input" and the support file is NOT written, so there is nothing to sign. With -TeknoParrotPath the drift check
(scripts\Test-TpmCatalogDrift.ps1) runs, and each profile it flags prints "may need a new step kind"; the owner must mark each one in the rows file ("Marks") before the file is written.
For every step and recipe row the oldest TPM release that can use it is printed (or that none can yet), so the owner sees which players will be told to update TPM.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateRange(1, 100000000)][int]$Version,
    [string]$DecisionsPath = '',
    [string]$OutputPath = '',
    [string]$PreviousPath = '',
    [string]$SupportRowsPath = '',
    [string]$SupportOutputPath = '',
    [string]$PreviousSupportPath = '',
    [string]$TeknoParrotPath = '',
    [string]$ManagerScriptPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($DecisionsPath)) { $DecisionsPath = Join-Path $PSScriptRoot 'TpmGameSupportDecisions.json' }
$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputPath)) { $OutputPath = Join-Path $repoRoot 'game-data\TpmGameRules.json' }
if ([string]::IsNullOrWhiteSpace($SupportRowsPath)) { $SupportRowsPath = Join-Path $PSScriptRoot 'TpmGameSupportRows.json' }
if ([string]::IsNullOrWhiteSpace($SupportOutputPath)) { $SupportOutputPath = Join-Path (Split-Path -Parent $OutputPath) 'TpmGameSupportV1.json' }
if ([string]::IsNullOrWhiteSpace($ManagerScriptPath)) { $ManagerScriptPath = Join-Path $repoRoot 'TeknoParrot-Manager.ps1' }

$profilePattern = '^[A-Za-z0-9][A-Za-z0-9_-]{0,79}$'
$dataDispositions = @('guided', 'needs-own-archive', 'not-supported', 'register-only')
$vendors = @('AMD', 'Intel', 'NVIDIA')

$decisions = Get-Content -LiteralPath $DecisionsPath -Raw -Encoding UTF8 | ConvertFrom-Json
$games = New-Object System.Collections.Generic.List[object]
$gpu = New-Object System.Collections.Generic.List[object]
$skipped = New-Object System.Collections.Generic.List[string]
$seenGame = New-Object 'System.Collections.Generic.HashSet[string]'
$seenGpu = New-Object 'System.Collections.Generic.HashSet[string]'

foreach ($row in @($decisions.Profiles)) {
    if ([string]$row.Disposition -cnotin $dataDispositions -or -not ($row.PSObject.Properties['Hand'] -and [bool]$row.Hand)) { continue }
    $name = [string]$row.Profile
    $reason = [string]$row.Reason
    if (-not [regex]::IsMatch($name, $profilePattern) -or -not [regex]::IsMatch($reason, '^[\x20-\x7E]{1,300}$') -or -not $seenGame.Add($name.ToLowerInvariant())) {
        [void]$skipped.Add("Games: $name"); continue
    }
    $games.Add([ordered]@{ Profile = $name; Disposition = [string]$row.Disposition; Reason = $reason })
}
foreach ($row in @($decisions.Graphics)) {
    if ([string]$row.Status -cne 'NO' -or [string]$row.Action -cne 'warning') { continue }
    $name = [string]$row.Profile
    $vendor = [string]$row.Vendor
    if ($vendor -cnotin $vendors -or -not [regex]::IsMatch($name, $profilePattern) -or -not $seenGpu.Add(($vendor + '|' + $name.ToLowerInvariant()))) {
        [void]$skipped.Add("GpuWarnings: $vendor $name"); continue
    }
    $gpu.Add([ordered]@{ Profile = $name; Vendor = $vendor })
}

$sortedGames = @($games | Sort-Object { $_.Profile }, { $_.Disposition })
$sortedGpu = @($gpu | Sort-Object { $_.Vendor }, { $_.Profile })
$document = [ordered]@{ Format = 'TpmGameRulesV1'; Version = $Version; Games = $sortedGames; GpuWarnings = $sortedGpu }
$json = (ConvertTo-Json -InputObject $document -Depth 6) -replace "`r`n", "`n"
if (-not $json.EndsWith("`n")) { $json += "`n" }
if ($json -cmatch '[^\x09\x0A\x20-\x7E]') { throw 'The built file holds a character outside plain ASCII; nothing was written.' }

# The previous file is read first: it is often the very file this run overwrites (the default output), and the comparison must be with the old content.
$previous = $null
if (-not [string]::IsNullOrWhiteSpace($PreviousPath) -and (Test-Path -LiteralPath $PreviousPath -PathType Leaf)) {
    $previous = Get-Content -LiteralPath $PreviousPath -Raw -Encoding UTF8 | ConvertFrom-Json
}

$outDir = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($outDir)) { [void][System.IO.Directory]::CreateDirectory($outDir) }
[System.IO.File]::WriteAllBytes($OutputPath, [System.Text.Encoding]::ASCII.GetBytes($json))

Write-Host ("Wrote {0}: version {1}, {2} game rows, {3} graphics warnings." -f $OutputPath, $Version, $sortedGames.Count, $sortedGpu.Count)
foreach ($item in $skipped) { Write-Host "  skipped (not plain text or duplicate): $item" }
if ($null -ne $previous) {
    if ([int64]$previous.Version -ge $Version) { Write-Warning "The previous file is version $($previous.Version); TPM only accepts a higher version than the one in use." }
    $before = @{}; foreach ($row in @($previous.Games)) { $before[[string]$row.Profile] = "$($row.Disposition)|$($row.Reason)" }
    $added = 0; $changed = 0
    foreach ($row in $sortedGames) {
        if (-not $before.ContainsKey($row.Profile)) { $added++ } elseif ($before[$row.Profile] -cne "$($row.Disposition)|$($row.Reason)") { $changed++ }
    }
    $nowNames = @{}; foreach ($row in $sortedGames) { $nowNames[$row.Profile] = $true }
    $removed = @($before.Keys | Where-Object { -not $nowNames.ContainsKey($_) }).Count
    Write-Host ("Compared with version {0}: {1} added, {2} changed, {3} removed." -f $previous.Version, $added, $changed, $removed)
}
function Get-SupportRows { param($Rows, [string]$Name) if ($Rows.PSObject.Properties[$Name]) { return @($Rows.$Name) } return @() }
function Get-SupportRowKey { param($Row, [string]$Key) return (@($Key.Split(',') | ForEach-Object { [string]$Row.$_ }) -join '|') }

if (Test-Path -LiteralPath $SupportRowsPath -PathType Leaf) {
    . (Join-Path $PSScriptRoot 'Import-TpmGameRulesChecks.ps1')
    $spec = Get-TpmGameRulesSupportSpec
    $rows = Get-Content -LiteralPath $SupportRowsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $needs = New-Object System.Collections.Generic.List[string]
    $lists = [ordered]@{}
    foreach ($list in $spec.Lists.Keys) {
        $lists[$list] = @(Get-SupportRows $rows $list)
        for ($i = 0; $i -lt $lists[$list].Count; $i++) {
            $why = Test-TpmGameRulesShape -Value $lists[$list][$i] -Shape $spec.Lists[$list].Row -Where ('{0}[{1}]' -f $list, $i)
            if ($why) { [void]$needs.Add('needs owner input: ' + $why) }
        }
    }
    # The owner's answer for each profile the drift check flags: "needs nothing", "data row" (a row names it) or "new kind" (a TPM release is needed).
    $marks = @{}
    foreach ($mark in (Get-SupportRows $rows 'Marks')) {
        if ($mark -isnot [pscustomobject] -or -not $mark.PSObject.Properties['Profile'] -or -not $mark.PSObject.Properties['Mark'] -or [string]$mark.Mark -cnotin 'needs nothing', 'data row', 'new kind') {
            [void]$needs.Add('needs owner input: each Marks row must be {"Profile": <code>, "Mark": "needs nothing" or "data row" or "new kind"}.'); continue
        }
        $marks[[string]$mark.Profile] = [string]$mark.Mark
    }
    $named = @(foreach ($list in $lists.Keys) { foreach ($row in $lists[$list]) { foreach ($field in 'Profile', 'ProfileId', 'Target') { if ($row.PSObject.Properties[$field]) { [string]$row.$field } } } })
    foreach ($code in @($marks.Keys | Where-Object { $marks[$_] -ceq 'data row' -and $_ -cnotin $named })) { [void]$needs.Add(('needs owner input: {0} is marked "data row" but no row names it.' -f $code)) }
    if ($TeknoParrotPath) {
        $driftReport = Join-Path ([System.IO.Path]::GetTempPath()) ('tpm-drift-' + [guid]::NewGuid().ToString('N') + '.md')
        try {
            $null = & (Join-Path $PSScriptRoot 'Test-TpmCatalogDrift.ps1') -ProfilesPath $TeknoParrotPath -ReportPath $driftReport 6>$null
            $section = ''
            foreach ($line in [System.IO.File]::ReadAllLines($driftReport)) {
                if ($line.StartsWith('## ')) { $section = $line.Substring(3); continue }
                if ($section -cnotin 'Needs a decision', 'Shared game files' -or -not ($line -cmatch '^\| (?<a>[^|]+?) \| (?<b>[^|]+?) \| (?<c>[^|]+?) \|$') -or $Matches.a -cin 'Profile', 'Game file') { continue }
                $code = if ($section -ceq 'Needs a decision') { $Matches.a } else { $Matches.b -replace ' \(.*$', '' }
                $reason = if ($section -ceq 'Needs a decision') { $Matches.c } else { 'it shares the game file {0} with {1}' -f $Matches.a, $Matches.c }
                Write-Host ('may need a new step kind: {0}: {1} (TPM release required)' -f $code, $reason)
                if (-not $marks.ContainsKey($code)) { [void]$needs.Add(('needs owner input: mark {0} in Marks as "needs nothing", "data row" or "new kind".' -f $code)) }
            }
        } finally { Remove-Item -LiteralPath $driftReport -Force -ErrorAction SilentlyContinue }
    }
    if ($needs.Count -eq 0) {
        foreach ($step in $lists.Steps) { Write-Host ('  Steps {0}/{1}: {2}' -f $step.Target, $step.Kind, $(if ($spec.Kinds.Contains([string]$step.Kind)) { 'first known in ' + $spec.Kinds[[string]$step.Kind].Since } else { 'no TPM release knows this kind yet (TPM release required)' })) }
        foreach ($recipe in $lists.Recipes) { Write-Host ('  Recipes {0}: {1}' -f $recipe.Id, $(if (@($recipe.Operations | Where-Object { $_.Type -cnotin $spec.OperationTypes }).Count -gt 0) { 'no TPM release can apply these operations yet (TPM release required)' } else { 'every operation is known' })) }
        $document = [ordered]@{ Format = 'TpmGameSupportV1'; Version = $Version }
        foreach ($list in $lists.Keys) { $document[$list] = @($lists[$list]) }
        $supportJson = ((ConvertTo-Json -InputObject $document -Depth 12) -replace "`r`n", "`n") + "`n"
        $supportBytes = [System.Text.Encoding]::ASCII.GetBytes($supportJson)
        if ($supportJson -cmatch '[^\x09\x0A\x20-\x7E]') { [void]$needs.Add('needs owner input: the rows hold a character outside plain ASCII.') }
        else {
            $verdict = Test-TpmGameRulesSupportDocument -DataBytes $supportBytes -ProgramRoot $repoRoot
            if (-not $verdict.Valid) { [void]$needs.Add('needs owner input: ' + $verdict.Error) }
        }
    }
    if ($needs.Count -gt 0) {
        foreach ($line in $needs) { Write-Host $line }
        throw ('{0} thing(s) need owner input, so {1} was not written and there is nothing to sign for it. The game rules file above was written as usual.' -f $needs.Count, $SupportOutputPath)
    }
    # As with the rules file, the previous file is read before anything is written: it is often the very file this run overwrites.
    $previousSupport = $null
    if (-not [string]::IsNullOrWhiteSpace($PreviousSupportPath) -and (Test-Path -LiteralPath $PreviousSupportPath -PathType Leaf)) { $previousSupport = Get-Content -LiteralPath $PreviousSupportPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $SupportOutputPath))
    [System.IO.File]::WriteAllBytes($SupportOutputPath, $supportBytes)
    Write-Host ('Wrote {0}: version {1}, {2}.' -f $SupportOutputPath, $Version, ((@($spec.Lists.Keys) | ForEach-Object { '{0} {1}' -f $lists[$_].Count, $_ }) -join ', '))
    if ($null -ne $previousSupport) {
        if ([int64]$previousSupport.Version -ge $Version) { Write-Warning "The previous game support file is version $($previousSupport.Version); TPM only accepts a higher version than the one in use." }
        foreach ($list in $spec.Lists.Keys) {
            $key = [string]$spec.Lists[$list].Key
            $before = @{}; foreach ($row in (Get-SupportRows $previousSupport $list)) { $before[(Get-SupportRowKey $row $key)] = ConvertTo-Json -InputObject $row -Depth 12 -Compress }
            $now = @{}; foreach ($row in $lists[$list]) { $now[(Get-SupportRowKey $row $key)] = ConvertTo-Json -InputObject $row -Depth 12 -Compress }
            $diff = [ordered]@{
                added   = @($now.Keys | Where-Object { -not $before.ContainsKey($_) } | Sort-Object)
                changed = @($now.Keys | Where-Object { $before.ContainsKey($_) -and $before[$_] -cne $now[$_] } | Sort-Object)
                removed = @($before.Keys | Where-Object { -not $now.ContainsKey($_) } | Sort-Object)
            }
            Write-Host ('{0}: {1} added, {2} changed, {3} removed.' -f $list, $diff.added.Count, $diff.changed.Count, $diff.removed.Count)
            foreach ($what in $diff.Keys) { foreach ($item in $diff[$what]) { Write-Host ('  {0}: {1}' -f $what, $item) } }
        }
    }
} else {
    Write-Host ('No {0}, so no game support file was written.' -f $SupportRowsPath)
}
Write-Host 'Next: sign each file you will publish with scripts\Sign-TpmGameData.ps1 (the private key stays outside the repository).'
