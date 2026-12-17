#Requires -Module Pester

# Issue 515: a game kept inside a merged ZIP must not be listed under "Needs you" in Library Health.
#   The tester's collection keeps Psychic Force EX inside psyforce.zip. The profile names the set "psyforcex.zip;psyforce.zip".
#   Registration saved psyforce.zip on purpose (a merged set holds the child inside the parent), so Library Health must trust it too,
#   but only inside a [TP] game folder with no game ZIP beside it. Registration itself must not start accepting a parent ZIP.
# Synthetic files only, under TestDrive. The product script is parsed and only its function definitions are loaded.
# What this CANNOT prove: that TeknoParrot really starts the game from the merged ZIP.

BeforeAll {
    $source = [System.IO.File]::ReadAllText((Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path)
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'FIX515 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'tpm-fix515-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')

    # One game profile whose saved path is $GamePath. Returns the profile files and the games folder.
    function New-F515Fixture {
        param([string]$FolderName, [string[]]$ZipsInFolder, [string]$SavedZip)
        $root = Join-Path $TestDrive ('f515-' + [guid]::NewGuid().ToString('N'))
        $profiles = Join-Path $root 'UserProfiles'
        $folder = Join-Path (Join-Path $root 'roms') $FolderName
        New-Item -ItemType Directory -Path $profiles -Force | Out-Null
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        foreach ($zip in $ZipsInFolder) { [System.IO.File]::WriteAllText((Join-Path $folder $zip), 'x') }
        $saved = Join-Path $folder $SavedZip
        $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath>{0}</GamePath><EmulatorType>TeknoParrot</EmulatorType><ExecutableName>psyforcex.zip;psyforce.zip</ExecutableName></GameProfile>' -f $saved
        [System.IO.File]::WriteAllText((Join-Path $profiles 'psyforcex.xml'), $xml)
        return [pscustomobject]@{ Saved = $saved; Files = @(Get-ChildItem -LiteralPath $profiles -Filter '*.xml') }
    }
}

Describe 'Library Health and a game kept inside a merged ZIP (issue 515)' {
    BeforeEach {
        Mock Write-Log { }
        Mock Write-Host { }
        Mock Write-TpmText { }
    }

    It 'does not list the game under "Needs you" when only the saved merged ZIP is in its [TP] game folder' {
        $fixture = New-F515Fixture -FolderName 'Psychic Force EX (2.0J)(1995)[Taito FX-1][TP]' -ZipsInFolder @('psyforce.zip') -SavedZip 'psyforce.zip'
        $summary = Get-TpmGameSupportSummary -ProfileFiles $fixture.Files -ValidCodes @('psyforcex')
        @($summary.Rows)[0].NeedsYou | Should -Be 0
        @($summary.NeedsYouNames).Count | Should -Be 0
    }

    It 'still lists the game under "Needs you" when the same ZIP is not in a [TP] game folder' {
        $fixture = New-F515Fixture -FolderName 'Psychic Force EX' -ZipsInFolder @('psyforce.zip') -SavedZip 'psyforce.zip'
        $summary = Get-TpmGameSupportSummary -ProfileFiles $fixture.Files -ValidCodes @('psyforcex')
        @($summary.Rows)[0].NeedsYou | Should -Be 1
    }

    It 'still lists the game under "Needs you" when the game ZIP is also there and the saved file is the partner' {
        $fixture = New-F515Fixture -FolderName 'Psychic Force EX (2.0J)(1995)[Taito FX-1][TP]' -ZipsInFolder @('psyforcex.zip', 'psyforce.zip') -SavedZip 'psyforce.zip'
        $summary = Get-TpmGameSupportSummary -ProfileFiles $fixture.Files -ValidCodes @('psyforcex')
        @($summary.Rows)[0].NeedsYou | Should -Be 1
    }

    It 'keeps registration strict: without the switch the game ZIP is still reported missing' {
        $fixture = New-F515Fixture -FolderName 'Psychic Force EX (2.0J)(1995)[Taito FX-1][TP]' -ZipsInFolder @('psyforce.zip') -SavedZip 'psyforce.zip'
        @(Get-TpmMissingGameSetFiles -GamePath $fixture.Saved -ExecutableName 'psyforcex.zip;psyforce.zip') | Should -Be @('psyforcex.zip')
    }
}
