#Requires -Module Pester

# Update choices (#435): when a newer TeknoParrot Manager release exists, TPM asks Y / N / V and installs only on a typed Y.
#   N is remembered for that release (skipped-release.json, never config.json); a newer release asks again; menu 16 always asks.
#   V opens that release's own page (checked address) or shows the notes; the question then comes back.
# The product is never run: function definitions are taken from the parsed script (AST) and run against fixtures in $TestDrive.
# The release query, the installer, the browser and the answers are mocks. What this CANNOT prove: a real browser opening or a real restart.

BeforeAll {
    $scriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The production script could not be parsed.' }
    $functionNodes = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
    $functionFile = Join-Path $TestDrive 'uc-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, (@($functionNodes | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"), (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $ScriptVersion = '1.0'
    $ReleaseCandidateLabel = 'RC9.5'
    $DisplayVersion = 'v1.0 RC9.5'
    $DryRun = $false

    function New-UcRelease {
        param([string]$Tag = 'v1.0-RC9.6', [string]$HtmlUrl = '<default>')
        if ($HtmlUrl -eq '<default>') { $HtmlUrl = "https://github.com/Jumpstile/teknoparrot-manager/releases/tag/$Tag" }
        return [pscustomobject]@{ TagName = $Tag; Name = $Tag; Body = 'Notes line one.'; HtmlUrl = $HtmlUrl; AssetName = 'x.zip'; DownloadUrl = "https://github.com/Jumpstile/teknoparrot-manager/releases/download/$Tag/x.zip"; SizeBytes = 1048576; Digest = '' }
    }
    function Get-UcReason { param($Result) return [string](Get-TpmTransactionField -Object $Result -Name 'ReasonCode' -Default '') }
    # Runs Get-ManagerUpdateRelease against a fake GitHub answer; only html_url differs between cases.
    function Get-UcReleaseFor {
        param([string]$HtmlUrl, [string]$Tag = 'v1.0-RC9.6')
        $api = @{ tag_name = $Tag; name = $Tag; body = 'b'; html_url = $HtmlUrl; assets = @(@{ name = 'TeknoParrot.Manager.v1.zip'; size = 5; browser_download_url = "https://github.com/Jumpstile/teknoparrot-manager/releases/download/$Tag/TeknoParrot.Manager.v1.zip" }) } | ConvertTo-Json -Depth 5
        $script:UcApi = $api
        return Get-ManagerUpdateRelease -MaxAttempts 1
    }
}

