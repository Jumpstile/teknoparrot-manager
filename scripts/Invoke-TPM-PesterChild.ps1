param(
    [Parameter(Mandatory=$true)][string]$RepositoryPath,
    [Parameter(Mandatory=$true)][string]$ResultPath,
    [Parameter(Mandatory=$true)][string]$NUnitPath,
    [ValidateSet('Summary','Detailed','Diagnostic')][string]$VerbosityLevel='Summary'
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$privateTemp=$null
try{
    # A report file that is already there is refused before the suite runs, not after a run of tens of minutes.
    if(Test-Path -LiteralPath $ResultPath){throw "The Pester result file already exists: $ResultPath. Nothing was run. Use a new report folder."}
    # Tests that stage files under TEMP must not leave them in the real %TEMP%. TEMP and TMP point at a private folder next to the redirected LOCALAPPDATA and the folder is removed when this child ends.
    $localAppData=[Environment]::GetEnvironmentVariable('LOCALAPPDATA','Process')
    if(-not[string]::IsNullOrWhiteSpace($localAppData)){
        $privateTemp=Join-Path (Split-Path -Parent ($localAppData.TrimEnd('\','/'))) ('tpt'+[guid]::NewGuid().ToString('N').Substring(0,8))
        [void][IO.Directory]::CreateDirectory($privateTemp)
        [Environment]::SetEnvironmentVariable('TEMP',$privateTemp,'Process')
        [Environment]::SetEnvironmentVariable('TMP',$privateTemp,'Process')
    }
    # Issue #154 real-hardware certification finding: an open-ended
    # -MinimumVersion 5.0 let this harness silently pick up whatever the
    # newest installed Pester happened to be. A real certification run
    # picked up Pester 5.8.0 (auto-installed after 5.7.1 was validated) and
    # produced 225 failures across many unrelated test files -- confirmed by
    # direct reproduction (identical 1010 passed/225 failed/1235 total) in
    # an isolated checkout, and confirmed the SAME full suite passes
    # 1234/1235 (the one remaining failure a pre-existing, unrelated,
    # already-documented nondeterministic screenshot test) under Pester
    # 5.7.1 with nothing else changed. This is a real Pester 5.8.0
    # regression in cross-file script-scope variable handling during a
    # full multi-file run (it does not reproduce running any single file in
    # isolation), not a pre-existing test-ordering bug independent of
    # Pester version. Pinned to the exact version this suite is proven
    # against -- this is deliberately a HARD pin (RequiredVersion), not a
    # floor, so a future Pester release can never again silently change
    # certification behavior without a human deciding to re-validate and
    # bump this pin.
    Import-Module Pester -RequiredVersion 5.7.1 -ErrorAction Stop
    $configuration=New-PesterConfiguration
    $configuration.Run.Path=Join-Path $RepositoryPath 'Tests'
    $configuration.Run.PassThru=$true
    # Diagnostic shows Pester's full trace (to find a stuck test); Summary and Detailed keep the per-test lines.
    $configuration.Output.Verbosity=if($VerbosityLevel-ceq'Diagnostic'){'Diagnostic'}else{'Detailed'}
    $configuration.Output.CIFormat='None'
    $configuration.Output.RenderMode='Plaintext'
    $configuration.Output.StackTraceVerbosity='Filtered'
    $configuration.TestResult.Enabled=$true
    $configuration.TestResult.OutputPath=$NUnitPath
    $configuration.TestResult.OutputFormat='NUnitXml'
    # Tests only. Keeps a test run away from the real per-user settings locator: Get-TpmConfigLocatorPath in TeknoParrot-Manager.ps1 returns this path instead.
    # TeknoParrot-Manager.Tests.ps1 sets its own path for its run and puts this one back afterwards.
    [System.Environment]::SetEnvironmentVariable('TPM_TEST_CONFIG_LOCATOR_PATH',(Join-Path ([System.IO.Path]::GetTempPath()) ('tpm-pester-locator-'+[guid]::NewGuid().ToString('N')+'\ConfigLocator.json')),'Process')
    $started=[DateTime]::UtcNow
    # The tests run in this scope, so strict mode here made them stricter than a plain Invoke-Pester (one file per process): a test that reads a variable or property it never set passes there and failed here.
    # It is off only while the tests run; the result code below stays strict.
    Set-StrictMode -Off
    $result=Invoke-Pester -Configuration $configuration
    Set-StrictMode -Version Latest
    $ended=[DateTime]::UtcNow
    $tests=@($result.Tests)
    $vbt=@($tests|Where-Object{$_.ScriptBlock-and$_.ScriptBlock.File-and[IO.Path]::GetFileName($_.ScriptBlock.File)-like'VirtualBetaTester.*.Tests.ps1'})
    function Get-CategoryCount([object[]]$Items,[string[]]$Keywords){
        return @($Items|Where-Object{
            $name=[string]$_.Block.Name
            $matched=$false
            foreach($keyword in $Keywords){if($name-like("*"+$keyword+"*")){$matched=$true;break}}
            $matched
        }).Count
    }
    $failures=@($result.Failed|ForEach-Object{
        $name=if($_.PSObject.Properties.Name-contains'ExpandedPath'){[string]$_.ExpandedPath}else{[string]$_.Name}
        $message=''
        if($_.PSObject.Properties.Name-contains'ErrorRecord'-and$_.ErrorRecord){$message=[string](@($_.ErrorRecord)[0].Exception.Message)}
        if([string]::IsNullOrWhiteSpace($name)){$name='Unnamed Pester failure'}
        if([string]::IsNullOrWhiteSpace($message)){$message='Pester reported failure without an exception message'}
        [ordered]@{Name=$name;Message=$message}
    })
    $contract=[ordered]@{
        SchemaVersion=1
        Discovered=[long]$result.TotalCount
        Passed=[long]$result.PassedCount
        Failed=[long]$result.FailedCount
        Skipped=[long]$result.SkippedCount
        NotRun=[long]$result.NotRunCount
        Containers=[long]@($result.Containers).Count
        FailedContainers=[long]@($result.Containers|Where-Object Result -eq Failed).Count
        DurationMilliseconds=[long]($ended-$started).TotalMilliseconds
        Failures=$failures
        Categories=[ordered]@{
            VirtualBetaTesterTotal=[long]$vbt.Count
            VirtualBetaTesterPassed=[long]@($vbt|Where-Object Result -eq Passed).Count
            VirtualBetaTesterFailed=[long]@($vbt|Where-Object Result -eq Failed).Count
            HumanBehaviors=[long](Get-CategoryCount $vbt @('human workflow','main menu','decision paths'))
            IdempotencyChecks=[long](Get-CategoryCount $vbt @('idempotency','repeat-run','AutoSync repeat-run','preview'))
            RecoveryBehaviors=[long](Get-CategoryCount $vbt @('backup safety','read-only','recovery'))
            EnvironmentVariations=[long](Get-CategoryCount $vbt @('messy environment'))
            HighTvdBehaviors=[long]@($vbt|Where-Object{$_.Block-and$_.Block.Tag-and$_.Block.Tag-contains'TVD-High'}).Count
        }
        Engine=("Pester {0} / pwsh {1}"-f(Get-Module Pester).Version,$PSVersionTable.PSVersion)
    }
    $temp=$ResultPath+'.'+[guid]::NewGuid().ToString('N')+'.partial'
    $stream=New-Object IO.FileStream($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try{$bytes=(New-Object Text.UTF8Encoding $false).GetBytes(($contract|ConvertTo-Json -Depth 8));$stream.Write($bytes,0,$bytes.Length)}finally{$stream.Dispose()}
    Move-Item -LiteralPath $temp -Destination $ResultPath
    if($result.FailedCount-gt0-or@($result.Containers|Where-Object Result -eq Failed).Count-gt0){exit 1}
    exit 0
}catch{
    [Console]::Error.WriteLine(($_|Out-String))
    exit 70
}finally{
    if($privateTemp){Remove-Item -LiteralPath $privateTemp -Recurse -Force -ErrorAction SilentlyContinue}
}
