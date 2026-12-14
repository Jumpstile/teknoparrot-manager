#Requires -Module Pester

# Companion ZIPs come from the TeknoParrot game list (DAT), not from a table in TPM. What a player sees or loses:
#   a Bally Midway or Spy Hunter game that lacks midssio.zip (or midcsd.zip) beside its game ZIP is flagged, a game that holds a real
#   BIOS ZIP (neogeo.zip, naomi.zip) or keeps its files in folders is never flagged for a ZIP, the game's own ZIP is never a companion,
#   and with no game list loaded no game is flagged at all.
# Facts only (profile code, game ZIP, extra ZIPs with sizes); the fixture list is built from them under $TestDrive, never a copy of the real list.

BeforeAll {
    $scriptPath = Join-Path $PSScriptRoot '..\TeknoParrot-Manager.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'The production script did not parse.' }
    $functionFile = Join-Path $TestDrive 'dat-companion-functions.ps1'
    ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n" | Set-Content -LiteralPath $functionFile -Encoding utf8
    . $functionFile
    . (Join-Path $PSScriptRoot 'TpmExtractedScriptState.ps1')
    function Write-TpmCompactExtractionProgress { param([Parameter(ValueFromRemainingArguments)]$Rest) }
    function Write-Log { param([Parameter(ValueFromRemainingArguments)]$Rest) }

    # One game list entry. Extra = @(@('name', size), ...) top-level files besides the game ZIP.
    function New-CzGame {
        param([string]$Code, [string]$Exe, $Extra = @(), [string]$Code2 = '', [string]$Exe2 = '', [string]$Name = '')
        $title = if ($Name) { $Name } else { "Game $Code (2000)[Fake][TP]" }
        $roms = New-Object System.Collections.Generic.List[string]
        if ($Exe -and $Exe -notmatch '[\\/]') { [void]$roms.Add(('<rom name="{0}" size="325028" crc="56f1fe2c"/>' -f $Exe)) }
        foreach ($item in @($Extra)) { [void]$roms.Add(('<rom name="{0}" size="{1}" crc="b3a3c360"/>' -f $item[0], $item[1])) }
        return ('<game name="{0}"><GameProfile>{1}</GameProfile><GameProfile2>{2}</GameProfile2><Executable>{3}</Executable><Executable2>{4}</Executable2>{5}</game>' -f $title, $Code, $Code2, $Exe, $Exe2, ($roms -join ''))
    }
    function Read-CzCompanions {
        param([string[]]$Games)
        $xml = '<?xml version="1.0"?><datafile><header><TPUISchemaVersion>1</TPUISchemaVersion></header>' + ($Games -join '') + '</datafile>'
        $sink = @{}
        $stream = New-Object IO.MemoryStream (, [Text.Encoding]::UTF8.GetBytes($xml))
        [void](Build-DatIndexFromStream $stream -CompanionSink $sink)
        return $sink
    }
}

