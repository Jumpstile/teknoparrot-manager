#Requires -Module Pester

# RC9.7 merge 5: two batches changed what a player is told about a game that needs a second game file (Kollon: a game ZIP plus a disc
# image kept in a folder of its own). Library Health lists the game in its "Second game file" row (B3F, #511). The LaunchBox Needs setup
# note and playlist use the reasons Library Health shares with them (B8D, #425). If one side stopped counting the game, the player would
# read "needs a second game file" on one screen and nothing on the other, or be sent to fix a game the other screen never named.
# This pins the Kollon-style case only (a second file that was never saved). It does not say the two screens use one rule for every game:
# the "Second game file" row leaves out a DevOnly game and a profile that names no ExecutableName2, while the Needs setup note flags both
# (the Game support list in Library Health lists them). A game on the Ignore list is left out of both.
# Every test uses disposable folders under $TestDrive: a made-up TeknoParrot folder, games folder and LaunchBox. Nothing real is touched.

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
    $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
    if ($assignment.Count -ne 1) { throw 'Merge 5 tests expected exactly one production assignment of $EmulatorBiosRequirements.' }
    $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:RawThrillsPathLimits = @{}
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)
    $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
    $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
    $script:PostgresServiceName = 'M5-test-service-must-never-exist'

    function Write-M5Profile {
        param([string]$Dir, [string]$Code, [string]$Name, [string]$GamePath, [string]$GamePath2 = $null)
        $second = if ($null -ne $GamePath2) { '<GamePath2>' + $GamePath2 + '</GamePath2>' } else { '' }
        $xml = '<GameProfile><GameNameInternal>' + $Name + '</GameNameInternal><GamePath>' + $GamePath + '</GamePath>' + $second + '<ExecutableName>coh3002t.zip</ExecutableName><ExecutableName2>*.chd</ExecutableName2><HasTwoExecutables>true</HasTwoExecutables></GameProfile>'
        [void][System.IO.Directory]::CreateDirectory($Dir)
        [System.IO.File]::WriteAllText((Join-Path $Dir ($Code + '.xml')), $xml, (New-Object System.Text.UTF8Encoding($false)))
    }

    # Two games the way the Kollon layout looks. Kollon has its disc image in a folder of its own and no GamePath2 saved; Fine Game has its
    # second game file saved and on disk. Both are registered in the TeknoParrot folder, both are in the LaunchBox platform file, and both
    # are on the list of games TeknoParrot Manager looks after.
    function New-M5Library {
        $root = Join-Path $TestDrive ('m5-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $tp = Join-Path $root 'TeknoParrot'
        $users = Join-Path $tp 'UserProfiles'
        $lb = Join-Path $root 'LaunchBox'
        $backups = Join-Path $root 'Backups'
        $kollonDir = Join-Path $root 'Games\Kollon (1.00)(2007)[Sega Triforce][TP]'
        $fineDir = Join-Path $root 'Games\Fine Game (1.00)(2009)[Sega Triforce][TP]'
        foreach ($file in @((Join-Path $kollonDir 'coh3002t.zip'), (Join-Path $kollonDir 'kollon\kollonc.chd'), (Join-Path $fineDir 'coh3002t.zip'), (Join-Path $fineDir 'fine.chd'))) {
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($file))
            [System.IO.File]::WriteAllText($file, 'x')
        }
        Write-M5Profile -Dir $users -Code 'kollonc' -Name 'Kollon' -GamePath (Join-Path $kollonDir 'coh3002t.zip')
        Write-M5Profile -Dir $users -Code 'finegame' -Name 'Fine Game' -GamePath (Join-Path $fineDir 'coh3002t.zip') -GamePath2 (Join-Path $fineDir 'fine.chd')
        foreach ($dir in @((Join-Path $tp 'GameProfiles'), (Join-Path $tp 'Metadata'), (Join-Path $lb 'Data\Platforms'), (Join-Path $lb 'Data\Playlists'))) { [void][System.IO.Directory]::CreateDirectory($dir) }
        $entries = ''
        foreach ($game in @(@('kollonc', 'Kollon', '2007', 'g-kollon'), @('finegame', 'Fine Game', '2009', 'g-fine'))) {
            Copy-Item -LiteralPath (Join-Path $users ($game[0] + '.xml')) -Destination (Join-Path (Join-Path $tp 'GameProfiles') ($game[0] + '.xml')) -Force
            [System.IO.File]::WriteAllText((Join-Path $tp ('Metadata\' + $game[0] + '.json')), ('{{"game_name":"{0}","platform":"Sega Triforce","release_year":"{1}"}}' -f $game[1], $game[2]))
            $entries += ('<Game><ID>{0}</ID><Title>{1}</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TeknoParrot\UserProfiles\{2}.xml</ApplicationPath></Game>' -f $game[3], $game[1], $game[0])
        }
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), '<LaunchBox><Emulator><ID>emu-1</ID><Title>TeknoParrot</Title></Emulator><EmulatorPlatform><Emulator>emu-1</Emulator><Platform>TeknoParrot</Platform></EmulatorPlatform></LaunchBox>')
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms.xml'), '<LaunchBox />')
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms\TeknoParrot.xml'), ('<LaunchBox>{0}</LaunchBox>' -f $entries))
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $lb -BackupRoot $backups -Games @(
                [pscustomobject]@{ Id = 'g-kollon'; Platform = 'TeknoParrot'; ProfileFile = 'kollonc.xml' },
                [pscustomobject]@{ Id = 'g-fine'; Platform = 'TeknoParrot'; ProfileFile = 'finegame.xml' }))
        return [pscustomobject]@{ Root = $root; Tp = $tp; Users = $users; Lb = $lb; Backups = $backups; Platform = (Join-Path $lb 'Data\Platforms\TeknoParrot.xml'); Playlists = (Join-Path $lb 'Data\Playlists') }
    }

    # Every file under a folder with its hash, as one string, so "nothing was written" is one comparison.
    function Get-M5State {
        param([string]$Root)
        return ((@(Get-ChildItem -LiteralPath $Root -Recurse -File | Sort-Object FullName) | ForEach-Object { $_.FullName.Substring($Root.Length) + ' ' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }) -join "`n")
    }
}

