#Requires -Module Pester

# Lane rc95pri: behavior proofs for issues 260 and 275, and the staging-folder refusals behind issue 249.
# Each test calls the real function from TeknoParrot-Manager.ps1 on synthetic input under TestDrive and asserts the result.
# Nothing touches a real TeknoParrot install, UserProfiles, the registry or the network.
# What this CANNOT prove: the first-run prompts themselves (Eggman DAT choice, RetroBat folder naming, "Open TeknoParrot now?",
# the staging recommendation text). Those run inside the main script flow, are not extracted here, and stay "human must check".

BeforeAll {
    $script:rc95iScript = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:rc95iScript, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95I bootstrap could not parse the production script.' }

    # Only the functions named here (and the functions they call, found from the syntax tree) are copied out.
    # Write-Log is replaced by a no-op so the copied code does not need the running script's log file.
    $defs = @{}
    foreach ($fn in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $defs[$fn.Name] = $fn }
    $queue = New-Object System.Collections.Queue
    foreach ($root in @(
        'Read-Xml', 'Get-TeknoParrotWizardState', 'Get-TeknoParrotWizardAdviceLines', 'Get-OnboardingHandoffSummaryLines',
        'Read-TpmMappingEvidenceFile', 'Get-TpmMappingEvidenceReview', 'Get-TpmMappingEvidenceReviewLines', 'ConvertTo-TpmMappingTarget',
        'Test-TpmStagingFolderCandidate')) { $queue.Enqueue($root) }
    $picked = @{}
    while ($queue.Count -gt 0) {
        $name = [string]$queue.Dequeue()
        if ($picked.ContainsKey($name) -or $name -eq 'Write-Log' -or -not $defs.ContainsKey($name)) { continue }
        $picked[$name] = $true
        foreach ($cmd in $defs[$name].FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $callee = $cmd.GetCommandName()
            if ($callee) { $queue.Enqueue($callee) }
        }
    }
    $pieces = @($picked.Keys | ForEach-Object { $defs[$_] } | Sort-Object { $_.Extent.StartOffset } | ForEach-Object { $_.Extent.Text })
    $functionFile = Join-Path $TestDrive 'rc95i-functions.ps1'
    Set-Content -LiteralPath $functionFile -Value (@('function Write-Log { param([string]$msg) }') + $pieces) -Encoding UTF8
    . $functionFile
}

Describe 'Issue 260: TeknoParrot first-time setup advice (real functions, synthetic ParrotData.xml)' {
    BeforeEach {
        $script:tpRoot = Join-Path $TestDrive ('tp-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tpRoot -Force | Out-Null
        $script:parrotData = Join-Path $script:tpRoot 'ParrotData.xml'
    }

    It 'reads Complete when FirstTimeSetupComplete is true' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><FirstTimeSetupComplete>true</FirstTimeSetupComplete></ParrotData>' -Encoding UTF8
        (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot).State | Should -Be 'Complete'
    }

    It 'reads Incomplete when FirstTimeSetupComplete is false' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><FirstTimeSetupComplete>false</FirstTimeSetupComplete></ParrotData>' -Encoding UTF8
        (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot).State | Should -Be 'Incomplete'
    }

    It 'reports Missing when there is no ParrotData.xml' {
        (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot).State | Should -Be 'Missing'
    }

    It 'reports Malformed when ParrotData.xml is broken XML' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><FirstTimeSetupComplete>true' -Encoding UTF8
        (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot).State | Should -Be 'Malformed'
    }

    It 'reports Unknown instead of guessing when the flag appears twice with conflicting values' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><A><FirstTimeSetupComplete>true</FirstTimeSetupComplete></A><B><FirstTimeSetupComplete>false</FirstTimeSetupComplete></B></ParrotData>' -Encoding UTF8
        (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot).State | Should -Be 'Unknown'
    }

    It 'never changes ParrotData.xml' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><DatXmlLocation>C:\Dats\x.xml</DatXmlLocation><FirstTimeSetupComplete>false</FirstTimeSetupComplete></ParrotData>' -Encoding UTF8
        $before = (Get-FileHash -LiteralPath $script:parrotData -Algorithm SHA256).Hash
        $null = Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot
        (Get-FileHash -LiteralPath $script:parrotData -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'gives numbered steps that name TeknoParrotUi.exe for an incomplete setup, and nothing when complete' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><FirstTimeSetupComplete>false</FirstTimeSetupComplete></ParrotData>' -Encoding UTF8
        $incomplete = @(Get-TeknoParrotWizardAdviceLines -WizardState (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot) -TeknoParrotRoot $script:tpRoot)
        $incomplete | Should -Contain ('  1. Open this file: ' + (Join-Path $script:tpRoot 'TeknoParrotUi.exe'))
        $incomplete | Should -Contain '  4. Set up your controls when it asks.'

        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><FirstTimeSetupComplete>true</FirstTimeSetupComplete></ParrotData>' -Encoding UTF8
        $complete = @(Get-TeknoParrotWizardAdviceLines -WizardState (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot) -TeknoParrotRoot $script:tpRoot)
        $complete.Count | Should -Be 0
    }

    It 'shows the setup state and the controls step on the handoff screen for a registered game' {
        Set-Content -LiteralPath $script:parrotData -Value '<ParrotData><FirstTimeSetupComplete>false</FirstTimeSetupComplete></ParrotData>' -Encoding UTF8
        $assessment = [pscustomobject]@{ Registration = 'Registered'; Launch = 'NotTestedByTpm'; Controls = 'NotVerified' }
        $lines = @(Get-OnboardingHandoffSummaryLines -Assessment $assessment -WizardState (Get-TeknoParrotWizardState -TeknoParrotRoot $script:tpRoot))
        $lines | Should -Contain 'Game registered successfully'
        $lines | Should -Contain 'TeknoParrot first-run setup: Not yet complete'
        $lines | Should -Contain 'Controls: Not verified'
        $lines | Should -Contain 'Open TeknoParrot controls configuration and map/test controls before treating this game as ready.'
    }
}

