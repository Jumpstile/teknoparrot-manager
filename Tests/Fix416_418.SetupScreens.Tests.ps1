Describe 'Setup screens account for every game and offer a way back' {
    BeforeAll {
        $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'TeknoParrot-Manager.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
        $loop = $ast.Find({ $args[0] -is [System.Management.Automation.Language.DoWhileStatementAst] -and $args[0].Body.Statements[0].Extent.Text -ceq '$optionalGoBack = $false' }, $true)
        $script:OptionalSetup = [scriptblock]::Create($loop.Extent.Text)
        function Write-Log {}
        function Invoke-TpmCps3SupplementaryOffer {}
        function Invoke-TpmS11PreinstallOffer {}
        $want = @('Get-TpmDgVoodoo2ResultView', 'Get-TpmDgVoodoo2GameOutcomes', 'Get-TpmStepCountsLine', 'Get-TpmBackupFolderLine', 'Get-TpmDriveSkipNext', 'Format-TpmNameList', 'Get-TpmGameTitle', 'Join-TpmPostgresSetupNames', 'Read-TpmOptionalStepChoice', 'Get-TpmOptionalStepName', 'Get-TpmOptionalStepHelpBlocks', 'Format-TpmYesNoPrompt', 'Get-TpmAnswerHelp')
        $funcs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $want -contains $n.Name }, $true)
        foreach ($f in $funcs) { . ([scriptblock]::Create($f.Extent.Text)) }
        function Get-TpmTransactionField { param($Object, $Name, $Default) if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { return $Object.$Name } return $Default }
        function Format-TpmGameCount { param([int]$Count) if ($Count -eq 1) { '1 game' } else { "$Count games" } }
        function Get-TpmDgVoodoo2DetailBlocks { param($Result) @() }
        function Show-TpmDetailBlocks { param($Blocks) }
        function Write-Host { param([Parameter(ValueFromRemainingArguments)]$a) }
        $script:Answers = New-Object System.Collections.Queue
        function Read-HostSafe { param($p, $Default) return [string]$script:Answers.Dequeue() }
    }

    It 'names the selected game that already had every dgVoodoo2 file' {
        $result = [pscustomobject]@{ DeploymentDetails = @([pscustomobject]@{ Game = 'a' }, [pscustomobject]@{ Game = 'b' }, [pscustomobject]@{ Game = 'c' }); SkipDetails = @(); NoOp = $false; PresetOverrides = 0; AlreadyConfigured = @('blitz99') }
        $view = Get-TpmDgVoodoo2ResultView -Result $result
        $view.Title | Should -Match 'added to 3 games'
        $view.Title | Should -Match '1 game already had every dgVoodoo2 file'
        $view.Title | Should -Match 'blitz99'
    }
    It 'says nothing extra when every selected game was changed' {
        $result = [pscustomobject]@{ DeploymentDetails = @([pscustomobject]@{ Game = 'a' }); SkipDetails = @(); NoOp = $false; PresetOverrides = 0; AlreadyConfigured = @() }
        (Get-TpmDgVoodoo2ResultView -Result $result).Title | Should -Not -Match 'already had'
    }
    It 'lets the user go back from an optional-step question with B' {
        $script:Answers.Clear(); $script:Answers.Enqueue('b')
        Read-TpmOptionalStepChoice -Step GpuFix -Default '' -AllowBack | Should -Be 'B'
    }
    It 'asks again after an answer that is not Y, N or B' {
        $script:Answers.Clear(); $script:Answers.Enqueue('x'); $script:Answers.Enqueue('n')
        Read-TpmOptionalStepChoice -Step DgVoodoo2 -Default 'N' -AllowBack | Should -Be 'N'
    }
    It 'goes back from GPU fix setup to dgVoodoo2, and from there to ReShade' {
        $script:Steps = [System.Collections.Generic.List[string]]::new()
        $script:Answers.Clear()
        foreach ($answer in @('N', 'N', 'B', 'B', 'N', 'N', 'N')) { $script:Answers.Enqueue($answer) }
        Mock Read-TpmOptionalStepChoice {
            [void]$script:Steps.Add($Step)
            $script:Answers.Dequeue()
        }
        $optionalStepFrom = 1
        $onboardingSummaries = [System.Collections.Generic.List[string]]::new()
        & $script:OptionalSetup
        ($script:Steps -join ',') | Should -BeExactly 'ReShade,DgVoodoo2,GpuFix,DgVoodoo2,ReShade,DgVoodoo2,GpuFix'
    }
}

Describe 'ReShade one-by-one questions: Back returns to the previous game (issue 416)' {
    BeforeAll {
        $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'TeknoParrot-Manager.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
        foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Read-TpmReShadeOneByOneAnswers', 'Get-TpmAnswerHelp') }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
        function Get-TpmGameTitle { param($Name) return "Title $Name" }
        $script:Replies = New-Object System.Collections.Queue
        $script:Prompts = New-Object System.Collections.Generic.List[string]
        function Read-TpmChoice { param($Prompt, $Choices, $Default) [void]$script:Prompts.Add($Prompt); return [string]$script:Replies.Dequeue() }
        $script:Games = @([pscustomobject]@{ BaseName = 'one' }, [pscustomobject]@{ BaseName = 'two' }, [pscustomobject]@{ BaseName = 'three' })
        function Start-Replies { param([string[]]$Answers) $script:Replies.Clear(); $script:Prompts.Clear(); foreach ($a in $Answers) { $script:Replies.Enqueue($a) } }
    }

    It 'Back on the second game asks the first game again and keeps the new answer' {
        Start-Replies 'Y', 'B', 'N', 'Y', 'Y'
        $r = Read-TpmReShadeOneByOneAnswers -Games $script:Games
        $r.BackedOut | Should -BeFalse
        $r.Answers['one'] | Should -BeFalse
        $r.Answers['two'] | Should -BeTrue
        $r.Answers['three'] | Should -BeTrue
        $script:Prompts.Count | Should -Be 5
        $script:Prompts[2] | Should -Be '  Install for Title one? (game 1 of 3) Y = Yes, install it. N = No, skip this game. B = Go back. Just pressing Enter means Y.'
    }
    It 'Back on the first game leaves the questions without any answers' {
        Start-Replies 'B'
        $r = Read-TpmReShadeOneByOneAnswers -Games $script:Games
        $r.BackedOut | Should -BeTrue
        $r.Answers.Count | Should -Be 0
    }
    It 'asks every game with the same wording and counts them' {
        Start-Replies 'Y', 'N', 'Y'
        [void](Read-TpmReShadeOneByOneAnswers -Games $script:Games)
        $script:Prompts[1] | Should -Be '  Install for Title two? (game 2 of 3) Y = Yes, install it. N = No, skip this game. B = Go back. Just pressing Enter means Y.'
        $script:Prompts[2] | Should -Be '  Install for Title three? (game 3 of 3) Y = Yes, install it. N = No, skip this game. B = Go back. Just pressing Enter means Y.'
    }
}
