#Requires -Module Pester

# Shining Force Cross Elysion: the title movie fix is its own self-patch recipe, and the shader recipes
# also accept the movie-fixed program. Every case runs on disposable synthetic files in TestDrive; no real
# game file, game program or archive is read or run.
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\TpmRequiredPatchEngine.ps1')
    $script:ElyRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $script:ElyEnginePath = Join-Path $script:ElyRepoRoot 'scripts\TpmRequiredPatchEngine.ps1'
    $mainScriptPath = Join-Path $script:ElyRepoRoot 'TeknoParrot-Manager.ps1'
    $parseTokens = $null
    $parseErrors = $null
    $mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainScriptPath, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw 'Unable to parse manager helper source for the Elysion tests.' }
    foreach ($functionName in @('Get-TpmSupportNativeType','Get-TpmSupportFinalPathFromHandle','Resolve-TpmSupportExpectedFinalPath','Remove-TpmSupportHandle','Get-TpmFileState','Test-PathInside','Test-TpmNoReparsePath','Test-TpmPathLengthAllowed','Test-TpmPathOverlap','Assert-TpmNoReparseWriteTarget','New-ManagerUpdateBackup','Get-DetectedGpuVendor')) {
        $functionAst = $mainAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $functionName }, $true)
        if (-not $functionAst) { throw ('Missing required helper: ' + $functionName) }
        . ([scriptblock]::Create($functionAst.Extent.Text))
    }
    [void](Get-TpmSupportNativeType)

    # The only hashes these tests take from the evidence: the original program, the movie-fixed program (both read from the
    # hashed ZIP members, and the movie-fixed one also from the user-supplied file), copied here in upper case.
    $script:ElyOriginalSha256 = '68D7E518CEAE4D411F219C8D11A15F164ED0FDE04B114E8D09FF3C496076529E'
    $script:ElyMovieFixedSha256 = '1F1565EB5BB64B802422E4D6DD596BD7723137C0F6B38225C1641C41B8D75B4C'

    function Get-ElyBytesSha256 {
        param([Parameter(Mandatory)][byte[]]$Bytes)
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','') } finally { $sha.Dispose() }
    }

    function Get-ElyFileSha256 {
        param([Parameter(Mandatory)][string]$Path)
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }

    function Copy-ElyEntry {
        param([Parameter(Mandatory)]$Catalog, [Parameter(Mandatory)][string]$Id)
        $found = @($Catalog.Entries | Where-Object Id -CEQ $Id)
        if ($found.Count -ne 1) { throw ('Missing bundled recipe: ' + $Id) }
        return ($found[0] | ConvertTo-Json -Depth 20 | ConvertFrom-Json)
    }

    function New-ElyEvidence {
        param([Parameter(Mandatory)][string]$Vendor)
        $name = if ($Vendor -ceq 'AMD') { 'AMD Radeon synthetic fixture' } else { 'NVIDIA GeForce synthetic fixture' }
        return [pscustomobject]@{
            Adapters=@([pscustomobject]@{Name=$name})
            ActiveAdapterIndex=0;ActiveAdapterName=$name
            ActiveGpuConfidence='INFERRED';MultiGpuAmbiguous=$false
        }
    }

    # A synthetic game folder with a program file and a shader file, and the three Elysion recipes cloned from the
    # bundled catalog and re-pinned to the synthetic bytes. ShaderState is the file the game folder starts with.
    function New-ElyCase {
        param([Parameter(Mandatory)][string]$Name, [ValidateSet('NVIDIA','AMD')][string]$ShaderState = 'NVIDIA', [byte[]]$ProgramBytes = $null)
        $root = Join-Path $TestDrive $Name
        $game = Join-Path $root 'g'
        $payload = Join-Path $root 'p'
        $recovery = Join-Path $root 'r'
        $protected = Join-Path $root 'x'
        foreach ($directory in @((Join-Path $game 'rom'),$payload,$recovery,$protected)) { [void][IO.Directory]::CreateDirectory($directory) }
        $originalBytes = [Text.Encoding]::ASCII.GetBytes('elysion synthetic original program; never run')
        $movieBytes = [Text.Encoding]::ASCII.GetBytes('elysion synthetic movie-fixed program; never run')
        $amdBytes = [Text.Encoding]::ASCII.GetBytes('elysion synthetic AMD shader')
        $nvidiaBytes = [Text.Encoding]::ASCII.GetBytes('elysion synthetic NVIDIA shader')
        $hashes = @{
            Original = (Get-ElyBytesSha256 $originalBytes); Movie = (Get-ElyBytesSha256 $movieBytes)
            Amd = (Get-ElyBytesSha256 $amdBytes); Nvidia = (Get-ElyBytesSha256 $nvidiaBytes)
        }
        [IO.File]::WriteAllBytes((Join-Path $payload 'movie.exe'), $movieBytes)
        [IO.File]::WriteAllBytes((Join-Path $payload 'amd.new'), $amdBytes)
        [IO.File]::WriteAllBytes((Join-Path $payload 'nvidia.new'), $nvidiaBytes)
        $programToWrite = if ($ProgramBytes) { $ProgramBytes } else { $originalBytes }
        [IO.File]::WriteAllBytes((Join-Path $game 'game.exe'), $programToWrite)
        [IO.File]::WriteAllBytes((Join-Path $game 'rom\shader.farc'), $(if ($ShaderState -ceq 'AMD') { $amdBytes } else { $nvidiaBytes }))

        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ElyRepoRoot
        $movie = Copy-ElyEntry -Catalog $catalog -Id 'shining-force-cross-elysion-title-movie-self-executable'
        $amd = Copy-ElyEntry -Catalog $catalog -Id 'shining-force-cross-elysion-shader-amd'
        $nvidia = Copy-ElyEntry -Catalog $catalog -Id 'shining-force-cross-elysion-shader-nvidia'
        foreach ($entry in @($movie,$amd,$nvidia)) {
            $entry.ProfileId = 'SyntheticElysion'
            $entry.Executable = 'game.exe'
            $entry.ExecutableSha256 = $hashes.Original
        }
        $movie.Id = 'fixture.elysion.movie'
        $amd.Id = 'fixture.elysion.amd'
        $nvidia.Id = 'fixture.elysion.nvidia'
        $movie.Operations[0].Target = 'game.exe'
        $movie.Operations[0].BeforeSha256 = $hashes.Original
        $movie.Operations[0].AfterSha256 = $hashes.Movie
        $movie.Operations[0].Payload = 'movie.exe'
        $movie.Operations[0].PayloadSha256 = $hashes.Movie
        $amd.AlsoAcceptsExecutableSha256 = @($hashes.Movie)
        $nvidia.AlsoAcceptsExecutableSha256 = @($hashes.Movie)
        $amd.Operations[0].BeforeSha256 = $hashes.Nvidia
        $amd.Operations[0].AfterSha256 = $hashes.Amd
        $amd.Operations[0].Payload = 'amd.new'
        $amd.Operations[0].PayloadSha256 = $hashes.Amd
        $nvidia.Operations[0].BeforeSha256 = $hashes.Amd
        $nvidia.Operations[0].AfterSha256 = $hashes.Nvidia
        $nvidia.Operations[0].Payload = 'nvidia.new'
        $nvidia.Operations[0].PayloadSha256 = $hashes.Nvidia
        $content = [pscustomobject]@{Schema=3; Entries=@($movie,$amd,$nvidia)} | ConvertTo-Json -Depth 20
        return [pscustomobject]@{
            Base = @{
                CatalogContent=$content; CatalogSha256=(Get-TpmPatchTextSha256 $content); ProfileId='SyntheticElysion'
                GameRoot=$game; PayloadRoot=$payload; RecoveryRoot=$recovery; ProtectedRoots=@($protected)
            }
            Program = (Join-Path $game 'game.exe'); Shader = (Join-Path $game 'rom\shader.farc'); Recovery = $recovery; Hashes = $hashes
        }
    }

    # Inputs for one recipe. The graphics card evidence is only for plans and installs; undo is never given it.
    function Get-ElyInputs {
        param([Parameter(Mandatory)]$Case, [Parameter(Mandatory)][string]$Id, [string]$Vendor = '')
        $inputs = $Case.Base.Clone()
        $inputs.PatchId = $Id
        if ($Vendor) { $inputs.HardwareEvidence = New-ElyEvidence -Vendor $Vendor }
        return $inputs
    }

    function Get-ElyUndoInputs {
        param([Parameter(Mandatory)]$Case, [Parameter(Mandatory)][string]$Id)
        $inputs = $Case.Base.Clone()
        $inputs.PatchId = $Id
        return $inputs
    }

    function Read-ElyReceipt {
        param([Parameter(Mandatory)]$Applied)
        return ([IO.File]::ReadAllText((Join-Path $Applied.RecoveryDirectory 'receipt.json')) | ConvertFrom-Json)
    }
}

