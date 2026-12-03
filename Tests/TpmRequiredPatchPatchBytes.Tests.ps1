#Requires -Module Pester

# PatchBytes (Dragon Dance): the game program is fixed in place at three exact spots, with a backup, a receipt and undo.
# Every test is about what a player sees or could lose: the exact original becomes the patched file, anything else is
# left alone, undo puts the original bytes back, ddraw.dll is renamed (never deleted) and comes back, and the locked
# fonts are released only inside the game's own font folder. Synthetic files in TestDrive only; no real game file is used,
# and the Windows font calls are replaced, so nothing here touches the real font table.
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $mainScriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $parseTokens = $null
    $parseErrors = $null
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainScriptPath, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Unable to parse manager helper source for PatchBytes tests.' }
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathLengthAllowed','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)
    function Write-Log { param([string]$msg) }

    function ConvertTo-PbHex { param([byte[]]$Bytes) return (($Bytes | ForEach-Object { $_.ToString('X2') }) -join ' ') }
    function Get-PbDisk { param([string]$Path) return ,[IO.File]::ReadAllBytes($Path) }
    # Exact byte-for-byte compare (same length, every byte equal). Not "Should -Be": Pester compares a byte[] one element at a time, about 0.1 to 0.4 ms each, which took many minutes for the 4 MB look-alike program in the last test.
    function Test-PbBytesEqual { param([byte[]]$Actual, [byte[]]$Expected) return ($Actual.Length -eq $Expected.Length -and [System.Linq.Enumerable]::SequenceEqual($Actual, $Expected)) }
    function Get-PbRuns { param($Case) return @(Get-ChildItem -LiteralPath $Case.Inputs.RecoveryRoot -Directory -ErrorAction SilentlyContinue | Where-Object Name -Match '^[a-f0-9]{32}$') }

    # A game folder with a 4096-byte synthetic program, the recipe for three spots in it (20, 1 and 21 bytes, like the real one),
    # and optionally a ddraw.dll. -Start picks the program bytes the folder starts with: Original (default) or Patched.
    function New-PbCase {
        param([Parameter(Mandatory)][string]$Name, [switch]$WithDdraw, [ValidateSet('Original', 'Patched')][string]$Start = 'Original')
        $base = Join-Path $TestDrive $Name
        $game = Join-Path $base 'g'
        foreach ($directory in @($game, (Join-Path $base 'p'), (Join-Path $base 'r'), (Join-Path $base 'x'))) { [void][IO.Directory]::CreateDirectory($directory) }
        $random = New-Object Random 11
        $original = New-Object byte[] 4096
        $random.NextBytes($original)
        $patched = [byte[]]$original.Clone()
        $patches = @()
        foreach ($run in @(@(0x100, 20), @(0x200, 1), @(0x300, 21))) {
            $old = [byte[]]$original[$run[0]..($run[0] + $run[1] - 1)]
            $new = [byte[]]@($old | ForEach-Object { $_ -bxor 0xFF })
            [Array]::Copy($new, 0, $patched, $run[0], $new.Length)
            $patches += @([pscustomobject]@{ Offset = ('{0:X}' -f $run[0]); Old = (ConvertTo-PbHex $old); New = (ConvertTo-PbHex $new) })
        }
        $operation = [pscustomobject]@{ Type = 'PatchBytes'; Target = 'game.exe'; Size = 4096; BeforeCrc32 = (Get-TpmPatchCrc32 $original); AfterCrc32 = (Get-TpmPatchCrc32 $patched); Patches = $patches }
        $move = [pscustomobject]@{ Type = 'MoveAsideFile'; Target = 'ddraw.dll' }
        $entry = [pscustomobject]@{
            Id = 'pb.test'; ProfileId = 'PbTest'; Executable = 'game.exe'; ExecutableSha256 = ''
            SourceUrl = ''; SourceRevision = ''; ExclusiveGroup = ''; Prerequisites = @(); Operations = @($operation, $move)
        }
        $exe = Join-Path $game 'game.exe'
        $startWith = if ($Start -ceq 'Patched') { $patched } else { $original }
        [IO.File]::WriteAllBytes($exe, $startWith)
        $ddrawBytes = [Text.Encoding]::ASCII.GetBytes('synthetic ddraw; never run')
        if ($WithDdraw) { [IO.File]::WriteAllBytes((Join-Path $game 'ddraw.dll'), $ddrawBytes) }
        $content = [pscustomobject]@{ Schema = 3; Entries = @($entry) } | ConvertTo-Json -Depth 8
        return [pscustomobject]@{
            Entry = $entry; Game = $game; Exe = $exe; Original = $original; Patched = $patched; Ddraw = $ddrawBytes
            Inputs = @{
                CatalogContent = $content; CatalogSha256 = (Get-TpmPatchTextSha256 $content); PatchId = 'pb.test'; ProfileId = 'PbTest'
                GameRoot = $game; PayloadRoot = (Join-Path $base 'p'); RecoveryRoot = (Join-Path $base 'r'); ProtectedRoots = @((Join-Path $base 'x'))
            }
        }
    }
}

