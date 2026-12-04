param([string]$RepositoryRoot = [IO.Path]::GetDirectoryName($PSScriptRoot))

BeforeAll {
    $script:MigrationProbeEvidence=[string]$TestDrive
    $script:MigrationSource=Join-Path $RepositoryRoot 'TeknoParrot-Manager.ps1'
    $errors=$null
    $script:MigrationAst=[Management.Automation.Language.Parser]::ParseFile($script:MigrationSource,[ref]$null,[ref]$errors)
    if($errors.Count){throw 'Source parse failed.'}
    foreach($function in @($script:MigrationAst.EndBlock.Statements|Where-Object {$_ -is [Management.Automation.Language.FunctionDefinitionAst]})){
        . ([scriptblock]::Create($function.Extent.Text))
    }
    function Write-TpmCompactExtractionProgress {param($Phase,$Label,$Current,$Total,$StartedAt,[switch]$Complete)}
    function Write-Log {param([string]$msg)}
    function New-OverridesMigrationFixture {
        param([switch]$WithLog)
        $root=Join-Path $script:MigrationProbeEvidence ('pester-'+[guid]::NewGuid().ToString('N'))
        if(-not (Test-TpmNoReparsePath $root)){throw 'Fixture path is unsafe.'}
        $program=Join-Path $root 'program'
        $tp=Join-Path $root 'TeknoParrot'
        [void][IO.Directory]::CreateDirectory($program)
        [void][IO.Directory]::CreateDirectory($tp)
        $layout=Initialize-TpmOwnedLayout -Layout (Get-TpmOwnedLayout -TeknoParrotRoot $tp)
        foreach($path in @($program,$tp,$layout.Root,$layout.Backups,$layout.Reports)){
            if(-not ([IO.Path]::GetFullPath($path).StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) -or -not (Test-TpmNoReparsePath $path)){throw 'Fixture containment failed.'}
        }
        $overrides=Join-Path $program 'TeknoParrot-Manager.overrides.json'
        [IO.File]::WriteAllText($overrides,'{"onlySync":["OWNER_CUSTOM_SENTINEL"],"noSync":[],"subFolderMap":{"ProbeGame":"ProbeFolder"},"datFile":""}',(New-Object Text.UTF8Encoding($false)))
        if($WithLog){[IO.File]::WriteAllText((Join-Path $program 'TeknoParrot-Manager.log'),'fixture migration log',(New-Object Text.UTF8Encoding($false)))}
        [pscustomobject]@{Root=$root;Program=$program;Layout=$layout;Overrides=$overrides;Sha256=(Get-FileHash -LiteralPath $overrides).Hash}
    }
    function Read-ActualStartupOverridesFixture {
        param([Parameter(Mandatory)]$Fixture)
        $fixtureScriptRoot=$Fixture.Program
        $statements=@($script:MigrationAst.EndBlock.Statements)
        $start=-1;$end=-1
        for($i=0;$i -lt $statements.Count;$i++){
            if($statements[$i] -is [Management.Automation.Language.AssignmentStatementAst] -and $statements[$i].Left.Extent.Text -ceq '$overridesPath'){$start=$i;break}
        }
        for($i=$start;$i -lt $statements.Count;$i++){
            if($statements[$i] -is [Management.Automation.Language.IfStatementAst] -and $statements[$i].Extent.Text.StartsWith('if (Test-Path -LiteralPath $overridesPath)')){$end=$i;break}
        }
        if($start -lt 0 -or $end -lt $start){throw 'Startup fragment not found.'}
        $snippet=(($statements[$start..$end]|ForEach-Object {$_.Extent.Text}) -join "`n").Replace('$PSScriptRoot','$fixtureScriptRoot')
        if($snippet -match 'Start-Process|Invoke-WebRequest|Invoke-RestMethod|Remove-Item|Move-Item|Copy-Item'){throw 'Unexpected operation in startup fragment.'}
        . ([scriptblock]::Create($snippet))
        return [pscustomobject]@{OnlySync=@($onlySyncList);SubFolderMap=$subFolderMap;Path=$overridesPath}
    }
    function Get-ActualConsumerDefaultFixture {
        param([Parameter(Mandatory)][string]$Name,[Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)]$Layout)
        $fixtureScriptRoot=$Root
        if($Name -in @('PostgresBackups','PostgresRecoveryBackups')){
            $priorLayout=Get-Variable -Name TpmOwnedLayout -Scope Script -ErrorAction SilentlyContinue
            try {
                $script:TpmOwnedLayout=$Layout
                $rootFunction=$script:MigrationAst.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-TpmOwnedBackupsRoot'},$true)
                if(-not $rootFunction){throw 'Owned backup root helper was not found.'}
                . ([scriptblock]::Create($rootFunction.Extent.Text.Replace('$PSScriptRoot','$fixtureScriptRoot')))
                if($Name -eq 'PostgresBackups'){
                    return (Join-Path (Get-TpmOwnedBackupsRoot -BackupName 'PostgresBackups') 'PostgresBackups')
                }
                $recoveryFunction=$script:MigrationAst.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-PostgresRecoveryBackupRoot'},$true)
                if(-not $recoveryFunction){throw 'PostgreSQL recovery backup root helper was not found.'}
                . ([scriptblock]::Create($recoveryFunction.Extent.Text.Replace('$PSScriptRoot','$fixtureScriptRoot')))
                return (Get-PostgresRecoveryBackupRoot)
            } finally {
                if($priorLayout){Set-Variable -Name TpmOwnedLayout -Value $priorLayout.Value -Scope Script}
                else {Remove-Variable -Name TpmOwnedLayout -Scope Script -ErrorAction SilentlyContinue}
            }
        }
        if($Name -eq 'BepInExCache'){
            $assignment=@($script:MigrationAst.FindAll({param($node)$node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -ceq '$bepInExCacheDir'},$true))
            if($assignment.Count -ne 1){throw 'Actual BepInEx cache assignment was not unique.'}
            . ([scriptblock]::Create($assignment[0].Extent.Text.Replace('$PSScriptRoot','$fixtureScriptRoot')))
            return $bepInExCacheDir
        }
        throw 'Unrecognized active consumer fixture.'
    }
}