Describe 'Issue 275: outside controller list check (real functions, synthetic list and game files)' {
    BeforeEach {
        $script:gameDir = Join-Path $TestDrive ('GameProfiles-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:gameDir -Force | Out-Null
        $gameXml = '<GameProfile><GameProfileRevision>1</GameProfileRevision><JoystickButtons><JoystickButtons><InputMapping>Test</InputMapping><ButtonName>Test</ButtonName></JoystickButtons><JoystickButtons><InputMapping>P1Start</InputMapping><ButtonName>Start</ButtonName></JoystickButtons><JoystickButtons><InputMapping>P1Button1</InputMapping><ButtonName>Button 1</ButtonName></JoystickButtons></JoystickButtons></GameProfile>'
        foreach ($code in @('ProofAlpha01', 'ProofBeta02', 'ProofGamma03')) {
            Set-Content -LiteralPath (Join-Path $script:gameDir ($code + '.xml')) -Value $gameXml -Encoding UTF8
        }
        $script:listPath = Join-Path $TestDrive ('list-' + [guid]::NewGuid().ToString('N') + '.yml')
        $listText = @(
            'ProofAlpha01:',
            '  Test: rigthstickup',
            '  P1Start: start',
            '  P1Button1: south',
            'ProofBeta02:',
            '  Test: south',
            '  P1Start: south',
            'ProofGamma03:',
            '  Test: south',
            'ProofMissing00:',
            '  Test: south'
        ) -join "`r`n"
        Set-Content -LiteralPath $script:listPath -Value $listText -Encoding UTF8
        $script:review = Get-TpmMappingEvidenceReview -Evidence (Read-TpmMappingEvidenceFile -Path $script:listPath) -GameProfilesDir $script:gameDir
    }

    It 'sorts games into ready, partial, held back and not installed' {
        $s = $script:review.Summary
        $s.EntriesInList | Should -Be 4
        $s.Installed | Should -Be 3
        $s.ReadyForReview | Should -Be 1
        $s.Partial | Should -Be 1
        $s.Withheld | Should -Be 2
    }

    It 'holds back two actions on one button and a game that is not installed, with those reasons' {
        $byName = @{}
        foreach ($entry in @($script:review.Entries)) { $byName[$entry.Name] = $entry }
        $byName['ProofAlpha01'].Status | Should -Be 'ReadyForReview'
        $byName['ProofBeta02'].Status | Should -Be 'Withheld'
        $byName['ProofBeta02'].Reasons | Should -Contain 'Collision'
        $byName['ProofMissing00'].Reasons | Should -Contain 'NotInstalled'
        $byName['ProofGamma03'].Status | Should -Be 'Partial'
        @($byName['ProofGamma03'].MissingFromList) | Should -Contain 'P1Start'
    }

    It 'corrects one spelling mistake, counts it, and says so in the plain lines' {
        $script:review.Summary.SpellingFixed | Should -Be 1
        $lines = @(Get-TpmMappingEvidenceReviewLines -Review $script:review)
        $lines | Should -Contain 'Spelling mistakes in the list that TeknoParrot Manager corrected: 1.'
        $lines | Should -Contain '  Held back, two game actions share one controller button: 1'
        $lines | Should -Contain '  Held back, the game is not in your TeknoParrot: 1'
    }

    It 'corrects each of the five known spelling mistakes to the right button name' -ForEach @(
        @{ Wrong = 'rigthstickup'; Right = 'rightstickup' },
        @{ Wrong = 'rigthstickdown'; Right = 'rightstickdown' },
        @{ Wrong = 'leftttrigger'; Right = 'lefttrigger' },
        @{ Wrong = 'lefttshoulder'; Right = 'leftshoulder' },
        @{ Wrong = 'righttickleft'; Right = 'rightstickleft' }
    ) {
        $target = ConvertTo-TpmMappingTarget $Wrong
        $target.Valid | Should -BeTrue
        $target.Normalized | Should -BeTrue
        $target.Target | Should -Be $Right
    }

    It 'holds back a game file that cannot be read, with that reason on the plain lines' {
        $brokenPath = Join-Path $script:gameDir 'ProofBroken05.xml'
        Set-Content -LiteralPath $brokenPath -Value '<GameProfile><JoystickButtons>' -Encoding UTF8
        $brokenList = Join-Path $TestDrive ('list-broken-' + [guid]::NewGuid().ToString('N') + '.yml')
        Set-Content -LiteralPath $brokenList -Value "ProofBroken05:`r`n  Test: south" -Encoding UTF8
        $review = Get-TpmMappingEvidenceReview -Evidence (Read-TpmMappingEvidenceFile -Path $brokenList) -GameProfilesDir $script:gameDir
        $entry = @($review.Entries)[0]
        $entry.Status | Should -Be 'Withheld'
        $entry.Reasons | Should -Contain 'ProfileUnreadable'
        $lines = @(Get-TpmMappingEvidenceReviewLines -Review $review)
        $lines | Should -Contain '  Held back, the game file could not be read: 1'
    }

    It 'changes no game file' {
        $before = @(Get-ChildItem -LiteralPath $script:gameDir -Filter '*.xml' | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash })
        $null = Get-TpmMappingEvidenceReview -Evidence (Read-TpmMappingEvidenceFile -Path $script:listPath) -GameProfilesDir $script:gameDir
        $after = @(Get-ChildItem -LiteralPath $script:gameDir -Filter '*.xml' | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash })
        $after | Should -Be $before
    }

    It 'gives the same summary for the same list and game files' {
        $again = Get-TpmMappingEvidenceReview -Evidence (Read-TpmMappingEvidenceFile -Path $script:listPath) -GameProfilesDir $script:gameDir
        (ConvertTo-Json -InputObject $again.Summary -Depth 6) | Should -Be (ConvertTo-Json -InputObject $script:review.Summary -Depth 6)
    }
}

