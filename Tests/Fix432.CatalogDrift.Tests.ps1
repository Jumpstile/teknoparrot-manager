#Requires -Module Pester

# scripts\Test-TpmCatalogDrift.ps1: every profile resolves to a decision (a recorded one, its family's default, or the generic default) with no
# error, and a new profile with an emulator type nobody has decided about is what makes the tool exit with 1.
# The facts files hold codes, emulator types and revisions only (testdata\teknoparrot-new-profiles-facts.json, testdata\real-game-registration-fixture.json),
# and the pinned snapshot lists the code of every profile it holds. What this CANNOT prove: that the real current catalog has no code outside these.

BeforeAll {
    $script:driftScript = (Resolve-Path (Join-Path $PSScriptRoot '..\scripts\Test-TpmCatalogDrift.ps1')).Path
    . $script:driftScript
    $script:driftDecisions = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\scripts\TpmGameSupportDecisions.json')) | ConvertFrom-Json
    $script:driftIndex = Get-TpmCatalogDecisionIndex -Decisions $script:driftDecisions
    $script:driftPin = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\contracts\snapshots\CURRENT-SNAPSHOT-PIN.json')) | ConvertFrom-Json
    $script:driftManifestPath = Join-Path $PSScriptRoot ('..\contracts\snapshots\' + $script:driftPin.SnapshotId + '\snapshot-manifest.json')
}

Describe 'Every TeknoParrot profile resolves to a decision' {
    It 'gives every code of the pinned catalog, the real registration fixture and the new-profile facts a decision with no error' {
        $codes = New-Object System.Collections.Generic.List[object]
        $manifest = [System.IO.File]::ReadAllText($script:driftManifestPath) | ConvertFrom-Json
        $pinnedProfiles = @($manifest.Files | Where-Object Root -eq 'GameProfiles')
        $currentFacts = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\testdata\teknoparrot-new-profiles-facts.json')) | ConvertFrom-Json
        # The facts file is refreshed from a real TeknoParrot folder (Test-TpmCatalogDrift.ps1 -WriteFactsPath), so it may lag the pin by the games of the newest update.
        # Every code it holds must still be in the pinned catalog. A pinned code it lacks is resolved from its code alone (a recorded decision, else the generic default), never an error.
        $pinnedCodes = New-Object System.Collections.Generic.HashSet[string]
        foreach ($file in $pinnedProfiles) { [void]$pinnedCodes.Add([string]$file.ProfileCode) }
        (@($currentFacts.Profiles.Code | Where-Object { -not $pinnedCodes.Contains([string]$_) }) -join '; ') | Should -BeExactly ''
        foreach ($file in $pinnedProfiles) { [void]$codes.Add(@{ Code = [string]$file.ProfileCode; Emulator = '' }) }
        $registrationFacts = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\testdata\real-game-registration-fixture.json')) | ConvertFrom-Json
        foreach ($facts in @($registrationFacts, $currentFacts)) {
            foreach ($profile in $facts.Profiles) { [void]$codes.Add(@{ Code = [string]$profile.Code; Emulator = [string]$profile.EmulatorType }) }
        }
        $codes.Count | Should -BeGreaterThan 1000
        $bad = New-Object System.Collections.Generic.List[string]
        foreach ($item in $codes) {
            try {
                $decision = Get-TpmCatalogDecision -Code $item.Code -EmulatorType $item.Emulator -Index $script:driftIndex
                if ($decision.Source -notin @('Recorded', 'FamilyDefault', 'GenericDefault') -or [string]::IsNullOrWhiteSpace($decision.Disposition)) { [void]$bad.Add($item.Code) }
            } catch { [void]$bad.Add($item.Code + ': ' + $_.Exception.Message) }
        }
        ($bad -join '; ') | Should -BeExactly ''
        # The new Golden Tee, IGS and IT Arcade Collection games (ElfLdr2) fit that loader's family default: nothing about them needs a person.
        # ROM-set loaders and register-only loaders resolve to FamilyDefault, so nothing about them needs a person.
        $newFacts = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\testdata\teknoparrot-2337-new-profiles-facts.json')) | ConvertFrom-Json
        $elf = @($newFacts.Profiles | Where-Object { $_.EmulatorType -eq 'ElfLdr2' })
        $elf.Count | Should -Be 15
        foreach ($profile in $elf) { (Get-TpmCatalogDecision -Code $profile.Code -EmulatorType $profile.EmulatorType -Index $script:driftIndex).Source | Should -Not -Be 'GenericDefault' }
        # Dr. Micro (TeknoParrot 1.0.0.2348) has its own emulator type and is a recorded exclusion, not the generic default.
        (Get-TpmCatalogDecision -Code 'drmicro' -EmulatorType 'TeknoDrMicro' -Index $script:driftIndex).Source | Should -Not -Be 'GenericDefault'
        # Revolution X (TeknoParrot 1.0.0.2380) runs from revx.zip on TeknoXUnit: a ROM-set loader, so the catalog rebuild needs no hand decision for it.
        (Get-TpmCatalogDecision -Code 'xunit_revx' -EmulatorType 'TeknoXUnit' -Index $script:driftIndex).Source | Should -Not -Be 'GenericDefault'
    }
}

Describe 'Test-TpmCatalogDrift.ps1' {
    It 'lists new profiles that fit a family and exits 0, and exits 1 for a new profile with an emulator type nobody decided about' {
        $folder = Join-Path $TestDrive 'drift-tp'
        $profiles = Join-Path $folder 'GameProfiles'
        New-Item -ItemType Directory -Path $profiles -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $profiles 'BrandNewKnownFamily.xml'), '<GameProfile><EmulatorType>TeknoParrot</EmulatorType><ExecutableName>a.exe</ExecutableName><GameProfileRevision>3</GameProfileRevision></GameProfile>')
        [System.IO.File]::WriteAllText((Join-Path $profiles 'BrandNewTeknosArcadeGame.xml'), '<GameProfile><EmulatorType>TeknosArcade</EmulatorType><ExecutableName>appoooh.zip</ExecutableName></GameProfile>')
        $report = Join-Path $TestDrive 'drift-report.md'
        $facts = Join-Path $TestDrive 'drift-facts.json'
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $script:driftScript -ProfilesPath $folder -ReportPath $report -WriteFactsPath $facts
        $LASTEXITCODE | Should -Be 0
        (Get-Content -LiteralPath $report -Raw) | Should -Match 'Nothing needs a decision'
        (Get-Content -LiteralPath $report -Raw) | Should -Match 'TeknoParrot: BrandNewKnownFamily'
        (Get-Content -LiteralPath $report -Raw) | Should -Match 'TeknosArcade: BrandNewTeknosArcadeGame'
        $knownFacts = ([System.IO.File]::ReadAllText($facts) | ConvertFrom-Json).Profiles | Where-Object { $_.Code -eq 'BrandNewKnownFamily' }
        $knownFacts.GameProfileRevision | Should -Be '3'

        [System.IO.File]::WriteAllText((Join-Path $profiles 'BrandNewLoaderGame.xml'), '<GameProfile><EmulatorType>SomeLoaderFromTheFuture</EmulatorType><ExecutableName>b.exe</ExecutableName></GameProfile>')
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $script:driftScript -ProfilesPath $folder -ReportPath $report
        $LASTEXITCODE | Should -Be 1
        (Get-Content -LiteralPath $report -Raw) | Should -Match '## Needs a decision'
        (Get-Content -LiteralPath $report -Raw) | Should -Match 'BrandNewLoaderGame \| SomeLoaderFromTheFuture'
    }

    It 'exits 1 when a changed profile starts naming the same game file as a profile of another emulator type, and not for a known twin pair' {
        $folder = Join-Path $TestDrive 'drift-shared-file'
        $profiles = Join-Path $folder 'GameProfiles'
        New-Item -ItemType Directory -Path $profiles -Force | Out-Null
        # Both profiles exist in the pinned snapshot; the text differs from it, so both count as changed.
        [System.IO.File]::WriteAllText((Join-Path $profiles 'HOTD3.xml'), '<GameProfile><EmulatorType>cxbxr</EmulatorType><ExecutableName>hod3xb.xbe</ExecutableName></GameProfile>')
        [System.IO.File]::WriteAllText((Join-Path $profiles 'TeknoChiTheHouseOfTheDeadIII.xml'), '<GameProfile><EmulatorType>TeknoChi</EmulatorType><ExecutableName>hod3xb.xbe</ExecutableName></GameProfile>')
        # The twin pair is worked out from TeknoParrot's Metadata: the same game file and the same game name.
        [System.IO.File]::WriteAllText((Join-Path $folder 'Metadata.catalog.json'), '{"HOTD3":{"game_name":"The House of the Dead III"},"TeknoChiTheHouseOfTheDeadIII":{"game_name":"The House of the Dead III"},"TeknoChiGhostSquad":{"game_name":"Ghost Squad"}}')
        $report = Join-Path $TestDrive 'drift-shared-report.md'
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $script:driftScript -ProfilesPath $folder -ReportPath $report
        $LASTEXITCODE | Should -Be 0
        (Get-Content -LiteralPath $report -Raw) | Should -Not -Match 'Shared game files'

        [System.IO.File]::WriteAllText((Join-Path $profiles 'TeknoChiGhostSquad.xml'), '<GameProfile><EmulatorType>TeknoChi</EmulatorType><ExecutableName>hod3xb.xbe</ExecutableName></GameProfile>')
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $script:driftScript -ProfilesPath $folder -ReportPath $report
        $LASTEXITCODE | Should -Be 1
        (Get-Content -LiteralPath $report -Raw) | Should -Match '## Shared game files'
        (Get-Content -LiteralPath $report -Raw) | Should -Match 'hod3xb\.xbe \| (TeknoChiGhostSquad \(TeknoChi\) \| HOTD3 \(cxbxr\)|HOTD3 \(cxbxr\) \| TeknoChiGhostSquad \(TeknoChi\))'
    }
}

