#Requires -Module Pester

# Rc97 LB1: the LaunchBox "add details" step (G) first runs the same link step as L (names and Games Database IDs), so the details
# step finds the games. What a user sees or loses: with the games list present the link step runs before the details, with its own
# preview and its own Y; without a TeknoParrot folder or without the games list G just adds details as before; a game with no ID gets
# its ID and official name, a name the user typed stays.
# The production script is parsed and only its function definitions are dot-sourced; no top-level product code runs.
# Everything lives under TestDrive. What this CANNOT prove: LaunchBox's real 400 MB game list or LaunchBox reading the saved IDs.

BeforeAll {
    $productionPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($productionPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'LB1 tests could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $script:Lb1FunctionFile = Join-Path $TestDrive 'tpm-lb1-functions.ps1'
    [System.IO.File]::WriteAllText($script:Lb1FunctionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $script:Lb1FunctionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([string[]]@('the', 'of', 'a', 'an', 'and', 'vs', 'vs.', 'in', 'for', 'to'), [System.StringComparer]::OrdinalIgnoreCase)
    if (-not ('TpmTestGamesDbWriter' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class TpmTestGamesDbWriter {
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_open_v2(byte[] file, out IntPtr db, int flags, IntPtr vfs);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] static extern int sqlite3_exec(IntPtr db, byte[] sql, IntPtr cb, IntPtr arg, IntPtr err);
    public static void Build(string path, string sql) {
        IntPtr db;
        if (sqlite3_open_v2(Encoding.UTF8.GetBytes(path + "\0"), out db, 6, IntPtr.Zero) != 0) throw new Exception("fixture open failed");
        try { if (sqlite3_exec(db, Encoding.UTF8.GetBytes(sql + "\0"), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) != 0) throw new Exception("fixture sql failed"); }
        finally { sqlite3_close(db); }
    }
}
'@
    }

    # A fake LaunchBox folder with the games list, and a fake TeknoParrot folder with metadata only.
    function New-Lb1Fixture {
        param([switch]$NoGamesDb)
        $root = Join-Path $TestDrive ('lb1-' + [guid]::NewGuid().ToString('N'))
        $lb = Join-Path $root 'LaunchBox'
        $tp = Join-Path $root 'TeknoParrot'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $lb 'Data\Platforms'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $lb 'Metadata'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $tp 'Metadata'))
        if (-not $NoGamesDb) {
            [TpmTestGamesDbWriter]::Build((Join-Path $lb 'Metadata\LaunchBox.Metadata.db'), @"
CREATE TABLE Games (DatabaseID INTEGER, Name TEXT, Platform TEXT);
CREATE TABLE GameAlternateTitles (AlternateName TEXT, DatabaseID INTEGER, Region TEXT, AltNameCompareValue TEXT);
INSERT INTO Games VALUES (11, 'Too Spicy', 'Arcade');
"@)
        }
        foreach ($code in @('TooSpicy', 'Handmade')) { [System.IO.File]::WriteAllText((Join-Path $tp "Metadata\$code.json"), '{"game_name":"Too Spicy"}') }
        $emuId = [guid]::NewGuid().ToString()
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Emulators.xml'), "<LaunchBox><Emulator><ID>$emuId</ID><Title>TeknoParrot</Title><ApplicationPath>C:\TP\TeknoParrotUi.exe</ApplicationPath></Emulator><EmulatorPlatform><Emulator>$emuId</Emulator><Platform>TeknoParrot</Platform></EmulatorPlatform></LaunchBox>")
        $game = { param($id, $title, $code) "<Game><ID>$id</ID><Title>$title</Title><Platform>TeknoParrot</Platform><Emulator>$emuId</Emulator><ApplicationPath>Emulators\TeknoParrot\UserProfiles\$code.xml</ApplicationPath></Game>" }
        $games = @((& $game 'g1' 'TooSpicy' 'TooSpicy'), (& $game 'g4' 'My Own Name' 'Handmade')) -join ''
        [System.IO.File]::WriteAllText((Join-Path $lb 'Data\Platforms\TeknoParrot.xml'), "<LaunchBox>$games</LaunchBox>")
        return [pscustomobject]@{ Root = $root; Lb = $lb; Tp = $tp; Backups = (Join-Path $root 'Backups\LaunchBoxBackups'); Platform = (Join-Path $lb 'Data\Platforms\TeknoParrot.xml') }
    }
}

Describe 'Rc97 LB1: G runs the link step first' {
    BeforeEach {
        Mock Write-Log {}
        Mock Write-TpmText {}
        Mock Write-Host {}
        Mock Write-TpmLaunchBoxResult {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Write-TpmLaunchBoxEnrichResult {}
        Mock Show-TpmDetailBlocks {}
        Mock Get-TpmLaunchBoxStepPlatforms { @('TeknoParrot') }
        Mock Invoke-TpmLaunchBoxAdoptStep {}
        $script:Lb1Calls = [System.Collections.Generic.List[string]]::new()
        Mock Invoke-TpmLaunchBoxEnrich { $script:Lb1Calls.Add('Enrich'); [pscustomobject]@{ Reason = 'PREVIEW'; WouldChangeFiles = 0 } }
    }

    It 'runs the link step with the LaunchBox folder and TeknoParrot folder, before the details are planned' {
        # Mutation: remove the added call -> the link step is never run from G.
        $fx = New-Lb1Fixture
        Mock Invoke-TpmLaunchBoxIdLinkStep { $script:Lb1Calls.Add('Link') }
        Invoke-TpmLaunchBoxEnrichStep -UserProfilesDir (Join-Path $fx.Root 'UserProfiles') -LbRoot $fx.Lb -TpRoot $fx.Tp
        Should -Invoke Invoke-TpmLaunchBoxIdLinkStep -Times 1 -Exactly -ParameterFilter { $LbRoot -eq $fx.Lb -and $TpRoot -eq $fx.Tp }
        ($script:Lb1Calls -join ',') | Should -BeExactly 'Link,Enrich'
    }

    It 'skips the link step when there is no TeknoParrot folder' {
        $fx = New-Lb1Fixture
        Mock Invoke-TpmLaunchBoxIdLinkStep {}
        Invoke-TpmLaunchBoxEnrichStep -UserProfilesDir (Join-Path $fx.Root 'UserProfiles') -LbRoot $fx.Lb -TpRoot ''
        Should -Invoke Invoke-TpmLaunchBoxIdLinkStep -Times 0 -Exactly
        Should -Invoke Invoke-TpmLaunchBoxEnrich -Times 1
    }

    It 'skips the link step when the LaunchBox games list is missing, and still adds details' {
        $fx = New-Lb1Fixture -NoGamesDb
        Mock Invoke-TpmLaunchBoxIdLinkStep {}
        Invoke-TpmLaunchBoxEnrichStep -UserProfilesDir (Join-Path $fx.Root 'UserProfiles') -LbRoot $fx.Lb -TpRoot $fx.Tp
        Should -Invoke Invoke-TpmLaunchBoxIdLinkStep -Times 0 -Exactly
        Should -Invoke Invoke-TpmLaunchBoxEnrich -Times 1
    }

    It 'gives a game with no ID its ID and official name after one Y, keeps a typed name, and still adds details' {
        $fx = New-Lb1Fixture
        Mock Get-TpmLaunchBoxBackupRoot { $fx.Backups }
        Mock Wait-TpmForProcessClose { $true }
        Mock Save-TpmLaunchBoxFolderApproved {}
        Mock Read-TpmChoice { $Default }
        Mock Read-TpmYesNo { 'Y' }
        Invoke-TpmLaunchBoxEnrichStep -UserProfilesDir (Join-Path $fx.Root 'UserProfiles') -LbRoot $fx.Lb -TpRoot $fx.Tp
        $xml = [xml][System.IO.File]::ReadAllText($fx.Platform)
        $xml.SelectSingleNode('/LaunchBox/Game[ID="g1"]/DatabaseID').InnerText | Should -Be '11'
        $xml.SelectSingleNode('/LaunchBox/Game[ID="g1"]/Title').InnerText | Should -Be 'Too Spicy'
        $xml.SelectSingleNode('/LaunchBox/Game[ID="g4"]/Title').InnerText | Should -Be 'My Own Name'
        Should -Invoke Invoke-TpmLaunchBoxEnrich -Times 1
        @(Get-ChildItem -LiteralPath $fx.Backups -Recurse -File -ErrorAction SilentlyContinue).Count | Should -BeGreaterThan 0
    }
}
