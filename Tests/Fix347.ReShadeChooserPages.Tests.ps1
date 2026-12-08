#Requires -Module Pester
# Issue 347 (347-A): the ReShade terminal chooser must fit the window. A short window shows a compact list or one page of the list
# (M shows the next page); the prompt, Current selection and Choose rows always stay on screen. The crosshair preview window is kept on
# the screen it opens on. Fake-only: a character-cell console surface drives the real chooser, the real input loop and the real redraw
# code; fake form objects stand in for the WinForms windows. No real console, no TeknoParrot, no network, no game folder.
# What this CANNOT prove: how a real Windows Terminal or conhost window paints and scrolls, and how WinForms scales at 100 to 200
# percent; steps 149 and 150 of docs\RC9-OWNER-TEST-PLAN.md are the proof for those.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX347 bootstrap could not parse the production script.' }
    $functionFile = Join-Path $TestDrive 'fix347-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    Get-Module -Name TpmProgress -All | Remove-Module -Force -ErrorAction SilentlyContinue
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:ProductionSource = [System.IO.File]::ReadAllText($scriptPath)
    $script:DisplayVersion = 'v1.0 RC8'
    $script:ActiveTpmWorkflowStatus = $null
    $script:TpmWorkflowRendering = $false
    $script:logPath = Join-Path $TestDrive 'fix347.log'
    $script:logWarnShown = $false
    $script:f347Profiles = @(Get-TpmReShadeProfiles | Where-Object { -not $_.RequiresHdr })
}

