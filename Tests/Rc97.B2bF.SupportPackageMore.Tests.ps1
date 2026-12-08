#Requires -Module Pester

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
}

Describe 'Support package: the saved registration action list' {
    It 'holds TeknoParrot-Manager-RegistrationItems.txt as tpm-16 and keeps every older tpm number where it was' {
        # Who it protects: the tester whose ACTION REQUIRED list (#436) was never in the package; and the developer who reads tpm-01..tpm-15 by number.
        $f = New-SupportFixture
        Write-SupportText (Join-Path $f.Script 'Logs\TeknoParrot-Manager.log') 'CURRENT-LOG-LINE'
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-controls.txt') 'CONTROLS-REPORT'
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-ActionItems.txt') 'ACTION-ITEMS-REPORT'
        Write-SupportText (Join-Path $f.Script 'Logs\TeknoParrot-Manager.previous.log') 'PREVIOUS-LOG-LINE'
        Write-SupportText (Join-Path $f.Script 'Reports\TeknoParrot-Manager-RegistrationItems.txt') 'REGISTRATION-ITEMS-REPORT'
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output
        $r.Succeeded | Should -BeTrue
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-16-TeknoParrot-Manager-RegistrationItems.txt') | Should -Match 'REGISTRATION-ITEMS-REPORT'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-01-TeknoParrot-Manager.log.txt') | Should -Match 'CURRENT-LOG-LINE'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-02-TeknoParrot-Manager-controls.txt') | Should -Match 'CONTROLS-REPORT'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-03-TeknoParrot-Manager-ActionItems.txt') | Should -Match 'ACTION-ITEMS-REPORT'
        (Get-SupportZipText $r.PackagePath 'diagnostics/tpm-15-TeknoParrot-Manager.previous.log.txt') | Should -Match 'PREVIOUS-LOG-LINE'
        (Get-SupportZipText $r.PackagePath 'README.txt') | Should -Match 'tpm-15 is the previous log'
    }
}
