#Requires -Module Pester

# Lane rc95ps1 (#351): every guide setting row names its guide sentence, an exact profile and a field the repo knows, and applying
# a row changes only that field. Profiles are synthetic files under TestDrive; nothing touches a real TeknoParrot install.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $productionPath = (Resolve-Path (Join-Path $script:RepoRoot 'TeknoParrot-Manager.ps1')).Path
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput([System.IO.File]::ReadAllText($productionPath), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw 'RC95Y could not parse the production script.' }
    $functionText = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Extent.Text }) -join "`r`n`r`n"
    $functionFile = Join-Path $TestDrive 'rc95y-functions.ps1'
    [System.IO.File]::WriteAllText($functionFile, $functionText, (New-Object System.Text.UTF8Encoding $false))
    . $functionFile
    $script:Definition = Join-Path $script:RepoRoot 'scripts\TpmProfileSettingFixes.json'
    $script:Entries = @((Get-Content -LiteralPath $script:Definition -Raw -Encoding UTF8 | ConvertFrom-Json).Entries)

    # Field names the repo already knows as profile fields: production script and the other tests (not this file, not the catalog).
    $knownText = [System.IO.File]::ReadAllText($productionPath) + "`n" + ((Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' | Where-Object { $_.Name -ne 'RC95Proof.Y.Tests.ps1' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    $script:KnownText = $knownText

    # A profile with the row's field at $Value plus a neighbor field that must never change.
    function New-RcyProfile {
        param([string]$Dir, [string]$Code, [string]$Category, [string]$Field, [string]$Value)
        $xml = '<?xml version="1.0" encoding="utf-8"?><GameProfile><GamePath>C:\Games\' + $Code + '\game.exe</GamePath><ConfigValues>' +
            '<FieldInformation><CategoryName>General</CategoryName><FieldName>Neighbor</FieldName><FieldValue>keep</FieldValue><FieldType>Text</FieldType></FieldInformation>' +
            '<FieldInformation><CategoryName>' + $Category + '</CategoryName><FieldName>' + $Field + '</FieldName><FieldValue>' + $Value + '</FieldValue><FieldType>Text</FieldType></FieldInformation>' +
            '</ConfigValues></GameProfile>'
        [System.IO.File]::WriteAllText((Join-Path $Dir ($Code + '.xml')), $xml, (New-Object System.Text.UTF8Encoding $false))
    }
    function Get-RcyValue {
        param([string]$Dir, [string]$Code, [string]$Field)
        $doc = New-Object System.Xml.XmlDocument
        $doc.Load((Join-Path $Dir ($Code + '.xml')))
        return [string]$doc.SelectSingleNode("/GameProfile/ConfigValues/FieldInformation[FieldName='$Field']/FieldValue").InnerText
    }

    Mock Write-Log {}
    Mock Write-TpmCompactExtractionProgress {}
    Mock Write-TpmOutcome {}
    # The backup mock copies the folder, like the real backup, so the test can restore it (the undo) and see what the backup held.
    Mock New-TpmVerifiedUserProfilesBackup {
        $script:RcyBackupDir = Join-Path (Split-Path -Parent $UserProfilesDir) ('backup-' + [guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath $UserProfilesDir -Destination $script:RcyBackupDir -Recurse
        [pscustomobject]@{ Verified = $true }
    }
}

Describe 'Guide setting catalog rows' {
    It 'gives every row a guide sentence, an exact profile and a different from and to value' {
        # Mutation: add a row with no Source, no ProfileId or To equal to From -> this fails.
        $script:Entries.Count | Should -BeGreaterThan 3
        foreach ($e in $script:Entries) {
            [string]$e.Source | Should -Not -BeNullOrEmpty -Because ("$($e.ProfileId) $($e.Field) needs a guide sentence")
            [string]$e.ProfileId | Should -Match '^[\w-]+$'
            [string]$e.Category | Should -Not -BeNullOrEmpty
            [string]$e.From | Should -Not -BeExactly ([string]$e.To)
            [string]$e.Source | Should -Match '^[\x20-\x7E]+$' -Because 'the catalog stays ASCII'
        }
    }

    It 'names a field the repo already knows, once per profile' {
        # Mutation: add a row for an invented field name -> it appears nowhere else in the repo and this fails.
        foreach ($e in $script:Entries) {
            $pattern = '(?<![A-Za-z0-9_])' + [regex]::Escape([string]$e.Field) + '(?![A-Za-z0-9_])'
            [regex]::IsMatch($script:KnownText, $pattern) | Should -BeTrue -Because ("$($e.Field) must exist in the profile schema the repo knows")
        }
        $keys = @($script:Entries | ForEach-Object { '{0}|{1}|{2}' -f $_.ProfileId, $_.Category, $_.Field })
        @($keys | Select-Object -Unique).Count | Should -Be $keys.Count
    }

    It 'quotes the field name in its guide sentence' {
        # Mutation: a Source that does not mention the field it justifies.
        foreach ($e in $script:Entries) { [string]$e.Source | Should -Match ([regex]::Escape([string]$e.Field)) }
    }
}

Describe 'Applying a guide setting row' {
    BeforeEach {
        $script:dir = Join-Path $TestDrive ('p-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:dir -Force | Out-Null
    }

    It 'changes only the row field, and the backup holds the old value so the undo restores it' {
        # Mutation: write before the backup, or touch another field -> the backup shows the new value or the neighbor changes.
        foreach ($e in $script:Entries) {
            $d = Join-Path $script:dir ($e.ProfileId + '-' + $e.Field)
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            New-RcyProfile -Dir $d -Code $e.ProfileId -Category $e.Category -Field $e.Field -Value $e.From
            $before = [System.IO.File]::ReadAllText((Join-Path $d ($e.ProfileId + '.xml')))
            $row = Join-Path $d 'one-row.json'
            $json = '{"Schema":1,"Entries":[' + ($e | ConvertTo-Json -Compress) + ']}'
            [System.IO.File]::WriteAllText($row, $json, (New-Object System.Text.UTF8Encoding $false))
            $script:RcyBackupDir = $null
            Invoke-TpmProfileSettingFixes -UserProfilesDir $d -DefinitionPath $row
            Get-RcyValue -Dir $d -Code $e.ProfileId -Field $e.Field | Should -BeExactly ([string]$e.To)
            Get-RcyValue -Dir $d -Code $e.ProfileId -Field 'Neighbor' | Should -BeExactly 'keep'
            $script:RcyBackupDir | Should -Not -BeNullOrEmpty
            [System.IO.File]::ReadAllText((Join-Path $script:RcyBackupDir ($e.ProfileId + '.xml'))) | Should -BeExactly $before
            # The undo: put the backup copy back and the profile is the original again.
            Copy-Item -LiteralPath (Join-Path $script:RcyBackupDir ($e.ProfileId + '.xml')) -Destination (Join-Path $d ($e.ProfileId + '.xml')) -Force
            Get-RcyValue -Dir $d -Code $e.ProfileId -Field $e.Field | Should -BeExactly ([string]$e.From)
        }
    }

    It 'refuses a profile that does not match: other profile name, other value, or missing field' {
        # Mutation: apply to any profile, or overwrite a value the player chose -> one of these three changes.
        $e = @($script:Entries | Where-Object { $_.ProfileId -eq 'Primevil' -and $_.Field -eq 'HideCursor' })[0]
        New-RcyProfile -Dir $script:dir -Code 'SomeOtherGame' -Category $e.Category -Field $e.Field -Value $e.From
        New-RcyProfile -Dir $script:dir -Code 'Primevil' -Category $e.Category -Field $e.Field -Value 'player-choice'
        Invoke-TpmProfileSettingFixes -UserProfilesDir $script:dir -DefinitionPath $script:Definition
        Get-RcyValue -Dir $script:dir -Code 'SomeOtherGame' -Field $e.Field | Should -BeExactly ([string]$e.From)
        Get-RcyValue -Dir $script:dir -Code 'Primevil' -Field $e.Field | Should -BeExactly 'player-choice'
        Remove-Item -LiteralPath (Join-Path $script:dir 'Primevil.xml') -Force
        New-RcyProfile -Dir $script:dir -Code 'Primevil' -Category $e.Category -Field 'OtherField' -Value $e.From
        Invoke-TpmProfileSettingFixes -UserProfilesDir $script:dir -DefinitionPath $script:Definition
        Get-RcyValue -Dir $script:dir -Code 'Primevil' -Field 'OtherField' | Should -BeExactly ([string]$e.From)
    }
}