Describe 'Companion ZIPs from the game list' {
    It 'finds midssio.zip for the Bally Midway and Spy Hunter sets and midcsd.zip too for Spy Hunter and Turbo Tag, and none for the other five' {
        $midssio = @(, @('midssio.zip', 150))
        $both = @(@('midcsd.zip', 210), @('midssio.zip', 150))
        $games = @()
        foreach ($code in 'mcr_domino', 'mcr_dotron', 'mcr_dpoker', 'mcr_journey', 'mcr_kick', 'mcr_kroozr', 'mcr_shollow', 'mcr_solarfox', 'mcr_tapper', 'mcr_timber', 'mcr_tron', 'mcr_twotiger', 'mcr_wacko', 'spyhunter_crater', 'spyhunter_demoderm') {
            $games += New-CzGame -Code $code -Exe ($code.Split('_')[1] + '.zip') -Extra $midssio
        }
        foreach ($code in 'spyhunter_spyhunt', 'spyhunter_turbotag') { $games += New-CzGame -Code $code -Exe ($code.Split('_')[1] + '.zip') -Extra $both }
        foreach ($code in 'spyhunter_maxrpm', 'spyhunter_powerdrv', 'spyhunter_rampage', 'spyhunter_sarge', 'spyhunter_stargrds') { $games += New-CzGame -Code $code -Exe ($code.Split('_')[1] + '.zip') }
        $map = Read-CzCompanions $games
        @($map.Keys | Where-Object { $_ -notlike 'zip:*' }).Count | Should -Be 22   # the 'zip:' keys are the same games found by their game ZIP name
        @($map.Keys | Where-Object { $_ -notlike 'zip:*' -and @($map[$_]).Count -gt 0 }).Count | Should -Be 17
        @($map.Keys | Where-Object { $_ -notlike 'zip:*' -and @($map[$_]).Count -eq 1 -and $map[$_][0] -eq 'midssio.zip' }).Count | Should -Be 15
        ((@($map['spyhunter_spyhunt']) | Sort-Object) -join ',') | Should -Be 'midcsd.zip,midssio.zip'
        ((@($map['spyhunter_turbotag']) | Sort-Object) -join ',') | Should -Be 'midcsd.zip,midssio.zip'
        foreach ($code in 'spyhunter_maxrpm', 'spyhunter_powerdrv', 'spyhunter_rampage', 'spyhunter_sarge', 'spyhunter_stargrds') { @($map[$code]).Count | Should -Be 0 }
    }

    It 'never lists a BIOS ZIP of a ROM-set loader game, a game that keeps its files in folders, or the game ZIP itself' {
        # Mutation: take every extra ZIP (drop the placeholder-size rule) -> neogeo.zip and sys573.zip are listed for hundreds of games.
        $map = Read-CzCompanions @(
            (New-CzGame -Code 'mvs_fake' -Exe 'mvs_fake.zip' -Extra @(, @('neogeo.zip', 5246338)))
            (New-CzGame -Code 'ddr_fake' -Exe 'ddr_fake.zip' -Extra @(@('k573_dio.zip', 134), @('sys573.zip', 1573508)))
            (New-CzGame -Code 'NitroLike' -Exe 'pm/g7/atv/game2' -Extra @(@('pm/g7/inner.zip', 100), @('pm/', 0)))
            (New-CzGame -Code 'TinyGame' -Exe 'tiny.zip' -Extra @(, @('tiny.zip', 100)))
            (New-CzGame -Code 'PlainGame' -Exe 'plain.zip')
        )
        foreach ($code in 'mvs_fake', 'ddr_fake', 'NitroLike', 'TinyGame', 'PlainGame') { @($map[$code]).Count | Should -Be 0 }
    }

    It 'gives both profiles of a two-profile game the companions, and keeps only what two entries for one profile both list' {
        $map = Read-CzCompanions @(
            (New-CzGame -Code 'twoA' -Code2 'twoB' -Exe 'two.zip' -Extra @(, @('midssio.zip', 150)))
            (New-CzGame -Code 'versions' -Exe 'v1.zip' -Extra @(@('midcsd.zip', 210), @('midssio.zip', 150)))
            (New-CzGame -Code 'versions' -Exe 'v2.zip' -Extra @(, @('midssio.zip', 150)))
        )
        @($map['twoA']) | Should -Be @('midssio.zip')
        @($map['twoB']) | Should -Be @('midssio.zip')
        @($map['versions']) | Should -Be @('midssio.zip')
    }

    It 'finds Demolition Derby (mcr_demoderb) by its game ZIP, which the list names only under spyhunter_demoderm, and warns until midssio.zip is there' {
        # Mutation: look up the profile code only -> mcr_demoderb is never flagged. A game ZIP shared with a game that has no companion gives none.
        $script:TpmDatCompanionZips = Read-CzCompanions @(
            (New-CzGame -Code 'spyhunter_demoderm' -Exe 'demoderb.zip' -Extra @(, @('midssio.zip', 150)))
            (New-CzGame -Code 'plain_one' -Exe 'shared.zip')
            (New-CzGame -Code 'plain_two' -Exe 'shared.zip' -Extra @(, @('midssio.zip', 150)))
        )
        $tp = Join-Path $TestDrive 'tp-derby'
        $profiles = Join-Path $tp 'GameProfiles'
        $users = Join-Path $TestDrive 'up-derby'
        $games = Join-Path $TestDrive 'derby-games'
        New-Item -ItemType Directory -Path $profiles, $users, $games | Out-Null
        foreach ($code in 'mcr_demoderb', 'other_shared') {
            $zip = if ($code -eq 'mcr_demoderb') { 'demoderb.zip' } else { 'shared.zip' }
            Set-Content -LiteralPath (Join-Path $profiles ($code + '.xml')) -Value "<GameProfile><EmulatorType>TeknosArcade</EmulatorType><ExecutableName>$zip</ExecutableName></GameProfile>"
        }
        (Get-TpmCompanionZips -Code 'mcr_demoderb' -TeknoParrotRoot $tp) | Should -Be @('midssio.zip')
        @(Get-TpmCompanionZips -Code 'other_shared' -TeknoParrotRoot $tp).Count | Should -Be 0
        @(Get-TpmCompanionZips -Code 'mcr_demoderb').Count | Should -Be 0   # without TeknoParrot's profile folder only the code can be looked up
        $game = Join-Path $games 'demoderb.zip'; Set-Content -LiteralPath $game -Value 'x'
        Set-Content -LiteralPath (Join-Path $users 'mcr_demoderb.xml') -Value "<GameProfile><GameNameInternal>Demolition Derby</GameNameInternal><EmulatorType>TeknosArcade</EmulatorType><GamePath>$game</GamePath><ExecutableName>demoderb.zip</ExecutableName></GameProfile>"
        $files = @(Get-ChildItem -LiteralPath $users -Filter '*.xml')
        @((Get-TpmGameSupportSummary -ProfileFiles $files -ValidCodes @('mcr_demoderb') -TeknoParrotRoot $tp).NeedsYouNames) | Should -Contain 'Demolition Derby'
        Set-Content -LiteralPath (Join-Path $games 'midssio.zip') -Value 'x'
        @((Get-TpmGameSupportSummary -ProfileFiles $files -ValidCodes @('mcr_demoderb') -TeknoParrotRoot $tp).NeedsYouNames) | Should -Not -Contain 'Demolition Derby'
    }

    It 'warns about a missing companion ZIP from the game list and says nothing when no game list is loaded' {
        $dir = Join-Path $TestDrive 'up'
        $games = Join-Path $TestDrive 'mcr'
        New-Item -ItemType Directory -Path $dir, $games | Out-Null
        $game = Join-Path $games 'tron.zip'; Set-Content -LiteralPath $game -Value 'x'
        Set-Content -LiteralPath (Join-Path $dir 'mcr_tron.xml') -Value "<GameProfile><GameNameInternal>Tron</GameNameInternal><EmulatorType>TeknosArcade</EmulatorType><GamePath>$game</GamePath><ExecutableName>tron.zip</ExecutableName></GameProfile>"
        $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.xml')
        $script:TpmDatCompanionZips = $null
        @((Get-TpmGameSupportSummary -ProfileFiles $files -ValidCodes @('mcr_tron')).NeedsYouNames) | Should -Not -Contain 'Tron'
        $script:TpmDatCompanionZips = Read-CzCompanions @(New-CzGame -Code 'mcr_tron' -Exe 'tron.zip' -Extra @(, @('midssio.zip', 150)))
        @((Get-TpmGameSupportSummary -ProfileFiles $files -ValidCodes @('mcr_tron')).NeedsYouNames) | Should -Contain 'Tron'
        Set-Content -LiteralPath (Join-Path $games 'midssio.zip') -Value 'x'
        @((Get-TpmGameSupportSummary -ProfileFiles $files -ValidCodes @('mcr_tron')).NeedsYouNames) | Should -Not -Contain 'Tron'
    }
}
