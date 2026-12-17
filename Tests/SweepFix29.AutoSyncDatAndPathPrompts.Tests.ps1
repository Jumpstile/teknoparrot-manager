#Requires -Module Pester

# Sweep fix 29, items A to E. The production script is parsed: every function definition is loaded, and the script-body
# statements under test are cut out of the syntax tree and run against short real folders under $TestDrive.
# The product itself is never started. Each It names the product change that makes it fail.
#   A  a ZIP folder whose ZIPs are only in subfolders: AutoSync asks which folder to use, and the tips say when it asks
#   B  the AutoSync screen no longer promises that a changed ZIP replaces an existing game folder
#   C  a path pasted with quotes ("Copy as path") is accepted at the path questions
#   D  the first-run DAT screen promises the later supplementary DAT recommendation only where it can come
#   E  the Register only missing-folder question: how to leave, what Enter does, no made-up recommendation, who typed the folder

BeforeAll {
    $script:S29Path = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $script:S29Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:S29Path, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The sweep fix 29 tests could not parse the production script.' }
    $functionText = @($script:S29Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:S29FunctionFile = Join-Path $TestDrive 'sweepfix29-functions.ps1'
    [System.IO.File]::WriteAllText($script:S29FunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:S29FunctionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    $script:S29IfType = [System.Management.Automation.Language.IfStatementAst]
    $script:S29WhileType = [System.Management.Automation.Language.WhileStatementAst]
    $script:S29AssignType = [System.Management.Automation.Language.AssignmentStatementAst]
    # The script-body if and while statements, found once: a search of the whole syntax tree is slow.
    $script:S29Blocks = @($script:S29Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.IfStatementAst] -or $args[0] -is [System.Management.Automation.Language.WhileStatementAst] }, $true))

    function Get-S29Block {
        param([Parameter(Mandatory)][scriptblock]$Match)
        $found = @($script:S29Blocks | Where-Object $Match)
        if ($found.Count -ne 1) { throw ('Expected exactly one matching statement in the production script, found {0}.' -f $found.Count) }
        return $found[0]
    }
    # What the screen said, as one line: words joined by single spaces (a long sentence may be wrapped over several lines).
    function Get-S29Screen {
        return (($script:S29Lines -join ' ') -replace '\s+', ' ')
    }
    function New-S29Folders {
        param([string]$Prefix)
        $root = Join-Path $TestDrive ($Prefix + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $zips = Join-Path $root 'Zips'
        $games = Join-Path $root 'Games'
        [void][System.IO.Directory]::CreateDirectory($zips)
        [void][System.IO.Directory]::CreateDirectory($games)
        return [pscustomobject]@{ Root = $root; Zips = $zips; Games = $games }
    }
}