Describe 'Issue 249: staging folder refusals (real function; nothing is created)' {
    BeforeEach {
        $script:tp = Join-Path $TestDrive 'TeknoParrot'
        $script:zips = Join-Path $TestDrive 'ZipSource'
        $script:prog = Join-Path $TestDrive 'TpmProgram'
        foreach ($dir in @($script:tp, $script:zips, $script:prog)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    }

    It 'refuses a folder inside the TeknoParrot install' {
        $check = Test-TpmStagingFolderCandidate -Candidate (Join-Path $script:tp 'Games') -TeknoParrotRoot $script:tp -ZipSource $script:zips -ProgramDirectory $script:prog
        $check.Valid | Should -BeFalse
        $check.Reason | Should -Match 'TeknoParrot installation'
    }

    It 'refuses a folder inside the ZIP source' {
        $check = Test-TpmStagingFolderCandidate -Candidate (Join-Path $script:zips 'Games') -TeknoParrotRoot $script:tp -ZipSource $script:zips -ProgramDirectory $script:prog
        $check.Valid | Should -BeFalse
        $check.Reason | Should -Match 'main ZIP source'
    }

    It 'refuses a folder inside the TeknoParrot Manager program folder' {
        $check = Test-TpmStagingFolderCandidate -Candidate (Join-Path $script:prog 'Games') -TeknoParrotRoot $script:tp -ZipSource $script:zips -ProgramDirectory $script:prog
        $check.Valid | Should -BeFalse
        $check.Reason | Should -Match 'TeknoParrot Manager program/package folder'
    }

    It 'accepts a separate folder and creates nothing' {
        $candidate = Join-Path $TestDrive 'Staging\TeknoParrot Games'
        $check = Test-TpmStagingFolderCandidate -Candidate $candidate -TeknoParrotRoot $script:tp -ZipSource $script:zips -ProgramDirectory $script:prog
        $check.Valid | Should -BeTrue
        Test-Path -LiteralPath $candidate | Should -BeFalse
    }
}
