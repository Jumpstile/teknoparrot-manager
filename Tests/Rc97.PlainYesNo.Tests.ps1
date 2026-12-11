#Requires -Module Pester

# RC9.7 PROMPTS1: the yes/no questions that were reworded say in plain words what each letter does, with the same words wherever the same
# kind of answer is asked, and they say what a bare Enter does only when the code really does that.
# The product is never run: function definitions are taken from the parsed script (AST). The console reader is a stub.
# What this CANNOT prove: how the line looks in a real console window (a long question wraps there).

BeforeAll {
    $scriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $script:PyAst = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The production script could not be parsed.' }
    foreach ($name in @('Get-TpmAnswerHelp', 'Format-TpmYesNoPrompt', 'Read-TpmYesNo', 'Read-TpmCrosshairYesNo')) {
        $node = $script:PyAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
        if (-not $node) { throw "Function $name was not found in the production script." }
        . ([scriptblock]::Create($node.Extent.Text))
    }
    # What Read-HostSafe does with an empty answer: the default, or nothing when the caller gave none ('' stays '').
    function Read-HostSafe {
        param([string]$Prompt, [string]$Default = $null)
        [void]$script:PySeen.Add($Prompt)
        $typed = [string]$script:PyTyped.Dequeue()
        if ($typed -eq '' -and $null -ne $Default) { return $Default }
        return $typed
    }
    function Read-TpmWorkflowInput { param($Context, [string]$Prompt) throw 'The workflow reader is not part of these tests.' }

    # The argument text of a named parameter of one command in the parsed script ('' when it is not given).
    function Get-PyArgument {
        param($Call, [string]$Name)
        $elements = @($Call.CommandElements)
        for ($i = 0; $i -lt $elements.Count; $i++) {
            if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$i].ParameterName -eq $Name) {
                $argument = if ($null -ne $elements[$i].Argument) { $elements[$i].Argument } elseif (($i + 1) -lt $elements.Count) { $elements[$i + 1] } else { $null }
                if ($null -eq $argument) { return '<switch>' }
                if ($argument -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return [string]$argument.Value }
                return [string]$argument.Extent.Text
            }
        }
        return ''
    }
    function Get-PyPromptCalls {
        param([string]$Stem)
        return @($script:PyAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Read-TpmYesNo', 'Read-TpmCrosshairYesNo') -and
            ((Get-PyArgument -Call $n -Name 'Prompt').Trim() -ceq $Stem)
        }, $true))
    }
}

Describe 'The words after a yes/no question' {
    It 'says what Y and N do and what a bare Enter does, for a question the player says yes or no to' {
        # Mutation: change a word, drop the Enter sentence, or state a different default than the one given.
        Format-TpmYesNoPrompt -Prompt '  Undo these bezels?' -Default 'N' -Kind Action |
            Should -BeExactly '  Undo these bezels? Y = Yes, do it. N = No, leave it as it is. Just pressing Enter means N.'
        Format-TpmYesNoPrompt -Prompt 'Apply it?' -Default 'Y' |
            Should -BeExactly 'Apply it? Y = Yes, do it. N = No, leave it as it is. Just pressing Enter means Y.'
    }

    It 'says nothing about Enter when the question has no default, because Enter does nothing there' {
        # Mutation: always add an Enter sentence -> the screen promises a default the code does not have.
        $shown = Format-TpmYesNoPrompt -Prompt 'Set up PostgreSQL now?' -Kind Action
        $shown | Should -BeExactly 'Set up PostgreSQL now? Y = Yes, do it. N = No, leave it as it is.'
        $shown | Should -Not -Match 'Enter'
    }

    It 'uses plain Yes and No for a question about the player''s own setup' {
        Format-TpmYesNoPrompt -Prompt 'Do you have the saved-files set?' -Default 'N' -Kind Fact |
            Should -BeExactly 'Do you have the saved-files set? Y = Yes. N = No. Just pressing Enter means N.'
    }

    It 'adds D when the caller offers details, and keeps B before D for the optional steps' {
        Format-TpmYesNoPrompt -Prompt 'Tidy up now?' -Default 'N' -Details |
            Should -BeExactly 'Tidy up now? Y = Yes, do it. N = No, leave it as it is. D = Show the details. Just pressing Enter means N.'
        Format-TpmYesNoPrompt -Prompt 'Set up now?' -Default 'N' -Details -Words ([ordered]@{ B = 'Go back one step.'; D = 'Show what this is.' }) |
            Should -BeExactly 'Set up now? Y = Yes, do it. N = No, leave it as it is. B = Go back one step. D = Show what this is. Just pressing Enter means N.'
    }

    It 'lets a question replace the words of one letter and keeps the rest' {
        Format-TpmYesNoPrompt -Prompt 'Keep the pictures you already have?' -Default 'Y' -Words @{ N = 'No, replace them.' } |
            Should -BeExactly 'Keep the pictures you already have? Y = Yes, do it. N = No, replace them. Just pressing Enter means Y.'
    }

    It 'asks lettered answers printed above with the same Enter words as the update question' {
        # Who it protects: the player who sees the update question and a plain Y/N question in one run and must read the same sentence.
        # Mutation: reword either one without the other.
        $update = $script:PyAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Read-TpmManagerUpdateChoice' }, $true)
        $literal = @($update.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -like '*Type Y, N, V or D*' }, $true))
        $literal.Count | Should -Be 1
        (Get-TpmAnswerHelp -Letters 'Y', 'N', 'V', 'D' -Default 'N') | Should -BeExactly ([string]$literal[0].Value).Trim()
        Get-TpmAnswerHelp -Letters 'Y', 'P', 'N' -Default 'P' | Should -BeExactly 'Type Y, P or N, then press Enter. Just pressing Enter means P.'
        Get-TpmAnswerHelp -Letters 'Y', 'N' | Should -BeExactly 'Type Y or N, then press Enter.'
    }
}