Describe 'PatchBytes fixes the exact original and nothing else' {
    It 'turns the exact original into the patched program, keeps a backup of the original, and the menu checks pass' {
        $case = New-PbCase 'apply'
        $inputs = $case.Inputs
        $stage = [pscustomobject]@{ Root = $inputs.PayloadRoot; Payload = '' }
        $checked = { param($state) Assert-TpmRequiredPatchStagedPayloadUnchanged -Stage $stage }
        $applied = Invoke-TpmCatalogPatch @inputs -ValidationAction $checked -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Patched) | Should -BeTrue
        (Get-TpmPatchCrc32 (Get-PbDisk $case.Exe)) | Should -BeExactly $case.Entry.Operations[0].AfterCrc32
        $receipt = [IO.File]::ReadAllText((Join-Path $applied.RecoveryDirectory 'receipt.json')) | ConvertFrom-Json
        $receipt.State | Should -BeExactly 'Applied'
        (Test-PbBytesEqual (Get-PbDisk $receipt.Operations[0].Backup) $case.Original) | Should -BeTrue
    }

    It 'says already done, writes nothing and keeps no receipt when the program is already patched' {
        $case = New-PbCase 'already' -Start Patched
        $inputs = $case.Inputs
        (Invoke-TpmCatalogPatch @inputs -Confirm:$false).Status | Should -BeExactly 'AlreadyApplied'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Patched) | Should -BeTrue
        (Get-PbRuns $case).Count | Should -Be 0
    }

    It 'refuses and writes nothing: <Label>' -TestCases @(
        @{ Label = 'one wrong byte at the 1-byte spot'; Mutate = { param($b) $b[0x200] = $b[0x200] -bxor 1 } }
        @{ Label = 'one wrong byte inside the 20-byte spot'; Mutate = { param($b) $b[0x100 + 19] = $b[0x100 + 19] -bxor 1 } }
        @{ Label = 'the spots match but another byte differs (checksum)'; Mutate = { param($b) $b[0x50] = $b[0x50] -bxor 1 } }
    ) {
        $case = New-PbCase ('wrong-' + [guid]::NewGuid().ToString('N').Substring(0, 6)) -WithDdraw
        $bytes = [byte[]]$case.Original.Clone()
        & $Mutate $bytes
        [IO.File]::WriteAllBytes($case.Exe, $bytes)
        $inputs = $case.Inputs
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*exact version*'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $bytes) | Should -BeTrue
        (Get-PbDisk (Join-Path $case.Game 'ddraw.dll')) | Should -Be $case.Ddraw
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll.tpm-off') | Should -BeFalse
        (Get-PbRuns $case).Count | Should -Be 0
    }

    It 'refuses a patched program with another byte changed, and writes nothing' {
        $case = New-PbCase 'patched-other' -Start Patched
        $bytes = [byte[]]$case.Patched.Clone()
        $bytes[0x50] = $bytes[0x50] -bxor 1
        [IO.File]::WriteAllBytes($case.Exe, $bytes)
        $inputs = $case.Inputs
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*exact version*'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $bytes) | Should -BeTrue
    }

    It 'refuses a program of a different size, and writes nothing' {
        $case = New-PbCase 'size'
        $bytes = [byte[]]($case.Original + [byte]7)
        [IO.File]::WriteAllBytes($case.Exe, $bytes)
        $inputs = $case.Inputs
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*size*'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $bytes) | Should -BeTrue
        (Get-PbRuns $case).Count | Should -Be 0
    }
}

