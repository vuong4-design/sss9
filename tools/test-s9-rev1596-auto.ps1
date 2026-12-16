#requires -Version 5.1
$ErrorActionPreference='Stop'
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 's9-rev1596-auto.ps1'),[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors|Out-String)}
foreach($f in $ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){. ([scriptblock]::Create($f.Extent.Text))}
function Check($a,$z){if([string]$a -cne [string]$z){throw "expected $z got $a"}}
$t=@{big='62000';little='61000';gpu='61000';battery='35';age_ms='600';valid='1';state='0';sample='26000000'}
Check (Get-CoolStop $t) ''
foreach($k in @('big','little','gpu','battery')){
 $z=$t.Clone();$z[$k]=@{big=70000;little=68000;gpu=70000;battery=42}[$k];Check (Get-CoolStop $z) 'THERMAL_LIMIT'
}
$z=$t.Clone();$z.age_ms='2001';Check (Get-CoolStop $z) 'INVALID_OR_STALE_TMU'
$z=$t.Clone();$z.valid='0';Check (Get-CoolStop $z) 'INVALID_OR_STALE_TMU'
$z=$t.Clone();$z.state='3';Check (Get-CoolStop $z) 'THERMAL_LIMIT'
$z=$t.Clone();$z.sample='52000000';$z.big='64000';Check (Get-CoolStop $z $t) 'RAPID_RISE'
$g=@{fault='0';wake_failed='0';active='1';domain='0';safe='0';mode='3';auto='0';limit='24';gates='1';jobs='0';off_ms='1000'}
Assert-GpuObserved $g
$g.domain='1';$g.safe='1';$g.jobs='1';Assert-GpuObserved $g
$g.active='0';$g.mode='2';$g.auto='1';Assert-GpuObserved $g
$g.fault='1';$caught=$false;try{Assert-GpuObserved $g}catch{$caught=$true};if(!$caught){throw 'GPU fault not stopped'}
$scriptText=Get-Content (Join-Path $PSScriptRoot 's9-rev1596-auto.ps1') -Raw
if($scriptText -match 'sysctl kern\.hakios\.[^"\r\n]+=' -or $scriptText -match 'Send-Navigation|Set-Once'){throw 'unexpected device write/navigation'}
# Initial receive-only settle is required before first thermal command.
if($scriptText -notmatch '\.Open\(\)\s+Receive-Startup\s+\$script:lastTemp=Read-Temperature'){throw 'missing serial settle'}
if($scriptText -notmatch '\$timeout=if\(\$first\)\{5000\}else\{2000\}'){throw 'first read deadline'}
if(([regex]::Matches($scriptText,'\$script:sp\.Write\(')).Count -ne 1){throw 'unexpected extra serial command path'}
foreach($hint in @('NO_SERIAL_RX','NO_RX_AFTER_REQUEST','RX_WITHOUT_MATCHED_REPLY')){if(!$scriptText.Contains($hint)){throw "missing $hint"}}
'PASS P1546 read-only smoke, cold/heat/slope guards and active/OFF GPU observation'
# Replay the exact captured 127-character PuTTY buffer with the
# source-defined usbacm_line_feed semantics (DEL removes a byte).
function Invoke-LineModel([string]$Initial,[string]$Bytes){
 $line=$Initial;$commands=@()
 foreach($ch in $Bytes.ToCharArray()){
  $b=[int]$ch
  if($b -eq 10 -or $b -eq 13){if($line.Length){$commands+=@($line);$line=''};continue}
  if($b -eq 8 -or $b -eq 127){if($line.Length){$line=$line.Substring(0,$line.Length-1)};continue}
  if($b -ge 32 -and $b -le 126 -and $line.Length -lt 127){$line+=$ch}
 }
 return $commands
}
$stale=('PuTTY'*26).Substring(0,127)
$cmd='sysctl kern.hakios.p1530_temperature'
Check (Invoke-LineModel $stale ($cmd+[char]10)) $stale
$wire=New-ReadCommand 'p1530_temperature' $true
Check $wire.Length (128+$cmd.Length+1)
foreach($pending in @('', 'return', 'sysctl kern.hakios.p1541_floor_auto=183', $stale)){
 $out=@(Invoke-LineModel $pending $wire)
 Check $out.Count 1
 Check $out[0] $cmd
}
Check (New-ReadCommand 'p1546_revision' $false) ("sysctl kern.hakios.p1546_revision"+[char]10)
'PASS P1546 startup drain, single request and bounded transport diagnostics'
$g.fault='0';$g.active='1';$g.mode='3';$g.auto='0';$g.limit='23';Assert-GpuObserved $g
$g.limit='0';$caught=$false;try{Assert-GpuObserved $g}catch{$caught=$true};if(!$caught){throw 'zero budget accepted'}
$l=@{enabled=1;job_fail_boot=0;wake_fail_boot=0;sessions=2;closed_ms=35001;closed_gates=1;closed_off_ms=27814;last_clean=1;stop=0;stop_mask=0;active=1;madvise_unlocked=100}
Assert-GpuLifecycle $l
$l.closed_gates=25;$caught=$false;try{Assert-GpuLifecycle $l}catch{$caught=$true};if(!$caught){throw 'cumulative budget accepted'}
$l.closed_gates=1;$l.job_fail_boot=1;$caught=$false;try{Assert-GpuLifecycle $l}catch{$caught=$true};if(!$caught){throw 'boot job fault accepted'}
$c=@{version='1';enabled='1';raise_writes='0';enable_writes='0';seq='4';at='100';age_ms='100';epoch='1';valid='1';cc_valid='1';temp_valid='1';host='1';state='1';input_ma='500';charge_ma='450';rp_ma='0';cdp_preview='900';stable='3';guard='1024';action='1';result='4';writes='2';verified='2';errors='0';kicks='2';downs='0';offs='0';flags='0';session='1';source='2';bc='82';charging_s='15'}
Assert-Charger $c
$c.bc='85';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'unknown source CDP preview accepted'}
$c.cdp_preview='0';$c.stable='0';$c.source='4';$c.input_ma='475';$c.downs='1';$c.writes='3';$c.verified='3';Assert-Charger $c
$c.raise_writes='1';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'raise accepted'}
$c.raise_writes='0';$c.state='11';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'expired WDT accepted'}
$c.state='1';$c.errors='1';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'error accepted'}
$c.errors='0';$c.flags='16';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'terminal accepted'}
$c.flags='64';$c.offs='1';$c.writes='4';$c.verified='4';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'protective off did not stop'}
$f=@{state='2';mode='1';transition='1';dvfs_error='0';cur='949000';reason='0';seq='1'}
Assert-Floor $f
$f.state='3';Assert-Floor $f
$f.state='5';$f.cur='1053000';$f.transition='0';Assert-Floor $f
$f.state='6';$caught=$false;try{Assert-Floor $f}catch{$caught=$true};if(!$caught){throw 'unresolved restore accepted'}
$f.state='5';$f.dvfs_error='1';$caught=$false;try{Assert-Floor $f}catch{$caught=$true};if(!$caught){throw 'floor error accepted'}
Check (Wifi-Coverage @{on='1';linked='0';epoch='2'}) 'NOT_ELIGIBLE_WIFI_ON'
Check (Wifi-Coverage @{on='0';linked='0';epoch='2'} @{on='0';linked='0';epoch='3'}) 'NOT_ELIGIBLE_WIFI_CHANGED'
Check (Wifi-Coverage @{on='0';linked='0';epoch='2'} @{on='0';linked='0';epoch='2'}) 'OFF_OBSERVED'
$i=@{version='1';enabled='1';scope='qualified_source_lease';age_ms='100';guard='260';input_ma='500';stable='0';attempted='0';active='0';raised='0';rollback_attempted='0';rollback_verified='0';fault='0'}
Assert-Input $i
Check (Input-Observation $i) 'BLOCKED_CC_NOT_COHERENT'
$i.guard='0';$i.input_ma='900';$i.stable='3';$i.attempted='1';$i.active='1';$i.raised='1';Assert-Input $i
Check (Input-Observation $i) 'INPUT_900_REGISTER_VERIFIED'
$i.age_ms='1501';$caught=$false;try{Assert-Input $i}catch{$caught=$true};if(!$caught){throw 'stale monitor accepted'}
$i.age_ms='100';$i.active='0';$i.rollback_attempted='1';$i.rollback_verified='1';$i.input_ma='475';$i.guard='512';Assert-Input $i
Check (Input-Observation $i) 'INPUT_LEASE_CLOSED_ROLLBACK_VERIFIED'
$i.input_ma='900';$caught=$false;try{Assert-Input $i}catch{$caught=$true};if(!$caught){throw 'high rollback accepted'}
$i.input_ma='0';$i.fault='1';$caught=$false;try{Assert-Input $i}catch{$caught=$true};if(!$caught){throw 'rollback fault accepted'}
$src=@{version='1';enabled='1';scope='raw_status_not_permission';valid='1';match='1';path='0';id_valid='1';watching='0';cnfg12_valid='1';wired_ok='1';st1='2f';sysmsg='00';bc='82';cc0='00';cc1='08';pd0='00';pd1='00';hw='03';fw='01';uic_mask='04';cc_mask='20';pd_mask='1c';vdm_mask='ff';cnfg12='60';int_ok='df';dtls00='e0'}
Check (Source-Observation $src) 'NO_COHERENT_SOURCE_PATH'
$src.path='1';$src.cc0='51';$src.cc1='00';Check (Source-Observation $src) 'CDP_COHERENT_CLASS_NOT_PERMISSION'
$src.path='2';$src.bc='81';$src.cc0='61';Check (Source-Observation $src) 'HIGH_RP_SDP_CLASS_NOT_PERMISSION'
$src.wired_ok='0';Check (Source-Observation $src) 'WIRED_PHYSICAL_GUARD_BLOCKED'
$src.match='0';Check (Source-Observation $src) 'SOURCE_SNAPSHOT_MISMATCH'
$src.valid='0';Check (Source-Observation $src) 'SOURCE_READ_UNAVAILABLE'
$life=@{version='1';scope='raw_status_and_owned_latch';seen='1';blocked='0';sysmsg='05';pdmsg='00';changes='0';hardreset_edges='0';por_edges='0';invalid='0';irq_identity='1';irq_block='0';irq_gen='2';irq_valid='1';irq_uic_or='40';irq_cc_or='00';irq_pd_or='00';irq_por='0';irq_hardreset='0';initial_por='1'}
Check (Lifecycle-Observation $life) 'LATCH_OBSERVED_NOT_SOURCE_PERMISSION'
$life.irq_identity='0';Check (Lifecycle-Observation $life) 'IRQ_LATCH_COVERAGE_UNAVAILABLE'
$life.irq_identity='1';$life.irq_block='1';$life.pdmsg='19';Check (Lifecycle-Observation $life) 'SOURCE_LIFECYCLE_BLOCKED'
$irq=Parse-Fields 'version=1 page=0 observed=1 scope=latch_not_live_fault rows=0:1:100:0:1:1:8:1:845100:2f0582:00080007'
Validate-Retained $irq 'latch_not_live_fault' 0
$ext=Parse-Fields 'version=1 page=0 count=4 dropped=0 scope=extent_not_ownership rows=129:3:18:9275420:16384:0:14308:1'
Validate-Retained $ext 'extent_not_ownership' 0
$caller=Parse-Fields 'version=1 page=0 count=4 sid=129 gen=3 pid=18 valid=1 flags=1 prot=3 max=3 frames=1 scope=producer_report_not_seal rows=QuartzCore:102030'
Validate-Retained $caller 'producer_report_not_seal' 0
$caller.frames='4';$caught=$false;try{Validate-Retained $caller 'producer_report_not_seal' 0}catch{$caught=$true};if(!$caught){throw 'caller bounds not enforced'}
if($scriptText -match 'p1554_producer_publish'){throw 'host must never publish'}
$vm=Parse-Fields 'version=1 page=0 count=1 scope=vm_region_not_ownership rows=129:1:1:32:2:9289728:0:14308:0:3:3:1:2:1:0:0:0:0 diag=129:0:0:12:1:1:9275420:0:0:12:1:1:9275420'
Validate-Retained $vm 'vm_region_not_ownership' 0
$mag=Parse-Fields 'version=1 used=0 admitted=0 restored=0 block=4 owned=0 fault=0 applied=20 scope=one_off_only_pilot'
Check (Mag-Observation $mag) 'NO_OFF_PILOT_OBSERVED'
$mag.used='1';$mag.admitted='1';$mag.owned='1';$mag.applied='200';Check (Mag-Observation $mag) 'OFF_PILOT_ACK_OBSERVED'
$mag.restored='1';$mag.owned='0';$mag.applied='20';Check (Mag-Observation $mag) 'STOCK_RESTORE_ACK_OBSERVED'
$mag.fault='1';$caught=$false;try{Mag-Observation $mag}catch{$caught=$true};if(!$caught){throw 'MAG fault not stopped'}
'PASS P1555 VM region and bounded OFF MAG report mocks'

