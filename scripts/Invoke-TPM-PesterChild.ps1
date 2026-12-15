[CmdletBinding(DefaultParameterSetName='Suite')]
param(
    # Suite mode (what certification calls): runs every Tests\*.Tests.ps1 in its own process, a few at a time, and builds one result contract and one NUnit report.
    [Parameter(Mandatory=$true,ParameterSetName='Suite')][string]$RepositoryPath,
    # File mode (started by suite mode, one process per test file): runs one test file and writes the same result contract for that file alone.
    [Parameter(Mandatory=$true,ParameterSetName='File')][string]$TestFile,
    [Parameter(Mandatory=$true,ParameterSetName='File')][string]$WorkRoot,
    [Parameter(Mandatory=$true)][string]$ResultPath,
    [Parameter(Mandatory=$true)][string]$NUnitPath,
    [ValidateSet('Summary','Detailed','Diagnostic')][string]$VerbosityLevel='Summary',
    [Parameter(ParameterSetName='Suite')][string]$TestsPath,
    [Parameter(ParameterSetName='Suite')][string]$OperatorStatusPath,
    [Parameter(ParameterSetName='Suite')][ValidateRange(1,64)][int]$MaxParallel=4,
    [Parameter(ParameterSetName='Suite')][ValidateRange(0,1048576)][int]$MinFreeMemoryMB=1500,
    [Parameter(ParameterSetName='Suite')][ValidateRange(1,86400)][int]$FileTimeoutSeconds=2400,
    [Parameter(ParameterSetName='Suite')][ValidateRange(1,86400)][int]$ManagerFileTimeoutSeconds=10800
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'

function Write-TPMNewFileUtf8([string]$Path,[string]$Text){
    # The report file appears only when it is complete: written next to it, then moved into place.
    $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.partial'
    $stream=New-Object IO.FileStream($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try{$bytes=(New-Object Text.UTF8Encoding $false).GetBytes($Text);$stream.Write($bytes,0,$bytes.Length)}finally{$stream.Dispose()}
    Move-Item -LiteralPath $temp -Destination $Path
}

function New-TPMPrivateWorkFolder{
    # TEMP and TMP point at a private folder next to the redirected LOCALAPPDATA (or in the real temp folder when LOCALAPPDATA is not set).
    $localAppData=[Environment]::GetEnvironmentVariable('LOCALAPPDATA','Process')
    $parent=if(-not[string]::IsNullOrWhiteSpace($localAppData)){Split-Path -Parent ($localAppData.TrimEnd('\','/'))}else{[IO.Path]::GetTempPath()}
    $folder=Join-Path $parent ('tpt'+[guid]::NewGuid().ToString('N').Substring(0,8))
    [void][IO.Directory]::CreateDirectory($folder)
    return $folder
}

if($PSCmdlet.ParameterSetName-ceq'File'){
    $privateFolder=$null
    # The exit code is set here and used after the cleanup: an exit inside the try block does not run the finally block.
    $fileExit=70
    try{
        # A report file that is already there is refused before the tests run, not after a run of tens of minutes.
        if(Test-Path -LiteralPath $ResultPath){throw "The Pester result file already exists: $ResultPath. Nothing was run. Use a new report folder."}
        # Tests that stage files under TEMP, LOCALAPPDATA or APPDATA must not touch the real ones, and test files running side by side must not meet in one folder.
        # Each test file gets its own private folder under the suite's work folder; the suite removes the work folder, and this child removes its own when it ends.
        $privateFolder=Join-Path $WorkRoot ([guid]::NewGuid().ToString('N').Substring(0,8))
        foreach($leaf in 'Local','Roaming','Temp'){[void][IO.Directory]::CreateDirectory((Join-Path $privateFolder $leaf))}
        [Environment]::SetEnvironmentVariable('LOCALAPPDATA',(Join-Path $privateFolder 'Local'),'Process')
        [Environment]::SetEnvironmentVariable('APPDATA',(Join-Path $privateFolder 'Roaming'),'Process')
        [Environment]::SetEnvironmentVariable('TEMP',(Join-Path $privateFolder 'Temp'),'Process')
        [Environment]::SetEnvironmentVariable('TMP',(Join-Path $privateFolder 'Temp'),'Process')
        # Fixture-only: nothing inherited can switch on a test that reads data the tester owns.
        foreach($name in 'TPM_REAL_DATA_TESTS','TPM_REAL_SOURCE_TESTS','TPM_CPS3_REAL_SOURCE'){[Environment]::SetEnvironmentVariable($name,$null,'Process')}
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
        $configuration.Run.Path=$TestFile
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
        Write-TPMNewFileUtf8 $ResultPath ($contract|ConvertTo-Json -Depth 8)
        $fileExit=$(if($result.FailedCount-gt0-or@($result.Containers|Where-Object Result -eq Failed).Count-gt0){1}else{0})
    }catch{
        [Console]::Error.WriteLine(($_|Out-String))
        $fileExit=70
    }finally{
        if($privateFolder){Remove-Item -LiteralPath $privateFolder -Recurse -Force -ErrorAction SilentlyContinue}
    }
    exit $fileExit
}

# ---- Suite mode ----
# One test file per process, N at a time, largest files first. A single process over every test file grew past the memory of the PC, showed nothing while it ran and lost everything when stopped.
# Every finished file leaves its own small result file in Pester-files next to ResultPath, and Pester-progress.txt (one line, rewritten) shows how far the run is.
$workRoot=$null
$suiteExit=70
try{
    if(Test-Path -LiteralPath $ResultPath){throw "The Pester result file already exists: $ResultPath. Nothing was run. Use a new report folder."}
    $executionModule=Join-Path $PSScriptRoot 'TPMCertification.Execution.psm1'
    Import-Module $executionModule -Force -ErrorAction Stop
    if([string]::IsNullOrWhiteSpace($TestsPath)){$TestsPath=Join-Path $RepositoryPath 'Tests'}
    $ResultPath=[IO.Path]::GetFullPath($ResultPath)
    $NUnitPath=[IO.Path]::GetFullPath($NUnitPath)
    $reportFolder=Split-Path -Parent $ResultPath
    $filesFolder=Join-Path $reportFolder 'Pester-files'
    $progressPath=Join-Path $reportFolder 'Pester-progress.txt'
    if(Test-Path -LiteralPath $filesFolder){throw "The per-file Pester folder already exists: $filesFolder. Nothing was run. Use a new report folder."}
    [void][IO.Directory]::CreateDirectory($filesFolder)
    $stdinPath=Join-Path $filesFolder 'stdin.empty'
    [IO.File]::WriteAllBytes($stdinPath,[byte[]]@())
    $workRoot=New-TPMPrivateWorkFolder
    $files=@(Get-ChildItem -LiteralPath $TestsPath -Filter '*.Tests.ps1' -File -Recurse|Sort-Object @{Expression='Length';Descending=$true},@{Expression='FullName';Descending=$false})
    if($files.Count-eq0){throw "No *.Tests.ps1 files were found under $TestsPath. Nothing was run."}
    # Never more than half of the logical processors, and never fewer than one.
    $workers=[Math]::Min($MaxParallel,[Math]::Max(1,[int][Math]::Floor([Environment]::ProcessorCount/2)))
    $engine=(Get-Process -Id $PID).Path
    $total=$files.Count
    $queue=New-Object Collections.Generic.Queue[object]
    $index=0
    foreach($file in $files){$index++;$queue.Enqueue([pscustomobject]@{Index=$index;File=$file})}
    $running=New-Object Collections.Generic.List[object]
    $outcomes=New-Object Collections.Generic.List[object]
    $zeroCategories=[ordered]@{VirtualBetaTesterTotal=0;VirtualBetaTesterPassed=0;VirtualBetaTesterFailed=0;HumanBehaviors=0;IdempotencyChecks=0;RecoveryBehaviors=0;EnvironmentVariations=0;HighTvdBehaviors=0}
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $lastStatusUtc=[DateTime]::MinValue
    $lastStatusDone=-1

    function Get-FreeMemoryMB{return [int]((Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).FreePhysicalMemory/1024)}
    function Get-FirstLine([string]$Path){
        # First line of a child's error log, limited in length, for the reason of a crashed file.
        if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){return ''}
        $text=[IO.File]::ReadAllText($Path)
        foreach($line in ($text-split"`r?`n")){if(-not[string]::IsNullOrWhiteSpace($line)){$line=ConvertTo-TPMSafeTechnicalTextV1 -Text $line.Trim();return $line.Substring(0,[Math]::Min(300,$line.Length))}}
        return ''
    }
    function New-ProblemContract([string]$Name,[string]$Reason,[long]$Milliseconds){
        # A file that crashed, timed out or left no usable result counts as one failed test in one failed container, so it can never be dropped from the totals.
        return [pscustomobject]@{
            SchemaVersion=1;Discovered=[long]1;Passed=[long]0;Failed=[long]1;Skipped=[long]0;NotRun=[long]0;Containers=[long]1;FailedContainers=[long]1
            DurationMilliseconds=$Milliseconds;Failures=@([pscustomobject]@{Name=$Name;Message=$Reason});Categories=[pscustomobject]$zeroCategories;Engine=$null
        }
    }
    function Test-HasProblem($Contract){return ($Contract.Failed-gt0-or$Contract.FailedContainers-gt0)}
    function Write-ProgressLine([int]$FreeMb,[bool]$MemoryWait,[bool]$Finished){
        $problems=@($outcomes|Where-Object{Test-HasProblem $_.Contract}).Count
        $names=@($running|ForEach-Object{$_.File.Name})-join', '
        $note=if($Finished){'; finished'}elseif($MemoryWait){'; waiting for free memory'}else{''}
        $line=('Pester test files: {0} of {1} done; with problems {2}; running {3} ({4}); free memory {5} MB; elapsed {6:hh\:mm\:ss}{7}'-f$outcomes.Count,$total,$problems,$running.Count,$names,$FreeMb,$clock.Elapsed,$note)
        # A progress line that cannot be written (a reader has the file open) is skipped; the next one replaces it.
        try{
            $temp=$progressPath+'.tmp'
            [IO.File]::WriteAllText($temp,$line+"`r`n",(New-Object Text.UTF8Encoding $false))
            Move-Item -LiteralPath $temp -Destination $progressPath -Force
        }catch{[Diagnostics.Debug]::WriteLine($_.Exception.Message)}
        # The operator status text gets "N of M test files done" at most every 30 seconds, and once at the end.
        if(-not[string]::IsNullOrWhiteSpace($OperatorStatusPath)-and$outcomes.Count-ne$lastStatusDone-and($Finished-or([DateTime]::UtcNow-$script:lastStatusUtc).TotalSeconds-ge30)){
            try{Add-Content -LiteralPath $OperatorStatusPath -Value ('Pester progress: {0} of {1} test files done, {2} with problems'-f$outcomes.Count,$total,$problems) -Encoding utf8}catch{[Diagnostics.Debug]::WriteLine($_.Exception.Message)}
            $script:lastStatusUtc=[DateTime]::UtcNow
            $script:lastStatusDone=$outcomes.Count
        }
    }
    function Complete-File($Entry,[bool]$TimedOut,[bool]$TreeStopped){
        $name=$Entry.File.Name
        $milliseconds=[long]([DateTime]::UtcNow-$Entry.StartedUtc).TotalMilliseconds
        $exitCode=$null
        $contract=$null
        $reason=$null
        if($TimedOut){
            $limitText=$Entry.LimitSeconds
            $reason="Test file timed out after $limitText seconds and was stopped with everything it started."
            if(-not$TreeStopped){$reason+=' Not every process it started could be confirmed stopped.'}
        }else{
            $exitCode=$Entry.Process.ExitCode
            try{$contract=Read-TPMPesterResultV1 -Path $Entry.ResultFile}catch{
                $detail=[string]$_.Exception.Message
                $schemaPrefix='PESTER_RESULT_SCHEMA_INVALID: '
                if($detail.StartsWith($schemaPrefix)){$detail=$detail.Substring($schemaPrefix.Length)}
                $reason="Test file ended with exit code $exitCode and no usable result ($detail)."
            }
            if($contract-and(($exitCode-eq0)-ne(-not(Test-HasProblem $contract)))){$reason="Test file exit code $exitCode disagrees with its own result.";$contract=$null}
            if($reason){
                $firstLine=Get-FirstLine $Entry.ErrFile
                if($firstLine){$reason+=" First error line: $firstLine"}
            }
        }
        if($reason){$contract=New-ProblemContract $name $reason $milliseconds}
        # Logs of a finished child are cleaned of control characters, like every other technical log of the run.
        foreach($log in $Entry.LogFile,$Entry.ErrFile){
            try{Write-TPMSafeTechnicalFileV1 -Path $log}catch{Write-Host ("Warning: the log {0} could not be cleaned of control characters ({1}). Do not display it as it is."-f$log,$_.Exception.Message)}
        }
        [void]$outcomes.Add([pscustomobject]@{Name=$name;Contract=$contract;Synthetic=[bool]$reason;NUnitFile=$Entry.NUnitFile;Reason=$reason})
        if($reason){Write-Host ("PROBLEM  {0}  {1}"-f$name,$reason)}
        elseif(Test-HasProblem $contract){
            $first=@($contract.Failures)|Select-Object -First 1
            $detail=if($first){"$($first.Name): $(([string]$first.Message-split"`r?`n")[0])"}else{'a test container failed; see the file log'}
            Write-Host ("FAIL     {0}  passed={1} failed={2} skipped={3} {4:N0}s  {5}"-f$name,$contract.Passed,$contract.Failed,$contract.Skipped,($contract.DurationMilliseconds/1000.0),$detail)
        }else{Write-Host ("ok       {0}  passed={1} skipped={2} {3:N0}s"-f$name,$contract.Passed,$contract.Skipped,($contract.DurationMilliseconds/1000.0))}
    }

    Write-Host ("Pester per-file run: {0} test files, up to {1} at a time, largest first. Progress: {2}"-f$total,$workers,$progressPath)
    Write-Host ("Per-file results, logs and NUnit reports: {0}"-f$filesFolder)
    $freeMb=Get-FreeMemoryMB
    Write-ProgressLine $freeMb $false $false
    while($queue.Count-gt0-or$running.Count-gt0){
        $freeMb=Get-FreeMemoryMB
        $memoryWait=$false
        # One start per pass, so the memory of the child just started is counted before the next one. No file starts while free memory is below the floor, even with nothing running;
        # the progress line then says "waiting for free memory", and the stage time limit still ends a run that never gets the memory.
        if($queue.Count-gt0-and$running.Count-lt$workers){
            if($freeMb-lt$MinFreeMemoryMB){$memoryWait=$true}
            else{
                $item=$queue.Dequeue()
                $base='{0:D3}-{1}'-f$item.Index,$item.File.Name
                $entry=[pscustomobject]@{
                    File=$item.File;Process=$null;StartedUtc=[DateTime]::UtcNow;RootStartTime=$null
                    LimitSeconds=$(if($item.File.Name-ceq'TeknoParrot-Manager.Tests.ps1'){$ManagerFileTimeoutSeconds}else{$FileTimeoutSeconds})
                    ResultFile=Join-Path $filesFolder ($base+'.json');NUnitFile=Join-Path $filesFolder ($base+'.xml')
                    LogFile=Join-Path $filesFolder ($base+'.log');ErrFile=Join-Path $filesFolder ($base+'.err.log')
                }
                $childArguments=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$PSCommandPath,'-TestFile',$item.File.FullName,'-WorkRoot',$workRoot,'-ResultPath',$entry.ResultFile,'-NUnitPath',$entry.NUnitFile,'-VerbosityLevel',$VerbosityLevel)
                try{
                    $quoted=@($childArguments|ForEach-Object{ConvertTo-TPMWin32ArgumentV1 -Value $_})
                    $entry.Process=Start-Process -FilePath $engine -ArgumentList $quoted -NoNewWindow -PassThru -RedirectStandardInput $stdinPath -RedirectStandardOutput $entry.LogFile -RedirectStandardError $entry.ErrFile
                    [void]$entry.Process.Handle
                    try{$entry.RootStartTime=$entry.Process.StartTime}catch{$entry.RootStartTime=$null}
                    [void]$running.Add($entry)
                }catch{
                    $failure=New-ProblemContract $item.File.Name ("Test file could not be started: "+$_.Exception.Message) 0
                    [void]$outcomes.Add([pscustomobject]@{Name=$item.File.Name;Contract=$failure;Synthetic=$true;NUnitFile=$null;Reason=$failure.Failures[0].Message})
                    Write-Host ("PROBLEM  {0}  {1}"-f$item.File.Name,$failure.Failures[0].Message)
                }
            }
        }
        foreach($live in $running.ToArray()){
            $timedOut=$false
            $treeStopped=$true
            if(-not$live.Process.HasExited-and([DateTime]::UtcNow-$live.StartedUtc).TotalSeconds-gt$live.LimitSeconds){
                $timedOut=$true
                $treeStopped=Stop-TPMProcessTreeV1 -ProcessId $live.Process.Id -RootStartTime $live.RootStartTime
                try{[void]$live.Process.WaitForExit(5000)}catch{[Diagnostics.Debug]::WriteLine($_.Exception.Message)}
            }
            if($timedOut-or$live.Process.HasExited){
                Complete-File $live $timedOut $treeStopped
                [void]$running.Remove($live)
                $live.Process.Dispose()
            }
        }
        Write-ProgressLine $freeMb $memoryWait $false
        if($queue.Count-gt0-or$running.Count-gt0){Start-Sleep -Milliseconds 500}
    }
    Write-ProgressLine $freeMb $false $true

    # ---- Combined result: the sum of the per-file results ----
    $totals=[ordered]@{Discovered=[long]0;Passed=[long]0;Failed=[long]0;Skipped=[long]0;NotRun=[long]0;Containers=[long]0;FailedContainers=[long]0}
    $categories=[ordered]@{}
    foreach($field in $zeroCategories.Keys){$categories[$field]=[long]0}
    foreach($outcome in $outcomes){
        $part=$outcome.Contract
        $totals['Discovered']+=[long]$part.Discovered;$totals['Passed']+=[long]$part.Passed;$totals['Failed']+=[long]$part.Failed;$totals['Skipped']+=[long]$part.Skipped
        $totals['NotRun']+=[long]$part.NotRun;$totals['Containers']+=[long]$part.Containers;$totals['FailedContainers']+=[long]$part.FailedContainers
        $partCategories=$part.Categories
        $categories['VirtualBetaTesterTotal']+=[long]$partCategories.VirtualBetaTesterTotal;$categories['VirtualBetaTesterPassed']+=[long]$partCategories.VirtualBetaTesterPassed
        $categories['VirtualBetaTesterFailed']+=[long]$partCategories.VirtualBetaTesterFailed;$categories['HumanBehaviors']+=[long]$partCategories.HumanBehaviors
        $categories['IdempotencyChecks']+=[long]$partCategories.IdempotencyChecks;$categories['RecoveryBehaviors']+=[long]$partCategories.RecoveryBehaviors
        $categories['EnvironmentVariations']+=[long]$partCategories.EnvironmentVariations;$categories['HighTvdBehaviors']+=[long]$partCategories.HighTvdBehaviors
    }
    $firstEngine=@($outcomes|Where-Object{-not$_.Synthetic}|ForEach-Object{$_.Contract.Engine})|Select-Object -First 1
    $combinedFailures=@($outcomes|ForEach-Object{foreach($failure in @($_.Contract.Failures)){[ordered]@{Name=[string]$failure.Name;Message=[string]$failure.Message}}})
    $contract=[ordered]@{
        SchemaVersion=1
        Discovered=$totals['Discovered']
        Passed=$totals['Passed']
        Failed=$totals['Failed']
        Skipped=$totals['Skipped']
        NotRun=$totals['NotRun']
        Containers=$totals['Containers']
        FailedContainers=$totals['FailedContainers']
        DurationMilliseconds=[long]$clock.Elapsed.TotalMilliseconds
        Failures=$combinedFailures
        Categories=$categories
        Engine=$(if($firstEngine){[string]$firstEngine}else{"Pester unavailable / pwsh $($PSVersionTable.PSVersion)"})
    }

    # ---- Combined NUnit report: every file's own test suites under one root, streamed one file at a time ----
    $readerSettings=New-Object Xml.XmlReaderSettings
    $readerSettings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $readerSettings.XmlResolver=$null
    $invariant=[Globalization.CultureInfo]::InvariantCulture
    $attributeNames='total','errors','failures','not-run','inconclusive','ignored','skipped','invalid'
    $nunitTotals=@{};foreach($attribute in $attributeNames){$nunitTotals[$attribute]=[long]0}
    $suiteSeconds=[double]0
    foreach($outcome in $outcomes){
        if($outcome.Synthetic){$nunitTotals['total']+=1;$nunitTotals['failures']+=1;continue}
        $reader=[Xml.XmlReader]::Create($outcome.NUnitFile,$readerSettings)
        try{
            [void]$reader.MoveToContent()
            foreach($attribute in $attributeNames){$value=$reader.GetAttribute($attribute);if($value){$nunitTotals[$attribute]+=[long]::Parse($value,$invariant)}}
            if($reader.ReadToDescendant('test-suite')){$value=$reader.GetAttribute('time');if($value){$suiteSeconds+=[double]::Parse($value,$invariant)}}
        }finally{$reader.Dispose()}
    }
    $writerSettings=New-Object Xml.XmlWriterSettings
    $writerSettings.Indent=$true
    $writerSettings.Encoding=New-Object Text.UTF8Encoding $false
    $writer=[Xml.XmlWriter]::Create($NUnitPath,$writerSettings)
    try{
        $writer.WriteStartDocument($false)
        $writer.WriteStartElement('test-results')
        $writer.WriteAttributeString('xmlns','xsi',$null,'http://www.w3.org/2001/XMLSchema-instance')
        $writer.WriteAttributeString('noNamespaceSchemaLocation','http://www.w3.org/2001/XMLSchema-instance','nunit_schema_2.5.xsd')
        $writer.WriteAttributeString('name','Pester')
        foreach($attribute in $attributeNames){$writer.WriteAttributeString($attribute,[string]$nunitTotals[$attribute])}
        $writer.WriteAttributeString('date',(Get-Date -Format 'yyyy-MM-dd'))
        $writer.WriteAttributeString('time',(Get-Date -Format 'HH:mm:ss'))
        $firstReport=@($outcomes|Where-Object{-not$_.Synthetic})|Select-Object -First 1
        if($firstReport){
            $firstDocument=New-Object Xml.XmlDocument
            $firstDocument.XmlResolver=$null
            $firstReader=[Xml.XmlReader]::Create($firstReport.NUnitFile,$readerSettings)
            try{$firstDocument.Load($firstReader)}finally{$firstReader.Dispose()}
            foreach($node in @($firstDocument.DocumentElement.SelectNodes('environment|culture-info'))){$node.WriteTo($writer)}
        }
        $failedSuite=$nunitTotals['failures']-gt0-or$nunitTotals['errors']-gt0
        $writer.WriteStartElement('test-suite')
        $writer.WriteAttributeString('type','TestFixture')
        $writer.WriteAttributeString('name','Pester')
        $writer.WriteAttributeString('executed','True')
        $writer.WriteAttributeString('result',$(if($failedSuite){'Failure'}else{'Success'}))
        $writer.WriteAttributeString('success',$(if($failedSuite){'False'}else{'True'}))
        $writer.WriteAttributeString('time',$suiteSeconds.ToString('0.0000',$invariant))
        $writer.WriteAttributeString('asserts','0')
        $writer.WriteAttributeString('description','Pester')
        $writer.WriteStartElement('results')
        foreach($outcome in $outcomes){
            if($outcome.Synthetic){
                $writer.WriteStartElement('test-suite')
                foreach($pair in @(@('type','TestFixture'),@('name',$outcome.Name),@('executed','True'),@('result','Failure'),@('success','False'),@('time','0'),@('asserts','0'),@('description',$outcome.Name))){$writer.WriteAttributeString($pair[0],$pair[1])}
                $writer.WriteStartElement('results')
                $writer.WriteStartElement('test-case')
                foreach($pair in @(@('description',$outcome.Name),@('name',$outcome.Name),@('time','0'),@('asserts','0'),@('success','False'),@('result','Failure'),@('executed','True'))){$writer.WriteAttributeString($pair[0],$pair[1])}
                $writer.WriteStartElement('failure')
                $writer.WriteElementString('message',[string]$outcome.Reason)
                $writer.WriteEndElement()
                $writer.WriteEndElement()
                $writer.WriteEndElement()
                $writer.WriteEndElement()
                continue
            }
            $document=New-Object Xml.XmlDocument
            $document.XmlResolver=$null
            $reportReader=[Xml.XmlReader]::Create($outcome.NUnitFile,$readerSettings)
            try{$document.Load($reportReader)}finally{$reportReader.Dispose()}
            foreach($node in @($document.DocumentElement.SelectNodes('test-suite/results/test-suite'))){$node.WriteTo($writer)}
        }
        $writer.WriteEndElement()
        $writer.WriteEndElement()
        $writer.WriteEndElement()
        $writer.WriteEndDocument()
    }finally{$writer.Dispose()}

    Write-TPMNewFileUtf8 $ResultPath ($contract|ConvertTo-Json -Depth 8)
    $problemFiles=@($outcomes|Where-Object{Test-HasProblem $_.Contract}).Count
    Write-Host ("Pester per-file run finished: {0} test files, {1} with problems, passed={2} failed={3} skipped={4}, elapsed {5:hh\:mm\:ss}"-f$total,$problemFiles,$contract.Passed,$contract.Failed,$contract.Skipped,$clock.Elapsed)
    $suiteExit=$(if($contract.Failed-gt0-or$contract.FailedContainers-gt0){1}else{0})
}catch{
    [Console]::Error.WriteLine(($_|Out-String))
    $suiteExit=70
}finally{
    if($workRoot){Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
exit $suiteExit
