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
    $script:GsRepo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:GsRepo 'TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'Game support tests could not parse the production script.' }
    $file = Join-Path $TestDrive 'support-functions.ps1'
    [System.IO.File]::WriteAllText($file, (@($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $file
    # The recipes this release ships sit next to the loaded functions, so "built-in" means the real list.
    [void][System.IO.Directory]::CreateDirectory((Join-Path $TestDrive 'scripts'))
    Copy-Item -LiteralPath (Join-Path $script:GsRepo 'scripts\TpmRequiredPatchRecipes.json') -Destination (Join-Path $TestDrive 'scripts')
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
        param([string]$Fault = 'none', [string]$Id = 'new-game-fix', [string]$Profile = 'NewGameZ', [string]$ExeSha = ('A' * 64), [string]$BeforeSha = ('A' * 64), [string]$AfterSha = ('C' * 64), [string]$Zip = 'New Game Patch.zip', [int]$ZipSize = 1000, [string]$ZipSha = ('B' * 64))
        if ($Fault -eq 'builtin') { $Id = $script:GsBuiltInId }
        $url = if ($Fault -eq 'url') { 'https://example.invalid/patch.zip' } else { '' }
        $target = switch ($Fault) { 'dotdot' { '../outside.exe' } 'absolute' { 'C:/Windows/game.exe' } default { 'game.exe' } }
        $operation = if ($Fault -eq 'copyfolder') { '{"Type":"CopyFolder","DestinationRoot":"TeknoParrot","Destination":"x","Files":[]}' }
        else { ('{{"Type":"ReplaceFile","Target":"{0}","BeforeSha256":"{1}","AfterSha256":"{2}","Payload":"patched.bin","PayloadSha256":"{2}"}}' -f $target, $BeforeSha, $AfterSha) }
        return ('{{"Id":"{0}","ProfileId":"{1}","Executable":"game.exe","ExecutableSha256":"{2}","ExclusiveGroup":"","SourceUrl":"{3}","SourceRevision":"","SourceRole":"UserSelected","SourceSet":"{4}","SourceEntry":"patched.bin","SourceSize":{5},"SourceSha256":"{6}","Operations":[{7}]}}' -f $Id, $Profile, $ExeSha, $url, $Zip, $ZipSize, $ZipSha, $operation)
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
        Mock Write-Log { [void]$script:GsLog.Add([string]$msg) }
        Mock Write-Host { [void]$script:GsScreen.Add([string]$Object) }
        Mock Get-TpmResetRestoreLineWidth { 240 }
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
    ) {
        Set-GsServer -Support (New-GsSupport -Version 1 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
        $good = [System.IO.File]::ReadAllBytes((Join-Path $script:GsRoot 'game-support.json'))

        Set-GsServer -Support (New-GsSupport -Version 2 -Recipes (New-GsRecipe -Fault $Fault))
        $null = Invoke-GsStart

        Get-GsYellowCount | Should -Be 1
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
        [System.IO.File]::ReadAllBytes((Join-Path $script:GsRoot 'game-support.json')) | Should -Be $good
    }

    # Design test 14: a known kind with a wrong parameter is an owner mistake, so it is refused whole and never reaches a player.
    It 'refuses a file whose <Kind> step has <Problem> and keeps the good data in use' -ForEach @(
        @{ Kind = 'Developer'; Problem = 'both a name and Blank'; Params = '{"Name":"Acme","Blank":true}' }
        @{ Kind = 'Developer'; Problem = 'an unknown parameter'; Params = '{"Nam":"Acme"}' }
        @{ Kind = 'CompanionZips'; Problem = 'a ZIP name with a folder in it'; Params = '{"ZipNames":["sub/a.zip"]}' }
        @{ Kind = 'TwinProfiles'; Problem = 'no TwinOf'; Params = '{}' }
        @{ Kind = 'PackageMaker'; Problem = 'a web address as the maker'; Params = '{"Package":"TeknoNew","Maker":"see http://x.example"}' }
    ) {
        Set-GsServer -Support (New-GsSupport -Version 1 -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        Set-GsServer -Support (New-GsSupport -Version 2 -Steps ('{{"Target":"NewGameZ","Kind":"{0}","Params":{1}}}' -f $Kind, $Params))
        $null = Invoke-GsStart
        Get-GsYellowCount | Should -Be 1
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
    }

    # Design test 13 (first half): a kind this release does not know is skipped for that one game; everything else in the file is used and no warning shows.
    It 'skips a step of an unknown kind for that one game, uses the rest of the file and shows no warning' {
        $steps = '{"Target":"FutureGame","Kind":"FutureKind","Params":{"Foo":"bar","Count":3}},{"Target":"OtherGame","Kind":"Developer","Params":{"Name":"Acme"}}'
        Set-GsServer -Support (New-GsSupport -Version 1 -Steps $steps -PathLimits '{"Profile":"NewGameZ","Suggested":"NGZ"}')
        $null = Invoke-GsStart
        Get-GsYellowCount | Should -Be 0
        $script:TpmGameRulesSupportOverlay.Version | Should -Be 1
        $script:TpmGameRulesSupportOverlay.PathLimits.ContainsKey('NewGameZ') | Should -BeTrue
        @($script:GsLog | Where-Object { $_ -like '*does not know the step kind FutureKind*' }).Count | Should -Be 1
        $newer = 'This game needs a newer TeknoParrot Manager for one setup step. Update TPM to finish setting it up.'
        (Get-TpmGameRulesSupportNote -Code 'FutureGame') | Should -Be $newer
        (Get-TpmGameRulesSupportNote -Code 'OtherGame') | Should -Be ''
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

    # Design test 10: nobody who runs an older TPM, or no newer file yet, sees a change.
    It 'accepts the published game rules file in the newest release that is already out' -Skip:(-not $gsHasOld) {
        $oldText = (& git -C $script:GsRepo show ($gsOldTag + ':TeknoParrot-Manager.ps1') 2>$null) -join "`r`n"
        $oldAst = [System.Management.Automation.Language.Parser]::ParseInput($oldText, [ref]$null, [ref]$null)
        $validator = $oldAst.Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -ceq 'Test-TpmGameRulesDocument' }, $true)
        $validator | Should -Not -BeNullOrEmpty
        $oldFile = Join-Path $TestDrive 'old-validator.ps1'
        [System.IO.File]::WriteAllText($oldFile, $validator.Extent.Text, (New-Object System.Text.UTF8Encoding $false))
        $published = [System.IO.File]::ReadAllBytes((Join-Path $script:GsRepo 'game-data\TpmGameRules.json'))
        $verdict = & { . $oldFile; Test-TpmGameRulesDocument -DataBytes $published }
        $verdict.Valid | Should -BeTrue -Because $verdict.Error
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