Describe 'A Kollon-style game with no second game file: Library Health and the LaunchBox Needs setup note name the same game and the same missing file' {
    BeforeEach {
        Mock Write-Host {}
        Mock Write-TpmText {}
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'B' }
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        Mock Start-Service { throw 'Health Check must never start a service.' }
        Mock Stop-Service { throw 'Health Check must never stop a service.' }
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Read-TpmSavedGuideRows { $null }
    }

    It 'both name the Kollon-style game and its second game file, neither names the game whose second file is set, and only LaunchBox writes anything' {
        # Mutation: take the second-file reason out of Get-TpmGameReadinessReasons -> Library Health still lists Kollon but LaunchBox calls it ready.
        # Mutation: stop Get-TpmGameTypeReport from collecting the game -> LaunchBox flags Kollon but Library Health has no "Second game file" row.
        $lib = New-M5Library
        $before = Get-M5State $lib.Root

        $result = Invoke-LibraryHealthCheck -UserProfilesDir $lib.Users -TpRoot $lib.Tp
        @($result.GameTypes.SecondFileMissing.Code) | Should -Be @('kollonc')
        $row = @(Get-TpmLibraryHealthRows -Result $result | Where-Object { $_.Area -eq 'Second game file' })
        $row.Count | Should -Be 1
        $row[0].Text | Should -BeLike 'Needs attention - 1 game needs a second game file*'
        $block = @(Get-TpmLibraryHealthDetailBlocks -Result $result | Where-Object { $_.Heading -eq 'Second game file' })
        $block.Count | Should -Be 1
        $healthText = $block[0].Lines -join "`n"
        $healthText | Should -Match 'Kollon needs \*\.chd: not set'
        $healthText | Should -Not -Match 'Fine Game'
        @($result.GameSupport.NeedsYouNames) | Should -Be @('Kollon')

        $preview = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp -PlanOnly
        $preview.Outcome | Should -Not -BeExactly 'FAILED'
        $flags = @($preview.EnrichPlan.Changes | Where-Object { $_.Kind -eq 'SetupFlag' })
        $flags.Count | Should -Be 1
        $flags[0].Title | Should -BeExactly 'Kollon'
        @($flags[0].Fields).Count | Should -Be 1
        $flags[0].Fields[0] | Should -Match '^The second game file is not chosen yet\.'
        (@(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n") | Should -Not -Match 'Fine Game: will be marked'
        (Get-M5State $lib.Root) | Should -BeExactly $before

        $written = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $written.Outcome | Should -BeExactly 'SAVED'
        $platform = [xml][System.IO.File]::ReadAllText($lib.Platform)
        $kollonNote = [string]$platform.SelectSingleNode("/LaunchBox/Game[ID='g-kollon']/Notes").InnerText
        $kollonNote | Should -Match '\[TeknoParrot Manager: needs setup\]'
        $kollonNote | Should -Match 'The second game file is not chosen yet\.'
        $fineNotes = $platform.SelectSingleNode("/LaunchBox/Game[ID='g-fine']/Notes")
        [string]::IsNullOrWhiteSpace($(if ($null -ne $fineNotes) { [string]$fineNotes.InnerText } else { '' })) | Should -BeTrue
        $needsSetup = [xml][System.IO.File]::ReadAllText((Join-Path $lib.Playlists 'TeknoParrot Needs setup.xml'))
        @($needsSetup.SelectNodes('/LaunchBox/PlaylistGame/GameId') | ForEach-Object { $_.InnerText }) | Should -Be @('g-kollon')
    }

    It 'a Kollon-style game on the Ignore list is in neither Library Health nor the Needs setup note and playlist, and the other game is still checked' {
        # Mutation: take the Ignore-list filter out of Invoke-TpmLaunchBoxEnrich -> Kollon is flagged and put in the Needs setup playlist although it is ignored.
        $lib = New-M5Library
        [void][System.IO.Directory]::CreateDirectory((Join-Path $lib.Tp 'TeknoParrotManager\State'))
        [System.IO.File]::WriteAllText((Join-Path $lib.Tp 'TeknoParrotManager\State\IgnoredGames.json'), '{"Schema":1,"Games":["kollonc"]}')

        $result = Invoke-LibraryHealthCheck -UserProfilesDir $lib.Users -TpRoot $lib.Tp
        @($result.GameTypes.SecondFileMissing).Count | Should -Be 0
        @($result.GameSupport.NeedsYouNames) | Should -Not -Contain 'Kollon'

        $preview = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp -PlanOnly
        @($preview.EnrichPlan.Changes | Where-Object { $_.Kind -eq 'SetupFlag' }).Count | Should -Be 0
        $preview.EnrichPlan.NeedsSetup | Should -Be 0

        $written = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $written.Outcome | Should -Not -BeExactly 'FAILED'
        $platform = [xml][System.IO.File]::ReadAllText($lib.Platform)
        $note = $platform.SelectSingleNode("/LaunchBox/Game[ID='g-kollon']/Notes")
        [string]::IsNullOrWhiteSpace($(if ($null -ne $note) { [string]$note.InnerText } else { '' })) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $lib.Playlists 'TeknoParrot Needs setup.xml') | Should -BeFalse
    }

    It 'a game already marked Needs setup that you then put on the Ignore list loses the note and leaves the playlist, and the preview names the Ignore list as the reason' {
        # Mutation: take the Ignore-list filter out of Invoke-TpmLaunchBoxEnrich -> the ignored game keeps its note and stays in the playlist.
        # Mutation: word the removal as "is ready now" (or as "does not look after this game") -> the preview gives a reason that is not true: the game still cannot start.
        $lib = New-M5Library
        $first = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $first.Outcome | Should -BeExactly 'SAVED'
        Test-Path -LiteralPath (Join-Path $lib.Playlists 'TeknoParrot Needs setup.xml') | Should -BeTrue
        [void][System.IO.Directory]::CreateDirectory((Join-Path $lib.Tp 'TeknoParrotManager\State'))
        [System.IO.File]::WriteAllText((Join-Path $lib.Tp 'TeknoParrotManager\State\IgnoredGames.json'), '{"Schema":1,"Games":["KOLLONC"]}')
        $preview = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp -PlanOnly
        $said = @(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n"
        $said | Should -Match 'Kollon: its Needs setup note will be taken out, because this game is on your Ignore list'
        $said | Should -Not -Match 'ready now'
        (Format-TpmLaunchBoxEnrichTitle -Plan $preview.EnrichPlan -Preview) | Should -Not -Match 'ready again'
        $second = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $lib.Users -LbRoot $lib.Lb -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $second.Outcome | Should -Not -BeExactly 'FAILED'
        (@(Format-TpmLaunchBoxEnrichLine -Plan $second.EnrichPlan -Written) -join "`n") | Should -Match 'Kollon: its Needs setup note was taken out, because this game is on your Ignore list'
        $platform = [xml][System.IO.File]::ReadAllText($lib.Platform)
        [string]$platform.SelectSingleNode("/LaunchBox/Game[ID='g-kollon']/Notes").InnerText | Should -Not -Match 'needs setup'
        Test-Path -LiteralPath (Join-Path $lib.Playlists 'TeknoParrot Needs setup.xml') | Should -BeFalse
    }
}