Describe 'Update choices' {
    BeforeEach {
        $script:UcScreen = New-Object System.Collections.Generic.List[string]
        $script:UcLog = New-Object System.Collections.Generic.List[string]
        $script:UcAnswers = New-Object System.Collections.Generic.Queue[string]
        $script:UcAsked = 0
        $script:UcRoot = Join-Path $TestDrive ('uc-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($script:UcRoot)
        $script:UcSkipPath = Join-Path $script:UcRoot 'Updates\skipped-release.json'
        $script:UcScript = Join-Path $script:UcRoot 'TeknoParrot-Manager.ps1'
        [System.IO.File]::WriteAllText($script:UcScript, '$ScriptVersion = "1.0"', (New-Object System.Text.UTF8Encoding $false))
        Mock Write-Host { [void]$script:UcScreen.Add([string]($Object -join ' ')) }
        Mock Write-TpmText { [void]$script:UcScreen.Add([string]$Text) }
        Mock Write-Log { [void]$script:UcLog.Add([string]$msg) }
        Mock Get-TpmManagerUpdateSkipPath { $script:UcSkipPath }
        Mock Test-TpmInteractiveInput { $true }
        Mock Read-TpmChoice { $script:UcAsked++; if ($script:UcAnswers.Count -eq 0) { return $Default }; return $script:UcAnswers.Dequeue() }
        Mock Install-TpmManagerRelease { 'INSTALLED' }
        Mock Open-TpmWebPage { $true }
        Mock Invoke-TpmWebRequestSilently { [pscustomobject]@{ Content = $script:UcApi } }
    }

    Context 'Startup' {
        BeforeEach { Mock Get-ManagerUpdateRelease { New-UcRelease } }

        It 'N: nothing is installed, that release is remembered, and TPM carries on' {
            # Mutation: install on N, or forget the choice (TPM would ask on every start).
            $script:UcAnswers.Enqueue('N')
            $result = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            Should -Invoke Install-TpmManagerRelease -Times 0 -Exactly
            (Get-Content -LiteralPath $script:UcSkipPath -Raw | ConvertFrom-Json).SkippedReleaseTag | Should -BeExactly 'v1.0-RC9.6'
            Get-UcReason $result | Should -Be 'UPDATE_REMIND_LATER'
            $result.Outcome | Should -Be 'NO_OP'
            Complete-TpmManagerUpdate -Result $result -Caller Startup -ScriptPath $script:UcScript | Should -BeNullOrEmpty
        }

        It 'does not ask again for a release the player already skipped' {
            # Mutation: ignore the skip file (the nag the owner ruled out).
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:UcSkipPath))
            [System.IO.File]::WriteAllText($script:UcSkipPath, '{"SkippedReleaseTag":"v1.0-RC9.6","SkippedAt":"20261207T234000.000Z"}')
            $result = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            Should -Invoke Read-TpmChoice -Times 0 -Exactly
            Should -Invoke Install-TpmManagerRelease -Times 0 -Exactly
            Get-UcReason $result | Should -Be 'UPDATE_SKIPPED_BY_PLAYER'
            $script:UcScreen.Count | Should -Be 0
        }

        It 'asks again when a newer release than the skipped one comes out' {
            # Mutation: skip every release after one N.
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:UcSkipPath))
            [System.IO.File]::WriteAllText($script:UcSkipPath, '{"SkippedReleaseTag":"v1.0-RC9.6","SkippedAt":"x"}')
            Mock Get-ManagerUpdateRelease { New-UcRelease -Tag 'v1.0-RC9.7' }
            $null = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            $script:UcAsked | Should -Be 1
        }

        It 'Y installs exactly once' {
            # Mutation: install twice, or never.
            $script:UcAnswers.Enqueue('Y')
            Invoke-StartupUpdateCheck -ScriptPath $script:UcScript | Should -Be 'INSTALLED'
            Should -Invoke Install-TpmManagerRelease -Times 1 -Exactly
            Test-Path -LiteralPath $script:UcSkipPath | Should -BeFalse
        }

        It 'V opens that release''s own page, asks again, and installs nothing' {
            # Mutation: open a fixed or older page, or stop asking after V.
            $script:UcAnswers.Enqueue('V'); $script:UcAnswers.Enqueue('N')
            $null = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            Should -Invoke Open-TpmWebPage -Times 1 -Exactly -ParameterFilter { $Url -like '*/releases/tag/v1.0-RC9.6' }
            $script:UcAsked | Should -Be 2
            Should -Invoke Install-TpmManagerRelease -Times 0 -Exactly
        }

        It 'Enter alone installs nothing' {
            # Mutation: make Y the default answer.
            $null = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            Should -Invoke Install-TpmManagerRelease -Times 0 -Exactly
        }

        It 'with nobody to answer, asks nothing, installs nothing, and saves no choice' {
            # Mutation: install when input is redirected, or save a "not now" nobody typed.
            Mock Test-TpmInteractiveInput { $false }
            $result = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            Should -Invoke Read-TpmChoice -Times 0 -Exactly
            Should -Invoke Install-TpmManagerRelease -Times 0 -Exactly
            Get-UcReason $result | Should -Be 'UPDATE_NEEDS_ANSWER'
            Test-Path -LiteralPath $script:UcSkipPath | Should -BeFalse
        }

        It 'a broken or oversized skip file counts as no skip and never throws' {
            # Mutation: let a bad file stop the update check, or treat it as a skip.
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:UcSkipPath))
            [System.IO.File]::WriteAllText($script:UcSkipPath, '{ not json')
            Read-TpmSkippedManagerRelease | Should -BeExactly ''
            [System.IO.File]::WriteAllText($script:UcSkipPath, ('{"SkippedReleaseTag":"v1.0-RC9.6","x":"' + ('a' * 5000) + '"}'))
            Read-TpmSkippedManagerRelease | Should -BeExactly ''
            $null = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            $script:UcAsked | Should -Be 1
        }

        It 'if the choice cannot be saved, says so and still carries on' {
            # Mutation: claim it was saved, or stop TPM when the save fails.
            Mock Save-TpmSkippedManagerRelease { $false }
            $script:UcAnswers.Enqueue('N')
            $result = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            $script:UcScreen | Should -Contain 'TeknoParrot Manager could not save this choice, so it may ask again next time.'
            Complete-TpmManagerUpdate -Result $result -Caller Startup -ScriptPath $script:UcScript | Should -BeNullOrEmpty
        }
    }

    Context 'The release page address' {
        It 'keeps the page of that exact tag and drops a wrong host or a different tag' {
            # Mutation: trust html_url as given (V would open a lookalike site or another version's page).
            (Get-UcReleaseFor -HtmlUrl 'https://github.com/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.6').HtmlUrl | Should -BeExactly 'https://github.com/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.6'
            (Get-UcReleaseFor -HtmlUrl 'https://github.com.evil.example/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.6').HtmlUrl | Should -BeExactly ''
            (Get-UcReleaseFor -HtmlUrl 'https://github.com/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.5').HtmlUrl | Should -BeExactly ''
        }

        It 'V with no safe address shows the notes in the window and opens no browser' {
            # Mutation: open an empty address, or show nothing.
            Mock Get-ManagerUpdateRelease { New-UcRelease -HtmlUrl '' }
            $script:UcAnswers.Enqueue('V'); $script:UcAnswers.Enqueue('N')
            $null = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            Should -Invoke Open-TpmWebPage -Times 0 -Exactly
            $script:UcScreen | Should -Contain 'Notes line one.'
        }

        It 'if the browser cannot open, shows the address and asks again' {
            # Mutation: say the notes are open when they are not.
            Mock Get-ManagerUpdateRelease { New-UcRelease }
            Mock Open-TpmWebPage { $false }
            $script:UcAnswers.Enqueue('V'); $script:UcAnswers.Enqueue('N')
            $null = Invoke-StartupUpdateCheck -ScriptPath $script:UcScript
            $script:UcScreen | Should -Contain 'https://github.com/Jumpstile/teknoparrot-manager/releases/tag/v1.0-RC9.6'
            $script:UcAsked | Should -Be 2
        }
    }

    Context 'Menu 16' {
        BeforeEach { Mock Get-ManagerUpdateRelease { New-UcRelease } }

        It 'asks; N changes nothing and writes no skip file; Y installs' {
            # Mutation: install without asking, or let menu N hide the release at the next start.
            $script:UcAnswers.Enqueue('N')
            $result = Invoke-CheckForUpdates -ScriptPath $script:UcScript
            Get-UcReason $result | Should -Be 'UPDATE_REMIND_LATER'
            Test-Path -LiteralPath $script:UcSkipPath | Should -BeFalse
            Should -Invoke Install-TpmManagerRelease -Times 0 -Exactly
            $script:UcAnswers.Enqueue('Y')
            Invoke-CheckForUpdates -ScriptPath $script:UcScript | Should -Be 'INSTALLED'
            Should -Invoke Install-TpmManagerRelease -Times 1 -Exactly
        }

        It 'still offers a release that was skipped at startup' {
            # Mutation: read the skip file in menu 16 (the player asked for this check).
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:UcSkipPath))
            [System.IO.File]::WriteAllText($script:UcSkipPath, '{"SkippedReleaseTag":"v1.0-RC9.6","SkippedAt":"x"}')
            $null = Invoke-CheckForUpdates -ScriptPath $script:UcScript
            $script:UcAsked | Should -Be 1
        }
    }

    Context 'The question screen' {
        It 'shows Yes, No, View and Details labels and says what Enter does (<Caller>)' -ForEach @(
            @{ Caller = 'Startup'; NotNow = "I won't ask again until there is a newer version." }
            @{ Caller = 'Menu'; NotNow = 'Nothing changes.' }
        ) {
            # Mutation: change a label back to the old words, drop the line that says what Enter does, or show the Startup sentence on the menu.
            $null = Read-TpmManagerUpdateChoice -Release (New-UcRelease) -LatestDisplay 'v1.0 RC9.6' -Caller $Caller
            foreach ($line in @(
                "Y = Yes, update now. Only TeknoParrot Manager's own files change, and a backup is kept."
                "N = No, not now. $NotNow"
                "V = View what's new. It opens in your web browser."
                'D = Details, for people who want the technical information.'
            )) { ($script:UcScreen -ccontains $line) | Should -BeTrue -Because "the screen shows: $line" }
            Should -Invoke Read-TpmChoice -Times 1 -Exactly -ParameterFilter { $Prompt -ceq '  Type Y, N, V or D, then press Enter. Just pressing Enter means N.' -and $Default -ceq 'N' -and (($Choices -join ',') -ceq 'Y,N,V,D') }
        }
    }

    Context 'The ReShade update question' {
        It 'uses the same Yes and No words as the update screen, keeps Y as the default, and downloads nothing on N' {
            # Mutation: change a label back to the old words, change the default, or let N go on to the download.
            Mock Get-ReShadeLatestVersion { '9.9.9' }
            Mock Get-ReShadeSetupDownloadUrl { 'https://reshade.me/x' }
            Mock Read-TpmYesNo { 'N' }
            $result = Invoke-ReShadeUpdateIfAvailable -SourceDll 'C:\x\ReShade64.dll' -InstalledVersion '1.0.0'
            $result.Updated | Should -BeFalse
            $result.SourceDll | Should -BeExactly 'C:\x\ReShade64.dll'
            Should -Invoke Read-TpmYesNo -Times 1 -Exactly -ParameterFilter { $Prompt -ceq '  [Y] Yes, update now  [N] No, keep this version  Choice, default Y' -and $Default -ceq 'Y' }
            Should -Invoke Get-ReShadeSetupDownloadUrl -Times 0 -Exactly
        }
    }
}