$vm=Parse-Fields 'version=1 page=0 count=1 scope=vm_region_not_ownership rows=129:1:1:32:3:0:0:0:0:0:0:0:0:0:0:0:0:0 diag=129:0:0:12:1:2:9275420:0:0:12:1:2:9275420'
Validate-Retained $vm 'vm_region_not_ownership' 0
$vm.diag='129:0:0:12:1:9:9275420:0:0:12:1:2:9275420';$caught=$false;try{Validate-Retained $vm 'vm_region_not_ownership' 0}catch{$caught=$true};if(!$caught){throw 'VM budget accepted'}
foreach($k in @('p1556_revision','p1556_profile','p1556_input_stats','p152_ufs_latency_stats','p1528_ufs_wait0','p1534_floor_io','p1540_floor_timing')){if(!$scriptText.Contains($k)){throw "missing $k"}}
'PASS P1556 read-only lifecycle/VM span/UFS report mocks'

$leaf=Parse-Fields 'version=1 page=0 count=1 sid=195 gen=1 pre=2 post=2 pre_rel=1 post_rel=2 scope=leaf_attrs_not_ownership rows=0:0:0:16384:0:0:0:3:7:42:2:1:0:0:0,0:1:16384:4096:0:12288:0:3:7:42:2:1:0:0:0,1:0:0:16384:0:0:0:3:7:42:2:1:0:0:0,1:1:16384:4096:0:12288:0:3:7:42:2:1:0:0:0'
Validate-Retained $leaf 'leaf_attrs_not_ownership' 0
$leaf.pre='1';$caught=$false;try{Validate-Retained $leaf 'leaf_attrs_not_ownership' 0}catch{$caught=$true};if(!$caught){throw 'leaf count not enforced'}
foreach($k in @('p1557_revision','p1557_profile','p1557_cc_handoff','p1557_cc_audit','p1557_leaf')){if(!$scriptText.Contains($k)){throw "missing $k"}}
$empty=Parse-Fields 'version=1 page=0 count=1 sid=195 gen=1 birth_at=100 pre=0 post=0 pre_rel=0 post_rel=0 scope=leaf_attrs_not_ownership rows=-'
Validate-Retained $empty 'leaf_attrs_not_ownership' 0
'PASS P1557 read-only handoff/leaf/paired thread reporting'

