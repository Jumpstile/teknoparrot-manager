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
        $xml = '<GameProfile><GameName>' + $Name + '</GameName><GamePath>' + $GamePath + '</GamePath>' + $second + '<ExecutableName>coh3002t.zip</ExecutableName><ExecutableName2>*.chd</ExecutableName2><HasTwoExecutables>' + ([string]$Two).ToLowerInvariant() + '</HasTwoExecutables></GameProfile>'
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