Describe 'Compare-TpmCatalogDrift with a pinned profile that no longer reads' {
    It 'lists it under needs a decision, says it is not readable in the report, and does not call it changed' {
        $manifest = [pscustomobject]@{ Files = @([pscustomobject]@{ Root = 'GameProfiles'; ProfileCode = 'PinnedBroken'; SemanticSha256 = ('A' * 64) }) }
        $facts = @([pscustomobject]@{ Code = 'PinnedBroken'; EmulatorType = ''; ExecutableName = ''; SemanticSha256 = ''; Unreadable = 'Data at the root level is invalid.' })
        $drift = Compare-TpmCatalogDrift -Facts $facts -Manifest $manifest -Index $script:driftIndex
        @($drift.NeedsDecision).Count | Should -Be 1
        $drift.NeedsDecision[0].Code | Should -BeExactly 'PinnedBroken'
        @($drift.New).Count | Should -Be 0
        @($drift.Changed).Count | Should -Be 0
        (Get-TpmCatalogDriftReport -Drift $drift) | Should -Match 'PinnedBroken \| \(none\) \| not readable: Data at the root level is invalid\.'
    }
}

Describe 'Compare-TpmCatalogDrift with one ZIP named by several profiles of the same emulator type' {
    It 'lists a cluster that has a new or changed profile, and leaves out a cluster nobody touched and a ZIP only one profile names' {
        # Mutation: remove the SharedZip loop -> the nine new Bank Panic, Funky Bee and Time Limit profiles get a clean report although two of them share one ZIP.
        $row = { param($code, $zip, $hash) [pscustomobject]@{ Code = $code; EmulatorType = 'TeknosArcade'; ExecutableName = $zip; SemanticSha256 = $hash; Unreadable = '' } }
        $facts = @(
            (& $row 'bankp_bankp' 'bankp.zip' 'h1'), (& $row 'bankp_bankpt' 'bankp.zip' 'h2'), (& $row 'bankp_combh' 'combh.zip' 'h3'),
            (& $row 'oldgame_a' 'old.zip' 'h4'), (& $row 'oldgame_b' 'old.zip' 'h5'))
        $manifest = [pscustomobject]@{ Files = @(
            [pscustomobject]@{ Root = 'GameProfiles'; ProfileCode = 'oldgame_a'; SemanticSha256 = 'h4' },
            [pscustomobject]@{ Root = 'GameProfiles'; ProfileCode = 'oldgame_b'; SemanticSha256 = 'h5' }) }
        $drift = Compare-TpmCatalogDrift -Facts $facts -Manifest $manifest -Index $script:driftIndex
        @($drift.SharedZip).Count | Should -Be 1
        $drift.SharedZip[0].File | Should -BeExactly 'bankp.zip'
        @($drift.SharedZip[0].Codes) -join ',' | Should -BeExactly 'bankp_bankp,bankp_bankpt'
        $report = Get-TpmCatalogDriftReport -Drift $drift
        $report | Should -Match '## Shared ZIPs \(same emulator type\)'
        $report | Should -Match '\| bankp\.zip \| TeknosArcade \| bankp_bankp, bankp_bankpt \|'
        $report | Should -Not -Match 'old\.zip'
    }
}