Describe 'FIX347 the chooser view fits the window (pure rows)' {
    BeforeAll {
        # Every row of a view as one list: intro, list, bottom, in the order they are drawn.
        function Get-F347AllRows {
            param($View)
            return @(@($View.Intro) + @($View.Rows) + @($View.Bottom))
        }
        function Get-F347Metrics {
            param([int]$Width, [int]$Height)
            return [pscustomobject]@{ Width = $Width; Left = 0; Top = 0; Height = $Height; BufferWidth = $Width; BufferHeight = $Height }
        }
    }

    It 'needs no more than Height - 1 rows with its prompt row, and no row wider than Width - 1, at <Width>x<Height> (<Tier>)' -ForEach @(
        @{ Width = 80; Height = 15; Tier = 'Paged' }
        @{ Width = 120; Height = 15; Tier = 'Paged' }
        @{ Width = 80; Height = 25; Tier = 'Paged' }
        @{ Width = 120; Height = 25; Tier = 'Paged' }
        @{ Width = 80; Height = 60; Tier = 'Compact' }
        @{ Width = 120; Height = 60; Tier = 'Compact' }
        @{ Width = 80; Height = 100; Tier = 'Full' }
        @{ Width = 120; Height = 100; Tier = 'Full' }
    ) {
        # Mutation: make the budget ignore the bottom rows (Current selection, Choose, prompt) in Get-TpmReShadeChooserView -> the
        # prompt row falls below the last row of a short window.
        # Mutation: build the compact rows without -TextWidth -> a long title is wider than Width - 1.
        foreach ($selectedId in @('', 'Original', 'Levels', 'CrtGlow')) {
            $selected = if ($selectedId) { Get-TpmReShadeProfile -ProfileId $selectedId } else { $null }
            $first = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $selected -Metrics (Get-F347Metrics -Width $Width -Height $Height) -Page 0
            $first.Tier | Should -Be $Tier -Because "$Width x $Height"
            for ($page = 1; $page -le $first.PageCount; $page++) {
                $view = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $selected -Metrics (Get-F347Metrics -Width $Width -Height $Height) -Page $page
                $rows = @(Get-F347AllRows -View $view)
                # A row longer than Width - 1 is cut into several rows by the writer (as before); only the compact and paged rows are all short.
                $drawn = 1
                foreach ($row in $rows) {
                    $length = ([string]$row.Text).Length
                    $drawn += [Math]::Max(1, [int][Math]::Ceiling($length / [double]($Width - 1)))
                    if ($view.Tier -ne 'Full') { $length | Should -BeLessOrEqual ($Width - 1) -Because "a row at $Width columns: '$($row.Text)'" }
                }
                $drawn | Should -BeLessOrEqual ($Height - 1) -Because "$Width x $Height page $page selected '$selectedId': the rows and the prompt leave the last window row free"
            }
        }
    }

    It 'gives the whole intro and menu, row for row as before, when the window is tall enough, and the same with an unknown height' {
        # Mutation: choose Compact whenever the height is known -> Rows lose the descriptions and blank rows of today's menu.
        $selected = Get-TpmReShadeProfile -ProfileId 'ClassicCrt'
        foreach ($metrics in @((Get-F347Metrics -Width 120 -Height 100), (Get-F347Metrics -Width 120 -Height 0), $null)) {
            $width = if ($metrics) { [int]$metrics.Width } else { 0 }
            $textWidth = if ($width -gt 1) { $width - 1 } else { 0 }
            $view = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $selected -Metrics $metrics
            $view.Tier | Should -Be 'Full'
            $view.PageCount | Should -Be 1
            $todayMenu = @(Get-TpmReShadeTerminalMenuLines -Selectable $script:f347Profiles -Selected $selected -TextWidth $textWidth)
            $view.Rows.Count | Should -Be $todayMenu.Count
            for ($i = 0; $i -lt $todayMenu.Count; $i++) {
                foreach ($name in @('Text', 'Color', 'ProfileId', 'Kind')) { [string]$view.Rows[$i].$name | Should -BeExactly ([string]$todayMenu[$i].$name) -Because "row $i $name" }
            }
            @($view.Intro | ForEach-Object { [string]$_.Text }) | Should -Be @(Get-TpmReShadeChooserIntroLines | ForEach-Object { [string]$_.Text })
            $bottom = @($view.Bottom | ForEach-Object { [string]$_.Text })
            $bottom[0] | Should -BeExactly '  Current selection: Classic Arcade CRT [CRT Lottes]'
            @($view.Bottom | Where-Object { $_.Kind -eq 'About' }).Count | Should -Be 0
            @($view.Bottom | Where-Object { $_.Kind -eq 'Choose' } | Where-Object { $_.Text -match '\[M\]' }).Count | Should -Be 0
        }
    }

    It 'numbers every profile the same on every page, never numbers a heading, and shows each profile on exactly one page' -ForEach @(
        @{ Width = 80; Height = 15 }
        @{ Width = 120; Height = 25 }
        @{ Width = 40; Height = 25 }
        @{ Width = 120; Height = 60 }
        @{ Width = 120; Height = 100 }
    ) {
        # Mutation: restart the numbering on each page, or number a heading, in Get-TpmReShadeChooserView.
        $orderedIds = @($script:f347Profiles | ForEach-Object { [string]$_.ProfileId })
        $seen = New-Object System.Collections.Generic.List[string]
        $first = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $null -Metrics (Get-F347Metrics -Width $Width -Height $Height) -Page 1
        for ($page = 1; $page -le $first.PageCount; $page++) {
            $view = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $null -Metrics (Get-F347Metrics -Width $Width -Height $Height) -Page $page
            foreach ($row in @($view.Rows)) {
                if ($row.Kind -eq 'Title') {
                    $number = [int]([regex]::Match([string]$row.Text, '^\s*\[(\d+)\]').Groups[1].Value)
                    $number | Should -Be (1 + [Array]::IndexOf($orderedIds, [string]$row.ProfileId)) -Because "page $page row '$($row.Text)'"
                    [void]$seen.Add([string]$row.ProfileId)
                } else {
                    [string]$row.ProfileId | Should -BeExactly '' -Because 'a heading or a wrapped row selects nothing'
                    if ($row.Text -match '^\s*\[\d+\]') { throw "a row that is not a profile title starts with a number: '$($row.Text)'" }
                }
            }
        }
        @($seen) | Should -Be $orderedIds -Because 'every profile is shown once, in list order, across the pages'
    }

    It 'shows the page that holds the chosen profile first, marks it, and describes it in at most two rows' {
        # Mutation: always return page 1 for -Page 0 -> a chosen profile on page 2 is not on the first screen.
        $metrics = Get-F347Metrics -Width 120 -Height 25
        foreach ($profileId in @('Original', 'Levels', 'CrtGlow', 'Crisp3d')) {
            $selected = Get-TpmReShadeProfile -ProfileId $profileId
            $view = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $selected -Metrics $metrics -Page 0
            $view.Tier | Should -Be 'Paged'
            $titles = @($view.Rows | Where-Object { $_.Kind -eq 'Title' -and $_.ProfileId -eq $profileId })
            $titles.Count | Should -Be 1 -Because "$profileId is on the first screen"
            $titles[0].Text | Should -Match '^\s*\[\d+\] \* ' -Because "$profileId carries the marker"
            $about = @($view.Bottom | Where-Object { $_.Kind -eq 'About' })
            $about.Count | Should -BeIn @(1, 2)
            $about[0].Text | Should -Match '^  About it: '
            $view.Rows[0].Text | Should -BeExactly ('  ReShade profiles (page {0} of {1})' -f $view.Page, $view.PageCount)
        }
        $levels = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected (Get-TpmReShadeProfile -ProfileId 'Levels') -Metrics $metrics -Page 0
        $levels.Page | Should -Be $levels.PageCount -Because 'the last profile is on the last page'
        (Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $null -Metrics $metrics -Page 99).Page | Should -Be $levels.PageCount -Because 'a page past the end is the last page'
        @((Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $null -Metrics $metrics -Page 0).Bottom | Where-Object { $_.Kind -eq 'About' }).Count | Should -Be 0 -Because 'nothing is chosen yet'
    }

    It 'offers the M key only when the list has more than one page' {
        # Mutation: always pass -More to Get-TpmReShadeChooseLines in Get-TpmReShadeChooserView -> Compact and Full advertise a key that does nothing.
        foreach ($case in @(@{ Height = 25; More = $true }, @{ Height = 60; More = $false }, @{ Height = 100; More = $false })) {
            $view = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $null -Metrics (Get-F347Metrics -Width 120 -Height $case.Height)
            @($view.Bottom | Where-Object { $_.Kind -eq 'Choose' -and $_.Text -match '\[M\] More profiles' }).Count | Should -Be ([int]$case.More) -Because "height $($case.Height)"
        }
    }
}