Describe 'What the screen says Enter does is what Enter does' {
    BeforeEach {
        $script:PySeen = New-Object System.Collections.Generic.List[string]
        $script:PyTyped = New-Object 'System.Collections.Generic.Queue[string]'
        Mock Write-Host {}
    }

    It 'with default <Default>: Enter gives <Default> and the question says so' -ForEach @(
        @{ Default = 'Y' }
        @{ Default = 'N' }
    ) {
        # Mutation: say one letter and pick the other.
        $script:PyTyped.Enqueue('')
        (Read-TpmYesNo -Prompt '  Open it now?' -Default $Default -AnswerKind Action) | Should -BeExactly $Default
        $script:PySeen[0] | Should -Match ('Just pressing Enter means {0}\.$' -f $Default)
        $script:PySeen[0] | Should -Match '^  Open it now\? Y = Yes, do it\. N = No, leave it as it is\.'
    }

    It 'with no default: Enter is refused, the question says nothing about Enter, and the next Y is taken' {
        $script:PyTyped.Enqueue('')
        $script:PyTyped.Enqueue('y')
        (Read-TpmYesNo -Prompt '  Set up PostgreSQL now?' -AnswerKind Action) | Should -BeExactly 'Y'
        $script:PySeen.Count | Should -Be 2
        $script:PySeen[0] | Should -Not -Match 'Enter'
    }

    It 'D shows the details and asks the same question again' {
        $script:PyDetails = 0
        $script:PyTyped.Enqueue('d')
        $script:PyTyped.Enqueue('n')
        (Read-TpmYesNo -Prompt 'Make these changes?' -Default 'N' -AnswerKind Action -DetailsAction { $script:PyDetails++ }) | Should -BeExactly 'N'
        $script:PyDetails | Should -Be 1
        $script:PySeen.Count | Should -Be 2
        $script:PySeen[1] | Should -BeExactly $script:PySeen[0]
        $script:PySeen[0] | Should -Match 'D = Show the details\.'
    }

    It 'a question given neither -AnswerKind nor -AnswerWords is shown exactly as written' {
        # Who it protects: the ReShade update question and any prompt a later change writes in full: its own words are not repeated after it.
        $script:PyTyped.Enqueue('')
        (Read-TpmYesNo -Prompt '  [Y] Yes, update now  [N] No, keep this version  Choice, default Y' -Default 'Y') | Should -BeExactly 'Y'
        $script:PySeen[0] | Should -BeExactly '  [Y] Yes, update now  [N] No, keep this version  Choice, default Y'
    }

    It 'the details of a question still see the variables of the code that asked (Kind, Words)' {
        # Who it protects: the LaunchBox screens, whose D details read $Kind from the function that asks the question. The reader runs the details
        # inside itself, so a parameter of the reader named Kind or Words would hide the caller's value and the details would come out empty.
        # Mutation: name the reader's parameters Kind and Words again.
        function Show-PyDetailsOf { param($Kind, $Words) Read-TpmYesNo -Prompt 'Make these changes?' -Default 'N' -AnswerKind Action -DetailsAction { $script:PySawKind = $Kind; $script:PySawWords = $Words } }
        $script:PySawKind = $null
        $script:PySawWords = $null
        $script:PyTyped.Enqueue('d')
        $script:PyTyped.Enqueue('n')
        Show-PyDetailsOf -Kind 'Player' -Words 'from the caller' | Out-Null
        $script:PySawKind | Should -BeExactly 'Player'
        $script:PySawWords | Should -BeExactly 'from the caller'
    }

    It 'the crosshair question says Y and keeps Y as its default' {
        $script:PyTyped.Enqueue('')
        (Read-TpmCrosshairYesNo -Prompt '  Apply these crosshairs?' -Default 'Y') | Should -BeExactly 'Y'
        $script:PySeen[0] | Should -BeExactly '  Apply these crosshairs? Y = Yes, do it. N = No, leave it as it is. Just pressing Enter means Y.'
    }
}

