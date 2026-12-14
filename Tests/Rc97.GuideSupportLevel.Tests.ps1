#Requires -Module Pester

# Game Notes takes each game's support level from the guide data TPM already saves, so it follows the guide as it changes; a reviewed exception from
# the signed rules file still wins. What a player sees or loses: a game that turns Broken in the guide says so on the next run, a signed human row is not
# replaced by a guide guess, and with no saved guide copy (or a damaged one) Game Notes simply has no such line.
# Fixture guide rows under $TestDrive only; no network and no real saved guide copy.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$null, [ref]$null)
    $functionFile = Join-Path $TestDrive 'guide-level-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:FileVersionPins = @{}
    $script:RawThrillsPathLimits = @{}
    $script:GpuIncompatibleGames = @{}
    $script:EmulatorBiosRequirements = @{}
    # The patch catalog reader lives in the patch engine, which is not part of the extracted functions.
    function Read-TpmRequiredPatchCatalog { param([string]$ProgramRoot) [pscustomobject]@{ Entries = @([pscustomobject]@{ ProfileId = 'PatchedGame'; Operations = @([pscustomobject]@{ Type = 'CreateFile' }) }) } }

    $script:GuideFile = Join-Path $TestDrive 'game-data.json'
    function Set-LvGuide {
        param([object[]]$Rows)
        [System.IO.File]::WriteAllText($script:GuideFile, (ConvertTo-Json -InputObject @($Rows) -Depth 6))
        [System.IO.File]::SetLastWriteTime($script:GuideFile, [datetime]'2026-12-11 10:00:00')
    }
    function New-LvRow { param([string]$Code, [hashtable]$Extra = @{}) $row = [ordered]@{ profile_name = $Code; game_name = "Game $Code"; tp_loader = 'TeknoParrot'; status = 'Working' }; foreach ($key in $Extra.Keys) { $row[$key] = $Extra[$key] }; return [pscustomobject]$row }
    function Get-LvNotes {
        param([string[]]$Codes)
        return (New-TpmGameNotesReportText -SetupNotes @($Codes | ForEach-Object { [pscustomobject]@{ Code = $_; GameName = "Game $_"; SetupExe = ''; Notes = '' } }))
    }
}

