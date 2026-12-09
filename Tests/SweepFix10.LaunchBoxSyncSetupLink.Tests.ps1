#Requires -Module Pester

# Sweep fix 10 (LaunchBox). What a player sees or loses:
#   A. "Keep LaunchBox in step" never empties a small platform file: when no game of the file has a profile in this TeknoParrot folder
#      (the wrong folder, a folder that was reset), nothing is removed, however few games the file has. When it does remove games, the
#      question names them. A game whose profile is only damaged is never removed.
#   B. A game whose TeknoParrot profile cannot be read keeps a Needs setup note (that says so) and its place in the Needs setup playlist.
#      It is not called "ready now" and its note is not removed. The note still goes away by itself once the profile can be read again.
#   C. When there was nothing to check (no TeknoParrot platform file, or no TeknoParrot games in it) the link step does not say that
#      every game already has a Games Database ID.
# Short real folders under TestDrive. The production script is parsed and only its function definitions are dot-sourced.
# What this CANNOT prove: a run against a real LaunchBox library.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'SweepFix10 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:Sf10File = Join-Path $TestDrive 'tpm-sf10-functions.ps1'
    [System.IO.File]::WriteAllText($script:Sf10File, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:Sf10File
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)

    # A TeknoParrot profile for a game. Its game file exists unless -NoGameFile, so the game is ready to start.
    function New-Sf10Profile {
        param([string]$Profiles, [string]$Code, [switch]$NoGameFile)
        $gameDir = Join-Path (Join-Path (Split-Path $Profiles -Parent) 'Games') $Code
        $gameFile = Join-Path $gameDir 'game.exe'
        if (-not $NoGameFile) { [void][System.IO.Directory]::CreateDirectory($gameDir); [System.IO.File]::WriteAllText($gameFile, 'x') }
        [System.IO.File]::WriteAllText((Join-Path $Profiles ($Code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f $gameFile))
    }

    # A profile that is cut off in the middle (damaged or half saved): the file is there, but it cannot be read.
    function Set-Sf10DamagedProfile {
        param([string]$Profiles, [string]$Code)
        [System.IO.File]::WriteAllText((Join-Path $Profiles ($Code + '.xml')), '<GameProfile><GamePath>C:\x')
    }

    # A small fake library: a TeknoParrot platform file with one game per code (ids g1, g2, ...) and a profile folder with the given profiles.
    function New-Sf10Library {
        param([string[]]$GameCodes = @(), [string[]]$ProfileCodes = @(), [string]$DatabaseId = '', [switch]$NoPlatformFile)
        $root = Join-Path $TestDrive ('sf10-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $lb = Join-Path $root 'LB'
        $tp = Join-Path $root 'TP'
        $profiles = Join-Path $tp 'UserProfiles'
        foreach ($dir in @((Join-Path $lb 'Data\Platforms'), $profiles)) { [void][System.IO.Directory]::CreateDirectory($dir) }
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), '<LaunchBox><Emulator><ID>emu-1</ID><Title>TeknoParrot</Title></Emulator></LaunchBox>')
        foreach ($code in $ProfileCodes) { New-Sf10Profile -Profiles $profiles -Code $code }
        $games = ''
        $number = 0
        foreach ($code in $GameCodes) {
            $number++
            $idXml = if ($DatabaseId) { '<DatabaseID>' + $DatabaseId + '</DatabaseID>' } else { '' }
            $games += ('<Game><ID>g{0}</ID><Title>{1}</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>..\TP\UserProfiles\{1}.xml</ApplicationPath>{2}</Game>' -f $number, $code, $idXml)
        }
        $platform = Join-Path $lb 'Data\Platforms\TeknoParrot.xml'
        if (-not $NoPlatformFile) { [System.IO.File]::WriteAllText($platform, ('<LaunchBox>{0}</LaunchBox>' -f $games)) }
        # Every game in the library is one TeknoParrot Manager looks after.
        $owned = $null
        if (-not $NoPlatformFile) {
            $listed = @(([xml][System.IO.File]::ReadAllText($platform)).SelectNodes('/LaunchBox/Game') | ForEach-Object { [pscustomobject]@{ Id = [string]$_.ID; Platform = 'TeknoParrot'; ProfileFile = [System.IO.Path]::GetFileName([string]$_.ApplicationPath) } })
            [void](Add-TpmLaunchBoxOwnedGames -LbRoot $lb -BackupRoot (Join-Path $root 'Backups') -Games $listed)
            $owned = Read-TpmLaunchBoxOwned -LbRoot $lb -BackupRoot (Join-Path $root 'Backups')
        }
        return [pscustomobject]@{ Root = $lb; Tp = $tp; Profiles = $profiles; Backups = (Join-Path $root 'Backups'); Platform = $platform; Playlists = (Join-Path $lb 'Data\Playlists'); Owned = $owned }
    }

    function Get-Sf10Game {
        param($Library, [string]$Id)
        return ([xml][System.IO.File]::ReadAllText($Library.Platform)).SelectSingleNode("/LaunchBox/Game[ID='$Id']")
    }

    function Invoke-Sf10Enrich {
        param($Library, [switch]$PlanOnly)
        # Every game in the library is one TeknoParrot Manager looks after.
        $listed = @(([xml][System.IO.File]::ReadAllText($Library.Platform)).SelectNodes('/LaunchBox/Game') | ForEach-Object { [pscustomobject]@{ Id = [string]$_.ID; Platform = 'TeknoParrot'; ProfileFile = [System.IO.Path]::GetFileName([string]$_.ApplicationPath) } })
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $Library.Root -BackupRoot $Library.Backups -Games $listed)
        $result = Invoke-TpmLaunchBoxEnrich -UserProfilesDir $Library.Profiles -LbRoot $Library.Root -PlatformNames @('TeknoParrot') -BackupRoot $Library.Backups -TpRoot $Library.Tp -PlanOnly:$PlanOnly
        if ($result.Outcome -eq 'FAILED') { throw ('LaunchBox step failed: ' + ($result.Errors -join '; ')) }
        return $result
    }
}