Describe 'A: a ZIP folder whose ZIPs are only in subfolders' {
    BeforeEach {
        $script:S29Lines = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:S29Lines.Add([string]$Object) }
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        $script:S29Fx = New-S29Folders -Prefix 's29a-'
        $script:S29Sub = Join-Path $script:S29Fx.Zips 'Collection'
        [void][System.IO.Directory]::CreateDirectory($script:S29Sub)
        [System.IO.File]::WriteAllText((Join-Path $script:S29Sub 'GameOne.zip'), 'zip')
    }

    It 'the game list shows the folders that have ZIPs and says how to change the saved ZIP folder' {
        # Who gets hurt: a player who picked the folder above their ZIPs. The old tip said to close TeknoParrot Manager and answer N to
        # "Use these settings?", which asks every first-run question again.
        # Mutation: put the old tip back.
        $result = Select-GamesInteractive -zipSource $script:S29Fx.Zips -installFolder $script:S29Fx.Games -datIndex @{} -userProfilesDir ''
        @($result).Count | Should -Be 0
        $screen = Get-S29Screen
        $screen | Should -Match ([regex]::Escape($script:S29Sub) + ' \(1 ZIPs\)')
        $screen | Should -Match 'start AutoSync from the main menu\. TeknoParrot Manager will ask which folder to use'
        $screen | Should -Not -Match 'Use these settings'
    }

    It 'AutoSync, finding no ZIPs in the saved folder, says the same way to change it' {
        # Mutation: put the old tip back in Invoke-AutoSync -> a Health Check repair or a saved onlySync list ends on a tip that sends the player to first-run setup.
        $result = Invoke-AutoSync -zipSource $script:S29Fx.Zips -installFolder $script:S29Fx.Games -syncStatePath (Join-Path $script:S29Fx.Games 'sync.json') -DryRun $true -datIndex @{}
        $result.Synced | Should -Be 0
        $screen = Get-S29Screen
        $screen | Should -Match ([regex]::Escape($script:S29Sub) + ' \(1 ZIPs\)')
        $screen | Should -Match 'start AutoSync from the main menu\. TeknoParrot Manager will ask which folder to use'
    }

    It 'asks which folder inside the saved ZIP folder to use and returns the one picked' {
        # Who gets hurt: a player whose saved ZIP folder is the folder above their ZIPs. Nothing asked again while that folder exists.
        # Mutation: return the saved folder, or the wrong list entry, for a number.
        Mock Read-TpmChoice { '1' }
        Read-TpmZipSubfolderChoice -ZipSource $script:S29Fx.Zips | Should -Be $script:S29Sub
        $screen = Get-S29Screen
        $screen | Should -Match ([regex]::Escape('Your game ZIP folder has no game ZIPs in it: ' + $script:S29Fx.Zips))
        $screen | Should -Match ('1\) ' + [regex]::Escape($script:S29Sub) + ' \(1 ZIP\)')
        $screen | Should -Match ('Your game ZIP folder is now: ' + [regex]::Escape($script:S29Sub))
        Should -Invoke Read-TpmChoice -Times 1 -Exactly -ParameterFilter { ($Choices -join ',') -ceq '1,K' -and $Default -ceq 'K' }
    }

    It 'a number picks that entry of the list, not the first one' {
        # Mutation: always return the first folder.
        $second = Join-Path $script:S29Fx.Zips 'Zebra Games'
        [void][System.IO.Directory]::CreateDirectory($second)
        [System.IO.File]::WriteAllText((Join-Path $second 'GameTwo.zip'), 'zip')
        Mock Read-TpmChoice { $row = @($script:S29Lines | Where-Object { $_ -like '*Zebra Games*' })[0]; [string]($row.Trim() -split '\)')[0] }
        Read-TpmZipSubfolderChoice -ZipSource $script:S29Fx.Zips | Should -Be $second
    }

    It 'K keeps the saved folder and changes nothing' {
        # Mutation: return a folder for K, or leave out the sentence that says nothing was changed.
        Mock Read-TpmChoice { 'K' }
        Read-TpmZipSubfolderChoice -ZipSource $script:S29Fx.Zips | Should -BeNullOrEmpty
        Get-S29Screen | Should -Match 'The saved folder was kept\. Nothing was changed\.'
        Get-S29Screen | Should -Not -Match 'is now:'
    }

    It 'asks nothing when the folder holds <Name>' -ForEach @(
        @{ Name = 'a game ZIP'; File = 'Top Game.zip'; Asked = 0 }
        @{ Name = 'a game ZIP next to the collection information ZIP'; File = 'Top Game.zip'; Asked = 0; Info = '!TeknoParrot Collection 2026-01-01.zip' }
        @{ Name = 'only the collection information ZIP (it is not a game)'; File = '!TeknoParrot Collection 2026-01-01.zip'; Asked = 1 }
        @{ Name = 'only the Eggman DAT list ZIP (it is not a game)'; File = 'TeknoParrot Collection 12 RomVault.zip'; Asked = 1 }
    ) {
        # Who gets hurt: a player whose ZIP folder is right, asked on every AutoSync run; or a player whose only top-level ZIPs are the collection's own files.
        # Mutation: ask whatever the folder holds, or count the information ZIPs as games.
        Mock Read-TpmChoice { 'K' }
        [System.IO.File]::WriteAllText((Join-Path $script:S29Fx.Zips $File), 'zip')
        if ($Info) { [System.IO.File]::WriteAllText((Join-Path $script:S29Fx.Zips $Info), 'zip') }
        Read-TpmZipSubfolderChoice -ZipSource $script:S29Fx.Zips | Should -BeNullOrEmpty
        Should -Invoke Read-TpmChoice -Times $Asked -Exactly
    }

    It 'asks nothing and does not fail when the folder cannot be read' {
        # Who gets hurt: a player whose ZIP folder is on a drive that is not plugged in. Mutation: let the directory error out of the function.
        Mock Read-TpmChoice { 'K' }
        Read-TpmZipSubfolderChoice -ZipSource (Join-Path $script:S29Fx.Root 'drive-not-plugged-in') | Should -BeNullOrEmpty
        Should -Invoke Read-TpmChoice -Times 0 -Exactly
    }

    It 'asks nothing and says nothing when no folder inside has ZIPs' {
        # Mutation: show the question with an empty list.
        Remove-Item -LiteralPath (Join-Path $script:S29Sub 'GameOne.zip')
        Mock Read-TpmChoice { 'K' }
        Read-TpmZipSubfolderChoice -ZipSource $script:S29Fx.Zips | Should -BeNullOrEmpty
        Should -Invoke Read-TpmChoice -Times 0 -Exactly
        $script:S29Lines.Count | Should -Be 0
    }

    It 'the main flow asks only in an interactive run, not right after the folder was typed, and saves a pick: <Case>' -ForEach @(
        @{ Case = 'interactive, a folder is picked'; Unattended = $false; Captured = $false; Answer = '1'; Asked = 1; Changed = $true }
        @{ Case = 'interactive, K'; Unattended = $false; Captured = $false; Answer = 'K'; Asked = 1; Changed = $false }
        @{ Case = 'unattended'; Unattended = $true; Captured = $false; Answer = '1'; Asked = 0; Changed = $false }
        @{ Case = 'the folder was typed a moment ago'; Unattended = $false; Captured = $true; Answer = '1'; Asked = 0; Changed = $false }
    ) {
        # Who gets hurt: a scheduled run that waits for an answer nobody gives; a player asked about the folder they just typed; a pick that is not saved.
        # Mutation: leave out -not $Unattended or -not $zipPathsJustCaptured, or do not mark the pick as captured (Save-Config then skips it).
        $guard = Get-S29Block { $_ -is $script:S29IfType -and $_.Clauses[0].Item1.Extent.Text -like '*-not $zipPathsJustCaptured*' -and $_.Extent.Text.Contains('Read-TpmZipSubfolderChoice') }
        $script:S29Answer = $Answer
        Mock Read-TpmChoice { $script:S29Answer }
        $mode = 'AutoSync'
        $zipPathsJustCaptured = $Captured
        $zipSource = $script:S29Fx.Zips
        . ([scriptblock]::Create($guard.Extent.Text))
        Should -Invoke Read-TpmChoice -Times $Asked -Exactly
        if ($Changed) {
            $zipSource | Should -Be $script:S29Sub
            $zipPathsJustCaptured | Should -BeTrue
            Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $msg -like 'AutoSync: game ZIP folder changed from * to * (chosen from its subfolders).' }
        } else {
            $zipSource | Should -Be $script:S29Fx.Zips
            $zipPathsJustCaptured | Should -Be $Captured
        }
    }
}

