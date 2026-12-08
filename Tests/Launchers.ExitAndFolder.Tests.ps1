BeforeAll {
    $repoRoot = [System.IO.Directory]::GetParent($PSScriptRoot).FullName
    $managerBat = Join-Path $repoRoot 'TeknoParrot-Manager.bat'
    $syncBat = Join-Path $repoRoot 'Sync-And-Run.bat'
    # git writes warnings to stderr even when it succeeds (for example "You appear to have cloned an empty repository."). Windows PowerShell 5.1 turns
    # that text into a thrown error when the run uses ErrorActionPreference 'Stop' and the call merges stderr with 2>&1, so every git call in this file
    # goes through this helper: it never throws on stderr text, it throws on a non-zero exit code (with git's own message), and it returns stdout only.
    function Invoke-TestGit {
        $savedPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $output = @(& git @args 2>&1)
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $savedPreference
        }
        if ($exitCode -ne 0) {
            throw ('git {0} failed with exit code {1}: {2}' -f ($args -join ' '), $exitCode, (($output | ForEach-Object { [string]$_ }) -join ' '))
        }
        @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { [string]$_ })
    }
}

Describe 'TeknoParrot-Manager.bat' {
    It 'passes TPM exit code on to the caller' {
        # Mutation: remove the exit line -> the launcher ends with code 0 even when TPM failed.
        $dir = Join-Path $TestDrive 'launcher-exit'
        [void][IO.Directory]::CreateDirectory($dir)
        Copy-Item -LiteralPath $managerBat -Destination $dir
        [IO.File]::WriteAllText((Join-Path $dir 'TeknoParrot-Manager.ps1'), 'exit 3')
        & cmd.exe /c ('"' + (Join-Path $dir 'TeknoParrot-Manager.bat') + '" < nul') | Out-Null
        $LASTEXITCODE | Should -Be 3
        [IO.File]::WriteAllText((Join-Path $dir 'TeknoParrot-Manager.ps1'), 'exit 0')
        & cmd.exe /c ('"' + (Join-Path $dir 'TeknoParrot-Manager.bat') + '" < nul') | Out-Null
        $LASTEXITCODE | Should -Be 0
    }

    It 'shows no false error when an update replaces the launcher while TPM is running' {
        # Mutation: put the exit-code lines back on their own lines -> cmd re-reads the changed file at the old position and prints
        # "'rrorlevel' is not recognized" plus "Script exited with an error" after a successful update.
        $dir = Join-Path $TestDrive 'launcher-replaced'
        [void][IO.Directory]::CreateDirectory($dir)
        $launcher = Join-Path $dir 'TeknoParrot-Manager.bat'
        Copy-Item -LiteralPath $managerBat -Destination $launcher
        # A stand-in manager that does what the update does to the running launcher: moves it aside, then moves a longer new
        # launcher into its place (Invoke-TpmTransactionalPromote), and ends normally.
        [IO.File]::WriteAllText((Join-Path $dir 'staged-launcher.bat'), ([IO.File]::ReadAllText($launcher).Replace('Manager launcher.', 'Manager launcher for testers.')))
        $manager = '$bat = Join-Path $PSScriptRoot ''TeknoParrot-Manager.bat''' + "`r`n" +
            'Move-Item -LiteralPath $bat -Destination (Join-Path $PSScriptRoot ''rollback-copy.bat'') -Force -ErrorAction Stop' + "`r`n" +
            'Move-Item -LiteralPath (Join-Path $PSScriptRoot ''staged-launcher.bat'') -Destination $bat -ErrorAction Stop' + "`r`n" + 'exit 0'
        [IO.File]::WriteAllText((Join-Path $dir 'TeknoParrot-Manager.ps1'), $manager)
        $output = (& cmd.exe /c ('"' + $launcher + '" < nul 2>&1')) -join "`n"
        $LASTEXITCODE | Should -Be 0
        $output | Should -Not -Match 'Script exited with an error'
        $output | Should -Not -Match 'not recognized'
    }
}

Describe 'Sync-And-Run.bat' {
    It 'stops when its own folder cannot be opened and leaves the repo it was started from alone' {
        # Mutation: remove the pushd check -> the launcher fetches and merges in whatever repo the caller was in.
        $root = Join-Path $TestDrive 'sync'
        [void][IO.Directory]::CreateDirectory($root)
        $git = @('-c', 'user.name=t', '-c', 'user.email=t@t')
        Push-Location $root
        try {
            Invoke-TestGit -c init.defaultBranch=main init -q --bare origin.git | Out-Null
            Invoke-TestGit clone -q origin.git work | Out-Null
            Invoke-TestGit clone -q origin.git other | Out-Null
            foreach ($name in @('work', 'other')) {
                Push-Location (Join-Path $root $name)
                Invoke-TestGit checkout -q -b main | Out-Null
                Pop-Location
            }
            Push-Location (Join-Path $root 'work')
            Set-Content -LiteralPath 'f.txt' -Value 'one'
            Invoke-TestGit add f.txt | Out-Null; Invoke-TestGit @git commit -q -m one | Out-Null; Invoke-TestGit push -q origin main | Out-Null
            Pop-Location
            Push-Location (Join-Path $root 'other')
            Invoke-TestGit pull -q origin main | Out-Null
            Add-Content -LiteralPath 'f.txt' -Value 'two'
            Invoke-TestGit @git commit -q -am two | Out-Null; Invoke-TestGit push -q origin main | Out-Null
            Pop-Location

            # A copy of the launcher whose own folder is an unreachable share; TPM call is harmless.
            $text = [IO.File]::ReadAllText($syncBat)
            $text = $text.Replace('pushd "%~dp0"', 'pushd "\\localhost\NO_SUCH_SHARE_FOR_TEST\x"').Replace('"%~dp0TeknoParrot-Manager.ps1"', '"' + (Join-Path $root 'none.ps1') + '"')
            $probe = Join-Path $root 'probe.bat'
            [IO.File]::WriteAllText($probe, $text)

            Push-Location (Join-Path $root 'work')
            $before = Invoke-TestGit rev-parse HEAD
            $output = (& cmd.exe /c ('"' + $probe + '" < nul 2>&1')) -join "`n"
            $code = $LASTEXITCODE
            $after = Invoke-TestGit rev-parse HEAD
            Pop-Location
        } finally { Pop-Location }
        $after | Should -BeExactly $before
        $code | Should -Be 1
        $output | Should -Match 'Could not open the folder this launcher is in'
        $output | Should -Not -Match 'Fetching latest'
    }
}
