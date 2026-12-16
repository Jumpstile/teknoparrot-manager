#Requires -Module Pester

# scripts\Test-TpmGameDataIsNewer.ps1 is run by the "Game data publish" workflow, whose PowerShell step ends with the last exit code.
# When the file is not published yet the script says "nothing to compare" and must leave exit code 0, or the first publish fails.
# What this CANNOT prove: the real GitHub remote (these tests use local bare repositories only).

BeforeAll {
    $script:GdRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:GdTool = Join-Path $script:GdRoot 'scripts\Test-TpmGameDataIsNewer.ps1'
    # git writes normal progress text to stderr (for example "Switched to a new branch"). Windows PowerShell 5.1 turns that text into a thrown error when the run uses
    # ErrorActionPreference 'Stop' (the CI step does) and the call merges stderr with 2>&1, so the helper switches to Continue (inside itself only) and trusts the exit code alone.
    $script:GdGit = { param([string]$Dir, [string[]]$GitArgs) $ErrorActionPreference = 'Continue'; & git -C $Dir -c user.name=t -c user.email=t@example.invalid @GitArgs 2>&1 | Out-Null; if ($LASTEXITCODE -ne 0) { throw "git failed: $GitArgs" } }

    # Makes a bare remote whose game-data-live branch holds the given files (name -> text), and a work repo that points at it.
    $script:GdNewRepos = {
        param([string]$Name, [hashtable]$Published)
        $base = Join-Path $TestDrive $Name
        $remote = Join-Path $base 'remote.git'
        $work = Join-Path $base 'work'
        $seed = Join-Path $base 'seed'
        New-Item -ItemType Directory -Path $base, $work, $seed | Out-Null
        & $script:GdGit $base @('init', '--bare', $remote)
        & $script:GdGit $seed @('init')
        & $script:GdGit $seed @('checkout', '-b', 'game-data-live')
        foreach ($key in $Published.Keys) { [System.IO.File]::WriteAllText((Join-Path $seed $key), [string]$Published[$key]) }
        & $script:GdGit $seed @('add', '-A')
        & $script:GdGit $seed @('commit', '-m', 'published')
        & $script:GdGit $seed @('push', $remote, 'game-data-live')
        & $script:GdGit $work @('init')
        & $script:GdGit $work @('remote', 'add', 'origin', $remote)
        $dataDir = Join-Path $work 'game-data'
        New-Item -ItemType Directory -Path $dataDir | Out-Null
        return $work
    }

    # Runs the script inside the work repo in a child process (the same way the workflow does) and returns its exit code and output.
    $script:GdRun = {
        param([string]$Work, [int]$Version)
        $dataFile = Join-Path $Work 'game-data\TpmGameRules.json'
        [System.IO.File]::WriteAllText($dataFile, ('{"Version": ' + $Version + '}'))
        $exe = (Get-Process -Id $PID).Path
        Push-Location $Work
        try {
            # Same reason as in GdGit: the refusal message arrives on the child's stderr and must end up in Output, not be thrown by Windows PowerShell 5.1.
            $ErrorActionPreference = 'Continue'
            $out = & $exe -NoProfile -ExecutionPolicy Bypass -Command "& '$($script:GdTool)' -DataPath 'game-data\TpmGameRules.json'; exit `$LASTEXITCODE" 2>&1 | Out-String
            $code = $LASTEXITCODE
        } finally { Pop-Location }
        return [pscustomobject]@{ Code = $code; Output = $out }
    }
}

Describe 'Test-TpmGameDataIsNewer.ps1 exit code' {
    It 'exits 0 and says so when the file is not on game-data-live yet' {
        # Mutation: remove "$global:LASTEXITCODE = 0" from the "is not on ... yet" branch (git rev-parse leaves exit code 1).
        $work = & $script:GdNewRepos 'notyet' @{ 'other.json' = '{"Version": 1}' }
        $r = & $script:GdRun $work 5
        $r.Output | Should -Match 'is not on game-data-live yet'
        $r.Code | Should -Be 0
    }

    It 'exits 0 when a lower published version is replaced' {
        $work = & $script:GdNewRepos 'lower' @{ 'TpmGameRules.json' = '{"Version": 4}' }
        $r = & $script:GdRun $work 5
        $r.Output | Should -Match 'replaces the published version 4'
        $r.Code | Should -Be 0
    }

    It 'fails when a higher version is already published' {
        # Mutation: let an older file through.
        $work = & $script:GdNewRepos 'higher' @{ 'TpmGameRules.json' = '{"Version": 6}' }
        $r = & $script:GdRun $work 5
        $r.Output | Should -Match 'version 6 is already published'
        $r.Code | Should -Not -Be 0
    }
}