Describe 'The support level from the guide' {
    BeforeEach {
        Mock Write-Log { }
        Mock Get-TpmEggmanGameDataCachePath { $script:GuideFile }
        Mock Get-TpmThirdPartyNoteLines { @() }
        $script:TpmGameRulesOverlay = $null
        Remove-Item -LiteralPath $script:GuideFile -ErrorAction SilentlyContinue
    }
    AfterEach { $script:TpmGameRulesOverlay = $null }

    It 'goes from "has setup steps" to "not supported" when the guide marks the game Broken, on the next read' {
        Set-LvGuide @(New-LvRow 'Flip' @{ notes = 'Press F2.' })
        (Get-LvNotes 'Flip') | Should -Match 'Support level from the guide data saved on 2026-12-11: Has setup steps\.'
        Set-LvGuide @(New-LvRow 'Flip' @{ notes = 'Press F2.'; status = 'Broken' })
        $text = Get-LvNotes 'Flip'
        $text | Should -Match 'Support level from the guide data saved on 2026-12-11: Not supported\. The guide lists this game as broken\.'
        $text | Should -Not -Match 'Has setup steps'
    }

    It 'goes to "needs an extra archive" when the guide adds archives the player must own' {
        Set-LvGuide @(New-LvRow 'Arch')
        (Get-LvNotes 'Arch') | Should -Match 'Support level from the guide data saved on 2026-12-11: Nothing extra needed\. TPM adds this game to LaunchBox\. There are no extra setup steps for it in the guide\.'
        Set-LvGuide @(New-LvRow 'Arch' @{ supp_count = 2; supp_archives = 'First (1)[TP]; Second (2)[TP]' })
        (Get-LvNotes 'Arch') | Should -Match 'Needs an extra archive you must own\. The guide names 2 extra archives'
    }

    It 'keeps a signed human row over the guide, also after the guide changes, and shows the guide line only when there is no signed row' {
        # Mutation: print the guide line before the signed row check -> a reviewed exception is shadowed by a guess.
        $script:TpmGameRulesOverlay = [pscustomobject]@{ Version = 7; Games = @{ Signed = [pscustomobject]@{ Disposition = 'guided'; Reason = 'Reviewed by a person.' } }; Gpu = @{} }
        Set-LvGuide @(New-LvRow 'Signed' @{ status = 'Broken' }; New-LvRow 'Unsigned' @{ status = 'Broken' })
        $text = Get-LvNotes 'Signed', 'Unsigned'
        $text | Should -Match 'Game rules \(version 7\): Has setup steps\. Reviewed by a person\.'
        @([regex]::Matches($text, 'Support level from the guide data')).Count | Should -Be 1
        $text.IndexOf('Support level from the guide data') | Should -BeGreaterThan $text.IndexOf('Game: Unsigned')
    }

    It 'shows no guide line, and no error, when the saved guide is missing or damaged, and still shows the signed rows' {
        $script:TpmGameRulesOverlay = [pscustomobject]@{ Version = 7; Games = @{ Signed = [pscustomobject]@{ Disposition = 'needs-own-archive'; Reason = 'Reviewed.' } }; Gpu = @{} }
        $missing = Get-LvNotes 'Signed', 'Other'
        $missing | Should -Not -Match 'Support level from the guide data'
        $missing | Should -Match 'Game rules \(version 7\): Needs an extra archive you must own\. Reviewed\.'
        [System.IO.File]::WriteAllText($script:GuideFile, 'this is not json {')
        $damaged = Get-LvNotes 'Signed', 'Other'
        $damaged | Should -Not -Match 'Support level from the guide data'
        $damaged | Should -Match 'Game rules \(version 7\)'
    }

    It 'shows no guide line for a game the guide dropped, nor for one a reviewed patch or startup files cover' {
        Set-LvGuide @(New-LvRow 'Kept' @{ notes = 'x' }; New-LvRow 'PatchedGame' @{ notes = 'x' })
        $text = Get-LvNotes 'Kept', 'Dropped', 'PatchedGame'
        @([regex]::Matches($text, 'Support level from the guide data')).Count | Should -Be 1
        $text.IndexOf('Support level from the guide data') | Should -BeLessThan $text.IndexOf('Game: PatchedGame')
        $script:EmulatorBiosRequirements = @{ cxbxr = @{ Files = @(@{ Name = 'a.bin' }) } }
        try { (Get-TpmGuideLevelForCode -Context (New-TpmGuideLevelContext) -Code 'Kept' -EmulatorType 'cxbxr') | Should -BeNullOrEmpty }
        finally { $script:EmulatorBiosRequirements = @{} }
    }

    It 'gives a version the archives and the unsupported mark of its parent game, and its own notes' {
        $parent = New-LvRow 'Parent' @{ supp_count = 1; supp_archives = 'Pack (1)[TP]'; is_unsupported = $true }
        $version = [pscustomobject]@{ profile_name = 'Child'; game_name = 'Child'; setup_exe = 'a.exe'; status = 'Working'; tags = ''; notes = 'Own note.' }
        (Get-TpmGuideSupportLevel -GuideRow $version -ParentRow $parent).Disposition | Should -BeExactly 'not-supported'
        $plainParent = New-LvRow 'Parent2' @{ supp_count = 1; supp_archives = 'Pack (1)[TP]' }
        (Get-TpmGuideSupportLevel -GuideRow $version -ParentRow $plainParent).Disposition | Should -BeExactly 'needs-own-archive'
        (Get-TpmGuideSupportLevel -GuideRow $version).Disposition | Should -BeExactly 'guided'
    }

    It 'writes where the support level came from into the guide note of the support package' {
        $game = [pscustomobject]@{ Title = 'G'; Label = 'G'; Source = 'Game: G'; FileKey = 'G' }
        (Get-TpmSupportGuideNote -Code 'G' -Game $game).Source | Should -BeExactly 'none'
        (Get-TpmSupportGuideNote -Code 'G' -Game $game -GuideLevel ([pscustomobject]@{ Disposition = 'guided' })).Source | Should -BeExactly 'guide'
        $script:TpmGameRulesOverlay = [pscustomobject]@{ Version = 2; Games = @{ G = [pscustomobject]@{ Disposition = 'guided'; Reason = 'r' } }; Gpu = @{} }
        (Get-TpmSupportGuideNote -Code 'G' -Game $game -GuideLevel ([pscustomobject]@{ Disposition = 'guided' })).Source | Should -BeExactly 'signed-rules'
    }
}

