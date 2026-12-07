#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Support package privacy' {
    It 'removes e-mail addresses, the PC name and the Windows user name from every file in the ZIP' {
        # Who it protects: a tester who posts the ZIP on a public GitHub issue.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') ("[2026-12-01 10:00:00] Started on TESTPC01 by TesterAnna`r`n[2026-12-01 10:00:01] Mail anna.tester@example.com failed`r`n[2026-12-01 10:00:02] Folder C:\Users\TesterAnna\Desktop\x`r`n[2026-12-01 10:00:03] password=topsecret`r`n")
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-ActionItems.txt') 'Report for testpc01'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ComputerName 'TESTPC01' -UserName 'TesterAnna'
        $r.Succeeded | Should -BeTrue
        foreach ($entry in (Get-SupportZipEntries $r.PackagePath)) {
            $text = Get-SupportZipText $r.PackagePath $entry
            $text | Should -Not -Match '(?i)TESTPC01|TesterAnna|anna\.tester@example\.com|topsecret' -Because $entry
        }
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match '<computer>'
    }

    It 'ignores a PC or user name shorter than three characters so ordinary words stay readable' {
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'TeknoParrot-Manager.log') "[2026-12-01 10:00:00] go to pc now`r`n"
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -ComputerName 'pc' -UserName 'go'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match 'go to pc now'
    }

    It 'removes a user folder from JSON values, nested objects and single-item lists' {
        # JSON doubles every backslash, so only redacting before serializing catches the path.
        $stage = Join-Path $TestDrive ('json-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $stage 'metadata'))
        Write-TpmSupportMetadataJson -StageDirectory $stage -Name 'x.json' -Object ([ordered]@{
            Path = 'C:\Users\Someone\x'
            Nested = [ordered]@{ Items = @('D:\Users\Other\y') }
            Object = [pscustomobject]@{ Share = '\\box\games\z' }
        })
        $text = [IO.File]::ReadAllText((Join-Path $stage 'metadata\x.json'))
        $text | Should -Not -Match 'Someone|Other|box'
        $json = $text | ConvertFrom-Json
        $json.Path | Should -Be '<user-profile>'
        $json.Object.Share | Should -Be '<network-path>'
        @($json.Nested.Items).Count | Should -Be 1
        @($json.Nested.Items)[0] | Should -Be '<user-profile>'
    }
}