Describe 'FIX347 the chooser on a short window (fake console surface)' {
    BeforeAll {
        # A character-cell console. "WindowsTerminal": the buffer is the window, rows scroll off the top. "Conhost": a tall buffer and a
        # window that follows the cursor.
        function New-F347Surface {
            param([int]$Width = 120, [int]$Height = 30, [ValidateSet('WindowsTerminal', 'Conhost')][string]$Kind = 'WindowsTerminal')
            $rowsInBuffer = if ($Kind -eq 'WindowsTerminal') { $Height } else { 400 }
            $rows = New-Object 'string[]' $rowsInBuffer
            for ($i = 0; $i -lt $rowsInBuffer; $i++) { $rows[$i] = '' }
            return @{ Kind = $Kind; Width = $Width; Height = $Height; BufferHeight = $rowsInBuffer; Rows = $rows; Row = 0; Col = 0; Top = 0 }
        }
        function Move-F347NextRow {
            $s = $script:surface
            $s.Col = 0
            if ($s.Row -lt $s.BufferHeight - 1) {
                $s.Row++
            } else {
                for ($i = 1; $i -lt $s.BufferHeight; $i++) { $s.Rows[$i - 1] = $s.Rows[$i] }
                $s.Rows[$s.BufferHeight - 1] = ''
            }
            if ($s.Row -gt $s.Top + $s.Height - 1) { $s.Top = $s.Row - $s.Height + 1 }
        }
        function Add-F347Text {
            param([AllowEmptyString()][string]$Text)
            $s = $script:surface
            foreach ($ch in $Text.ToCharArray()) {
                if ($ch -eq [char]13) { $s.Col = 0; continue }
                if ($ch -eq [char]10) { Move-F347NextRow; continue }
                if ($ch -eq [char]8) { if ($s.Col -gt 0) { $s.Col-- }; continue }
                if ($s.Col -ge $s.Width) { Move-F347NextRow }
                $line = ([string]$s.Rows[$s.Row]).PadRight($s.Width)
                $s.Rows[$s.Row] = $line.Substring(0, $s.Col) + [string]$ch + $line.Substring($s.Col + 1)
                $s.Col++
            }
        }
        function Save-F347Snapshot {
            param([string]$Name)
            $s = $script:surface
            $window = @(for ($r = $s.Top; $r -lt $s.Top + $s.Height; $r++) { ([string]$s.Rows[$r]).TrimEnd() })
            $script:snap[$Name] = [pscustomobject]@{ Window = $window; Top = $s.Top; Height = $s.Height; CursorRow = $s.Row; CursorLeft = $s.Col }
        }
        # A height-only or width change of the window, the way a conhost window follows its cursor.
        function Set-F347Size {
            param([int]$Width = 0, [int]$Height = 0)
            $s = $script:surface
            if ($Width -gt 0) { $s.Width = $Width }
            if ($Height -gt 0) {
                $s.Height = $Height
                if ($s.Row -gt $s.Top + $Height - 1) { $s.Top = $s.Row - $Height + 1 }
            }
        }
        function Install-F347SurfaceMocks {
            Mock Write-TpmConsoleText { Add-F347Text -Text $Text }
            Mock Write-Host { Add-F347Text -Text ([string]$Object + $(if ($NoNewline) { '' } else { "`n" })) }
            Mock Get-TpmConsoleCursorPosition { [pscustomobject]@{ Left = $script:surface.Col; Top = $script:surface.Row } }
            Mock Set-TpmConsoleCursorPosition {
                $s = $script:surface
                if ($Left -lt 0 -or $Left -ge $s.Width -or $Top -lt 0 -or $Top -ge $s.BufferHeight) { throw 'cursor outside the console buffer' }
                $s.Col = $Left
                $s.Row = $Top
                if ($s.Row -lt $s.Top) { $s.Top = $s.Row } elseif ($s.Row -gt $s.Top + $s.Height - 1) { $s.Top = $s.Row - $s.Height + 1 }
            }
            Mock Get-TpmConsoleMetrics { $s = $script:surface; [pscustomobject]@{ Width = $s.Width; Left = 0; Top = $s.Top; Height = $s.Height; BufferWidth = $s.Width; BufferHeight = $s.BufferHeight } }
            Mock Read-TpmConsoleRowText {
                $s = $script:surface
                if ($Row -lt 0 -or $Row -ge $s.BufferHeight) { throw 'row outside the console buffer' }
                ([string]$s.Rows[$Row]).PadRight($Left + $Width).Substring($Left, $Width)
            }
            Mock Test-TpmConsoleInputRedirected { $false }
            Mock Start-Sleep {}
            Mock Write-Log {}
            # The prompt after a numbered choice (no key polling); the scripted answer is read from the queue, else the chooser ends.
            Mock Read-HostSafe { if ($script:hostAnswers.Count -gt 0) { return $script:hostAnswers.Dequeue() }; $script:exhausted = $true; 'B' }
            Mock Get-TpmReShadeHdrGate { [pscustomobject]@{ State = 'HIDDEN'; Visible = $false; Enabled = $false; Reason = 'test'; Fingerprint = '' } }
            Mock Clear-TpmReShadeChooserScreen {
                $s = $script:surface
                for ($r = 0; $r -lt $s.BufferHeight; $r++) { $s.Rows[$r] = '' }
                $s.Row = 0; $s.Col = 0; $s.Top = 0
            }
        }
        # Steps: $null = idle poll, 'text' = typed characters, 'ENTER', 'BS', scriptblock = run it, then the input loop polls.
        function Set-F347Script {
            param([object[]]$Steps)
            $script:steps = New-Object 'System.Collections.Generic.Queue[object]'
            foreach ($step in $Steps) { $script:steps.Enqueue($step) }
            $script:pendingKeys = New-Object 'System.Collections.Generic.Queue[object]'
            Mock Test-TpmConsoleKeyAvailable {
                if ($script:pendingKeys.Count -gt 0) { return $true }
                if ($script:steps.Count -eq 0) { throw 'FIX347 console script exhausted' }
                $next = $script:steps.Dequeue()
                if ($next -is [scriptblock]) { & $next; return $false }
                if ($null -eq $next) { return $false }
                if ($next -eq 'ENTER') { $script:pendingKeys.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Enter; KeyChar = [char]13 }); return $true }
                if ($next -eq 'BS') { $script:pendingKeys.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::Backspace; KeyChar = [char]8 }); return $true }
                foreach ($ch in ([string]$next).ToCharArray()) { $script:pendingKeys.Enqueue([pscustomobject]@{ Key = [ConsoleKey]::D1; KeyChar = $ch }) }
                return $true
            }
            Mock Read-TpmConsoleKey { $script:pendingKeys.Dequeue() }
        }
        function New-F347Session {
            return [hashtable]::Synchronized(@{ Initialized = $true; Closed = $false; PreviewEnabled = $true; SelectedProfileId = 'Original'; Profiles = $script:f347Profiles; ProfileSelector = $null; ProfileSelectorUpdating = $false; Refresh = { $true } })
        }
        # The rows the view must have put on the window just above the prompt: list, bottom rows, then the prompt with its typed text.
        function Assert-F347Screen {
            param($Snapshot, $Selected, [int]$Page, [string]$PromptText, [string]$Tier = 'Paged')
            $metrics = [pscustomobject]@{ Width = $script:surface.Width; Left = 0; Top = 0; Height = $Snapshot.Height; BufferWidth = $script:surface.Width; BufferHeight = $Snapshot.Height }
            $view = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $Selected -Metrics $metrics -Page $Page
            $view.Tier | Should -Be $Tier
            $expected = @(@($view.Rows) + @($view.Bottom) | ForEach-Object { ([string]$_.Text).TrimEnd() }) + @($PromptText.TrimEnd())
            $window = @($Snapshot.Window)
            $promptIndex = [int]$Snapshot.CursorRow - [int]$Snapshot.Top
            $promptIndex | Should -BeLessOrEqual ($Snapshot.Height - 1) -Because 'the prompt row is on the screen'
            $start = $promptIndex - $expected.Count + 1
            $start | Should -BeGreaterOrEqual 0 -Because 'the whole page, Current selection, Choose rows and prompt are inside the window'
            for ($i = 0; $i -lt $expected.Count; $i++) { $window[$start + $i] | Should -BeExactly $expected[$i] -Because "window row $($start + $i)" }
            $Snapshot.CursorLeft | Should -Be $PromptText.Length
            return $view
        }
    }
    BeforeEach {
        $script:exhausted = $false
        $script:snap = @{}
        $script:hostAnswers = New-Object 'System.Collections.Generic.Queue[string]'
        $script:surface = New-F347Surface
        Install-F347SurfaceMocks
    }
    AfterEach { $script:exhausted | Should -BeFalse -Because 'the scripted console must not run out of steps' }

    It 'picks the same profile as before for every number 1 to 17 typed from page 1 of a short window' {
        # Mutation: number the profiles per page, or look the typed number up in the rows of the page, in Read-TpmReShadeTerminalProfile.
        $script:surface = New-F347Surface -Width 120 -Height 20
        $first = Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $null -Metrics ([pscustomobject]@{ Width = 120; Height = 20 }) -Page 1
        $first.Tier | Should -Be 'Paged'
        $first.PageCount | Should -BeGreaterThan 1
        for ($number = 1; $number -le $script:f347Profiles.Count; $number++) {
            $script:surface = New-F347Surface -Width 120 -Height 20
            Set-F347Script -Steps @($null, ([string]$number), 'ENTER')
            $script:hostAnswers.Enqueue('U')
            $result = Read-TpmReShadeTerminalProfile -Profiles $script:f347Profiles -DefaultProfileId 'Original'
            $result.Cancelled | Should -BeFalse
            $result.SelectedProfile.ProfileId | Should -BeExactly ([string]$script:f347Profiles[$number - 1].ProfileId) -Because "number $number"
        }
    }

    It 'redraws the screen as one page when the window gets shorter, and keeps the typed text (<Kind>)' -ForEach @(
        @{ Kind = 'Conhost' }
    ) {
        # Mutation: draw Get-TpmReShadeTerminalMenuLines directly in Update-TpmReShadeTerminalLayoutAfterResize (the old full list) -> the
        # list is taller than the 20-row window and the page heading and Current selection scroll away.
        $script:surface = New-F347Surface -Width 120 -Height 60 -Kind $Kind
        Set-F347Script -Steps @($null, '1', { Save-F347Snapshot 'Before' }, { Set-F347Size -Height 20 }, $null, { Save-F347Snapshot 'After' }, 'BS', 'B', 'ENTER')
        $result = Read-TpmReShadeTerminalProfile -Profiles $script:f347Profiles -DefaultProfileId 'Original' -PreviewSession (New-F347Session)
        $result.Cancelled | Should -BeTrue
        $original = Get-TpmReShadeProfile -ProfileId 'Original'
        [void](Assert-F347Screen -Snapshot $script:snap['Before'] -Selected $original -Page 0 -PromptText '  Choice: 1' -Tier 'Compact')
        $view = Assert-F347Screen -Snapshot $script:snap['After'] -Selected $original -Page 0 -PromptText '  Choice: 1' -Tier 'Paged'
        $script:snap['After'].Window[0] | Should -BeExactly ('  ReShade profiles (page {0} of {1})' -f $view.Page, $view.PageCount) -Because 'the cleared window starts with the page heading'
    }

    It 'draws a profile chosen in the preview window on the page that holds it, with its marker, Current selection and About it' {
        # Mutation: keep the page the user was on (or use the in-place marker update) when the selection changes -> the new marker row is
        # not on the screen and Current selection still names the old profile.
        $script:surface = New-F347Surface -Width 120 -Height 25
        $session = New-F347Session
        Set-F347Script -Steps @($null, '1', { Save-F347Snapshot 'Before' }, { $session['SelectedProfileId'] = 'Levels' }, $null, { Save-F347Snapshot 'After' }, 'BS', 'U', 'ENTER')
        $result = Read-TpmReShadeTerminalProfile -Profiles $script:f347Profiles -DefaultProfileId 'Original' -PreviewSession $session
        $result.SelectedProfile.ProfileId | Should -Be 'Levels'
        $levels = Get-TpmReShadeProfile -ProfileId 'Levels'
        $before = Assert-F347Screen -Snapshot $script:snap['Before'] -Selected (Get-TpmReShadeProfile -ProfileId 'Original') -Page 0 -PromptText '  Choice: 1'
        $before.Page | Should -Be 1
        $after = Assert-F347Screen -Snapshot $script:snap['After'] -Selected $levels -Page 0 -PromptText '  Choice: 1'
        $after.Page | Should -Be $after.PageCount -Because 'Levels is the last profile, on the last page'
        @($script:snap['After'].Window | Where-Object { $_ -match '^\s*\[17\] \* Black/White Point Adjustment \[Levels\]$' }).Count | Should -Be 1
        @($script:snap['After'].Window | Where-Object { $_ -match '^\s*\[\d+\] \* ' }).Count | Should -Be 1 -Because 'one marker'
        @($script:snap['After'].Window | Where-Object { $_ -match '^  Current selection: Black/White Point Adjustment \[Levels\]$' }).Count | Should -Be 1
    }

    It 'shows the next page for M and goes back to page 1 after the last page, keeping the prompt and bottom rows on screen (<Kind>)' -ForEach @(
        @{ Kind = 'WindowsTerminal' }
        @{ Kind = 'Conhost' }
    ) {
        # Mutation: remove the 'M' branch from Read-TpmReShadeTerminalProfile -> "Invalid choice" and the page never changes.
        # Mutation: make the last page show page 2 again instead of page 1 -> the 'Wrapped' screen is on the wrong page.
        # Mutation: remove the Clear-TpmReShadeChooserScreen call before a repeated draw -> the old page stays above the new one (row 0 and the M count).
        $script:surface = New-F347Surface -Width 120 -Height 15 -Kind $Kind
        $original = Get-TpmReShadeProfile -ProfileId 'Original'
        $pageCount = (Get-TpmReShadeChooserView -Selectable $script:f347Profiles -Selected $original -Metrics ([pscustomobject]@{ Width = 120; Height = 15 }) -Page 1).PageCount
        $pageCount | Should -BeGreaterOrEqual 3 -Because 'the test needs a window with at least three pages'
        $plan = New-Object System.Collections.Generic.List[object]
        [void]$plan.Add($null)
        for ($page = 1; $page -le $pageCount; $page++) {
            [void]$plan.Add([scriptblock]::Create("Save-F347Snapshot 'P$page'"))
            [void]$plan.Add('M'); [void]$plan.Add('ENTER'); [void]$plan.Add($null)
        }
        [void]$plan.Add({ Save-F347Snapshot 'Wrapped' })
        [void]$plan.Add('B'); [void]$plan.Add('ENTER')
        Set-F347Script -Steps $plan.ToArray()
        $null = Read-TpmReShadeTerminalProfile -Profiles $script:f347Profiles -DefaultProfileId 'Original'
        for ($page = 1; $page -le $pageCount; $page++) {
            $view = Assert-F347Screen -Snapshot $script:snap["P$page"] -Selected $original -Page $page -PromptText '  Choice: '
            $view.Page | Should -Be $page
            # M clears the window first: the screen holds this page only, from row 0, with one Choose row that offers M.
            $script:snap["P$page"].Window[0] | Should -BeExactly ('  ReShade profiles (page {0} of {1})' -f $page, $pageCount)
            @($script:snap["P$page"].Window | Where-Object { $_ -match '\[M\] More profiles' }).Count | Should -Be 1 -Because "page $page offers M once"
        }
        $wrapped = Assert-F347Screen -Snapshot $script:snap['Wrapped'] -Selected $original -Page 1 -PromptText '  Choice: '
        $wrapped.Page | Should -Be 1
        $script:snap['Wrapped'].Window[0] | Should -BeExactly ('  ReShade profiles (page 1 of {0})' -f $pageCount)
    }

    It 'starts on the page that holds the profile chosen so far, and M continues from there' {
        # Mutation: always start on page 1 in Get-TpmReShadeChooserView -> the chosen last profile is not on the first screen.
        $script:surface = New-F347Surface -Width 120 -Height 25
        Set-F347Script -Steps @($null, { Save-F347Snapshot 'First' }, 'M', 'ENTER', $null, { Save-F347Snapshot 'Second' }, 'B', 'ENTER')
        $null = Read-TpmReShadeTerminalProfile -Profiles $script:f347Profiles -DefaultProfileId 'Levels'
        $levels = Get-TpmReShadeProfile -ProfileId 'Levels'
        $first = Assert-F347Screen -Snapshot $script:snap['First'] -Selected $levels -Page 0 -PromptText '  Choice: '
        $first.Page | Should -Be 2
        @($script:snap['First'].Window | Where-Object { $_ -match '^\s*\[17\] \* Black/White Point Adjustment' }).Count | Should -Be 1
        $second = Assert-F347Screen -Snapshot $script:snap['Second'] -Selected $levels -Page 1 -PromptText '  Choice: '
        $second.Page | Should -Be 1 -Because 'after the last page M goes back to page 1'
    }

    It 'lists M as a choice in the invalid-choice help only while the list has pages' {
        # Mutation: leave 'M' out of the invalid-choice help while paged, or add it when everything fits.
        foreach ($height in @(25, 100)) {
            $script:surface = New-F347Surface -Width 120 -Height $height -Kind 'Conhost'
            Set-F347Script -Steps @($null, 'X', 'ENTER')
            $script:hostAnswers.Enqueue('B')
            $null = Read-TpmReShadeTerminalProfile -Profiles $script:f347Profiles -DefaultProfileId 'Original'
            $help = @($script:surface.Rows | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -like 'Invalid choice.*' })
            if ($height -eq 25) { $help | Should -Contain 'Invalid choice. Use 1-17, U, S, N, R, B, D, L, or M.' }
            else { $help | Should -Contain 'Invalid choice. Use 1-17, U, S, N, R, B, D, or L.' }
        }
    }
}

