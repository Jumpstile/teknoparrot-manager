<#
Development tool (not shipped to players): writes scripts\TpmGameSupportDecisions.json from facts instead of by hand.

What goes in (nothing is run; guide text is only read as text):
  guide facts          testdata\guide-support-facts.json: one row per guide game of the loaders that run a program (see -GuideDataPath).
  TPM's own sources    the reviewed patch recipes (scripts\TpmRequiredPatchRecipes.json) and the check tables in TeknoParrot-Manager.ps1
                       (startup files, path limits, pinned files, graphics card overrides), read as syntax the same way scripts\New-TpmGameCoverage.ps1 reads them.
  human decisions      scripts\TpmGameSupportOverrides.json: the scope of the file, the sentences, the few games the guide and TPM do not say
                       enough about (a hand Reason, a game that has no guide row, a graphics note in prose) and the notes that are not graphics card conditions.
What comes out: Disposition and Also by the Rules block (first rule that applies, in order), a Reason from a sentence template or a hand Reason,
the Graphics rows, the Summary. A hand Reason that no longer fits its game, and a guided game with no hand Reason, stop the run: nothing is guessed.

  -GuideDataPath   a copy of the guide's game data (JSON). Writes -FactsPath first, with only the facts this tool needs.
  -OutputPath      where the decisions go (default scripts\TpmGameSupportDecisions.json). The equality test writes to a temp path and compares.
