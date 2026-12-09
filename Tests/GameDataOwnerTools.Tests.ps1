#Requires -Module Pester

# Owner tools for the game data files: scripts\New-TpmGameDataFile.ps1 (builds the file), scripts\Sign-TpmGameData.ps1 (signs and checks it) and
# scripts\Test-TpmGameDataIsNewer.ps1 (the publish workflow's version check).
# Everything here is synthetic and lives under $TestDrive: made-up decisions and rules, TEST KEY PAIRS generated at test time and thrown away
# (never the owner's key), and a local folder that plays the part of the remote. Nothing is signed for real or published.
# What this CANNOT prove: how GitHub runs the publish workflow.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
}

Describe 'New-TpmGameDataFile compares with the previous file as it was before this run' {
    BeforeEach {
        $script:decisions = Join-Path $TestDrive 'decisions.json'
        $script:outputFolder = Join-Path $TestDrive ('out-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($script:outputFolder)
        $script:output = Join-Path $script:outputFolder 'TpmGameRules.json'
        # Version 2 holds Alpha (reason will change) and Gone (will be removed). The new decisions hold Alpha with another reason and a new game, Beta.
        $old = '{"Format":"TpmGameRulesV1","Version":2,"Games":[{"Profile":"Alpha","Disposition":"guided","Reason":"Old reason."},{"Profile":"Gone","Disposition":"guided","Reason":"Gone later."}],"GpuWarnings":[]}' + "`n"
        [System.IO.File]::WriteAllBytes($script:output, [System.Text.Encoding]::ASCII.GetBytes($old))
        [System.IO.File]::WriteAllText($script:decisions, '{"Profiles":[{"Profile":"Alpha","Disposition":"guided","Reason":"New reason."},{"Profile":"Beta","Disposition":"guided","Reason":"Brand new."}],"Graphics":[]}')
    }

    It 'says what was added, changed and removed when the previous file is the file that gets overwritten' {
        # Who loses: the owner who builds the next version over game-data\TpmGameRules.json and is told "0 added, 0 changed, 0 removed", so a wrong or empty change goes out unseen.
        # Mutation: read -PreviousPath after the output is written -> the comparison is with the new file: zero changes and a warning that the version is not higher.
        $screen = @(& (Join-Path $script:repoRoot 'scripts\New-TpmGameDataFile.ps1') -Version 3 -DecisionsPath $script:decisions -OutputPath $script:output -PreviousPath $script:output *>&1 | ForEach-Object { [string]$_ })

        $screen | Should -Contain 'Compared with version 2: 1 added, 1 changed, 1 removed.'
        @($screen | Where-Object { $_ -like '*The previous file is version*' }) | Should -BeNullOrEmpty
        ([System.IO.File]::ReadAllText($script:output) | ConvertFrom-Json).Version | Should -Be 3
    }

    It 'still compares with a previous file that is a different file, and leaves that file alone' {
        $previousCopy = Join-Path $script:outputFolder 'previous.json'
        Copy-Item -LiteralPath $script:output -Destination $previousCopy
        $before = [System.IO.File]::ReadAllBytes($previousCopy)
        $newOutput = Join-Path $script:outputFolder 'next.json'

        $screen = @(& (Join-Path $script:repoRoot 'scripts\New-TpmGameDataFile.ps1') -Version 3 -DecisionsPath $script:decisions -OutputPath $newOutput -PreviousPath $previousCopy *>&1 | ForEach-Object { [string]$_ })

        $screen | Should -Contain 'Compared with version 2: 1 added, 1 changed, 1 removed.'
        [System.IO.File]::ReadAllBytes($previousCopy) | Should -Be $before
    }
}
