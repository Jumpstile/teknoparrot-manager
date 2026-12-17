#Requires -Module Pester

# The certification Pester stage runs each test file in its own process (scripts\Invoke-TPM-PesterChild.ps1). These tests run that script on a small
# folder of dummy test files: one passes, one fails, one takes its process down, one sleeps past a short time limit and leaves a grandchild behind.

BeforeDiscovery {
 $script:perFilePwsh=(Get-Command pwsh -ErrorAction SilentlyContinue)
}

Describe 'Pester stage runs one test file per process' -Skip:(-not $script:perFilePwsh) {
 BeforeAll {
  $repoRoot=Split-Path $PSScriptRoot -Parent
  $childScript=Join-Path $repoRoot 'scripts\Invoke-TPM-PesterChild.ps1'
  Import-Module (Join-Path $repoRoot 'scripts\TPMCertification.Execution.psm1') -Force
  $pwshPath=(Get-Command pwsh).Source
  $fixtureRoot=Join-Path $TestDrive 'fixture'
  $fixtureTests=Join-Path $fixtureRoot 'Tests'
  New-Item -ItemType Directory -Path $fixtureTests -Force|Out-Null
  $grandchildMarker=Join-Path $TestDrive 'grandchild.pid'
  Set-Content -LiteralPath (Join-Path $fixtureTests 'Pass.Tests.ps1') -Encoding ascii -Value @'
Describe 'passing file' {
    It 'adds' { (1 + 1) | Should -Be 2 }
    It 'is skipped on purpose' -Skip { }
}
'@
  Set-Content -LiteralPath (Join-Path $fixtureTests 'Fail.Tests.ps1') -Encoding ascii -Value @'
Describe 'failing file' {
    It 'passes' { 1 | Should -Be 1 }
    It 'fails on purpose' { 1 | Should -Be 2 }
}
'@
  Set-Content -LiteralPath (Join-Path $fixtureTests 'Crash.Tests.ps1') -Encoding ascii -Value @'
Describe 'crashing file' {
    It 'takes the whole process down' { [Environment]::Exit(9) }
}
'@
  Set-Content -LiteralPath (Join-Path $fixtureTests 'Sleep.Tests.ps1') -Encoding ascii -Value @"
Describe 'sleeping file' {
    It 'sleeps past the time limit' {
        `$grandchild = Start-Process -FilePath '$($pwshPath.Replace("'","''"))' -ArgumentList '-NoProfile','-Command','Start-Sleep -Seconds 300' -PassThru -WindowStyle Hidden
        Set-Content -LiteralPath '$($grandchildMarker.Replace("'","''"))' -Value `$grandchild.Id
        Start-Sleep -Seconds 300
    }
}
"@

  function Start-FixtureRun {
   param([string]$Name,[string]$Tests,[int]$MinFreeMemoryMB=0,[int]$TimeoutSeconds=10)
   $out=Join-Path $TestDrive $Name
   New-Item -ItemType Directory -Path $out -Force|Out-Null
   $arguments=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$childScript,'-RepositoryPath',$fixtureRoot,'-TestsPath',$Tests,
    '-ResultPath',(Join-Path $out 'Pester-result-v1.json'),'-NUnitPath',(Join-Path $out 'Pester-NUnit.xml'),'-OperatorStatusPath',(Join-Path $out 'OperatorStatus.txt'),
    '-MaxParallel','4','-MinFreeMemoryMB',[string]$MinFreeMemoryMB,'-FileTimeoutSeconds',[string]$TimeoutSeconds,'-ManagerFileTimeoutSeconds',[string]$TimeoutSeconds)
   $quoted=@($arguments|ForEach-Object{ConvertTo-TPMWin32ArgumentV1 -Value $_})
   $process=Start-Process -FilePath $pwshPath -ArgumentList $quoted -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $out 'stdout.txt') -RedirectStandardError (Join-Path $out 'stderr.txt')
   [void]$process.Handle
   return [pscustomobject]@{Process=$process;Out=$out}
  }

  $run=Start-FixtureRun -Name 'mixed' -Tests $fixtureTests
  $progressPath=Join-Path $run.Out 'Pester-progress.txt'
  # The progress file has to be there while the run is still going (the sleeping file keeps it running for the whole time limit).
  $script:progressWhileRunning=$null
  $deadline=[DateTime]::UtcNow.AddSeconds(60)
  while([DateTime]::UtcNow-lt$deadline-and-not$run.Process.HasExited-and$null-eq$script:progressWhileRunning){
   if(Test-Path -LiteralPath $progressPath){
    try{$text=[IO.File]::ReadAllText($progressPath).Trim();if($text-and -not$run.Process.HasExited){$script:progressWhileRunning=$text}}catch{[Diagnostics.Debug]::WriteLine($_.Exception.Message)}
   }
   Start-Sleep -Milliseconds 200
  }
  [void]$run.Process.WaitForExit(120000)
  $script:mixedExit=$run.Process.ExitCode
  $script:mixedOut=$run.Out
  $script:mixedResultPath=Join-Path $run.Out 'Pester-result-v1.json'
  $script:grandchildMarker=$grandchildMarker
 }

 It 'writes the same result contract as before and sums the files, one failed item per file that did not finish' {
  $script:mixedExit|Should -Be 1
  $contract=Read-TPMPesterResultV1 -Path $script:mixedResultPath
  # Pass: 1 passed + 1 skipped. Fail: 1 passed + 1 failed. Crash and Sleep: one failed item each.
  $contract.Discovered|Should -Be 6
  $contract.Passed|Should -Be 2
  $contract.Failed|Should -Be 3
  $contract.Skipped|Should -Be 1
  $contract.Containers|Should -Be 4
  $contract.FailedContainers|Should -Be 3
  @($contract.Failures).Count|Should -Be 3
 }

 It 'reports a crashed file and a file past its time limit as failures with the reason, never drops them' {
  $failures=@((Read-TPMPesterResultV1 -Path $script:mixedResultPath).Failures)
  $crash=@($failures|Where-Object Name -eq 'Crash.Tests.ps1')
  $sleep=@($failures|Where-Object Name -eq 'Sleep.Tests.ps1')
  $crash.Count|Should -Be 1
  $crash[0].Message|Should -Match 'exit code 9'
  $sleep.Count|Should -Be 1
  $sleep[0].Message|Should -Match 'timed out after 10 seconds'
  @($failures|Where-Object Name -like '*fails on purpose').Count|Should -Be 1
 }

 It 'stops everything a timed-out file started' {
  Test-Path -LiteralPath $script:grandchildMarker|Should -BeTrue -Because 'the sleeping test must have started its helper process before it was stopped'
  $grandchildId=[int](Get-Content -LiteralPath $script:grandchildMarker -Raw).Trim()
  @(Get-Process -Id $grandchildId -ErrorAction SilentlyContinue).Count|Should -Be 0
 }

 It 'keeps a result file per test file and runs each in its own process' {
  $files=Join-Path $script:mixedOut 'Pester-files'
  @(Get-ChildItem -LiteralPath $files -Filter '*.json' -File).Count|Should -Be 2 -Because 'Pass and Fail finish with a result; Crash and Sleep never do'
  foreach($resultFile in @(Get-ChildItem -LiteralPath $files -Filter '*.json' -File)){
   (Read-TPMPesterResultV1 -Path $resultFile.FullName).Containers|Should -Be 1 -Because 'one process holds one test file'
  }
  @(Get-ChildItem -LiteralPath $files -Filter '*.log' -File).Count|Should -BeGreaterOrEqual 4
 }

 It 'keeps a progress file that is there during the run and ends at "4 of 4 done"' {
  $script:progressWhileRunning|Should -Match '^Pester test files: \d of 4 done; with problems \d'
  $final=([IO.File]::ReadAllText((Join-Path $script:mixedOut 'Pester-progress.txt'))).Trim()
  $final|Should -Match '^Pester test files: 4 of 4 done; with problems 3; running 0 \(\); free memory \d+ MB; elapsed \d\d:\d\d:\d\d; finished$'
  $status=@(Get-Content -LiteralPath (Join-Path $script:mixedOut 'OperatorStatus.txt'))
  $status[-1]|Should -Be 'Pester progress: 4 of 4 test files done, 3 with problems'
 }

 It 'writes one combined NUnit report with every file in it' {
  $xml=[xml](Get-Content -LiteralPath (Join-Path $script:mixedOut 'Pester-NUnit.xml') -Raw)
  $xml.DocumentElement.total|Should -Be '6'
  $xml.DocumentElement.failures|Should -Be '3'
  $xml.DocumentElement.skipped|Should -Be '1'
  @($xml.DocumentElement.'test-suite'.results.'test-suite').Count|Should -Be 4
 }

 It 'exits 0 with the summed contract when every file passes' {
  $passOnly=Join-Path $TestDrive 'passonly'
  New-Item -ItemType Directory -Path $passOnly -Force|Out-Null
  foreach($name in 'One','Two'){Copy-Item -LiteralPath (Join-Path $fixtureTests 'Pass.Tests.ps1') -Destination (Join-Path $passOnly "$name.Tests.ps1")}
  $clean=Start-FixtureRun -Name 'clean' -Tests $passOnly
  [void]$clean.Process.WaitForExit(120000)
  $clean.Process.ExitCode|Should -Be 0
  $contract=Read-TPMPesterResultV1 -Path (Join-Path $clean.Out 'Pester-result-v1.json')
  $contract.Passed|Should -Be 2
  $contract.Failed|Should -Be 0
  $contract.Skipped|Should -Be 2
 }

 It 'starts no file while free memory is below the floor, even with nothing running' {
  $passOnly=Join-Path $TestDrive 'passonly'
  $guarded=Start-FixtureRun -Name 'guarded' -Tests $passOnly -MinFreeMemoryMB 1048576
  try{
   # A passing file takes a few seconds; after this wait one would long be done if the guard let it start.
   Start-Sleep -Seconds 12
   $guarded.Process.HasExited|Should -BeFalse -Because 'the run waits for memory instead of starting files'
   $progressText=''
   foreach($attempt in 1..10){try{$progressText=[IO.File]::ReadAllText((Join-Path $guarded.Out 'Pester-progress.txt'));break}catch{Start-Sleep -Milliseconds 200}}
   $progressText|Should -Match '0 of 2 done; with problems 0; running 0 \(\);.*; waiting for free memory'
   @(Get-ChildItem -LiteralPath (Join-Path $guarded.Out 'Pester-files') -File|Where-Object{$_.Name -ne 'stdin.empty'}).Count|Should -Be 0
  }finally{
   if(-not $guarded.Process.HasExited){Stop-Process -Id $guarded.Process.Id -Force -ErrorAction SilentlyContinue}
  }
 }

 It 'refuses to run into a report folder that already has a result' {
  $again=Start-FixtureRun -Name 'mixed' -Tests $fixtureTests
  [void]$again.Process.WaitForExit(60000)
  $again.Process.ExitCode|Should -Be 70
  (Get-Content -LiteralPath (Join-Path $again.Out 'stderr.txt') -Raw)|Should -Match 'result file already exists'
 }
}