Describe 'The opt-in GameDiscovery cross-check (report only)' {
    BeforeAll {
        $script:discSetup = Join-Path $TestDrive 'disc-setup'
        New-Item -ItemType Directory -Path $script:discSetup -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:discSetup 'D.xml'), '<GameSetup><GameExecutableLocation>elf\other.elf</GameExecutableLocation><GameTestExecutableLocation>elf\test2.elf</GameTestExecutableLocation></GameSetup>')
        $script:discCatalog = '{"schemaVersion":1,"entries":[' +
            '{"gameId":"A","variants":[{"executable":"a.zip","directoryHints":[],"requiredFiles":[]}]},' +
            '{"gameId":"B","variants":[{"executable":"sub/b_alt.exe","directoryHints":[],"requiredFiles":[]}]},' +
            '{"gameId":"C","variants":[{"executable":"game.exe","directoryHints":[],"requiredFiles":[]}]},' +
            '{"gameId":"D","variants":[{"executable":"elf/d.elf","testExecutable":"elf/test.elf","directoryHints":[],"requiredFiles":[]}]},' +
            '{"gameId":"E","variants":[{"executable":"e.exe","directoryHints":["Game E (2001)"],"requiredFiles":["data/x.bin"]}]},' +
            '{"gameId":"E2","variants":[{"executable":"e2.exe","directoryHints":[],"requiredFiles":[]}]},' +
            '{"gameId":"NoProfile","variants":[{"executable":"n.exe","directoryHints":[],"requiredFiles":[]}]}]}'
        $script:discFacts = @(
            [pscustomobject]@{ Code = 'A'; ExecutableName = 'a.zip' }, [pscustomobject]@{ Code = 'B'; ExecutableName = 'b.exe' },
            [pscustomobject]@{ Code = 'C'; ExecutableName = '' }, [pscustomobject]@{ Code = 'D'; ExecutableName = 'd.elf' },
            [pscustomobject]@{ Code = 'E'; ExecutableName = 'e.exe' }, [pscustomobject]@{ Code = 'E2'; ExecutableName = 'e2.exe' })
        $script:discDat = '{"Games":[{"Name":"Game E (2002)","GameProfile":"E","GameProfile2":"E2","Executable":"f.exe","Files":["other.bin"]}]}'
    }

    It 'lists only real disagreements, counts missing rows separately, and treats empty evidence as no evidence' {
        # Mutation: call a profile with no game file name, or a missing GameSetup row, a disagreement -> 2000 false alarms in the real report.
        $result = Compare-TpmGameDiscovery -Catalog ($script:discCatalog | ConvertFrom-Json) -Facts $script:discFacts -SetupDir $script:discSetup -DatFixture ($script:discDat | ConvertFrom-Json)
        @($result.Disagreements | ForEach-Object { $_.Code } | Sort-Object) -join ',' | Should -BeExactly 'B,D,E'
        (@($result.Disagreements | Where-Object Code -eq 'B')[0].Issues -join ' ') | Should -Match 'sub/b_alt\.exe is not a file the profile names \(b\.exe\)'
        $d = @($result.Disagreements | Where-Object Code -eq 'D')[0].Issues -join ' '
        $d | Should -Match 'game file elf/d\.elf but GameSetup says other\.elf'
        $d | Should -Match 'test file elf/test\.elf but GameSetup says test2\.elf'
        $e = @($result.Disagreements | Where-Object Code -eq 'E')[0].Issues -join ' '
        $e | Should -Match 'e\.exe but the Eggman list names f\.exe'
        $e | Should -Match 'required file data/x\.bin is not in the Eggman set'
        $e | Should -Match 'no directory hint of the catalog equals the Eggman name Game E \(2002\)'
        # The second profile of a game is not compared with the list's one Executable.
        @($result.Disagreements | Where-Object Code -eq 'E2').Count | Should -Be 0
        @($result.NoProfile) -join ',' | Should -BeExactly 'NoProfile'
        @($result.NoSetup).Count | Should -Be 6
        @($result.NoDat).Count | Should -Be 5
    }

    It 'names the new profiles, says what each was compared with, and says when the catalog does not have one' {
        $result = Compare-TpmGameDiscovery -Catalog ($script:discCatalog | ConvertFrom-Json) -Facts $script:discFacts
        $report = Get-TpmGameDiscoveryReport -Result $result -Highlight @('A', 'B', 'BrandNew')
        $report | Should -Match '- A: agrees \(compared with: profile\)'
        $report | Should -Match '- B: catalog game file sub/b_alt\.exe is not a file the profile names'
        $report | Should -Match '- BrandNew: not in catalog\.json'
        $report | Should -Match 'GameSetup not given\. Eggman fixture not given\.'
    }

    It 'is off unless asked for, and when asked it writes the report without changing the exit code' {
        $folder = Join-Path $TestDrive 'disc-tp'
        $profiles = Join-Path $folder 'GameProfiles'
        New-Item -ItemType Directory -Path $profiles -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $profiles 'A.xml'), '<GameProfile><EmulatorType>TeknoParrot</EmulatorType><ExecutableName>a.zip</ExecutableName></GameProfile>')
        $catalogPath = Join-Path $TestDrive 'disc-catalog.json'
        [System.IO.File]::WriteAllText($catalogPath, $script:discCatalog)
        $drift = Join-Path $TestDrive 'disc-drift.md'
        $discovery = Join-Path $TestDrive 'disc-report.md'
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $script:driftScript -ProfilesPath $folder -ReportPath $drift
        $plainExit = $LASTEXITCODE
        (Get-Content -LiteralPath $drift -Raw) | Should -Not -Match 'GameDiscovery'
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $script:driftScript -ProfilesPath $folder -ReportPath $drift -GameDiscoveryPath $catalogPath -DiscoveryReportPath $discovery
        $LASTEXITCODE | Should -Be $plainExit
        (Get-Content -LiteralPath $discovery -Raw) | Should -Match 'GameDiscovery cross-check'
        (Get-Content -LiteralPath $discovery -Raw) | Should -Match '- A: agrees \(compared with: profile\)'
    }
}