Describe 'B: a game that already has a folder when its ZIP changed' {
    BeforeEach {
        $script:S29Lines = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:S29Lines.Add([string]$Object) }
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'the game list leaves it out, although AutoSync itself sees the ZIP as changed' {
        # Who gets hurt: a player who put a newer ZIP next to an extracted game and expected AutoSync to use it.
        # Mutation: offer a game with a folder when its ZIP changed -> the player's folder is replaced from a normal A / L / S run.
        $fx = New-S29Folders -Prefix 's29b-'
        $gameOne = Join-Path $fx.Games 'GameOne'
        [void][System.IO.Directory]::CreateDirectory($gameOne)
        [System.IO.File]::WriteAllText((Join-Path $gameOne 'game.exe'), 'my files')
        [System.IO.File]::WriteAllText((Join-Path $fx.Zips 'GameOne.zip'), 'a newer and bigger zip of game one')
        [System.IO.File]::WriteAllText((Join-Path $fx.Zips 'GameTwo.zip'), 'zip')
        $state = [ordered]@{ GameOne = [ordered]@{ NasSize = 1; NasLastModified = '2000-01-01T00:00:00.0000000Z'; LocalPath = $gameOne; State = 'Complete' } }
        $statePath = Join-Path $fx.Games 'sync.json'
        [System.IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))

        $unfiltered = Invoke-AutoSync -zipSource $fx.Zips -installFolder $fx.Games -syncStatePath $statePath -DryRun $true -datIndex @{} -onlySync @('GameOne')
        $unfiltered.WouldSync | Should -Be 1
        $names = Select-GamesInteractive -zipSource $fx.Zips -installFolder $fx.Games -datIndex @{} -userProfilesDir '' -SelectAll
        @($names).Count | Should -Be 1
        @($names)[0] | Should -BeExactly 'GameTwo'
    }

    It 'the screen shown before the list says so and names the way to replace the game' {
        # Who gets hurt: the same player, who was told "New and changed games are extracted".
        # Mutation: bring the old sentence back -> the screen promises what a normal run does not do.
        $header = Get-S29Block { $_ -is $script:S29IfType -and $_.Clauses[0].Item1.Extent.Text -ceq '$mode -eq "AutoSync"' -and $_.Extent.Text.Contains('AutoSync: Extracting Games') }
        $statements = @($header.Clauses[0].Item2.Statements)
        $last = -1
        for ($i = 0; $i -lt $statements.Count; $i++) {
            if ($statements[$i].Extent.Text -like '*Local games are never deleted automatically*') { $last = $i; break }
        }
        $last | Should -BeGreaterThan 0
        . ([scriptblock]::Create((@($statements[0..$last] | ForEach-Object { $_.Extent.Text }) -join "`r`n")))
        $screen = Get-S29Screen
        $screen | Should -Match 'A game that already has a folder is not shown in the game list, even if its ZIP changed'
        $screen | Should -Match 'open Restore backup in the main menu and choose 5 \(Rebuild one game from its ZIP\)'
        $screen | Should -Not -Match 'changed games are extracted'
    }
}

