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
        ($currentFacts.Profiles.Code | Sort-Object) | Should -BeExactly ($pinnedProfiles.ProfileCode | Sort-Object)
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
