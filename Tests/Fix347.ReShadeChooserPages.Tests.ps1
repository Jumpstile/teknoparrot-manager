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