Describe 'C: a path pasted with quotes' {
    BeforeEach {
        $script:S29Lines = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:S29Lines.Add([string]$Object) }
        Mock Write-Log {}
        $script:S29Typed = ''
        Mock Read-HostSafe { $script:S29Typed }
    }

    It 'Read-PathWithBrowse gives the path back without the quotes File Explorer adds: <Case>' -ForEach @(
        @{ Case = 'a quoted file'; Typed = '"C:\Some Folder\game.exe"'; Expected = 'C:\Some Folder\game.exe' }
        @{ Case = 'spaces around quotes'; Typed = ' "C:\Some Folder" '; Expected = 'C:\Some Folder' }
        @{ Case = 'no quotes'; Typed = 'C:\Plain\path'; Expected = 'C:\Plain\path' }
        @{ Case = 'nothing typed'; Typed = ''; Expected = '' }
    ) {
        # Who gets hurt: a player who pastes "Copy as path" text. Three questions kept the quotes and then said the file was not found.
        # Mutation: return the typed text unchanged again.
        $script:S29Typed = $Typed
        Read-PathWithBrowse '  Path' -Mode File | Should -BeExactly $Expected
    }

    It 'the first-run DAT question saves a dat file pasted with quotes' {
        # Mutation: the old helper -> "WARNING: File not found -- dat skipped." and no DAT is set up.
        $dat = Join-Path $TestDrive 'pasted-collection.dat'
        [System.IO.File]::WriteAllText($dat, '<datafile />')
        $script:S29Typed = '"' + $dat + '"'
        Mock Read-TpmChoice { 'B' }
        Mock Write-TpmText {}
        Mock Test-TpmStartupBlankLineAlreadyWritten { $false }
        Mock Get-EggmanDatDataRoot { 'C:\Eggman' }
        Mock Get-EggmanDatRelease { $null }
        Mock Test-EggmanDatZip { $true }
        Mock Read-TpmYesNo { 'N' }
        $question = Get-S29Block { $_ -is $script:S29IfType -and $_.Clauses[0].Item1.Extent.Text -like '*-not $eggmanDatZip -and -not $datFilePath -and -not $Unattended*' -and $_.Extent.Text.Contains('Read-TpmChoice') }
        $Unattended = $false
        $isPostgresRecoveryResume = $false
        $eggmanDatZip = ''
        $datFilePath = ''
        $tpmPrintedAfterSavedSettings = $false
        . ([scriptblock]::Create($question.Extent.Text))
        $datFilePath | Should -BeExactly $dat
        @($script:S29Lines | Where-Object { $_ -like '*File not found*' }).Count | Should -Be 0
    }

    It 'Library Health Check [M] manual repair accepts an executable pasted with quotes' {
        # Who gets hurt: a player repairing a game path by hand. The quoted path was refused: "could not prepare a manual repair"
        # (Windows PowerShell 5.1) or "selected file is not one of ..." (PowerShell 7).
        # Mutation: the old helper -> the game is counted as an error instead of reaching the save question.
        $root = Join-Path $TestDrive ('s29c-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $profiles = Join-Path $root 'UserProfiles'
        $games = Join-Path $root 'Games'
        [void][System.IO.Directory]::CreateDirectory($profiles)
        [void][System.IO.Directory]::CreateDirectory((Join-Path $games 'AGAME'))
        $exe = Join-Path $games 'AGAME\game.exe'
        [System.IO.File]::WriteAllText($exe, 'exe')
        [System.IO.File]::WriteAllText((Join-Path $profiles 'AGAME.xml'), '<GameProfile><ExecutableName>game.exe</ExecutableName><GamePath>C:\gone\game.exe</GamePath></GameProfile>')
        Mock Get-TpmGameTitle { [string]$Code }
        Mock Read-TpmYesNo { 'N' }
        $script:S29Typed = '"' + $exe + '"'
        $result = Invoke-LibraryHealthManualPathRepairLegacy -UserProfilesDir $profiles -GamesInstallFolder $games -BrokenGames @('AGAME')
        @($result.Errors).Count | Should -Be 0
        @($result.Skipped) | Should -Contain 'AGAME'
        @($script:S29Lines | Where-Object { $_ -like '*Manual path repair canceled*' }).Count | Should -Be 1
    }

    It 'the LaunchBox pictures question uses a folder pasted with quotes' {
        # Who gets hurt: a player adding logos to LaunchBox. "Choose a folder that exists and holds your pictures" appeared for a folder that exists.
        # Mutation: pass the typed text on unchanged.
        $pictures = Join-Path $TestDrive 'My Pictures'
        [void][System.IO.Directory]::CreateDirectory($pictures)
        $script:S29Pictures = $pictures
        $script:S29Typed = '"' + $pictures + '"'
        Mock Write-TpmText {}
        Mock Read-TpmChoice { if ($Prompt -like '*Choice*') { 'I' } else { '1' } }
        Mock Get-TpmGamesDbForLaunchBox { [pscustomobject]@{ Index = @{} } }
        Mock Get-TpmLaunchBoxMediaPlan { throw 'stop here' }
        Mock Read-TpmLaunchBoxOwned { $null }
        Mock Get-TpmLaunchBoxStepPlatforms { @('TeknoParrot') }
        Invoke-TpmLaunchBoxMediaStep -lbRoot (Join-Path $TestDrive 'LaunchBox') -userProfilesDir (Join-Path $TestDrive 'UserProfiles')
        Should -Invoke Get-TpmLaunchBoxMediaPlan -Times 1 -Exactly -ParameterFilter { $imageFolder -ceq $script:S29Pictures }
    }
}