Describe 'Sweep fix 10, item A: keeping LaunchBox in step never empties a small platform file' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'removes nothing from a platform file of <GameCount> game(s) when none of them has a profile in this folder' -ForEach @(@{ GameCount = 1 }, @{ GameCount = 3 }, @{ GameCount = 5 }) {
        # Mutation: guard only files of 6 or more games again -> a small file loses every entry when the folder is the wrong one.
        $lib = New-Sf10Library -GameCodes @(1..$GameCount | ForEach-Object { 'Game' + $_ }) -ProfileCodes @('Other')
        $before = (Get-FileHash -LiteralPath $lib.Platform -Algorithm SHA256).Hash
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $lib.Tp -Owned $lib.Owned
        $plan.Blocked | Should -Match 'wrong folder'
        $plan.Blocked | Should -Match 'delete their old entries in LaunchBox'
        # The real write the menu makes changes nothing either.
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $written.Outcome | Should -BeExactly 'NO_CHANGES'
        (Get-FileHash -LiteralPath $lib.Platform -Algorithm SHA256).Hash | Should -BeExactly $before
        @(([xml][System.IO.File]::ReadAllText($lib.Platform)).SelectNodes('/LaunchBox/Game')).Count | Should -Be $GameCount
    }

    It 'holds the file back when most of the games that point at a profile have none, whatever other entries the file has (<Case>)' -ForEach @(
        @{ Case = 'both of 2 have none, 1 entry starts from a program path'; Codes = @('One', 'Two'); Present = @('Other'); ByHand = 1 },
        @{ Case = '3 of 4 have none, 3 entries start from a program path'; Codes = @('A', 'B', 'C', 'D'); Present = @('A'); ByHand = 3 }
    ) {
        # Mutation: count every game of the file, not only the games that point at a profile -> one entry started by hand hides that the rest lost their profiles.
        $lib = New-Sf10Library -GameCodes $Codes -ProfileCodes $Present
        $handXml = ''
        foreach ($n in 1..$ByHand) { $handXml += ('<Game><ID>h{0}</ID><Title>By hand {0}</Title><Platform>TeknoParrot</Platform><Emulator>emu-1</Emulator><ApplicationPath>D:\Games\Hand{0}\game.exe</ApplicationPath></Game>' -f $n) }
        [System.IO.File]::WriteAllText($lib.Platform, ([System.IO.File]::ReadAllText($lib.Platform)).Replace('</LaunchBox>', ($handXml + '</LaunchBox>')))
        $before = (Get-FileHash -LiteralPath $lib.Platform -Algorithm SHA256).Hash
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $lib.Tp -Owned $lib.Owned
        $plan.Blocked | Should -Match 'wrong folder'
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $written.Outcome | Should -BeExactly 'NO_CHANGES'
        (Get-FileHash -LiteralPath $lib.Platform -Algorithm SHA256).Hash | Should -BeExactly $before
    }

    It 'holds a small file back when most, but not all, of its games have no profile (<Case>)' -ForEach @(
        @{ Case = '2 of 3'; Codes = @('A', 'B', 'C'); Present = @('A') },
        @{ Case = '3 of 4'; Codes = @('A', 'B', 'C', 'D'); Present = @('A') },
        @{ Case = '4 of 5'; Codes = @('A', 'B', 'C', 'D', 'E'); Present = @('A') }
    ) {
        # Mutation: guard small files only when every game is missing again -> 4 of 5 entries are removed.
        $lib = New-Sf10Library -GameCodes $Codes -ProfileCodes $Present
        $before = (Get-FileHash -LiteralPath $lib.Platform -Algorithm SHA256).Hash
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $lib.Tp -Owned $lib.Owned
        $plan.Blocked | Should -Match 'wrong folder'
        $written = Invoke-TpmLaunchBoxLibraryChange -Kind Sync -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -PlatformNames @('TeknoParrot') -BackupRoot $lib.Backups -TpRoot $lib.Tp
        $written.Outcome | Should -BeExactly 'NO_CHANGES'
        (Get-FileHash -LiteralPath $lib.Platform -Algorithm SHA256).Hash | Should -BeExactly $before
    }

    It 'names every missing profile in Details without removing any entries or counting a damaged profile as missing' {
        # Mutation: cut off the list after five -> some entries needing manual review are not named.
        $present = @(1..7 | ForEach-Object { 'Present' + $_ })
        $missing = @(1..7 | ForEach-Object { 'Gone' + $_ })
        $lib = New-Sf10Library -GameCodes ($present + $missing) -ProfileCodes $present
        Set-Sf10DamagedProfile -Profiles $lib.Profiles -Code 'Present1'
        $plan = New-TpmLaunchBoxSyncPlan -UserProfilesDir $lib.Profiles -LbRoot $lib.Root -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -TpRoot $lib.Tp -Owned $lib.Owned
        $plan.Blocked | Should -BeExactly ''
        (Format-TpmLaunchBoxSyncTitle -Plan $plan -Preview) | Should -Match 'were kept'
        (Format-TpmLaunchBoxSyncLine -Plan $plan) | Should -Be @($missing | ForEach-Object { 'Gone from TeknoParrot: {0} [TeknoParrot]. Its TeknoParrot profile is missing.' -f $_ })
    }
}

