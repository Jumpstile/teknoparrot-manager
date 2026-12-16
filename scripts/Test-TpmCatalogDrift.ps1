<#
Repo tool (not shipped to players): what changed in a TeknoParrot folder since the
pinned catalog snapshot, and which new games need a person to decide something.

Reads (nothing is run or changed):
  -ProfilesPath          a TeknoParrot folder, a folder that holds GameProfiles, or a GameProfiles folder
  -DecisionsPath         scripts\TpmGameSupportDecisions.json (default)
  -SnapshotManifestPath  the pinned snapshot-manifest.json (default: the newest one under contracts\snapshots)
Writes only what you name:
  -ReportPath            a Markdown report
  -WriteFactsPath        facts only (code, emulator type, executable name, revision) of every profile, to refresh testdata\
  -MarkdownPath          writes the game support page to a scratch file through scripts\New-TpmGameCoverage.ps1 (needs -GuidePath, the guide page or its game-data JSON; docs\GAME-SUPPORT.md is written by hand and is refused)
  -GameDiscoveryPath     opt-in: GameDiscovery\catalog.json. Compares every entry's variants (game file, test file, directoryHints, requiredFiles) with the profile's ExecutableName, with GameSetup\<code>.xml (-GameSetupPath) and with the Eggman identity (-DatFixturePath, a testdata\real-game-registration-fixture.json shaped file). Report only: it changes no exit code and TeknoParrot Manager does not read these files at run time.
  -DiscoveryReportPath   where the cross-check report is written (it is always printed in short)

Each profile resolves to a decision:
  Recorded       the decisions file has a row for the code
  FamilyDefault  no row, but the emulator type (loader) has rows, so the profile gets that family's usual handling
  GenericDefault no row and no family: TeknoParrot Manager still registers it and writes a plain Game Notes entry (register-only)
