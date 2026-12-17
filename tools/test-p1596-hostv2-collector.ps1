#requires -Version 5.1
$ErrorActionPreference='Stop'
$scriptFile=Join-Path $PSScriptRoot 's9-rev1596-auto.ps1'
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($scriptFile,[ref]$tokens,[ref]$errors)
if($errors.Count){throw "Collector script syntax invalid: $($errors[0].Message)"}
$fn=$ast.Find({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Read-DiagTraceBurst'},$true)
if(!$fn){throw 'P1596 Hostv2 collector missing'}
. ([scriptblock]::Create($fn.Extent.Text))
$DiagTrace=$true
$script:clock=[Diagnostics.Stopwatch]::StartNew()
$script:report=@{diagTrace=@{batches=@()}}
$script:diagTraceNext=$null;$script:diagClockNext=$null;$script:diagTimerNext=90.0
$script:head=100L;$script:clockHead=5L;$script:boot=110.0
$script:reads=[Collections.Generic.List[string]]::new()
$script:thermals=0
$script:forceStop=$false
function Number($map,$key){
 if($null -eq $map -or !$map.ContainsKey($key)){throw "missing numeric $key"}
 return [long]$map[$key]
}
function Read-Temperature($Previous){
 $script:thermals++
 if($script:forceStop){throw 'THERMAL_LIMIT'}
 return @{sample=[string]([long]($script:boot*26000000));big='59000';little='59000';gpu='58000';battery='38'}
}
function Read-Map([string]$Name){
 $script:reads.Add($Name)
 if($Name -eq 'p1596_trace_info'){
  return @{v='1';capacity='512';oldest='1';clock_capacity='32';pages='171';next=[string]$script:head;clock_next=[string]$script:clockHead;overwritten='0'}
 }
 if($Name -match '^p1596_trace_page(\d+)$'){return @{v='1';page=$Matches[1];head=[string]($script:head-1);rows='-'}}
 if($Name -match '^p1596_clock_page(\d+)$'){return @{v='1';page=$Matches[1];head=[string]($script:clockHead-1);rows='-'}}
 if($Name -eq 'p125_status'){return @{v='1';lease='0';scope='existing'}}
 return @{version='1';mif_ms='125000';bus_ms='126000';ticks='0'}
}
function Read-Field([string]$Name){$script:reads.Add($Name);return '123456'}
Read-DiagTraceBurst
$a=$script:report.diagTrace.batches[-1]
if($a.tracePagesRequested -ne 12 -or $a.clockPagesRequested -ne 8 -or !$a.incompleteTrace -or $a.incompleteClock){throw 'first bounded snapshot budget'}
if(@($script:reads|Where-Object {$_ -eq 'p6_usb_ticks'}).Count -ne 1){throw 'missing first USB counter read'}
$before=$script:reads.Count
Read-DiagTraceBurst
$b=$script:report.diagTrace.batches[-1]
if($b.tracePagesRequested -ne 0 -or $b.clockPagesRequested -ne 0 -or !$b.skippedUnchangedClock){throw 'unchanged head should have no page reads'}
if($script:reads.Count-$before -gt 6){throw 'unchanged head read budget excessive'}
$script:head=107L
Read-DiagTraceBurst
$c=$script:report.diagTrace.batches[-1]
if($c.tracePagesRequested -ne 4 -or $c.clockPagesRequested -ne 0){throw 'incremental page count failed'}
$script:head=1000L;$script:clockHead=70L
Read-DiagTraceBurst
$d=$script:report.diagTrace.batches[-1]
if($d.tracePagesRequested -ne 12 -or $d.clockPagesRequested -ne 8 -or !$d.incompleteTrace -or !$d.incompleteClock){throw 'overflow must be visible and bounded'}
$script:boot=329.0
$before=$script:reads.Count;$n=$script:report.diagTrace.batches.Count
Read-DiagTraceBurst
if($script:reads.Count -ne $before -or $script:report.diagTrace.batches.Count -ne $n){throw 'guard reserve used optional device reads'}
$script:boot=120.0;$script:forceStop=$true
$before=$script:reads.Count;$caught=$false
try{Read-DiagTraceBurst}catch{if($_.Exception.Message -match 'THERMAL_LIMIT'){$caught=$true}else{throw}}
if(!$caught -or $script:reads.Count -ne $before){throw 'thermal fault did not preempt optional reads'}
'PASS P1596 Hostv2 collector: bounded head delta, no clock rereads, visible overflow, thermal priority'

# Run the production serial request, map decoder and GPU guard. Only physical
# transport is simulated; split a response to test complete-line matching.
foreach($name in @('Read-Field','Read-Map','New-ReadCommand','Parse-Fields','Assert-GpuObserved','Require','Number')){
 $def=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 . ([scriptblock]::Create($def.Extent.Text))
}
$script:ReadKeys=@('p1539_gpu_stats','p1596_mif676_stats','p1530_temperature')
$Seconds=60;$script:clock=[Diagnostics.Stopwatch]::StartNew()
$script:sp=New-Object PSObject
Add-Member -InputObject $script:sp -MemberType ScriptMethod -Name Write -Value {param($command) $script:sent+=$command}
function Read-Chunk{
 if($script:sent.Count -eq 0 -or $script:q.Count -eq 0){return ''}
 $s=$script:q.Dequeue();$script:report.rxChars+=$s.Length;return $s
}
function Setup([string[]]$lines){
 $script:sent=@();$script:q=New-Object 'System.Collections.Generic.Queue[string]'
 foreach($s in $lines){$script:q.Enqueue($s)}
 $script:report=@{readCommands=1;rxChars=0;consoleClearBytes=0;mifReadings=@()}
}
function Check-Failure([string]$name,[string]$expect,[bool]$busy){
 $err=''
 try{$v=Read-Map $name;if($name -eq 'p1539_gpu_stats'){Assert-GpuObserved $v}}catch{$err=$_.Exception.Message}
 if($err -notmatch $expect -or $script:sent.Count -ne 1){throw "unexpected failure '$err' ($expect), or retried"}
 if(($script:report.gpuSnapshot.status -eq 'GPU_SNAPSHOT_BUSY') -ne $busy){throw 'misclassified GPU snapshot'}
 if($busy -and ($null -ne $script:report.gpuSnapshot.fault -or $null -ne $script:report.gpuSnapshot.wake_failed)){throw 'missing GPU state was filled in'}
}
Setup @('usb: sysctl kern.hakios.p1539_gpu_stats: err',("or (16)"+[char]13+[char]10))
Check-Failure 'p1539_gpu_stats' '^GPU_SNAPSHOT_BUSY:' $true
Setup @(('usb: kern.hakios.p1539_gpu_stats: error (160)'+[char]10))
Check-Failure 'p1539_gpu_stats' 'refused: error \(160\)' $false
Setup @(('usb: kern.hakios.p1530_temperature: error (16)'+[char]10))
Check-Failure 'p1539_gpu_stats' 'read timeout' $false
Setup @(('usb: kern.hakios.p1530_temperature: error (16)'+[char]10))
Check-Failure 'p1530_temperature' 'refused: error \(16\)' $false
foreach($fields in @('fault=1 wake_failed=0','fault=0 wake_failed=1','fault=0 bogus=x')){
 Setup @(('usb: kern.hakios.p1539_gpu_stats = '+$fields+[char]10))
 Check-Failure 'p1539_gpu_stats' 'GPU\.' $false
}
Setup @(('usb: kern.hakios.p1596_mif676_stats = mif_ms=1234'+[char]10))
$v=Read-Map 'p1596_mif676_stats';$m=$script:report.mifReadings
if($script:sent.Count -ne 1 -or $m.Count -ne 1 -or $m[0].mif_ms -ne '1234' -or $null -eq $m[0].receiveMs -or $null -eq $m[0].sendMs -or $m[0].receiveMs -lt $m[0].sendMs){throw 'mandatory MIF read timing'}
Setup @(('usb: kern.hakios.p1596_mif676_stats = mif_ms=1234'+[char]10))
$v=Read-Map 'p1596_mif676_stats' -BurstOnly
if($script:sent.Count -ne 1 -or $script:report.mifReadings.Count){throw 'optional MIF in common accounting'}
'PASS P1596 Hostv2 transport: exact split GPU EBUSY, unknown state, no retry, timeout, other OID, malformed/fault, timed mandatory MIF'

# Exercise the collector entry point, catch/finally and JSON writer offline.
# Substitute only the physical serial constructor in a private temporary copy;
# never expose a way to skip guards in the shipping collector.
$fixture=Join-Path $PSScriptRoot '..\..\logs\hostv2-B\serial.log'
if(Test-Path -LiteralPath $fixture){
 $tmp=Join-Path ([IO.Path]::GetTempPath()) ('s9-hostv2-replay-'+[guid]::NewGuid())
 [void][IO.Directory]::CreateDirectory($tmp)
 try{
  $src=[IO.File]::ReadAllText($scriptFile)
  $ctor='[IO.Ports.SerialPort]::new($Port,115200,[IO.Ports.Parity]::None,8,[IO.Ports.StopBits]::One)'
  if($src.Split(@($ctor),[StringSplitOptions]::None).Count -ne 2){throw 'cannot isolate serial transport; refusing to run'}
  $mock=@'
(& {
 $q=New-Object 'System.Collections.Generic.Queue[string]'
 foreach($line in [IO.File]::ReadLines($env:S9_HOSTV2_OFFLINE_FIXTURE)){
  if($line -match '^usb:\s+(?:sysctl\s+)?kern\.hakios\.\w+(?:\s+=\s+|:)'){$q.Enqueue($line)}
 }
 $o=[pscustomobject]@{IsOpen=$false;Encoding=$null;WriteTimeout=0;Queue=$q;Pending='';Stopped=$false}
 $o|Add-Member ScriptMethod Open {$this.IsOpen=$true}
 $o|Add-Member ScriptMethod Close {$this.IsOpen=$false}
 $o|Add-Member ScriptMethod Dispose {}
 $o|Add-Member ScriptMethod Write {param($cmd)
  if($this.Stopped){throw 'offline port used after EBUSY'}
  if($cmd -notmatch 'sysctl kern\.hakios\.(\w+)\s*$'){throw 'offline: unexpected command'}
  $name=$Matches[1];$response=$this.Queue.Dequeue()
  if($response -notmatch ('^usb:\s+(?:sysctl\s+)?kern\.hakios\.'+[regex]::Escape($name)+'(?:\s+=\s+|:)')){throw "offline: expected reply to $name"}
  if($name -eq 'p1539_gpu_stats'){$response='usb: sysctl kern.hakios.p1539_gpu_stats: error (16)';$this.Stopped=$true}
  $this.Pending=$response+[char]13+[char]10
 }
 $o|Add-Member ScriptMethod ReadExisting {$v=$this.Pending;$this.Pending='';return $v}
 return $o
})
'@
  $local=Join-Path $tmp 'collector.ps1';[IO.File]::WriteAllText($local,$src.Replace($ctor,$mock))
  $env:S9_HOSTV2_OFFLINE_FIXTURE=(Resolve-Path -LiteralPath $fixture).Path
  $resultDir=Join-Path $tmp 'out'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $local -Port COM999 -Seconds 650 -DiagTrace -OutDir $resultDir | Out-Null
  $rc=$LASTEXITCODE
  $r=Get-Content -Raw -LiteralPath (Join-Path $resultDir 'charger-protect.json')|ConvertFrom-Json
  if($rc -ne 2 -or $r.status -ne 'STOPPED_INCOMPLETE' -or $r.failure -notmatch '^GPU_SNAPSHOT_BUSY:' -or $r.lastRequest.name -ne 'p1539_gpu_stats' -or $r.mifReadings.Count -lt 1){throw "offline collector entry point: $rc $($r.status) $($r.failure)"}
  'PASS offline collector entry: recorded startup, injected mandatory EBUSY, exit 2, no subsequent request, timed JSON'
 }finally{
  Remove-Item Env:S9_HOSTV2_OFFLINE_FIXTURE -ErrorAction SilentlyContinue
  [IO.Directory]::Delete($tmp,$true)
 }
}else{'SKIP offline collector entry: hostv2-B fixture not mounted'}
