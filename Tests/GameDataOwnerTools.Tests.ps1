#Requires -Module Pester

# Owner tools for the game data files: scripts\New-TpmGameDataFile.ps1 (builds the file), scripts\Sign-TpmGameData.ps1 (signs and checks it) and
# scripts\Test-TpmGameDataIsNewer.ps1 (the publish workflow's version check).
# Everything here is synthetic and lives under $TestDrive: made-up decisions and rules, TEST KEY PAIRS generated at test time and thrown away
# (never the owner's key), and a local folder that plays the part of the remote. Nothing is signed for real or published.
# What this CANNOT prove: how GitHub runs the publish workflow.

BeforeAll {
    $script:repoRoot = Split-Path -Parent $PSScriptRoot
    # The rules the owner tools take from the production script, without running it (the same list scripts\Import-TpmGameRulesChecks.ps1 loads).
    $script:gdCheckNames = @('Test-TpmGameRulesSignature', 'Test-TpmGameRulesDocument', 'Test-TpmGameRulesTypesDocument', 'Test-TpmPlainFolderName',
        'Test-TpmGameRulesSupportDocument', 'Get-TpmGameRulesSupportSpec', 'Get-TpmGameRulesSupportProblem', 'Get-TpmGameRulesBuiltInRecipes', 'Test-TpmGameRulesShape', 'Test-TpmGameRulesLeaf')
    # Is the newest release that is already out (RC9.6) in this clone's history? Without it the old-release check is skipped, never faked.
    $script:gdOldTag = 'v1.0-RC9.6'
    $null = & git -C $script:repoRoot cat-file -e ($script:gdOldTag + ':TeknoParrot-Manager.ps1') 2>$null
    $script:gdHasOld = ($LASTEXITCODE -eq 0)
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
        [System.IO.File]::WriteAllText($script:decisions, '{"Profiles":[{"Profile":"Alpha","Disposition":"guided","Reason":"New reason.","Hand":true},{"Profile":"Beta","Disposition":"guided","Reason":"Brand new.","Hand":true}],"Graphics":[]}')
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

Describe 'New-TpmGameDataFile writes a game support file that TeknoParrot Manager accepts, and writes nothing while a row needs owner input' {
    BeforeAll {
        $tokens = $null; $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:repoRoot 'TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw 'Owner tool tests could not parse the production script.' }
        $wanted = $script:gdCheckNames
        . ([scriptblock]::Create((@($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in $wanted }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n")))
        $script:TpmGameRulesMaxBytes = 1048576
        $script:generator = Join-Path $script:repoRoot 'scripts\New-TpmGameDataFile.ps1'
        # One row of each list, all finished. The recipe is for a game this release has no recipe for; the step is a kind no release knows yet.
        function New-GenRows {
            param([string]$Suggested = 'NRTG', [string]$RecipeId = 'new-game-fix')
            $recipe = '{"Id":"' + $RecipeId + '","ProfileId":"NewGameZ","Executable":"game.exe","ExecutableSha256":"' + ('A' * 64) + '","ExclusiveGroup":"","SourceUrl":"","SourceRevision":"","SourceRole":"UserSelected","SourceSet":"New Game Patch.zip","SourceEntry":"patched.bin","SourceSize":1000,"SourceSha256":"' + ('B' * 64) + '","Operations":[{"Type":"ReplaceFile","Target":"game.exe","BeforeSha256":"' + ('A' * 64) + '","AfterSha256":"' + ('C' * 64) + '","Payload":"patched.bin","PayloadSha256":"' + ('C' * 64) + '"}]}'
            return ('{{"PathLimits":[{{"Profile":"NewRtGame","Suggested":"{0}"}}],"FileVersionPins":[{{"Profile":"NewPinGame","FileName":"a.dll","RequiredCrc":"0A1B2C3D"}}],"GpuWarnings":[{{"Profile":"NewGpuGame","Vendor":"Intel"}}],"ThirdPartyNotes":[{{"Profile":"NewNoteGame","Game":"New Note Game","Need":"A frame limiter","Message":"Set a frame limiter to 60 FPS.","Checks":[{{"Path":"bin/limiter.dll"}}]}}],"Recipes":[{1}],"Steps":[{{"Target":"NewGameZ","Kind":"FutureKind","Params":{{"Foo":"bar"}}}}],"Marks":[]}}' -f $Suggested, $recipe)
        }
    }
    BeforeEach {
        $folder = Join-Path $TestDrive ('gen-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($folder)
        $script:genDecisions = Join-Path $folder 'decisions.json'
        $script:genRules = Join-Path $folder 'TpmGameRules.json'
        $script:genRows = Join-Path $folder 'rows.json'
        $script:genSupport = Join-Path $folder 'TpmGameSupportV1.json'
        [System.IO.File]::WriteAllText($script:genDecisions, '{"Profiles":[{"Profile":"Alpha","Disposition":"guided","Reason":"A reason.","Hand":true}],"Graphics":[]}')
        # A plain variable, not $script:, because the mock runs while the script under test is the current script scope.
        $genSaid = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$genSaid.Add([string]$Object) }
    }

    It 'writes both files, the support file passes the checks TeknoParrot Manager runs, and the rules file still passes the last release that is out' {
        # Who loses: the owner, who signs and publishes a file that every player's TeknoParrot Manager then refuses, or an old release that stops taking the rules file.
        [System.IO.File]::WriteAllText($script:genRows, (New-GenRows))

        & $script:generator -Version 3 -DecisionsPath $script:genDecisions -OutputPath $script:genRules -SupportRowsPath $script:genRows

        $verdict = Test-TpmGameRulesSupportDocument -DataBytes ([System.IO.File]::ReadAllBytes($script:genSupport)) -ProgramRoot $script:repoRoot
        $verdict.Valid | Should -BeTrue -Because $verdict.Error
        $verdict.Document.Version | Should -Be 3
        @($genSaid | Where-Object { $_ -like 'Wrote *TpmGameSupportV1.json: version 3, 1 PathLimits, 1 FileVersionPins, 1 GpuWarnings, 1 ThirdPartyNotes, 1 Recipes, 1 Steps.' }).Count | Should -Be 1
        $genSaid | Should -Contain '  Steps NewGameZ/FutureKind: no TPM release knows this kind yet (TPM release required)'
        if ($script:gdHasOld) {
            $oldText = (& git -C $script:repoRoot show ($script:gdOldTag + ':TeknoParrot-Manager.ps1') 2>$null) -join "`r`n"
            $oldText | Should -Not -BeLike '*Get-TpmGameRulesSupportSpec*' -Because 'this must be the text of the release that is already out'
            $oldValidator = [System.Management.Automation.Language.Parser]::ParseInput($oldText, [ref]$null, [ref]$null).Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -ceq 'Test-TpmGameRulesDocument' }, $true)
            $oldFile = Join-Path $TestDrive 'old-validator.ps1'
            [System.IO.File]::WriteAllText($oldFile, $oldValidator.Extent.Text, (New-Object System.Text.UTF8Encoding $false))
            $oldVerdict = & { . $oldFile; Test-TpmGameRulesDocument -DataBytes ([System.IO.File]::ReadAllBytes($script:genRules)) }
            $oldVerdict.Valid | Should -BeTrue -Because $oldVerdict.Error
        }
    }

    It 'writes no game support file, and leaves the old one alone, while a row is unfinished, and writes it once the row is fixed' {
        # Who loses: the owner who signs a file with a blank short folder name; players would never get it, or would get a wrong name.
        # Mutation: write the support file before the needs-owner-input check -> the old file is replaced by a file that must not be signed.
        [System.IO.File]::WriteAllText($script:genRows, (New-GenRows -Suggested ''))
        [System.IO.File]::WriteAllText($script:genSupport, 'the support file that is published now')

        { & $script:generator -Version 3 -DecisionsPath $script:genDecisions -OutputPath $script:genRules -SupportRowsPath $script:genRows } | Should -Throw '*1 thing(s) need owner input*'

        $genSaid | Should -Contain 'needs owner input: PathLimits[0].Suggested is not valid.'
        [System.IO.File]::ReadAllText($script:genSupport) | Should -Be 'the support file that is published now'
        [System.IO.File]::WriteAllText($script:genRows, (New-GenRows -Suggested 'NRTG'))

        & $script:generator -Version 3 -DecisionsPath $script:genDecisions -OutputPath $script:genRules -SupportRowsPath $script:genRows

        (Test-TpmGameRulesSupportDocument -DataBytes ([System.IO.File]::ReadAllBytes($script:genSupport)) -ProgramRoot $script:repoRoot).Valid | Should -BeTrue

        # A recipe for a game this release already has a recipe for is a problem in the whole file, not in one row: it is refused too, and the file that was just written stays.
        $written = [System.IO.File]::ReadAllBytes($script:genSupport)
        $builtInId = [string]((Get-Content -LiteralPath (Join-Path $script:repoRoot 'scripts\TpmRequiredPatchRecipes.json') -Raw | ConvertFrom-Json).Entries[0].Id)
        [System.IO.File]::WriteAllText($script:genRows, (New-GenRows -RecipeId $builtInId))
        { & $script:generator -Version 4 -DecisionsPath $script:genDecisions -OutputPath $script:genRules -SupportRowsPath $script:genRows } | Should -Throw '*need owner input*'
        @($genSaid | Where-Object { $_ -like 'needs owner input: Recipe * is for a game that already has a built-in recipe.' }).Count | Should -Be 1
        [System.IO.File]::ReadAllBytes($script:genSupport) | Should -Be $written
    }
}

Describe 'Sign-TpmGameData never replaces a signature that works with one that failed a check' {
    BeforeAll {
        # The signer takes the strict checking functions and the built-in public key from a manager script. The stub made here holds the real
        # functions and a TEST public key, so the owner's real key is never involved.
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:repoRoot 'TeknoParrot-Manager.ps1'), [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw 'Owner tool tests could not parse the production script.' }
        $wanted = $script:gdCheckNames
        $script:signerFunctions = (@($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in $wanted }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n")
        $script:signer = Join-Path $script:repoRoot 'scripts\Sign-TpmGameData.ps1'
        $makeKey = { $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider(2048); try { [pscustomobject]@{ Private = $rsa.ToXmlString($true); Public = $rsa.ToXmlString($false) } } finally { $rsa.Dispose() } }
        $script:keyA = & $makeKey
        $script:keyB = & $makeKey

        # A folder with the data file's place, a manager stub that has the given built-in public key, and both test private keys.
        function New-SignerCase {
            param([string]$BuiltInPublicXml)
            $folder = Join-Path $TestDrive ('sign-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            [void][System.IO.Directory]::CreateDirectory($folder)
            $stub = Join-Path $folder 'manager-stub.ps1'
            [System.IO.File]::WriteAllText($stub, ($script:signerFunctions + "`r`n`$TpmGameRulesMaxBytes = 1048576`r`n`$TpmGameRulesTypesMaxBytes = 65536`r`n`$TpmGameRulesPublicKeyXml = '" + $BuiltInPublicXml + "'`r`n"), (New-Object System.Text.UTF8Encoding $false))
            [System.IO.File]::WriteAllText((Join-Path $folder 'key-a.xml'), $script:keyA.Private)
            [System.IO.File]::WriteAllText((Join-Path $folder 'key-b.xml'), $script:keyB.Private)
            return [pscustomobject]@{ Folder = $folder; Stub = $stub; Data = (Join-Path $folder 'TpmGameRules.json'); Sig = (Join-Path $folder 'TpmGameRules.json.sig'); KeyA = (Join-Path $folder 'key-a.xml'); KeyB = (Join-Path $folder 'key-b.xml') }
        }
        function Write-RulesData {
            param([string]$Path, [int]$Version)
            [System.IO.File]::WriteAllBytes($Path, [System.Text.Encoding]::ASCII.GetBytes(('{{"Format":"TpmGameRulesV1","Version":{0},"Games":[{{"Profile":"Alpha","Disposition":"not-supported","Reason":"Broken on purpose for the test."}}],"GpuWarnings":[{{"Profile":"Alpha","Vendor":"NVIDIA"}}]}}' -f $Version)))
        }
        function Write-SupportData {
            param([string]$Path, [string]$Suggested)
            [System.IO.File]::WriteAllBytes($Path, [System.Text.Encoding]::ASCII.GetBytes(('{{"Format":"TpmGameSupportV1","Version":2,"PathLimits":[{{"Profile":"NewRtGame","Suggested":"{0}"}}],"FileVersionPins":[],"GpuWarnings":[],"ThirdPartyNotes":[],"Recipes":[],"Steps":[]}}' -f $Suggested)))
        }
        function Invoke-Signer {
            param($Case, [string]$KeyPath)
            & $script:signer -DataPath $Case.Data -PrivateKeyPath $KeyPath -ManagerScriptPath $Case.Stub
        }
    }
    BeforeEach {
        # A plain variable, not $script:, because the mocks run while the signer script is the current script scope.
        $signerSaid = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$signerSaid.Add([string]$Object) }
        Mock Write-Warning {}
    }

    It 'keeps the signature that works, byte for byte, when the new key is not the built-in key, and does not say "Signed"' {
        # Who loses: the owner who signs again with the wrong key (after a key change): the old .sig that worked is replaced and the pair no longer verifies.
        # Mutation: write the signature next to the data before the built-in key check (the old order).
        $case = New-SignerCase -BuiltInPublicXml $script:keyA.Public
        Write-RulesData -Path $case.Data -Version 2
        Invoke-Signer $case $case.KeyA
        $worked = [System.IO.File]::ReadAllBytes($case.Sig)
        $signerSaid.Clear()

        { Invoke-Signer $case $case.KeyB } | Should -Throw '*does not match the public key built into TeknoParrot Manager*'

        [System.IO.File]::ReadAllBytes($case.Sig) | Should -Be $worked
        @($signerSaid | Where-Object { $_ -like 'Signed version*' }) | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $case.Folder -Filter '*.tmp' -Force) | Should -BeNullOrEmpty
    }

    It 'creates no signature file when the new key is not the built-in key and there was none' {
        $case = New-SignerCase -BuiltInPublicXml $script:keyA.Public
        Write-RulesData -Path $case.Data -Version 2

        { Invoke-Signer $case $case.KeyB } | Should -Throw '*does not match the public key built into TeknoParrot Manager*'

        Test-Path -LiteralPath $case.Sig | Should -BeFalse
        @(Get-ChildItem -LiteralPath $case.Folder -Filter '*.tmp' -Force) | Should -BeNullOrEmpty
    }

    It 'replaces the old signature with a new one that verifies when the key is the built-in key' {
        $case = New-SignerCase -BuiltInPublicXml $script:keyA.Public
        Write-RulesData -Path $case.Data -Version 2
        Invoke-Signer $case $case.KeyA
        $first = [System.IO.File]::ReadAllBytes($case.Sig)
        Write-RulesData -Path $case.Data -Version 3
        $signerSaid.Clear()

        Invoke-Signer $case $case.KeyA

        [System.IO.File]::ReadAllBytes($case.Sig) | Should -Not -Be $first
        $signerSaid | Should -Contain 'The signature matches the public key built into TeknoParrot Manager.'
        $signerSaid.Clear()
        & $script:signer -DataPath $case.Data -Verify -ManagerScriptPath $case.Stub
        @($signerSaid | Where-Object { $_ -like 'OK: version 3, signature matches*' }).Count | Should -Be 1
        @(Get-ChildItem -LiteralPath $case.Folder -Filter '*.tmp' -Force) | Should -BeNullOrEmpty
    }

    It 'signs a game support file with the same strict check, and refuses one that TeknoParrot Manager would reject' {
        # Who loses: the owner who signs a support file the signer never checked; every player's TeknoParrot Manager would then refuse it.
        # Mutation: check every file with the rules-file check -> the first (bad) file is refused for the wrong reason, or a good support file is refused.
        $case = New-SignerCase -BuiltInPublicXml $script:keyA.Public
        Write-SupportData -Path $case.Data -Suggested 'FOLDERNAMETOOLONG'

        { Invoke-Signer $case $case.KeyA } | Should -Throw '*would be rejected by TeknoParrot Manager*Suggested*'
        Test-Path -LiteralPath $case.Sig | Should -BeFalse

        Write-SupportData -Path $case.Data -Suggested 'NRTG'
        Invoke-Signer $case $case.KeyA
        $signerSaid.Clear()
        & $script:signer -DataPath $case.Data -Verify -ManagerScriptPath $case.Stub
        @($signerSaid | Where-Object { $_ -like 'OK: version 2, signature matches*' }).Count | Should -Be 1
    }

    It 'still signs when no public key is built in yet, and shows the public key to paste in' {
        $case = New-SignerCase -BuiltInPublicXml ''
        Write-RulesData -Path $case.Data -Version 2

        Invoke-Signer $case $case.KeyA

        Test-Path -LiteralPath $case.Sig | Should -BeTrue
        $signerSaid | Should -Contain $script:keyA.Public
        Should -Invoke Write-Warning -Times 1 -Exactly
    }
}

Describe 'Test-TpmGameDataIsNewer refuses game data that is not newer than what is published' -Skip:(-not (Get-Command git -ErrorAction SilentlyContinue)) {
    BeforeAll {
        $script:newerScript = Join-Path $script:repoRoot 'scripts\Test-TpmGameDataIsNewer.ps1'

        # Git can warn on stderr and still succeed, so only the exit code counts. The folder is the first argument.
        function Invoke-TestGit {
            param([string]$Folder)
            $ErrorActionPreference = 'Continue'
            $PSNativeCommandUseErrorActionPreference = $false
            & git -C $Folder -c user.name=Tester -c user.email=tester@example.invalid @args 2>$null
            if ($LASTEXITCODE -ne 0) { throw ('Test git {0} failed with exit code {1}' -f ($args -join ' '), $LASTEXITCODE) }
        }
        # A local folder plays the part of GitHub: a bare repository that has the live branch when Published (file name -> text) is given.
        function New-PublishedRemote {
            param([hashtable]$Published = @{})
            $root = Join-Path $TestDrive ('remote-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            $bare = Join-Path $root 'live.git'
            [void][System.IO.Directory]::CreateDirectory($bare)
            Invoke-TestGit $bare init --bare -q
            if ($Published.Count -gt 0) {
                $seed = Join-Path $root 'seed'
                [void][System.IO.Directory]::CreateDirectory($seed)
                Invoke-TestGit $seed init -q
                foreach ($name in $Published.Keys) { [System.IO.File]::WriteAllBytes((Join-Path $seed $name), [System.Text.Encoding]::ASCII.GetBytes([string]$Published[$name])) }
                Invoke-TestGit $seed add -A
                Invoke-TestGit $seed commit -q -m published
                Invoke-TestGit $seed push -q $bare 'HEAD:refs/heads/game-data-live'
            }
            return $bare
        }
        # The checkout the workflow runs in: a repository that holds the file to publish. Returns the path of that file.
        function New-PublishCheckout {
            param([string]$Text, [string]$Name = 'TpmGameRules.json')
            $folder = Join-Path $TestDrive ('checkout-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            [void][System.IO.Directory]::CreateDirectory($folder)
            Invoke-TestGit $folder init -q
            $path = Join-Path $folder $Name
            [System.IO.File]::WriteAllBytes($path, [System.Text.Encoding]::ASCII.GetBytes($Text))
            return $path
        }
        function Invoke-IsNewer {
            param([string]$DataPath, [string]$Remote)
            Push-Location (Split-Path -Parent $DataPath)
            try { & $script:newerScript -DataPath $DataPath -Remote $Remote } finally { Pop-Location }
        }
        function Get-RulesText {
            param([int]$Version, [string]$Reason = 'A reason.')
            return (('{{"Format":"TpmGameRulesV1","Version":{0},"Games":[{{"Profile":"Alpha","Disposition":"guided","Reason":"{1}"}}],"GpuWarnings":[]}}' -f $Version, $Reason) + "`n")
        }
    }
    BeforeEach {
        # A plain variable, not $script:, because the mock runs while the script under test is the current script scope.
        $newerSaid = New-Object System.Collections.Generic.List[string]
        Mock Write-Host { [void]$newerSaid.Add([string]$Object) }
    }

    It 'allows the first publish: nothing is on the live branch yet' {
        $remote = New-PublishedRemote
        $data = New-PublishCheckout -Text (Get-RulesText -Version 2)

        Invoke-IsNewer -DataPath $data -Remote $remote

        $newerSaid | Should -Contain 'Nothing is published on game-data-live yet, so there is nothing to compare TpmGameRules.json with.'
    }

    It 'allows a higher version and says which version it replaces' {
        $remote = New-PublishedRemote -Published @{ 'TpmGameRules.json' = (Get-RulesText -Version 4) }
        $data = New-PublishCheckout -Text (Get-RulesText -Version 5)

        Invoke-IsNewer -DataPath $data -Remote $remote

        $newerSaid | Should -Contain 'TpmGameRules.json: version 5 replaces the published version 4.'
    }

    It 'refuses an older version, and says which version is published' {
        # Who loses: a new player. A re-run of an old publish after version 4 is live would put version 3 on the live branch, and a fresh install takes it.
        # Mutation: compare with -ge instead of -gt, or skip the comparison -> this build is accepted.
        $remote = New-PublishedRemote -Published @{ 'TpmGameRules.json' = (Get-RulesText -Version 4) }
        $data = New-PublishCheckout -Text (Get-RulesText -Version 3)

        { Invoke-IsNewer -DataPath $data -Remote $remote } | Should -Throw '*is version 3, but version 4 is already published, so it was not published*'
    }

    It 'refuses the same version with other content, and allows exactly the same file again' {
        # The same file again must pass: the live branch is rebuilt from every pair, so a pair that did not change must not block the other pair.
        # Mutation: drop the same-bytes shortcut -> the unchanged file is refused; or accept the same version -> other content slips through.
        $remote = New-PublishedRemote -Published @{ 'TpmGameRules.json' = (Get-RulesText -Version 4) }
        $changed = New-PublishCheckout -Text (Get-RulesText -Version 4 -Reason 'Another reason.')
        $same = New-PublishCheckout -Text (Get-RulesText -Version 4)

        { Invoke-IsNewer -DataPath $changed -Remote $remote } | Should -Throw '*has the same version (4) as the published file but other content*'
        Invoke-IsNewer -DataPath $same -Remote $remote

        $newerSaid | Should -Contain 'TpmGameRules.json is the same as the published file, so nothing changes for it.'
    }

    It 'allows a file that is not on the live branch yet (the second pair of files)' {
        $remote = New-PublishedRemote -Published @{ 'TpmGameRules.json' = (Get-RulesText -Version 4) }
        $types = New-PublishCheckout -Name 'TpmEmulatorTypes.json' -Text '{"Format":"TpmEmulatorTypesV1","Version":2,"EmulatorTypes":[]}'

        Invoke-IsNewer -DataPath $types -Remote $remote

        $newerSaid | Should -Contain 'TpmEmulatorTypes.json is not on game-data-live yet, so there is nothing to compare it with.'
    }

    It 'refuses when GitHub cannot be asked, and when the published file cannot be read' {
        # Who loses: nobody is told. A check that passes when it could not look would let an old file through on a network error.
        # Mutation: treat a failed ls-remote as "nothing is published" -> the first case below is accepted.
        $data = New-PublishCheckout -Text (Get-RulesText -Version 3)
        { Invoke-IsNewer -DataPath $data -Remote (Join-Path $TestDrive 'no-such-remote.git') } | Should -Throw '*GitHub could not be asked which game data is published, so TpmGameRules.json was not published*'

        $broken = New-PublishedRemote -Published @{ 'TpmGameRules.json' = 'this is not json' }
        { Invoke-IsNewer -DataPath $data -Remote $broken } | Should -Throw '*The published TpmGameRules.json could not be read, so the new file was not published*'
    }
}