Describe 'Elysion title movie fix: the bundled recipes' {
    It 'pins the evidence hashes, keeps its own exclusive group, and is optional' {
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ElyRepoRoot
        $movie = @($catalog.Entries | Where-Object Id -CEQ 'shining-force-cross-elysion-title-movie-self-executable')
        $movie.Count | Should -Be 1
        $movie = $movie[0]
        $movie.ExecutableSha256 | Should -BeExactly $script:ElyOriginalSha256
        $movie.AllowExecutableSelfPatch | Should -BeTrue
        $movie.Operations.Count | Should -Be 1
        $movie.Operations[0].BeforeSha256 | Should -BeExactly $script:ElyOriginalSha256
        $movie.Operations[0].AfterSha256 | Should -BeExactly $script:ElyMovieFixedSha256
        $movie.Operations[0].PayloadSha256 | Should -BeExactly $script:ElyMovieFixedSha256
        $movie.SourceSha256 | Should -BeExactly $script:ElyMovieFixedSha256
        $movie.SourceSize | Should -Be 28001792
        $movie.PSObject.Properties['AlsoAcceptsExecutableSha256'] | Should -BeNullOrEmpty
        $shaders = @($catalog.Entries | Where-Object { $_.Id -clike 'shining-force-cross-elysion-shader-*' })
        $shaders.Count | Should -Be 2
        foreach ($shader in $shaders) {
            $shader.ExecutableSha256 | Should -BeExactly $script:ElyOriginalSha256
            @($shader.AlsoAcceptsExecutableSha256) | Should -Be @($script:ElyMovieFixedSha256)
            $shader.ExclusiveGroup | Should -Not -BeExactly $movie.ExclusiveGroup
        }
        $movie.ExclusiveGroup | Should -Not -BeNullOrEmpty
        Test-TpmRequiredPatchOptional -Entry $movie | Should -BeTrue
        foreach ($shader in $shaders) { Test-TpmRequiredPatchOptional -Entry $shader | Should -BeFalse }
    }

    It 'finds the ZIP under the real Ver.C name (and the other spellings) for every recipe that names it' {
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ElyRepoRoot
        $ver = 'Shining Force - Cross Elysion (2.06.00 {0})(2012-12-29)(JPN)[Sega RingEdge][TP].zip'
        $ids = @('shining-force-cross-elysion-title-movie-self-executable', 'shining-force-cross-elysion-shader-amd', 'shining-force-cross-elysion-shader-nvidia')
        foreach ($id in $ids) {
            $e = @($catalog.Entries | Where-Object Id -CEQ $id)[0]
            foreach ($label in @('Ver.C', 'Ver C', 'Ver. C')) { @($e.SourceSet) + @($e.AlternateSources.SourceSet) | Should -Contain ($ver -f $label) -Because ($id + ' ' + $label) }
            $folder = Join-Path $TestDrive ('ely-' + $id)
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllBytes((Join-Path $folder ($ver -f 'Ver.C')), [byte[]]@())
            (Find-TpmRequiredPatchSourceChoice -Entry $e -Folder $folder).SourceSet | Should -BeExactly ($ver -f 'Ver.C')
            (Get-TpmRequiredPatchMissingZipText -Entry $e) | Should -BeLike '*Any one of these files works.'
        }
    }

    It 'knows the real DAT ZIP name of the other four recipes with a mismatched name, and finds a folder-copy ZIP through it' {
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ElyRepoRoot
        $expected = @{
            'shining-force-cross-exlesia-title-movie-self-executable' = 'Shining Force - Cross Exlesia Zenith Ver. 2.0 (3.10.00 Ver.D)(2015-01-23)(JPN)[Sega RingEdge][TP].zip'
            'shining-force-cross-raid-105-base-shader-restoration' = 'Shining Force - Cross Raid (1.05 Ver.A)(2011-08-03)(JPN)[Sega RingEdge][TP].zip'
            'the-house-of-the-dead-ex-folder-copy' = 'The House of the Dead EX (1.0)(2008-10-27)(JPN)[Sega Lindbergh Red][TP].zip'
            'tatsunoko-vs-capcom-folder-copy' = 'Tatsunoko vs. Capcom (A07)(2008-11-05)[Nintendo RVA][TP].zip'
        }
        foreach ($id in $expected.Keys) {
            $e = @($catalog.Entries | Where-Object Id -CEQ $id)[0]
            @($e.AlternateSources.SourceSet) | Should -Contain $expected[$id] -Because $id
            $folder = Join-Path $TestDrive ('dat-' + $id)
            [void][IO.Directory]::CreateDirectory($folder)
            [IO.File]::WriteAllBytes((Join-Path $folder $expected[$id]), [byte[]]@())
            (Find-TpmRequiredPatchSourceChoice -Entry $e -Folder $folder).SourceSet | Should -BeExactly $expected[$id]
        }
    }

    It 'never lets the movie fix block the shader choice, with or without a graphics card fact' {
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ElyRepoRoot
        $movieId = 'shining-force-cross-elysion-title-movie-self-executable'
        $profile = 'ShiningForceCrossElysion'
        (Resolve-TpmPatchVariantDecision -Entries @($catalog.Entries) -PatchId $movieId -ProfileId $profile -HardwareEvidence $null).SelectedId | Should -BeExactly $movieId
        (Resolve-TpmPatchVariantDecision -Entries @($catalog.Entries) -PatchId 'shining-force-cross-elysion-shader-amd' -ProfileId $profile -HardwareEvidence (New-ElyEvidence -Vendor 'AMD')).SelectedId | Should -BeExactly 'shining-force-cross-elysion-shader-amd'
        (Resolve-TpmPatchVariantDecision -Entries @($catalog.Entries) -PatchId 'shining-force-cross-elysion-shader-nvidia' -ProfileId $profile -HardwareEvidence (New-ElyEvidence -Vendor 'NVIDIA')).SelectedId | Should -BeExactly 'shining-force-cross-elysion-shader-nvidia'
    }

    It 'lists the movie fix before the shaders, so one M run applies it first and the shader then passes through the also-accepted pin' {
        $catalog = Read-TpmRequiredPatchCatalog -ProgramRoot $script:ElyRepoRoot
        $ids = @($catalog.Entries | ForEach-Object { [string]$_.Id })
        $movieAt = [array]::IndexOf($ids, 'shining-force-cross-elysion-title-movie-self-executable')
        $movieAt | Should -BeGreaterOrEqual 0
        $movieAt | Should -BeLessThan ([array]::IndexOf($ids, 'shining-force-cross-elysion-shader-amd'))
        $movieAt | Should -BeLessThan ([array]::IndexOf($ids, 'shining-force-cross-elysion-shader-nvidia'))
    }

    It 'sends every read of a recipe executable pin through Get-TpmEntryExecutablePins' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:ElyEnginePath, [ref]$null, [ref]$null)
        $reads = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.MemberExpressionAst] -and $node.Member.Extent.Text -ceq 'ExecutableSha256' }, $true))
        $reads.Count | Should -BeGreaterThan 0
        $owners = @($reads | ForEach-Object {
            $parent = $_.Parent
            while ($parent -and $parent -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $parent = $parent.Parent }
            if ($parent) { $parent.Name } else { '(outside any function)' }
        } | Sort-Object -Unique)
        # The helper itself, and the catalog check that validates the field before anything uses it.
        $owners | Should -Be @('Get-TpmEntryExecutablePins','Get-TpmPatchPlan')
        $text = [IO.File]::ReadAllText($script:ElyEnginePath)
        $text | Should -Not -Match '\$Plan\.ExecutableSha256'
    }
}

