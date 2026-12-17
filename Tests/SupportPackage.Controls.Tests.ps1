#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Support package: learned controller data' {
    It 'copies what TPM saved about the cabinet and controls, removes user folders, and never copies the fingerprint secret' {
        # Who it protects: a tester whose controls TPM left alone; the package must say why without asking again.
        $f = New-SupportFixture
        $state = Join-Path $f.Script 'State'
        Write-SupportText (Join-Path $state 'Controls\cabinet.json') '{"Players":2,"Saved":"C:\\Users\\Someone\\Desktop\\cab.json"}'
        Write-SupportText (Join-Path $state 'ControllerBaseline.json') '{"Devices":1}'
        Write-SupportText (Join-Path $state 'Controls\own-controls.json') '{"Games":["AAA"]}'
        Write-SupportText (Join-Path $state 'Controls\control-evidence.json') '{"AAA":"verified"}'
        Write-SupportText (Join-Path $state 'Controls\controller-salt.txt') 'SALT-SECRET-VALUE-123'
        Write-SupportText (Join-Path $state 'Controls\led-colors.json') '{"Led":"red"}'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        $entries = Get-SupportZipEntries $r.PackagePath
        foreach ($name in @('cabinet.json', 'ControllerBaseline.json', 'own-controls.json', 'control-evidence.json')) { $entries | Should -Contain ('metadata/controls/' + $name) }
        $entries | Should -Not -Contain 'metadata/controls/controller-salt.txt'
        $entries | Should -Not -Contain 'metadata/controls/led-colors.json'
        foreach ($entry in $entries) { (Get-SupportZipText $r.PackagePath $entry) | Should -Not -Match 'SALT-SECRET-VALUE-123|Someone' -Because $entry }
        (Get-SupportZipText $r.PackagePath 'metadata/controls/cabinet.json') | Should -Match '<user-profile>'
        @($r.Records | Where-Object { $_.Source -eq 'TPM controls:controller-salt.txt' })[0].Status | Should -Be 'IntentionallyExcluded'
        @($r.Records | Where-Object { $_.Destination -eq 'metadata\controls\cabinet.json' }).Count | Should -Be 1
    }

    It 'does not copy the vendor and product numbers an older version saved as a trackball name' {
        # Who it protects: a tester who posts the package on a public GitHub issue. Older versions named a mouse Windows did not name "Mouse (VID_xxxx&PID_xxxx)";
        # Windows PowerShell 5.1 wrote the & in the file as \u0026, PowerShell 7 as &.
        # Mutation: take the old-name rule out of Redact-TpmSupportText -> the numbers are in the copied cabinet file and in the Controls choice facts.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'State\Controls\cabinet.json') '{"Version":1,"Players":2,"ButtonsPerPlayer":6,"Keys":{},"Trackball":{"X":{"Axis":"X","DeviceName":"Mouse (VID_AAAA\u0026PID_BBBB)"},"Y":{"Axis":"Y","DeviceName":"Mouse (VID_AAAA&PID_BBBB)"}}}'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        foreach ($entry in (Get-SupportZipEntries $r.PackagePath)) { (Get-SupportZipText $r.PackagePath $entry) | Should -Not -Match 'VID_AAAA|PID_BBBB' -Because $entry }
        $copied = (Get-SupportZipText $r.PackagePath 'metadata/controls/cabinet.json') | ConvertFrom-Json
        $copied.Trackball.X.DeviceName | Should -BeExactly 'Mouse (<device-id>)'
        $copied.Trackball.Y.DeviceName | Should -BeExactly 'Mouse (<device-id>)'
        ((Get-SupportZipText $r.PackagePath 'metadata/system-facts.json') | ConvertFrom-Json).ControlsChoice.TrackballDevice | Should -BeExactly 'Mouse (<device-id>)'
    }

    It 'has no controls folder when TPM saved nothing' {
        $f = New-SupportFixture
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        @(Get-SupportZipEntries $r.PackagePath | Where-Object { $_ -like 'metadata/controls/*' }).Count | Should -Be 0
    }

    It 'writes one row per audited game with the entries that are set, the Input API and the count rule' {
        # Who it protects: the tester who sees "7 of 8" and nobody can tell which rule made the number (#631).
        $f = New-SupportFixture
        $code = 'AAA'
        $exe = Join-Path $f.Games 'AAA\AAA.exe'
        [void](Add-SupportGame $f $code)
        Write-SupportText (Join-Path $f.Profiles 'AAA.xml') ('<GameProfile><GamePath>' + $exe + '</GamePath><ConfigValues><FieldInformation><FieldName>Input API</FieldName><FieldValue>DirectInput</FieldValue></FieldInformation></ConfigValues><JoystickButtons><JoystickButtons><ButtonName>P1 Start</ButtonName><InputMapping>P1Start</InputMapping><DirectInputButton><Button>1</Button></DirectInputButton></JoystickButtons><JoystickButtons><ButtonName>P1 Left</ButtonName><InputMapping>P1Left</InputMapping></JoystickButtons><JoystickButtons><ButtonName>P1 Right</ButtonName><InputMapping>P1Right</InputMapping></JoystickButtons></JoystickButtons></GameProfile>')
        Mock Get-TpmControlCoverageAudit {
            [pscustomobject]@{ Rows = @([pscustomobject]@{ Code = [string]$Profiles[0].BaseName; Title = 'A Game'; Structural = 'Partial'; Why = 'NoControls'; Missing = @('P1 Left'); OptionalMissing = @() }) }
        }
        [void][IO.Directory]::CreateDirectory((Join-Path $f.Tp 'GameProfiles'))
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -TeknoParrotRoot $f.Tp -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $doc = (Get-SupportZipText $r.PackagePath 'metadata/controls-evidence.json') | ConvertFrom-Json
        $doc.CountRule | Should -Be 'entries'
        $doc.ControlsAudit | Should -Be 'run'
        $row = @($doc.Games)[0]
        $row.Code | Should -Be 'AAA'
        $row.Structural | Should -Be 'Partial'
        $row.Set | Should -Be 1
        $row.Total | Should -Be 3
        $row.InputApi | Should -Be 'DirectInput'
        $row.WhyText | Should -Match 'does not recognize the names'
        @($row.Missing) | Should -Be @('P1 Left')
        (Get-SupportZipText $r.PackagePath 'MANIFEST.txt') | Should -Match 'Controls count rule: entries\.'
    }
}
