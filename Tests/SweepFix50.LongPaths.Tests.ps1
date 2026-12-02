#Requires -Module Pester
# Sweep fix 50: game folders with a path longer than 259 characters (long-path follow-ups).
# BepInEx setup: a game whose folder path is over 259 characters is refused in plain words before the safety copy or any game file is written,
# like the ReShade, dgVoodoo2, force feedback and AutoSync steps already do.
# These tests drive the real product functions with a real deep folder in $TestDrive, built with the \\?\ prefix so it can be made on any PC
# whatever the Windows long-path setting is. Nothing touches TeknoParrot, LaunchBox, the registry, services or the network.
# What this CANNOT prove: what Windows PowerShell 5.1 does with a path over 259 characters when Windows long paths are off (this test does not
# depend on that setting: the refusal is a length check on the path text), or a real BepInEx download (the release lookup, download and
# staging are replaced by fixtures).

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $script:sf50Ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SWEEPFIX50 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'sf50-functions.ps1'
    ($script:sf50Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'sf50.log'
    $script:logWarnShown = $false
    $script:sf50Roots = New-Object System.Collections.Generic.List[string]

    # Everything printed, as one string with white space collapsed (a sentence that wrapped over several rows reads as one sentence).
    function Get-Sf50Text {
        param($Rows)
        return ((@($Rows | ForEach-Object { ([string]$_).Trim() }) -join ' ') -replace '\s+', ' ')
    }
    # Every file and folder under a folder, read with the \\?\ prefix so a path over 259 characters can be listed on any PC.
    function Get-Sf50Entries {
        param([string]$Dir)
        return ((@([System.IO.Directory]::EnumerateFileSystemEntries('\\?\' + $Dir, '*', [System.IO.SearchOption]::AllDirectories)) | Sort-Object) -join "`n")
    }
    # One registered game whose folder is exactly $DirLength characters long (the game file is 9 more: \game.exe). Returns nothing when the temp folder is already too long for that.
    function New-Sf50DeepGame {
        param([Parameter(Mandatory)][int]$DirLength)
        $root = Join-Path $TestDrive ('deep-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void]$script:sf50Roots.Add($root)
        $games = Join-Path $root 'Games'
        $dir = Join-Path $games 'DEEPGAME'
        while (($DirLength - $dir.Length - 1) -gt 200) { $dir = Join-Path $dir ('a' * 200) }
        if (($DirLength - $dir.Length - 1) -lt 1) { return $null }
        $dir = Join-Path $dir ('b' * ($DirLength - $dir.Length - 1))
        [void][System.IO.Directory]::CreateDirectory('\\?\' + $dir)
        $exe = Join-Path $dir 'game.exe'
        [System.IO.File]::WriteAllBytes('\\?\' + $exe, [byte[]](77, 90, 1, 2, 3))
        $profiles = Join-Path $root 'UserProfiles'
        [void][System.IO.Directory]::CreateDirectory($profiles)
        [System.IO.File]::WriteAllText((Join-Path $profiles 'DEEPGAME.xml'), ('<GameProfile><GameName>Deep Game</GameName><GamePath>{0}</GamePath></GameProfile>' -f [System.Security.SecurityElement]::Escape($exe)), (New-Object System.Text.UTF8Encoding $false))
        return [pscustomobject]@{ Root = $root; Games = $games; Profiles = $profiles; Cache = (Join-Path $root 'BepCache'); Dir = $dir; Exe = $exe }
    }
}

AfterAll {
    # The deep folders are removed with the \\?\ prefix, so the cleanup never depends on the Windows long-path setting.
    foreach ($root in $script:sf50Roots) { try { [System.IO.Directory]::Delete('\\?\' + $root, $true) } catch { $null = $_ } }
}

Describe 'BepInEx setup: a game folder with a path over 259 characters' {
    BeforeEach {
        $script:sf50Rows = New-Object System.Collections.Generic.List[string]
        $script:sf50StageRoot = Join-Path $TestDrive ('stage-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($script:sf50StageRoot)
        Mock Write-Host { [void]$script:sf50Rows.Add([string]($Object -join ' ')) }
        Mock Write-Log {}
        Mock Get-ConsoleContentWidth { return 120 }
        Mock Write-TpmCompactExtractionProgress {}
        Mock Test-BepInExGameRootSafe { $true }
        Mock Test-BepInExNoReparsePath { $true }
        Mock Test-BepInExExistingTreeSafe { $true }
        Mock Test-BepInExPackagePathSafe { $true }
        Mock Get-BepInExPeArchitectureEvidence { [pscustomobject]@{ State = 'SUPPORTED'; Architecture = 'x64'; Reason = 'supported fixture' } }
        Mock Get-BepInExLatestRelease { [pscustomobject]@{ Version = '5.4.23'; DownloadUrl = 'https://example.invalid/BepInEx_win_x64_5.4.23.zip'; FileName = 'BepInEx_win_x64_5.4.23.zip'; SizeBytes = 1; ExpectedSha256 = $null } }
        Mock Get-BepInExInstalledVersion { '5.4.22' }
        Mock Get-BepInExInstallationHealth { [pscustomobject]@{ Installed = $true; Complete = $true; Version = '5.4.22'; Architecture = 'x64'; Reason = 'Complete' } }
        Mock Read-HostSafe { 'Y' }
        Mock Invoke-TpmDownload { Set-Content -LiteralPath $DestinationPath -Value 'verified package' -NoNewline; $true }
        Mock New-TpmStagingDirectory { $dir = Join-Path $script:sf50StageRoot ([guid]::NewGuid().ToString('N')); [void][System.IO.Directory]::CreateDirectory($dir); return $dir }
        Mock Expand-ZipFileSafe {}
        Mock Get-BepInExStagedFiles { @('BepInEx\core.dll') }
        Mock Remove-BepInExStagingDirectory { $true }
        Mock New-BepInExUpdateBackup { throw 'the safety copy must not be made in a game folder whose path is too long' }
        Mock Invoke-TpmTransactionalTreePromote { throw 'no game file may be promoted into a game folder whose path is too long' }
    }

    It 'is left unchanged in plain words, with no safety copy and no game file written when <Case>' -ForEach @(
        @{ Case = 'the game file path is over 259 characters'; DirLength = 280; ExeOver = $true }
        @{ Case = 'only the safety copy would be over 259 characters'; DirLength = 220; ExeOver = $false }
    ) {
        # Mutation: remove the length check before the safety copy -> the safety copy and the promotion are tried in a folder that Windows PowerShell 5.1 with long paths off cannot undo, and the screen only says the installation was not completed. Check only the game files and not the safety copy (56 characters deeper) -> the second case is not refused.
        $game = New-Sf50DeepGame -DirLength $DirLength
        if ($null -eq $game) { Set-ItResult -Skipped -Because 'the temp folder of this PC is too long to build the test folder'; return }
        if ($ExeOver) { $game.Exe.Length | Should -BeGreaterThan 259 } else { $game.Exe.Length | Should -BeLessThan 260 }
        $gate = Test-TpmGameMutationPath -GamePath $game.Exe -RequireLeaf
        if (-not $gate.Valid) { Set-ItResult -Skipped -Because 'this PC cannot check a game file path over 259 characters (Windows long paths are off), so BepInEx setup never reaches the length check'; return }
        $before = Get-Sf50Entries -Dir $game.Dir

        $result = Invoke-BepInExUpdateCheck -UserProfilesDir $game.Profiles -CacheDir $game.Cache -ApprovedGamesRoot $game.Games

        Get-Sf50Entries -Dir $game.Dir | Should -BeExactly $before
        Should -Invoke New-BepInExUpdateBackup -Times 0 -Exactly
        Should -Invoke Invoke-TpmTransactionalTreePromote -Times 0 -Exactly
        $result.Updated | Should -Be 0
        $result.Outcome | Should -BeExactly 'ACTION_REQUIRED'
        $record = @($result.FailureRecords | Where-Object Game -eq 'DEEPGAME')
        $record.Count | Should -Be 1
        $record[0].ReasonKey | Should -BeExactly 'PATH_TOO_LONG'
        $record[0].Exception | Should -Match 'Nothing was changed\.$'
        $record[0].NextAction | Should -Match 'Move the game to a shorter folder'
        (Get-Sf50Text -Rows $script:sf50Rows) | Should -Match 'Unchanged Deep Game -- the game folder path is longer than 259 characters; nothing was changed'
        $view = Get-TpmBepInExFailureView -Result $result
        @($view.Needs) | Should -Contain 'This game is in a folder path longer than 259 characters, so TeknoParrot Manager left it alone (1 game).'
        $view.Next | Should -Match 'Move the game to a shorter folder'
        $view.Next | Should -Not -Match 'try again'
    }
}