Describe 'FIX347 the crosshair preview window stays on the screen' {
    BeforeAll {
        Add-Type -AssemblyName System.Drawing
        # A form that, like a WinForms Form, cannot be made smaller than its MinimumSize.
        function New-F347Form {
            param([int[]]$Bounds, [int[]]$Minimum)
            $form = [pscustomobject]@{ Left = $Bounds[0]; Top = $Bounds[1]; Width = $Bounds[2]; Height = $Bounds[3]; MinimumSize = [System.Drawing.Size]::new($Minimum[0], $Minimum[1]) }
            $form | Add-Member -MemberType ScriptMethod -Name SetBounds -Value {
                param($l, $t, $w, $h)
                $this.Left = $l; $this.Top = $t
                $this.Width = [Math]::Max([int]$w, [int]$this.MinimumSize.Width)
                $this.Height = [Math]::Max([int]$h, [int]$this.MinimumSize.Height)
            }
            return $form
        }
    }

    It 'shrinks a window whose minimum size is larger than the screen, and lowers that minimum so it stays that small' {
        # The crosshair window at 150 percent scaling on a 1366x768 screen: 1440x1080, minimum 1050x780, work area 1366x728.
        # Mutation: delete the MinimumSize lowering in Set-TpmReShadeGalleryFormFit -> the form cannot go below 780 high and ends below the work area.
        $form = New-F347Form -Bounds @(-37, -176, 1440, 1080) -Minimum @(1050, 780)
        $area = [pscustomobject]@{ Left = 0; Top = 0; Width = 1366; Height = 728 }
        Set-TpmReShadeGalleryFormFit -Form $form -WorkArea $area
        $form.Left | Should -BeGreaterOrEqual 0
        $form.Top | Should -BeGreaterOrEqual 0
        ($form.Left + $form.Width) | Should -BeLessOrEqual 1366
        ($form.Top + $form.Height) | Should -BeLessOrEqual 728
        $form.MinimumSize.Height | Should -BeLessOrEqual 728
        $form.MinimumSize.Width | Should -Be 1050 -Because 'a minimum that already fits is not changed'
    }

    It 'leaves the minimum size alone when the screen is big enough' {
        $form = New-F347Form -Bounds @(100, 100, 960, 720) -Minimum @(700, 520)
        Set-TpmReShadeGalleryFormFit -Form $form -WorkArea ([pscustomobject]@{ Left = 0; Top = 0; Width = 1920; Height = 1040 })
        $form.MinimumSize.Width | Should -Be 700
        $form.MinimumSize.Height | Should -Be 520
        $form.Width | Should -Be 960
        $form.Height | Should -Be 720
    }

    It 'adds the fit handler when the window is created and removes it when the session is closed' {
        # Mutation: drop the Add_Shown($fitHandler) line from Show-TpmCrosshairPreviewWindow, or the Remove_Shown in Close-TpmCrosshairPreviewSession.
        $source = $script:ProductionSource
        $start = $source.IndexOf('function Show-TpmCrosshairPreviewWindow')
        $window = $source.Substring($start, $source.IndexOf("`nfunction ", $start + 10) - $start)
        $window | Should -Match '\$form\.Add_Shown\(\$fitHandler\)'
        $window | Should -Match 'Set-TpmReShadeGalleryFormFit -Form \$form -WorkArea \(\[Windows\.Forms\.Screen\]::FromControl\(\$form\)\.WorkingArea\)'
        $handler = { 'fit' }
        $form = [pscustomobject]@{ IsDisposed = $false; Removed = (New-Object System.Collections.Generic.List[object]); Closed = 0 }
        $form | Add-Member ScriptMethod Remove_Shown { param($h) [void]$this.Removed.Add($h) } -Force
        $form | Add-Member ScriptMethod Close { $this.Closed++ } -Force
        $form | Add-Member ScriptMethod Dispose { $this.IsDisposed = $true } -Force
        $session = [hashtable]::Synchronized(@{ Form = $form; Timer = $null; FormFitHandler = $handler; ButtonHandlers = [System.Collections.Generic.List[object]]::new(); Images = [System.Collections.Generic.List[object]]::new(); Closed = $false; CleanupCompleted = $false })
        [void](Close-TpmCrosshairPreviewSession -Session $session)
        [void](Close-TpmCrosshairPreviewSession -Session $session)
        $form.Removed.Count | Should -Be 1
        $form.Removed[0] | Should -Be $handler
        $session['FormFitHandler'] | Should -BeNullOrEmpty
        $form.Closed | Should -Be 1 -Because 'the cleanup stays idempotent'
    }
}