Describe 'D: the first-run DAT screen and the supplementary DAT recommendation' {
    BeforeEach {
        $script:S29Lines = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$script:S29Lines.Add([string]$Object) }
        Mock Write-Log {}
        Mock Write-TpmText { [void]$script:S29Lines.Add((' ' * $Indent) + [string]$Text) }
        Mock Test-TpmStartupBlankLineAlreadyWritten { $false }
        Mock Get-EggmanDatDataRoot { 'C:\Eggman' }
        Mock Get-EggmanDatRelease { $null }
        Mock Test-EggmanDatZip { $true }
        Mock Read-TpmChoice { 'B' }
        Mock Read-TpmYesNo { 'N' }
        $script:S29Typed = ''
        Mock Read-PathWithBrowse { $script:S29Typed }
    }

    It 'promises the recommendation only when it can come: <Name>' -ForEach @(
        @{ Name = 'a saved Eggman ZIP'; File = 'eggman.zip'; Promised = $false }
        @{ Name = 'a loose dat file'; File = 'collection.dat'; Promised = $true }
    ) {
        # Who gets hurt: a first-run player who pressed Enter (the default saves the ZIP) and was told that TPM "will recommend it then".
        # Mutation: show the note for any saved DAT again -> the ZIP case promises a recommendation that never comes.
        $picked = Join-Path $TestDrive $File
        [System.IO.File]::WriteAllText($picked, 'file')
        $script:S29Typed = $picked
        $question = Get-S29Block { $_ -is $script:S29IfType -and $_.Clauses[0].Item1.Extent.Text -like '*-not $eggmanDatZip -and -not $datFilePath -and -not $Unattended*' -and $_.Extent.Text.Contains('Read-TpmChoice') }
        $offer = Get-S29Block { $_ -is $script:S29IfType -and $_.Clauses[0].Item1.Extent.Text -like '*$result.Ambiguous.Count -gt 0*' -and $_.Clauses[0].Item1.Extent.Text -like '*-not $includeSupplementary*' }
        $Unattended = $false
        $isPostgresRecoveryResume = $false
        $eggmanDatZip = ''
        $datFilePath = ''
        $tpmPrintedAfterSavedSettings = $false
        . ([scriptblock]::Create($question.Extent.Text))
        $promised = @($script:S29Lines | Where-Object { $_ -like '*will recommend it then*' }).Count -gt 0
        # The recommendation after a real run with two uncertain matches, under the conditions the script itself uses.
        $dryRunActive = $false
        $includeSupplementary = $false
        $result = [pscustomobject]@{ Ambiguous = @('first', 'second') }
        $comes = [bool](. ([scriptblock]::Create($offer.Clauses[0].Item1.Extent.Text)))
        $promised | Should -Be $Promised
        $comes | Should -Be $promised
    }
}

