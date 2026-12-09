#Requires -Module Pester

# Issue 276: the validation report runs as its own process (the way a release or arcade test starts it): it never waits for input, ends with the
# exit code that its own JSON names, changes nothing in the TeknoParrot folder and writes no log. The child is started with the same
# PowerShell that runs this test (Windows PowerShell 5.1 here; the CI step for PowerShell 7 runs this file under pwsh).
# Real folders under $TestDrive only. What this CANNOT prove: a run against a real TeknoParrot install.

BeforeAll {
    $script:f276Script = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $script:f276Host = (Get-Process -Id $PID).Path
    # Every file and folder under a path with its write time (files: size too). Folder times are read through the folder itself (a directory
    # listing can show a stale folder time on Windows), after a short wait so the fixture's own writes have settled. Equal text = nothing
    # was added, removed or changed, not even a folder's own time.
    function Get-F276Snapshot {
        param([string]$Path)
        Start-Sleep -Milliseconds 1000
        $base = (Resolve-Path -LiteralPath $Path).Path.TrimEnd('\')
        return ((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
            if ($_.PSIsContainer) { 'D|{0}|{1}' -f $_.FullName.Substring($base.Length), [System.IO.Directory]::GetLastWriteTimeUtc($_.FullName).Ticks }
            else { 'F|{0}|{1}|{2}' -f $_.FullName.Substring($base.Length), $_.Length, [System.IO.File]::GetLastWriteTimeUtc($_.FullName).Ticks }
        }) -join "`n")
    }
}

Describe 'The validation report as its own process (issue 276)' {
    It 'ends without any input, exits with the code its JSON names, changes nothing and writes no log' {
        $root = Join-Path $TestDrive ('tp-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $games = Join-Path $TestDrive ('games-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        foreach ($folder in @((Join-Path $root 'GameProfiles'), (Join-Path $root 'UserProfiles'), (Join-Path $root 'TeknoParrotManager\State'), $games)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
        Set-Content -LiteralPath (Join-Path $root 'TeknoParrotUi.exe') -Value 'x'
        Set-Content -LiteralPath (Join-Path $root 'ParrotData.xml') -Value '<ParrotData><FirstTimeSetupComplete>true</FirstTimeSetupComplete></ParrotData>'
        Set-Content -LiteralPath (Join-Path $root 'GameProfiles\Ready.xml') -Value '<GameProfile/>'
        $readyExe = Join-Path $games 'Ready\game.exe'
        New-Item -ItemType Directory -Path (Split-Path $readyExe) -Force | Out-Null
        Set-Content -LiteralPath $readyExe -Value 'x'
        Set-Content -LiteralPath (Join-Path $root 'UserProfiles\Ready.xml') -Value ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f $readyExe)
        Set-Content -LiteralPath (Join-Path $root 'UserProfiles\Hidden.xml') -Value ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f (Join-Path $games 'Hidden\gone.exe'))
        Set-Content -LiteralPath (Join-Path $root 'UserProfiles\Gone.xml') -Value ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f (Join-Path $games 'Gone\gone.exe'))
        Set-Content -LiteralPath (Join-Path $root 'TeknoParrotManager\State\IgnoredGames.json') -Value '{"Schema":1,"Games":["Hidden"]}'
        $jsonFolder = Join-Path $TestDrive ('out-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $jsonFolder -Force | Out-Null
        $json = Join-Path $jsonFolder 'report.json'
        $before = Get-F276Snapshot -Path $root
        $scriptFolderLogsBefore = @(Get-ChildItem -LiteralPath (Split-Path $script:f276Script) -Filter '*.log' -Recurse -File -ErrorAction SilentlyContinue).Count

        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = $script:f276Host
        $start.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -ValidationReport -ValidationRoot "{1}" -ValidationJsonPath "{2}"' -f $script:f276Script, $root, $json
        $start.UseShellExecute = $false
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [System.Diagnostics.Process]::Start($start)
        $process.StandardInput.Close()   # nobody can answer a question
        $outputTask = $process.StandardOutput.ReadToEndAsync()
        $errorTask = $process.StandardError.ReadToEndAsync()
        $finished = $process.WaitForExit(120000)
        if (-not $finished) { try { $process.Kill() } catch { Write-Verbose ('could not stop the report process: ' + $_.Exception.Message) } }
        $finished | Should -BeTrue -Because 'the report must end by itself (it may never wait for an answer)'
        $text = $outputTask.Result + $errorTask.Result
        $exitCode = $process.ExitCode
        $process.Dispose()

        $report = Get-Content -LiteralPath $json -Raw | ConvertFrom-Json
        $exitCode | Should -Be 3 -Because $text
        $report.ExitCode | Should -Be $exitCode
        $report.Result | Should -Be 'ActionRequired'
        $report.Games.LeftOut.Ignored | Should -Be 1
        $report.Games.LeftOut.NoGameFile | Should -Be 1
        $report.Library.NoGameFile | Should -Be 1
        $text | Should -Match 'Games left out of setup steps'
        (Get-F276Snapshot -Path $root) | Should -Be $before
        @(Get-ChildItem -LiteralPath $root -Recurse -Filter '*.log' -File).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath (Split-Path $script:f276Script) -Filter '*.log' -Recurse -File -ErrorAction SilentlyContinue).Count | Should -Be $scriptFolderLogsBefore
    }
}