$empty.pre_rel='3';$caught=$false;try{Validate-Retained $empty 'leaf_attrs_not_ownership' 0}catch{$caught=$true};if(!$caught){throw 'invalid object relation accepted'}
foreach($k in @('p1558_revision','p1558_profile','p1558_cc_reason','gnssStatusRows','hidDispatchRows','wrapEntryRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
'PASS P1558 audit reason, object token relation and GNSS/HID summaries'

foreach($k in @('p1560_revision','p1560_profile','p1559_cc_battery','gnssFwRows','ccBatteryFirst','ccBatteryLast')){if(!$scriptText.Contains($k)){throw "missing $k"}}
'PASS P1559 firmware presence and early battery audit reporting'

foreach($k in @('ccAuditFirst','evidencePhase','evidenceBudgetEnd','posterRows','gnssSessionRows','irqHistoryLast')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText.IndexOf('$script:report.evidencePhase') -ge $scriptText.IndexOf('while($script:clock.ElapsedMilliseconds -lt 1000*$Seconds)')){throw 'retained evidence not before smoke loop'}
if($scriptText.IndexOf('$script:report.ccAuditFirst') -ge $scriptText.IndexOf('while($script:clock.ElapsedMilliseconds -lt 1000*$Seconds)')){throw 'CC audit not captured early'}
'PASS P1560 early retained evidence and stopped-thermal serial summaries'

foreach($k in @('p1561_revision','p1561_profile','ccTransactionRows','gnssIoRows','drmDenyRows','lateWindowObserved','Get-ObservationSeconds')){if(!$scriptText.Contains($k)){throw "missing $k"}}
$obsAst=[System.Management.Automation.Language.Parser]::ParseInput($scriptText,[ref]$null,[ref]$null)
$obsFn=$obsAst.Find({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Get-ObservationSeconds'},$true)
. ([scriptblock]::Create($obsFn.Extent.Text))
if((Get-ObservationSeconds 3718000000 3000 260 $false) -ne 340){throw 'late observation floor'}
if((Get-ObservationSeconds 520000000 3000 260 $false) -ne 463){throw 'early boot extension'}
if((Get-ObservationSeconds 520000000 3000 60 $true) -ne 60){throw 'explicit duration override'}
'PASS P1561 bounded boot-age observation and transaction evidence'

foreach($k in @('p1562_revision','p1562_profile','drmRouteRows','posterFaultRows','posterMpsRows','cacheCadenceRows','hotWatchSamples')){if(!$scriptText.Contains($k)){throw "missing $k"}}
'PASS P1562 retains fault, cache and actual DRM route evidence even on thermal stop'

foreach($k in @('p1563_revision','p1563_profile','p1563_window','p12711_ro_stats','p12712_backing','windowDuring','scheduledWatchSamples','p1563-poster-exception:','cacheReasonRows','attachRows','floorMid','drmBackingMid')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText.IndexOf('$script:report.drmBackingFirst') -ge $scriptText.IndexOf('while($script:clock.ElapsedMilliseconds -lt 1000*$Seconds)')){throw 'DRM retained evidence not early'}
'PASS P1563 scheduled thermal watch and retained pre-burst evidence'

foreach($k in @('p1564_revision','p1564_profile','p1564_switch','ccAuditMid','ccAuditRaw','switchMid','switchRows','initRows','firstUploadRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText.IndexOf('$script:report.ccAuditMid') -le $scriptText.IndexOf('if($scheduled -or $hot)')){throw 'audit poll must be after thermal priority branch'}
$rawFn=$obsAst.Find({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq 'Convert-RawCcSummary'},$true)
. ([scriptblock]::Create($rawFn.Extent.Text))
$a=Convert-RawCcSummary 'p1558-cc-controls: request=3 ccctrl1=17 ccctrl2=4 ccctrl3=255 scope=diagnostic_not_permission'
if($a.request -ne 3 -or $a.ccctrl1 -ne 17 -or $a.ccctrl2 -ne 4 -or $a.ccctrl3 -ne 255){throw 'raw audit success'}
$a=Convert-RawCcSummary 'p1558-cc-controls: request=2 ccctrl1=-4 ccctrl2=-8 ccctrl3=-8 scope=diagnostic_not_permission'
if($a.ccctrl1 -ne -4 -or $a.ccctrl2 -ne -8){throw 'raw audit failure lost'}
if(Convert-RawCcSummary 'p1557_cc_audit attempted=0'){throw 'initial snapshot mistaken for transaction'}
'PASS P1564 mid-audit and separate raw transaction evidence, initialization and upload rows'

foreach($k in @('p1565_revision','p1565_profile','p1565_window','p1565_attach_stats','dualWindowDuring','attachStatsMid','mirrorProbeRows','p1565-open-coord:','p1565-stagger:')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if(!$scriptText.Contains('$scheduled=($bootSec -ge 315 -and $bootSec -lt 380)')){throw 'dual cap scheduled watch mismatch'}
'PASS P1565 bounded dual cap observation, retained attach and mirror qualification'

foreach($k in @('p1566_revision','p1566_profile','p1566_bg_stats','p1566_wait_stats','bgFirst','bgMid','waitFirst','waitMid','bgRows','priorityRows','cacheRows','mirrorDeferRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText.IndexOf('$script:report.bgMid') -le $scriptText.IndexOf('if($scheduled -or $hot)')){throw 'background polling must be after thermal priority branch'}
'PASS P1566 paired profile, safe preburst snapshots and retained priority/mirror/cache rows'

foreach($k in @('p1568_revision','p1568_profile','p1567_account_stats','p1567_wait_stats','accountFirst','waitKindsFirst','earlyEvidence','wdtRows','accountMid','charger-protect.json')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText.IndexOf('if($bootSec -ge $earlyNext') -le $scriptText.IndexOf('$script:report.lastCharger=$ch;Assert-Charger $ch')){throw 'early evidence must be after charger safety guard'}
'PASS P1567 compact early snapshots and retained watchdog reasons'

foreach($k in @('p1568_revision','p1568_profile','p1568_span_stats','p1568_fast_stats','spanFirst','fastFirst','protectRows','handoffRows','charger-protect.json')){if(!$scriptText.Contains($k)){throw "missing $k"}}
'PASS P1568 retained protection/handoff and bracket/private-wait snapshots'

foreach($k in @('p1569_revision','p1569_rate_stats','p1569_wait_stats','rateFirst','rateMid','rateLast','waitDetailFirst','waitDetailMid','waitDetailLast','p1569SourceRows','p1569LoaderRows','p1569GnssRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1569_revision'\) -ne '1569'"){throw 'missing exact P1569 kernel revision gate'}
'PASS P1569 revision and retained evidence fields; inherited stop guards unchanged'

$b=@{version='1';streak='3';attempted='1';owned='1';retired='0';scope='nearfull_buck_only_not_pd_recovery';hard_gen='7';kicks='2'}
Assert-Buck $b
foreach($k in @('retired','hard_gen','kicks','owned')){
 $bad=$b.Clone();$bad[$k]=@{retired='1';hard_gen='0';kicks='18';owned='0'}[$k]
 $caught=$false;try{Assert-Buck $bad}catch{$caught=$true};if(!$caught){throw "invalid buck accepted: $k"}
}
foreach($k in @('p1570_revision','p1570_buck_stats','p1570_rate_stats','p1570BuckRows','p1570EarlyRows','p1570UploadRows','p1570GnssRows','OBSERVED_SHORT_SMOKE_BUCK_ONLY_NOT_CHARGING')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1570_revision'\) -ne '1570'"){throw 'missing exact P1570 revision'}
$script:report=@{};$script:buckMock=$b;$script:buckReadCount=0
function Read-Checked([string]$Name){Check $Name 'p1570_buck_stats';$script:buckReadCount++;return $script:buckMock}
$c.state='8';$c.cc0='71';$c.cc1='08';$c.bc='82';$c.source='2';$c.flags='68'
Assert-Charger $c
Check $script:report.buckObserved 'True'
Check $script:buckReadCount 1
$c.state='11';$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'terminal state accepted'}
Check $script:buckReadCount 1
$c.state='8';$script:buckMock=$b.Clone();$script:buckMock.retired='1'
$caught=$false;try{Assert-Charger $c}catch{$caught=$true};if(!$caught){throw 'retired buck accepted'}
Check $script:buckReadCount 2
'PASS P1570 buck-only evidence and lease refusals'

foreach($k in @('p1571_revision','p1571_gate_stats','gateDetailFirst','gateDetailMid','gateDetailLast','p1571CoreRows','p1571PosterRows','p1571BackendRows','p1571CcRows','p1571GnssRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1571_revision'\) -ne '1571'"){throw 'missing exact P1571 revision'}
if(!$scriptText.Contains('$scheduled=$scheduled -or ($bootSec -ge 380 -and $bootSec -lt 440)') -or !$scriptText.Contains('if($bootSec -ge $criticalNext){Read-CriticalWatch;')){throw 'missing bounded late guard'}
$script:criticalNames=@()
function Read-Checked([string]$Name){
 $script:criticalNames+=@($Name)
 if($Name -eq 'p1549_charger_stats'){return $script:badCharger}
 throw 'unexpected read after terminal charger fault'
}
$script:badCharger=$c.Clone();$script:badCharger.state='11'
$caught=$false;try{Read-CriticalWatch}catch{if($_.Exception.Message -match 'CHARGER_WDT_OR_LATCHED_FAULT'){$caught=$true}else{throw}}
if(!$caught -or $script:criticalNames.Count -ne 1){throw 'late critical guard did not stop'}
'PASS P1571 paired event and backend evidence fields and late critical stop'

foreach($k in @('p1572_revision','p1572BoRows','p1572OtherRows','p1572FloorRows','dualWindowExtended')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1572_revision'\) -ne '1572'"){throw 'missing exact P1572 revision'}
if(!$scriptText.Contains('$scheduled=$scheduled -or ($bootSec -ge 440 -and $bootSec -lt 470)')){throw 'missing extended thermal watch'}
'PASS P1572 private BO evidence and extended cap watch'

foreach($k in @('p1573_revision','p1573_bo_stats','p1573_close_stats','p1573_mfc_stats','boFirst','boMid','boLast','p1573VtRows','p1573MfcRows','p1573NativeRows','P1573_VT_ALIGNMENT_MISMATCH')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1573_revision'\) -ne '1573'"){throw 'missing exact P1573 revision'}
Assert-VtAlignmentEvidence 'p1573-vt-compare: pid=148 deferred=1 expected=16 actual=16 match=1 scope=real_open'
$caught=$false;try{Assert-VtAlignmentEvidence 'p1573-vt-compare: pid=148 deferred=1 expected=16 actual=32 match=0 scope=real_open'}catch{if($_.Exception.Message -eq 'P1573_VT_ALIGNMENT_MISMATCH'){$caught=$true}else{throw}}
if(!$caught){throw 'alignment mismatch not stopped'}
'PASS P1573 VT alignment guard and cumulative BO/MFC evidence'

foreach($k in @('p1574_revision','p1574_lifetime_stats','lifetimeFirst','lifetimeMid','lifetimeLast','lifetimeWatch','P1574_VT_CAPABILITY_MISMATCH')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1574_revision'\) -ne '1574'"){throw 'missing exact P1574 revision'}
Assert-VtAlignmentEvidence 'p1574-vt-compare: selector=vendorName count=1 match=1'
$caught=$false;try{Assert-VtAlignmentEvidence 'p1574-vt-compare: selector=vendorName count=1 match=0'}catch{if($_.Exception.Message -eq 'P1574_VT_CAPABILITY_MISMATCH'){$caught=$true}else{throw}}
if(!$caught){throw 'P1574 mismatch did not stop'}
if(!$scriptText.Contains('$scheduled=$scheduled -or ($bootSec -ge 300 -and $bootSec -lt 315)')){throw 'missing early burst watch'}
'PASS P1574 capability mismatch guard, lifetime snapshots and early burst watch'

foreach($k in @('p1575_revision','p1575_hot_stats','hotFirst','hotMid','hotLast','p1575SamplerRows','p1575IcdRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1575_revision'\) -ne '1575'"){throw 'missing exact P1575 revision'}
if(!$scriptText.Contains("Require `$script:report.hotFirst @{version=1;ready=1;profile=1}")){throw 'missing P1575 profile readiness'}
'PASS P1575 immutable profile and hot path evidence'

foreach($k in @('p1576_revision','p1576_map_stats','mapFirst','mapMid','mapLast','p1576QueueRows','p1576AdmissionRows','p1576QueryRows','p1576LaunchRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1576_revision'\) -ne '1576'"){throw 'missing exact P1576 revision'}
'PASS P1576 map and admission evidence'

foreach($k in @('p1577_revision','p1577_cap','p1577CapFirst','p1577CapDuring','p1577ReactivationRows','p1577NativeRows','p1577HashRows','p1577SamplerKeyRows','big_cap=858000')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1577_revision'\) -ne '1577'"){throw 'missing exact P1577 revision'}
'PASS P1577 lower-only cap and reactivation evidence'

foreach($k in @('p1578_revision','p1578_cc_stats','p1578CcFirst','p1578CcMid','p1578NativeRows','p1578QueueWarmRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1578_revision'\) -ne '1578'"){throw 'missing exact P1578 revision'}
'PASS P1578 independent CC and nested runtime evidence'

foreach($k in @('p1579_revision','p1579_handoff','p1579Handoff','p1579NativeRows','p1579QueueWarmRows','p1579PosterInitRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1579_revision'\) -ne '1579'"){throw 'missing exact P1579 revision'}
'PASS P1579 persistent handoff and prime/cache evidence'

foreach($k in @('p1580_revision','p1580_close_sizes','p1580CloseFirst','p1580CloseMid','p1580NativeRows','p1580PosterDispatchRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1580_revision'\) -ne '1580'"){throw 'missing exact P1580 revision'}
'PASS P1580 recording, driver meta and close size evidence'

foreach($k in @('p1581_revision','p1581_small_unmap','p1581UnmapFirst','p1581UnmapMid','p1581NativeRows','smallUnmap')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1581_revision'\) -ne '1581'"){throw 'missing exact P1581 revision'}
'PASS P1581 scoped meta cache and small unmap evidence'

foreach($k in @('p1582_revision','p1582_iobmd','p1582_job_lock','p1582IobmdFirst','p1582IobmdMid','p1582JobLockFirst','p1582JobLockMid','p1582ContextRows','startupDrainMs')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1582_revision'\) -ne '1582'"){throw 'missing exact P1582 revision'}
if(!$scriptText.Contains('while($c.ElapsedMilliseconds -lt 1500)') -or !$scriptText.Contains('$c.ElapsedMilliseconds -ge 500 -and $low -ge 3')){throw 'startup drain bound'}
'PASS P1582 backing, lock owner and bounded serial drain evidence'

foreach($k in @('p1583_revision','p1583_iomd','p1583_reclaim','p1583_submit','p1583IomdFirst','p1583ReclaimFirst','p1583SubmitFirst','p1583IomdMid','p1583ReclaimMid','p1583SubmitMid','p1583ContextHistoryRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1583_revision'\) -ne '1583'"){throw 'missing exact P1583 revision'}
'PASS P1583 descriptor, deferred reclaim and submit phase evidence'

foreach($k in @('p1584_revision','p1584_ref','p1584_vm_entry','p1584_reclaim','p1584_medium_unmap','p1584RefFirst','p1584VmFirst','p1584ReclaimFirst','p1584UnmapFirst','p1584RefMid','p1584VmMid','p1584ReclaimMid','p1584UnmapMid','p1584PosterThreadRows')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1584_revision'\) -ne '1584'"){throw 'missing exact P1584 revision'}
'PASS P1584 named entry, medium reclaim and PosterBoard thread evidence'

foreach($k in @('p1586_revision','p1586_gpu_wait','p1586GpuWaitFirst','p1586GpuWaitMid','p1586PosterGuardRows','serviceTotals','p1585_revision','p1585_pmap_wc','p1585_reclaim_age','p1585PmapFirst','p1585AgeMid','p1585PosterRows','bootXpc85','reclaimCoverage85','boot-xpc.json')){if(!$scriptText.Contains($k)){throw "missing $k"}}
if($scriptText -notmatch "Read-Field 'p1586_revision'\) -ne '1586'"){throw 'missing exact P1586 revision'}
if($scriptText -notmatch "Read-Field 'p1585_revision'\) -ne '1585'"){throw 'missing exact P1585 revision'}
function Clock85($s,$prior,$wall,$valid=1){
 $a=[uint64]($s*26000000);$b=[uint64]($prior*26000000)
 return "p1585-xpc-clock: at=$a before=$b clock_begin=$a clock_end=$a wall_sec=$wall wall_usec=0 offset_sec=0 valid=$valid numer=500 denom=13 sample_end=$($a+26000) processes=12 names=12 name_miss=0 targets=1 truncated=0 scope=existing_cpu_look"
}
function Cpu85($s,$prior,$id,$valid=1){
 return "p1585-xpc-cpu: at=$([uint64]($s*26000000)) before=$([uint64]($prior*26000000)) pid=8 proc=SpringBoard identity=$id valid=$valid user_ticks=26000000 sys_ticks=13000000 msg_valid=1 sent=4 recv=3 scope=taskinfo_delta_not_xpc_count"
}
function Xpc85($stamp,$proc='SpringBoard',$procId=8,$svc='com.apple.wifi.manager'){
 return "com.apple.xpc.launchd|1970-01-01 00:16:$stamp (user/501) <Warning>: failed lookup: name = $svc, flags = 0x1, requestor = $proc[$procId], error = 3: No such process"
}
# Local wall=1000 + boot-14 => seconds 40,45,50,55 for boot14,19,24,29.
$l=@((Clock85 14 9 1000),(Clock85 19 14 1005),(Clock85 24 19 1010),(Clock85 29 24 1015),(Cpu85 19 14 55),(Cpu85 24 19 56 0),(Cpu85 29 24 56),(Xpc85 '42.000000'),(Xpc85 '42.000000'),(Xpc85 '47.000000'),(Xpc85 '52.000000'),(Xpc85 '43.000000' 'Other' 8),(Xpc85 '40.010000'),(Xpc85 '59.000000'))
$x=Get-BootXpc85 $l
Check $x.usableClockSegments 3;Check $x.duplicates 1;Check $x.inWindow 4;Check $x.boundary 1;Check $x.unmapped 1
Check @($x.events|Where-Object classification -eq 'IN_WINDOW_CPU_INTERVAL').Count 2
Check @($x.cpuTotalsFullIntervalsOnly).Count 2
Check $x.cpuTotalsFullIntervalsOnly[0].userSeconds 1
# A wall-clock jump refuses to correlate across the discontinuity.
$y=Get-BootXpc85 @((Clock85 14 9 1000),(Clock85 19 14 1006),(Xpc85 '42.000000'))
Check $y.usableClockSegments 0;Check $y.unmapped 1
$z=Get-BootXpc85 @((Clock85 14 9 1000),(Clock85 19 14 1005),(Cpu85 19 14 55),((Xpc85 '42.000000' 'SpringBoard' 8 'com.apple.dmd.policy') -replace ', flags = 0x1',''),'p12753-guard: at=416000000 mask=256 big=65000 lit=60000 gpu=55000 bat=35 slope=2000')
Check $z.inWindow 1;Check $z.priority[0].service 'com.apple.dmd.policy';Check $z.priority[0].matchedCount 1;Check $z.thermalGuardEventsOnly.Count 1
'PASS P1585 XPC offline window, duplicate, PID identity validity, boundary, clock-jump, optional flags and guard event tests'
$kvs=Get-BootXpc85 @((Clock85 14 9 1000),(Clock85 19 14 1005),(Cpu85 19 14 55),(Xpc85 '42.000000' 'SpringBoard' 8 'com.apple.kvsd'),(Xpc85 '43.000000' 'Other' 9 'com.apple.kvsd'))
Check $kvs.serviceTotals.Count 1;Check $kvs.serviceTotals[0].service 'com.apple.kvsd';Check $kvs.serviceTotals[0].count 2;Check $kvs.serviceTotals[0].matchedCount 1
Check $kvs.priority.Count 2
'PASS P1586 service totals, kvsd priority, exact revision and retained safety guards'
foreach($key in @('p1587_revision','p1587_cap','p1587_iobmd','p1587IobmdFirst','p1587CapDuring','p1587CapExtended','p1587RateRows','p1587ColdOpenRows','P1590-JOB-AUDIT.txt')){if(!$scriptText.Contains($key)){throw "missing $key"}}
if($scriptText -notmatch "Read-Field 'p1587_revision'\) -ne '1587'"){throw 'missing exact P1587 revision'}
foreach($ms in @(324999,325000,375897,399999,400000,469999,470000)){
 $active=[int]($ms -ge 325000 -and $ms -lt 470000)
 $cap=if($active){741000}else{0}
 $m=@{version=1;enabled=1;scope='lower_only_poster_trial_not_physical_rate';uptime_ms=$ms;active=$active;big_cap=$cap;big_effective=$cap;little_effective=1053000}
 Assert-PosterCap87 $m
 if($active){$m.big_effective=858000;$caught=$false;try{Assert-PosterCap87 $m}catch{$caught=$true};if(!$caught){throw 'missing effective cap refusal'}}
}
$l87=Get-BootXpc85 @((Clock85 14 9 1000),(Clock85 19 14 1005),(Cpu85 19 14 55),(Xpc85 '42.000000' 'SpringBoard' 8 'com.apple.routined.registration'))
Check $l87.priority[0].service 'com.apple.routined.registration'
$work87=(Cpu85 19 14 55) -replace ' scope=', ' work_valid=1 faults=32 pageins=2 cow=4 csw=100 mach_calls=80 unix_calls=40 scope='
$parsed87=Get-BootXpc85 @((Clock85 14 9 1000),(Clock85 19 14 1005),$work87)
Check $parsed87.cpuIntervals[0].workValid $true
Check $parsed87.cpuIntervals[0].faults 32
Check $parsed87.cpuIntervals[0].machCalls 80
Check $parsed87.cpuIntervals[0].unixCalls 40
Check $l87.cpuIntervals[0].workValid $false
'PASS retained P1587 cap boundary, XPC and audit'
if($scriptText -notmatch "Read-Field 'p1588_revision'\) -ne '1588'"){throw 'missing P1588 exact revision'}
foreach($key in @('cpu-profile-raw.txt','p1590-profile.mjs','P1590-SYMBOLS.json.gz','cpu-profile.json','PARSER_FAILED_RAW_RETAINED')){if(!$scriptText.Contains($key)){throw "missing $key"}}
if($scriptText.IndexOf('$script:log.Dispose()') -gt $scriptText.IndexOf('$profileRaw=')){throw 'offline parser before serial close'}
'PASS P1588 exact revision, host-only parsing and raw retention'

if($scriptText -notmatch "Read-Field 'p1589_revision'\) -ne '1589'"){throw 'missing P1589 exact revision'}
foreach($key in @('p1589_cc_partition','p1589CcFirst','p1589CcMid','p1589BootLifecycle','p1589-(module|edge|path|hid)')){if(!$scriptText.Contains($key)){throw "missing $key"}}
'PASS P1589 extended cap, CC read-only partition, boot lifecycle and raw evidence'

if($scriptText -notmatch "Read-Field 'p1590_revision'\) -ne '1590'"){throw 'missing P1590 exact revision'}
foreach($key in @('p1590UserCache','p1590ChargeEvidence','p1590-(main|cache-map|user-cache|edge-group)','com.apple.system.libinfo.muser')){if(!$scriptText.Contains($key)){throw "missing $key"}}
'PASS P1590 exact revision, user-cache raw evidence and retained CC comparison'

if($scriptText -notmatch "Read-Field 'p1591_revision'\) -ne '1591'"){throw 'missing P1591 exact revision'}
foreach($key in @('p1591_charger_stats','Assert-P1591Charger','p1591First','lastP1591')){if(!$scriptText.Contains($key)){throw "missing $key"}}
'PASS P1591 exact revision, VSAFE0V charger stats and safe 900mA input lease guard'

# P1591 VSAFE0V fix, Sink PD19 WDT decoupling & 900mA input lease assertions
$p91=@{version='1';enabled='1';vsafe0v_fix='1';sink_pd19_wdt='1';irq_block='0';input_ma='900';active='1';raised='1';rollback_verified='0';fault='0';guard='0';path='1';scope='p1591_vsafe0v_cdp_input_lease'}
Assert-P1591Charger $p91
$p91.path='3';Assert-P1591Charger $p91
$p91bad=$p91.Clone();$p91bad.fault='1';$caught=$false;try{Assert-P1591Charger $p91bad}catch{$caught=$true};if(!$caught){throw 'P1591 fault not stopped'}
$p91bad=$p91.Clone();$p91bad.input_ma='500';$caught=$false;try{Assert-P1591Charger $p91bad}catch{$caught=$true};if(!$caught){throw 'P1591 active non-900 accepted'}
$s91=@{version='1';enabled='1';valid='1';match='1';path='3';st1='2f';sysmsg='05';bc='82';cc0='00';cc1='08';pd0='19';pd1='07';id_valid='1';hw='13';fw='32';uic_mask='04';cc_mask='20';pd_mask='1c';vdm_mask='ff';watching='1';cnfg12='60';cnfg12_valid='1';wired_ok='1';int_ok='df';dtls00='e0';scope='raw_status_not_permission'}
Check (Source-Observation $s91) 'CDP_DRY_VBUS_CLASS'
'PASS P1591 host script VSAFE0V/Sink-PD19/900mA lease assertions'

# P1592 idle thermal floor, BIG soft-park, early thermal ceiling and charger hysteresis assertions
if($scriptText -notmatch "Read-Field 'p1592_revision'\) -ne '1592'"){throw 'missing P1592 exact revision'}
foreach($key in @('p1592_thermal_stats','Assert-P1592Thermal','p1592First','lastP1592')){if(!$scriptText.Contains($key)){throw "missing $key"}}
$t92=@{version='1';enabled='1';lit_floor_khz='598000';big_rec='0';therm_lvl='1';big_cap_khz='1261000';lit_cap_khz='0';park_count='3';unpark_count='2';therm_trips='1';therm_releases='0';scope='p1592_idle_thermal_policy'}
Assert-P1592Thermal $t92
$t92bad=$t92.Clone();$t92bad.lit_floor_khz='455000';$caught=$false;try{Assert-P1592Thermal $t92bad}catch{$caught=$true};if(!$caught){throw 'P1592 455MHz floor accepted'}
$t92bad=$t92.Clone();$t92bad.big_rec='5';$caught=$false;try{Assert-P1592Thermal $t92bad}catch{$caught=$true};if(!$caught){throw 'P1592 invalid big_rec accepted'}
$t92bad=$t92.Clone();$t92bad.therm_lvl='5';$caught=$false;try{Assert-P1592Thermal $t92bad}catch{$caught=$true};if(!$caught){throw 'P1592 invalid therm_lvl accepted'}
$p91r=$p91.Clone();$p91r.rearms='2';Assert-P1591Charger $p91r
'PASS P1592 host script idle thermal floor, BIG soft-park, thermal ceiling and hysteresis assertions'

# P1593 idle hardware power gate, static-frame filter and daemon storm clamp assertions
if($scriptText -notmatch "Read-Field 'p1593_revision'\) -ne '1593'"){throw 'missing P1593 exact revision'}
foreach($key in @('p1593_power_stats','Assert-P1593Power','p1593First','lastP1593')){if(!$scriptText.Contains($key)){throw "missing $key"}}
$p93=@{version='1';enabled='1';static_frames_ignored='14';bg_storm_clamps='3';big_rec='0';wifi_ui_off='1';pcie_qch_gated='1';pcie_gates='1';wifi_quiesced='400';wifi_auto_pm='0';bt_gated='1';bt_gates='1';bt_sleeps='50';abox_paused='1';abox_pauses='1';abox_resumes='0';abox_paused_ms='12000';mag_rate_ms='200';scope='p1593_idle_power_gate'}
Assert-P1593Power $p93
$p93bad=$p93.Clone();$p93bad.big_rec='5';$caught=$false;try{Assert-P1593Power $p93bad}catch{$caught=$true};if(!$caught){throw 'P1593 invalid big_rec accepted'}
$p93bad=$p93.Clone();$p93bad.wifi_ui_off='2';$caught=$false;try{Assert-P1593Power $p93bad}catch{$caught=$true};if(!$caught){throw 'P1593 invalid wifi_ui_off accepted'}
$p93bad=$p93.Clone();$p93bad.bt_gated='2';$caught=$false;try{Assert-P1593Power $p93bad}catch{$caught=$true};if(!$caught){throw 'P1593 invalid bt_gated accepted'}
'PASS P1593 host script idle hardware power gate, static-frame filter and daemon storm clamp assertions'

# P1594 static-screen ACPM bus DVFS, idle MFC gate and storm containment assertions
if($scriptText -notmatch "Read-Field 'p1594_revision'\) -ne '1594'"){throw 'missing P1594 exact revision'}
foreach($key in @('p1594_bus_stats','Assert-P1594Bus','p1594First','lastP1594')){if(!$scriptText.Contains($key)){throw "missing $key"}}
$p94=@{version='1';enabled='1';bus_scaled='1';int_khz='178000';disp_khz='200000';fsys0_khz='134000';cmu_int_khz='178000';cmu_disp_khz='200000';cmu_fsys0_khz='134000';bus_enters='2';bus_wakes='1';bus_ms='45000';bus_fault='0';mfc_pd_off='1';mfc_gates='1';mfc_wakes='0';big_floor_khz='598000';fg_sticky_saves='120';storm_lit_clamps='15';chg_saves='1';scope='p1594_static_bus_dvfs_and_mfc_gate'}
Assert-P1594Bus $p94
$p94bad=$p94.Clone();$p94bad.bus_fault='1';$caught=$false;try{Assert-P1594Bus $p94bad}catch{$caught=$true};if(!$caught){throw 'P1594 bus_fault accepted'}
$p94bad=$p94.Clone();$p94bad.bus_scaled='2';$caught=$false;try{Assert-P1594Bus $p94bad}catch{$caught=$true};if(!$caught){throw 'P1594 invalid bus_scaled accepted'}
$p94bad=$p94.Clone();$p94bad.mfc_pd_off='2';$caught=$false;try{Assert-P1594Bus $p94bad}catch{$caught=$true};if(!$caught){throw 'P1594 invalid mfc_pd_off accepted'}
$p94bad=$p94.Clone();$p94bad.big_floor_khz='500000';$caught=$false;try{Assert-P1594Bus $p94bad}catch{$caught=$true};if(!$caught){throw 'P1594 invalid big_floor_khz accepted'}
'PASS P1594 host script static-screen ACPM bus DVFS, MFC gate and storm containment assertions'

# P1595 non-interactive storm lock, MFC idle gate fix and conservative static-screen MIF DVFS assertions
if($scriptText -notmatch "Read-Field 'p1595_revision'\) -ne '1595'"){throw 'missing P1595 exact revision'}
foreach($key in @('p1595_mif_stats','Assert-P1595Mif','p1595First','lastP1595')){if(!$scriptText.Contains($key)){throw "missing $key"}}
$p95=@{version='1';enabled='1';mif_fvp_ready='1';mif_scaled='1';mif_khz='1014000';cmu_mif_pll_khz='2028000';cmu_ddrphy2x_khz='2028000';cmu_mif_mux='0';mif_enters='2';mif_wakes='1';mif_ms='45000';mif_fault='0';mif_fvp_err='0';mif_set_err='0';storm_park_locks='24';mfc_pd_off='1';mfc_gates='1';mfc_wakes='0';mfc_skip='0';scope='p1595_storm_lock_and_mif_dvfs'}
Assert-P1595Mif $p95
$p95fb=$p95.Clone();$p95fb.mif_fvp_ready='0';$p95fb.mif_scaled='0';$p95fb.mif_khz='1794000';$p95fb.mif_fault='1';Assert-P1595Mif $p95fb
$p95bad=$p95.Clone();$p95bad.mif_khz='421000';$caught=$false;try{Assert-P1595Mif $p95bad}catch{$caught=$true};if(!$caught){throw 'P1595 unqualified MIF OPP accepted'}
$p95bad=$p95.Clone();$p95bad.mif_scaled='2';$caught=$false;try{Assert-P1595Mif $p95bad}catch{$caught=$true};if(!$caught){throw 'P1595 invalid mif_scaled accepted'}
$p95bad=$p95.Clone();$p95bad.mfc_pd_off='2';$caught=$false;try{Assert-P1595Mif $p95bad}catch{$caught=$true};if(!$caught){throw 'P1595 invalid mfc_pd_off accepted'}
# P1596 MIF 676 MHz, high residency, 598 MHz storm cap and MFC idle QCH assertions
if($scriptText -notmatch "Read-Field 'p1596_revision'\) -ne '1596'"){throw 'missing P1596 exact revision'}
foreach($key in @('p1596_mif676_stats','Assert-P1596Mif676','p1596First','lastP1596')){if(!$scriptText.Contains($key)){throw "missing $key"}}
$p96=@{version='1';enabled='1';mif_target_khz='676000';mif_fvp_ready='1';mif_scaled='1';mif_khz='676000';cmu_mif_pll_khz='1352000';cmu_ddrphy2x_khz='1352000';cmu_mif_mux='0';mif_enters='4';mif_wakes='3';mif_ms='210000';mif_fault='0';ufs_quiet_skips='48';storm_vhot_mc='55000';storm_lit_cap_khz='598000';mfc_pd_off='1';mfc_gates='1';mfc_wakes='0';mfc_skip='0';mfc_dbg='40004';scope='p1596_mif676_residency_and_storm598'}
Assert-P1596Mif676 $p96
$p96mid=$p96.Clone();$p96mid.mif_khz='845000';Assert-P1596Mif676 $p96mid
$p96fb=$p96.Clone();$p96fb.mif_fvp_ready='0';$p96fb.mif_scaled='0';$p96fb.mif_khz='1794000';$p96fb.mif_fault='1';Assert-P1596Mif676 $p96fb
$p96bad=$p96.Clone();$p96bad.mif_khz='546000';$caught=$false;try{Assert-P1596Mif676 $p96bad}catch{$caught=$true};if(!$caught){throw 'P1596 unqualified MIF OPP 546000 accepted'}
$p96bad=$p96.Clone();$p96bad.mif_khz='421000';$caught=$false;try{Assert-P1596Mif676 $p96bad}catch{$caught=$true};if(!$caught){throw 'P1596 unqualified MIF OPP 421000 accepted'}
$p96bad=$p96.Clone();$p96bad.mif_target_khz='1014000';$caught=$false;try{Assert-P1596Mif676 $p96bad}catch{$caught=$true};if(!$caught){throw 'P1596 wrong mif_target_khz accepted'}
$p96bad=$p96.Clone();$p96bad.mif_scaled='2';$caught=$false;try{Assert-P1596Mif676 $p96bad}catch{$caught=$true};if(!$caught){throw 'P1596 invalid mif_scaled accepted'}
'PASS P1596 host script MIF 676 MHz, residency, storm 598 MHz and MFC idle gate assertions'