Describe 'The reworded questions keep their letters and defaults' {
    It '<Stem> keeps default <Default> and asks with the plain words' -ForEach @(
        @{ Stem = 'Undo these bezels?'; Default = "N" }
        @{ Stem = 'Go ahead?'; Default = "Y" }
        @{ Stem = 'Copy the saved files for these games?'; Default = "Y" }
        @{ Stem = 'Do you have the saved-files set?'; Default = "N" }
        @{ Stem = 'Keep the pictures you already have?'; Default = "Y" }
        @{ Stem = 'Also update the TeknoParrot playlists and Needs setup notes now?'; Default = "Y" }
        @{ Stem = 'Set up PostgreSQL now?'; Default = '' }
        @{ Stem = 'Use these settings?'; Default = '' }
        @{ Stem = 'Apply these crosshairs?'; Default = "Y" }
    ) {
        # Who it protects: the player who answers by pressing Enter. Mutation: change a default while rewording the line, or drop the words.
        $calls = @(Get-PyPromptCalls -Stem $Stem)
        $calls.Count | Should -Be 1 -Because "the question '$Stem' is asked at one place"
        (Get-PyArgument -Call $calls[0] -Name 'Default') | Should -BeExactly $Default
        # The reader that composes the words is asked for them: -AnswerKind or -AnswerWords (the crosshair reader always does).
        $asksForWords = ($calls[0].GetCommandName() -eq 'Read-TpmCrosshairYesNo') -or ((Get-PyArgument -Call $calls[0] -Name 'AnswerKind') -ne '') -or ((Get-PyArgument -Call $calls[0] -Name 'AnswerWords') -ne '')
        $asksForWords | Should -BeTrue
    }

    It 'every question that builds its Enter words by hand uses the same letter as its own default' {
        # Who it protects: a lettered list printed above a question with the line "Just pressing Enter means X". The two letters are typed twice
        # in the code, so a change to one must not leave the screen saying something else than Enter does.
        $helpers = @($script:PyAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-TpmAnswerHelp' }, $true))
        $helpers.Count | Should -BeGreaterThan 5
        $checked = 0
        foreach ($helper in $helpers) {
            $parent = $helper.Parent
            while ($null -ne $parent -and -not ($parent -is [System.Management.Automation.Language.CommandAst] -and $parent.GetCommandName() -in @('Read-TpmYesNo', 'Read-TpmChoice'))) { $parent = $parent.Parent }
            if ($null -eq $parent) { continue }
            (Get-PyArgument -Call $helper -Name 'Default') | Should -BeExactly (Get-PyArgument -Call $parent -Name 'Default') -Because ('the question at line {0}' -f $parent.Extent.StartLineNumber)
            $checked++
        }
        $checked | Should -BeGreaterThan 5
    }
}