Describe 'Elysion title movie fix: apply, undo and order' {
    It 'applies the movie fix alone, keeps a verified backup and records the recipe and the matched pin' {
        $case = New-ElyCase 'movie-alone'
        $inputs = Get-ElyInputs $case 'fixture.elysion.movie'
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Ready'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Movie
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Nvidia
        $receipt = Read-ElyReceipt $applied
        $receipt.PatchId | Should -BeExactly 'fixture.elysion.movie'
        $receipt.ExecutablePin | Should -BeExactly 'primary'
        Get-ElyFileSha256 $receipt.Operations[0].Backup | Should -BeExactly $case.Hashes.Original
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'AlreadyApplied'
    }

    It 'undoes the movie fix back to the original program hash' {
        $case = New-ElyCase 'movie-undo'
        $inputs = Get-ElyInputs $case 'fixture.elysion.movie'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $undoInputs = Get-ElyUndoInputs $case 'fixture.elysion.movie'
        $undone = Undo-TpmCatalogPatch @undoInputs -RecoveryDirectory $applied.RecoveryDirectory -Confirm:$false
        $undone.Status | Should -BeExactly 'Restored'
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Nvidia
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Ready'
    }

    It 'applies a shader alone on the original program and records the primary pin' {
        $case = New-ElyCase 'shader-alone'
        $inputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Amd
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
        (Read-ElyReceipt $applied).ExecutablePin | Should -BeExactly 'primary'
    }

    It 'applies a shader after the movie fix through the also-accepted pin' {
        $case = New-ElyCase 'movie-then-shader'
        $movieInputs = Get-ElyInputs $case 'fixture.elysion.movie'
        $movie = Invoke-TpmCatalogPatch @movieInputs -Confirm:$false
        $movie.Status | Should -BeExactly 'Applied'
        $shaderInputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        (Get-TpmPatchPlan @shaderInputs).Status | Should -BeExactly 'Ready'
        $shader = Invoke-TpmCatalogPatch @shaderInputs -Confirm:$false
        $shader.Status | Should -BeExactly 'Applied'
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Movie
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Amd
        (Read-ElyReceipt $shader).ExecutablePin | Should -BeExactly 'also accepted'
        (Read-ElyReceipt $movie).ExecutablePin | Should -BeExactly 'primary'
    }

    It 'refuses the movie fix with a plain reason while a shader is installed, and writes nothing' {
        $case = New-ElyCase 'shader-then-movie'
        $amdInputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        $shader = Invoke-TpmCatalogPatch @amdInputs -Confirm:$false
        $shader.Status | Should -BeExactly 'Applied'
        $movieInputs = Get-ElyInputs $case 'fixture.elysion.movie'
        $plan = Get-TpmPatchPlan @movieInputs
        $plan.Status | Should -BeExactly 'Unavailable'
        $plan.Reason | Should -BeLike '*Undo that patch first, install this one, then install the other patch again.'
        { Invoke-TpmCatalogPatch @movieInputs -Confirm:$false } | Should -Throw '*Undo that patch first*'
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Amd
        @(Get-ChildItem -LiteralPath $case.Recovery -Directory | Where-Object { $_.Name -match '^[a-f0-9]{32}$' }).Count | Should -Be 1
        # The way forward the reason names works: undo the shader, install the movie fix, install the shader again.
        $undoShader = Get-ElyUndoInputs $case 'fixture.elysion.amd'
        (Undo-TpmCatalogPatch @undoShader -RecoveryDirectory $shader.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        (Invoke-TpmCatalogPatch @movieInputs -Confirm:$false).Status | Should -BeExactly 'Applied'
        (Invoke-TpmCatalogPatch @amdInputs -Confirm:$false).Status | Should -BeExactly 'Applied'
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Movie
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Amd
    }

    It 'undoes each fix on its own and leaves the other fix alone, in either order' -TestCases @(
        @{ First = 'movie'; Name = 'undo-movie-first' }
        @{ First = 'shader'; Name = 'undo-shader-first' }
    ) {
        $case = New-ElyCase $Name
        $movieInputs = Get-ElyInputs $case 'fixture.elysion.movie'
        $amdInputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        $movie = Invoke-TpmCatalogPatch @movieInputs -Confirm:$false
        $shader = Invoke-TpmCatalogPatch @amdInputs -Confirm:$false
        $undoMovie = Get-ElyUndoInputs $case 'fixture.elysion.movie'
        $undoShader = Get-ElyUndoInputs $case 'fixture.elysion.amd'
        if ($First -ceq 'movie') {
            (Undo-TpmCatalogPatch @undoMovie -RecoveryDirectory $movie.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
            Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
            Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Amd
            (Undo-TpmCatalogPatch @undoShader -RecoveryDirectory $shader.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        } else {
            (Undo-TpmCatalogPatch @undoShader -RecoveryDirectory $shader.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
            Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Movie
            Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Nvidia
            (Undo-TpmCatalogPatch @undoMovie -RecoveryDirectory $movie.RecoveryDirectory -Confirm:$false).Status | Should -BeExactly 'Restored'
        }
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Nvidia
    }

    It 'writes an NVIDIA shader from an approved non-NVIDIA state (the AMD file in place)' {
        $case = New-ElyCase 'nvidia-from-amd' 'AMD'
        $inputs = Get-ElyInputs $case 'fixture.elysion.nvidia' 'NVIDIA'
        (Get-TpmPatchPlan @inputs).Status | Should -BeExactly 'Ready'
        $applied = Invoke-TpmCatalogPatch @inputs -Confirm:$false
        $applied.Status | Should -BeExactly 'Applied'
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Nvidia
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
        $backup = (Read-ElyReceipt $applied).Operations[0].Backup
        Get-ElyFileSha256 $backup | Should -BeExactly $case.Hashes.Amd
    }
}

Describe 'Elysion title movie fix: unknown builds are refused' {
    It 'refuses both fixes on a program with an unknown hash and writes nothing' {
        $unknown = [Text.Encoding]::ASCII.GetBytes('elysion synthetic UNKNOWN program; never run')
        $case = New-ElyCase 'unknown-program' 'NVIDIA' $unknown
        $movieInputs = Get-ElyInputs $case 'fixture.elysion.movie'
        $shaderInputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        (Get-TpmPatchPlan @movieInputs).Status | Should -BeExactly 'Unavailable'
        $shaderPlan = Get-TpmPatchPlan @shaderInputs
        $shaderPlan.Status | Should -BeExactly 'Unavailable'
        $shaderPlan.Reason | Should -Match 'Executable revision mismatch'
        { Invoke-TpmCatalogPatch @movieInputs -Confirm:$false } | Should -Throw
        { Invoke-TpmCatalogPatch @shaderInputs -Confirm:$false } | Should -Throw
        Get-ElyFileSha256 $case.Program | Should -BeExactly (Get-ElyBytesSha256 $unknown)
        Get-ElyFileSha256 $case.Shader | Should -BeExactly $case.Hashes.Nvidia
        @(Get-ChildItem -LiteralPath $case.Recovery -Directory -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'does not treat the also-accepted pin as a wildcard' {
        $case = New-ElyCase 'also-accepted-is-exact' 'NVIDIA'
        $other = [Text.Encoding]::ASCII.GetBytes('elysion synthetic movie-fixed program, one byte off')
        [IO.File]::WriteAllBytes($case.Program, $other)
        $amdInputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        $plan = Get-TpmPatchPlan @amdInputs
        $plan.Status | Should -BeExactly 'Unavailable'
        $plan.Reason | Should -Match 'Executable revision mismatch'
    }

    It 'rejects a malformed also-accepted pin list in a recipe' -TestCases @(
        @{ Label = 'a value that is not a SHA-256'; Value = @('not-a-hash') }
        @{ Label = 'an empty list'; Value = @() }
        @{ Label = 'the primary pin repeated'; Value = 'PRIMARY' }
    ) {
        $case = New-ElyCase ('bad-also-' + $Label.Length)
        $catalog = $case.Base.CatalogContent | ConvertFrom-Json
        $amd = @($catalog.Entries | Where-Object Id -CEQ 'fixture.elysion.amd')[0]
        $amd.AlsoAcceptsExecutableSha256 = if ($Value -ceq 'PRIMARY') { @($amd.ExecutableSha256) } else { $Value }
        $content = $catalog | ConvertTo-Json -Depth 20
        $inputs = Get-ElyInputs $case 'fixture.elysion.amd' 'AMD'
        $inputs.CatalogContent = $content
        $inputs.CatalogSha256 = Get-TpmPatchTextSha256 $content
        $plan = Get-TpmPatchPlan @inputs
        $plan.Status | Should -BeExactly 'Unavailable'
        Get-ElyFileSha256 $case.Program | Should -BeExactly $case.Hashes.Original
    }
}
