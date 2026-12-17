#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Support package: games that need attention' {
    It 'lists a game the TPM log warned about and collects it, even when it sorts last' {
        # Who it protects: a tester whose broken game is late in the alphabet and whose library is large.
        $f = New-SupportFixture
        foreach ($code in @('AAA', 'BBB', 'CCC', 'ZZ_Quake')) { [void](Add-SupportGame $f $code) }
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') ("[2026-12-01 10:00:00] WARN [CONTROLS] NO_BUTTONS: No controls were found. code=ZZ_Quake`r`n[2026-12-01 10:00:01] Fine line about AAA`r`n")
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $must = (Get-SupportZipText $r.PackagePath 'metadata/must-collect.json') | ConvertFrom-Json
        $must.Count | Should -Be 1
        $must.Games[0].Code | Should -Be 'ZZ_Quake'
        @($must.Games[0].Reasons) | Should -Contain 'log:NO_BUTTONS'
        $inventory = (Get-SupportZipText $r.PackagePath 'metadata/profile-inventory.json') | ConvertFrom-Json
        (@($inventory.Profiles | Where-Object Code -eq 'ZZ_Quake')[0]).MustCollect | Should -BeTrue
        (@($inventory.Profiles | Where-Object Code -eq 'AAA')[0]).MustCollect | Should -BeFalse
        $inventory.DispositionCounts.SNAPSHOT_INCLUDED | Should -Be 4
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'Games that need attention: 1 found, 1 collected\.'
    }

    It 'lists games whose controls the audit calls partial and says when the audit did not run' {
        $f = New-SupportFixture
        foreach ($code in @('AAA', 'BBB')) { [void](Add-SupportGame $f $code) }
        Mock Get-TpmControlCoverageAudit {
            $code = [string]$Profiles[0].BaseName
            $state = if ($code -eq 'BBB') { 'Partial' } else { 'Complete' }
            [pscustomobject]@{ Rows = @([pscustomobject]@{ Code = $code; Title = $code; Structural = $state; Why = 'two controls have no key'; Missing = @(); OptionalMissing = @() }) }
        }
        [void][IO.Directory]::CreateDirectory((Join-Path $f.Tp 'GameProfiles'))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $must = (Get-SupportZipText $r.PackagePath 'metadata/must-collect.json') | ConvertFrom-Json
        $must.ControlsAudit | Should -Be 'run'
        @($must.Games.Code) | Should -Be @('BBB')
        @($must.Games[0].Reasons) | Should -Contain 'controls:Partial:two controls have no key'

        $g = New-SupportFixture
        [void](Add-SupportGame $g 'AAA')
        $r2 = New-TpmSupportPackage -ScriptRoot $g.Script -OutputRoot $g.Output -UserProfilesDir $g.Profiles -ApprovedGamesRoot $g.Games
        ((Get-SupportZipText $r2.PackagePath 'metadata/must-collect.json') | ConvertFrom-Json).ControlsAudit | Should -Match '^not run'
    }

    It 'puts ledger refusals and log warnings before controls rows and keeps every reason once' {
        $ledger = [pscustomobject]@{ Ledger = [ordered]@{ Operations = @([ordered]@{ Mappings = @(
            [ordered]@{ Code = 'LEDG'; State = 'REFUSED' }, [ordered]@{ Code = 'OKAY'; State = 'VERIFIED' }) }) } }
        $audit = @(
            [pscustomobject]@{ Code = 'CTRL'; Structural = 'Missing'; Why = 'no controls' }
            [pscustomobject]@{ Code = 'LEDG'; Structural = 'Partial'; Why = 'half' }
            [pscustomobject]@{ Code = 'DONE'; Structural = 'Complete'; Why = '' })
        $warnings = @([pscustomobject]@{ Code = 'WARN1'; Reason = 'DUPLICATE_KEY' }, [pscustomobject]@{ Code = 'WARN1'; Reason = 'DUPLICATE_KEY' })
        $list = @(Get-TpmSupportMustCollectCodes -AuditRows $audit -LedgerProjection $ledger -LogWarnings $warnings -SharedFolders @{ SHARE = @('OTHER') })
        @($list.Code) | Should -Be @('LEDG', 'WARN1', 'CTRL', 'SHARE')
        @($list[0].Reasons) | Should -Be @('ledger:REFUSED', 'controls:Partial:half')
        @($list[1].Reasons) | Should -Be @('log:DUPLICATE_KEY')
    }

    It 'flags two different games that share one folder and leaves twin profiles of one game alone' {
        # Who it protects: the tester whose profile points at another game's folder (#640, #441).
        $games = Join-Path $TestDrive 'ShareGames'
        $entries = @(
            [pscustomobject]@{ Code = 'ONE'; GamePath = (Join-Path $games 'Pack\one.exe') }
            [pscustomobject]@{ Code = 'TWO'; GamePath = (Join-Path $games 'Pack\sub\two.exe') }
            [pscustomobject]@{ Code = 'SOLO'; GamePath = (Join-Path $games 'Alone\solo.exe') }
            [pscustomobject]@{ Code = 'TWIN_A'; GamePath = (Join-Path $games 'Same\game.exe') }
            [pscustomobject]@{ Code = 'TWIN_B'; GamePath = (Join-Path $games 'Same\game.exe') }
            [pscustomobject]@{ Code = 'LISTED_A'; GamePath = (Join-Path $games 'Dat\a.exe') }
            [pscustomobject]@{ Code = 'LISTED_B'; GamePath = (Join-Path $games 'Dat\b.exe') })
        $map = Get-TpmSupportSharedFolderMap -Entries $entries -GamesRoot $games -TwinCodes @('LISTED_B')
        @($map.Keys | Sort-Object) | Should -Be @('ONE', 'TWO')
        @($map['ONE']) | Should -Be @('TWO')
        $map.ContainsKey('SOLO') | Should -BeFalse
    }

    It 'matches an AutoSync refusal to a game by its code or title and ignores unknown names' {
        $dir = Join-Path $TestDrive ('warn-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($dir)
        Write-SupportText (Join-Path $dir 'tpm-01.txt') ("[2026-12-01 10:00:00] AutoSync: refused 'Pack Game' -- not in the published selection manifest.`r`n[2026-12-01 10:00:01] AutoSync: refused 'Unknown Zip' -- x`r`n")
        $records = New-Object System.Collections.Generic.List[object]
        [void]$records.Add([pscustomobject]@{ Source = 'TPM:TeknoParrot-Manager.log'; Status = 'Collected'; Destination = 'tpm-01.txt' })
        $found = @(Get-TpmSupportLogWarnings -Records $records -DiagnosticsDirectory $dir -NameToCode @{ 'pack game' = 'PACK' })
        $found.Count | Should -Be 1
        $found[0].Code | Should -Be 'PACK'
        $found[0].Reason | Should -Be 'AUTOSYNC_REFUSED'
    }

    It 'finds the game a controls warning was written about, from the log line the warning writer really writes, and keeps the code off the screen' {
        # Who it protects: the tester whose controls save failed for one game: that game must be on the package's list of games that need attention.
        # Mutation: write the warning without the game code -> the log line has no code= and the game is never found.
        $script:warnLog = New-Object System.Collections.Generic.List[string]
        $script:warnScreen = New-Object System.Collections.Generic.List[string]
        Mock Write-TpmText { [void]$script:warnScreen.Add([string]$Text) }
        Mock Write-Log { [void]$script:warnLog.Add('[2026-12-01 10:00:00] ' + $msg) }
        Write-TpmWarning -Text 'Pack Game: keys not confirmed. The new keys did not read back.' -Code 'CONTROLS' -ReasonCode 'Failed' -ProfileCode 'PACK'
        Write-TpmWarning -Text 'No registered games were found.' -Code 'CONTROLS' -ReasonCode 'NO_GAMES'
        ($script:warnScreen -join ' ') | Should -Not -Match 'code='
        $dir = Join-Path $TestDrive ('warn-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($dir)
        Write-SupportText (Join-Path $dir 'tpm-01.txt') (($script:warnLog -join "`r`n") + "`r`n")
        $records = New-Object System.Collections.Generic.List[object]
        [void]$records.Add([pscustomobject]@{ Source = 'TPM:TeknoParrot-Manager.log'; Status = 'Collected'; Destination = 'tpm-01.txt' })
        $found = @(Get-TpmSupportLogWarnings -Records $records -DiagnosticsDirectory $dir -NameToCode @{})
        $found.Count | Should -Be 1
        $found[0].Code | Should -Be 'PACK'
        $found[0].Reason | Should -Be 'Failed'
    }
}
