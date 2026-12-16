#Requires -Module Pester

# Game support data (TpmGameSupportV1, signed): a third data file that teaches TPM about a new TeknoParrot game without a new TPM release.
# Each test checks what the player sees or what happens to the player's files. Everything is synthetic and lives under TestDrive: made-up games, a TEST KEY PAIR
# that is generated at test time and thrown away (never the owner's key), a mocked network call, and fixture ZIP files made here. The product script is parsed and
# its functions are loaded; no top-level product code runs, and no TeknoParrot, LaunchBox, registry or user-profile data is read or written.
# What this CANNOT prove: that GitHub serves the files the way the mocked reply does, or how a real console paints the one yellow line.

# Discovery time: is the newest release that is already out (RC9.6) in this clone's history? Without it the old-install test is skipped, never faked.
$gsRepoRoot = Split-Path -Parent $PSScriptRoot
$gsOldTag = 'v1.0-RC9.6'
$gsHasOld = $false
try { $null = & git -C $gsRepoRoot cat-file -e ($gsOldTag + ':TeknoParrot-Manager.ps1') 2>$null; $gsHasOld = ($LASTEXITCODE -eq 0) } catch { $gsHasOld = $false }

BeforeAll {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:GsRepo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:GsOldTag = 'v1.0-RC9.6'   # a variable of the file's top level is not visible when the tests run, so the tag is set here
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:GsRepo 'TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Game support tests could not parse the production script.' }
    $file = Join-Path $TestDrive 'support-functions.ps1'
    [System.IO.File]::WriteAllText($file, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $file
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    . (Join-Path $script:GsRepo 'scripts\TpmRequiredPatchEngine.ps1')
    # The rows this release carries itself, taken from the product (the three tables the support rows add to).
    foreach ($name in 'RawThrillsPathLimits', 'FileVersionPins', 'GpuIncompatibleGames', 'LaunchBoxGameSkeletonFields', 'LaunchBoxGameIdentityFields') {
        $assignment = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].Left.VariablePath.UserPath -in @($name, ('script:' + $name)) }, $true))
        Set-Variable -Name $name -Scope Script -Value (& ([scriptblock]::Create($assignment[0].Right.Extent.Text)))
    }
    $script:EmulatorBiosRequirements = @{}
    # The recipes and third-party checks this release ships sit next to the loaded functions, so "built-in" means the real lists.
    [void][System.IO.Directory]::CreateDirectory((Join-Path $TestDrive 'scripts'))
    foreach ($shipped in 'TpmRequiredPatchRecipes.json', 'TpmThirdPartyChecks.json', 'TpmProgress.psm1') { Copy-Item -LiteralPath (Join-Path $script:GsRepo ('scripts\' + $shipped)) -Destination (Join-Path $TestDrive 'scripts') }
    $script:GsBuiltInId = [string](Get-Content -LiteralPath (Join-Path $script:GsRepo 'scripts\TpmRequiredPatchRecipes.json') -Raw | ConvertFrom-Json).Entries[0].Id

    $script:TpmGameRulesMaxBytes = 1048576
    $script:TpmGameRulesMaxSignatureBytes = 4096
    $script:TpmGameRulesTimeoutSec = 15
    $script:TpmGameRulesTypesMaxBytes = 65536
    $script:GsBase = 'https://raw.githubusercontent.com/Jumpstile/teknoparrot-manager/game-data-live/'
    # TEST KEY PAIR ONLY: generated here, never saved, never the owner's key.
    $script:GsKey = New-Object System.Security.Cryptography.RSACryptoServiceProvider(2048)
    $script:GsPublicXml = $script:GsKey.ToXmlString($false)

    # One support file as text. Each list is given as JSON text; a list left out is empty.
    function New-GsSupport {
        param([int]$Version = 1, [string]$PathLimits = '', [string]$Steps = '', [string]$Recipes = '', [string]$Notes = '', [string]$Pins = '', [string]$Gpu = '')
        return ('{{"Format":"TpmGameSupportV1","Version":{0},"PathLimits":[{1}],"FileVersionPins":[{2}],"GpuWarnings":[{3}],"ThirdPartyNotes":[{4}],"Recipes":[{5}],"Steps":[{6}]}}' -f $Version, $PathLimits, $Pins, $Gpu, $Notes, $Recipes, $Steps)
    }
    # One data recipe for a game this release has no recipe for. -Fault makes it a bad one. The hashes are made up unless the caller passes real ones.
    function New-GsRecipe {
        param([string]$Fault = 'none', [string]$Id = 'new-game-fix', [string]$Profile = 'NewGameZ', [string]$ExeSha = ('A' * 64), [string]$BeforeSha = ('A' * 64), [string]$AfterSha = ('C' * 64), [string]$Zip = 'New Game Patch.zip', [int]$ZipSize = 1000, [string]$ZipSha = ('B' * 64), [string]$Target = 'game.exe')
        if ($Fault -eq 'builtin') { $Id = $script:GsBuiltInId }
        $url = if ($Fault -eq 'url') { 'https://example.invalid/patch.zip' } else { '' }
        $target = switch ($Fault) { 'dotdot' { '../outside.exe' } 'absolute' { 'C:/Windows/game.exe' } default { $Target } }
        $operation = if ($Fault -eq 'copyfolder') { '{"Type":"CopyFolder","DestinationRoot":"TeknoParrot","Destination":"x","Files":[]}' }
        elseif ($Fault -eq 'futureop') { '{"Type":"FutureOp","Foo":"bar"}' }
        else { ('{{"Type":"ReplaceFile","Target":"{0}","BeforeSha256":"{1}","AfterSha256":"{2}","Payload":"patched.bin","PayloadSha256":"{2}"}}' -f $target, $BeforeSha, $AfterSha) }
        return ('{{"Id":"{0}","ProfileId":"{1}","Executable":"game.exe","ExecutableSha256":"{2}","ExclusiveGroup":"","SourceUrl":"{3}","SourceRevision":"","SourceRole":"UserSelected","SourceSet":"{4}","SourceEntry":"patched.bin","SourceSize":{5},"SourceSha256":"{6}","Operations":[{7}]}}' -f $Id, $Profile, $ExeSha, $url, $Zip, $ZipSize, $ZipSha, $operation)
    }
    # A bad support file (version 2) for the refusal test: a bad recipe, or a third-party note whose check path leaves the game folder.
    function New-GsBadFile {
        param([string]$Fault)
        if ($Fault -notlike 'note*') { return (New-GsSupport -Version 2 -Recipes (New-GsRecipe -Fault $Fault)) }
        $path = if ($Fault -eq 'notedotdot') { '../outside.dll' } else { 'C:/Windows/x.dll' }
        return (New-GsSupport -Version 2 -Notes ('{{"Profile":"NewNoteGame","Game":"G","Need":"N","Message":"M.","Checks":[{{"Path":"{0}"}}]}}' -f $path))
    }
    # What the mocked network serves: each file under its published name with a signature made by the test key.
    function Set-GsServer {
        param([string]$Rules = '', [string]$Support = '')
        $script:GsServer = @{}
        foreach ($pair in @(, @('TpmGameRules.json', $Rules)) + @(, @('TpmGameSupportV1.json', $Support))) {
            if (-not $pair[1]) { continue }
            $bytes = [System.Text.Encoding]::ASCII.GetBytes($pair[1])
            $script:GsServer[$pair[0]] = $bytes
            $script:GsServer[$pair[0] + '.sig'] = [System.Text.Encoding]::ASCII.GetBytes([System.Convert]::ToBase64String($script:GsKey.SignData($bytes, 'SHA256')))
        }
    }
    # One TPM start: the notice was shown before, so only the result lines are left.
    function Invoke-GsStart {
        [void][System.IO.Directory]::CreateDirectory($script:GsRoot)
        [System.IO.File]::WriteAllText((Join-Path $script:GsRoot 'notice-shown.txt'), 'shown')
        $script:GsScreen.Clear()
        return (Invoke-TpmGameRulesStartup -Enabled $true -Root $script:GsRoot -PublicKeyXml $script:GsPublicXml -BaseUrl $script:GsBase -BundledVersion 1)
    }
    function Get-GsYellowCount { return @($script:GsScreen | Where-Object { $_ -like '*could not be updated this time*' }).Count }
    # One registered game: a profile whose GamePath is a real file in a folder with a long name (longer than any path limit).
    function New-GsGame {
        param([string]$Code, [string]$Folder = '')
        $dir = Join-Path $TestDrive ('games\' + $(if ($Folder) { $Folder } else { $Code + '-' + ('x' * 90) }))
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'game.exe'), 'x')
        [void][System.IO.Directory]::CreateDirectory($script:GsProfiles)
        [System.IO.File]::WriteAllText((Join-Path $script:GsProfiles ($Code + '.xml')), ('<GameProfile><EmulatorType>Other</EmulatorType><GamePath>{0}</GamePath></GameProfile>' -f (Join-Path $dir 'game.exe')))
        return $dir
    }
    function New-GsGuideRow { param([string]$Code, [string]$Notes = '') return [pscustomobject]@{ profile_name = $Code; game_name = "Game $Code"; tp_loader = 'TeknoParrot'; status = 'Working'; notes = $Notes; general_issues = ''; variants = @() } }
    # A made-up registered game for the data recipe tests: its settings.dat is replaced from the exact ZIP in the source folder. Returns the folders, the hashes and the support file text.
    function New-GsPatchWorld {
        param([int]$Version = 1)
        $root = Join-Path $TestDrive ('patch-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $world = [pscustomobject]@{ Game = "$root\game"; Source = "$root\source"; Tp = "$root\tp"; Manager = "$root\manager"; Before = (Get-TpmPatchTextSha256 'original setting'); After = (Get-TpmPatchTextSha256 'patched setting'); Support = '' }
        foreach ($folder in $world.Game, $world.Source, "$($world.Tp)\GameProfiles", "$($world.Tp)\UserProfiles", "$($world.Manager)\owned\Temp", "$($world.Manager)\owned\Backups") { [void][System.IO.Directory]::CreateDirectory($folder) }
        [System.IO.File]::WriteAllText("$($world.Game)\game.exe", 'made-up game program')
        [System.IO.File]::WriteAllText("$($world.Game)\settings.dat", 'original setting')
        [System.IO.File]::WriteAllText("$($world.Tp)\TeknoParrotUi.exe", 'made-up TeknoParrot')
        [System.IO.File]::WriteAllText("$($world.Tp)\GameProfiles\GsPatchGame.xml", '<GameProfile />')
        [System.IO.File]::WriteAllText("$($world.Tp)\UserProfiles\GsPatchGame.xml", ('<GameProfile><GamePath>{0}\game.exe</GamePath></GameProfile>' -f $world.Game))
        $zip = [System.IO.Compression.ZipFile]::Open("$($world.Source)\New Game Patch.zip", [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            $stream = $zip.CreateEntry('patched.bin').Open()
            try { $bytes = [System.Text.Encoding]::UTF8.GetBytes('patched setting'); $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
        } finally { $zip.Dispose() }
        $world.Support = New-GsSupport -Version $Version -Recipes (New-GsRecipe -Id 'gs-patch-game-settings' -Profile 'GsPatchGame' -Target 'settings.dat' -ExeSha (Get-TpmPatchTextSha256 'made-up game program') -BeforeSha $world.Before -AfterSha $world.After -ZipSize 15 -ZipSha $world.After)
        return $world
    }
    # A made-up LaunchBox library with two registered games (Alpha and Beta) and no game list. Returns the folders and the platform file.
    function New-GsLaunchBox {
        $base = Join-Path $TestDrive ('lb-' + [guid]::NewGuid().ToString('N'))
        $lb = [pscustomobject]@{ Root = "$base\LaunchBox"; Profiles = "$base\UserProfiles"; Tp = "$base\TeknoParrot"; Backups = "$base\LaunchBoxBackups"; Platform = "$base\LaunchBox\Data\Platforms\TeknoParrot.xml" }
        foreach ($folder in "$($lb.Root)\Data\Platforms", $lb.Profiles, $lb.Tp) { [void][System.IO.Directory]::CreateDirectory($folder) }
        foreach ($file in 'Emulators', 'Platforms') { [System.IO.File]::WriteAllText("$($lb.Root)\Data\$file.xml", '<LaunchBox />') }
        foreach ($code in 'Alpha', 'Beta') {
            [System.IO.File]::WriteAllText("$base\$code.exe", 'x')
            [System.IO.File]::WriteAllText("$($lb.Profiles)\$code.xml", ('<GameProfile><GamePath>{0}\{1}.exe</GamePath></GameProfile>' -f $base, $code))
        }
        return $lb
    }
    # One visit to the Required game patches menu: the keys the player presses, then the folders the player picks, each in order. A prompt nobody planned for fails the test.
    function Invoke-GsPatchMenu {
        param($World, [string[]]$Keys, [string[]]$Folders = @())
        $script:GsKeys = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($key in $Keys) { $script:GsKeys.Enqueue($key) }
        $script:GsFolders = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($folder in $Folders) { $script:GsFolders.Enqueue($folder) }
        $script:TpmOwnedLayout = [pscustomobject]@{ Root = "$($World.Manager)\owned"; Temp = "$($World.Manager)\owned\Temp"; Backups = "$($World.Manager)\owned\Backups" }
        $script:gamesInstallFolder = $World.Game
        $script:GsScreen.Clear()
        $null = Invoke-TpmRequiredPatchMenu -TpRoot $World.Tp -UserProfilesDir "$($World.Tp)\UserProfiles" -ManagerRoot $World.Manager -ProgramRoot $script:GsRepo -MainSource '' -SupplementarySource ''
    }
}

Describe 'Game support data' {
    BeforeEach {
        $script:GsRoot = Join-Path $TestDrive ('rules-' + [guid]::NewGuid().ToString('N'))
        $script:TpmGameRulesOverlay = $null
        $script:TpmGameRulesTypesOverlay = $null
        $script:TpmGameRulesSupportOverlay = $null
        $script:GsLog = New-Object System.Collections.Generic.List[string]
        $script:GsScreen = New-Object System.Collections.Generic.List[string]
        $script:GsCalls = New-Object System.Collections.Generic.List[string]
        $script:GsProfiles = Join-Path $TestDrive ('profiles-' + [guid]::NewGuid().ToString('N'))
        $script:GsGuide = @()
        $script:GsVendor = ''
        Mock Write-Log { [void]$script:GsLog.Add([string]$msg) }
        Mock Read-TpmSavedGuideRows { $script:GsGuide }
        Mock Get-DetectedGpuVendor { [pscustomobject]@{ Vendor = $script:GsVendor } }
        Mock Write-Host { [void]$script:GsScreen.Add([string]$Object) }
        Mock Get-TpmResetRestoreLineWidth { 240 }
        Mock Read-HostSafe { $script:GsKeys.Dequeue() }
        Mock Read-PathWithBrowse { $script:GsFolders.Dequeue() }
        Mock Get-TpmHardwareEnvironmentEvidence { $null }
        Set-GsServer
        Mock Invoke-TpmGameRulesHttpRequest {
            $name = $Url.Substring($Url.LastIndexOf('/') + 1)
            [void]$script:GsCalls.Add($name)
            if (-not $script:GsServer.ContainsKey($name)) { return [pscustomobject]@{ Status = 404; Location = ''; Bytes = [byte[]]@() } }
            return [pscustomobject]@{ Status = 200; Location = ''; Bytes = $script:GsServer[$name] }
        }
    }

    # Design test 6: a bad file is refused whole. The player keeps the good data, nothing is saved over it, and one yellow line says so.
    It 'refuses a file with <Problem>, keeps the good data in use and says so once' -ForEach @(
        @{ Problem = 'a recipe that names a download address'; Fault = 'url' }
        @{ Problem = 'a recipe with a ".." path'; Fault = 'dotdot' }
        @{ Problem = 'a recipe with a drive path'; Fault = 'absolute' }
        @{ Problem = 'a recipe that copies a folder'; Fault = 'copyfolder' }
        @{ Problem = 'a recipe that reuses a built-in recipe Id'; Fault = 'builtin' }
        @{ Problem = 'a note whose check path leaves the game folder'; Fault = 'notedotdot' }
        @{ Problem = 'a note whose check path is a drive path'; Fault = 'noteabsolute' }
    ) {
        Set-GsServer -Support (New-GsSupport -Version 1 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
        $good = [System.IO.File]::ReadAllBytes((Join-Path $script:GsRoot 'game-support.json'))

        Set-GsServer -Support (New-GsBadFile -Fault $Fault)
        $null = Invoke-GsStart

        Get-GsYellowCount | Should -Be 1
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
        [System.IO.File]::ReadAllBytes((Join-Path $script:GsRoot 'game-support.json')) | Should -Be $good
    }

    # Design test 13 (first half): a kind or recipe operation this release does not know is skipped for that one game; everything else in the file is used and no warning shows.
    # This release knows no step kind, and a recipe operation it does not know is not offered, so that game gets the "needs a newer TPM" line and nothing is changed for the player.
    It 'skips a step and a recipe this release cannot use for their games only, uses the rest of the file and shows no warning' {
        $steps = '{"Target":"FutureGame","Kind":"FutureKind","Params":{"Foo":"bar","Count":3}}'
        Set-GsServer -Support (New-GsSupport -Version 1 -Steps $steps -Recipes ((New-GsRecipe -Profile 'RecipeGame' -Fault 'futureop') + ',' + (New-GsRecipe -Id 'known-fix' -Profile 'KnownOpGame')) -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        Get-GsYellowCount | Should -Be 0
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
        $script:TpmGameRulesSupportOverlay.PathLimits.ContainsKey('NewGameZ') | Should -BeTrue
        @($script:GsLog | Where-Object { $_ -like '*does not know the step kind FutureKind*' }).Count | Should -Be 1
        @($script:GsLog | Where-Object { $_ -like '*does not know the recipe operation FutureOp*' }).Count | Should -Be 1
        @($script:TpmGameRulesSupportOverlay.Recipes | ForEach-Object { [string]$_.ProfileId }) | Should -Be @('KnownOpGame')
        (Get-TpmGameRulesSupportNote -Code 'KnownOpGame') | Should -Be ''
        $newer = 'This game needs a newer TeknoParrot Manager for one setup step. Update TPM to finish setting it up.'
        (Get-TpmGameRulesSupportNote -Code 'FutureGame') | Should -Be $newer
        (Get-TpmGameRulesSupportNote -Code 'RecipeGame') | Should -Be $newer
        (Get-TpmGameRulesSupportNote -Code 'OtherGame') | Should -Be ''
        (Get-TpmGameRulesSupportNote -Code 'NewGameZ') | Should -Be ''
        $notes = New-TpmGameNotesReportText -SetupNotes @([pscustomobject]@{ Code = 'FutureGame'; GameName = 'Future Game' }, [pscustomobject]@{ Code = 'OtherGame'; GameName = 'Other Game' })
        ([regex]::Matches($notes, [regex]::Escape($newer))).Count | Should -Be 1
        $notes.IndexOf($newer) | Should -BeLessThan $notes.IndexOf('Game: OtherGame')
    }

    # Design test 9: the saved copy is checked again at every start.
    It 'ignores a saved copy that was changed by one byte and uses the built-in rules' {
        Set-GsServer -Support (New-GsSupport -Version 1 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        # One letter of one value changes: the file is still plain, valid JSON, so only the signature can catch it.
        $saved = Join-Path $script:GsRoot 'game-support.json'
        [System.IO.File]::WriteAllText($saved, ([System.IO.File]::ReadAllText($saved).Replace('"NGZ"', '"NGX"')), [System.Text.Encoding]::ASCII)
        Set-GsServer
        $script:TpmGameRulesSupportOverlay = $null
        $null = Invoke-GsStart
        $script:TpmGameRulesSupportOverlay | Should -BeNullOrEmpty
        Get-GsYellowCount | Should -Be 0
        @($script:GsLog | Where-Object { $_ -like '*saved copy (game-support) was ignored*' }).Count | Should -Be 1
    }

    It 'makes no request and uses no saved game support when the setting is off' {
        Set-GsServer -Support (New-GsSupport -Version 1 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        $script:GsCalls.Clear()
        $null = Invoke-TpmGameRulesStartup -Enabled $false -Root $script:GsRoot -PublicKeyXml $script:GsPublicXml -BaseUrl $script:GsBase -BundledVersion 1
        $script:GsCalls.Count | Should -Be 0
        $script:TpmGameRulesSupportOverlay | Should -BeNullOrEmpty
    }

    # Design test 1: a game this release has no row for gets the warning with the short name from the data, and a folder renamed to it is recognized.
    It 'warns about a long path for a game this release does not know, with the short folder name from the data' {
        Set-GsServer -Support (New-GsSupport -PathLimits '{"Profile":"NewRtGame","Suggested":"NRTG"}')
        $null = Invoke-GsStart
        $script:GsGuide = @(New-GsGuideRow -Code 'NewRtGame' -Notes 'This game has a 64-character path limit.')
        $null = New-GsGame -Code 'NewRtGame'
        $found = @((Get-CompatibilityWarnings -UserProfilesDir $script:GsProfiles).PathTooLong)
        $found.Count | Should -Be 1
        $found[0].Code | Should -Be 'NewRtGame'
        $found[0].Limit | Should -Be 64
        $found[0].Suggested | Should -Be 'NRTG'
        $extracted = Join-Path $TestDrive 'extracted'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $extracted 'NRTG'))
        (Get-StagingFolderMap -installFolder $extracted)['NewRtGame'] | Should -Be (Join-Path $extracted 'NRTG')
    }

    # Design test 2: a pinned file that is not the exact older one is flagged (never fixed); the right one shows nothing.
    It 'flags a file that is not the exact older version a new game needs, and nothing once it is right' {
        $dll = Join-Path (New-GsGame -Code 'NewPinGame') 'a.dll'
        [System.IO.File]::WriteAllText($dll, 'the older file')
        $older = Get-Crc32 -Path $dll
        Set-GsServer -Support (New-GsSupport -Pins ('{{"Profile":"NewPinGame","FileName":"a.dll","RequiredCrc":"{0}"}}' -f $older))
        $null = Invoke-GsStart
        [System.IO.File]::WriteAllText($dll, 'a newer file')
        $found = @((Get-CompatibilityWarnings -UserProfilesDir $script:GsProfiles).DllMismatch)
        $found.Count | Should -Be 1
        $found[0].FileName | Should -Be 'a.dll'
        $found[0].Required | Should -Be $older
        $found[0].Found | Should -Be (Get-Crc32 -Path $dll)
        [System.IO.File]::WriteAllText($dll, 'the older file')
        @((Get-CompatibilityWarnings -UserProfilesDir $script:GsProfiles).DllMismatch).Count | Should -Be 0
    }

    # Design test 3
    It 'warns that a new game does not work on the graphics card maker the data names, and only on that maker' {
        Set-GsServer -Support (New-GsSupport -Gpu '{"Profile":"NewGpuGame","Vendor":"Intel"}')
        $null = Invoke-GsStart
        $null = New-GsGame -Code 'NewGpuGame'
        $script:GsVendor = 'Intel'
        (@((Get-CompatibilityWarnings -UserProfilesDir $script:GsProfiles).GpuIncompatible) | ForEach-Object { $_.Code + '/' + $_.Vendor }) | Should -Be @('NewGpuGame/Intel')
        $script:GsVendor = 'AMD'
        @((Get-CompatibilityWarnings -UserProfilesDir $script:GsProfiles).GpuIncompatible).Count | Should -Be 0
    }

    # Design test 7: a built-in row is never replaced by a data row for the same game.
    It 'shows the built-in text for a game that has a built-in row and says in the log that the data row was not used' {
        Set-GsServer -Support (New-GsSupport -PathLimits '{"Profile":"BBHPro","Suggested":"ZZZ"}' -Pins '{"Profile":"BBCP","FileName":"other.dll","RequiredCrc":"DEADBEEF"}')
        $null = Invoke-GsStart
        $script:GsGuide = @(New-GsGuideRow -Code 'BBHPro' -Notes 'This game has a 64-character path limit.')
        $null = New-GsGame -Code 'BBHPro'
        $folder = New-GsGame -Code 'BBCP'
        [System.IO.File]::WriteAllText((Join-Path $folder 'iDmacDrv32.dll'), 'not the pinned file')
        [System.IO.File]::WriteAllText((Join-Path $folder 'other.dll'), 'x')
        $found = Get-CompatibilityWarnings -UserProfilesDir $script:GsProfiles
        @($found.PathTooLong)[0].Suggested | Should -Be 'BBHP'
        @($found.DllMismatch).Count | Should -Be 1
        @($found.DllMismatch)[0].FileName | Should -Be 'iDmacDrv32.dll'
        @($found.DllMismatch)[0].Required | Should -Be 'F1FF8CC9'
        @($script:GsLog | Where-Object { $_ -like '*was not used, because this release already has one*' }).Count | Should -Be 2
    }

    # Slice 3: a third-party note for a new game shows with the shipped ones; a shipped note is never replaced.
    It 'shows the note of a new game and looks for its file in the game folder, and keeps the shipped note of a shipped game' {
        $dataNote = '{"Profile":"NewNoteGame","Game":"New Note Game","Need":"A frame limiter","Message":"Set a frame limiter to 60 FPS. TeknoParrot Manager cannot see it.","Checks":[{"Path":"bin/limiter.dll"}]}'
        $shipped = '{"Profile":"AliensExtermination","Game":"Aliens","Need":"Other","Message":"The data text must not win.","Checks":[]}'
        Set-GsServer -Support (New-GsSupport -Notes ($dataNote + ',' + $shipped))
        $null = Invoke-GsStart
        $folder = New-GsGame -Code 'NewNoteGame'
        $lines = @(Get-TpmThirdPartyNoteLines -Code 'NewNoteGame' -UserProfilesDir $script:GsProfiles)
        $lines.Count | Should -Be 2
        $lines[0] | Should -Be 'Get this yourself: Set a frame limiter to 60 FPS. TeknoParrot Manager cannot see it.'
        $lines[1] | Should -Be 'TeknoParrot Manager looked in the game folder and did not find it. bin/limiter.dll is missing from the game folder.'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $folder 'bin'))
        [System.IO.File]::WriteAllText((Join-Path $folder 'bin\limiter.dll'), 'x')
        @(Get-TpmThirdPartyNoteLines -Code 'NewNoteGame' -UserProfilesDir $script:GsProfiles)[1] | Should -Be 'TeknoParrot Manager looked in the game folder and found it.'
        (@(Get-TpmThirdPartyNoteLines -Code 'AliensExtermination') -join "`n") | Should -Not -BeLike '*The data text must not win*'
        (@(Get-TpmThirdPartyNoteLines -Code 'AliensExtermination') -join "`n") | Should -BeLike 'Get this yourself: Get a frame limiter*'
    }

    # Design test 4: a recipe from the data for a new game is offered, applied from the exact ZIP, and Undo puts the original file back.
    It 'applies a recipe from the data for a new game from the exact ZIP, and Undo puts the original file back' {
        $world = New-GsPatchWorld
        Set-GsServer -Support $world.Support
        $null = Invoke-GsStart
        Invoke-GsPatchMenu -World $world -Keys 'A', 'Y', '' -Folders $world.Source
        (Get-FileHash -LiteralPath "$($world.Game)\settings.dat" -Algorithm SHA256).Hash | Should -Be $world.After -Because ('the player saw: ' + (($script:GsScreen | Select-Object -Last 40) -join ' | ') + ' ... the log said: ' + (($script:GsLog | Select-Object -Last 12) -join ' | '))
        ($script:GsScreen -join "`n") | Should -Match 'Installed'
        # The patch list was saved before the game was touched. A damaged copy is not trusted: Undo then uses the recipe the file still has.
        $saved = @(Get-ChildItem -LiteralPath (Join-Path $script:GsRoot 'recipes') -Filter '*.json')
        $saved.Count | Should -Be 1
        $savedText = [System.IO.File]::ReadAllText($saved[0].FullName)
        $savedText | Should -BeLike '*"Target":"settings.dat"*'
        [System.IO.File]::WriteAllText($saved[0].FullName, $savedText.Replace('"Target":"settings.dat"', '"Target":"other.dat"'))
        Invoke-GsPatchMenu -World $world -Keys 'U', '1', 'Y', '' -Folders $world.Game
        (Get-FileHash -LiteralPath "$($world.Game)\settings.dat" -Algorithm SHA256).Hash | Should -Be $world.Before
        $script:GsKeys.Count | Should -Be 0
        $script:GsFolders.Count | Should -Be 0
    }

    # Design test 5: a newer file that no longer has the recipe must not strand the player: Undo uses the recipe that was applied.
    It 'still undoes the recipe after a newer game support file has dropped it' {
        $world = New-GsPatchWorld
        Set-GsServer -Support $world.Support
        $null = Invoke-GsStart
        Invoke-GsPatchMenu -World $world -Keys 'A', 'Y', '' -Folders $world.Source
        (Get-FileHash -LiteralPath "$($world.Game)\settings.dat" -Algorithm SHA256).Hash | Should -Be $world.After
        Set-GsServer -Support (New-GsSupport -Version 2 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        @($script:TpmGameRulesSupportOverlay.Recipes).Count | Should -Be 0
        Invoke-GsPatchMenu -World $world -Keys 'U', '1', 'Y', '' -Folders $world.Game
        (Get-FileHash -LiteralPath "$($world.Game)\settings.dat" -Algorithm SHA256).Hash | Should -Be $world.Before
    }

    # Design test 14: a step of a known kind with a bad parameter is an owner mistake. The whole file is refused and the good data stays in use.
    It 'refuses a file whose <Kind> row has <Problem>, keeps the good data and says so once' -ForEach @(
        @{ Kind = 'CompanionZips'; Problem = 'a ZIP name that leaves the folder'; Params = '{"ZipNames":["../up.zip"]}' }
        @{ Kind = 'TwinProfiles'; Problem = 'a field it does not have'; Params = '{"TwinOf":"OldTwin","Extra":"x"}' }
        @{ Kind = 'Developer'; Problem = 'both a name and Blank'; Params = '{"Name":"A Studio","Blank":true}' }
        @{ Kind = 'PackageMaker'; Problem = 'a package that is not a plain folder name'; Params = '{"Package":"..","Maker":"A Maker"}' }
        @{ Kind = 'EmulatorFlags'; Problem = 'a flag set to false'; Params = '{"PackageFolders":false}' }
    ) {
        Set-GsServer -Support (New-GsSupport -Version 1 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        Set-GsServer -Support (New-GsSupport -Version 2 -Steps ('{{"Target":"BadRowGame","Kind":"{0}","Params":{1}}}' -f $Kind, $Params))
        $null = Invoke-GsStart
        Get-GsYellowCount | Should -Be 1
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
    }

    # Design test 15: one row of each of the five step kinds changes what the player sees for its own game.
    It 'uses one row of each step kind: extra ZIPs, a twin pair, a developer, a package maker and emulator flags' {
        $steps = @(
            '{"Target":"CzGame","Kind":"CompanionZips","Params":{"ZipNames":["mid.zip","aud.zip"]}}'
            '{"Target":"NewTwin","Kind":"TwinProfiles","Params":{"TwinOf":"OldTwin"}}'
            '{"Target":"LoneTwin","Kind":"TwinProfiles","Params":{"TwinOf":"NotInstalled"}}'
            '{"Target":"DevGame","Kind":"Developer","Params":{"Name":"Data Studio"}}'
            '{"Target":"BlankGame","Kind":"Developer","Params":{"Blank":true}}'
            '{"Target":"NamedGame","Kind":"Developer","Params":{"Name":"Data Studio"}}'
            '{"Target":"QuietNamed","Kind":"Developer","Params":{"Name":"Data Studio"}}'
            '{"Target":"TeknoNewPack","Kind":"PackageMaker","Params":{"Package":"TeknoNewPack","Maker":"New Maker"}}'
            '{"Target":"TeknoMCR","Kind":"PackageMaker","Params":{"Package":"TeknoMCR","Maker":"Wrong Maker"}}'
            '{"Target":"NewEmu","Kind":"EmulatorFlags","Params":{"PackageFolders":true}}'
            '{"Target":"NewEmu2","Kind":"EmulatorFlags","Params":{"StartupFilesOf":"BaseEmu"}}'
            '{"Target":"BaseEmu","Kind":"EmulatorFlags","Params":{"PackageFolders":true}}'
        ) -join ','
        Set-GsServer -Support (New-GsSupport -Steps $steps)
        $null = Invoke-GsStart
        Get-GsYellowCount | Should -Be 0
        @($script:GsLog | Where-Object { $_ -like '*does not know*' }).Count | Should -Be 0

        # CompanionZips: Library Health names the ZIPs that are not beside the game ZIP, and stops once they are.
        $folder = New-GsGame -Code 'CzGame'
        $index = Get-TpmGuideSetupIndex -Codes @('CzGame')
        $doc = Read-Xml (Join-Path $script:GsProfiles 'CzGame.xml')
        $reasons = @(Get-TpmGameReadinessReasons -Doc $doc -Code 'CzGame' -FileFound $true -PartnerZips $index.PartnerZips)
        ($reasons | ForEach-Object { $_.Code + ': ' + $_.Detail }) | Should -Be @('PartnerZipMissing: mid.zip, aud.zip')
        foreach ($name in 'mid.zip', 'aud.zip') { [System.IO.File]::WriteAllText((Join-Path $folder $name), '') }
        @(Get-TpmGameReadinessReasons -Doc $doc -Code 'CzGame' -FileFound $true -PartnerZips $index.PartnerZips).Count | Should -Be 0

        # TwinProfiles: the two installed profiles are one game; a row whose twin is not installed does nothing.
        $profiles = Join-Path $TestDrive ('twin-' + [guid]::NewGuid().ToString('N') + '\GameProfiles')
        [void][System.IO.Directory]::CreateDirectory($profiles)
        foreach ($code in 'NewTwin', 'OldTwin', 'LoneTwin') { [System.IO.File]::WriteAllText((Join-Path $profiles ($code + '.xml')), '<GameProfile><ExecutableName>game.exe</ExecutableName><EmulatorType>Other</EmulatorType></GameProfile>') }
        $table = Get-TpmTeknoChiTwinTable -GameProfilesDir $profiles
        @($table.Keys) | Should -Be @('NewTwin')
        @($table['NewTwin']) | Should -Be @('OldTwin')
        Test-TpmKnownTwinPair -CodeA 'OldTwin' -CodeB 'NewTwin' -GameProfilesDir $profiles | Should -BeTrue

        # Developer: the data name fills a game the list does not know, or a listed game whose developer the list leaves empty; the list's own developer wins over a name;
        # Blank keeps a developer the list gives out of LaunchBox; every other game keeps the list's.
        Mock Get-TpmGamesDbPick {
            $id = @{ 'Listed Game' = '7'; 'Quiet Game' = '8' }[[string]$Title]
            if ($id) { return [pscustomobject]@{ Kind = 'Exact'; Id = $id; Name = $Title; QueryName = $Title; Level = 1; Score = 1.0 } }
            return [pscustomobject]@{ Kind = 'None' }
        }
        Mock Get-TpmGamesDbQualifiedMap { @{} }
        $gamesIndex = [pscustomobject]@{ ById = @{
            '7' = [pscustomobject]@{ Id = '7'; Name = 'Listed Game'; Platform = 'Arcade'; Year = 1999; Developer = 'Hardware Maker Inc'; Publisher = '' }
            '8' = [pscustomobject]@{ Id = '8'; Name = 'Quiet Game'; Platform = 'Arcade'; Year = 1999; Developer = ''; Publisher = '' } }; ByName = @{} }
        $listed = { param($code, $title) (Resolve-TpmGameMatch -Index $gamesIndex -Subject (New-TpmMatchSubject -Code $code -MetadataName $title)).Facts.Developer }
        (& $listed 'PlainGame' 'Listed Game') | Should -Be 'Hardware Maker Inc'
        (& $listed 'NamedGame' 'Listed Game') | Should -Be 'Hardware Maker Inc'
        (& $listed 'QuietNamed' 'Quiet Game') | Should -Be 'Data Studio'
        (& $listed 'BlankGame' 'Listed Game') | Should -Be ''
        (Resolve-TpmGameMatch -Index $gamesIndex -Subject (New-TpmMatchSubject -MetadataName 'Unlisted Game')).Facts.Developer | Should -Be ''   # no profile code: no row is meant for it
        (Resolve-TpmGameMatch -Index $gamesIndex -Subject (New-TpmMatchSubject -Code 'DevGame' -MetadataName 'Unlisted Game')).Facts.Developer | Should -Be 'Data Studio'

        # PackageMaker: a new add-on package gets its maker; the maker this release already knows for TeknoMCR is not replaced.
        Get-TpmMatchMaker -Text 'TeknoNewPack Some Board' | Should -Be 'New Maker'
        Get-TpmMatchMaker -Text 'TeknoMCR Bally Board' | Should -Be 'Bally Midway'

        # EmulatorFlags: a new type's games name their own add-on folder; another new type uses a type's startup files; a row that already names startup files is never changed by data.
        # The built-in table itself is left as it was.
        $script:EmulatorBiosRequirements = @{
            NewEmu = @{ EmulatorFolders = @('NewEmu'); NewEmulator = $true }; NewEmu2 = @{ EmulatorFolders = @('NewEmu2'); NewEmulator = $true }
            BaseEmu = @{ EmulatorFolders = @('BaseEmu'); Files = @(@{ Name = 'start.bin'; RelativeDir = '' }) }
        }
        $rows = Get-TpmPrerequisiteTable
        $rows['NewEmu'].Contains('PackageFolders') | Should -BeTrue
        @($rows['NewEmu2']['FilesFolders']) | Should -Be @('BaseEmu')
        @($rows['NewEmu2']['EmulatorFolders']) | Should -Be @('NewEmu2')
        $rows['BaseEmu'].Contains('StartupFilesOf') | Should -BeFalse
        $rows['BaseEmu'].Contains('PackageFolders') | Should -BeFalse
        $script:EmulatorBiosRequirements['NewEmu'].Contains('PackageFolders') | Should -BeFalse
        $script:EmulatorBiosRequirements = @{}
    }

    # Design test 15 (Developer, no game list): the row also counts when LaunchBox has no game list in use. Both games are added; only the one with a row gets a developer.
    It 'gives a new game the developer its row names when no LaunchBox game list is used, and no other game' {
        Mock Test-LaunchBoxRunning { $false }
        Mock Wait-TpmForProcessClose { $true }
        Mock Write-TpmCompactExtractionProgress {}
        Set-GsServer -Support (New-GsSupport -Steps '{"Target":"Alpha","Kind":"Developer","Params":{"Name":"Data Studio"}}')
        $null = Invoke-GsStart
        $lb = New-GsLaunchBox
        (Invoke-LaunchBoxDirectWrite -userProfilesDir $lb.Profiles -tpRoot $lb.Tp -lbRoot $lb.Root -platformNames @('TeknoParrot') -BackupRoot $lb.Backups).Outcome | Should -BeExactly 'SAVED'
        $games = @(([xml][System.IO.File]::ReadAllText($lb.Platform)).LaunchBox.Game | Sort-Object ApplicationPath)
        ($games | ForEach-Object { '{0}={1}' -f $_.ApplicationPath, $_.Developer }) | Should -Be @('..\UserProfiles\Alpha.xml=Data Studio', '..\UserProfiles\Beta.xml=')
    }

    # Design test 8: support is the default. A game with no row and no recipe needs nothing from the data.
    It 'says "Nothing extra needed" for a new game that has no row and no recipe, even when the file has rows for other games' {
        Set-GsServer -Support (New-GsSupport -PathLimits '{"Profile":"NewRtGame","Suggested":"NRTG"}' -Steps '{"Target":"OtherGame","Kind":"Developer","Params":{"Name":"Acme"}}')
        $null = Invoke-GsStart
        $script:GsGuide = @(New-GsGuideRow -Code 'BrandNewGame')
        $notes = New-TpmGameNotesReportText -SetupNotes @([pscustomobject]@{ Code = 'BrandNewGame'; GameName = 'Brand New Game'; SetupExe = ''; Notes = '' })
        $notes | Should -Match 'Nothing extra needed\. TPM adds this game to LaunchBox\. There are no extra setup steps for it in the guide\.'
        $notes | Should -Not -Match 'newer TeknoParrot Manager'
    }

    # Design test 10: nobody who runs an older TPM, or no newer file yet, sees a change.
    It 'accepts the published game rules file in the newest release that is already out' -Skip:(-not $gsHasOld) {
        $oldText = (& git -C $script:GsRepo show ($script:GsOldTag + ':TeknoParrot-Manager.ps1') 2>$null) -join "`r`n"
        $oldText | Should -Not -BeLike '*Get-TpmGameRulesSupportSpec*' -Because 'this must be the text of the release that is already out'
        $oldAst = [System.Management.Automation.Language.Parser]::ParseInput($oldText, [ref]$null, [ref]$null)
        $validator = $oldAst.Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -ceq 'Test-TpmGameRulesDocument' }, $true)
        $validator | Should -Not -BeNullOrEmpty
        $oldFile = Join-Path $TestDrive 'old-validator.ps1'
        [System.IO.File]::WriteAllText($oldFile, $validator.Extent.Text, (New-Object System.Text.UTF8Encoding $false))
        $published = [System.IO.File]::ReadAllBytes((Join-Path $script:GsRepo 'game-data\TpmGameRules.json'))
        $verdict = & { . $oldFile; Test-TpmGameRulesDocument -DataBytes $published }
        $verdict.Valid | Should -BeTrue -Because $verdict.Error
    }

    # The runbook is the one written way to add a game, so what it names must still be there, and the two lines it quotes must still be what TPM says.
    It 'names only scripts, documents, tests and workflow files that exist, and quotes the two lines TPM shows' {
        $runbook = [System.IO.File]::ReadAllText((Join-Path $script:GsRepo 'docs\ADDING-NEW-GAMES.md'))
        $names = @([regex]::Matches($runbook, '(?:scripts|docs|Tests|\.github\\workflows)\\[A-Za-z0-9._-]+\.[A-Za-z0-9]+') | ForEach-Object { $_.Value } | Sort-Object -Unique)
        $names.Count | Should -BeGreaterThan 7 -Because 'the pattern must really find the names in the runbook'
        foreach ($name in $names) { Test-Path -LiteralPath (Join-Path $script:GsRepo $name) -PathType Leaf | Should -BeTrue -Because ($name + ' is named in docs\ADDING-NEW-GAMES.md') }
        $product = [System.IO.File]::ReadAllText((Join-Path $script:GsRepo 'TeknoParrot-Manager.ps1'))
        foreach ($shown in 'This game needs a newer TeknoParrot Manager for one setup step. Update TPM to finish setting it up.', 'The game rules could not be updated this time.') {
            $runbook | Should -BeLike "*$shown*"
            $product | Should -BeLike "*$shown*"
        }
    }

    It 'stays quiet when no game support file is published yet, and still uses the game rules file' {
        Set-GsServer -Rules '{"Format":"TpmGameRulesV1","Version":2,"Games":[{"Profile":"Alpha","Disposition":"guided","Reason":"Old file still works."}],"GpuWarnings":[]}'
        $result = Invoke-GsStart
        $result.Outcome | Should -Be 'Updated'
        (Get-TpmGameRuleNote -Code 'Alpha') | Should -Be 'Game rules (version 2): Old file still works.'
        Get-GsYellowCount | Should -Be 0
        $script:TpmGameRulesSupportOverlay | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $script:GsRoot 'game-support.json') | Should -BeFalse
        @($script:GsLog | Where-Object { $_ -like '*no game support update has been published*' }).Count | Should -Be 1
    }
}
