#Requires -Module Pester

# Sweep fixes 4b (plain words): what the player sees on screen for the dgVoodoo2 partial result, the LaunchBox preview summary, the guide
# setting fixes, the startup migration review lines and the standalone updater. Technical text must be in the log and the details,
# never on the screen. The production script is parsed and only its function definitions are dot-sourced; nothing else runs.
# What this CANNOT prove: the top-level startup lines (the "TeknoParrot Manager stopped at startup" sentence runs only in a real start).

Describe 'Plain words in the main script screens' {
    BeforeAll {
        $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw 'N12b tests could not parse the production script.' }
        $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
        $script:N12bFunctionFile = Join-Path $TestDrive 'n12b-functions.ps1'
        [System.IO.File]::WriteAllText($script:N12bFunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
        . $script:N12bFunctionFile
        $script:N12bDefinition = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\TpmProfileSettingFixes.json'
    }

    Context 'N12.9 dgVoodoo2 result without a picked-games list' {
        It 'shows the plain summary and keeps Reason and Transaction/state off the screen' {
            # Mutation: print "Reason:" / "Transaction:" with Write-Host again -> they are on the screen.
            $script:Screen = New-Object System.Collections.Generic.List[string]
            $script:Logged = New-Object System.Collections.Generic.List[string]
            Mock Write-Host { [void]$script:Screen.Add([string]$Object) }
            Mock Write-TpmText { [void]$script:Screen.Add([string]$Text) }
            Mock Write-Log { [void]$script:Logged.Add([string]$msg) }
            Mock Test-TpmInteractiveInput { $false }
            $result = [pscustomobject]@{
                Deployed = 1; Skipped = 1; MissingDevice = 0; MissingPath = 0; Errors = 0
                Reason = 'DEVICE_UNAVAILABLE_FOR_TEST'
                TransactionResult = [pscustomobject]@{ Outcome = 'PARTIAL_APPLIED'; ProductState = 'PARTIAL_KNOWN'; Summary = 'Some games were skipped.' }
            }
            $guidance = [pscustomobject]@{ DeviceMessage = 'Connect the drive and run dgVoodoo2 setup again.'; MissingPathMessage = '' }
            Write-TpmDgVoodoo2PartialResult -Result $result -Summary 'dgVoodoo2 setup was partial or blocked: 1 deployed.' -Guidance $guidance
            $screen = $script:Screen -join "`n"
            $screen | Should -Match 'dgVoodoo2 setup was partial or blocked'
            $screen | Should -Match 'Connect the drive and run dgVoodoo2 setup again\.'
            $screen | Should -Not -Match 'Transaction:'
            $screen | Should -Not -Match 'PARTIAL_KNOWN'
            $screen | Should -Not -Match 'DEVICE_UNAVAILABLE_FOR_TEST'
            ($script:Logged -join "`n") | Should -Match 'Transaction: PARTIAL_APPLIED; state: PARTIAL_KNOWN'
            ($script:Logged -join "`n") | Should -Match 'Reason: DEVICE_UNAVAILABLE_FOR_TEST'
        }
    }

    Context 'N12.11 LaunchBox title summary in preview mode' {
        It 'says "would get" in a preview and "got" after the change, in every branch' {
            # Mutation: drop the preview form of the default line -> a preview claims the games already got no ID.
            $review = @([pscustomobject]@{ File = 'Q.xml'; Title = 'Q'; Status = 'Ambiguous'; Reason = 'x'; Options = @() })
            $preview = Get-TpmLaunchBoxTitleSummary -Result ([pscustomobject]@{ GamesDbState = 'Used'; Reason = 'PREVIEW'; Outcome = 'NO_CHANGES'; TitleChanges = @(); TitleReview = $review })
            $preview.NotChanged | Should -Match '1 game would get no Games Database ID'
            $preview.NotChanged | Should -Not -Match '\bgot no\b'
            $saved = Get-TpmLaunchBoxTitleSummary -Result ([pscustomobject]@{ GamesDbState = 'Used'; Reason = 'APPLY'; Outcome = 'SAVED'; TitleChanges = @(); TitleReview = $review })
            $saved.NotChanged | Should -Match '1 game got no Games Database ID'
            foreach ($state in 'Missing', 'Failed') {
                $p = Get-TpmLaunchBoxTitleSummary -Result ([pscustomobject]@{ GamesDbState = $state; Reason = 'PREVIEW'; Outcome = 'NO_CHANGES'; TitleChanges = @(); TitleReview = @() })
                $p.NotChanged | Should -Match 'would be added'
                $p.NotChanged | Should -Not -Match 'was added'
                $s = Get-TpmLaunchBoxTitleSummary -Result ([pscustomobject]@{ GamesDbState = $state; Reason = 'APPLY'; Outcome = 'SAVED'; TitleChanges = @(); TitleReview = @() })
                $s.NotChanged | Should -Match 'was added'
            }
        }
    }

    Context 'N12.12 guide setting fixes' {
        BeforeEach {
            $script:Dir = Join-Path $TestDrive ('p-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $script:Dir -Force | Out-Null
            $script:Outcome = $null
            $script:Logged = New-Object System.Collections.Generic.List[string]
            Mock Write-Log { [void]$script:Logged.Add([string]$msg) }
            Mock Write-TpmCompactExtractionProgress {}
            Mock New-TpmVerifiedUserProfilesBackup { [pscustomobject]@{ Verified = $true } }
            Mock Write-TpmOutcome { $script:Outcome = [pscustomobject]@{ Title = $Title; Done = @($Done); Blocks = @($DetailBlocks) } }
            function script:New-N12bProfile {
                param([string]$Code, [string[]]$Fields)
                $fieldXml = ($Fields | ForEach-Object { '<FieldInformation><CategoryName>General</CategoryName><FieldName>' + $_ + '</FieldName><FieldValue>0</FieldValue><FieldType>Text</FieldType></FieldInformation>' }) -join ''
                $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath>C:\Games\' + $Code + '\game.exe</GamePath><ConfigValues>' + $fieldXml + '</ConfigValues></GameProfile>'
                [System.IO.File]::WriteAllText((Join-Path $script:Dir ($Code + '.xml')), $xml, (New-Object System.Text.UTF8Encoding $false))
            }
        }

        It 'shows one plain line for a game with two fixed fields and keeps field names and values off the screen' {
            # Mutation: add the old "the setting ... was changed from 0 to 1" sentence to Done again, or one line per field -> a technical or doubled line.
            New-N12bProfile -Code 'Akuma' -Fields @('HideCursor', 'FpsLimitEnable')
            Mock Get-TpmGameTitle { if ($Code -eq 'Akuma') { 'Akuma Arcade Title' } else { $Code } }
            Invoke-TpmProfileSettingFixes -UserProfilesDir $script:Dir -DefinitionPath $script:N12bDefinition
            $script:Outcome.Done.Count | Should -Be 1
            $script:Outcome.Done[0] | Should -BeExactly 'Akuma Arcade Title: TPM fixed a TeknoParrot setting this game needs.'
            $script:Outcome.Done[0] | Should -Not -Match '"|HideCursor|FpsLimitEnable|changed from'
            $details = (@($script:Outcome.Blocks | ForEach-Object { $_.Lines }) -join "`n")
            $details | Should -Match 'the setting "HideCursor" was changed from 0 to 1'
            $details | Should -Match 'the setting "FpsLimitEnable" was changed from 0 to 1'
            ($script:Logged -join "`n") | Should -Match 'the setting "HideCursor" was changed from 0 to 1'
        }

        It 'never shows a profile code when the game has no known title' {
            # Mutation: label the line with the profile id -> "D1GP" appears alone on the screen.
            New-N12bProfile -Code 'D1GP' -Fields @('UseD3DWrapper')
            Mock Get-TpmGameTitle { $Code }
            Invoke-TpmProfileSettingFixes -UserProfilesDir $script:Dir -DefinitionPath $script:N12bDefinition
            $script:Outcome.Done.Count | Should -Be 1
            $script:Outcome.Done[0] | Should -BeExactly 'D1GP Arcade: TPM fixed a TeknoParrot setting this game needs.'
        }
    }

    Context 'N12.14 startup migration review lines' {
        It 'uses plain labels for the two copies and the occupied destination' {
            # Mutation: bring back "Managed path" / "Script-folder copy" / "Preserve and review" -> technical labels on the startup stop screen.
            $migration = [pscustomobject]@{
                ReasonCode = 'DESTINATION_OCCUPIED'
                TechnicalDetails = [pscustomobject]@{ Occupied = @([pscustomobject]@{ Source = 'C:\Old\ReShadePresets'; Destination = 'C:\New\ReShadePresets' }); ReportPath = '' }
            }
            $lines = @(Get-TpmOwnedMigrationDestinationReviewLines -MigrationResult $migration)
            $text = $lines -join "`n"
            $text | Should -Match 'A file is already where TPM wanted to move this one\. Keep both:'
            $text | Should -Match 'TPM folder copy\s+: C:\\New\\ReShadePresets'
            $text | Should -Match 'Older copy next to TPM: C:\\Old\\ReShadePresets'
            $text | Should -Not -Match 'Managed path|Script-folder copy|Preserve and review|managed destination'
        }
    }
}

Describe 'Standalone updater plain failure text' {
    BeforeAll {
        $modulePath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\tools\TpmAutoUpdate.Core.psm1')).ProviderPath
        Get-Module TpmAutoUpdate.Core -All | Remove-Module -Force
        Import-Module $modulePath -Force
        $script:N12bUpdater = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\tools\Invoke-TpmAutoUpdate.ps1')).ProviderPath
        function script:Invoke-N12bUpdater {
            param([switch]$Apply, [string]$ScriptPath)
            $global:LASTEXITCODE = 0
            $lines = @(& $script:N12bUpdater -Apply:$Apply -CheckOnly:(-not $Apply) -Confirm:$false -ScriptPath $ScriptPath -Owner 'Jumpstile' -Repository 'teknoparrot-manager' *>&1 | ForEach-Object { [string]$_ })
            return [pscustomobject]@{ Text = ($lines -join "`n"); Exit = $global:LASTEXITCODE }
        }
        function script:New-N12bRoot {
            $root = Join-Path $TestDrive ('u' + [guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            $path = Join-Path $root 'TeknoParrot-Manager.ps1'
            Set-Content -LiteralPath $path -Value ('$ScriptVersion = "0.99.99"') -Encoding ascii
            return $path
        }
    }
    AfterAll { Get-Module TpmAutoUpdate.Core -All | Remove-Module -Force }

    It 'says the internet connection failed in one plain sentence, without a stack trace, and exits with 1' {
        # Mutation: remove the try/catch -> a red error with "At ...tools\Invoke-TpmAutoUpdate.ps1:NN char:NN" and stack lines.
        $path = New-N12bRoot
        Mock Get-LatestRelease { throw [System.Net.WebException]::new('The remote name could not be resolved: api.github.com') }
        $run = Invoke-N12bUpdater -ScriptPath $path
        $run.Exit | Should -Be 1
        $run.Text | Should -Match 'Could not check for updates\. Check your internet connection, then try again\. Nothing was changed\.'
        $run.Text | Should -Match 'Technical detail: The remote name could not be resolved'
        $run.Text | Should -Not -Match 'at <ScriptBlock>|At line:|\bchar:\d+|CategoryInfo|FullyQualifiedErrorId'
    }

    It 'says the TeknoParrot Manager download is not there yet instead of showing the asset pattern' {
        $path = New-N12bRoot
        Mock Get-LatestRelease { New-Object psobject -Property @{ tag_name = 'v1.0-RC8'; assets = @() } }
        $run = Invoke-N12bUpdater -ScriptPath $path
        $run.Exit | Should -Be 1
        $run.Text | Should -Match 'The newest release does not have the TeknoParrot Manager download yet\. Try again later\. Nothing was changed\.'
        $run.Text | Should -Not -Match 'at <ScriptBlock>|At line:'
    }

    It 'does not say that nothing was changed when the failure comes after the file swap started' {
        # Mutation: say "Nothing was changed." for every failure -> a half-replaced script is reported as untouched.
        $path = New-N12bRoot
        $zipRoot = Join-Path $TestDrive ('z' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $zipRoot -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $zipRoot 'TeknoParrot-Manager.ps1') -Value ("# TeknoParrot Manager`n" + '$ScriptVersion = "1.0"' + "`n" + '$ReleaseCandidateLabel = "RC8"') -Encoding ascii
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $zip = Join-Path $TestDrive ('c' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.zip')
        [System.IO.Compression.ZipFile]::CreateFromDirectory($zipRoot, $zip)
        $saveAssetMock = { return $zip }.GetNewClosure()
        Mock Get-LatestRelease { New-Object psobject -Property @{ tag_name = 'v1.0-RC8'; assets = @([pscustomobject]@{ name = 'TeknoParrot.Manager.v1.0.RC8.zip'; browser_download_url = 'https://github.com/Jumpstile/teknoparrot-manager/releases/download/v1.0-RC8/TeknoParrot.Manager.v1.0.RC8.zip' }) } }
        Mock Save-TpmReleaseAsset $saveAssetMock
        Mock Move-Item { throw 'The file is locked by another program.' }
        $run = Invoke-N12bUpdater -Apply -ScriptPath $path
        $run.Exit | Should -Be 1
        $run.Text | Should -Match 'The update could not finish\.'
        $run.Text | Should -Match 'locked by another program'
        $run.Text | Should -Not -Match 'Nothing was changed'
    }
}