Describe 'The rules in code and the Rules block of the decisions file' {
    BeforeAll {
        $script:Decisions = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\scripts\TpmGameSupportDecisions.json')) | ConvertFrom-Json
        $script:Facts = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\testdata\guide-support-facts.json')) | ConvertFrom-Json
    }

    It 'agree for every signal, and for every pair of signals' {
        # The order and the groups are read from the Rules block text, so a change to the block or to the code alone fails here.
        $order = @(([regex]::Match([string]$script:Decisions.Rules[0], 'in this order: ([^.]+)\.').Groups[1].Value) -split ',\s*')
        # The Signals line lists the signals in the same order as the dispositions; a group may name its disposition in brackets, the last group is information only.
        $group = @{}
        $parts = @(([string]$script:Decisions.Rules[2] -replace '^Signals: ', '' -replace '\.$', '') -split ';\s*')
        $parts.Count | Should -Be 7
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $m = [regex]::Match($parts[$i], '^(.*?)(?:\s*\((.*)\))?$')
            if ($i -lt 6) { if ($m.Groups[2].Success) { $m.Groups[2].Value | Should -BeExactly $order[$i] } } else { $m.Groups[2].Value | Should -BeExactly 'information only' }
            foreach ($signal in @($m.Groups[1].Value -split ',\s*')) { $group[$signal] = $(if ($i -lt 6) { $order[$i] } else { '' }) }
        }
        $group.Keys.Count | Should -Be 18
        $expected = {
            param([string[]]$Signals)
            $hit = @($order | Where-Object { $name = $_; @($Signals | Where-Object { $group[$_] -eq $name }).Count -gt 0 })
            $hit
        }
        $signals = @($group.Keys | Sort-Object)
        $cases = New-Object System.Collections.Generic.List[object]
        foreach ($a in $signals) { [void]$cases.Add(@($a)); foreach ($b in $signals) { if ($a -lt $b) { [void]$cases.Add(@($a, $b)) } } }
        [void]$cases.Add(@())
        foreach ($case in $cases) {
            $actual = @(Get-TpmDecisionDispositions -Signals $case)
            $want = @(& $expected $case)
            ($actual -join ',') | Should -BeExactly ($want -join ',') -Because ('signals ' + ($case -join ' + '))
        }
    }

    It 'gives every game of the committed guide facts the level the decisions file records, and none where TPM itself acts' {
        $tableKinds = @('recipe', 'emulator-files', 'gpu-warning', 'path-limit', 'file-version')
        $byProfile = @{}
        foreach ($row in @($script:Decisions.Profiles)) { $byProfile[[string]$row.Profile] = $row }
        $four = @('not-supported', 'needs-own-archive', 'guided', 'register-only')
        $checked = 0
        foreach ($fact in @($script:Facts.Rows)) {
            $row = $byProfile[[string]$fact.profile_name]
            $level = Get-TpmGuideSupportLevel -GuideRow $fact -TableSignals @(@($row.Signals) | Where-Object { $tableKinds -contains $_ })
            if ($four -contains [string]$row.Disposition) { [string]$level.Disposition | Should -BeExactly ([string]$row.Disposition) -Because $row.Profile } else { $level | Should -BeNullOrEmpty -Because $row.Profile }
            $checked++
        }
        $checked | Should -BeGreaterThan 600
    }
}
