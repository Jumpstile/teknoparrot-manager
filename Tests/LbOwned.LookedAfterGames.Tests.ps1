#Requires -Module Pester

# Issues #420 and #422: TeknoParrot Manager keeps a small list, outside LaunchBox, of the game entries it looks after.
# What a user sees or loses: games TeknoParrot Manager adds go on the list, an entry the user made or imported does not, a game the user
# points at another profile stops being looked after, a list that cannot be read changes nothing, a list that cannot be saved never
# undoes the add, and the support package shows the list and the game-list file facts.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything lives under TestDrive with a made-up LaunchBox folder. The real LaunchBox is never touched.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Owned-list tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:OwnFile = Join-Path $TestDrive 'tpm-owned-functions.ps1'
    [System.IO.File]::WriteAllText($script:OwnFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:OwnFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)
    # Top-level production constants used by New-LaunchBoxGameEntry, evaluated from the production source itself.
    foreach ($constantName in @('LaunchBoxGameSkeletonFields', 'LaunchBoxGameIdentityFields')) {
        $constantAssignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq ('$script:' + $constantName) })
        if ($constantAssignment.Count -ne 1) { throw "Expected exactly one production assignment of `$script:$constantName." }
        $constantValue = & ([scriptblock]::Create($constantAssignment[0].Right.Extent.Text))
        if ($constantName -eq 'LaunchBoxGameSkeletonFields') { $script:LaunchBoxGameSkeletonFields = $constantValue } else { $script:LaunchBoxGameIdentityFields = $constantValue }
    }

    # One LaunchBox library with two TeknoParrot profiles (Alpha, Beta). Beta already has an entry the user made.
    function New-OwnFixture {
        $home1 = Join-Path $TestDrive ('own-' + [guid]::NewGuid().ToString('N'))
        $lb = Join-Path $home1 'LaunchBox'; $profiles = Join-Path $home1 'UserProfiles'; $tp = Join-Path $home1 'TeknoParrot'
        foreach ($dir in @((Join-Path $lb 'Data\Platforms'), $profiles, $tp)) { [void][System.IO.Directory]::CreateDirectory($dir) }
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), '<LaunchBox />')
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms.xml'), '<LaunchBox />')
        $userGame = '<Game><ID>user-1</ID><Title>My Beta</Title><Platform>TeknoParrot</Platform><Emulator>user-emu</Emulator><ApplicationPath>..\UserProfiles\Beta.xml</ApplicationPath></Game>'
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms\TeknoParrot.xml'), ('<LaunchBox>{0}</LaunchBox>' -f $userGame))
        foreach ($code in @('Alpha', 'Beta')) {
            $exe = Join-Path $home1 ($code + '.exe')
            [System.IO.File]::WriteAllText($exe, 'x')
            [System.IO.File]::WriteAllText((Join-Path $profiles ($code + '.xml')), ('<GameProfile><GamePath>{0}</GamePath></GameProfile>' -f $exe))
        }
        return [pscustomobject]@{ Home = $home1; Root = $lb; Profiles = $profiles; Tp = $tp; Backups = (Join-Path $home1 'LaunchBoxBackups'); Platform = (Join-Path $lb 'Data\Platforms\TeknoParrot.xml') }
    }
    function Invoke-OwnAdd {
        param($Fixture)
        return (Invoke-LaunchBoxDirectWrite -userProfilesDir $Fixture.Profiles -tpRoot $Fixture.Tp -lbRoot $Fixture.Root -platformNames @('TeknoParrot') -BackupRoot $Fixture.Backups)
    }
}