Describe 'PatchBytes undo and ddraw.dll' {
    It 'undo puts the original program back byte for byte' {
        $case = New-PbCase 'undo'
        $inputs = $case.Inputs
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Original) | Should -BeTrue
    }

    It 'renames ddraw.dll aside (not deleted) with the patch, and undo renames it back' {
        $case = New-PbCase 'ddraw' -WithDdraw
        $inputs = $case.Inputs
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Patched) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll') | Should -BeFalse
        (Get-PbDisk (Join-Path $case.Game 'ddraw.dll.tpm-off')) | Should -Be $case.Ddraw
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Original) | Should -BeTrue
        (Get-PbDisk (Join-Path $case.Game 'ddraw.dll')) | Should -Be $case.Ddraw
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll.tpm-off') | Should -BeFalse
    }

    It 'is fine without a ddraw.dll: the program is patched and undo works' {
        $case = New-PbCase 'noddraw'
        $inputs = $case.Inputs
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        $receipt = [IO.File]::ReadAllText((Join-Path $applied.RecoveryDirectory 'receipt.json')) | ConvertFrom-Json
        @($receipt.Operations).Count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $case.Game 'ddraw.dll.tpm-off') | Should -BeFalse
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Original) | Should -BeTrue
    }

    It 'a program already patched by hand still gets its ddraw.dll renamed, and undo leaves the program alone' {
        $case = New-PbCase 'hand' -Start Patched -WithDdraw
        $inputs = $case.Inputs
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Patched) | Should -BeTrue
        (Get-PbDisk (Join-Path $case.Game 'ddraw.dll.tpm-off')) | Should -Be $case.Ddraw
        (Undo-TpmCatalogPatch @inputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Patched) | Should -BeTrue
        (Get-PbDisk (Join-Path $case.Game 'ddraw.dll')) | Should -Be $case.Ddraw
    }

    It 'does not rename ddraw.dll over a ddraw.dll.tpm-off that is already there, and writes nothing' {
        $case = New-PbCase 'taken' -WithDdraw
        [IO.File]::WriteAllBytes((Join-Path $case.Game 'ddraw.dll.tpm-off'), [byte[]](1, 2, 3))
        $inputs = $case.Inputs
        { Invoke-TpmCatalogPatch @inputs -Confirm:$false } | Should -Throw '*already exists*'
        (Test-PbBytesEqual (Get-PbDisk $case.Exe) $case.Original) | Should -BeTrue
        (Get-PbDisk (Join-Path $case.Game 'ddraw.dll')) | Should -Be $case.Ddraw
    }
}

