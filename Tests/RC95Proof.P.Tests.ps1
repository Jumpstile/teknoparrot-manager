#Requires -Module Pester

# Lane rc95prp (issues 403 and 407). Behavior tests only: the production functions are loaded from the script with the parser,
# as the Fix408 and Fix461 tests do. Nothing touches TeknoParrot, LaunchBox or the network.
# What this CANNOT prove: issue 416 (the one-by-one question only for more than one eligible game). That logic runs inside one
# large ReShade function and has no unit-level test here; it needs a run on a real test machine.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95P bootstrap could not parse the production script.' }

    $errorFunctions = @('Test-TpmErrorWasShown', 'Write-TpmUnhandledErrorsToLog', 'Redact-TpmSupportText')
    $found = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $errorFunctions -contains $args[0].Name }, $true))
    if ($found.Count -ne $errorFunctions.Count) { throw 'RC95P could not find the error log functions.' }
    $errorFile = Join-Path $TestDrive 'rc95p-error-functions.ps1'
    ($found | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $errorFile -Encoding utf8
    . $errorFile
    function Write-Log { param([string]$msg) }
    $script:rc95pLog = New-Object System.Collections.Generic.List[string]
    $script:rc95pMissing = @('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) }) | Select-Object -First 1
    if (-not $script:rc95pMissing) { throw 'RC95P needs one unused drive letter.' }

    # The ReShade summary function, loaded the same way as the Fix461 tests.
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    $summaryFile = Join-Path $TestDrive 'rc95p-summary-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $summaryFile -Encoding utf8
    . $summaryFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
}

Describe 'An error shown on screen with -ErrorAction Continue reaches the log (RC95P 403)' {
    BeforeEach {
        $script:rc95pLog.Clear()
        $global:Error.Clear()
        $script:TpmErrorLogMark = $null
        Mock Write-Log { [void]$script:rc95pLog.Add([string]$msg) }
    }

    It 'a non-handled error on a line that says -ErrorAction Continue is written to the log' {
        & {
            # Errors are kept but not printed, so the test output stays clean.
            $ErrorActionPreference = 'SilentlyContinue'
            Join-Path ($script:rc95pMissing + ':\Games\x') 'shown.exe' -ErrorAction Continue | Out-Null
        }

        Write-TpmUnhandledErrorsToLog -Where 'back at the main menu'

        $script:rc95pLog.Count | Should -Be 1
        $script:rc95pLog[0] | Should -Match 'Error shown on screen \(back at the main menu\)'
        $script:rc95pLog[0] | Should -Match 'command: Join-Path'
    }
}

Describe 'Linux-style games are described truthfully in the ReShade summary (RC95P 407)' {
    It 'says ReShade cannot be set up for them, and does not say they do not use ReShade or that support will come later' {
        $result = [pscustomobject]@{
            SelectedItems = @(1..50 | ForEach-Object { 'Game{0:D3}' -f $_ }); ChangedItems = @(); CompletedItems = @(); SkippedItems = @(1..50 | ForEach-Object { 'Game{0:D3}' -f $_ }); FailedItems = @()
            Deployed = 0; Errors = 0; ErrorCount = 0; Protected = 0; Unsafe = 0; UnresolvedTarget = 0; MissingPath = 0; MissingDevice = 0; Unsupported = 0; LinuxStyle = 50; UnknownArch = 0; KeptPrevious = 0
            SourceFolderItems = @(); UnverifiedItems = @(); NativeCrtNeedsRestoreItems = @(); NativeShaderWarnings = @(); ProtectedDetails = @(); UnsafeDetails = @(); DetailNotes = @()
        }

        $text = (@(Format-TpmReShadeBulkSummaryRows -Result $result)) -join "`n"

        $text | Should -Match ([regex]::Escape('- 50 games: they are Linux-style game files, which ReShade cannot be set up for.'))
        $text | Should -Not -Match 'does not use ReShade'
        $text | Should -Not -Match 'not set up for these games yet'
    }
}

Describe 'ReShade asks only about games that can be changed, for any count (RC95P 416)' {
    It 'a single game that cannot be changed is not asked about' {
        $split = Get-TpmReShadeAskSplit -SelectedGames @([pscustomobject]@{ BaseName = 'GameA' }) -PreflightRecords @([pscustomobject]@{ Id = 'GameA'; Status = 'Missing' }) -Action 'Apply'
        @($split.AskGames).Count | Should -Be 0
        @($split.NotAskedGames).Count | Should -Be 1
    }

    It 'a single game that can be changed is kept for the ask' {
        $split = Get-TpmReShadeAskSplit -SelectedGames @([pscustomobject]@{ BaseName = 'GameA' }) -PreflightRecords @([pscustomobject]@{ Id = 'GameA'; Status = 'Ready' }) -Action 'Apply'
        @($split.AskGames).Count | Should -Be 1
        @($split.NotAskedGames).Count | Should -Be 0
    }

    It 'of several games, only the ones that can be changed are asked about' {
        $games = @([pscustomobject]@{ BaseName = 'GameA' }, [pscustomobject]@{ BaseName = 'GameB' }, [pscustomobject]@{ BaseName = 'GameC' })
        $records = @([pscustomobject]@{ Id = 'GameA'; Status = 'Ready' }, [pscustomobject]@{ Id = 'GameB'; Status = 'Missing' }, [pscustomobject]@{ Id = 'GameC'; Status = 'Ready' })
        $split = Get-TpmReShadeAskSplit -SelectedGames $games -PreflightRecords $records -Action 'Apply'
        (@($split.AskGames) | ForEach-Object { $_.BaseName }) -join ',' | Should -Be 'GameA,GameC'
        (@($split.NotAskedGames) | ForEach-Object { $_.BaseName }) -join ',' | Should -Be 'GameB'
    }

    It 'a Protected game is asked about only for Adopt' {
        $games = @([pscustomobject]@{ BaseName = 'GameA' })
        $records = @([pscustomobject]@{ Id = 'GameA'; Status = 'Protected' })
        @((Get-TpmReShadeAskSplit -SelectedGames $games -PreflightRecords $records -Action 'Apply').AskGames).Count | Should -Be 0
        @((Get-TpmReShadeAskSplit -SelectedGames $games -PreflightRecords $records -Action 'Adopt').AskGames).Count | Should -Be 1
    }
}