Describe 'E: the Register only question when the games folder is missing' {
    BeforeEach {
        $script:S29Lines = New-Object System.Collections.Generic.List[string]
        $script:S29Prompts = New-Object System.Collections.Generic.List[string]
        $script:S29Answers = New-Object System.Collections.Generic.Queue[string]
        Mock Write-Host { [void]$script:S29Lines.Add([string]$Object) }
        Mock Write-Log {}
        Mock Read-PathWithBrowse { '' }
        Mock Read-HostSafe {
            [void]$script:S29Prompts.Add([string]$Prompt)
            $answer = $script:S29Answers.Dequeue()
            if ($answer -eq '' -and $null -ne $Default) { return $Default }
            return $answer
        }
        $script:S29Fx = New-S29Folders -Prefix 's29e-'
        $script:S29TpRoot = Join-Path $script:S29Fx.Root 'TeknoParrot'
        [void][System.IO.Directory]::CreateDirectory($script:S29TpRoot)
    }

    It 'says Q goes back, where going back is allowed and there is no recommendation' {
        # Mutation: the old prompt "(or type B to browse)" -> the player does not know how to leave the question.
        $script:S29Answers.Enqueue('Q')
        $result = Read-TpmStagingFolder -RecommendedPath '' -AllowBack -TeknoParrotRoot $script:S29TpRoot -ZipSource $script:S29Fx.Zips
        $result | Should -BeNullOrEmpty
        $script:S29Prompts.Count | Should -Be 1
        $script:S29Prompts[0] | Should -Match 'Q to go back'
    }

    It 'tells the player when Enter was pressed with nothing typed, then asks again' {
        # Mutation: continue without a message -> the same question comes back and nothing says why.
        foreach ($a in @('', 'Q')) { $script:S29Answers.Enqueue($a) }
        $result = Read-TpmStagingFolder -RecommendedPath '' -AllowBack -TeknoParrotRoot $script:S29TpRoot -ZipSource $script:S29Fx.Zips
        $result | Should -BeNullOrEmpty
        $script:S29Prompts.Count | Should -Be 2
        @($script:S29Lines | Where-Object { $_ -like '*No folder was typed*Type a path*' }).Count | Should -Be 1
    }

    It 'does not talk about a recommendation when there is none, and still does when there is one' {
        # Mutation: print "Enter to accept the recommendation" for every prompt -> R or Z at a question that has no recommendation.
        foreach ($a in @('R', 'Z', 'Q')) { $script:S29Answers.Enqueue($a) }
        [void](Read-TpmStagingFolder -RecommendedPath '' -AllowBack -TeknoParrotRoot $script:S29TpRoot -ZipSource $script:S29Fx.Zips)
        $screen = Get-S29Screen
        $screen | Should -Match 'Valid commands: B to browse, or Q to go back\.'
        $screen | Should -Not -Match 'recommendation'

        $script:S29Lines.Clear()
        $suggested = Join-Path $script:S29Fx.Root 'Suggested'
        foreach ($a in @('R', '')) { $script:S29Answers.Enqueue($a) }
        $accepted = Read-TpmStagingFolder -RecommendedPath $suggested -TeknoParrotRoot $script:S29TpRoot -ZipSource $script:S29Fx.Zips
        $accepted | Should -Be $suggested
        Get-S29Screen | Should -Match 'Valid commands: Enter to accept the recommendation, B to browse\.'
    }

    It 'names the saved games folder that was not found, and says "typed" only for the folder the player typed' {
        # Who gets hurt: a player who typed the folder on an earlier run, or renamed it since, and was told that a folder "TeknoParrot Manager recommended" does not exist.
        # Mutation: print the "recommended" sentence again, or the "typed" sentence for the saved folder.
        $loop = Get-S29Block { $_ -is $script:S29WhileType -and $_.Condition.Extent.Text -like '*Test-Path -LiteralPath $gamesInstallFolder -PathType Container*' -and $_.Body.Extent.Text.Contains('Read-TpmStagingFolder') }
        $siblings = @($loop.Parent.Statements)
        $end = [array]::IndexOf($siblings, $loop)
        $start = $end
        while ($start -gt 0 -and $siblings[$start - 1] -is $script:S29AssignType) { $start-- }
        $loopText = (@($siblings[$start..$end] | ForEach-Object { $_.Extent.Text }) -join "`r`n")
        $script:S29TypedMissing = Join-Path $script:S29Fx.Root 'typed-but-missing'
        $script:S29Choices = New-Object System.Collections.Generic.Queue[string]
        foreach ($c in @('R', 'Q')) { $script:S29Choices.Enqueue($c) }
        Mock Read-TpmChoice { $script:S29Choices.Dequeue() }
        Mock Read-TpmStagingFolder { $script:S29TypedMissing }
        Mock Save-Config { $true }
        $Unattended = $false
        $tpRoot = $script:S29TpRoot
        $zipSource = $script:S29Fx.Zips
        $zipSourceSupplementary = ''
        $savedGone = Join-Path $script:S29Fx.Root 'saved-games-folder-gone'
        $gamesInstallFolder = $savedGone
        . ([scriptblock]::Create($loopText))
        $registerFolderReady | Should -BeFalse
        @($script:S29Lines | Where-Object { $_ -ceq ('The games folder was not found: ' + $savedGone) }).Count | Should -Be 1
        @($script:S29Lines | Where-Object { $_ -like '*recommended*' }).Count | Should -Be 0
        @($script:S29Lines | Where-Object { $_ -ceq 'The folder you typed does not exist.' }).Count | Should -Be 1
        Test-Path -LiteralPath $script:S29TypedMissing | Should -BeFalse
    }
}