Describe 'Owner 34 active overrides survive owned-state migration' {
    It 'keeps custom filters and folder overrides available to actual startup after accepted migration' {
        $f=New-OverridesMigrationFixture -WithLog
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout -Unattended
        $migration.Outcome | Should -BeExactly 'SUCCEEDED'
        $migration.Backup.Verified | Should -BeTrue
        $loaded=Read-ActualStartupOverridesFixture -Fixture $f
        $loaded.OnlySync | Should -Contain 'OWNER_CUSTOM_SENTINEL'
        $loaded.SubFolderMap['ProbeGame'] | Should -BeExactly 'ProbeFolder'
        (Get-FileHash -LiteralPath $f.Overrides).Hash | Should -BeExactly $f.Sha256
        Test-Path -LiteralPath (Join-Path $f.Layout.Reports 'TeknoParrot-Manager.overrides.json') | Should -BeFalse
        [IO.File]::ReadAllText((Join-Path $f.Layout.Logs 'TeknoParrot-Manager.log')) | Should -BeExactly 'fixture migration log'
    }

    It 'treats an overrides-only legacy folder as no migration work and preserves its bytes' {
        $f=New-OverridesMigrationFixture
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout -Unattended
        $migration.Outcome | Should -BeExactly 'NO_OP'
        $migration.ReasonCode | Should -BeExactly 'NO_LEGACY_STATE'
        (Get-FileHash -LiteralPath $f.Overrides).Hash | Should -BeExactly $f.Sha256
        @($migration.Mutation.ChangedItems).Count | Should -Be 0
    }

    It 'preserves active overrides and all other source state when migration is declined' {
        $f=New-OverridesMigrationFixture -WithLog
        # A log alone is migrated silently (no question); a legacy controls file is real work that needs the user's consent.
        [IO.File]::WriteAllText((Join-Path $f.Program 'TeknoParrot-Manager-controls.txt'),'legacy controls',(New-Object Text.UTF8Encoding($false)))
        Mock Read-TpmYesNo {'N'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $migration.Outcome | Should -BeExactly 'NO_OP'
        $migration.ReasonCode | Should -BeExactly 'DECLINED'
        (Get-FileHash -LiteralPath $f.Overrides).Hash | Should -BeExactly $f.Sha256
        Test-Path -LiteralPath (Join-Path $f.Program 'TeknoParrot-Manager.log') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $f.Program 'TeknoParrot-Manager-controls.txt') | Should -BeTrue
    }

    It 'preserves active overrides when another managed destination is occupied' {
        $f=New-OverridesMigrationFixture -WithLog
        # The log is not the occupied item: a script-folder log whose managed log already exists is merged at startup instead.
        New-Item -ItemType Directory -Path (Join-Path $f.Program 'ReShadePresets'),(Join-Path $f.Layout.Assets 'ReShadePresets') -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $f.Program 'ReShadePresets\a.ini'),'legacy controls',(New-Object Text.UTF8Encoding($false)))
        [IO.File]::WriteAllText((Join-Path $f.Layout.Assets 'ReShadePresets\a.ini'),'occupied destination',(New-Object Text.UTF8Encoding($false)))
        Mock Read-TpmYesNo {'Y'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $migration.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
        $migration.ReasonCode | Should -BeExactly 'DESTINATION_OCCUPIED'
        (Get-FileHash -LiteralPath $f.Overrides).Hash | Should -BeExactly $f.Sha256
        [IO.File]::ReadAllText((Join-Path $f.Layout.Assets 'ReShadePresets\a.ini')) | Should -BeExactly 'occupied destination'
        [IO.File]::ReadAllText((Join-Path $f.Program 'ReShadePresets\a.ini')) | Should -BeExactly 'legacy controls'
        [IO.File]::ReadAllText((Join-Path $f.Program 'TeknoParrot-Manager.log')) | Should -BeExactly 'fixture migration log'
        Test-Path -LiteralPath (Join-Path $f.Layout.Logs 'TeknoParrot-Manager.log') | Should -BeFalse
    }

    It 'an unattended run does not move the user folders and does not ask' {
        $f=New-OverridesMigrationFixture -WithLog
        [IO.File]::WriteAllText((Join-Path $f.Program 'TeknoParrot-Manager-controls.txt'),'legacy controls',(New-Object Text.UTF8Encoding($false)))
        Mock Read-TpmYesNo {'Y'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout -Unattended
        $migration.Outcome | Should -BeExactly 'NO_OP'
        Should -Invoke Read-TpmYesNo -Times 0 -Exactly
        [IO.File]::ReadAllText((Join-Path $f.Program 'TeknoParrot-Manager-controls.txt')) | Should -BeExactly 'legacy controls'
        Test-Path -LiteralPath (Join-Path $f.Program 'TeknoParrot-Manager.log') | Should -BeTrue
    }

    It 'keeps settings in the script folder after a declined tidy-up so the next start still runs' {
        $f=New-OverridesMigrationFixture
        $legacyConfig=Join-Path $f.Program 'TeknoParrot-Manager.config.json'
        [IO.File]::WriteAllText($legacyConfig,'{"TeknoParrotRoot":"x"}',(New-Object Text.UTF8Encoding($false)))
        Mock Read-TpmYesNo {'N'}
        $first=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $first.ReasonCode | Should -BeExactly 'DECLINED'
        $path=Get-TpmConfigPathAfterMigration -CurrentPath $legacyConfig -ScriptRoot $f.Program -Layout $f.Layout
        $path | Should -BeExactly $legacyConfig
        [IO.File]::WriteAllText($path,'{"TeknoParrotRoot":"y"}',(New-Object Text.UTF8Encoding($false)))
        Test-Path -LiteralPath $f.Layout.ConfigPath | Should -BeFalse
        $second=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $second.ReasonCode | Should -BeExactly 'DECLINED'
        Test-TpmOwnedMigrationStartupAllowed -MigrationResult $second | Should -BeTrue
    }

    It 'uses the managed settings file once the settings were moved' {
        $f=New-OverridesMigrationFixture
        $legacyConfig=Join-Path $f.Program 'TeknoParrot-Manager.config.json'
        [IO.File]::WriteAllText($legacyConfig,'{"TeknoParrotRoot":"x"}',(New-Object Text.UTF8Encoding($false)))
        Mock Read-TpmYesNo {'Y'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $migration.Outcome | Should -BeExactly 'SUCCEEDED'
        Get-TpmConfigPathAfterMigration -CurrentPath $legacyConfig -ScriptRoot $f.Program -Layout $f.Layout | Should -BeExactly $f.Layout.ConfigPath
    }

    It 'aborts before any move when a managed-state safety backup fails, preserves overrides, and does not stop the next start' {
        $f=New-OverridesMigrationFixture -WithLog
        Mock Copy-Item {throw 'controlled fixture backup failure'}
        Mock Read-TpmYesNo {'Y'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $migration.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
        $migration.ReasonCode | Should -BeExactly 'BACKUP_FAILED'
        $migration.Cleanup.ResiduePresent | Should -BeTrue
        $migration.Backup.Verified | Should -BeFalse
        Test-TpmOwnedMigrationStartupAllowed -MigrationResult $migration | Should -BeTrue
        (Get-FileHash -LiteralPath $f.Overrides).Hash | Should -BeExactly $f.Sha256
        Test-Path -LiteralPath (Join-Path $f.Program 'TeknoParrot-Manager.log') | Should -BeTrue
    }

    It 'moves a program-folder dgVoodoo2Presets folder to the managed Assets folder where dgVoodoo2 setup reads it' {
        $f=New-OverridesMigrationFixture
        $presets=Join-Path $f.Program 'dgVoodoo2Presets'
        [void][IO.Directory]::CreateDirectory($presets)
        [IO.File]::WriteAllText((Join-Path $presets 'VF5.conf'),'per-game conf',(New-Object Text.UTF8Encoding($false)))
        Mock Read-TpmYesNo {'Y'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $migration.Outcome | Should -BeExactly 'SUCCEEDED'
        [IO.File]::ReadAllText((Join-Path $f.Layout.Assets 'dgVoodoo2Presets\VF5.conf')) | Should -BeExactly 'per-game conf'
        Test-Path -LiteralPath $presets | Should -BeFalse
    }

    It 'keeps <Name> bytes discoverable at the current consumer default after migration' -ForEach @(
        @{Name='PostgresBackups'},@{Name='BepInExCache'}
    ) {
        $f=New-OverridesMigrationFixture -WithLog
        $legacy=Join-Path $f.Program $Name
        [void][IO.Directory]::CreateDirectory($legacy)
        $file=Join-Path $legacy 'owner-sentinel.bin'
        [IO.File]::WriteAllBytes($file,[byte[]](0,1,127,128,254,255))
        $before=(Get-FileHash -LiteralPath $file).Hash
        $consumer=Get-ActualConsumerDefaultFixture -Name $Name -Root $f.Program -Layout $f.Layout
        $consumer | Should -BeExactly $legacy
        Test-Path -LiteralPath (Join-Path $consumer 'owner-sentinel.bin') | Should -BeTrue
        Mock Read-TpmYesNo {'Y'}
        $migration=Invoke-TpmOwnedMigration -ScriptRoot $f.Program -Layout $f.Layout
        $migration.Outcome | Should -BeExactly 'SUCCEEDED'
        $migration.Backup.Verified | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $consumer 'owner-sentinel.bin') | Should -BeTrue
        (Get-FileHash -LiteralPath (Join-Path $consumer 'owner-sentinel.bin')).Hash | Should -BeExactly $before
        $bucket=if($Name -eq 'BepInExCache'){'Cache'}else{'Backups'}
        Test-Path -LiteralPath (Join-Path $f.Layout.$bucket $Name) | Should -BeFalse
    }
    It 'keeps LaunchBox backup history outside the owned-state migration inventory' {
        $f=New-OverridesMigrationFixture
        $legacy=Join-Path $f.Program 'LaunchBoxBackups'
        [void][IO.Directory]::CreateDirectory($legacy)
        [IO.File]::WriteAllBytes((Join-Path $legacy 'owner-sentinel.bin'),[byte[]](0,1,127,128,254,255))
        $items=@(Get-TpmLegacyOwnedItems -ScriptRoot $f.Program)
        $items.Name | Should -Not -Contain 'LaunchBoxBackups'
        [IO.File]::ReadAllBytes((Join-Path $legacy 'owner-sentinel.bin')) | Should -Be ([byte[]](0,1,127,128,254,255))
    }

    # The drive check is the whole decision between a plain move and copy-check-remove. Real paths on two roots, no files touched.
    It 'tells a different drive root from the same drive, ignoring case' {
        Test-TpmOwnedMigrationSameDrive -Source 'C:\Tools\TeknoParrot Manager\FFBPlugin' -Destination 'c:\Games\TeknoParrot\Cache\FFBPlugin' | Should -BeTrue
        Test-TpmOwnedMigrationSameDrive -Source 'C:\Tools\TeknoParrot Manager\FFBPlugin' -Destination 'D:\Games\TeknoParrot\Cache\FFBPlugin' | Should -BeFalse
        Test-TpmOwnedMigrationSameDrive -Source 'C:\Tools\FFBPlugin' -Destination '\\server\share\TeknoParrot\Cache\FFBPlugin' | Should -BeFalse
    }

    # Windows PowerShell 5.1 cannot move a folder to another drive (issue #543). Different drives are simulated: the drive check says
    # "different" and Move-Item refuses a folder. The copy itself is a real copy on the same drive (no second volume was used).
    Context 'a folder that has to go to another drive' {
        BeforeEach {
            $script:xf=New-OverridesMigrationFixture
            $script:xFolder=Join-Path $script:xf.Program 'CustomThumbnails'
            [void][IO.Directory]::CreateDirectory((Join-Path $script:xFolder 'sub'))
            [void][IO.Directory]::CreateDirectory((Join-Path $script:xFolder 'empty'))
            [IO.File]::WriteAllBytes((Join-Path $script:xFolder 'a.png'),[byte[]](0,1,127,128,254,255))
            [IO.File]::WriteAllBytes((Join-Path $script:xFolder 'sub\b.png'),[byte[]](9,8,7))
            $script:xHash=(Get-FileHash -LiteralPath (Join-Path $script:xFolder 'a.png')).Hash
            $script:xDestination=Join-Path $script:xf.Layout.Assets 'CustomThumbnails'
            Mock Test-TpmOwnedMigrationSameDrive {$false}
            Mock Move-Item {throw 'Move will not work across volumes.'} -ParameterFilter {Test-Path -LiteralPath $LiteralPath -PathType Container}
            Mock Read-TpmYesNo {'Y'}
        }

        It 'copies it, checks the copy, and only then removes the old folder' {
            # Mutation: let the folder move use Move-Item only -> the move is refused and the old folder is left (or startup stops).
            $migration=Invoke-TpmOwnedMigration -ScriptRoot $script:xf.Program -Layout $script:xf.Layout
            $migration.Outcome | Should -BeExactly 'SUCCEEDED'
            Test-TpmOwnedMigrationStartupAllowed -MigrationResult $migration | Should -BeTrue
            (Get-FileHash -LiteralPath (Join-Path $script:xDestination 'a.png')).Hash | Should -BeExactly $script:xHash
            [IO.File]::ReadAllBytes((Join-Path $script:xDestination 'sub\b.png')) | Should -Be ([byte[]](9,8,7))
            Test-Path -LiteralPath (Join-Path $script:xDestination 'empty') -PathType Container | Should -BeTrue
            Test-Path -LiteralPath $script:xFolder | Should -BeFalse
        }

        It 'keeps the old folder untouched and starts normally when the copy does not match' {
            # Mutation: remove the old folder without checking the copy -> the player's folder is deleted after a bad copy.
            Mock Get-TpmDirectoryManifest { [pscustomobject]@{Readable=$true;Exists=$true;ManifestHash='bad'} } -ParameterFilter {$ProgressLabel -eq 'Owned-state copy check'}
            $migration=Invoke-TpmOwnedMigration -ScriptRoot $script:xf.Program -Layout $script:xf.Layout
            $migration.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
            Test-TpmOwnedMigrationStartupAllowed -MigrationResult $migration | Should -BeTrue
            (Get-FileHash -LiteralPath (Join-Path $script:xFolder 'a.png')).Hash | Should -BeExactly $script:xHash
            [IO.File]::ReadAllBytes((Join-Path $script:xFolder 'sub\b.png')) | Should -Be ([byte[]](9,8,7))
            Test-Path -LiteralPath $script:xDestination | Should -BeFalse
        }

        It 'keeps the old folder untouched when it changed while it was copied' {
            # Mutation: skip the second look at the old folder -> a file added during the copy is deleted with the old folder.
            Mock Get-TpmDirectoryManifest { [pscustomobject]@{Readable=$true;Exists=$true;ManifestHash='changed'} } -ParameterFilter {$ProgressLabel -eq 'Owned-state source re-check'}
            $migration=Invoke-TpmOwnedMigration -ScriptRoot $script:xf.Program -Layout $script:xf.Layout
            $migration.Outcome | Should -BeExactly 'FAILED_BEFORE_MUTATION'
            Test-TpmOwnedMigrationStartupAllowed -MigrationResult $migration | Should -BeTrue
            (Get-FileHash -LiteralPath (Join-Path $script:xFolder 'a.png')).Hash | Should -BeExactly $script:xHash
            Test-Path -LiteralPath $script:xDestination | Should -BeFalse
        }

        It 'stops startup and keeps both the checked copy and the old files when the old folder cannot be removed' {
            # Mutation: treat a failed removal as a clean failure and delete the copy -> the player may lose the only complete set.
            Mock Remove-Item {throw 'A file in the old folder is locked.'} -ParameterFilter {[string]$LiteralPath -ieq $script:xFolder}
            $migration=Invoke-TpmOwnedMigration -ScriptRoot $script:xf.Program -Layout $script:xf.Layout
            $migration.Outcome | Should -BeExactly 'ACTION_REQUIRED'
            Test-TpmOwnedMigrationStartupAllowed -MigrationResult $migration | Should -BeFalse
            (Get-FileHash -LiteralPath (Join-Path $script:xDestination 'a.png')).Hash | Should -BeExactly $script:xHash
            (Get-FileHash -LiteralPath (Join-Path $script:xFolder 'a.png')).Hash | Should -BeExactly $script:xHash
        }
    }
}
