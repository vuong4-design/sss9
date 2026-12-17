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
  return @{v='1';capacity='512';pages='171';next=[string]$script:head;clock_next=[string]$script:clockHead;overwritten='0'}
 }
 if($Name -match '^p1596_trace_page(\d+)$'){return @{v='1';page=$Matches[1];head=[string]($script:head-1);rows='-'}}
 if($Name -match '^p1596_clock_page(\d+)$'){return @{v='1';page=$Matches[1];head=[string]($script:clockHead-1);rows='-'}}
 if($Name -eq 'p125_status'){return @{v='1';lease='0';scope='existing'}}
 return @{version='1';mif_ms='125000';bus_ms='126000';ticks='0'}
}
function Read-Field([string]$Name){$script:reads.Add($Name);return '123456'}
Read-DiagTraceBurst
$a=$script:report.diagTrace.batches[-1]
if($a.tracePagesRequested -ne 12 -or $a.clockPagesRequested -ne 8 -or $a.incompleteTrace -or $a.incompleteClock){throw 'first bounded snapshot budget'}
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