Describe 'Issues 420 and 422: the games TeknoParrot Manager looks after' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'a game TeknoParrot Manager adds is looked after; an entry the user made is not; the list stays outside LaunchBox' {
        # Mutation: list every TeknoParrot entry, or write the list inside the LaunchBox folder -> a hand-made entry gets changed later, or the list is lost with a library restore.
        $fx = New-OwnFixture
        (Invoke-OwnAdd $fx).Outcome | Should -BeExactly 'SAVED'
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        $added = $doc.SelectSingleNode('/LaunchBox/Game[ApplicationPath="..\UserProfiles\Alpha.xml"]')
        $added | Should -Not -BeNullOrEmpty
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @($owned.Games).Count | Should -Be 1
        $owned.Games[0].How | Should -BeExactly 'Added'
        $owned.Games[0].ProfileFile | Should -BeExactly 'Alpha.xml'
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $added) | Should -BeTrue
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $doc.SelectSingleNode('/LaunchBox/Game[ID="user-1"]')) | Should -BeFalse
        Test-PathInside -child $owned.Path -parent $fx.Root | Should -BeFalse
        Test-Path -LiteralPath $owned.Path -PathType Leaf | Should -BeTrue
    }

    It 'a game TeknoParrot Manager adds is saved with the profile''s own identity and the title it wrote' {
        # Mutation: save only the file name -> a later rename of the profile file leaves the entry with nothing to find its game by.
        $fx = New-OwnFixture
        [System.IO.File]::WriteAllText((Join-Path $fx.Profiles 'Alpha.xml'), ('<GameProfile><GameNameInternal>AlphaGameName</GameNameInternal><EmulatorType>Lindbergh</EmulatorType><ExecutableName>alpha.elf</ExecutableName><GamePath>{0}</GamePath></GameProfile>' -f (Join-Path $fx.Home 'Alpha.exe')))
        (Invoke-OwnAdd $fx).Outcome | Should -BeExactly 'SAVED'
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        $id = [string]$owned.Games[0].Id
        @(Get-TpmLaunchBoxOwnedFact -Owned $owned -Id $id -Name 'ProfileCode') | Should -Be @(Get-TpmProfileIdentity -ProfilePath (Join-Path $fx.Profiles 'Alpha.xml'))
        @(Get-TpmLaunchBoxOwnedFact -Owned $owned -Id $id -Name 'ProfileCode')[0] | Should -Match 'AlphaGameName.*Lindbergh.*alpha\.elf'
        $node = ([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode("/LaunchBox/Game[ID='$id']")
        @(Get-TpmLaunchBoxOwnedFact -Owned $owned -Id $id -Name 'Titles') | Should -Be @([string]$node.Title)
    }

    It 'a real profile whose title is in GameNameInternal, with no GameName, still has an identity' {
        # Mutation: read only GameName -> real profiles (title kept in GameNameInternal) get no identity, so a renamed profile file is not followed.
        $fx = New-OwnFixture
        $file = Join-Path $fx.Profiles 'Spy.xml'
        [System.IO.File]::WriteAllText($file, '<GameProfile><GameNameInternal>Spy Hunter</GameNameInternal><EmulatorType>TeknosArcade</EmulatorType><GamePath>C:\Games\SpyHunter</GamePath><ExecutableName>spyhunt.zip</ExecutableName></GameProfile>')
        Get-TpmProfileIdentity -ProfilePath $file | Should -BeExactly 'Spy Hunter|TeknosArcade|spyhunt.zip'
    }

    It 'a game the user points at another profile is no longer looked after, and without a list nothing is' {
        # Mutation: trust the ID alone -> a user who re-points an entry at another game sees it changed or grouped.
        $fx = New-OwnFixture
        [void](Invoke-OwnAdd $fx)
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        $doc = [xml][System.IO.File]::ReadAllText($fx.Platform)
        $node = $doc.SelectSingleNode('/LaunchBox/Game[ApplicationPath="..\UserProfiles\Alpha.xml"]')
        $node.SelectSingleNode('ApplicationPath').InnerText = '..\UserProfiles\Beta.xml'
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $node) | Should -BeFalse
        $node.SelectSingleNode('ApplicationPath').InnerText = '..\USERPROFILES\ALPHA.XML'
        (Test-TpmLaunchBoxOwnedGame -Owned $owned -Node $node) | Should -BeTrue
        (Test-TpmLaunchBoxOwnedGame -Owned $null -Node $node) | Should -BeFalse
        $fresh = New-OwnFixture
        @((Read-TpmLaunchBoxOwned -LbRoot $fresh.Root -BackupRoot $fresh.Backups).Games).Count | Should -Be 0
    }

    It 'a list that cannot be read stops the caller instead of looking after nothing or everything' {
        # Mutation: treat an unreadable list as empty -> a damaged file silently turns the protection off or on.
        $fx = New-OwnFixture
        [void](Invoke-OwnAdd $fx)
        $path = (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups).Path
        [System.IO.File]::WriteAllText($path, 'this is not json')
        { Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups } | Should -Throw '*could not be read*'
        [System.IO.File]::WriteAllText($path, '{"Schema":1,"AdoptAskedCount":0,"Games":[{"Id":"","ProfileFile":"A.xml"}]}')
        { Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups } | Should -Throw '*could not be read*'
    }

    It 'adding the same game twice or adopting more games keeps the earlier ones and saves the question count' {
        $fx = New-OwnFixture
        [void](Invoke-OwnAdd $fx)
        $first = (Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups).Games[0]
        Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = $first.Id; Platform = 'TeknoParrot'; ProfileFile = 'Other.xml' }) | Should -Be 0
        Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'old-1'; Platform = 'TeknoParrot'; ProfileFile = 'Beta.xml' }) -How 'Adopted' -AdoptAskedCount 3 | Should -Be 1
        $owned = Read-TpmLaunchBoxOwned -LbRoot $fx.Root -BackupRoot $fx.Backups
        @($owned.Games).Count | Should -Be 2
        $owned.AdoptAskedCount | Should -Be 3
        $owned.Index[$first.Id] | Should -BeExactly 'Alpha.xml'
        $owned.Games[1].How | Should -BeExactly 'Adopted'
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $owned.Path) -Filter '*.tmp').Count | Should -Be 0
    }

    It 'a list that cannot be saved does not undo the add, and Details say the new games are not looked after' {
        # Mutation: let a failing list save fail the whole add, or hide it -> the user loses a verified write, or never learns why details are not filled in.
        $fx = New-OwnFixture
        Mock Add-TpmLaunchBoxOwnedGames { throw 'disk full' }
        $result = Invoke-OwnAdd $fx
        $result.Outcome | Should -BeExactly 'SAVED'
        $result.OwnedListNote | Should -Match 'could not save its list'
        $detail = (Get-TpmLaunchBoxDetailBlocks -Result $result | ForEach-Object { $_.Lines }) -join "`n"
        $detail | Should -Match 'could not save its list of games it looks after'
        ([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode('/LaunchBox/Game[ApplicationPath="..\UserProfiles\Alpha.xml"]') | Should -Not -BeNullOrEmpty
    }

    It 'adding games skips a game on the Ignore list and never deletes an entry LaunchBox already has for it' {
        # Mutation: take the Ignore list out of Invoke-LaunchBoxDirectWrite -> an ignored game is added to LaunchBox.
        $fx = New-OwnFixture
        Mock Get-TpmIgnoredGames { @('Alpha', 'Beta') }
        [void](Invoke-OwnAdd $fx)
        $games = @(([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectNodes('/LaunchBox/Game'))
        $games.Count | Should -Be 1
        $games[0].ID | Should -BeExactly 'user-1'
        Mock Get-TpmIgnoredGames { @('Beta') }
        $fx2 = New-OwnFixture
        [void](Invoke-OwnAdd $fx2)
        $paths = @(([xml][System.IO.File]::ReadAllText($fx2.Platform)).SelectNodes('/LaunchBox/Game') | ForEach-Object { [string]$_.ApplicationPath })
        $paths | Should -Contain '..\UserProfiles\Alpha.xml'
        @($paths | Where-Object { $_ -like '*Beta.xml' }).Count | Should -Be 1
    }

    It 'a preview of adding games writes no list' {
        $fx = New-OwnFixture
        $preview = Invoke-LaunchBoxDirectWrite -userProfilesDir $fx.Profiles -tpRoot $fx.Tp -lbRoot $fx.Root -platformNames @('TeknoParrot') -BackupRoot $fx.Backups -PlanOnly
        $preview.Reason | Should -BeExactly 'PREVIEW'
        Test-Path -LiteralPath (Get-TpmLaunchBoxOwnedPath -LbRoot $fx.Root -BackupRoot $fx.Backups) | Should -BeFalse
    }

    It 'choosing "new and games already added" fills in year and developer only on entries TeknoParrot Manager looks after, and a damaged list stops it' {
        # Mutation: skip the looked-after check on existing entries -> an entry the user imported with LaunchBox's own wizard gets details it did not ask for.
        $fx = New-OwnFixture
        $emulatorPath = Get-RelativePath $fx.Root (Join-Path $fx.Tp 'TeknoParrotUi.exe')
        [System.IO.File]::WriteAllText((Join-Path $fx.Root 'Data\Emulators.xml'), ('<LaunchBox><Emulator><ID>11111111-1111-1111-1111-111111111111</ID><Title>TeknoParrot</Title><ApplicationPath>{0}</ApplicationPath></Emulator></LaunchBox>' -f $emulatorPath))
        [System.IO.File]::WriteAllText($fx.Platform, '<LaunchBox><Game><ID>old-1</ID><Title>Alpha Game</Title><Platform>TeknoParrot</Platform><Emulator>11111111-1111-1111-1111-111111111111</Emulator><ApplicationPath>..\UserProfiles\Alpha.xml</ApplicationPath></Game></LaunchBox>')
        [void][System.IO.Directory]::CreateDirectory((Join-Path $fx.Tp 'Metadata'))
        [System.IO.File]::WriteAllText((Join-Path $fx.Tp 'Metadata\Alpha.json'), '{"game_name":"Alpha Game","platform":"SEGA Lindbergh Red","release_year":"2001"}')
        $write = { Invoke-LaunchBoxDirectWrite -userProfilesDir $fx.Profiles -tpRoot $fx.Tp -lbRoot $fx.Root -platformNames @('TeknoParrot') -BackupRoot $fx.Backups -IncludeExisting }
        $first = & $write
        $first.Outcome | Should -BeExactly 'SAVED' -Because ($first.Errors -join '; ')
        $old = ([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode('/LaunchBox/Game[ID="old-1"]')
        $old.SelectSingleNode('ReleaseDate') | Should -BeNullOrEmpty
        $old.SelectSingleNode('Developer') | Should -BeNullOrEmpty
        # Once the user lets TeknoParrot Manager look after it, the empty boxes are filled in.
        [void](Add-TpmLaunchBoxOwnedGames -LbRoot $fx.Root -BackupRoot $fx.Backups -Games @([pscustomobject]@{ Id = 'old-1'; Platform = 'TeknoParrot'; ProfileFile = 'Alpha.xml' }) -How 'Adopted')
        $second = & $write
        $second.Outcome | Should -BeExactly 'SAVED' -Because ($second.Errors -join '; ')
        $old = ([xml][System.IO.File]::ReadAllText($fx.Platform)).SelectSingleNode('/LaunchBox/Game[ID="old-1"]')
        $old.ReleaseDate | Should -BeExactly '2001-01-01'
        $old.Developer | Should -BeExactly 'Sega'
        # A damaged list stops the run before any change.
        [System.IO.File]::WriteAllText((Get-TpmLaunchBoxOwnedPath -LbRoot $fx.Root -BackupRoot $fx.Backups), 'broken')
        $hash = (Get-FileHash -LiteralPath $fx.Platform).Hash
        $bad = & $write
        $bad.Outcome | Should -BeExactly 'FAILED'
        ($bad.Errors -join ' ') | Should -Match 'could not be read'
        (Get-FileHash -LiteralPath $fx.Platform).Hash | Should -BeExactly $hash
    }
}

Describe 'Issue 426: what the support package keeps about the LaunchBox game list and the looked-after list' {
    BeforeEach {
        Mock Write-Log {}
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
    }

    It 'the LaunchBox facts say whether Metadata\LaunchBox.Metadata.db exists, with its size and date' {
        # Mutation: drop the probe line -> a tester whose game names do not match cannot be told whether the game list was there.
        $fx = New-OwnFixture
        $without = Get-TpmSupportSystemFacts -ScriptRoot $TestDrive -LaunchBoxRoot $fx.Root
        $without['LaunchBox'].GameDatabase.Exists | Should -BeFalse
        [void][System.IO.Directory]::CreateDirectory((Join-Path $fx.Root 'Metadata'))
        [System.IO.File]::WriteAllText((Join-Path $fx.Root 'Metadata\LaunchBox.Metadata.db'), '12345')
        $with = Get-TpmSupportSystemFacts -ScriptRoot $TestDrive -LaunchBoxRoot $fx.Root
        $with['LaunchBox'].GameDatabase.Exists | Should -BeTrue
        $with['LaunchBox'].GameDatabase.SizeBytes | Should -Be 5
        $with['LaunchBox'].GameDatabase.Modified | Should -Match '^\d{4}-\d\d-\d\dT'
        (@(Get-TpmSupportSystemFactLines -Facts $with) -join "`n") | Should -Match 'LaunchBox\.Metadata\.db\): found, 5 bytes'
        (@(Get-TpmSupportSystemFactLines -Facts $without) -join "`n") | Should -Match 'LaunchBox\.Metadata\.db\): not found'
    }

    It 'launchbox-owned.json lists the games without the list file path, and says so when there is no list' {
        $fx = New-OwnFixture
        $none = Get-TpmLaunchBoxOwnedSupportFacts -LbRoot $fx.Root
        $none.Found | Should -BeFalse
        [void](Invoke-OwnAdd $fx)
        Mock Get-TpmLaunchBoxBackupRoot { $fx.Backups }
        $facts = Get-TpmLaunchBoxOwnedSupportFacts -LbRoot $fx.Root
        $facts.Found | Should -BeTrue
        @($facts.Games).Count | Should -Be 1
        $facts.Games[0].ProfileFile | Should -BeExactly 'Alpha.xml'
        $facts.Games[0].How | Should -BeExactly 'Added'
        ($facts | ConvertTo-Json -Depth 5) | Should -Not -Match 'LaunchBoxOwned'
    }
}
