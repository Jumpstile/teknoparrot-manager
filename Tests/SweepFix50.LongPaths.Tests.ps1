#Requires -Module Pester
# Sweep fixes 50 and 53: game folders with a path longer than 259 characters (long-path follow-ups).
# BepInEx setup: a game whose folder path is too long is refused in plain words before the safety copy or any game file is written,
# like the ReShade, dgVoodoo2, force feedback and AutoSync steps already do. What counts (fix 53): each package file in the game folder; the safety copy's inventory.json; and, under BepInEx_Backup_<32 hex>\payload\ (56 characters deeper), the five names the safety copy looks for plus every file and folder of the BepInEx folder that is there now. A game with no BepInEx files copies nothing, so it is not refused for copies it never makes.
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
        [System.IO.File]::WriteAllText((Join-Path $profiles 'DEEPGAME.xml'), ('<GameProfile><GameNameInternal>Deep Game</GameNameInternal><GamePath>{0}</GamePath></GameProfile>' -f [System.Security.SecurityElement]::Escape($exe)), (New-Object System.Text.UTF8Encoding $false))
        return [pscustomobject]@{ Root = $root; Games = $games; Profiles = $profiles; Cache = (Join-Path $root 'BepCache'); Dir = $dir; Exe = $exe }
    }
    # One file that is already in the game's BepInEx folder, built with the \\?\ prefix. Its path inside the game folder is $RelativeLength characters long. Returns that path.
    function Add-Sf50Plugin {
        param([Parameter(Mandatory)]$Game, [Parameter(Mandatory)][int]$RelativeLength)
        $head = 'BepInEx\plugins\'
        $tail = '\plugin.dll'
        $relative = $head + ('p' * ($RelativeLength - $head.Length - $tail.Length)) + $tail
        $path = Join-Path $Game.Dir $relative
        [void][System.IO.Directory]::CreateDirectory('\\?\' + [System.IO.Path]::GetDirectoryName($path))
        [System.IO.File]::WriteAllBytes('\\?\' + $path, [byte[]](1, 2, 3))
        return $relative
    }
}

AfterAll {
    # The deep folders are removed with the \\?\ prefix, so the cleanup never depends on the Windows long-path setting.
    foreach ($root in $script:sf50Roots) { try { [System.IO.Directory]::Delete('\\?\' + $root, $true) } catch { $null = $_ } }
}

Describe 'BepInEx setup: a game folder with a path over 259 characters' {
    BeforeEach {
        $script:sf50Rows = New-Object System.Collections.Generic.List[string]
        $script:sf50Package = @('BepInEx\core.dll')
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
        Mock Get-BepInExStagedFiles { $script:sf50Package }
        Mock Remove-BepInExStagingDirectory { $true }
        Mock New-BepInExUpdateBackup { throw 'the safety copy must not be made in a game folder whose path is too long' }
        Mock Invoke-TpmTransactionalTreePromote { throw 'no game file may be promoted into a game folder whose path is too long' }
    }

    It 'is left unchanged in plain words, with no safety copy and no game file written when <Case>' -ForEach @(
        @{ Case = 'the game file path is over 259 characters'; DirLength = 280; ExeOver = $true; NameOnly = $false; PluginLength = 0 }
        @{ Case = 'only the safety copy would be over 259 characters'; DirLength = 220; ExeOver = $false; NameOnly = $false; PluginLength = 0 }
        @{ Case = 'only a name the safety copy looks for would be over 259 characters'; DirLength = 190; ExeOver = $false; NameOnly = $true; PluginLength = 0 }
        @{ Case = 'only the safety copy of a plugin that is already there would be over 259 characters'; DirLength = 150; ExeOver = $false; NameOnly = $false; PluginLength = 87 }
    ) {
        # Mutation: remove the length check before the safety copy -> the safety copy and the promotion are tried in a folder that Windows PowerShell 5.1 with long paths off cannot undo, and the screen only says the installation was not completed. Check only the game files and not the safety copy (56 characters deeper) -> the second case is not refused. Leave out the five names the safety copy looks for -> the third case is not refused: the safety copy is made and then stops on a path it cannot build. Check only the package files and not the files already in the game -> the fourth case is not refused: the safety copy is made and fails on the plugin, leaving a half-made BepInEx_Backup_ folder.
        $game = New-Sf50DeepGame -DirLength $DirLength
        if ($null -eq $game) { Set-ItResult -Skipped -Because 'the temp folder of this PC is too long to build the test folder'; return }
        if ($ExeOver) { $game.Exe.Length | Should -BeGreaterThan 259 } else { $game.Exe.Length | Should -BeLessThan 260 }
        if ($NameOnly) {
            # inventory.json (63 deeper than the folder) and the package file fit. doorstop_config.ini, one of the five names the safety copy looks for, is 76 deeper and does not.
            ($game.Dir.Length + 63) | Should -BeLessThan 260
            ($game.Dir.Length + 76) | Should -BeGreaterThan 259
        }
        if ($PluginLength -gt 0) {
            # Only the plugin is too deep: the package file's safety copy (57 deeper, 16 characters), the five names (76 deeper) and the plugin in the game folder itself all fit.
            $plugin = Add-Sf50Plugin -Game $game -RelativeLength $PluginLength
            ($game.Dir.Length + 57 + 16) | Should -BeLessThan 260
            ($game.Dir.Length + 76) | Should -BeLessThan 260
            ($game.Dir.Length + 1 + $plugin.Length) | Should -BeLessThan 260
            ($game.Dir.Length + 57 + $plugin.Length) | Should -BeGreaterThan 259
        }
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
        $record[0].NextAction | Should -Match 'Move the game to a shorter folder'
        # The words are true in every case: none of them puts a number on the game folder (in the fourth case the folder is only 150 characters long).
        $screen = Get-Sf50Text -Rows @($script:sf50Rows | Where-Object { ([string]$_) -like '*Unchanged Deep Game*' })
        $screen | Should -BeExactly 'Unchanged Deep Game -- the game folder path is too long to set up BepInEx safely; nothing was changed'
        $view = Get-TpmBepInExFailureView -Result $result
        $needs = 'This game is in a folder path that is too long to set up BepInEx safely, so TeknoParrot Manager left it alone (1 game).'
        @($view.Needs) | Should -Contain $needs
        $view.Next | Should -Match 'Move the game to a shorter folder'
        $view.Next | Should -Not -Match 'try again'
        $block = @(Get-TpmBepInExDetailBlocks -Result $result | Where-Object { $_.Heading -eq 'Deep Game' })
        $block.Count | Should -Be 1
        $details = Get-Sf50Text -Rows $block[0].Lines
        $details | Should -Match 'Reason: PATH_TOO_LONG What it means: This game is in a folder path that is too long to set up BepInEx safely, so TeknoParrot Manager left it alone\.'
        $record[0].Exception | Should -BeExactly 'The game folder path is too long for TeknoParrot Manager to set up BepInEx safely. Move the game to a shorter folder, then run BepInEx setup again. Nothing was changed.'
        $details | Should -Match ([regex]::Escape('Exception: ' + $record[0].Exception))
        foreach ($sentence in @($screen, $needs, $details)) { $sentence | Should -Not -Match '259' }
    }

    It 'sets up BepInEx for the first time in a long folder when everything the safety copy writes or looks for fits' {
        # Mutation: put every package file 56 characters deeper again, even in a game that has no BepInEx files yet -> this game is refused for a copy that a first-time install never makes (the safety copy writes only inventory.json), so BepInEx can never be set up in it.
        $script:sf50Package = @('BepInEx\core\MonoMod.RuntimeDetour.dll', 'BepInEx\core\BepInEx.dll', 'winhttp.dll', 'doorstop_config.ini', '.doorstop_version')
        $game = New-Sf50DeepGame -DirLength 175
        if ($null -eq $game) { Set-ItResult -Skipped -Because 'the temp folder of this PC is too long to build the test folder'; return }
        # The check before fix 53 put the longest package file 56 deeper (175 + 57 + 38 = 270) and refused this folder. Nothing is copied from a game without BepInEx, so the longest path is the name doorstop_config.ini that the safety copy looks for (175 + 76 = 251); inventory.json is 175 + 63.
        ($game.Dir.Length + 57 + $script:sf50Package[0].Length) | Should -BeGreaterThan 259
        ($game.Dir.Length + 76) | Should -BeLessThan 260
        Mock Get-BepInExInstallationHealth { [pscustomobject]@{ Installed = $false; Complete = $false; Version = $null; Architecture = $null; Reason = 'Not installed' } }
        Mock Read-TpmMultiGameChoice { @(0) }
        $script:sf50Backup = Join-Path $game.Dir 'BepInEx_Backup_test'
        Mock New-BepInExUpdateBackup { $script:sf50Backup }
        Mock Invoke-TpmTransactionalTreePromote { $true }

        $result = Invoke-BepInExUpdateCheck -UserProfilesDir $game.Profiles -CacheDir $game.Cache -ApprovedGamesRoot $game.Games

        Should -Invoke New-BepInExUpdateBackup -Times 1 -Exactly
        Should -Invoke Invoke-TpmTransactionalTreePromote -Times 1 -Exactly
        $result.Outcome | Should -BeExactly 'SUCCEEDED'
        $result.Updated | Should -Be 1
        @($result.FailureRecords).Count | Should -Be 0
    }

    It 'keeps the old words for the other installers that use the same length check' {
        # Mutation: put the BepInEx words into the shared default -> ReShade, dgVoodoo2 and the TPM update would talk about BepInEx.
        $thrown = $null
        try { Assert-TpmWritePathsShortEnough -Paths @('C:\' + ('a' * 300)) } catch { $thrown = $_.Exception }
        $thrown.Message | Should -BeExactly 'The game folder path is too long (over 259 characters), so TeknoParrot Manager cannot install files there safely. Move the game to a shorter folder, then try again. Nothing was changed.'
        $thrown.Data['TpmNoChange'] | Should -BeExactly 'PATH_TOO_LONG'
    }
}