Describe 'Sweep fix 10, item B: a game whose profile cannot be read is not called ready' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'keeps the Needs setup note and playlist place when the profile can no longer be read, and clears them once it can be read again' {
        # Mutation: leave an unreadable profile out of the setup check -> the note goes away as "ready now" and the game leaves the playlist.
        $lib = New-Sf10Library -GameCodes @('Broken', 'Fine') -ProfileCodes @('Fine')
        New-Sf10Profile -Profiles $lib.Profiles -Code 'Broken' -NoGameFile
        (Invoke-Sf10Enrich -Library $lib).Outcome | Should -BeExactly 'SAVED'
        [string](Get-Sf10Game $lib 'g1').Notes | Should -Match 'game file was not found'
        Set-Sf10DamagedProfile -Profiles $lib.Profiles -Code 'Broken'
        $preview = Invoke-Sf10Enrich -Library $lib -PlanOnly
        $previewLines = @(Format-TpmLaunchBoxEnrichLine -Plan $preview.EnrichPlan) -join "`n"
        $previewLines | Should -Not -Match 'is ready now'
        $previewLines | Should -Match 'Broken: will be marked Needs setup. The TeknoParrot profile for this game could not be read'
        (Invoke-Sf10Enrich -Library $lib).Outcome | Should -BeExactly 'SAVED'
        $notes = [string](Get-Sf10Game $lib 'g1').Notes
        $notes | Should -Match 'needs setup'
        $notes | Should -Match 'could not be read'
        @(([xml][System.IO.File]::ReadAllText((Join-Path $lib.Playlists 'TeknoParrot Needs setup.xml'))).SelectNodes('//PlaylistGame/GameId') | ForEach-Object { $_.InnerText }) | Should -Be @('g1')
        [string](Get-Sf10Game $lib 'g2').Notes | Should -BeExactly ''
        # A readable profile with its game file there clears the note by itself, as before.
        New-Sf10Profile -Profiles $lib.Profiles -Code 'Broken'
        $fixed = Invoke-Sf10Enrich -Library $lib
        (@(Format-TpmLaunchBoxEnrichLine -Plan $fixed.EnrichPlan) -join "`n") | Should -Match 'Broken: is ready now'
        [string](Get-Sf10Game $lib 'g1').Notes | Should -BeExactly ''
    }

    It 'gives a damaged profile, and a file that is not a game profile, a line that says it could not be read; a good profile gets none' {
        $lib = New-Sf10Library -ProfileCodes @('Good')
        Set-Sf10DamagedProfile -Profiles $lib.Profiles -Code 'Cut'
        [System.IO.File]::WriteAllText((Join-Path $lib.Profiles 'Other.xml'), '<Settings><Value>1</Value></Settings>')
        $problems = Get-TpmSetupProblems -ProfileFiles @(Get-ChildItem -LiteralPath $lib.Profiles -Filter '*.xml' -File)
        @($problems['cut'])[0] | Should -Match 'could not be read'
        @($problems['other'])[0] | Should -Match 'could not be read'
        $problems.ContainsKey('good') | Should -BeFalse
    }
}