A new profile that resolves to GenericDefault needs a decision, so the exit code is 1. So does a new or changed profile that names the same game file as a profile of another emulator type when the two are not a known TeknoChi twin pair (registration would have to guess between them). Anything else exits 0.
Changed profiles are compared with the snapshot by the snapshot's own semantic hash (formatting-only changes do not count).
#>
[CmdletBinding()]
param(
    [string]$ProfilesPath = '',
    [string]$DecisionsPath = '',
    [string]$SnapshotManifestPath = '',
    [string]$ReportPath = '',
    [string]$WriteFactsPath = '',
    [string]$TeknoParrotVersion = '',
    [string]$GuidePath = '',
    [string]$MarkdownPath = '',
    [string]$GameDiscoveryPath = '',
    [string]$GameSetupPath = '',
    [string]$DatFixturePath = '',
    [string]$DiscoveryReportPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$toolFolder = Split-Path -Parent $MyInvocation.MyCommand.Path

# The snapshot tools' shared hash functions, taken from their common file as text so there is one definition.
$snapshotToolText = [System.IO.File]::ReadAllText((Join-Path $toolFolder 'TpmReleaseCatalogSnapshot.Common.ps1'))
$snapshotAst = [System.Management.Automation.Language.Parser]::ParseInput($snapshotToolText, [ref]$null, [ref]$null)
$wantedFunctions = @('Get-TpmSnapshotSha256Bytes', 'ConvertTo-TpmXmlEscaped', 'ConvertTo-TpmCanonicalXmlNode', 'Get-TpmSemanticHash')
$functionAsts = @($snapshotAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $wantedFunctions -contains $n.Name }, $true))
if ($functionAsts.Count -ne $wantedFunctions.Count) { throw 'The snapshot common file no longer has the hash functions this tool reuses.' }
. ([scriptblock]::Create((@($functionAsts | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n")))

# The product's known-twin check (a TeknoChi profile and its older profile may share a game file), taken from the product script as text so there is one rule.
$productAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $toolFolder '..\TeknoParrot-Manager.ps1'), [ref]$null, [ref]$null)
$twinNames = @('Get-TpmTeknoChiTwinTable', 'Test-TpmKnownTwinPair', 'Read-Xml', 'Get-TpmTeknoParrotMetadataFacts', 'Get-TpmGameRulesSteps')
$twinAsts = @($productAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $twinNames -contains $n.Name }, $true))
if ($twinAsts.Count -ne $twinNames.Count) { throw 'TeknoParrot-Manager.ps1 no longer has the twin functions this tool reuses.' }
. ([scriptblock]::Create((@($twinAsts | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n")))
Set-Alias -Name Write-Log -Value Write-Verbose   # the reused functions log; this tool only reports its own findings

function Find-TpmDriftProfilesDir {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { throw "The profiles folder does not exist: $Path" }
    $direct = Join-Path $Path 'GameProfiles'
    if (Test-Path -LiteralPath $direct -PathType Container) { return $direct }
    if (@(Get-ChildItem -LiteralPath $Path -Filter '*.xml' -File -ErrorAction SilentlyContinue).Count -gt 0) { return $Path }
    $found = @(Get-ChildItem -LiteralPath $Path -Directory -Recurse -Filter 'GameProfiles' -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } | Select-Object -First 1)
    if ($found.Count -eq 0) { throw "No GameProfiles folder was found under: $Path" }
    return $found[0].FullName
}

# One fact row per profile file. A file that does not read as XML is listed as unreadable, never skipped.
function Get-TpmDriftProfileFacts {
    param([Parameter(Mandatory)][string]$ProfilesDir)
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($file in @(Get-ChildItem -LiteralPath $ProfilesDir -Filter '*.xml' -File | Sort-Object Name)) {
        $row = [ordered]@{ Code = $file.BaseName; EmulatorType = ''; ExecutableName = ''; GameProfileRevision = ''; SemanticSha256 = ''; Unreadable = '' }
        try {
            $doc = New-Object System.Xml.XmlDocument
            $doc.XmlResolver = $null
            $doc.Load($file.FullName)
            $field = { param($name) $node = $doc.SelectSingleNode('/GameProfile/' + $name); if ($null -ne $node) { $node.InnerText.Trim() } else { '' } }
            $row.EmulatorType = & $field 'EmulatorType'
            $row.ExecutableName = & $field 'ExecutableName'
            $row.GameProfileRevision = & $field 'GameProfileRevision'
            $row.SemanticSha256 = Get-TpmSemanticHash -Path $file.FullName
        } catch { $row.Unreadable = [string]$_.Exception.Message }
        [void]$rows.Add([pscustomobject]$row)
    }
    return $rows.ToArray()
}

# Lookup tables over the decisions file: one decision per recorded code, and a usual handling per emulator type (loader) with rows.
function Get-TpmCatalogDecisionIndex {
    param([Parameter(Mandatory)]$Decisions)
    $byProfile = @{}
    $loaderCounts = @{}
    foreach ($row in @($Decisions.Profiles)) {
        $byProfile[[string]$row.Profile] = $row
        $loader = [string]$row.Loader
        if (-not $loader -or $loader -ieq 'Unspecified') { continue }
        if (-not $loaderCounts.ContainsKey($loader)) { $loaderCounts[$loader] = @{} }
        $disposition = [string]$row.Disposition
        $loaderCounts[$loader][$disposition] = 1 + [int]$loaderCounts[$loader][$disposition]
    }
    $loaderDefault = @{}
    foreach ($loader in $loaderCounts.Keys) {
        $loaderDefault[$loader] = [string](@($loaderCounts[$loader].GetEnumerator() | Sort-Object @{ Expression = { $_.Value }; Descending = $true }, @{ Expression = { $_.Key } })[0].Key)
    }
    # The ROM-set loaders have no rows of their own: the decisions file says they are covered by the ROM family decisions, so registering is their handling.
    foreach ($loader in @($Decisions.Scope.ExcludedLoaders)) { if (-not $loaderDefault.ContainsKey([string]$loader)) { $loaderDefault[[string]$loader] = 'register-only' } }
    # Register-only loaders have no per-game decisions and no special setup.
    foreach ($loader in @($Decisions.Scope.RegisterOnlyLoaders)) { if ($loader -and -not $loaderDefault.ContainsKey([string]$loader)) { $loaderDefault[[string]$loader] = 'register-only' } }
    return [pscustomobject]@{ ByProfile = $byProfile; LoaderDefault = $loaderDefault }
}

# The decision for one profile code. Never throws and never returns nothing: a code with no row and no family still gets the generic default.
function Get-TpmCatalogDecision {
    param([Parameter(Mandatory)][string]$Code, [string]$EmulatorType = '', [Parameter(Mandatory)]$Index)
    if ($Index.ByProfile.ContainsKey($Code)) {
        $row = $Index.ByProfile[$Code]
        return [pscustomobject]@{ Code = $Code; Source = 'Recorded'; Disposition = [string]$row.Disposition; Family = [string]$row.Loader }
    }
    if ($EmulatorType -and $Index.LoaderDefault.ContainsKey($EmulatorType)) {
        return [pscustomobject]@{ Code = $Code; Source = 'FamilyDefault'; Disposition = [string]$Index.LoaderDefault[$EmulatorType]; Family = $EmulatorType }
    }
    return [pscustomobject]@{ Code = $Code; Source = 'GenericDefault'; Disposition = 'register-only'; Family = '' }
}

function Compare-TpmCatalogDrift {
    param([Parameter(Mandatory)][object[]]$Facts, [Parameter(Mandatory)]$Manifest, [Parameter(Mandatory)]$Index, [string]$ProfilesDir = '')
    $pinned = @{}
    foreach ($file in @($Manifest.Files)) { if ([string]$file.Root -eq 'GameProfiles') { $pinned[[string]$file.ProfileCode] = [string]$file.SemanticSha256 } }
    $current = @{}
    foreach ($fact in $Facts) { $current[[string]$fact.Code] = $fact }
    $new = New-Object System.Collections.Generic.List[object]
    $changed = New-Object System.Collections.Generic.List[string]
    $needsDecision = New-Object System.Collections.Generic.List[object]
    foreach ($code in @($current.Keys | Sort-Object)) {
        $fact = $current[$code]
        if (-not $pinned.ContainsKey($code)) {
            $decision = Get-TpmCatalogDecision -Code $code -EmulatorType ([string]$fact.EmulatorType) -Index $Index
            $item = [pscustomobject]@{ Code = $code; EmulatorType = [string]$fact.EmulatorType; Source = $decision.Source; Disposition = $decision.Disposition; Family = $decision.Family; Unreadable = [string]$fact.Unreadable }
            [void]$new.Add($item)
            if ($decision.Source -eq 'GenericDefault' -or $item.Unreadable) { [void]$needsDecision.Add($item) }
        } elseif ($fact.Unreadable) {
            # A pinned profile that no longer reads as XML cannot be compared, so a person must look at it.
            [void]$needsDecision.Add([pscustomobject]@{ Code = $code; EmulatorType = [string]$fact.EmulatorType; Source = 'Pinned'; Disposition = ''; Family = ''; Unreadable = [string]$fact.Unreadable })
        } elseif ($pinned[$code] -cne [string]$fact.SemanticSha256) {
            [void]$changed.Add($code)
        }
    }

    # A new or changed profile that names a game file another emulator type's profile also names (and is not its known twin) makes registration guess between the two.
    $byFile = @{}
    foreach ($fact in $Facts) {
        if ($fact.Unreadable) { continue }
        foreach ($file in @(([string]$fact.ExecutableName) -split ';' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })) {
            if (-not $byFile.ContainsKey($file)) { $byFile[$file] = New-Object System.Collections.Generic.List[object] }
            [void]$byFile[$file].Add($fact)
        }
    }
    $touched = @($new | ForEach-Object { $_.Code }) + @($changed)
    $shared = New-Object System.Collections.Generic.List[object]
    $seenPairs = @{}
    foreach ($file in @($byFile.Keys | Sort-Object)) {
        foreach ($fact in $byFile[$file]) {
            if ($touched -notcontains [string]$fact.Code) { continue }
            foreach ($other in $byFile[$file]) {
                if ([string]$other.EmulatorType -ieq [string]$fact.EmulatorType -or (Test-TpmKnownTwinPair -CodeA ([string]$fact.Code) -CodeB ([string]$other.Code) -GameProfilesDir $ProfilesDir)) { continue }
                $pair = $file + '|' + ((@([string]$fact.Code, [string]$other.Code) | Sort-Object) -join '|')
                if ($seenPairs.ContainsKey($pair)) { continue }
                $seenPairs[$pair] = $true
                [void]$shared.Add([pscustomobject]@{ File = $file; Code = [string]$fact.Code; EmulatorType = [string]$fact.EmulatorType; OtherCode = [string]$other.Code; OtherEmulatorType = [string]$other.EmulatorType })
            }
        }
    }
    # The same ZIP named by several profiles of ONE emulator type (Bank Panic and its clone share bankp.zip): registration cannot tell them apart by file name,
    # so every such cluster with a new or changed profile is listed. Information for a person; it does not change the exit code.
    $zipClusters = New-Object System.Collections.Generic.List[object]
    foreach ($file in @($byFile.Keys | Where-Object { $_ -like '*.zip' } | Sort-Object)) {
        foreach ($group in @($byFile[$file] | Group-Object { [string]$_.EmulatorType } | Sort-Object Name)) {
            $codes = @($group.Group | ForEach-Object { [string]$_.Code } | Sort-Object -Unique)
            if ($codes.Count -lt 2 -or @($codes | Where-Object { $touched -contains $_ }).Count -eq 0) { continue }
            [void]$zipClusters.Add([pscustomobject]@{ File = $file; EmulatorType = [string]$group.Name; Codes = $codes })
        }
    }
    $removed = @($pinned.Keys | Where-Object { -not $current.ContainsKey($_) } | Sort-Object)
    return [pscustomobject]@{ New = $new.ToArray(); Removed = $removed; Changed = $changed.ToArray(); NeedsDecision = $needsDecision.ToArray(); SharedFile = $shared.ToArray(); SharedZip = $zipClusters.ToArray(); PinnedCount = $pinned.Count; CurrentCount = $current.Count }
}

function Get-TpmCatalogDriftReport {
    param([Parameter(Mandatory)]$Drift, [string]$Version = '', [string]$PinnedVersion = '')
    $nl = "`r`n"
    $cap = 150
    $list = { param($items) if (@($items).Count -eq 0) { '(none)' } else { (@($items | Select-Object -First $cap) -join ', ') + $(if (@($items).Count -gt $cap) { ' ... and ' + (@($items).Count - $cap) + ' more' } else { '' }) } }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('# TeknoParrot catalog drift' + $nl + $nl)
    [void]$sb.Append(('Checked: TeknoParrot {0} ({1} profiles). Pinned snapshot: {2} ({3} profiles).' -f $(if ($Version) { $Version } else { '(version not given)' }), $Drift.CurrentCount, $(if ($PinnedVersion) { $PinnedVersion } else { '(unknown)' }), $Drift.PinnedCount) + $nl + $nl)
    if (@($Drift.NeedsDecision).Count -gt 0) {
        [void]$sb.Append('## Needs a decision' + $nl + $nl)
        [void]$sb.Append('These new profiles have no recorded decision and no emulator type TeknoParrot Manager knows (or the file cannot be read). TeknoParrot Manager still registers them and writes a plain Game Notes entry; a person must check whether the emulator type needs its own checks.' + $nl + $nl)
        [void]$sb.Append('| Profile | Emulator type | Why |' + $nl + '|---|---|---|' + $nl)
        foreach ($item in $Drift.NeedsDecision) {
            [void]$sb.Append(('| {0} | {1} | {2} |' -f $item.Code, $(if ($item.EmulatorType) { $item.EmulatorType } else { '(none)' }), $(if ($item.Unreadable) { 'not readable: ' + $item.Unreadable } else { 'new emulator type' })) + $nl)
        }
        [void]$sb.Append($nl)
    } else {
        [void]$sb.Append('Nothing needs a decision.' + $nl + $nl)
    }
    if (@($Drift.SharedFile).Count -gt 0) {
        [void]$sb.Append('## Shared game files' + $nl + $nl)
        [void]$sb.Append('These new or changed profiles name a game file that a profile of another emulator type also names, and they are not a known twin pair. Registration has to guess between them by folder name. Pair them in the TeknoChi twin table if they are the same game, or decide what should happen.' + $nl + $nl)
        [void]$sb.Append('| Game file | Profile | Also named by |' + $nl + '|---|---|---|' + $nl)
        foreach ($item in $Drift.SharedFile) { [void]$sb.Append(('| {0} | {1} ({2}) | {3} ({4}) |' -f $item.File, $item.Code, $item.EmulatorType, $item.OtherCode, $item.OtherEmulatorType) + $nl) }
        [void]$sb.Append($nl)
    }
    if (@($Drift.SharedZip).Count -gt 0) {
        [void]$sb.Append('## Shared ZIPs (same emulator type)' + $nl + $nl)
        [void]$sb.Append('Each ZIP below is the game file of several profiles of one emulator type, and at least one profile is new or changed. TeknoParrot Manager registers one of them only when the Eggman list or the folder name proves which game it is, and lists the others as not registered. Information only; it does not change the exit code.' + $nl + $nl)
        [void]$sb.Append('| Game file | Emulator type | Profiles |' + $nl + '|---|---|---|' + $nl)
        foreach ($item in $Drift.SharedZip) { [void]$sb.Append(('| {0} | {1} | {2} |' -f $item.File, $item.EmulatorType, (@($item.Codes) -join ', ')) + $nl) }
        [void]$sb.Append($nl)
    }
    $byFamily = @($Drift.New | Where-Object { $_.Source -ne 'GenericDefault' } | Group-Object { if ($_.Family) { $_.Family } else { '(none)' } } | Sort-Object Name)
    [void]$sb.Append(('## New profiles ({0})' -f @($Drift.New).Count) + $nl + $nl)
    [void]$sb.Append('New profiles that have a recorded decision or fit a family default (handled with no change):' + $nl + $nl)
    foreach ($group in $byFamily) { [void]$sb.Append(('- {0}: {1}' -f $group.Name, (& $list @($group.Group | ForEach-Object { $_.Code }))) + $nl) }
    if ($byFamily.Count -eq 0) { [void]$sb.Append('- (none)' + $nl) }
    [void]$sb.Append($nl + ('## Removed profiles ({0})' -f @($Drift.Removed).Count) + $nl + $nl + (& $list $Drift.Removed) + $nl + $nl)
    [void]$sb.Append(('## Changed profiles ({0})' -f @($Drift.Changed).Count) + $nl + $nl + (& $list $Drift.Changed) + $nl + $nl)
    [void]$sb.Append('Changed means the profile differs from the pinned snapshot by more than formatting. Compared with the snapshot, not with last week.' + $nl)
    return $sb.ToString()
}

# --- Opt-in, report only: GameDiscovery\catalog.json against GameSetup, the profile and the Eggman identity -------------------------------
# TeknoParrot Manager reads none of these files to decide anything; this only shows where they and the profiles disagree.
function Get-TpmDiscoveryLeaf {
    param([string]$Path)
    $text = ([string]$Path).Trim().Replace('\', '/')
    if (-not $text) { return '' }
    return $text.Substring($text.LastIndexOf('/') + 1).ToLowerInvariant()
}

# A field of a JSON row, or $null when the row does not have it (the script runs in strict mode).
function Get-TpmDiscoveryField {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function Compare-TpmGameDiscovery {
    param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][object[]]$Facts, [string]$SetupDir = '', $DatFixture = $null)
    $factByCode = @{}
    foreach ($fact in $Facts) { $factByCode[([string]$fact.Code).ToLowerInvariant()] = $fact }
    $datByCode = @{}
    if ($null -ne $DatFixture) {
        foreach ($game in @($DatFixture.Games)) {
            foreach ($slot in @('GameProfile', 'GameProfile2')) {
                $datCode = ([string](Get-TpmDiscoveryField $game $slot)).Trim().ToLowerInvariant()
                if (-not $datCode) { continue }
                if (-not $datByCode.ContainsKey($datCode)) { $datByCode[$datCode] = New-Object System.Collections.Generic.List[object] }
                [void]$datByCode[$datCode].Add([pscustomobject]@{ Game = $game; First = ($slot -eq 'GameProfile') })
            }
        }
    }
    $text = { param($doc, $xpath) $node = $doc.SelectSingleNode($xpath); if ($null -ne $node) { $node.InnerText } else { '' } }
    $disagreements = New-Object System.Collections.Generic.List[object]
    $noProfile = New-Object System.Collections.Generic.List[string]
    $noSetup = New-Object System.Collections.Generic.List[string]
    $noDat = New-Object System.Collections.Generic.List[string]
    $compared = @{}
    foreach ($entry in @($Catalog.entries)) {
        $code = [string](Get-TpmDiscoveryField $entry 'gameId')
        $key = $code.ToLowerInvariant()
        $issues = New-Object System.Collections.Generic.List[string]
        $profileFiles = @()
        if ($factByCode.ContainsKey($key)) { $profileFiles = @(([string]$factByCode[$key].ExecutableName) -split '[;|]' | ForEach-Object { Get-TpmDiscoveryLeaf $_ } | Where-Object { $_ }) } else { [void]$noProfile.Add($code) }
        $setup = $null
        if ($SetupDir) {
            $setupPath = Join-Path $SetupDir ($code + '.xml')
            if (Test-Path -LiteralPath $setupPath -PathType Leaf) {
                try { $setup = New-Object System.Xml.XmlDocument; $setup.XmlResolver = $null; $setup.Load($setupPath) } catch { $setup = $null; [void]$issues.Add('the GameSetup file cannot be read: ' + $_.Exception.Message) }
            } else { [void]$noSetup.Add($code) }
        }
        $datRows = @(if ($datByCode.ContainsKey($key)) { $datByCode[$key].ToArray() })
        if ($null -ne $DatFixture -and $datRows.Count -eq 0) { [void]$noDat.Add($code) }
        foreach ($variant in @(Get-TpmDiscoveryField $entry 'variants' | Where-Object { $null -ne $_ })) {
            $exeText = [string](Get-TpmDiscoveryField $variant 'executable')
            $gameFile = Get-TpmDiscoveryLeaf $exeText
            $testProperty = $variant.PSObject.Properties['testExecutable']
            $testFile = if ($testProperty) { Get-TpmDiscoveryLeaf ([string]$testProperty.Value) } else { '' }
            if ($profileFiles.Count -gt 0 -and $gameFile -and $profileFiles -notcontains $gameFile) { [void]$issues.Add(('catalog game file {0} is not a file the profile names ({1})' -f $exeText, ($profileFiles -join ' or '))) }
            if ($null -ne $setup) {
                $setupGame = Get-TpmDiscoveryLeaf (& $text $setup '/GameSetup/GameExecutableLocation')
                $setupTest = Get-TpmDiscoveryLeaf (& $text $setup '/GameSetup/GameTestExecutableLocation')
                if ($gameFile -and $setupGame -and $gameFile -ne $setupGame) { [void]$issues.Add(('catalog game file {0} but GameSetup says {1}' -f $exeText, $setupGame)) }
                if ($testFile -and $setupTest -and $testFile -ne $setupTest) { [void]$issues.Add(('catalog test file {0} but GameSetup says {1}' -f $testProperty.Value, $setupTest)) }
            }
            foreach ($row in $datRows) {
                $datFile = Get-TpmDiscoveryLeaf ([string](Get-TpmDiscoveryField $row.Game 'Executable'))
                if ($row.First -and $gameFile -and $datFile -and $gameFile -ne $datFile) { [void]$issues.Add(('catalog game file {0} but the Eggman list names {1}' -f $exeText, $datFile)) }
                $datFiles = @(@(Get-TpmDiscoveryField $row.Game 'Files') | Where-Object { $_ } | ForEach-Object { ([string]$_).Replace('\', '/').ToLowerInvariant() })
                if ($datFiles.Count -gt 0) {
                    foreach ($required in @(Get-TpmDiscoveryField $variant 'requiredFiles')) {
                        $requiredKey = ([string]$required).Replace('\', '/').ToLowerInvariant()
                        if ($requiredKey -and $datFiles -notcontains $requiredKey) { [void]$issues.Add(('required file {0} is not in the Eggman set of {1}' -f $required, (Get-TpmDiscoveryField $row.Game 'Name'))) }
                    }
                }
                $hints = @(@(Get-TpmDiscoveryField $variant 'directoryHints') | Where-Object { $_ })
                $datGameName = [string](Get-TpmDiscoveryField $row.Game 'Name')
                $datName = ($datGameName -replace '\s', '').ToLowerInvariant()
                if ($hints.Count -gt 0 -and @($hints | Where-Object { (([string]$_ -replace '\s', '').ToLowerInvariant()) -eq $datName }).Count -eq 0) { [void]$issues.Add(('no directory hint of the catalog equals the Eggman name {0}' -f $datGameName)) }
            }
        }
        if ($issues.Count -gt 0) { [void]$disagreements.Add([pscustomobject]@{ Code = $code; Issues = @($issues | Select-Object -Unique) }) }
        $compared[$code] = (@(@($(if ($profileFiles.Count -gt 0) { 'profile' })) + @($(if ($null -ne $setup) { 'GameSetup' })) + @($(if ($datRows.Count -gt 0) { 'Eggman list' })) | Where-Object { $_ }) -join ', ')
    }
    return [pscustomobject]@{ EntryCount = @($Catalog.entries).Count; Disagreements = $disagreements.ToArray(); NoProfile = $noProfile.ToArray(); NoSetup = $noSetup.ToArray(); NoDat = $noDat.ToArray(); Compared = $compared; SetupChecked = [bool]$SetupDir; DatChecked = ($null -ne $DatFixture) }
}

function Get-TpmGameDiscoveryReport {
    param([Parameter(Mandatory)]$Result, [string[]]$Highlight = @())
    $nl = "`r`n"
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('# GameDiscovery cross-check (report only)' + $nl + $nl)
    [void]$sb.Append(('Catalog entries: {0}. With a disagreement: {1}. No profile in the folder: {2}.' -f $Result.EntryCount, @($Result.Disagreements).Count, @($Result.NoProfile).Count))
    if ($Result.SetupChecked) { [void]$sb.Append((' No GameSetup file: {0}.' -f @($Result.NoSetup).Count)) } else { [void]$sb.Append(' GameSetup not given.') }
    if ($Result.DatChecked) { [void]$sb.Append((' Not in the Eggman fixture: {0}.' -f @($Result.NoDat).Count)) } else { [void]$sb.Append(' Eggman fixture not given.') }
    [void]$sb.Append($nl + 'An empty directoryHints or requiredFiles list, or a profile that names no game file, is no evidence and is never a disagreement. A missing profile, GameSetup or Eggman row is counted, not called a disagreement.' + $(if ($Result.DatChecked) { ' The Eggman fixture lists only some files of each set, so a required file missing there is not proof that it is missing from the set.' } else { '' }) + $nl + $nl)
    if (@($Highlight).Count -gt 0) {
        [void]$sb.Append('## The new profiles' + $nl + $nl)
        foreach ($code in @($Highlight | Sort-Object)) {
            $row = @($Result.Disagreements | Where-Object { $_.Code -ieq $code })
            $state = if (@($Result.NoProfile | Where-Object { $_ -ieq $code }).Count -gt 0) { 'no profile row' } else { '' }
            [void]$sb.Append(('- {0}: {1}' -f $code, $(if ($row.Count -gt 0) { @($row[0].Issues) -join '; ' } elseif (-not $Result.Compared.ContainsKey($code)) { 'not in catalog.json' } elseif ($state) { $state } else { 'agrees (compared with: ' + $(if ($Result.Compared[$code]) { $Result.Compared[$code] } else { 'nothing but the catalog' }) + ')' })) + $nl)
        }
        [void]$sb.Append($nl)
    }
    [void]$sb.Append(('## All disagreements ({0})' -f @($Result.Disagreements).Count) + $nl + $nl)
    foreach ($item in $Result.Disagreements) { [void]$sb.Append(('- {0}: {1}' -f $item.Code, (@($item.Issues) -join '; ')) + $nl) }
    if (@($Result.Disagreements).Count -eq 0) { [void]$sb.Append('- (none)' + $nl) }
    return $sb.ToString()
}

if ($MyInvocation.InvocationName -eq '.') { return }

if (-not $ProfilesPath) { throw 'Give -ProfilesPath.' }
if (-not $DecisionsPath) { $DecisionsPath = Join-Path $toolFolder 'TpmGameSupportDecisions.json' }
if (-not $SnapshotManifestPath) {
    $pinPath = Join-Path $toolFolder '..\contracts\snapshots\CURRENT-SNAPSHOT-PIN.json'
    if (-not (Test-Path -LiteralPath $pinPath -PathType Leaf)) { throw 'No pinned snapshot (contracts\snapshots\CURRENT-SNAPSHOT-PIN.json) was found.' }
    $pinnedId = [string]([System.IO.File]::ReadAllText($pinPath) | ConvertFrom-Json).SnapshotId
    $SnapshotManifestPath = Join-Path $toolFolder ('..\contracts\snapshots\' + $pinnedId + '\snapshot-manifest.json')
    if (-not (Test-Path -LiteralPath $SnapshotManifestPath -PathType Leaf)) { throw "The pinned snapshot-manifest.json is missing: $SnapshotManifestPath" }
}
$profilesDir = Find-TpmDriftProfilesDir -Path $ProfilesPath
$decisions = [System.IO.File]::ReadAllText($DecisionsPath) | ConvertFrom-Json
$manifest = [System.IO.File]::ReadAllText($SnapshotManifestPath) | ConvertFrom-Json
$index = Get-TpmCatalogDecisionIndex -Decisions $decisions
$facts = @(Get-TpmDriftProfileFacts -ProfilesDir $profilesDir)
if ($facts.Count -eq 0) { throw "No profile files were found in: $profilesDir" }
$drift = Compare-TpmCatalogDrift -Facts $facts -Manifest $manifest -Index $index -ProfilesDir $profilesDir
$report = Get-TpmCatalogDriftReport -Drift $drift -Version $TeknoParrotVersion -PinnedVersion ([string]$manifest.Release.Version)
Write-Host $report
if ($ReportPath) { [System.IO.File]::WriteAllText($ReportPath, $report, (New-Object System.Text.UTF8Encoding $false)) }
if ($GameDiscoveryPath) {
    $catalog = [System.IO.File]::ReadAllText($GameDiscoveryPath) | ConvertFrom-Json
    $datFixture = if ($DatFixturePath) { [System.IO.File]::ReadAllText($DatFixturePath) | ConvertFrom-Json } else { $null }
    $discovery = Compare-TpmGameDiscovery -Catalog $catalog -Facts $facts -SetupDir $GameSetupPath -DatFixture $datFixture
    $discoveryReport = Get-TpmGameDiscoveryReport -Result $discovery -Highlight @($drift.New | ForEach-Object { $_.Code })
    Write-Host ($discoveryReport.Substring(0, [Math]::Min($discoveryReport.Length, $discoveryReport.IndexOf('## All disagreements'))))
    if ($DiscoveryReportPath) { [System.IO.File]::WriteAllText($DiscoveryReportPath, $discoveryReport, (New-Object System.Text.UTF8Encoding $false)) }
}
if ($WriteFactsPath) {
    $out = [ordered]@{
        Source = 'Facts only (profile code, emulator type, executable name, profile revision). No profile settings, no game files.'
        Profiles = @($facts | ForEach-Object { [ordered]@{ Code = $_.Code; EmulatorType = $_.EmulatorType; ExecutableName = $_.ExecutableName; GameProfileRevision = $_.GameProfileRevision } })
    }
    [System.IO.File]::WriteAllText($WriteFactsPath, ($out | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))
}
if ($MarkdownPath) {
    if (-not $GuidePath) { throw 'Making the game support page needs -GuidePath (the guide page or its game-data JSON).' }
    # New-TpmGameCoverage.ps1 reads its catalog from a snapshot manifest, so the current folder is handed to it as one.
    $currentManifest = [ordered]@{
        Release = [ordered]@{ Version = $(if ($TeknoParrotVersion) { $TeknoParrotVersion } else { 'current' }) }
        CatalogCounts = [ordered]@{ GameProfiles = $facts.Count }
        Files = @($facts | ForEach-Object { [ordered]@{ Root = 'GameProfiles'; ProfileCode = $_.Code } })
    }
    $tempManifest = Join-Path ([System.IO.Path]::GetTempPath()) ('tpm-current-catalog-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        [System.IO.File]::WriteAllText($tempManifest, ($currentManifest | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))
        & (Join-Path $toolFolder 'New-TpmGameCoverage.ps1') -GuidePath $GuidePath -SnapshotManifestPath $tempManifest -ProfilesDir $profilesDir -MarkdownPath $MarkdownPath | Out-Null
    } finally {
        Remove-Item -LiteralPath $tempManifest -Force -ErrorAction SilentlyContinue
    }
}
exit $(if (@($drift.NeedsDecision).Count -gt 0 -or @($drift.SharedFile).Count -gt 0) { 1 } else { 0 })
