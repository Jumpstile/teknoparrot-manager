#Requires -Module Pester

# Issue 382: the dat reader reads TPUISchemaVersion (root attribute or header child), the second profile, the second executable and the
# test menu executable per game, and stops safely on a format version it does not know. Synthetic dat text only; the product script is
# parsed and only the two functions needed are dot-sourced. Each It names the mutation that makes it fail.

BeforeAll {
    $scriptPath = (Resolve-Path (Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95 tests could not parse the production script.' }
    $names = @('Build-DatIndexFromStream', 'Get-NormalizedGameKey')
    $text = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $names -contains $args[0].Name }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $file = Join-Path $TestDrive 'rc95-functions.ps1'
    [System.IO.File]::WriteAllText($file, $text, (New-Object System.Text.UTF8Encoding $false))
    . $file
    function Write-Log { param([string]$msg) }
    # The product wraps this line with Write-TpmText; here it only needs to reach Write-Host so the tests can count it.
    function Write-TpmText { param([string]$Text, [string]$Color, [int]$Indent, [int]$HangingIndent, [string]$Prefix, [switch]$BlankBefore, [switch]$BlankAfter, [int]$MaxWidth, [switch]$BreakLongWords) Write-Host $Text }
    function Write-TpmCompactExtractionProgress { param($Phase, $Label, $Current, $Total, $StartedAt, [switch]$Complete, $Outcome) }

    if (-not ('Rc95CountingStream' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
public class Rc95CountingStream : Stream {
    private readonly Stream inner;
    public long TotalRead; public int MaxRead;
    public Rc95CountingStream(Stream s) { inner = s; }
    public override int Read(byte[] buffer, int offset, int count) {
        int n = inner.Read(buffer, offset, count);
        TotalRead += n; if (n > MaxRead) MaxRead = n; return n;
    }
    public override bool CanRead { get { return true; } }
    public override bool CanSeek { get { return false; } }
    public override bool CanWrite { get { return false; } }
    public override long Length { get { return inner.Length; } }
    public override long Position { get { return inner.Position; } set { throw new NotSupportedException(); } }
    public override void Flush() { }
    public override long Seek(long o, SeekOrigin s) { throw new NotSupportedException(); }
    public override void SetLength(long v) { throw new NotSupportedException(); }
    public override void Write(byte[] b, int o, int c) { throw new NotSupportedException(); }
}
'@
    }

    function Read-Rc95Dat {
        param([string]$Xml)
        $stream = New-Object System.IO.MemoryStream (, [System.Text.Encoding]::UTF8.GetBytes($Xml))
        try { return (Build-DatIndexFromStream -stream $stream) } finally { $stream.Dispose() }
    }
    function New-Rc95Dat {
        param([string]$Root = '<datafile>', [string]$Header = '<header><TPUISchemaVersion>1</TPUISchemaVersion></header>')
        return ('<?xml version="1.0"?>' + $Root + $Header +
            '<game name="Two Part Game"><GameProfile>TWOPART</GameProfile><Executable>first.exe</Executable><Executable>other.exe</Executable>' +
            '<GameProfile2>TWOPART2</GameProfile2><Executable2>second.exe</Executable2><Executable2>skip.exe</Executable2>' +
            '<TestMenuExecutable>testmenu.exe</TestMenuExecutable><rom name="a.bin" size="1" crc="00000001" /></game>' +
            '<game name="Plain Game"><GameProfile>PLAIN</GameProfile><Executable>plain.exe</Executable><rom name="c.bin" size="1" crc="00000003" /></game>' +
            '</datafile>')
    }
}

Describe 'The dat reader and the newer game fields (issue 382)' {
    BeforeEach { Mock Write-Log { }; Mock Write-Host { } }

    It 'keeps the second profile, the first second executable and the test menu executable; a game without them gets empty text' {
        # Mutation: drop the GameProfile2 / Executable2 / TestMenuExecutable arms or the reset at each game start -> fails.
        $index = Read-Rc95Dat -Xml (New-Rc95Dat)
        $two = $index[(Get-NormalizedGameKey 'Two Part Game')]
        $two.Executable | Should -Be 'first.exe'
        $two.ProfileCode2 | Should -Be 'TWOPART2'
        $two.Executable2 | Should -Be 'second.exe'
        $two.TestMenuExecutable | Should -Be 'testmenu.exe'
        $plain = $index[(Get-NormalizedGameKey 'Plain Game')]
        $plain.ProfileCode2 | Should -BeExactly ''
        $plain.Executable2 | Should -BeExactly ''
        $plain.TestMenuExecutable | Should -BeExactly ''
    }

    It 'reads a game with only some elements and skips a game with no profile' {
        $xml = '<datafile><game name="Half"><GameProfile>HALF</GameProfile><GameProfile2>HALF2</GameProfile2></game><game name="None"><Executable>x.exe</Executable></game></datafile>'
        $index = Read-Rc95Dat -Xml $xml
        $index.Count | Should -Be 1
        $index[(Get-NormalizedGameKey 'Half')].ProfileCode2 | Should -Be 'HALF2'
        $index[(Get-NormalizedGameKey 'Half')].Executable2 | Should -BeExactly ''
    }
}

Describe 'The dat reader and TPUISchemaVersion (issue 382)' {
    BeforeEach { Mock Write-Log { }; Mock Write-Host { } }

    It 'reads a dat with no version, version 0 and version 1 (child or root attribute) without a warning' {
        # Mutation: treat 0 or an absent version as unknown -> an empty index and a warning.
        foreach ($xml in @(
            (New-Rc95Dat -Header ''),
            (New-Rc95Dat -Header '<header><TPUISchemaVersion>0</TPUISchemaVersion></header>'),
            (New-Rc95Dat),
            (New-Rc95Dat -Root '<datafile TPUISchemaVersion="1">' -Header '')
        )) {
            (Read-Rc95Dat -Xml $xml).Count | Should -Be 2
        }
        Should -Invoke Write-Host -Times 0 -Exactly
    }

    It 'stops with an empty index and a plain warning on an unknown version in the header' {
        # Mutation: warn but keep reading, or skip the check -> the index has games / no warning.
        (Read-Rc95Dat -Xml (New-Rc95Dat -Header '<header><TPUISchemaVersion>2</TPUISchemaVersion></header>')).Count | Should -Be 0
        Should -Invoke Write-Host -Times 2 -Exactly -ParameterFilter { $Object -match 'format 2|Look for an update' }
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $msg -match 'TPUISchemaVersion 2' }
        # The callers print "no entries found -- check the ZIP" only when this is empty; after a refusal that line would send the player the wrong way (issue 382).
        $script:TpmDatSchemaRefused | Should -Be '2'
        (Read-Rc95Dat -Xml (New-Rc95Dat)).Count | Should -Be 2
        $script:TpmDatSchemaRefused | Should -BeExactly ''
    }

    It 'stops with an empty index on an unknown version given as a root attribute' {
        # Mutation: do not read the root attribute -> the games are read.
        (Read-Rc95Dat -Xml (New-Rc95Dat -Root '<datafile TPUISchemaVersion="9">' -Header '')).Count | Should -Be 0
        Should -Invoke Write-Host -Times 2 -Exactly
    }
}

Describe 'The dat reader stays a streaming reader (issue 382)' {
    BeforeEach { Mock Write-Log { }; Mock Write-Host { } }

    It 'never asks the stream for more than a small block at once and reads every game' {
        # Mutation: load the whole document (XmlDocument / ReadToEnd) -> one huge Read call, or a Length-sized buffer.
        $roms = (1..20 | ForEach-Object { '<rom name="r{0}.bin" size="1" crc="00000001" />' -f $_ }) -join ''
        $games = (1..3000 | ForEach-Object { '<game name="Game {0}"><GameProfile>P{0}</GameProfile><Executable>e{0}.exe</Executable><GameProfile2>Q{0}</GameProfile2>{1}</game>' -f $_, $roms }) -join ''
        $bytes = [System.Text.Encoding]::UTF8.GetBytes('<datafile><header><TPUISchemaVersion>1</TPUISchemaVersion></header>' + $games + '</datafile>')
        $bytes.Length | Should -BeGreaterThan 1000000
        $stream = New-Object Rc95CountingStream (New-Object System.IO.MemoryStream (, $bytes))
        $index = Build-DatIndexFromStream -stream $stream
        $index.Count | Should -Be 3000
        $stream.TotalRead | Should -Be $bytes.Length
        $stream.MaxRead | Should -BeLessThan 262144
    }

    It 'reads only the start of the file when the version is unknown' {
        $games = (1..3000 | ForEach-Object { '<game name="Game {0}"><GameProfile>P{0}</GameProfile></game>' -f $_ }) -join ''
        $bytes = [System.Text.Encoding]::UTF8.GetBytes('<datafile><header><TPUISchemaVersion>5</TPUISchemaVersion></header>' + $games + '</datafile>')
        $stream = New-Object Rc95CountingStream (New-Object System.IO.MemoryStream (, $bytes))
        (Build-DatIndexFromStream -stream $stream).Count | Should -Be 0
        $stream.TotalRead | Should -BeLessThan ($bytes.Length / 4)
    }
}