Describe 'Releasing the locked game fonts' {
    BeforeEach {
        $script:fontGame = Join-Path $TestDrive ('fonts-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][IO.Directory]::CreateDirectory((Join-Path $script:fontGame 'font'))
        [void][IO.Directory]::CreateDirectory((Join-Path $script:fontGame 'other'))
        foreach ($name in @('font\a.ttf', 'font\b.ttf', 'other\c.ttf')) { [IO.File]::WriteAllBytes((Join-Path $script:fontGame $name), [byte[]](1, 2, 3)) }
        $script:fontA = [IO.Path]::GetFullPath((Join-Path $script:fontGame 'font\a.ttf'))
        $script:fontB = [IO.Path]::GetFullPath((Join-Path $script:fontGame 'font\b.ttf'))
        $script:fontCalls = New-Object System.Collections.Generic.List[string]
        $script:fontLeft = @{}
        Mock Invoke-TpmRemoveFontResource {
            param($Path)
            $script:fontCalls.Add($Path)
            $left = [int]$script:fontLeft[$Path]
            if ($left -gt 0) { $script:fontLeft[$Path] = $left - 1; return $true }
            return $false
        }
        Mock Send-TpmFontChange { }
    }

    It 'asks Windows to let go of each font until it says no, then tells Windows once' {
        $script:fontLeft[$script:fontA] = 3
        $script:fontLeft[$script:fontB] = 1
        $result = Invoke-TpmReleaseGameFonts -GameRoot $script:fontGame -FontPaths @('font/a.ttf', 'font/b.ttf')
        @($script:fontCalls | Where-Object { $_ -ceq $script:fontA }).Count | Should -Be 4
        @($script:fontCalls | Where-Object { $_ -ceq $script:fontB }).Count | Should -Be 2
        @($result | ForEach-Object { $_.Released }) | Should -Be @(3, 1)
        Should -Invoke Send-TpmFontChange -Times 1 -Exactly
    }

    It 'stops after 1000 tries for one font, so a stuck call cannot hang the menu' {
        $script:fontLeft[$script:fontA] = 100000
        [void](Invoke-TpmReleaseGameFonts -GameRoot $script:fontGame -FontPaths @('font/a.ttf'))
        $script:fontCalls.Count | Should -Be 1000
        Should -Invoke Send-TpmFontChange -Times 1 -Exactly
    }

    It 'does nothing, and tells nobody, when no font was registered' {
        $result = Invoke-TpmReleaseGameFonts -GameRoot $script:fontGame -FontPaths @('font/a.ttf', 'font/missing.ttf')
        $script:fontCalls.Count | Should -Be 1
        @($result).Count | Should -Be 1
        Should -Invoke Send-TpmFontChange -Times 0 -Exactly
    }

    It 'never touches a file outside the game''s own font folder: <Path>' -TestCases @(
        @{ Path = 'other/c.ttf' }
        @{ Path = 'font/../other/c.ttf' }
        @{ Path = '../font/a.ttf' }
        @{ Path = 'font/sub/a.ttf' }
        @{ Path = 'font\a.ttf' }
        @{ Path = 'C:/Windows/Fonts/arial.ttf' }
    ) {
        { Invoke-TpmReleaseGameFonts -GameRoot $script:fontGame -FontPaths @($Path) } | Should -Throw
        $script:fontCalls.Count | Should -Be 0
        Should -Invoke Send-TpmFontChange -Times 0 -Exactly
    }

    It 'never stops a patch: a bad font list is only logged' {
        $entry = [pscustomobject]@{ Id = 'x'; Operations = @([pscustomobject]@{ Type = 'PatchBytes'; ReleaseFonts = @('other/c.ttf') }) }
        { Invoke-TpmReleaseEntryFonts -Entry $entry -GameRoot $script:fontGame } | Should -Not -Throw
        $script:fontCalls.Count | Should -Be 0
    }
}

Describe 'Freeing the Dragon Dance fonts automatically' {
    BeforeEach {
        $base = Join-Path $TestDrive ('auto-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:autoProfiles = Join-Path $base 'UserProfiles'
        $script:autoGame = Join-Path $base 'game'
        [void][IO.Directory]::CreateDirectory($script:autoProfiles)
        [void][IO.Directory]::CreateDirectory((Join-Path $script:autoGame 'font'))
        foreach ($id in @('DragonDanceNesica', 'OtherGame')) { [IO.File]::WriteAllText((Join-Path $script:autoProfiles ($id + '.xml')), '<x/>') }
        $script:autoRunning = $false
        $script:autoEntries = @(
            [pscustomobject]@{ Id = 'dd'; ProfileId = 'DragonDanceNesica'; Operations = @([pscustomobject]@{ Type = 'PatchBytes'; ReleaseFonts = @('font/a.ttf') }) },
            [pscustomobject]@{ Id = 'other'; ProfileId = 'OtherGame'; Operations = @([pscustomobject]@{ Type = 'PatchBytes' }) }
        )
        Mock Read-TpmRequiredPatchCatalog { [pscustomobject]@{ Entries = $script:autoEntries } }
        Mock Get-TpmRegisteredPatchContext { [pscustomobject]@{ GamePath = (Join-Path $script:autoGame 'game.exe'); GameRoot = $script:autoGame } }
        Mock Test-TpmPatchGameRunning { $script:autoRunning }
        Mock Invoke-TpmReleaseGameFonts { , @([pscustomobject]@{ Path = 'x'; Released = 2 }) }
        Mock Write-Log { }
    }

    It 'frees the fonts once for the registered Dragon Dance game and never looks at a game without the recipe' {
        Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P'
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 1 -Exactly
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 1 -Exactly -ParameterFilter { $GameRoot -eq $script:autoGame }
        Should -Invoke Get-TpmRegisteredPatchContext -Times 1 -Exactly
    }

    It 'does nothing when Dragon Dance is not registered' {
        Remove-Item -LiteralPath (Join-Path $script:autoProfiles 'DragonDanceNesica.xml')
        Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P'
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 0 -Exactly
    }

    It 'does nothing while the game is running' {
        $script:autoRunning = $true
        Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P'
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 0 -Exactly
    }

    It 'does nothing when the game has no font folder' {
        Remove-Item -LiteralPath (Join-Path $script:autoGame 'font') -Recurse
        Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P'
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 0 -Exactly
    }

    It 'swallows and logs a failed release, an unknown game folder and an unreadable catalog' {
        Mock Invoke-TpmReleaseGameFonts { throw 'boom' }
        { Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P' } | Should -Not -Throw
        Mock Get-TpmRegisteredPatchContext { throw 'no folder' }
        { Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P' } | Should -Not -Throw
        Mock Read-TpmRequiredPatchCatalog { throw 'bad catalog' }
        { Invoke-TpmAutoReleaseFonts -TpRoot 'T' -UserProfilesDir $script:autoProfiles -ManagerRoot 'M' -ProgramRoot 'P' } | Should -Not -Throw
        Should -Invoke Write-Log -Times 3 -Exactly
    }

    It 'reports how many font registrations were freed, and nothing when the release failed' {
        $entry = $script:autoEntries[0]
        Invoke-TpmReleaseEntryFonts -Entry $entry -GameRoot $script:autoGame | Should -Be 2
        Mock Invoke-TpmReleaseGameFonts { throw 'boom' }
        Invoke-TpmReleaseEntryFonts -Entry $entry -GameRoot $script:autoGame | Should -BeNullOrEmpty
    }

    It 'already-applied menu text: frees once and says so, says nothing needed freeing, or refuses while the game runs' {
        $entry = $script:autoEntries[0]
        Get-TpmAlreadyAppliedFontNote -Entry $entry -GamePath 'g.exe' -GameRoot $script:autoGame | Should -Be ' The game font files were freed.'
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 1 -Exactly
        Mock Invoke-TpmReleaseGameFonts { , @([pscustomobject]@{ Path = 'x'; Released = 0 }) }
        Get-TpmAlreadyAppliedFontNote -Entry $entry -GamePath 'g.exe' -GameRoot $script:autoGame | Should -Be ' No game font files needed freeing.'
        $script:autoRunning = $true
        Get-TpmAlreadyAppliedFontNote -Entry $entry -GamePath 'g.exe' -GameRoot $script:autoGame | Should -BeLike '*font files were not freed*'
        Should -Invoke Invoke-TpmReleaseGameFonts -Times 2 -Exactly
        Get-TpmAlreadyAppliedFontNote -Entry $script:autoEntries[1] -GamePath 'g.exe' -GameRoot $script:autoGame | Should -Be ''
    }
}

Describe 'The Dragon Dance recipe in the bundled catalog' {
    BeforeAll {
        $script:recipePath = Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchRecipes.json'
        $script:recipeContent = [IO.File]::ReadAllText($script:recipePath)
        $script:dragon = @(($script:recipeContent | ConvertFrom-Json).Entries | Where-Object { $_.ProfileId -ceq 'DragonDanceNesica' })
    }

    It 'has exactly one entry with the original and patched sizes, checksums, offsets and byte lists of the community fix' {
        $script:dragon.Count | Should -Be 1
        $entry = $script:dragon[0]
        $entry.Id | Should -BeExactly 'dragon-dance-nesica-exe-patch'
        $entry.BuildName | Should -BeExactly 'Dragon Dance (2011)[Taito NESiCAxLive][TP]'
        $entry.Executable | Should -BeExactly 'game_liong.exe'
        @($entry.Operations).Count | Should -Be 2
        $patch = $entry.Operations[0]
        $patch.Type | Should -BeExactly 'PatchBytes'
        $patch.Target | Should -BeExactly 'game_liong.exe'
        $patch.Size | Should -Be 4005376
        $patch.BeforeCrc32 | Should -BeExactly 'E35694FF'
        $patch.AfterCrc32 | Should -BeExactly 'F13B9808'
        @($patch.Patches | ForEach-Object { $_.Offset }) | Should -Be @('26677F', '1510', '10B36')
        $patch.Patches[0].Old | Should -BeExactly '6A 10 68 A0 CE 6B 00 68 E8 D6 6F 00 6A 00 FF 15 08 03 69 00'
        $patch.Patches[0].New | Should -BeExactly ((1..20 | ForEach-Object { '90' }) -join ' ')
        $patch.Patches[1].Old | Should -BeExactly '55'
        $patch.Patches[1].New | Should -BeExactly 'C3'
        $patch.Patches[2].Old | Should -BeExactly '55 8B EC 81 EC D8 02 00 00 89 8D 28 FD FF FF 8B 85 28 FD FF FF'
        $patch.Patches[2].New | Should -BeExactly 'E3 FB 55 8B EC 81 EC D8 02 00 00 89 8D 28 FD FF FF 89 C8 90 90'
        @($patch.ReleaseFonts) | Should -Be @('font/F5AJCFDK.TTF', 'font/F5AJCFR7.TTF')
        $entry.Operations[1].Type | Should -BeExactly 'MoveAsideFile'
        $entry.Operations[1].Target | Should -BeExactly 'ddraw.dll'
    }

    It 'ships no game bytes, stays LF and under the size limit, and matches the pin' {
        $bytes = [IO.File]::ReadAllBytes($script:recipePath)
        $bytes.Length | Should -BeLessThan 524288
        @($bytes | Where-Object { $_ -eq 13 }).Count | Should -Be 0
        (Get-FileHash -LiteralPath $script:recipePath -Algorithm SHA256).Hash | Should -BeExactly $script:TpmRequiredPatchCatalogSha256
        $script:dragon[0].PSObject.Properties.Name | Should -Not -Contain 'Payload'
    }

    It 'needs no ZIP from the player, and the real recipe refuses a look-alike program of the right size' {
        Test-TpmRequiredPatchEditOnly -Entry $script:dragon[0] | Should -BeTrue
        Test-TpmRequiredPatchProgramHashOptional -Entry $script:dragon[0] | Should -BeTrue
        $base = Join-Path $TestDrive 'real-recipe'
        $game = Join-Path $base 'g'
        foreach ($directory in @($game, (Join-Path $base 'p'), (Join-Path $base 'r'), (Join-Path $base 'x'))) { [void][IO.Directory]::CreateDirectory($directory) }
        $lookAlike = New-Object byte[] 4005376
        foreach ($spot in @($script:dragon[0].Operations[0].Patches)) {
            $old = [byte[]]@($spot.Old.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) })
            [Array]::Copy($old, 0, $lookAlike, [Convert]::ToInt32($spot.Offset, 16), $old.Length)
        }
        [IO.File]::WriteAllBytes((Join-Path $game 'game_liong.exe'), $lookAlike)
        $plan = Get-TpmPatchPlan -CatalogContent $script:recipeContent -CatalogSha256 (Get-TpmPatchTextSha256 $script:recipeContent) -PatchId 'dragon-dance-nesica-exe-patch' -ProfileId 'DragonDanceNesica' -GameRoot $game -PayloadRoot (Join-Path $base 'p') -RecoveryRoot (Join-Path $base 'r') -ProtectedRoots @((Join-Path $base 'x'))
        $plan.Status | Should -BeExactly 'Unavailable'
        $plan.Reason | Should -BeLike '*exact version*'
        (Test-PbBytesEqual (Get-PbDisk (Join-Path $game 'game_liong.exe')) $lookAlike) | Should -BeTrue
    }
}