#>
[CmdletBinding()]
param(
    [string]$GuideDataPath = '',
    [string]$FactsPath = '',
    [string]$OverridesPath = '',
    [string]$RecipesPath = '',
    [string]$ProductScriptPath = '',
    [string]$OutputPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$toolFolder = Split-Path -Parent $PSCommandPath
$repoFolder = Split-Path -Parent $toolFolder
# The coverage tool's own parameters (it shares the names RecipesPath and ProductScriptPath) must not replace ours when it is dot-sourced.
$mineRecipesPath = $RecipesPath
$mineProductScriptPath = $ProductScriptPath
. (Join-Path $toolFolder 'New-TpmGameCoverage.ps1')
$RecipesPath = $mineRecipesPath
$ProductScriptPath = $mineProductScriptPath
if (-not $FactsPath) { $FactsPath = Join-Path $repoFolder 'testdata\guide-support-facts.json' }
if (-not $OverridesPath) { $OverridesPath = Join-Path $toolFolder 'TpmGameSupportOverrides.json' }
if (-not $RecipesPath) { $RecipesPath = Join-Path $toolFolder 'TpmRequiredPatchRecipes.json' }
if (-not $ProductScriptPath) { $ProductScriptPath = Join-Path $repoFolder 'TeknoParrot-Manager.ps1' }
if (-not $OutputPath) { $OutputPath = Join-Path $toolFolder 'TpmGameSupportDecisions.json' }

function Read-TpmJsonFile {
    param([Parameter(Mandatory)][string]$Path)
    return ([System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}

# Plain JSON, ASCII only, two-space indent, LF: the same bytes on Windows PowerShell 5.1 and PowerShell 7.
function ConvertTo-TpmJsonString {
    param([AllowNull()][string]$Text)
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    foreach ($char in $Text.ToCharArray()) {
        $code = [int]$char
        if ($char -eq '"') { [void]$builder.Append('\"') }
        elseif ($char -eq '\') { [void]$builder.Append('\\') }
        elseif ($code -eq 10) { [void]$builder.Append('\n') }
        elseif ($code -eq 13) { [void]$builder.Append('\r') }
        elseif ($code -eq 9) { [void]$builder.Append('\t') }
        elseif ($code -lt 32 -or $code -gt 126) { [void]$builder.Append(('\u{0:x4}' -f $code)) }
        else { [void]$builder.Append($char) }
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}
function ConvertTo-TpmPlainJson {
    param([AllowNull()]$Value, [int]$Level = 0)
    $pad = '  ' * $Level
    $inner = '  ' * ($Level + 1)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { return $(if ($Value) { 'true' } else { 'false' }) }
    if ($Value -is [string]) { return (ConvertTo-TpmJsonString -Text $Value) }
    if ($Value -is [int] -or $Value -is [long]) { return [string]$Value }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $table = [ordered]@{}
        foreach ($property in $Value.PSObject.Properties) { $table[$property.Name] = $property.Value }
        $Value = $table
    }
    if ($Value -is [System.Collections.IDictionary]) {
        if ($Value.Count -eq 0) { return '{}' }
        $parts = foreach ($key in $Value.Keys) { $inner + (ConvertTo-TpmJsonString -Text ([string]$key)) + ': ' + (ConvertTo-TpmPlainJson -Value $Value[$key] -Level ($Level + 1)) }
        return "{`n" + ($parts -join ",`n") + "`n$pad}"
    }
    $items = @($Value)
    if ($items.Count -eq 0) { return '[]' }
    $parts = foreach ($item in $items) { $inner + (ConvertTo-TpmPlainJson -Value $item -Level ($Level + 1)) }
    return "[`n" + ($parts -join ",`n") + "`n$pad]"
}
function Write-TpmPlainJsonFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Value)
    $folder = Split-Path -Parent $Path
    if ($folder) { [void][System.IO.Directory]::CreateDirectory($folder) }
    [System.IO.File]::WriteAllBytes($Path, [System.Text.Encoding]::ASCII.GetBytes((ConvertTo-TpmPlainJson -Value $Value) + "`n"))
}

# Sorted by name, letter case ignored, the same on both engines.
function Sort-TpmByName {
    param([System.Collections.Generic.List[object]]$List, [scriptblock]$Key)
    $List.Sort([System.Comparison[object]]{ param($a, $b) [string]::CompareOrdinal(([string](& $Key $a)).ToLowerInvariant(), ([string](& $Key $b)).ToLowerInvariant()) })
}

function Get-TpmFactText {
    param($Row, [string]$Name)
    if ($null -eq $Row -or -not $Row.PSObject.Properties[$Name] -or $null -eq $Row.$Name) { return '' }
    return ([string]$Row.$Name).Trim()
}

# Guide data -> facts. A text the rules only test for being there is written as "x"; the graphics notes keep their text (they are copied into Graphics rows);
# additional_archives keeps one "x" per archive (the archive count is used in a Reason).
function New-TpmSupportFacts {
    param([Parameter(Mandatory)]$Guide, [Parameter(Mandatory)]$Scope)
    $skipLoaders = @($Scope.ExcludedLoaders) + @($Scope.RegisterOnlyLoaders)
    $rows = New-Object System.Collections.Generic.List[object]
    $latest = ''
    foreach ($game in @($Guide)) {
        $update = Get-TpmFactText -Row $game -Name 'last_updated'
        if ($update -gt $latest) { $latest = $update }
        $loader = Get-TpmFactText -Row $game -Name 'tp_loader'
        if ($skipLoaders -contains $loader) { continue }
        if ($game.PSObject.Properties['variants'] -and @($game.variants).Count -gt 0) { throw ('The guide has nested versions under {0} ({1}), which this file has no way to show.' -f $game.profile_name, $loader) }
        $row = [ordered]@{ profile_name = (Get-TpmFactText -Row $game -Name 'profile_name'); game_name = (Get-TpmFactText -Row $game -Name 'game_name'); tp_loader = $loader }
        if ($game.PSObject.Properties['is_unsupported'] -and [bool]$game.is_unsupported) { $row['is_unsupported'] = $true }
        $tags = Get-TpmFactText -Row $game -Name 'tags'
        if ($tags) { $row['tags'] = $tags }
        $row['status'] = Get-TpmFactText -Row $game -Name 'status'
        foreach ($name in 'linked_profile', 'notes', 'general_issues', 'setup_exe2', 'test_exe', 'supp_archives') { if (Get-TpmFactText -Row $game -Name $name) { $row[$name] = 'x' } }
        $suppCount = 0
        [void][int]::TryParse((Get-TpmFactText -Row $game -Name 'supp_count'), [ref]$suppCount)
        if ($suppCount -gt 0) { $row['supp_count'] = $suppCount }
        $additional = @((Get-TpmFactText -Row $game -Name 'additional_archives') -split ';\s*' | Where-Object { $_ })
        if ($additional.Count -gt 0) { $row['additional_archives'] = (@($additional | ForEach-Object { 'x' }) -join '; ') }
        foreach ($vendor in 'nvidia', 'amd', 'intel') {
            $status = Get-TpmFactText -Row $game -Name ($vendor + '_status')
            if ($status) { $row[$vendor + '_status'] = $status }
            $issues = Get-TpmFactText -Row $game -Name ($vendor + '_issues')
            if ($issues) { $row[$vendor + '_issues'] = $issues }
        }
        [void]$rows.Add([pscustomobject]$row)
    }
    Sort-TpmByName -List $rows -Key { param($r) $r.profile_name }
    return [ordered]@{
        Source = 'Facts only, taken from a copy of the guide game data by scripts\New-TpmGameSupportDecisions.ps1 -GuideDataPath: a text the rules only test for being there is "x". Rows are the guide games of the loaders that run a program.'
        GuideLatestEntryUpdate = $latest
        Rows = $rows.ToArray()
    }
}

# The Rules block of the decisions file, in code: Disposition is the first of these that applies; Also lists the others, in the same order.
function Get-TpmDecisionDispositions {
    param([string[]]$Signals)
    $tags = New-Object System.Collections.Generic.List[string]
    if (@($Signals | Where-Object { $_ -in @('unsupported', 'ignored-entry', 'broken') }).Count -gt 0) { $tags.Add('not-supported') }
    if ($Signals -contains 'recipe') { $tags.Add('tpm-applies-patch') }
    if ($Signals -contains 'emulator-files') { $tags.Add('tpm-checks-files') }
    if (@($Signals | Where-Object { $_ -in @('supp_archives', 'additional_archives') }).Count -gt 0) { $tags.Add('needs-own-archive') }
    if (@($Signals | Where-Object { $_ -in @('gpu-warning', 'path-limit', 'file-version') }).Count -gt 0) { $tags.Add('tpm-warns') }
    if (@($Signals | Where-Object { $_ -in @('notes', 'general_issues', 'setup_exe2', 'test_exe', 'linked_profile', 'gpu-text') }).Count -gt 0) { $tags.Add('guided') }
    return $tags.ToArray()
}

function Get-TpmDecisionSignals {
    param($Fact, $Tables, [hashtable]$RecipeCounts, [string[]]$ExtraSignals = @())
    $code = [string]$Fact.profile_name
    $found = New-Object System.Collections.Generic.HashSet[string]
    if ($Fact.PSObject.Properties['is_unsupported'] -and [bool]$Fact.is_unsupported) { [void]$found.Add('unsupported') }
    if ((Get-TpmFactText -Row $Fact -Name 'tags') -split ',\s*' -contains 'Ignore') { [void]$found.Add('ignored-entry') }
    if ((Get-TpmFactText -Row $Fact -Name 'status') -ieq 'Broken') { [void]$found.Add('broken') }
    if ($RecipeCounts.ContainsKey($code)) { [void]$found.Add('recipe') }
    if (@($Tables.FirmwareEmulators | Where-Object { $_ -ieq [string]$Fact.tp_loader }).Count -gt 0) { [void]$found.Add('emulator-files') }
    if ((Get-TpmFactText -Row $Fact -Name 'supp_archives') -or (Get-TpmFactText -Row $Fact -Name 'supp_count')) { [void]$found.Add('supp_archives') }
    if (Get-TpmFactText -Row $Fact -Name 'additional_archives') { [void]$found.Add('additional_archives') }
    $tableCodes = @(foreach ($vendor in @($Tables.GpuIncompatible.Keys)) { @($Tables.GpuIncompatible[$vendor]) })
    if ($tableCodes -contains $code -or (Get-TpmFactText -Row $Fact -Name 'amd_status') -ceq 'NO' -or (Get-TpmFactText -Row $Fact -Name 'intel_status') -ceq 'NO') { [void]$found.Add('gpu-warning') }
    if ($Tables.PathLimits -contains $code) { [void]$found.Add('path-limit') }
    if ($Tables.VersionPins -contains $code) { [void]$found.Add('file-version') }
    foreach ($name in 'notes', 'general_issues', 'setup_exe2', 'test_exe', 'linked_profile') { if (Get-TpmFactText -Row $Fact -Name $name) { [void]$found.Add($name) } }
    if ((Get-TpmFactText -Row $Fact -Name 'amd_issues') -or (Get-TpmFactText -Row $Fact -Name 'intel_issues') -or (Get-TpmFactText -Row $Fact -Name 'nvidia_issues')) { [void]$found.Add('gpu-text') }
    $status = Get-TpmFactText -Row $Fact -Name 'status'
    if ($status -ieq 'Partial') { [void]$found.Add('status-partial') }
    if ($status -ieq 'Untested') { [void]$found.Add('status-untested') }
    foreach ($extra in $ExtraSignals) { [void]$found.Add($extra) }
    $order = 'unsupported', 'ignored-entry', 'broken', 'recipe', 'emulator-files', 'supp_archives', 'additional_archives', 'gpu-warning', 'path-limit', 'file-version', 'notes', 'general_issues', 'setup_exe2', 'test_exe', 'linked_profile', 'gpu-text', 'status-partial', 'status-untested'
    return @($order | Where-Object { $found.Contains($_) })
}

function Get-TpmDecisionReason {
    param($Row, $Fact, $Templates, [hashtable]$RecipeCounts)
    $signals = @($Row.Signals)
    switch ([string]$Row.Disposition) {
        'not-supported' {
            if ($signals -contains 'ignored-entry') { return [string]$Templates.NotSupported.'ignored-entry' }
            if ($signals -contains 'unsupported') { return $(if ([string]$Row.Loader -ceq 'Standalone') { [string]$Templates.NotSupported.standalone } else { [string]$Templates.NotSupported.unsupported }) }
            return [string]$Templates.NotSupported.broken
        }
        'tpm-applies-patch' {
            $count = [int]$RecipeCounts[[string]$Row.Profile]
            return ([string]$Templates.AppliesPatch).Replace('{Count}', [string]$count).Replace('{Recipes}', $(if ($count -eq 1) { 'recipe' } else { 'recipes' }))
        }
        'tpm-checks-files' {
            $loader = @($Templates.ChecksFiles.PSObject.Properties | Where-Object { $_.Name -ieq [string]$Row.Loader })
            if ($loader.Count -ne 1) { throw ('No startup-file sentence for the loader {0} (game {1}).' -f $Row.Loader, $Row.Profile) }
            return [string]$loader[0].Value
        }
        'needs-own-archive' {
            $count = 0
            [void][int]::TryParse((Get-TpmFactText -Row $Fact -Name 'supp_count'), [ref]$count)
            if ($count -le 0) { $count = @((Get-TpmFactText -Row $Fact -Name 'additional_archives') -split ';\s*' | Where-Object { $_ }).Count }
            if ($count -le 0) { $count = 1 }
            return $(if ($count -eq 1) { [string]$Templates.OwnArchive.One } else { ([string]$Templates.OwnArchive.Many).Replace('{Count}', [string]$count) })
        }
        'tpm-warns' {
            foreach ($signal in 'gpu-warning', 'path-limit', 'file-version') { if ($signals -contains $signal) { return [string]$Templates.Warns.$signal } }
        }
        'register-only' { return [string]$Templates.RegisterOnly }
    }
    return ''
}

# One Graphics row for one vendor of one game, or $null when the guide says nothing about that card maker for the game.
function Get-TpmGraphicsRow {
    param([string]$Profile, [string]$Vendor, $Fact, [string[]]$Signals, $Templates, [string[]]$FixFieldSeen)
    $key = $Vendor.ToLowerInvariant()
    $status = Get-TpmFactText -Row $Fact -Name ($key + '_status')
    $text = Get-TpmFactText -Row $Fact -Name ($key + '_issues')
    if ($status -cne 'NO' -and -not $text) { return $null }
    $graphics = $Templates.Graphics
    $row = [ordered]@{ Profile = $Profile; Vendor = $Vendor; Status = $status; Text = $text }
    if ($Signals -contains 'ignored-entry') { $row['Action'] = 'not-applicable'; $row['Reason'] = [string]$graphics.'not-applicable' }
    elseif ($text -match '(?i)applied automatically|^Automatic fix') { $row['Action'] = 'upstream-automatic'; $row['Reason'] = [string]$graphics.'upstream-automatic' }
    elseif ($Vendor -ceq 'AMD' -and $text -match 'Select AMD Fix in settings') {
        $row['Action'] = 'generic-fix-field'; $row['Reason'] = [string]$graphics.'generic-fix-field'
        $row['Field'] = 'GPU Fix=AMD'; $row['FieldSeenInSampleProfile'] = ($FixFieldSeen -contains $Profile)
    }
    elseif ($status -ceq 'WITH_FIX') { $row['Action'] = 'guided'; $row['Reason'] = $(if ($text -match 'DXVK') { [string]$graphics.'guided-third-party' } else { [string]$graphics.guided }) }
    else { $row['Action'] = 'warning'; $row['Reason'] = $(if ($status -ceq 'NO') { [string]$graphics.'warning-no' } else { [string]$graphics.'warning-issue' }) }
    return $row
}

function New-TpmSupportDecisions {
    param([Parameter(Mandatory)]$Facts, [Parameter(Mandatory)]$Overrides, [Parameter(Mandatory)]$Recipes, [Parameter(Mandatory)]$Tables)
    $recipeCounts = @{}
    foreach ($entry in @($Recipes.Entries)) {
        $first = @($entry.Operations)[0]
        if ($null -ne $first -and $first.PSObject.Properties['NeedsMeasured']) { continue }   # a folder copy still to be measured is not a working patch yet
        $recipeCounts[[string]$entry.ProfileId] = 1 + [int]$(if ($recipeCounts.ContainsKey([string]$entry.ProfileId)) { $recipeCounts[[string]$entry.ProfileId] } else { 0 })
    }
    $sources = New-Object System.Collections.Generic.List[object]
    foreach ($fact in @($Facts.Rows)) { [void]$sources.Add([pscustomobject]@{ Fact = $fact; Extra = $null }) }
    foreach ($extra in @($Overrides.ExtraRows)) {
        $fact = [pscustomobject]@{ profile_name = [string]$extra.Profile; game_name = [string]$extra.Game; tp_loader = [string]$extra.Loader; status = 'Working' }
        [void]$sources.Add([pscustomobject]@{ Fact = $fact; Extra = $extra })
    }
    $profileRows = New-Object System.Collections.Generic.List[object]
    $graphicsRows = New-Object System.Collections.Generic.List[object]
    $handReasons = @{}
    foreach ($group in @($Overrides.Reasons)) { foreach ($name in @($group.Profiles)) { $handReasons[[string]$name] = $group } }
    $usedHand = New-Object System.Collections.Generic.HashSet[string]
    $guidedWithoutReason = New-Object System.Collections.Generic.List[string]
    $fixFieldSeen = @($Overrides.GpuFixFieldSeen)
    foreach ($source in $sources) {
        $fact = $source.Fact
        $loader = [string]$fact.tp_loader
        if (-not $loader) { $loader = 'Unspecified' }
        $extraSignals = if ($null -ne $source.Extra) { @($source.Extra.Signals) } else { @() }
        $signals = @(Get-TpmDecisionSignals -Fact $fact -Tables $Tables -RecipeCounts $recipeCounts -ExtraSignals $extraSignals)
        $tags = @(Get-TpmDecisionDispositions -Signals $signals)
        $row = [ordered]@{
            Profile = [string]$fact.profile_name; Game = [string]$fact.game_name; Loader = $loader
            Disposition = $(if ($tags.Count -gt 0) { $tags[0] } else { 'register-only' })
            Also = @(if ($tags.Count -gt 1) { $tags[1..($tags.Count - 1)] })
            Signals = $signals
        }
        $name = [string]$row.Profile
        if ($handReasons.ContainsKey($name)) {
            $group = $handReasons[$name]
            if ([string]$group.Disposition -cne [string]$row.Disposition) { throw ("The hand reason for {0} is for a {1} game, but the rules now say {2}. Change scripts\TpmGameSupportOverrides.json." -f $name, $group.Disposition, $row.Disposition) }
            $row['Reason'] = [string]$group.Reason
            [void]$usedHand.Add($name)
        } else {
            $row['Reason'] = Get-TpmDecisionReason -Row ([pscustomobject]$row) -Fact $fact -Templates $Overrides.Templates -RecipeCounts $recipeCounts
            if ($row.Disposition -ceq 'guided') { [void]$guidedWithoutReason.Add($name) }
        }
        [void]$profileRows.Add([pscustomobject]$row)
        foreach ($vendor in 'AMD', 'Intel', 'NVIDIA') {
            $graphics = Get-TpmGraphicsRow -Profile $name -Vendor $vendor -Fact $fact -Signals $signals -Templates $Overrides.Templates -FixFieldSeen $fixFieldSeen
            if ($null -ne $graphics) { [void]$graphicsRows.Add([pscustomobject]$graphics) }
        }
    }
    if ($guidedWithoutReason.Count -gt 0) { throw ("These guided games need a hand Reason in scripts\TpmGameSupportOverrides.json: {0}" -f (($guidedWithoutReason | Sort-Object) -join ', ')) }
    $unused = @($handReasons.Keys | Where-Object { -not $usedHand.Contains($_) })
    if ($unused.Count -gt 0) { throw ("A hand reason names a game that has no decision row: {0}. Remove it from scripts\TpmGameSupportOverrides.json." -f (($unused | Sort-Object) -join ', ')) }
    foreach ($handRow in @($Overrides.GraphicsRows)) {
        if (@($profileRows | Where-Object { $_.Profile -ceq [string]$handRow.Profile }).Count -ne 1) { throw ('The hand graphics row for {0} has no decision row.' -f $handRow.Profile) }
        [void]$graphicsRows.Add($handRow)
    }
    Sort-TpmByName -List $profileRows -Key { param($r) $r.Profile }
    $vendorOrder = @{ AMD = 0; Intel = 1; NVIDIA = 2 }
    $graphicsRows.Sort([System.Comparison[object]]{ param($a, $b)
        $byName = [string]::CompareOrdinal(([string]$a.Profile).ToLowerInvariant(), ([string]$b.Profile).ToLowerInvariant())
        if ($byName -ne 0) { return $byName }
        return ([int]$vendorOrder[[string]$a.Vendor]).CompareTo([int]$vendorOrder[[string]$b.Vendor]) })
    $summary = [ordered]@{}
    $loaders = New-Object System.Collections.Generic.List[string]
    foreach ($row in $profileRows) { if (-not $loaders.Contains([string]$row.Loader)) { $loaders.Add([string]$row.Loader) } }
    $loaders.Sort([System.StringComparer]::Ordinal)
    foreach ($loader in $loaders) {
        $inLoader = @($profileRows | Where-Object { $_.Loader -ceq $loader })
        $counts = [ordered]@{ Profiles = $inLoader.Count }
        $dispositions = New-Object System.Collections.Generic.List[string]
        foreach ($row in $inLoader) { if (-not $dispositions.Contains([string]$row.Disposition)) { $dispositions.Add([string]$row.Disposition) } }
        $dispositions.Sort([System.StringComparer]::Ordinal)
        foreach ($disposition in $dispositions) { $counts[$disposition] = @($inLoader | Where-Object { $_.Disposition -ceq $disposition }).Count }
        $summary[$loader] = $counts
    }
    $header = $Overrides.Header
    $source = [ordered]@{}
    foreach ($property in $header.Source.PSObject.Properties) { $source[$property.Name] = $property.Value }
    $guidePage = [ordered]@{ GuidePage = $source['GuidePage']; GuideLatestEntryUpdate = [string]$Facts.GuideLatestEntryUpdate }
    foreach ($key in @($source.Keys | Where-Object { $_ -notin @('GuidePage', 'GuideLatestEntryUpdate') })) { $guidePage[$key] = $source[$key] }
    $scope = [ordered]@{}
    foreach ($property in $Overrides.Scope.PSObject.Properties) { $scope[$property.Name] = $property.Value }
    return [ordered]@{
        Schema = 1
        Purpose = [string]$header.Purpose
        Source = $guidePage
        Scope = $scope
        Dispositions = $header.Dispositions
        Rules = $header.Rules
        Summary = $summary
        Profiles = $profileRows.ToArray()
        Graphics = $graphicsRows.ToArray()
        GraphicsActions = $header.GraphicsActions
        NotGpuConditions = $Overrides.NotGpuConditions
    }
}

# --- main ---------------------------------------------------------------------------------------------------------------------------------
if ($MyInvocation.InvocationName -eq '.') { return }

$overrides = Read-TpmJsonFile -Path $OverridesPath
if ($GuideDataPath) {
    $guide = @(@(Read-TpmJsonFile -Path $GuideDataPath) | ForEach-Object { $_ })
    Write-TpmPlainJsonFile -Path $FactsPath -Value (New-TpmSupportFacts -Guide $guide -Scope $overrides.Scope)
    Write-Host ('Wrote the guide facts: {0}' -f $FactsPath)
}
$facts = Read-TpmJsonFile -Path $FactsPath
$recipes = Read-TpmJsonFile -Path $RecipesPath
$tables = Get-TpmCoverageCheckTables -ProductScriptPath $ProductScriptPath
$decisions = New-TpmSupportDecisions -Facts $facts -Overrides $overrides -Recipes $recipes -Tables $tables
Write-TpmPlainJsonFile -Path $OutputPath -Value $decisions
Write-Host ('Wrote {0}: {1} games, {2} graphics rows.' -f $OutputPath, @($decisions.Profiles).Count, @($decisions.Graphics).Count)
