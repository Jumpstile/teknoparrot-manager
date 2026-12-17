#Requires -Module Pester

# RC9.7 batch B3F, #511: a game whose profile asks for a second game file (Kollon: a ZIP plus a disc image kept in a folder named "kollon")
# gets that file filled in when exactly one disc image is in the game's own folder tree, and Library Health lists the games that still have
# none, without changing anything. What a player sees or loses: an empty second path that stops the game from starting, and a disc image
# taken from the wrong game.
# Every test uses disposable folders under $TestDrive. Nothing here touches a real game folder, TeknoParrot install or UserProfiles.

BeforeAll {
    . (Join-Path $PSScriptRoot 'SupportPackage.Bootstrap.ps1')
    $assignment = @($ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$EmulatorBiosRequirements' })
    if ($assignment.Count -ne 1) { throw 'B3F tests expected exactly one production assignment of $EmulatorBiosRequirements.' }
    $script:EmulatorBiosRequirements = & ([scriptblock]::Create($assignment[0].Right.Extent.Text))
    $script:FuzzyAutoThreshold = 0.72
    $script:FuzzyTieMargin = 0.1
    $script:RawThrillsPathLimits = @{}
    $script:TitleTokenStopWords = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $script:FFBBlasterUnsupportedPlatforms = @('pcsx2x6')
    $script:FFBBlasterNamePattern = 'ffb.*blaster|blaster.*ffb'
    $script:PostgresServiceName = 'B3F-test-service-must-never-exist'

    # A game folder under $TestDrive with the given files (relative paths); returns the folder.
    function New-B3fGameFolder {
        param([string]$Root, [string]$Name, [string[]]$Files)
        $folder = Join-Path $Root $Name
        foreach ($relative in $Files) {
            $path = Join-Path $folder $relative
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
            [System.IO.File]::WriteAllText($path, 'x')
        }
        return $folder
    }
    function New-B3fRoot { return (Join-Path $TestDrive ('b3f-' + [guid]::NewGuid().ToString('N').Substring(0, 8))) }
    function New-B3fDoc {
        $doc = New-Object System.Xml.XmlDocument
        $doc.LoadXml('<GameProfile><ExecutableName>coh3002t.zip</ExecutableName><HasTwoExecutables>true</HasTwoExecutables><ExecutableName2>*.chd</ExecutableName2></GameProfile>')
        return $doc
    }
    function Write-B3fProfile {
        param([string]$Dir, [string]$Code, [string]$Name, [string]$GamePath, [string]$GamePath2 = $null, [bool]$Two = $true)
        $second = if ($null -ne $GamePath2) { '<GamePath2>' + $GamePath2 + '</GamePath2>' } else { '' }
        $xml = '<GameProfile><GameNameInternal>' + $Name + '</GameNameInternal><GamePath>' + $GamePath + '</GamePath>' + $second + '<ExecutableName>coh3002t.zip</ExecutableName><ExecutableName2>*.chd</ExecutableName2><HasTwoExecutables>' + ([string]$Two).ToLowerInvariant() + '</HasTwoExecutables></GameProfile>'
        [void][System.IO.Directory]::CreateDirectory($Dir)
        [System.IO.File]::WriteAllText((Join-Path $Dir ($Code + '.xml')), $xml, (New-Object System.Text.UTF8Encoding($false)))
    }
}

Describe 'The second game file of a game with two game files' {
    BeforeEach { Mock Write-Log {} }

    It 'fills GamePath2 with the disc image in the Kollon layout (the folder is named after neither the ZIP nor the profile)' {
        $root = New-B3fRoot
        $folder = New-B3fGameFolder -Root $root -Name 'Kollon (1.00)(2007)[Sega Triforce][TP]' -Files @('coh3002t.zip', 'kollon\kollonc.chd')
        $doc = New-B3fDoc
        (Set-SecondaryExecutablePath $doc (Join-Path $folder 'coh3002t.zip') -ProfileCode 'kollonc') | Should -BeTrue
        $doc.GameProfile.GamePath2 | Should -BeExactly (Join-Path $folder 'kollon\kollonc.chd')
    }

    It 'fills nothing when two other folders each hold a disc image' {
        $root = New-B3fRoot
        $folder = New-B3fGameFolder -Root $root -Name 'Kollon (1.00)(2007)[Sega Triforce][TP]' -Files @('coh3002t.zip', 'kollon\kollonc.chd', 'extra\spare.chd')
        $doc = New-B3fDoc
        (Set-SecondaryExecutablePath $doc (Join-Path $folder 'coh3002t.zip') -ProfileCode 'kollonc') | Should -BeFalse
        [string]$doc.GameProfile.GamePath2 | Should -Be ''
    }

    It 'still uses the disc image beside the ZIP when another folder holds one too' {
        $root = New-B3fRoot
        $folder = New-B3fGameFolder -Root $root -Name 'Kollon (1.00)(2007)[Sega Triforce][TP]' -Files @('coh3002t.zip', 'beside.chd', 'kollon\kollonc.chd')
        $doc = New-B3fDoc
        (Set-SecondaryExecutablePath $doc (Join-Path $folder 'coh3002t.zip') -ProfileCode 'kollonc') | Should -BeTrue
        $doc.GameProfile.GamePath2 | Should -BeExactly (Join-Path $folder 'beside.chd')
    }

    It 'never takes a neighbor''s disc image when the ZIP sits in a shared folder that is not a game folder' {
        $root = New-B3fRoot
        $folder = New-B3fGameFolder -Root $root -Name 'Shared games' -Files @('coh3002t.zip', 'othergame\other.chd')
        $doc = New-B3fDoc
        (Set-SecondaryExecutablePath $doc (Join-Path $folder 'coh3002t.zip') -ProfileCode 'kollonc') | Should -BeFalse
        [string]$doc.GameProfile.GamePath2 | Should -Be ''
    }
}

Describe 'Library Health lists games with no second game file and changes nothing' {
    BeforeEach {
        Mock Write-Host {}
        Mock Write-TpmText {}
        Mock Write-Log {}
        Mock Write-TpmCompactExtractionProgress {}
        Mock Read-Host { 'B' }
        Mock Get-Service { [pscustomobject]@{ Status = 'Stopped' } }
        Mock Start-Service { throw 'Health Check must never start a service.' }
        Mock Stop-Service { throw 'Health Check must never stop a service.' }
    }

    It 'lists the game with no GamePath2 and the game whose GamePath2 is gone, skips a game whose GamePath2 is fine, and leaves every byte as it was' {
        $root = New-B3fRoot
        $tp = Join-Path $root 'TeknoParrot'
        $users = Join-Path $tp 'UserProfiles'
        $script:PostgresBinDir = Join-Path $tp 'pgsql'
        $games = Join-Path $root 'Games'
        $kollon = New-B3fGameFolder -Root $games -Name 'Kollon (1.00)(2007)[Sega Triforce][TP]' -Files @('coh3002t.zip', 'kollon\kollonc.chd')
        $drive = New-B3fGameFolder -Root $games -Name 'WCCF Drive Checker (1.00)(2008)[Sega Triforce][TP]' -Files @('coh3002t.zip')
        $fine = New-B3fGameFolder -Root $games -Name 'Fine Game (1.00)(2009)[Sega Triforce][TP]' -Files @('coh3002t.zip', 'fine.chd')
        $single = New-B3fGameFolder -Root $games -Name 'Single Game (1.00)(2010)[Sega Triforce][TP]' -Files @('coh3002t.zip')
        Write-B3fProfile -Dir $users -Code 'kollonc' -Name 'Kollon' -GamePath (Join-Path $kollon 'coh3002t.zip')
        Write-B3fProfile -Dir $users -Code 'wccfdc' -Name 'WCCF Drive Checker' -GamePath (Join-Path $drive 'coh3002t.zip') -GamePath2 (Join-Path $drive 'gone.chd')
        Write-B3fProfile -Dir $users -Code 'finegame' -Name 'Fine Game' -GamePath (Join-Path $fine 'coh3002t.zip') -GamePath2 (Join-Path $fine 'fine.chd')
        Write-B3fProfile -Dir $users -Code 'singlegame' -Name 'Single Game' -GamePath (Join-Path $single 'coh3002t.zip') -Two $false
        [void][System.IO.Directory]::CreateDirectory((Join-Path $tp 'GameProfiles'))
        foreach ($code in @('kollonc', 'wccfdc', 'finegame', 'singlegame')) { Copy-Item -LiteralPath (Join-Path $users ($code + '.xml')) -Destination (Join-Path (Join-Path $tp 'GameProfiles') ($code + '.xml')) -Force }
        $before = @{}
        foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File) { $before[$file.FullName] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash }

        $result = Invoke-LibraryHealthCheck -UserProfilesDir $users -TpRoot $tp
        @($result.GameTypes.SecondFileMissing.Code | Sort-Object) | Should -Be @('kollonc', 'wccfdc')
        $row = @(Get-TpmLibraryHealthRows -Result $result | Where-Object { $_.Area -eq 'Second game file' })
        $row.Count | Should -Be 1
        $row[0].Text | Should -BeLike 'Needs attention - 2 games need a second game file*'
        $row[0].Color | Should -Be 'Yellow'
        $block = @(Get-TpmLibraryHealthDetailBlocks -Result $result | Where-Object { $_.Heading -eq 'Second game file' })
        $block.Count | Should -Be 1
        $text = $block[0].Lines -join "`n"
        $text | Should -Match 'Kollon needs \*\.chd: not set'
        $text | Should -Match 'WCCF Drive Checker needs \*\.chd: missing at '
        $text | Should -Not -Match 'Fine Game|Single Game'
        $text | Should -Match 'Nothing was changed\. Run Register only to fill it in, or pick the file in TeknoParrotUI\.'

        $after = Get-ChildItem -LiteralPath $root -Recurse -File
        @($after).Count | Should -Be $before.Count
        foreach ($file in $after) { (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash | Should -BeExactly $before[$file.FullName] }
    }

    It 'adds no row when every second game file is where the profile says' {
        $root = New-B3fRoot
        $tp = Join-Path $root 'TeknoParrot'
        $users = Join-Path $tp 'UserProfiles'
        $script:PostgresBinDir = Join-Path $tp 'pgsql'
        $fine = New-B3fGameFolder -Root (Join-Path $root 'Games') -Name 'Fine Game (1.00)(2009)[Sega Triforce][TP]' -Files @('coh3002t.zip', 'fine.chd')
        Write-B3fProfile -Dir $users -Code 'finegame' -Name 'Fine Game' -GamePath (Join-Path $fine 'coh3002t.zip') -GamePath2 (Join-Path $fine 'fine.chd')
        $result = Invoke-LibraryHealthCheck -UserProfilesDir $users -TpRoot $tp
        @(Get-TpmLibraryHealthRows -Result $result | Where-Object { $_.Area -eq 'Second game file' }).Count | Should -Be 0
        @(Get-TpmLibraryHealthDetailBlocks -Result $result | Where-Object { $_.Heading -eq 'Second game file' }).Count | Should -Be 0
    }
}

Describe 'The support package collects a game with no second game file first' {
    It 'marks it must-collect with the reason path:second-file-missing' {
        $f = New-SupportFixture
        $folder = New-B3fGameFolder -Root $f.Games -Name 'Kollon (1.00)(2007)[Sega Triforce][TP]' -Files @('coh3002t.zip')
        Write-B3fProfile -Dir $f.Profiles -Code 'kollonc' -Name 'Kollon' -GamePath (Join-Path $folder 'coh3002t.zip')
        [void](Add-SupportGame $f 'AAA')
        $r = New-TpmSupportPackage -ScriptRoot $f.Script -OutputRoot $f.Output -UserProfilesDir $f.Profiles -ApprovedGamesRoot $f.Games
        $r.Succeeded | Should -BeTrue
        $must = (Get-SupportZipText $r.PackagePath 'metadata/must-collect.json') | ConvertFrom-Json
        @($must.Games.Code) | Should -Be @('kollonc')
        @($must.Games[0].Reasons) | Should -Be @('path:second-file-missing')
    }
}