Describe 'Sweep fix 10, item C: nothing to check is not "every game already has an ID"' {
    BeforeEach { Mock Write-Log {} }

    It 'says nothing could be checked when there is no TeknoParrot platform file' {
        # Mutation: word the empty plan as "every game has an ID" again -> a missing file reads as a finished job.
        $lib = New-Sf10Library -NoPlatformFile
        $plan = New-TpmLaunchBoxIdLinkPlan -LbRoot $lib.Root -TpRoot $lib.Tp -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -Index ([pscustomobject]@{})
        $title = Format-TpmLaunchBoxIdLinkTitle -Plan $plan -Preview
        $title | Should -Match '^Nothing could be checked'
        $title | Should -Not -Match 'already has'
    }

    It 'says nothing could be checked when the platform file has no TeknoParrot games' {
        $lib = New-Sf10Library -GameCodes @('One') -ProfileCodes @('One')
        [System.IO.File]::WriteAllText($lib.Platform, ([System.IO.File]::ReadAllText($lib.Platform)).Replace('<Emulator>emu-1</Emulator>', '<Emulator>emu-other</Emulator>'))
        $plan = New-TpmLaunchBoxIdLinkPlan -LbRoot $lib.Root -TpRoot $lib.Tp -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -Index ([pscustomobject]@{})
        Format-TpmLaunchBoxIdLinkTitle -Plan $plan -Preview | Should -Match '^Nothing could be checked'
    }

    It 'still says every game already has an ID when the TeknoParrot games all have one' {
        $lib = New-Sf10Library -GameCodes @('One', 'Two') -ProfileCodes @('One', 'Two') -DatabaseId '11'
        $plan = New-TpmLaunchBoxIdLinkPlan -LbRoot $lib.Root -TpRoot $lib.Tp -EmulatorId 'emu-1' -PlatformNames @('TeknoParrot') -Index ([pscustomobject]@{})
        Format-TpmLaunchBoxIdLinkTitle -Plan $plan -Preview | Should -Match 'already has a Games Database ID'
    }
}
