#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
    $script:TpmSessionRunId = $null
}

Describe 'Change records' {
    It 'writes one JSON line per step with before and after facts, and hashes only files of 2 MB or less' {
        $state = Join-Path $TestDrive ('state-' + [guid]::NewGuid().ToString('N'))
        $small = Join-Path $TestDrive ('small-' + [guid]::NewGuid().ToString('N') + '.xml')
        Write-SupportText $small '<GameProfile/>'
        $big = Join-Path $TestDrive ('big-' + [guid]::NewGuid().ToString('N') + '.bin')
        $stream = [IO.File]::Create($big)
        try { $stream.SetLength(3MB) } finally { $stream.Dispose() }
        Add-TpmChangeRecord -Step 'Register' -Code 'AAA' -Result Changed -Reason 'GAME_PATH_SAVED' -StateDirectory $state -Files @(
            [ordered]@{ Path = $small; Before = [ordered]@{ Exists = $false }; After = (Get-TpmChangeFileState -Path $small); Backup = '' }
            [ordered]@{ Path = $big; Before = (Get-TpmChangeFileState -Path $big); After = (Get-TpmChangeFileState -Path (Join-Path $TestDrive 'missing.bin')); Backup = '' })
        $lines = @([IO.File]::ReadAllLines((Join-Path $state 'TPM-ChangeRecords.jsonl')))
        $lines.Count | Should -Be 1
        $record = $lines[0] | ConvertFrom-Json
        $record.Step | Should -Be 'Register'
        $record.Result | Should -Be 'Changed'
        $record.Files[0].After.Sha256 | Should -Match '^[0-9A-F]{64}$'
        $record.Files[1].Before.Sha256 | Should -Be 'not computed: over 2 MB'
        $record.Files[1].After.Exists | Should -BeFalse
        [IO.File]::ReadAllBytes((Join-Path $state 'TPM-ChangeRecords.jsonl'))[0] | Should -Not -Be 0xEF
    }

    It 'never throws when the record cannot be written' {
        # Who it protects: the player whose real step (a save) must go on even if the record folder is blocked.
        $blocked = Join-Path $TestDrive ('blocked-' + [guid]::NewGuid().ToString('N'))
        Write-SupportText $blocked 'a file where a folder should be'
        { Add-TpmChangeRecord -Step 'Register' -Result Refused -StateDirectory $blocked } | Should -Not -Throw
    }

    It 'keeps one older file when the records pass 1 MB' {
        $state = Join-Path $TestDrive ('rotate-' + [guid]::NewGuid().ToString('N'))
        Write-SupportText (Join-Path $state 'TPM-ChangeRecords.jsonl') (('{"Step":"Old","Result":"Changed"}' + "`n") * 40000)
        (Get-Item -LiteralPath (Join-Path $state 'TPM-ChangeRecords.jsonl')).Length | Should -BeGreaterThan 1MB
        Add-TpmChangeRecord -Step 'New' -Result Changed -StateDirectory $state
        @([IO.File]::ReadAllLines((Join-Path $state 'TPM-ChangeRecords.jsonl'))).Count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $state 'TPM-ChangeRecords.previous.jsonl') | Should -BeTrue
    }
}

Describe 'Support package: change records' {
    It 'puts a refusal in the package, newest first, with user folders removed' {
        # Who it protects: the #631 tester who needs to know whether anything was saved when the step was refused.
        $f = New-SupportFixture
        $state = Join-Path $f.Script 'State'
        Add-TpmChangeRecord -Step 'ControlsApply' -Code 'AAA' -Result Changed -Reason 'older' -StateDirectory $state
        Add-TpmChangeRecord -Step 'ControlsApply' -Code 'AAA' -Result Refused -Reason 'TeknoParrotUI was running; file C:\Users\Someone\x.xml was not touched' -TeknoParrotUiRunning $true -StateDirectory $state
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $text = Get-SupportZipText $r.PackagePath 'metadata/change-records.json'
        $text | Should -Not -Match 'Someone'
        $doc = $text | ConvertFrom-Json
        $doc.Count | Should -Be 2
        $doc.Records[0].Result | Should -Be 'Refused'
        $doc.Records[0].TeknoParrotUiRunning | Should -BeTrue
        $doc.Records[1].Reason | Should -Be 'older'
    }

    It 'says plainly when nothing was recorded' {
        $f = New-SupportFixture
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        ((Get-SupportZipText $r.PackagePath 'metadata/change-records.json') | ConvertFrom-Json).Note | Should -Match 'No step has recorded'
    }

    It 'keeps the newest 200 records and stays under 256 KB, saying when it left older ones out' {
        $state = Join-Path $TestDrive ('many-' + [guid]::NewGuid().ToString('N'))
        foreach ($index in 1..205) { Add-TpmChangeRecord -Step 'Register' -Code ('G{0:D3}' -f $index) -Result Changed -StateDirectory $state }
        $doc = Get-TpmSupportChangeRecords -StateDirectory $state
        $doc.Count | Should -Be 200
        $doc.Truncated | Should -BeTrue
        $doc.Records[0].Code | Should -Be 'G205'
        $bulky = Join-Path $TestDrive ('bulky-' + [guid]::NewGuid().ToString('N'))
        foreach ($index in 1..20) { Add-TpmChangeRecord -Step 'Register' -Code ('B{0:D2}' -f $index) -Result Failed -Reason ('word ' * 6000) -StateDirectory $bulky }
        $limited = Get-TpmSupportChangeRecords -StateDirectory $bulky
        $limited.Truncated | Should -BeTrue
        $limited.Count | Should -BeLessThan 20
        $limited.Records[0].Code | Should -Be 'B20'
        (ConvertTo-Json -InputObject $limited.Records -Depth 10).Length | Should -BeLessOrEqual 262144
    }

    It 'shows the last controls apply result for a game in the controls table' {
        $f = New-SupportFixture
        [void](Add-SupportGame $f 'AAA')
        Add-TpmChangeRecord -Step 'ControlsApply' -Code 'AAA' -Result Refused -Reason 'TEKNOPARROTUI_RUNNING' -TeknoParrotUiRunning $true -StateDirectory (Join-Path $f.Script 'State')
        Mock Get-TpmControlCoverageAudit {
            [pscustomobject]@{ Rows = @([pscustomobject]@{ Code = [string]$Profiles[0].BaseName; Title = 'A'; Structural = 'Complete'; Why = ''; Missing = @(); OptionalMissing = @()}) }
        }
        [void][IO.Directory]::CreateDirectory((Join-Path $f.Tp 'GameProfiles'))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $row = @(((Get-SupportZipText $r.PackagePath 'metadata/controls-evidence.json') | ConvertFrom-Json).Games)[0]
        $row.LastApply.Result | Should -Be 'Refused'
        $row.LastApply.Reason | Should -Be 'TEKNOPARROTUI_RUNNING'
        $row.LastApply.TeknoParrotUiRunning | Should -BeTrue
    }
}
