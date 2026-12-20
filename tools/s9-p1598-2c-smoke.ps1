#requires -Version 5.1
# P1598 Userland 2C receipt-driven collector (derived from s9-p1597-ci29-smoke.ps1).
# Read-only smoke; locks live boot-args banner + epoch dynamically from CI receipt JSON.
[CmdletBinding()]
param(
 [ValidatePattern('^COM[0-9]+$')][string]$Port='COM125',
 [ValidateRange(20,700)][int]$Seconds=260,
 [switch]$DiagTrace,
 [string]$OutDir=(Join-Path $PWD ('p1598-2c-'+(Get-Date -Format yyyyMMdd-HHmmss))),
 [ValidateNotNullOrEmpty()][string]$ReceiptPath=(Join-Path $PSScriptRoot 'P1598-POSTER-TRACE-2C-BOOT-ONLY.json'),
 [ValidateNotNullOrEmpty()][string]$ReplayDir,
 [switch]$AllowLegacyReceiptForReplay
)
$ErrorActionPreference='Stop'
$script:ReadKeys=@('p1596_revision','p1596_mif676_stats','p1595_revision','p1595_mif_stats','p1594_revision','p1594_bus_stats','p1593_revision','p1593_power_stats','p1592_revision','p1592_thermal_stats','p1591_revision','p1591_charger_stats','p1590_revision','p1589_revision','p1589_cc_partition','p1588_revision','p1587_revision','p1587_cap','p1587_iobmd','p1586_revision','p1586_gpu_wait','p1585_revision','p1585_pmap_wc','p1585_reclaim_age','p1584_revision','p1584_ref','p1584_vm_entry','p1584_reclaim','p1584_medium_unmap','p1583_revision','p1583_iomd','p1583_reclaim','p1583_submit','p1582_revision','p1582_iobmd','p1582_job_lock','p1581_revision','p1581_small_unmap','p1580_revision','p1580_close_sizes','p1579_revision','p1579_handoff','p1578_revision','p1578_cc_stats','p1577_revision','p1577_cap','p1576_revision','p1576_map_stats','p1575_revision','p1575_hot_stats','p1574_revision','p1574_lifetime_stats','p1573_revision','p1573_bo_stats','p1573_close_stats','p1573_mfc_stats','p1572_revision','p1571_revision','p1571_gate_stats','p1570_revision','p1570_buck_stats','p1570_rate_stats','p1569_revision','p1569_rate_stats','p1569_wait_stats','p1568_revision','p1568_profile','p1568_span_stats','p1568_fast_stats','p1567_revision','p1567_profile','p1567_account_stats','p1567_wait_stats','p1566_revision','p1566_profile','p1566_bg_stats','p1566_wait_stats','p1565_revision','p1565_profile','p1565_window','p1565_attach_stats','p1564_revision','p1564_profile','p1564_switch','p1563_revision','p1563_profile','p1563_window','p12711_ro_stats','p1562_revision','p1562_profile','p1561_revision','p1561_profile','p1560_revision','p1560_profile','p1559_revision','p1559_profile','p1559_cc_battery','p1558_revision','p1558_profile','p1558_cc_reason','p1557_revision','p1557_profile','p1557_cc_handoff','p1557_cc_audit','p1556_revision','p1556_profile','p1556_input_stats','p152_ufs_latency_stats','p1528_ufs_wait0','p1534_floor_io','p1540_floor_timing','p1555_revision','p1555_profile','p1555_mag_stats','p1554_revision','p1554_profile','p127143_shub_rates','p1553_revision','p1553_profile','p1553_lifecycle_stats','p1552_revision','p1552_profile','p1552_source_stats','p1551_revision','p1551_input_stats','p1550_revision','p1550_profile','p1550_charger_stats','p1550_floor_stats','p1550_mali_stats','p1541_floor_auto_stats','p1537_adaptive_stats','p1549_revision','p1549_charger_stats','p1547_revision','p1547_profile','p1547_gpu_stats','p1547_shub_stats','p1546_revision','p1546_profile','p1546_policy_stats','p1546_gpu_auto_stats','p1530_temperature','p1273_boot_identity','p9_panel_stats','p1533_wifi_link','p1539_gpu_stats','p1542_gpu_stats','p12714_thermal_stats','p12714_pacing_stats','p152_startup_stats','p1533_floor_stats','p1231_ufs_stats','p1522_ufs_irq','p1522_gl_timing_stride','p12711_hash_policy','p127149_present_stats','p1540_acpm_stats','p127148_pd_stats','p127545_cmu','p127142_charger_stats','p127148_abox_stats','p127148_gpu_stats')
$script:ReadKeys+=@('p1596_trace_info','p1596_trace_block0','p1596_trace_block1','p6_usb_ticks','p6_usb_connected_ticks','p6_usb_overlap_ticks','p125_status')
$script:ReadKeys+=@(0..170|ForEach-Object {"p1596_trace_page$_"})
$script:ReadKeys+=@(0..15|ForEach-Object {"p1596_clock_page$_"})
$script:ReadKeys+=@(0..3|ForEach-Object {"p12712_backing$_"})
$script:ReadKeys+=@(0..15|ForEach-Object {"p1545_provenance$_"})
$script:ReadKeys+=@(0..7|ForEach-Object {"p1554_extent$_"})
$script:ReadKeys+=@(0..31|ForEach-Object {"p1554_caller$_"})
$script:ReadKeys+=@(0..3|ForEach-Object {"p1554_irq_history$_"})
$script:ReadKeys+=@(0..15|ForEach-Object {"p1555_vm$_"})
$script:ReadKeys+=@(0..31|ForEach-Object {"p1557_leaf$_"})
function Parse-Fields([string]$Value){
 $h=@{};foreach($m in [regex]::Matches($Value,'(?:^|\s)([a-zA-Z0-9_]+)=([^\s]+)')){
  $k=$m.Groups[1].Value;if($h.ContainsKey($k)){throw "duplicate field $k"};$h[$k]=$m.Groups[2].Value
 };return $h
}
function Get-BootXpc85([string[]]$Lines){
 # Host-only parsing. A launchd log is an observed failed lookup, NOT all retries.
 $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $anchors=[Collections.Generic.List[object]]::new()
 $cpu=[Collections.Generic.List[object]]::new()
 $events=[Collections.Generic.List[object]]::new()
 $epoch=[datetime]::new(1970,1,1)
 $culture=[Globalization.CultureInfo]::InvariantCulture
 $duplicates=0;$malformed=0;$guardRows=[Collections.Generic.List[object]]::new()
 foreach($line in $Lines){
  if($line -match '^p12753-guard: at=(\d+) mask=(\d+) big=(\d+) lit=(\d+) gpu=(\d+)'){
   $guardBoot=[double]$Matches[1]/26000000
   if($guardBoot -ge 14 -and $guardBoot -lt 45){$guardRows.Add([pscustomobject]@{boot=$guardBoot;mask=[int]$Matches[2];bigMc=[int]$Matches[3];littleMc=[int]$Matches[4];gpuMc=[int]$Matches[5]})}
  }
  if($line -match 'p1585-xpc-(clock|cpu):\s*(.*)$'){
   $kind=$Matches[1];$body=$Matches[2];$key=$kind+':'+$body
   if(!$seen.Add($key)){$duplicates++;continue}
   try{
    $h=Parse-Fields $body
    if($kind -eq 'clock'){
     $a=[double](Number $h 'at');$b=[double](Number $h 'before');$cb=[double](Number $h 'clock_begin');$ce=[double](Number $h 'clock_end');$end=[double](Number $h 'sample_end')
     $num=[double](Number $h 'numer');$den=[double](Number $h 'denom')
     if(!$num -or !$den -or $h.offset_sec -notmatch '^-?\d+$'){throw 'invalid clock scale'}
     $scale=$num/$den/1e9
     $sec=[double](Number $h 'wall_sec');$usec=Number $h 'wall_usec'
     $ok=$h.valid -eq '1' -and $sec -gt 0 -and $usec -lt 1000000 -and $b -le $a -and $a -le $cb -and $cb -le $ce -and $ce -le $end -and ($ce-$cb)*$scale -le .05
     $anchors.Add([pscustomobject]@{at=$a;before=$b;boot=$a*$scale;clock=($cb+$ce)/2*$scale;local=$sec+[double]$usec/1e6+[double]$h.offset_sec;offset=[int]$h.offset_sec;scale=$scale;ok=$ok;sampleEnd=$end*$scale;processes=[int](Number $h 'processes');names=[int](Number $h 'names');nameMiss=[int](Number $h 'name_miss');targets=[int](Number $h 'targets');truncated=([int](Number $h 'truncated') -ne 0)})
    }else{
     $cpu.Add([pscustomobject]@{at=[double](Number $h 'at');before=[double](Number $h 'before');pid=[int](Number $h 'pid');proc=$h.proc;identity=[string](Number $h 'identity');valid=($h.valid -eq '1');user=[double](Number $h 'user_ticks');system=[double](Number $h 'sys_ticks');msgValid=($h.msg_valid -eq '1');sent=[double](Number $h 'sent');recv=[double](Number $h 'recv');workValid=($h.work_valid -eq '1');faults=if($h.work_valid -eq '1'){Number $h 'faults'}else{$null};pageins=if($h.work_valid -eq '1'){Number $h 'pageins'}else{$null};cow=if($h.work_valid -eq '1'){Number $h 'cow'}else{$null};csw=if($h.work_valid -eq '1'){Number $h 'csw'}else{$null};machCalls=if($h.work_valid -eq '1'){Number $h 'mach_calls'}else{$null};unixCalls=if($h.work_valid -eq '1'){Number $h 'unix_calls'}else{$null}})
    }
   }catch{$malformed++}
   continue
  }
  if($line -match '^com\.apple\.xpc\.launchd\|(?<stamp>\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{1,6}) \((?<domain>[^)]+)\) <[^>]+>: failed lookup: name = (?<svc>[^,]+)(?:, flags = (?<flags>[^,]+))?, requestor = (?<proc>.+?)\[(?<pid>\d+)\], error = (?<err>\d+):.*$'){
   $m=$Matches
   if(!$seen.Add($line)){$duplicates++;continue}
   try{
    $d=[datetime]::ParseExact($m.stamp,'yyyy-MM-dd HH:mm:ss.FFFFFF',$culture,[Globalization.DateTimeStyles]::None)
    $events.Add([pscustomobject]@{stamp=$m.stamp;local=($d-$epoch).TotalSeconds;domain=$m.domain;service=$m.svc;flags=$m.flags;proc=$m.proc;pid=[int]$m.pid;error=[int]$m.err;boot=$null;classification='UNMAPPED';cpuIdentity=$null;cpuAt=$null})
   }catch{$malformed++}
  }elseif($line -match 'com\.apple\.xpc\.launchd.*failed lookup:'){$malformed++}
 }
 $ordered=@($anchors.ToArray()|Sort-Object at)
 $segments=[Collections.Generic.List[object]]::new()
 for($i=1;$i -lt $ordered.Count;$i++){
  $a=$ordered[$i-1];$b=$ordered[$i]
  # Clock changes, timezone changes, conflicting anchors, gaps: no interpolation.
  $dt=$b.clock-$a.clock;$dw=$b.local-$a.local
  if($a.ok -and $b.ok -and $a.offset -eq $b.offset -and $a.scale -eq $b.scale -and $dt -gt 0 -and $dt -le 8 -and $dw -gt 0 -and [math]::Abs($dw-$dt) -le .10 -and @($ordered|Where-Object at -eq $a.at).Count -eq 1 -and @($ordered|Where-Object at -eq $b.at).Count -eq 1){
   $segments.Add([pscustomobject]@{a=$a;b=$b})
  }
 }
 $intervals=[Collections.Generic.List[object]]::new()
 foreach($c in $cpu.ToArray()){
  $now=@($ordered|Where-Object {$_.at -eq $c.at -and $_.before -eq $c.before})
  $prev=@($ordered|Where-Object at -eq $c.before)
  if($now.Count -ne 1 -or $prev.Count -ne 1 -or $c.at -le $c.before -or !$c.valid -or $c.identity -eq '0' -or $now[0].scale -ne $prev[0].scale){continue}
  # Conflicting repeated CPU rows or duplicate PID identity are not a usable delta.
  if(@($cpu.ToArray()|Where-Object {$_.at -eq $c.at -and $_.pid -eq $c.pid}).Count -ne 1){continue}
  $a=$prev[0];$b=$now[0];$start=$a.boot;$end=$b.boot
  if($end -le 14 -or $start -ge 45 -or $end-$start -gt 8){continue}
  $intervals.Add([pscustomobject]@{pid=$c.pid;proc=$c.proc;identity=$c.identity;at=$c.at;start=$start;end=$end;sampleEnd=$b.sampleEnd;previousSampleEnd=$a.sampleEnd;fullWindow=($start -ge 14 -and $end -le 45);userSeconds=$c.user*$b.scale;systemSeconds=$c.system*$b.scale;msgValid=$c.msgValid;sent=$c.sent;recv=$c.recv;workValid=$c.workValid;faults=$c.faults;pageins=$c.pageins;cow=$c.cow;csw=$c.csw;machCalls=$c.machCalls;unixCalls=$c.unixCalls;lookupCount=0})
 }
 foreach($e in $events.ToArray()){
  $s=@($segments.ToArray()|Where-Object {$e.local -ge $_.a.local -and $e.local -le $_.b.local})
  if($s.Count -ne 1){continue}
  $a=$s[0].a;$b=$s[0].b
  $e.boot=$a.clock+($e.local-$a.local)/($b.local-$a.local)*($b.clock-$a.clock)
  # Conservative boundary margin, plus actual sample duration for CPU attribution.
  if([math]::Abs($e.boot-14) -le .12 -or [math]::Abs($e.boot-45) -le .12){$e.classification='WINDOW_BOUNDARY';continue}
  if($e.boot -lt 14 -or $e.boot -ge 45){$e.classification='OUTSIDE';continue}
  $e.classification='IN_WINDOW_UNMATCHED'
  $match=@($intervals.ToArray()|Where-Object {$_.pid -eq $e.pid -and $_.proc -ceq $e.proc -and $e.boot -gt $_.previousSampleEnd+.12 -and $e.boot -lt $_.end-.12})
  if($match.Count -eq 1){$e.classification='IN_WINDOW_CPU_INTERVAL';$e.cpuIdentity=$match[0].identity;$e.cpuAt=$match[0].at;$match[0].lookupCount++}
 }
 $in=@($events.ToArray()|Where-Object classification -like 'IN_WINDOW*')
 $pairs=@($in|Group-Object domain,proc,pid,service,error|ForEach-Object{
  $g=@($_.Group|Sort-Object boot);$first=$g[0];$last=$g[-1];$gap=$null
  for($i=1;$i -lt $g.Count;$i++){$v=$g[$i].boot-$g[$i-1].boot;if($null -eq $gap -or $v -lt $gap){$gap=$v}}
  [pscustomobject]@{domain=$first.domain;proc=$first.proc;pid=$first.pid;service=$first.service;error=$first.error;count=$g.Count;firstBoot=$first.boot;lastBoot=$last.boot;minGapSeconds=$gap;matchedCount=@($g|Where-Object classification -eq 'IN_WINDOW_CPU_INTERVAL').Count}
 }|Sort-Object count -Descending)
 $totals=@($intervals.ToArray()|Where-Object fullWindow|Group-Object proc,pid,identity|ForEach-Object{
  $g=@($_.Group);$f=$g[0]
  [pscustomobject]@{proc=$f.proc;pid=$f.pid;identity=$f.identity;intervals=$g.Count;coveredSeconds=($g|ForEach-Object {$_.end-$_.start}|Measure-Object -Sum).Sum;userSeconds=($g|Measure-Object userSeconds -Sum).Sum;systemSeconds=($g|Measure-Object systemSeconds -Sum).Sum;matchedLookups=($g|Measure-Object lookupCount -Sum).Sum}
 })
 $serviceTotals=@($in|Group-Object service|ForEach-Object{[pscustomobject]@{service=$_.Name;count=$_.Count;matchedCount=@($_.Group|Where-Object classification -eq 'IN_WINDOW_CPU_INTERVAL').Count}}|Sort-Object count -Descending)
 return [ordered]@{serviceTotals=$serviceTotals;scope='observed_failed_lookup_not_all_retries_or_cause';windowStart=14;windowEndExclusive=45;boundaryMarginSeconds=.12;coverage=if($segments.Count){'BRACKETED_PARTIAL_NOT_LOG_COMPLETENESS'}else{'NO_VALID_CLOCK_SEGMENT'};clockAnchors=$ordered;usableClockSegments=$segments.Count;duplicates=$duplicates;malformed=$malformed;allObserved=$events.Count;inWindow=$in.Count;unmapped=@($events.ToArray()|Where-Object classification -eq 'UNMAPPED').Count;boundary=@($events.ToArray()|Where-Object classification -eq 'WINDOW_BOUNDARY').Count;priority=@($pairs|Where-Object {$_.service -in @('com.apple.dmd.policy','com.apple.wifi.manager','com.apple.kvsd','com.apple.icloud.searchpartyd.ownersession','com.apple.icloud.searchpartyd.beaconmanager','com.apple.routined.registration','com.apple.icloud.searchpartyd.finderstatemanager','com.apple.icloud.searchpartyd.beaconmanager.simplebeacon','com.apple.system.libinfo.muser')});pairs=$pairs;cpuIntervals=$intervals.ToArray();cpuTotalsFullIntervalsOnly=$totals;thermalGuardEventsOnly=$guardRows.ToArray();events=$events.ToArray();unpairedCpuRows=$cpu.Count-$intervals.Count}
}

function Number($Map,[string]$Key){
 if(!$Map.ContainsKey($Key) -or $Map[$Key] -notmatch '^\d+$'){throw "missing/invalid numeric field $Key"}
 return [uint64]$Map[$Key]
}
function Require($Map,$Expected,[string]$Label){
 foreach($k in $Expected.Keys){if(!$Map.ContainsKey($k) -or [string]$Map[$k] -cne [string]$Expected[$k]){throw "$Label.$k expected $($Expected[$k]), got $($Map[$k])"}}
}
function Get-CoolStop($T,$Previous=$null){
 foreach($k in @('big','little','gpu','battery','age_ms','valid','state','sample')){[void](Number $T $k)}
 if($T.valid -ne '1' -or (Number $T 'age_ms') -gt 2000 -or !(Number $T 'sample')){return 'INVALID_OR_STALE_TMU'}
 if((Number $T 'big') -lt 1000 -or (Number $T 'little') -lt 1000 -or (Number $T 'gpu') -lt 1000 -or !(Number $T 'battery')){return 'INVALID_TEMPERATURE'}
 if((Number $T 'big') -ge 70000 -or (Number $T 'little') -ge 68000 -or (Number $T 'gpu') -ge 70000 -or (Number $T 'battery') -ge 42 -or (Number $T 'state') -ge 3){return 'THERMAL_LIMIT'}
 if($Previous -and (Number $T 'sample') -gt (Number $Previous 'sample')){
  # Device ticks are monotonic; compare the real elapsed sample interval
  # with a conservative 2C/s guard at the known S9 26MHz counter.
  $dt=[double]((Number $T 'sample')-(Number $Previous 'sample'))/26000000
  if($dt -ge 0.5 -and $dt -le 10){
   foreach($k in @('big','little','gpu')){if(([double]$T[$k]-[double]$Previous[$k])/$dt -ge 2000){return 'RAPID_RISE'}}
  }
 }
 return ''
}
$script:P1597Kernel=''
$script:P1597Installer=''
$script:P1597Package=''
$script:P1597Args=''
$script:P1598Epoch=[int64]-1
$script:P1598Profile=''
$script:P1598TraceContract=0
$script:P1598ProfilerSha256=''
$script:P1598ReceiptLoaded=$false
function Load-P1598Receipt([string]$Path,[switch]$AllowLegacy){
 $script:P1598ReceiptLoaded=$false
 $script:P1597Bound=$false
 if(!$Path -or !(Test-Path -LiteralPath $Path -PathType Leaf)){throw "P1598_RECEIPT_MISSING: $Path"}
 $r=Get-Content -LiteralPath $Path -Raw -Encoding UTF8|ConvertFrom-Json
 if($r -isnot [pscustomobject] -or ($r.version -isnot [int] -and $r.version -isnot [long]) -or $r.version -ne 1){throw 'P1598_RECEIPT_VERSION'}
 $profile=[string]$r.profile
 if($profile -ceq 'P1598_POSTER_TRACE_2C_FOLLOWUP_BOOT_ONLY' -and ($r.trace_contract -is [int] -or $r.trace_contract -is [long]) -and $r.trace_contract -eq 2){
  $traceContract=2
  if(
     [string]$r.boot_write_target -cne 'BOOT' -or
     $r.userdata_format_payload -isnot [bool] -or $r.userdata_format_payload -or
     $r.existing_system_required -isnot [bool] -or !$r.existing_system_required -or
     $r.companion_system_packaged -isnot [bool] -or $r.companion_system_packaged -or
     $r.crash_diagnostics -isnot [bool] -or $r.crash_diagnostics -or
     $r.bundled_ssh -isnot [bool] -or $r.bundled_ssh -or
     [string]$r.runtime -cne 'metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4'){
   throw 'P1598_RECEIPT_BOOT_ONLY_SCOPE'
  }
 }elseif($AllowLegacy -and $profile -ceq 'P1598_POSTER_TRACE_2C_BOOT_ONLY' -and !$r.PSObject.Properties['trace_contract']){
  $traceContract=1
 }else{
  throw 'P1598_RECEIPT_TRACE_CONTRACT: v2 receipt required (v1 only with explicit offline replay)'
 }
 foreach($f in @('kernel_commit','installer_commit','packaging_commit')){
  if([string]$r.$f -cnotmatch '^[0-9a-f]{40}$'){throw "P1598_RECEIPT_BAD_$($f.ToUpper())"}
 }
 if($null -eq $r.boot_epoch -or [string]$r.boot_epoch -cnotmatch '^[0-9]+$'){throw 'P1598_RECEIPT_BAD_BOOT_EPOCH'}
 if([string]::IsNullOrWhiteSpace([string]$r.boot_args)){throw 'P1598_RECEIPT_MISSING_BOOT_ARGS'}
 if([string]$r.profiler_dylib_path -cne '/redwood/lib/libhakios.profiler.dylib' -or [string]$r.profiler_dylib_type -cne 'regular' -or [string]$r.profiler_dylib_sha256 -cnotmatch '^[0-9a-f]{64}$'){
  throw 'P1598_RECEIPT_BAD_PROFILER_DYLIB_AUDIT'
 }
 $script:P1597Kernel=[string]$r.kernel_commit
 $script:P1597Installer=[string]$r.installer_commit
 $script:P1597Package=[string]$r.packaging_commit
 $script:P1597Args=[string]$r.boot_args
 $script:P1598Epoch=[int64]$r.boot_epoch
 $script:P1598Profile=$profile
 $script:P1598TraceContract=$traceContract
 $script:P1598ProfilerSha256=[string]$r.profiler_dylib_sha256
 $script:P1598ReceiptLoaded=$true
}
$script:P1597BootArgs=$null
$script:P1597SerialRemainder=''
$script:P1597Bound=$false
$script:P1597LastTmu=[uint64]0
$script:P1597PriorLifecycle=$null

function Record-P1597BootLine([string]$Line){
 if($Line -cmatch '^com\.apple\.xpc\.launchd\|[^\r\n]* <Notice>: boot-args = (?<args>[^\r\n]+)$'){
  if($null -ne $script:P1597BootArgs){throw 'P1597_MULTIPLE_BOOT_BANNERS'}
  $script:P1597BootArgs=$Matches.args
 }
}
function Observe-P1597Serial([string]$Chunk){
 $part=$script:P1597SerialRemainder+$Chunk
 $last=[Math]::Max($part.LastIndexOf([char]10),$part.LastIndexOf([char]13))
 if($last -ge 0){
  $complete=$part.Substring(0,$last+1)
  if($complete.Contains('boot-args = ')){foreach($line in ($complete -split '\r\n|[\r\n]')){Record-P1597BootLine $line}}
  $part=$part.Substring($last+1)
 }
 if($part.Length -gt 65536){throw 'P1597_SERIAL_LINE_UNBOUNDED'}
 $script:P1597SerialRemainder=$part
}
function Assert-P1597Boot([string]$Identity){
 if(!$script:P1598ReceiptLoaded){Load-P1598Receipt $ReceiptPath}
 $kshort=$script:P1597Kernel.Substring(0,8)
 $prefix='^debug=0x8 rd=md0 ufs_shared_pa=0x[0-9a-f]+ hakios_kver=2\.1\.13-scion-darwin22\.5-exynos9810-g'+$kshort+' loader_return_after=0 epoch='+$script:P1598Epoch+' '
 if(!$script:P1597BootArgs){throw 'P1598_BOOT_BANNER_MISSING: keep the launchd boot-args line in the serial capture'}
 if($script:P1597BootArgs -cnotmatch ($prefix+[regex]::Escape($script:P1597Args)+'$')){throw 'P1598_RECEIPT_BOOT_PROFILE_MISMATCH'}
 if($Identity -cnotmatch '^version=1 nonce=(?<nonce>[0-9a-f]{16})$' -or $Matches.nonce -eq '0000000000000000'){throw 'P1598_BOOT_NONCE_INVALID'}
 $script:P1597Bound=$true
 return @{profile=$script:P1598Profile;trace_contract=$script:P1598TraceContract;kernel=$script:P1597Kernel;installer=$script:P1597Installer;packaging=$script:P1597Package;epoch=$script:P1598Epoch;profiler_dylib_sha256=$script:P1598ProfilerSha256;nonce=$Matches.nonce;scope='matched_live_banner_and_receipt_epoch_not_boot_partition_hash'}
}
function Get-P1597Uint($G,[string]$Key){
 if(!$G.ContainsKey($Key) -or [string]$G[$Key] -cnotmatch '^(?:0|[1-9][0-9]{0,19})$'){throw "P1597 GPU malformed/missing $Key"}
 $value=[uint64]0
 if(![uint64]::TryParse([string]$G[$Key],[Globalization.NumberStyles]::None,[Globalization.CultureInfo]::InvariantCulture,[ref]$value)){throw "P1597 GPU out-of-range $Key"}
 return $value
}
function Assert-GpuObserved($G){
 if(!$script:P1597Bound){throw 'P1597_GPU_PROFILE_UNVERIFIED'}
 Require $G @{version=1;scope='physical_gate_first_job';fault=0;wake_failed=0} 'P1597 GPU'
 foreach($k in @('used','active','domain','safe','mode','auto','gates','jobs','off_ms','stop','limit','forced','elapsed_ms','remaining_ms')){[void](Get-P1597Uint $G $k)}
 foreach($k in @('used','active','domain','safe','auto','forced')){if((Get-P1597Uint $G $k) -gt 1){throw "P1597 GPU invalid state $k"}}
 $limit=Get-P1597Uint $G 'limit';$gates=Get-P1597Uint $G 'gates';$jobs=Get-P1597Uint $G 'jobs'
 $elapsed=Get-P1597Uint $G 'elapsed_ms';$remaining=Get-P1597Uint $G 'remaining_ms';$stop=Get-P1597Uint $G 'stop'
 if($stop -ge 4){throw "P1597 GPU unsafe stop=$stop"}
 if($limit -gt 256 -or $gates -gt $limit -or $jobs -gt $gates -or $elapsed -gt 3600000 -or $remaining -gt 3600000 -or (Get-P1597Uint $G 'off_ms') -gt $elapsed){throw 'P1597 GPU session budget/accounting invalid'}
 if($G.active -ceq '1'){
  Require $G @{used=1;mode=3;auto=0;forced=0;stop=0} 'P1597 active lease'
  if($limit -lt 1 -or $remaining -lt 1 -or $elapsed+$remaining -gt 3600000 -or $gates -ne ($jobs+1-[int]$G.domain)){throw 'P1597 GPU active lease identity/budget invalid'}
 }else{
  Require $G @{mode=2;auto=1;remaining_ms=0} 'P1597 inactive lease'
  if($G.used -ceq '0'){
   Require $G @{stop=0;gates=0;jobs=0;limit=0;forced=0;elapsed_ms=0;off_ms=0} 'P1597 pre-lease'
  }elseif($stop -lt 1 -or $limit -lt 1 -or $gates -ne ($jobs+[int]$G.forced)){
   throw 'P1597 GPU closed lease identity invalid'
  }
 }
 if($G.domain -eq '0' -and $G.safe -ne '0'){throw 'OFF GPU claims safe MMIO'}
 if($G.domain -eq '1' -and $G.safe -ne '1'){throw 'ON GPU unsafe'}
}
function Assert-GpuLifecycle($G){
 Require $G @{version=1;scope='closed_auto_leases';enabled=1;job_fail_boot=0;wake_fail_boot=0} 'P1597 automatic lifecycle'
 foreach($k in @('sessions','closed_ms','closed_gates','closed_off_ms','last_clean','stop','stop_mask','active','madvise_unlocked')){[void](Get-P1597Uint $G $k)}
 foreach($k in @('last_clean','active')){if((Get-P1597Uint $G $k) -gt 1){throw "P1597 GPU invalid lifecycle state $k"}}
 $session=Get-P1597Uint $G 'sessions';$closedMs=Get-P1597Uint $G 'closed_ms';$closedGates=Get-P1597Uint $G 'closed_gates';$closedOff=Get-P1597Uint $G 'closed_off_ms'
 $stop=Get-P1597Uint $G 'stop';$mask=Get-P1597Uint $G 'stop_mask'
 if($stop -ge 4){throw "P1597 GPU unsafe lifecycle stop=$stop"}
 if($mask -gt 63 -or ($stop -eq 3 -and $mask -eq 0) -or ($stop -ne 3 -and $mask -ne 0)){throw 'P1597 GPU lifecycle stop/mask invalid'}
 if($session -gt 24 -or $closedGates -gt 6144 -or $closedMs -gt 86400000 -or $closedOff -gt $closedMs -or [int]$G.active -gt $session){throw 'P1597 GPU cumulative budget/accounting invalid'}
 $closedSessions=$session-[int]$G.active
 if($closedGates -gt ($closedSessions*256) -or $closedMs -gt ($closedSessions*3600000)){throw 'P1597 GPU cumulative closed sessions invalid'}
 if($G.active -eq '1' -and ($stop -ne 0 -or ($session -gt 1 -and $G.last_clean -ne '1'))){throw 'P1597 GPU active/rearm lifecycle invalid'}
 if($session -eq 0){Require $G @{last_clean=0;stop=0;stop_mask=0;closed_ms=0;closed_gates=0;closed_off_ms=0} 'P1597 pre-lease lifecycle'}
 if($session -gt 0 -and $G.active -eq '0' -and $stop -lt 1){throw 'P1597 GPU closed lifecycle invalid'}
 if($script:P1597PriorLifecycle){
  foreach($k in @('sessions','closed_ms','closed_gates','closed_off_ms')){if((Get-P1597Uint $G $k) -lt (Get-P1597Uint $script:P1597PriorLifecycle $k)){throw "P1597 GPU lifecycle regressed $k"}}
 }
}
function Assert-P1597GpuPair($Lease,$Life,$Timing=$null){
 Assert-GpuObserved $Lease
 Assert-GpuLifecycle $Life
 if($Timing){
  $l=$Timing['p1547_gpu_stats'];$g=$Timing['p1539_gpu_stats']
  if(!$l -or !$g -or $l.name -cne 'p1547_gpu_stats' -or $g.name -cne 'p1539_gpu_stats' -or $g.sendMs -lt $l.receiveMs -or $g.receiveMs -lt $g.sendMs -or $l.receiveMs -lt $l.sendMs -or $g.receiveMs-$l.sendMs -ge 30000){throw 'P1597_GPU_LIFECYCLE_TIMING_UNPROVEN'}
 }
 # These are sequential mutex-protected OIDs, not an atomic cross-OID snapshot.
 # If a transition spans the pair, do not guess, retry or add serial requests.
 if($Lease.active -ne $Life.active -or $Lease.stop -ne $Life.stop -or [int]$Lease.used -ne [int]([int]$Life.sessions -gt 0)){throw 'P1597_GPU_LIFECYCLE_PAIR_TRANSITION'}
 $closedMs=Get-P1597Uint $Life 'closed_ms';$closedGates=Get-P1597Uint $Life 'closed_gates';$closedOff=Get-P1597Uint $Life 'closed_off_ms'
 $elapsed=Get-P1597Uint $Lease 'elapsed_ms';$remaining=Get-P1597Uint $Lease 'remaining_ms';$gates=Get-P1597Uint $Lease 'gates'
 $sessions=Get-P1597Uint $Life 'sessions'
 if($Lease.active -eq '1'){
  $planSeconds=[Math]::Min(3600,[Math]::Floor((86400000-$closedMs)/1000))
  $wantLimit=[Math]::Min(256,6144-$closedGates)
  if($planSeconds -lt 30 -or $wantLimit -lt 1 -or (Get-P1597Uint $Lease 'limit') -ne $wantLimit -or $elapsed+$remaining -lt ($planSeconds*1000-2) -or $elapsed+$remaining -gt ($planSeconds*1000)){
   throw 'P1597_GPU_ACTIVE_PLAN_MISMATCH'
  }
  if((Get-P1597Uint $Lease 'off_ms')+$closedOff -gt $elapsed+$closedMs -or $gates+$closedGates -gt 6144){throw 'P1597_GPU_ACTIVE_TOTAL_INVALID'}
 }elseif($sessions -gt 0){
  # A closed lease is already included in lifetime totals. Never add it again.
  if($closedMs -lt $elapsed -or $closedGates -lt $gates -or $closedOff -lt (Get-P1597Uint $Lease 'off_ms')){throw 'P1597_GPU_CLOSED_TOTAL_MISMATCH'}
 }
 if($script:P1597PriorLifecycle){
  $prevSessions=Get-P1597Uint $script:P1597PriorLifecycle 'sessions'
  # After an already-accounted inactive sample, a clean rearm does not add closed time again.
  if($prevSessions -gt 0 -and $sessions -gt $prevSessions -and ($script:P1597PriorLifecycle.active -eq '1' -or $sessions -gt ($prevSessions+1)) -and $closedMs -le (Get-P1597Uint $script:P1597PriorLifecycle 'closed_ms')){throw 'P1597_GPU_REARM_CLOSE_NOT_ACCOUNTED'}
 }
 $script:P1597PriorLifecycle=$Life
 if($Lease.active -eq '1'){
  if($sessions -eq 1){return 'ACTIVE_FIRST'}
  return 'ACTIVE_REARM_CLEAN_AT_SNAPSHOT'
 }
 if($sessions -eq 0){return 'PRE_LEASE'}
 return 'CLOSED_ALREADY_ACCOUNTED'
}
function Assert-P1597TmuMonotonic($Map){
 # Existing Get-CoolStop still runs first, with its original thresholds.
 $tick=Number $Map 'sample'
 if($tick -lt $script:P1597LastTmu){throw 'P1597_BOOT_TMU_TICKS_REGRESSED'}
 $script:P1597LastTmu=$tick
}
function Get-ReplayMap($Object){
 if(!$Object){throw 'P1597_REPLAY_MISSING_MAP'}
 $out=@{};foreach($p in $Object.PSObject.Properties){$out[$p.Name]=[string]$p.Value};return $out
}
function Invoke-P1597Replay([string]$Dir){
 # File reads only, no live serial or outputs, no claim of full hardware pass.
 $reportFile=Join-Path $Dir 'charger-protect.json'
 $serialFile=Join-Path $Dir 'serial.log'
 $obs=Get-Content -LiteralPath $reportFile -Raw | ConvertFrom-Json
 $readback=@{}
 $keyRx='^usb: (?:sysctl )?kern\.hakios\.(?<key>p1273_boot_identity|p1539_gpu_stats|p1547_gpu_stats|p1530_temperature|p1549_charger_stats|p1591_charger_stats) = (?<v>[^\r\n]+)$'
 $temps=0;$prev=$null
 foreach($line in [IO.File]::ReadLines((Get-Item -LiteralPath $serialFile -ErrorAction Stop).FullName)){
  Record-P1597BootLine $line
  if($line -cmatch '^usb: (?:sysctl )?kern\.hakios\.p1539_gpu_stats: error \(16\)$'){throw 'GPU_SNAPSHOT_BUSY: captured mandatory GPU reply refused'}
  if($line -cmatch $keyRx){
   $k=$Matches.key;$val=$Matches.v
   if(!$readback.ContainsKey($k)){$readback[$k]=New-Object 'System.Collections.Generic.List[string]'}
   $readback[$k].Add($val)
   if($k -ceq 'p1530_temperature'){
    $t=Parse-Fields $val;$stop=Get-CoolStop $t $prev;if($stop){throw $stop}
    if(!$prev -or $prev.sample -ne $t.sample){$temps++}
    Assert-P1597TmuMonotonic $t;$prev=$t
   }
   if($k -ceq 'p1549_charger_stats'){Assert-Charger (Parse-Fields $val)}
   if($k -ceq 'p1591_charger_stats'){Assert-P1591Charger (Parse-Fields $val)}
  }
 }
 foreach($k in @('p1273_boot_identity','p1539_gpu_stats','p1547_gpu_stats','p1530_temperature','p1549_charger_stats','p1591_charger_stats')){
  if(!$readback.ContainsKey($k) -or !$readback[$k].Count){throw "P1597_REPLAY_MISSING_RAW $k"}
 }
 $nonceSet=@($readback['p1273_boot_identity']|Select-Object -Unique)
 if($nonceSet.Count -ne 1 -or $nonceSet[0] -cne [string]$obs.boot){throw 'P1597_REPLAY_BOOT_NONCE_MISMATCH'}
 $provenance=Assert-P1597Boot $nonceSet[0]
 $fg='p1539_gpu_stats';$fl='p1547_gpu_stats'
 foreach($k in @($fg,$fl)){
  $old=Get-ReplayMap $obs.before.$k
  $seen=Parse-Fields $readback[$k][0]
  if($seen.Count -ne $old.Count){throw "P1597_REPLAY_RAW_REPORT_SCHEMA_MISMATCH $k"}
  Require $seen $old "P1597 replay raw/report $k"
 }
 $lease=Parse-Fields $readback[$fg][0];$life=Parse-Fields $readback[$fl][0]
 $phase=Assert-P1597GpuPair $lease $life
 foreach($val in $readback[$fg]){Assert-GpuObserved (Parse-Fields $val)}
 foreach($val in $readback[$fl]){Assert-GpuLifecycle (Parse-Fields $val)}
 $lastBoot=[double]$script:P1597LastTmu/26000000
 $scope=if($obs.status -notin @('OBSERVED_SHORT_SMOKE','OBSERVED_SHORT_SMOKE_BUCK_ONLY_NOT_CHARGING') -or !$obs.after.p1539_gpu_stats -or $lastBoot -lt 600){'REPLAY_PARTIAL_NOT_LIVE_PASS'}else{'REPLAY_WINDOW_PRESENT_NOT_LIVE_PASS'}
 [ordered]@{status=$scope;captureStatus=$obs.status;captureFailure=$obs.failure;pairTiming='CAPTURE_SNAPSHOT_ONLY';bootAgeLastSec=$lastBoot;distinctTmuTicks=$temps;phase=$phase;session_limit=$lease.limit;gates=$lease.gates;jobs=$lease.jobs;provenance=$provenance} | ConvertTo-Json -Depth 6 -Compress
}
function Assert-Charger($C){
 Require $C @{version=1;enabled=1;raise_writes=0;enable_writes=0} 'P1549 legacy manager accounting'
 foreach($k in @('seq','at','age_ms','epoch','valid','cc_valid','temp_valid','host','state','input_ma','charge_ma','rp_ma','cdp_preview','stable','guard','action','result','writes','verified','errors','kicks','downs','offs','flags','session','source','charging_s')){[void](Number $C $k)}
 if((Number $C 'seq') -eq 0 -or (Number $C 'seq') % 2 -ne 0 -or (Number $C 'at') -eq 0 -or (Number $C 'age_ms') -gt 15000){throw 'charger snapshot missing/stale'}
 if((Number $C 'errors') -ne 0 -or (Number $C 'state') -eq 11 -or ((Number $C 'flags') -band 48)){throw 'CHARGER_WDT_OR_LATCHED_FAULT'}
 if(((Number $C 'guard') -band 1024) -eq 0){throw 'legacy manager no-raise guard missing'}
 if((Number $C 'verified') -gt (Number $C 'writes') -or (Number $C 'verified') -ne ((Number $C 'kicks')+(Number $C 'downs')+(Number $C 'offs'))){throw 'charger accounting invalid'}
 if((Number $C 'action') -gt 4 -or (Number $C 'result') -gt 4){throw 'invalid charger transaction'}
 if((Number $C 'cdp_preview') -notin @(0,900)){throw 'invalid CDP preview'}
 if($C.cdp_preview -eq '900' -and ($C.bc -ne '82' -or $C.source -ne '2' -or $C.stable -ne '3' -or $C.host -ne '1' -or (Number $C 'epoch') -eq 0)){throw 'unqualified CDP preview'}
 if((Number $C 'offs') -ne 0 -or ((Number $C 'flags') -band 64)){
  # Only the exact P1570 owned buck state may continue observation.
  # All prior fault checks above remain mandatory; no command on a fault.
  if($C.offs -ne '1' -or $C.flags -notin @('64','68') -or $C.state -ne '8' -or $C.input_ma -ne '475' -or $C.charge_ma -ne '450' -or $C.bc -ne '82' -or $C.cc0 -ne '71' -or $C.cc1 -ne '08' -or $C.valid -ne '1' -or $C.cc_valid -ne '1' -or $C.temp_valid -ne '1' -or $C.host -ne '1' -or (Number $C 'epoch') -eq 0){throw 'CHARGER_PROTECTIVE_OFF'}
  $b=Read-Checked 'p1570_buck_stats'
  Assert-Buck $b
  $script:report.buckObserved=$true;$script:report.buckLatest=$b
 }
}
function Assert-Buck($B){
 Require $B @{version=1;streak=3;attempted=1;owned=1;retired=0;scope='nearfull_buck_only_not_pd_recovery'} 'P1570 buck containment'
 if((Number $B 'hard_gen') -eq 0 -or (Number $B 'kicks') -ge 18){throw 'BUCK_LEASE_INVALID_OR_EXHAUSTED'}
 # A preview or a previous kick does not prove charging or source grant.
}
function Assert-Input($I){
 Require $I @{version=1;enabled=1;scope='qualified_source_lease'} 'P1552 input'
 foreach($k in @('age_ms','guard','input_ma','stable','attempted','active','raised','rollback_attempted','rollback_verified','fault')){[void](Number $I $k)}
 foreach($k in @('attempted','active','raised','rollback_attempted','rollback_verified','fault')){
  if((Number $I $k) -gt 1){throw 'invalid input lifecycle flag'}
 }
 if($I.fault -ne '0'){throw 'INPUT_TRANSACTION_OR_ROLLBACK_FAULT: disconnect USB if safe'}
 if($I.rollback_verified -eq '1' -and ($I.rollback_attempted -ne '1' -or (Number $I 'input_ma') -gt 475 -or $I.active -ne '0')){throw 'invalid verified rollback'}
 if($I.active -eq '1'){
  Require $I @{attempted=1;raised=1;rollback_attempted=0;input_ma=900;guard=0} 'verified input lease'
  if((Number $I 'age_ms') -gt 1500){throw 'INPUT_MONITOR_STALE: disconnect USB if safe'}
 }
 if($I.raised -eq '1' -and $I.attempted -ne '1'){throw 'input raise accounting invalid'}
 if((Number $I 'stable') -gt 3){throw 'invalid source stability'}
}
function Assert-P1594Bus($B){
 Require $B @{version=1;enabled=1;scope='p1594_static_bus_dvfs_and_mfc_gate'} 'P1594 bus'
 if((Number $B 'bus_scaled') -gt 1){throw 'invalid P1594 bus_scaled state'}
 if((Number $B 'bus_fault') -ne 0){throw 'P1594 ACPM bus DVFS fault observed'}
 if((Number $B 'mfc_pd_off') -gt 1){throw 'invalid P1594 MFC gate state'}
 $bf=Number $B 'big_floor_khz'
 if($bf -lt 598000 -or $bf -gt 650000){throw 'invalid P1594 BIG idle floor'}
}
function Assert-P1593Power($P){
 Require $P @{version=1;enabled=1;scope='p1593_idle_power_gate'} 'P1593 power'
 if((Number $P 'big_rec') -gt 4){throw 'invalid P1593 BIG recommended cores'}
 if((Number $P 'wifi_ui_off') -gt 1 -or (Number $P 'pcie_qch_gated') -gt 1){throw 'invalid P1593 Wi-Fi/PCIe gate state'}
 if((Number $P 'bt_gated') -gt 1 -or (Number $P 'abox_paused') -gt 1){throw 'invalid P1593 BT/ABOX gate state'}
}
function Assert-P1595Mif($M){
 Require $M @{version=1;enabled=1;scope='p1595_storm_lock_and_mif_dvfs'} 'P1595 mif'
 if((Number $M 'mif_fvp_ready') -gt 1){throw 'invalid P1595 mif_fvp_ready state'}
 if((Number $M 'mif_scaled') -gt 1){throw 'invalid P1595 mif_scaled state'}
 if((Number $M 'mif_fault') -gt 1){throw 'invalid P1595 mif_fault state'}
 if((Number $M 'mfc_pd_off') -gt 1){throw 'invalid P1595 MFC gate state'}
 $mk=Number $M 'mif_khz'
 if(@(676000,845000,1014000,1352000,1539000,1794000) -notcontains $mk){throw "invalid P1595 MIF OPP $mk"}
}
function Assert-P1596Mif676($M){
 Require $M @{version=1;enabled=1;mif_target_khz=676000;storm_vhot_mc=55000;storm_lit_cap_khz=598000;scope='p1596_mif676_residency_and_storm598'} 'P1596 mif676'
 if((Number $M 'mif_fvp_ready') -gt 1){throw 'invalid P1596 mif_fvp_ready state'}
 if((Number $M 'mif_scaled') -gt 1){throw 'invalid P1596 mif_scaled state'}
 if((Number $M 'mif_fault') -gt 1){throw 'invalid P1596 mif_fault state'}
 if((Number $M 'mfc_pd_off') -gt 1){throw 'invalid P1596 MFC gate state'}
 if($null -eq $M['mfc_dbg']){throw 'missing P1596 mfc_dbg'}
 $null=Number $M 'ufs_quiet_skips'
 $mk=Number $M 'mif_khz'
 if(@(676000,845000,1014000,1352000,1539000,1794000) -notcontains $mk){throw "invalid P1596 MIF OPP $mk"}
}
function Assert-P1592Thermal($T){
 Require $T @{version=1;enabled=1;scope='p1592_idle_thermal_policy'} 'P1592 thermal'
 $lf=Number $T 'lit_floor_khz'
 if($lf -lt 598000 -or $lf -gt 1053000){throw 'invalid P1592 LITTLE idle floor'}
 if((Number $T 'big_rec') -gt 4){throw 'invalid P1592 BIG recommended cores'}
 if((Number $T 'therm_lvl') -gt 4){throw 'invalid P1592 thermal level'}
}
function Assert-P1591Charger($P){
 Require $P @{version=1;enabled=1;vsafe0v_fix=1;sink_pd19_wdt=1;scope='p1591_vsafe0v_cdp_input_lease'} 'P1591 charger'
 foreach($k in @('irq_block','input_ma','active','raised','rollback_verified','fault','guard','path')){[void](Number $P $k)}
 if($P.fault -ne '0'){throw 'P1591_CHARGER_FAULT: disconnect USB if safe'}
 if((Number $P 'path') -gt 3){throw 'invalid P1591 source path'}
 if($P.active -eq '1' -and ((Number $P 'input_ma') -ne 900 -or $P.raised -ne '1' -or (Number $P 'guard') -ne 0)){throw 'invalid active P1591 900mA lease'}
}
function Input-Observation($I){
 if($I.active -eq '1'){return 'INPUT_900_REGISTER_VERIFIED'}
 if($I.rollback_verified -eq '1'){return 'INPUT_LEASE_CLOSED_ROLLBACK_VERIFIED'}
 if($I.attempted -eq '1'){return 'INPUT_TRANSACTION_NOT_YET_VERIFIED'}
 if(((Number $I 'guard') -band 4) -ne 0){return 'BLOCKED_CC_NOT_COHERENT'}
 return 'INPUT_NOT_ADMITTED'
}
function Source-Observation($S){
 Require $S @{version=1;enabled=1;scope='raw_status_not_permission'} 'P1552 source'
 foreach($k in @('valid','match','path','id_valid','watching','cnfg12_valid','wired_ok')){[void](Number $S $k)}
 foreach($k in @('st1','sysmsg','bc','cc0','cc1','pd0','pd1','hw','fw','uic_mask','cc_mask','pd_mask','vdm_mask','cnfg12','int_ok','dtls00')){
  if(!$S.ContainsKey($k) -or $S[$k] -notmatch '^[0-9a-fA-F]{2}$'){throw "invalid raw source byte $k"}
 }
 if((Number $S 'path') -gt 3){throw 'invalid source path'}
 if($S.valid -ne '1'){return 'SOURCE_READ_UNAVAILABLE'}
 if($S.match -ne '1'){return 'SOURCE_SNAPSHOT_MISMATCH'}
 if($S.wired_ok -ne '1'){return 'WIRED_PHYSICAL_GUARD_BLOCKED'}
 if($S.path -eq '1'){return 'CDP_COHERENT_CLASS_NOT_PERMISSION'}
 if($S.path -eq '2'){return 'HIGH_RP_SDP_CLASS_NOT_PERMISSION'}
 if($S.path -eq '3'){return 'CDP_DRY_VBUS_CLASS'}
 return 'NO_COHERENT_SOURCE_PATH'
}
function Lifecycle-Observation($L){
 Require $L @{version=1;scope='raw_status_and_owned_latch'} 'P1553 lifecycle'
 foreach($k in @('seen','blocked','changes','hardreset_edges','por_edges','invalid','irq_identity','irq_block','irq_gen','irq_valid','irq_por','irq_hardreset','initial_por')){[void](Number $L $k)}
 foreach($k in @('sysmsg','pdmsg','irq_uic_or','irq_cc_or','irq_pd_or')){
  if(!$L.ContainsKey($k) -or $L[$k] -notmatch '^[0-9a-fA-F]{2}$'){throw "invalid lifecycle byte $k"}
 }
 if($L.blocked -eq '1' -or $L.irq_block -eq '1'){return 'SOURCE_LIFECYCLE_BLOCKED'}
 if($L.irq_identity -ne '1' -or $L.irq_valid -ne '1' -or !(Number $L 'irq_gen')){return 'IRQ_LATCH_COVERAGE_UNAVAILABLE'}
 return 'LATCH_OBSERVED_NOT_SOURCE_PERMISSION'
}
function Validate-Retained($M,[string]$Scope,[int]$Page){
 Require $M @{version=1;scope=$Scope;page=$Page} 'retained evidence'
 if(!$M.ContainsKey('rows')){throw 'missing retained rows'}
 if($Scope -eq 'latch_not_live_fault'){
  [void](Number $M 'observed')
  if($M.rows -ne '-'){foreach($row in $M.rows.Split(',')){if($row -notmatch '^\d+:\d+:\d+:[01]:[01]:[01]:\d+:[0-3]:[0-9a-fA-F]{6}:[0-9a-fA-F]{6}:[0-9a-fA-F]{8}$'){throw 'invalid IRQ record'}}}
 }elseif($Scope -eq 'vm_region_not_ownership'){
  if((Number $M 'count') -gt 32){throw 'VM record bound'}
  if($M.rows -ne '-'){
   $rows=@($M.rows.Split(','));if(!$M.ContainsKey('diag')){throw 'missing VM span diagnostics'}
   $diag=@($M.diag.Split(','));if($diag.Count -ne $rows.Count){throw 'VM diag count mismatch'}
   for($i=0;$i -lt $rows.Count;$i++){
    if($rows[$i] -notmatch '^\d+:\d+:[01]:\d+:[0-3](?::\d+){13}$' -or $diag[$i] -notmatch '^\d+(?::\d+){12}$'){throw 'invalid VM record'}
    $d=$diag[$i].Split(':');if($d[0] -ne $rows[$i].Split(':')[0] -or [uint64]$d[5] -gt 8 -or [uint64]$d[11] -gt 8){throw 'VM diag identity/budget'}
   }
  }
 }elseif($Scope -eq 'leaf_attrs_not_ownership'){
  $n=Number $M 'count';$pre=Number $M 'pre';$post=Number $M 'post'
  if((Number $M 'pre_rel') -gt 2 -or (Number $M 'post_rel') -gt 2){throw 'VM object relation invalid'}
  if($n -gt 32 -or $pre -gt 8 -or $post -gt 8){throw 'VM leaf bound'}
  $expected=[math]::Min(2,$pre)+[math]::Min(2,$post)
  if($Page -ge $n){if($M.sid -ne '0' -or $expected -ne 0){throw 'leaf page identity'}}
  elseif(!(Number $M 'sid') -or !(Number $M 'gen')){throw 'leaf page identity'}
  $rows=@();if($M.rows -ne '-'){$rows=@($M.rows.Split(','))}
  if(@($rows).Count -ne $expected){throw 'leaf row count'}
  $seen=@{};foreach($row in $rows){
   if($row -notmatch '^[01]:[01](?::\d+){13}$'){throw 'leaf row fields'}
   $d=$row.Split(':');$key=$d[0]+':'+$d[1];$limit=if($d[0] -eq '0'){$pre}else{$post}
   if($seen.ContainsKey($key) -or [int]$d[1] -ge [math]::Min(2,$limit) -or ![uint64]$d[3] -or [uint64]$d[7] -gt 7 -or [uint64]$d[8] -gt 7){throw 'leaf row identity/protection'}
   $seen[$key]=1
  }
 }elseif($Scope -eq 'extent_not_ownership'){
  if((Number $M 'count') -gt 32){throw 'extent bound'}
  if($M.rows -ne '-'){foreach($row in $M.rows.Split(',')){if($row -notmatch '^\d+:\d+:\d+:\d+:\d+:\d+:\d+:[01]$'){throw 'invalid extent record'}}}
 }else{
  if((Number $M 'count') -gt 32 -or (Number $M 'frames') -gt 3 -or (Number $M 'valid') -gt 1){throw 'caller bound'}
  if($M.rows -ne '-'){foreach($row in $M.rows.Split(',')){if($row -notmatch '^[A-Za-z0-9_.+-]{1,39}:[0-9a-fA-F]{1,8}$'){throw 'invalid caller record'}}}
 }
}
function Mag-Observation($M){
 Require $M @{version=1;scope='one_off_only_pilot'} 'P1555 MAG'
 foreach($k in @('used','admitted','restored','block','owned','fault','applied')){[void](Number $M $k)}
 if((Number $M 'used') -gt 1 -or (Number $M 'admitted') -gt 1 -or (Number $M 'restored') -gt 1){throw 'MAG ticket bound'}
 if((Number $M 'fault') -ne 0){throw 'MAG_RESTORE_OR_COMMAND_FAULT'}
 if($M.restored -eq '1'){return 'STOCK_RESTORE_ACK_OBSERVED'}
 if($M.admitted -eq '1'){return 'OFF_PILOT_ACK_OBSERVED'}
 if($M.used -eq '1'){return 'TICKET_WITHOUT_RATE_ACK'}
 return 'NO_OFF_PILOT_OBSERVED'
}
function Assert-Floor($F){
 foreach($k in @('state','mode','transition','dvfs_error','cur','reason','seq')){[void](Number $F $k)}
 if((Number $F 'state') -ge 6 -or (Number $F 'dvfs_error') -ne 0){throw 'FLOOR_RESTORE_OR_DVFS_FAULT'}
 if((Number $F 'mode') -gt 1){throw 'unexpected floor mode'}
 # A queued/active/restore pulse is not a failure or a sustained floor.
 if($F.state -eq '0' -and $F.mode -ne '0'){throw 'invalid idle floor'}
}
function Wifi-Coverage($A,$B=$null){
 if($A.on -ne '0' -or $A.linked -ne '0'){return 'NOT_ELIGIBLE_WIFI_ON'}
 if($B -and ($B.on -ne '0' -or $B.linked -ne '0' -or $B.epoch -ne $A.epoch)){return 'NOT_ELIGIBLE_WIFI_CHANGED'}
 return 'OFF_OBSERVED'
}
function Assert-VtAlignmentEvidence([string]$Tail){
 if($Tail -match 'p1573-vt-compare:[^\r\n]*\bmatch=0\b'){throw 'P1573_VT_ALIGNMENT_MISMATCH'}
 if($Tail -match 'p1574-vt-compare:[^\r\n]*\bmatch=0\b'){throw 'P1574_VT_CAPABILITY_MISMATCH'}
}
function Read-Chunk{
 if(!$script:sp -or !$script:sp.IsOpen){throw 'SERIAL_DISCONNECTED'}
 $t=$script:sp.ReadExisting()
 if($t.Length){
  $script:log.Write($t);$script:tail+=$t
  $script:report.rxChars+=$t.Length
  if($script:tail -match 'p1551-input: rollback[^\r\n]*\bfault=1\b'){throw 'INPUT_TRANSACTION_OR_ROLLBACK_FAULT: disconnect USB if safe'}
  if($script:tail -match 'p12714-thermal: critical stop reason=[1-9][0-9]*\b|p127141-thermal:[^\r\n]*\bstop=1\b|(?i)\bpanic\('){throw 'DEVICE_THERMAL_STOP_OR_PANIC'}
  Assert-VtAlignmentEvidence $script:tail
  Observe-P1597Serial $t
  if($script:tail.Length -gt 32768){$script:tail=$script:tail.Substring($script:tail.Length-16384)}
 };return $t
}
# Preserve the P1545 receive/drain interval before the first command.
# Do not use a dummy command, serial flush/discard, or DTR/RTS toggles.
function Receive-Startup{
 $c=[Diagnostics.Stopwatch]::StartNew()
 # High RX at connection is evidence of backlog, not a live safety grant.
 # Retain every byte; limit extra pre-read drain to 1s, never retry a timed-out read.
 $low=0
 while($c.ElapsedMilliseconds -lt 1500){
  $chunk=Read-Chunk
  if($chunk.Length -lt 4096){$low++}else{$low=0}
  if($c.ElapsedMilliseconds -ge 500 -and $low -ge 3){break}
  Start-Sleep -Milliseconds 30
 }
 $script:report.startupDrainMs=$c.ElapsedMilliseconds
 $script:report.startupRxChars=$script:report.rxChars
}
function New-ReadCommand([string]$Name,[bool]$First){
 # hakios.usb_acm.h: 128-byte line (127 usable), DEL/backspace removes
 # one pending character; overflow does not prevent editing. Never submit
 # an unknown buffered command by sending a standalone CR/LF.
 $prefix=if($First){([string][char]127)*128}else{''}
 return ($prefix+"sysctl kern.hakios.$Name"+[char]10)
}
function Read-Field([string]$Name){
 if($Name -notin $script:ReadKeys){throw "read not allowed: $Name"}
 if($script:clock.ElapsedMilliseconds -ge 1000*($Seconds+10)){throw 'SMOKE_TIME_LIMIT'}
 [void](Read-Chunk)
 $first=$script:report.readCommands -eq 0
 $timeout=if($first){5000}else{2000}
 $rx0=$script:report.rxChars
 $script:report.lastRequest=@{name=$Name;atMs=$script:clock.ElapsedMilliseconds;timeoutMs=$timeout;rxBefore=$rx0}
 $script:report.readCommands++
 $script:report.consoleClearBytes=if($first){128}else{$script:report.consoleClearBytes}
 $script:report.lastRequest.sendMs=$script:clock.ElapsedMilliseconds
 $script:sp.Write((New-ReadCommand $Name $first))
 $prefix='usb:[ \t]+(?:sysctl[ \t]+)?kern\.hakios\.'+[regex]::Escape($Name)
 $buf='';$clock=[Diagnostics.Stopwatch]::StartNew()
 do{
  $buf+=Read-Chunk
  # A complete refusal from this OID means the mandatory guard is unknown.
  if($Name -ceq 'p1539_gpu_stats' -and $buf -cmatch '(?m)^usb:[ \t]+(?:sysctl[ \t]+)?kern\.hakios\.p1539_gpu_stats:[ \t]*error \(16\)[ \t]*[\r\n]'){
   $script:report.gpuSnapshot=@{status='GPU_SNAPSHOT_BUSY';fault=$null;wake_failed=$null;sendMs=$script:report.lastRequest.sendMs;receiveMs=$script:clock.ElapsedMilliseconds}
   throw 'GPU_SNAPSHOT_BUSY: required p1539_gpu_stats refused: error (16)'
  }
  $m=[regex]::Match($buf,$prefix+'\s*=\s*([^\r\n]+)[\r\n]');if($m.Success){$script:report.lastRequest.receiveMs=$script:clock.ElapsedMilliseconds;return $m.Groups[1].Value.Trim()}
  $m=[regex]::Match($buf,$prefix+':\s*([^\r\n]+)[\r\n]');if($m.Success){throw "$Name refused: $($m.Groups[1].Value)"}
  Start-Sleep -Milliseconds 30
 }while($clock.ElapsedMilliseconds -lt $timeout -and $script:clock.ElapsedMilliseconds -lt 1000*($Seconds+10))
 $script:report.lastRequest.rxDelta=$script:report.rxChars-$rx0
 $script:report.lastRequest.waitedMs=$clock.ElapsedMilliseconds
 $script:report.transportHint=if($script:report.rxChars -eq 0){'NO_SERIAL_RX'}elseif($script:report.lastRequest.rxDelta -eq 0){'NO_RX_AFTER_REQUEST'}else{'RX_WITHOUT_MATCHED_REPLY'}
 throw "$Name read timeout ($($script:report.transportHint)); no retry"
}
function Read-Map([string]$Name,[switch]$BurstOnly){
 $v=Parse-Fields (Read-Field $Name)
 if($Name -ceq 'p1596_mif676_stats' -and !$BurstOnly){
  $r=$script:report.lastRequest
  $script:report.mifReadings+=@(@{sendMs=$r.sendMs;receiveMs=$r.receiveMs;mif_ms=$v.mif_ms})
 }
 return $v
}
function Read-Temperature($Previous=$null){
 $t=Read-Map 'p1530_temperature'
 $script:report.temperatures+=@(@{elapsedMs=$script:clock.ElapsedMilliseconds;sendMs=$script:report.lastRequest.sendMs;receiveMs=$script:report.lastRequest.receiveMs;values=$t})
 $stop=Get-CoolStop $t $Previous
 if($stop){throw $stop}
 Assert-P1597TmuMonotonic $t
 return $t
}
function Read-Checked([string]$Name){
 # Every extra snapshot is bracketed by temperature checks. No retries on
 # serial failure, and no further commands once a guard has stopped us.
 $script:lastTemp=Read-Temperature $script:lastTemp
 return (Read-Map $Name)
}
function Read-DiagTraceBurst {
 if(!$DiagTrace){return}
 # Legacy P1596 safety path: no diagnostic requests while hot or in 300-470s guard reserve.
 $script:lastTemp=Read-Temperature $script:lastTemp
 $bootSec=[double](Number $script:lastTemp 'sample')/26000000
 if($bootSec -ge 300 -and $bootSec -lt 470){return}
 $before=Read-Map 'p1596_trace_info'
 if($before.v -ne '1' -or $before.capacity -ne '512' -or $before.pages -ne '171' -or !$before.ContainsKey('next') -or !$before.ContainsKey('clock_next')){throw 'P1596_DIAG_TRACE_SCHEMA_MISMATCH'}
 $next=[long](Number $before 'next');$clockNext=[long](Number $before 'clock_next')
 if($next -lt 1 -or $clockNext -lt 1){throw 'P1596_DIAG_TRACE_HEAD_INVALID'}
 $previous=$script:diagTraceNext;$clockPrevious=$script:diagClockNext
 if($null -ne $previous -and $next -lt $previous){throw 'P1596_DIAG_TRACE_HEAD_REGRESSION'}
 if($null -ne $clockPrevious -and $clockNext -lt $clockPrevious){throw 'P1596_DIAG_CLOCK_HEAD_REGRESSION'}
 $growth=if($null -eq $previous){36L}else{[Math]::Max(0L,$next-$previous)}
 $clockGrowth=if($null -eq $clockPrevious){16L}else{[Math]::Max(0L,$clockNext-$clockPrevious)}
 # Newest-first pages are relative to a moving head; keep seq and detect races offline.
 $pageCount=if($growth -eq 0){0}else{[int][Math]::Min(12,[Math]::Ceiling(([double]$growth+3)/3))}
 $clockCount=if($clockGrowth -eq 0){0}else{[int][Math]::Min(8,[Math]::Ceiling(([double]$clockGrowth+2)/2))}
 $batch=[ordered]@{atMs=$script:clock.ElapsedMilliseconds;before=$before;pages=@();clocks=@();
  traceGrowth=$growth;clockGrowth=$clockGrowth;tracePagesRequested=$pageCount;
  clockPagesRequested=$clockCount;skippedUnchangedClock=($clockCount -eq 0);
  incompleteTrace=(($growth -gt 36) -or ($null -eq $previous -and $next-[long](Number $before 'oldest') -gt 36));
  incompleteClock=(($clockGrowth -gt 16) -or ($null -eq $clockPrevious -and [Math]::Min([long](Number $before 'clock_capacity'),$clockNext-1L) -gt 16))}
 for($i=0;$i -lt $pageCount;$i++){
  if($i -gt 0 -and $i%4 -eq 0){$script:lastTemp=Read-Temperature $script:lastTemp}
  $key="p1596_trace_page$i"
  $line=Read-Map $key
  if(!$line -or $line.v -ne '1' -or $line.page -ne [string]$i -or !$line.ContainsKey('head') -or !$line.ContainsKey('rows')){throw "P1596_DIAG_TRACE_PAGE_INVALID $key"}
  $batch.pages+=@(@{page=$i;head=$line.head;rows=$line.rows})
 }
 for($i=0;$i -lt $clockCount;$i++){
  if($i -gt 0 -and $i%4 -eq 0){$script:lastTemp=Read-Temperature $script:lastTemp}
  $key="p1596_clock_page$i"
  $line=Read-Map $key
  if(!$line -or $line.v -ne '1' -or $line.page -ne [string]$i -or !$line.ContainsKey('rows')){throw "P1596_DIAG_CLOCK_PAGE_INVALID $key"}
  $batch.clocks+=@(@{page=$i;head=$line.head;rows=$line.rows})
 }
 # Existing, read-only counters; no timer arm and no generic scheduler hooks.
 if($bootSec -ge $script:diagTimerNext){
  $script:lastTemp=Read-Temperature $script:lastTemp
  $batch.timer=[ordered]@{
   usbTicks=Read-Field 'p6_usb_ticks'
   connectedTicks=Read-Field 'p6_usb_connected_ticks'
   overlapTicks=Read-Field 'p6_usb_overlap_ticks'
   p125Status=Read-Map 'p125_status'
  }
  $script:diagTimerNext=$bootSec+60.0
 }
 $batch.mif=Read-Map 'p1596_mif676_stats' -BurstOnly
 $batch.bus=Read-Map 'p1594_bus_stats'
 $batch.temp=$script:lastTemp
 $batch.block0=Read-Map 'p1596_trace_block0'
 $batch.block1=Read-Map 'p1596_trace_block1'
 $batch.after=Read-Map 'p1596_trace_info'
 $script:diagTraceNext=$next
 $script:diagClockNext=$clockNext
 $script:report.diagTrace.batches+=@($batch)
}
function Read-CriticalWatch{
 # Temperature first before every mandatory read, stop immediately on
 # any observed fault. No optional requests in the late/hot reserve.
 $ch=Read-Checked 'p1549_charger_stats';$script:report.lastCharger=$ch;Assert-Charger $ch
 $input=Read-Checked 'p1551_input_stats';$script:report.lastInput=$input;Assert-Input $input;$p91=Read-Map 'p1591_charger_stats';if($p91){$script:report.lastP1591=$p91;Assert-P1591Charger $p91};$p92=Read-Map 'p1592_thermal_stats';if($p92){$script:report.lastP1592=$p92;Assert-P1592Thermal $p92};$p93=Read-Map 'p1593_power_stats';if($p93){$script:report.lastP1593=$p93;Assert-P1593Power $p93};$p94=Read-Map 'p1594_bus_stats';if($p94){$script:report.lastP1594=$p94;Assert-P1594Bus $p94};$p95=Read-Map 'p1595_mif_stats';if($p95){$script:report.lastP1595=$p95;Assert-P1595Mif $p95};$p96=Read-Map 'p1596_mif676_stats';if($p96){$script:report.lastP1596=$p96;Assert-P1596Mif676 $p96}
 $gpu=Read-Checked 'p1539_gpu_stats';Assert-GpuObserved $gpu
 $script:report.criticalWatchSamples=1+[int]$script:report.criticalWatchSamples
}
function Read-OptionalMap([string]$Name){
 try{return (Read-Checked $Name)}catch{
  # Only a matched EBUSY reply permits omission. Transport timeout,
  # thermal stop, missing sysctl or malformed data still stops commands.
  if($_.Exception.Message -match ('^'+[regex]::Escape($Name)+' refused:.*(EBUSY|busy|\(16\))')){
   $script:report.optionalMisses+=@($Name);return $null
  }
  throw
 }
}
function Convert-RawCcSummary([string]$Line){
 if($Line -match 'p1558-cc-controls: request=(\d+) ccctrl1=(-?\d+) ccctrl2=(-?\d+) ccctrl3=(-?\d+) scope=diagnostic_not_permission'){
  return @{request=[int]$Matches[1];ccctrl1=[int]$Matches[2];ccctrl2=[int]$Matches[3];ccctrl3=[int]$Matches[4];scope='raw_transaction_not_permission'}
 }
 return $null
}
function Assert-PosterCap87($Map){
 Require $Map @{version=1;enabled=1;scope='lower_only_poster_trial_not_physical_rate'} 'P1587 poster cap'
 $ms=Number $Map 'uptime_ms'
 $want=if($ms -ge 325000 -and $ms -lt 470000){741000}else{0}
 Require $Map @{active=[int]($want -ne 0);big_cap=$want} 'P1587 cap window'
 if($want -ne 0 -and ((Number $Map 'big_effective') -eq 0 -or (Number $Map 'big_effective') -gt $want)){throw 'P1587 effective BIG cap missing'}
}
function Get-ObservationSeconds([uint64]$DeviceTicks,[int]$ElapsedMs,[int]$Requested,[bool]$Explicit){
 # TMU uses the platform's 26 MHz monotonic clock (same as floor rows).
 # Default spans the prior 414s failure plus margin. Explicit -Seconds
 # remains an override; never raise any thermal thresholds.
 if($Explicit){return $Requested}
 $bootAge=[double]$DeviceTicks/26000000
 return [int][Math]::Min(480,[Math]::Max($Requested,[Math]::Ceiling(480-$bootAge+$ElapsedMs/1000.0)))
}
$script:explicitSeconds=$PSBoundParameters.ContainsKey('Seconds')
function Invoke-Smoke{
  if([string]::IsNullOrWhiteSpace($OutDir)){throw 'P1597_OUTDIR_REQUIRED'}
  if(Test-Path -LiteralPath $OutDir){throw 'P1597_OUTDIR_ALREADY_EXISTS: choose a new directory; old logs are not overwritten'}
  New-Item -ItemType Directory -Path $OutDir -ErrorAction Stop|Out-Null
 $script:sp=$null;$script:log=$null;$script:tail='';$script:lastTemp=$null
 $script:report=[ordered]@{status='INCOMPLETE';trace_contract=$script:P1598TraceContract;scope='read_only_p1597_ci29_short_smoke_not_rollover_or_watts';optionalMisses=@();mifReadings=@();provenance=@();irqHistory=@();extent=@();callers=@();vm=@();leaves=@();wifiCoverage='NOT_OBSERVED';temperatures=@();samples=@();before=@{};after=@{};hostWrites=0;navigation=0;readCommands=0;consoleClearBytes=0;rxChars=0;startupRxChars=0;lastRequest=$null;transportHint='NOT_CLASSIFIED'}
 $script:report.jobAudit87='NOT_SUPPLIED'
 try{
  $audit87=Join-Path $PSScriptRoot 'P1590-JOB-AUDIT.txt'
  if(Test-Path -LiteralPath $audit87 -PathType Leaf){
   $dst87=Join-Path $OutDir 'P1590-JOB-AUDIT.txt'
   if([IO.Path]::GetFullPath($audit87) -ne [IO.Path]::GetFullPath($dst87)){Copy-Item -LiteralPath $audit87 -Destination $dst87 -Force}
   $script:report.jobAudit87=@{scope='HOST_FILE_NOT_LIVE_DOMAIN';sha256=(Get-FileHash -LiteralPath $dst87 -Algorithm SHA256).Hash;file='P1590-JOB-AUDIT.txt'}
  }
 }catch{$script:report.jobAudit87='COPY_FAILED'}
 $script:clock=[Diagnostics.Stopwatch]::StartNew()
 try{
   $rawStream=[IO.FileStream]::new((Join-Path $OutDir 'serial.log'),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
   $script:log=[IO.StreamWriter]::new($rawStream,[Text.UTF8Encoding]::new($false));$script:log.AutoFlush=$true
  $script:sp=[IO.Ports.SerialPort]::new($Port,115200,[IO.Ports.Parity]::None,8,[IO.Ports.StopBits]::One)
  $script:sp.Encoding=[Text.Encoding]::UTF8;$script:sp.WriteTimeout=1000;$script:sp.Open()
  Receive-Startup
  $script:lastTemp=Read-Temperature
  $script:report.bootAgeFirstSec=[double](Number $script:lastTemp 'sample')/26000000
  $Seconds=Get-ObservationSeconds (Number $script:lastTemp 'sample') $script:clock.ElapsedMilliseconds $Seconds $script:explicitSeconds
  $script:report.observationSeconds=$Seconds
  $script:report.targetBootAgeSec=470
  if((Read-Field 'p1591_revision') -ne '1591'){throw 'P1591 exact kernel revision not active'}
  $script:report.p1591First=Read-Checked 'p1591_charger_stats';Assert-P1591Charger $script:report.p1591First
  if((Read-Field 'p1592_revision') -ne '1592'){throw 'P1592 exact kernel revision not active'}
  $script:report.p1592First=Read-Checked 'p1592_thermal_stats';Assert-P1592Thermal $script:report.p1592First
  if((Read-Field 'p1593_revision') -ne '1593'){throw 'P1593 exact kernel revision not active'}
  $script:report.p1593First=Read-Checked 'p1593_power_stats';Assert-P1593Power $script:report.p1593First
  if((Read-Field 'p1594_revision') -ne '1594'){throw 'P1594 exact kernel revision not active'}
  $script:report.p1594First=Read-Checked 'p1594_bus_stats';Assert-P1594Bus $script:report.p1594First
  if((Read-Field 'p1596_revision') -ne '1596'){throw 'P1596 exact kernel revision not active'}
  $script:report.p1596First=Read-Checked 'p1596_mif676_stats';Assert-P1596Mif676 $script:report.p1596First
  if($DiagTrace){
   $info=Read-Checked 'p1596_trace_info'
   if($info.v -ne '1' -or $info.capacity -ne '512'){throw 'P1596_DIAG_TRACE_SCHEMA_MISMATCH'}
   $script:report.diagTrace=[ordered]@{schema=1;mode='read_only';batches=@();first=$info}
  }
  if((Read-Field 'p1595_revision') -ne '1595'){throw 'P1595 exact kernel revision not active'}
  $script:report.p1595First=Read-Checked 'p1595_mif_stats';Assert-P1595Mif $script:report.p1595First
  if((Read-Field 'p1590_revision') -ne '1590'){throw 'P1590 exact kernel revision not active'}
  if((Read-Field 'p1589_revision') -ne '1589'){throw 'P1589 exact kernel revision not active'}
  if((Read-Field 'p1588_revision') -ne '1588'){throw 'P1588 exact kernel revision not active'}
  if((Read-Field 'p1587_revision') -ne '1587'){throw 'P1587 exact kernel revision not active'}
  if((Read-Field 'p1586_revision') -ne '1586'){throw 'P1586 exact kernel revision not active'}
  if((Read-Field 'p1585_revision') -ne '1585'){throw 'P1585 exact kernel revision not active'}
   if((Read-Field 'p1584_revision') -ne '1584'){throw 'P1584 exact kernel revision not active'}
   if((Read-Field 'p1583_revision') -ne '1583'){throw 'P1583 exact kernel revision not active'}
   if((Read-Field 'p1582_revision') -ne '1582'){throw 'P1582 exact kernel revision not active'}
   if((Read-Field 'p1581_revision') -ne '1581'){throw 'P1581 exact kernel revision not active'}
   if((Read-Field 'p1580_revision') -ne '1580'){throw 'P1580 exact kernel revision not active'}
   if((Read-Field 'p1579_revision') -ne '1579'){throw 'P1579 exact kernel revision not active'}
   if((Read-Field 'p1578_revision') -ne '1578'){throw 'P1578 exact kernel revision not active'}
   if((Read-Field 'p1577_revision') -ne '1577'){throw 'P1577 exact kernel revision not active'}
  if((Read-Field 'p1576_revision') -ne '1576'){throw 'P1576 exact kernel revision not active'}
  if((Read-Field 'p1575_revision') -ne '1575'){throw 'P1575 exact kernel revision not active'}
  if((Read-Field 'p1574_revision') -ne '1574'){throw 'P1574 exact kernel revision not active'}
  if((Read-Field 'p1573_revision') -ne '1573'){throw 'P1573 exact kernel revision not active'}
  if((Read-Field 'p1572_revision') -ne '1572'){throw 'P1572 exact kernel revision not active'}
  if((Read-Field 'p1571_revision') -ne '1571'){throw 'P1571 exact kernel revision not active'}
  if((Read-Field 'p1570_revision') -ne '1570'){throw 'P1570 exact kernel revision not active'}
  if((Read-Field 'p1569_revision') -ne '1569'){throw 'P1569 exact kernel revision not active'}
  if((Read-Field 'p1568_revision') -ne '1568' -or (Read-Field 'p1568_profile') -ne '1'){throw 'P1568 c68=1 Charger Protect profile not active'}
  $script:report.windowFirst=Read-Checked 'p1563_window'
  $script:report.dualWindowFirst=Read-Checked 'p1565_window'
  $script:report.p1577CapFirst=Read-Checked 'p1577_cap'
  Require $script:report.p1577CapFirst @{version=1;enabled=1;scope='lower_only_existing_opp'} 'P1577 reactivation cap'
  $script:report.attachStatsFirst=Read-OptionalMap 'p1565_attach_stats'
   $script:report.p1579Handoff=Read-Checked 'p1579_handoff'
    Require $script:report.p1579Handoff @{version=1;scope='existing_raw_not_bootloader_or_attach'} 'P1579 early handoff evidence'
    $script:report.p1589CcFirst=Read-Checked 'p1589_cc_partition'
    Require $script:report.p1589CcFirst @{version=1;scope='existing_raw_cc_class_not_attach_permission'} 'P1589 CC partition'
    $script:report.p1578CcFirst=Read-Checked 'p1578_cc_stats'
   Require $script:report.p1578CcFirst @{version=1;scope='raw_samples_not_attach_permission'} 'P1578 independent CC evidence'
  $script:report.bgFirst=Read-OptionalMap 'p1566_bg_stats'
  $script:report.waitFirst=Read-OptionalMap 'p1566_wait_stats'
  $script:report.accountFirst=Read-OptionalMap 'p1567_account_stats'
  $script:report.waitKindsFirst=Read-OptionalMap 'p1567_wait_stats'
    $script:report.spanFirst=Read-OptionalMap 'p1568_span_stats'
    $script:report.fastFirst=Read-OptionalMap 'p1568_fast_stats'
    $script:report.rateFirst=Read-OptionalMap 'p1569_rate_stats'
    $script:report.rateCompareFirst=Read-OptionalMap 'p1570_rate_stats'
    $script:report.gateDetailFirst=Read-OptionalMap 'p1571_gate_stats'
    $script:report.boFirst=Read-OptionalMap 'p1573_bo_stats'
    $script:report.closeFirst=Read-OptionalMap 'p1573_close_stats'
    $script:report.lifetimeFirst=Read-OptionalMap 'p1574_lifetime_stats'
     $script:report.p1580CloseFirst=Read-Checked 'p1580_close_sizes'
     Require $script:report.p1580CloseFirst @{version=1;scope='count_bytes_unmap_us_release_us_private_pages'} 'P1580 close size bins'
     $script:report.p1581UnmapFirst=Read-Checked 'p1581_small_unmap'
     Require $script:report.p1581UnmapFirst @{version=1;scope='first128_small_private_relaxed'} 'P1581 bounded small unmap evidence'
     $script:report.p1582IobmdFirst=Read-Checked 'p1582_iobmd'
     Require $script:report.p1582IobmdFirst @{version=1;scope='first32_exact_32m_shared_wc_not_caller'} 'P1582 backing allocation stages'
     $script:report.p1582JobLockFirst=Read-Checked 'p1582_job_lock'
     Require $script:report.p1582JobLockFirst @{version=1;scope='hold_count_ticks_max_wait_count_ticks_sampled_not_causal'} 'P1582 job lock holder evidence'
     $script:report.p1583IomdFirst=Read-Checked 'p1583_iomd'
     Require $script:report.p1583IomdFirst @{version=1;scope='first32_each_generic_32m_persistent_auto'} 'P1583 descriptor phases'
     $script:report.p1583ReclaimFirst=Read-Checked 'p1583_reclaim'
     Require $script:report.p1583ReclaimFirst @{version=1;scope='small_private_retired_queue_due'} 'P1583 reclaim evidence'
     $script:report.p1583SubmitFirst=Read-Checked 'p1583_submit'
     Require $script:report.p1583SubmitFirst @{version=1;scope='normal_return_observed_job_hold'} 'P1583 submit timing'
     $script:report.p1584RefFirst=Read-Checked 'p1584_ref'
     Require $script:report.p1584RefFirst @{version=1;scope='first32_generic_32m_reference'} 'P1584 named reference'
     $script:report.p1584VmFirst=Read-Checked 'p1584_vm_entry'
     Require $script:report.p1584VmFirst @{version=1;scope='first32_kernel_pmap_32m_normal_return'} 'P1584 VM entry'
     $script:report.p1584ReclaimFirst=Read-Checked 'p1584_reclaim'
     Require $script:report.p1584ReclaimFirst @{version=1;scope='private_retired_64k_256k_shared_budget'} 'P1584 medium reclaim'
     $script:report.p1584UnmapFirst=Read-Checked 'p1584_medium_unmap'
     Require $script:report.p1584UnmapFirst @{version=1;scope='first128_medium_private_relaxed'} 'P1584 medium unmap'
     $script:report.p1587IobmdFirst=Read-Checked 'p1587_iobmd'
     Require $script:report.p1587IobmdFirst @{version=1;scope='first4_exact_32m_valid_success_alloc_prefetch_descriptor_dma_total'} 'P1587 individual backing allocation'
     $script:report.p1587CapFirst=Read-Checked 'p1587_cap'
     Assert-PosterCap87 $script:report.p1587CapFirst
     $script:report.p1586GpuWaitFirst=Read-Checked 'p1586_gpu_wait'
     Require $script:report.p1586GpuWaitFirst @{version=1;scope='submit_acquire_and_irq_arm_before_recheck'} 'P1586 IRQ wait and acquisition'
     $script:report.p1585PmapFirst=Read-Checked 'p1585_pmap_wc'
     Require $script:report.p1585PmapFirst @{version=1;scope='scalar_nonmonitor_wc_every256'} 'P1585 scalar WC timing'
     $script:report.p1585AgeFirst=Read-Checked 'p1585_reclaim_age'
     Require $script:report.p1585AgeFirst @{version=1;scope='busy_enqueue_to_successful_dispose'} 'P1585 deferred reclaim age'
    $script:report.hotFirst=Read-Checked 'p1575_hot_stats'
    Require $script:report.hotFirst @{version=1;ready=1;profile=1} 'P1575 immutable profile'
    $script:report.mapFirst=Read-Checked 'p1576_map_stats'
    Require $script:report.mapFirst @{version=1} 'P1576 map spans'
    $script:report.mfcFirst=Read-OptionalMap 'p1573_mfc_stats'
    $script:report.buckFirst=Read-OptionalMap 'p1570_buck_stats'
    $script:report.waitDetailFirst=Read-OptionalMap 'p1569_wait_stats'
  $script:report.earlyEvidence=@()
  $script:report.ccBatteryFirst=Read-Checked 'p1559_cc_battery'
  Require $script:report.ccBatteryFirst @{version=1;scope='read_only_battery_gate'} 'CC battery audit gate'
  $script:report.ccReasonFirst=Read-Checked 'p1558_cc_reason'
  Require $script:report.ccReasonFirst @{version=1;scope='diagnostic_not_permission'} 'CC audit gate'
  $script:report.ccAuditFirst=Read-OptionalMap 'p1557_cc_audit'
  $script:report.ccAudit=$script:report.ccAuditFirst
  $script:report.switchFirst=Read-OptionalMap 'p1564_switch'
  $script:report.ccHandoff=Read-Checked 'p1557_cc_handoff'
  Require $script:report.ccHandoff @{version=1;scope='first_usb_worker_not_bootloader'} 'CC handoff'
  $script:report.chargerFirst=Read-Checked 'p1549_charger_stats'
  Assert-Charger $script:report.chargerFirst
  $script:report.inputFirst=Read-Checked 'p1551_input_stats';Assert-Input $script:report.inputFirst
  $script:report.sourceFirst=Read-Checked 'p1552_source_stats';$script:report.sourceFirstObservation=Source-Observation $script:report.sourceFirst
   $script:report.boot=Read-Field 'p1273_boot_identity'
   $script:report.p1597Provenance=Assert-P1597Boot $script:report.boot
  Require (Read-Checked 'p9_panel_stats') @{display_requested=1;panel_ready=1;panel_asleep=0} 'Home requested ON'
  $radio=Read-Checked 'p1533_wifi_link';$script:report.wifiCoverage=Wifi-Coverage $radio
  if((Read-Field 'p1522_ufs_irq') -ne '0' -or (Read-Field 'p12711_hash_policy') -ne '0'){throw 'expected polling UFS and stock hash'}
  $script:report.diagnosticStride=Read-Field 'p1522_gl_timing_stride'
  foreach($k in @('p1549_charger_stats','p1551_input_stats','p1552_source_stats','p1553_lifecycle_stats','p1556_input_stats','p152_ufs_latency_stats','p1528_ufs_wait0','p1550_charger_stats','p1550_floor_stats','p1550_mali_stats','p127142_charger_stats','p1546_policy_stats','p1547_gpu_stats','p1539_gpu_stats','p1547_shub_stats','p127143_shub_rates','p1555_mag_stats','p1231_ufs_stats','p1540_acpm_stats','p127149_present_stats','p12714_pacing_stats')){
    $script:report.before[$k]=Read-Checked $k
    if($k -in @('p1547_gpu_stats','p1539_gpu_stats')){if(!$script:report.p1597PairTimingBefore){$script:report.p1597PairTimingBefore=@{}};$script:report.p1597PairTimingBefore[$k]=$script:report.lastRequest.Clone()}
  }
  $script:report.magBefore=Mag-Observation $script:report.before.p1555_mag_stats
  Require $script:report.before.p1231_ufs_stats @{nufs=1;floor_safe=1;dead=0;read_errors=0;write_errors=0;refused=0;write_refused=0} 'native UFS'
  foreach($k in @('p1533_floor_stats','p1541_floor_auto_stats','p1537_adaptive_stats','p1534_floor_io','p1540_floor_timing')){
   $script:report.before[$k]=Read-OptionalMap $k
  }
  if($script:report.before.p1533_floor_stats){Assert-Floor $script:report.before.p1533_floor_stats}
   $script:report.p1597GpuBefore=Assert-P1597GpuPair $script:report.before.p1539_gpu_stats $script:report.before.p1547_gpu_stats $script:report.p1597PairTimingBefore
  Assert-Charger $script:report.before.p1549_charger_stats
  Assert-Input $script:report.before.p1551_input_stats
  # Preserve immutable boot evidence early while cool. Partial pages remain
  # in the JSON even if a later guarded read stops the run.
  $script:report.evidencePhase='EARLY'
  $evidenceBudgetEnd=$script:clock.ElapsedMilliseconds+6000
  for($i=0;$i -lt 4;$i++){
   if($script:clock.ElapsedMilliseconds -ge $evidenceBudgetEnd){break}
   $page=Read-OptionalMap "p1554_irq_history$i"
   if($page){Validate-Retained $page 'latch_not_live_fault' $i;$script:report.irqHistory+=@($page)}
  }
  if($script:clock.ElapsedMilliseconds -lt $evidenceBudgetEnd){
   $first=Read-OptionalMap 'p1554_extent0'
   if($first){
    Validate-Retained $first 'extent_not_ownership' 0;$script:report.extent+=@($first)
    $n=Number $first 'count';$pages=[int][math]::Ceiling($n/4.0)
    for($i=1;$i -lt $pages;$i++){
     if($script:clock.ElapsedMilliseconds -ge $evidenceBudgetEnd){break}
     $page=Read-OptionalMap "p1554_extent$i";if(!$page){break}
     Validate-Retained $page 'extent_not_ownership' $i;$script:report.extent+=@($page)
    }
    for($i=0;$i -lt [int][math]::Ceiling($n/2.0);$i++){
     if($script:clock.ElapsedMilliseconds -ge $evidenceBudgetEnd){break}
     $page=Read-OptionalMap "p1555_vm$i";if(!$page){break}
     Validate-Retained $page 'vm_region_not_ownership' $i;$script:report.vm+=@($page)
    }
    for($i=0;$i -lt $n;$i++){
     if($script:clock.ElapsedMilliseconds -ge $evidenceBudgetEnd){break}
     $page=Read-OptionalMap "p1557_leaf$i";if(!$page){break}
     Validate-Retained $page 'leaf_attrs_not_ownership' $i;$script:report.leaves+=@($page)
    }
    for($i=0;$i -lt $n;$i++){
     if($script:clock.ElapsedMilliseconds -ge $evidenceBudgetEnd){break}
     $page=Read-OptionalMap "p1554_caller$i";if(!$page){break}
     Validate-Retained $page 'producer_report_not_seal' $i;$script:report.callers+=@($page)
    }
   }
  }
  # Metadata only, at most sixteen existing pages, no arm or new trace.
  $script:report.provenanceCoverage='NOT_REQUESTED_BUDGET'
  if($script:clock.ElapsedMilliseconds -lt $evidenceBudgetEnd){
   $first=Read-OptionalMap 'p1545_provenance0'
   if($first){
    $script:report.provenance+=@($first)
    $count=Number $first 'count'
    if($count -gt 32){throw 'provenance bound exceeded'}
    $pages=[int][math]::Ceiling($count/2.0)
    $script:report.provenanceCoverage=if($count -eq 0){'NO_WRAPPED_LIFETIME'}else{'OBSERVED_METADATA_ONLY'}
    for($i=1;$i -lt $pages;$i++){
     if($script:clock.ElapsedMilliseconds -ge $evidenceBudgetEnd){$script:report.provenanceCoverage='PARTIAL_BUDGET';break}
     $page=Read-OptionalMap "p1545_provenance$i"
     if(!$page){$script:report.provenanceCoverage='PARTIAL_BUSY';break}
     $script:report.provenance+=@($page)
    }
   }else{$script:report.provenanceCoverage='BUSY'}
  }
  $script:report.drmBackingFirst=@()
  $script:report.drmRoFirst=Read-OptionalMap 'p12711_ro_stats'
  foreach($i in 0..3){$page=Read-OptionalMap "p12712_backing$i";if($page){$script:report.drmBackingFirst+=@($page)}}
  $script:report.evidenceElapsedMs=$script:clock.ElapsedMilliseconds
  $script:diagTraceNext=$null;$script:diagClockNext=$null;$script:diagTimerNext=90.0
   $midCaptured=$false;$windowCaptured=$false;$auditNext=90.0;$earlyNext=120.0;$criticalNext=0.0;$diagNext=90.0;$lifeNext=305.0;$compact85=$false;$script:report.lifetimeWatch=@();$script:report.reclaimCoverage85='NO_LATE_SAMPLE'
  while($script:clock.ElapsedMilliseconds -lt 1000*$Seconds){
   $script:lastTemp=Read-Temperature $script:lastTemp
   # Near the existing limits, prioritize temperature over optional
   # statistics. Do not raise limits or send commands after a stop.
   $bootSec=[double](Number $script:lastTemp 'sample')/26000000
   $scheduled=($bootSec -ge 315 -and $bootSec -lt 380)
   $scheduled=$scheduled -or ($bootSec -ge 300 -and $bootSec -lt 315)
   $scheduled=$scheduled -or ($bootSec -ge 380 -and $bootSec -lt 440)
   $scheduled=$scheduled -or ($bootSec -ge 440 -and $bootSec -lt 470)
   $hot=((Number $script:lastTemp 'big') -ge 65000 -or (Number $script:lastTemp 'little') -ge 65000 -or (Number $script:lastTemp 'gpu') -ge 65000)
   if($scheduled -or $hot){
    if($scheduled){$script:report.scheduledWatchSamples=1+[int]$script:report.scheduledWatchSamples}
    if(!$hot -and !$windowCaptured -and $bootSec -ge 325 -and $bootSec -lt 365){
     $script:report.windowDuring=Read-Checked 'p1563_window'
     $script:report.dualWindowDuring=Read-Checked 'p1565_window'
     $script:report.p1577CapDuring=Read-Checked 'p1577_cap'
     Require $script:report.p1577CapDuring @{version=1;enabled=1;active=1;big_cap=858000} 'P1577 active BIG cap'
     if((Number $script:report.p1577CapDuring 'big_effective') -eq 0 -or (Number $script:report.p1577CapDuring 'big_effective') -gt 858000){throw 'P1577 effective BIG cap missing'}
     $script:report.p1587CapDuring=Read-Checked 'p1587_cap'
     Assert-PosterCap87 $script:report.p1587CapDuring
     $windowCaptured=$true
    }
    if(!$hot -and !$script:report.dualWindowExtended -and $bootSec -ge 381 -and $bootSec -lt 440){
     $cap72=Read-Checked 'p1565_window'
     $want77=if((Number $cap72 'uptime_ms') -lt 400000){858000}else{962000}
     Require $cap72 @{version=1;enabled=1;big_cap=$want77;little_cap=1053000} 'P1577 extended dual cap'
     if((Number $cap72 'big_effective') -eq 0 -or (Number $cap72 'big_effective') -gt $want77 -or (Number $cap72 'little_effective') -eq 0 -or (Number $cap72 'little_effective') -gt 1053000){throw 'P1572 extended effective cap missing'}
     $script:report.p1587CapExtended=Read-Checked 'p1587_cap'
     Assert-PosterCap87 $script:report.p1587CapExtended
     $script:report.dualWindowExtended=$cap72
    }
    if($hot){$script:report.hotWatchSamples=1+[int]$script:report.hotWatchSamples}
    if($bootSec -ge $criticalNext){Read-CriticalWatch;$criticalNext=$bootSec+10.0}
    if(!$hot -and $bootSec -ge $lifeNext -and $bootSec -lt 450 -and (Number $script:lastTemp 'big') -lt 63000 -and (Number $script:lastTemp 'little') -lt 63000 -and (Number $script:lastTemp 'gpu') -lt 63000){
     $snap=[ordered]@{bootSec=$bootSec}
     $snap.lifetime=Read-OptionalMap 'p1574_lifetime_stats'
      $snap.closeSizes=Read-OptionalMap 'p1580_close_sizes'
      $snap.smallUnmap=Read-OptionalMap 'p1581_small_unmap'
      $snap.iobmd=Read-OptionalMap 'p1582_iobmd'
      $snap.jobLock=Read-OptionalMap 'p1582_job_lock'
      $snap.descriptor=Read-OptionalMap 'p1583_iomd'
      $snap.reclaim83=Read-OptionalMap 'p1583_reclaim'
      $snap.submit83=Read-OptionalMap 'p1583_submit'
      $snap.reference84=Read-OptionalMap 'p1584_ref'
      $snap.vm84=Read-OptionalMap 'p1584_vm_entry'
      $snap.reclaim84=Read-OptionalMap 'p1584_reclaim'
      $snap.mediumUnmap84=Read-OptionalMap 'p1584_medium_unmap'
      $snap.iobmd87=Read-OptionalMap 'p1587_iobmd'
      $snap.gpuWait86=Read-OptionalMap 'p1586_gpu_wait'
      $snap.pmap85=Read-OptionalMap 'p1585_pmap_wc'
      $snap.age85=Read-OptionalMap 'p1585_reclaim_age'
      $snap.cc89=Read-OptionalMap 'p1589_cc_partition'
     $snap.bo=Read-OptionalMap 'p1573_bo_stats'
     $snap.hot=Read-OptionalMap 'p1575_hot_stats'
     $snap.map=Read-OptionalMap 'p1576_map_stats'
     $snap.cap=Read-OptionalMap 'p1577_cap'
     $script:report.lifetimeWatch+=@($snap);$lifeNext=$bootSec+30.0;$script:report.reclaimCoverage85='SCHEDULED_SAMPLE'
    }
    $wait=[Diagnostics.Stopwatch]::StartNew();while($wait.ElapsedMilliseconds -lt 700 -and $script:clock.ElapsedMilliseconds -lt 1000*$Seconds){[void](Read-Chunk);Start-Sleep -Milliseconds 100}
    continue
   }
   # Collect the audit after the initial battery gate can become ready.
   # At most one poll each 30s, never in the scheduled/hot window.
   if($bootSec -ge $auditNext -and $bootSec -lt 315){
    $script:report.ccAuditMid=Read-OptionalMap 'p1557_cc_audit'
    if($script:report.ccAuditMid){$script:report.ccAudit=$script:report.ccAuditMid}
    $script:report.switchMid=Read-OptionalMap 'p1564_switch'
    $script:report.ccReasonMid=Read-OptionalMap 'p1558_cc_reason'
    $script:report.attachStatsAudit=Read-OptionalMap 'p1565_attach_stats'
    $auditNext=if($script:report.ccAuditMid -and $script:report.ccAuditMid.attempted -eq '1'){100000.0}else{$bootSec+30}
   }
   if(!$midCaptured -and $bootSec -ge 260 -and $bootSec -lt 315){
    $script:report.attachStatsMid=Read-OptionalMap 'p1565_attach_stats'
     $script:report.p1578CcMid=Read-OptionalMap 'p1578_cc_stats'
      $script:report.p1589CcMid=Read-OptionalMap 'p1589_cc_partition'
    $script:report.bgMid=Read-OptionalMap 'p1566_bg_stats'
    $script:report.waitMid=Read-OptionalMap 'p1566_wait_stats'
    $script:report.accountMid=Read-OptionalMap 'p1567_account_stats'
    $script:report.waitKindsMid=Read-OptionalMap 'p1567_wait_stats'
    $script:report.spanMid=Read-OptionalMap 'p1568_span_stats'
    $script:report.fastMid=Read-OptionalMap 'p1568_fast_stats'
    $script:report.rateMid=Read-OptionalMap 'p1569_rate_stats'
    $script:report.rateCompareMid=Read-OptionalMap 'p1570_rate_stats'
    $script:report.gateDetailMid=Read-OptionalMap 'p1571_gate_stats'
    $script:report.boMid=Read-OptionalMap 'p1573_bo_stats'
    $script:report.closeMid=Read-OptionalMap 'p1573_close_stats'
    $script:report.lifetimeMid=Read-OptionalMap 'p1574_lifetime_stats'
     $script:report.p1580CloseMid=Read-OptionalMap 'p1580_close_sizes'
     $script:report.p1581UnmapMid=Read-OptionalMap 'p1581_small_unmap'
     $script:report.p1582IobmdMid=Read-OptionalMap 'p1582_iobmd'
     $script:report.p1582JobLockMid=Read-OptionalMap 'p1582_job_lock'
     $script:report.p1583IomdMid=Read-OptionalMap 'p1583_iomd'
     $script:report.p1583ReclaimMid=Read-OptionalMap 'p1583_reclaim'
     $script:report.p1583SubmitMid=Read-OptionalMap 'p1583_submit'
     $script:report.p1584RefMid=Read-OptionalMap 'p1584_ref'
     $script:report.p1584VmMid=Read-OptionalMap 'p1584_vm_entry'
     $script:report.p1584ReclaimMid=Read-OptionalMap 'p1584_reclaim'
     $script:report.p1584UnmapMid=Read-OptionalMap 'p1584_medium_unmap'
     $script:report.p1587IobmdMid=Read-OptionalMap 'p1587_iobmd'
     $script:report.p1586GpuWaitMid=Read-OptionalMap 'p1586_gpu_wait'
     $script:report.p1585PmapMid=Read-OptionalMap 'p1585_pmap_wc'
     $script:report.p1585AgeMid=Read-OptionalMap 'p1585_reclaim_age'
    $script:report.hotMid=Read-OptionalMap 'p1575_hot_stats'
    $script:report.mapMid=Read-OptionalMap 'p1576_map_stats'
    $script:report.mfcMid=Read-OptionalMap 'p1573_mfc_stats'
    $script:report.buckMid=Read-OptionalMap 'p1570_buck_stats'
    $script:report.waitDetailMid=Read-OptionalMap 'p1569_wait_stats'
    $script:report.floorMid=@{}
    foreach($k in @('p1533_floor_stats','p1541_floor_auto_stats','p1537_adaptive_stats','p1540_floor_timing')){$script:report.floorMid[$k]=Read-OptionalMap $k}
    $script:report.drmRoMid=Read-OptionalMap 'p12711_ro_stats'
    $script:report.drmBackingMid=@();foreach($i in 0..3){$page=Read-OptionalMap "p12712_backing$i";if($page){$script:report.drmBackingMid+=@($page)}}
    $midCaptured=$true
   }
   $p=$script:report.before.p1546_policy_stats;Require $p @{enabled=1} 'cool policy'
   if((Number $p 'notify_fps') -eq 0 -or (Number $p 'notify_fps') -gt 30){throw 'unexpected notification budget'}
   $ch=Read-Map 'p1549_charger_stats'
   $script:report.lastCharger=$ch;Assert-Charger $ch
   $criticalNext=$bootSec+10.0
   $input=Read-Map 'p1551_input_stats';$script:report.lastInput=$input;Assert-Input $input;$p91=Read-Map 'p1591_charger_stats';if($p91){$script:report.lastP1591=$p91;Assert-P1591Charger $p91};$p92=Read-Map 'p1592_thermal_stats';if($p92){$script:report.lastP1592=$p92;Assert-P1592Thermal $p92};$p93=Read-Map 'p1593_power_stats';if($p93){$script:report.lastP1593=$p93;Assert-P1593Power $p93};$p94=Read-Map 'p1594_bus_stats';if($p94){$script:report.lastP1594=$p94;Assert-P1594Bus $p94};$p95=Read-Map 'p1595_mif_stats';if($p95){$script:report.lastP1595=$p95;Assert-P1595Mif $p95};$p96=Read-Map 'p1596_mif676_stats';if($p96){$script:report.lastP1596=$p96;Assert-P1596Mif676 $p96}
   $g=Read-Map 'p1539_gpu_stats';Assert-GpuObserved $g
    if($DiagTrace -and $bootSec -ge $diagNext){
     Read-DiagTraceBurst
     $diagNext=$bootSec+15.0
    }
   # One compact pre-window snapshot after existing critical reads; do not
   # relax hot/thermal guards. Prefer four reads to the full optional bundle.
   if(!$compact85 -and $bootSec -ge 280 -and $bootSec -lt 300){
    $compact85=$true
    $snap85=[ordered]@{bootSec=$bootSec;scope='compact_pre_window'}
    $snap85.reclaim83=Read-OptionalMap 'p1583_reclaim'
    $snap85.reclaim84=Read-OptionalMap 'p1584_reclaim'
    $snap85.age85=Read-OptionalMap 'p1585_reclaim_age'
    $snap85.drm=Read-OptionalMap 'p12711_ro_stats'
    $script:report.lifetimeWatch+=@($snap85)
    $script:report.reclaimCoverage85='PRE_WINDOW_ONLY'
   }
   # Compact retained evidence at 120 and 200s, only after all current
   # safety checks pass; never poll after a stop or inside the hot branch.
   if($bootSec -ge $earlyNext -and $bootSec -lt 260){
    $ev=[ordered]@{bootSec=$bootSec}
    foreach($k in @('p1566_bg_stats','p1567_account_stats','p1566_wait_stats','p1567_wait_stats','p1568_span_stats','p1568_fast_stats','p1569_rate_stats','p1569_wait_stats','p1570_rate_stats','p1570_buck_stats','p1571_gate_stats','p1573_bo_stats','p1573_close_stats','p1573_mfc_stats','p1574_lifetime_stats','p1575_hot_stats','p1576_map_stats','p1577_cap')){$ev[$k]=Read-OptionalMap $k}
    if($earlyNext -ge 200){foreach($k in @('p1537_adaptive_stats','p1565_attach_stats')){$ev[$k]=Read-OptionalMap $k}}
    $script:report.earlyEvidence+=@($ev)
    $earlyNext=if($earlyNext -lt 200 -and $bootSec -lt 200){200.0}else{100000.0}
   }
   $script:report.samples+=@(@{elapsedMs=$script:clock.ElapsedMilliseconds;temp=$script:lastTemp;initialPolicy=$p;gpu=$g})
   Write-Host ("t={0:n1}s BIG={1:n1} LITTLE={2:n1} GPU={3:n1} initial_cap={4} gate={5} off_ms={6}" -f ($script:clock.ElapsedMilliseconds/1000),([double]$script:lastTemp.big/1000),([double]$script:lastTemp.little/1000),([double]$script:lastTemp.gpu/1000),$p.notify_fps,$g.domain,$g.off_ms)
   $wait=[Diagnostics.Stopwatch]::StartNew();while($wait.ElapsedMilliseconds -lt 3000 -and $script:clock.ElapsedMilliseconds -lt 1000*$Seconds){[void](Read-Chunk);Start-Sleep -Milliseconds 100}
  }
  foreach($k in @('p1549_charger_stats','p1551_input_stats','p1552_source_stats','p1553_lifecycle_stats','p1556_input_stats','p152_ufs_latency_stats','p1528_ufs_wait0','p1550_charger_stats','p1550_floor_stats','p1550_mali_stats','p127142_charger_stats','p1546_policy_stats','p1547_gpu_stats','p1539_gpu_stats','p1547_shub_stats','p127143_shub_rates','p1555_mag_stats','p1231_ufs_stats','p1540_acpm_stats','p127149_present_stats','p12714_pacing_stats')){
    $script:report.after[$k]=Read-Checked $k
    if($k -in @('p1547_gpu_stats','p1539_gpu_stats')){if(!$script:report.p1597PairTimingAfter){$script:report.p1597PairTimingAfter=@{}};$script:report.p1597PairTimingAfter[$k]=$script:report.lastRequest.Clone()}
  }
  $script:report.magObservation=Mag-Observation $script:report.after.p1555_mag_stats
  Require $script:report.after.p1231_ufs_stats @{nufs=1;floor_safe=1;dead=0;read_errors=0;write_errors=0;refused=0;write_refused=0} 'native UFS'
  foreach($k in @('p1533_floor_stats','p1541_floor_auto_stats','p1537_adaptive_stats','p1534_floor_io','p1540_floor_timing')){
   $script:report.after[$k]=Read-OptionalMap $k
  }
  if($script:report.after.p1533_floor_stats){Assert-Floor $script:report.after.p1533_floor_stats}
   $script:report.p1597GpuAfter=Assert-P1597GpuPair $script:report.after.p1539_gpu_stats $script:report.after.p1547_gpu_stats $script:report.p1597PairTimingAfter
  Assert-Charger $script:report.after.p1549_charger_stats
  $c=$script:report.after.p1549_charger_stats
  $input=$script:report.after.p1551_input_stats;Assert-Input $input
  $script:report.chargerObservation=Input-Observation $input
  $source=$script:report.after.p1552_source_stats;$script:report.sourceObservation=Source-Observation $source
  $life=$script:report.after.p1553_lifecycle_stats;$script:report.lifecycleObservation=Lifecycle-Observation $life
  Write-Host ("CCIC: {0} raw_PD={1} IRQ_POR={2} IRQ_HARDRESET={3} initial_POR={4}" -f $script:report.lifecycleObservation,$life.pdmsg,$life.irq_por,$life.irq_hardreset,$life.initial_por)
  Write-Host ("SOURCE: {0} BC={1} CC={2}/{3} PD={4}/{5} CNFG12={6} wired_ok={7} hw/fw={8}/{9}" -f $script:report.sourceObservation,$source.bc,$source.cc0,$source.cc1,$source.pd0,$source.pd1,$source.cnfg12,$source.wired_ok,$source.hw,$source.fw)
  Write-Host ("INPUT: {0} guard={1} last_limit_ma={2} active={3} rollback_verified={4}" -f $script:report.chargerObservation,$input.guard,$input.input_ma,$input.active,$input.rollback_verified)
  Write-Host ("CHARGER: input_ceiling={0}mA charge_ceiling={1}mA Rp={2}mA CDP_preview={3}mA state={4} kicks={5} battery_current={6}mA downs={7}" -f $c.input_ma,$c.charge_ma,$c.rp_ma,$c.cdp_preview,$c.state,$c.kicks,$c.current_ma,$c.downs)
  if((Read-Field 'p1273_boot_identity') -ne $script:report.boot){throw 'boot identity changed'}
  $script:report.wifiCoverage=Wifi-Coverage $radio (Read-Checked 'p1533_wifi_link')
  Require (Read-Checked 'p9_panel_stats') @{display_requested=1;panel_ready=1;panel_asleep=0} 'Home requested ON'
  foreach($k in @('unclassified')){if((Number $script:report.after.p1540_acpm_stats $k) -ne (Number $script:report.before.p1540_acpm_stats $k)){throw 'unclassified ACPM publication changed'}}
  # Retrieve boot evidence before serial-only summaries. Every read is
  # temperature-bracketed; do not extend test or send a publish command.
  $latestAudit=Read-OptionalMap 'p1557_cc_audit'
  if($latestAudit){$script:report.ccAudit=$latestAudit}
  $script:report.switchLast=Read-OptionalMap 'p1564_switch'
  $script:report.attachStatsLast=Read-OptionalMap 'p1565_attach_stats'
  $script:report.bgLast=Read-OptionalMap 'p1566_bg_stats'
  $script:report.waitLast=Read-OptionalMap 'p1566_wait_stats'
  $script:report.accountLast=Read-OptionalMap 'p1567_account_stats'
  $script:report.waitKindsLast=Read-OptionalMap 'p1567_wait_stats'
    $script:report.spanLast=Read-OptionalMap 'p1568_span_stats'
    $script:report.fastLast=Read-OptionalMap 'p1568_fast_stats'
    $script:report.rateLast=Read-OptionalMap 'p1569_rate_stats'
    $script:report.rateCompareLast=Read-OptionalMap 'p1570_rate_stats'
    $script:report.gateDetailLast=Read-OptionalMap 'p1571_gate_stats'
    $script:report.boLast=Read-OptionalMap 'p1573_bo_stats'
    $script:report.closeLast=Read-OptionalMap 'p1573_close_stats'
    $script:report.lifetimeLast=Read-OptionalMap 'p1574_lifetime_stats'
    $script:report.hotLast=Read-OptionalMap 'p1575_hot_stats'
    $script:report.mapLast=Read-OptionalMap 'p1576_map_stats'
    $script:report.mfcLast=Read-OptionalMap 'p1573_mfc_stats'
    $script:report.buckLast=Read-OptionalMap 'p1570_buck_stats'
    $script:report.waitDetailLast=Read-OptionalMap 'p1569_wait_stats'
  $script:report.ccReasonLast=Read-OptionalMap 'p1558_cc_reason'
  $script:report.ccBatteryLast=Read-OptionalMap 'p1559_cc_battery'
  $script:report.irqHistoryLast=@()
  for($i=0;$i -lt 4;$i++){
   if($script:clock.ElapsedMilliseconds -ge 1000*($Seconds+6)){break}
   $page=Read-OptionalMap "p1554_irq_history$i"
   if($page){Validate-Retained $page 'latch_not_live_fault' $i;$script:report.irqHistoryLast+=@($page)}
  }
  if($DiagTrace){Read-DiagTraceBurst;$script:report.diagTrace.last=Read-Checked 'p1596_trace_info'}
  $script:report.status=if($script:report.buckObserved){'OBSERVED_SHORT_SMOKE_BUCK_ONLY_NOT_CHARGING'}else{'OBSERVED_SHORT_SMOKE'}
 }catch{
  $script:report.failure=$_.Exception.Message
  $script:report.status=if($script:report.failure -match 'THERMAL|RAPID_RISE|STALE_TMU|INVALID_TEMPERATURE'){'STOPPED_THERMAL'}else{'STOPPED_INCOMPLETE'}
  Write-Warning ("Stop: "+$script:report.failure+"; no further device commands")
 }finally{
  $script:report.elapsedMs=$script:clock.ElapsedMilliseconds
  if($script:sp){if($script:sp.IsOpen){$script:sp.Close()};$script:sp.Dispose()}
  if($script:log){$script:log.Dispose()}
  # Summarize only existing serial lines, no additional device requests.
  try{
   $raw=Join-Path $OutDir 'serial.log'
   if(Test-Path -LiteralPath $raw){
    try{
     $profileRaw=Join-Path $OutDir 'cpu-profile-raw.txt'
     $profileRows=@(Select-String -LiteralPath $raw -Pattern 'p1588-(phase|burst|pc|sys|ipc|stack|image)|p1589-(module|edge|path|hid)|p1590-(main|cache-map|user-cache|edge-group)|p1598-(init|act|xpc|cache|snap):'|ForEach-Object {$_.Line})
     $profileRows|Set-Content -LiteralPath $profileRaw -Encoding UTF8
     if(!$profileRows.Count){[IO.File]::WriteAllText($profileRaw,'')}
     $p1598Raw=Join-Path $OutDir 'p1598-raw.txt'
     $p1598Rows=@(Select-String -LiteralPath $raw -Pattern 'p1598-(init|act|xpc|cache|snap):'|ForEach-Object {$_.Line})
     $p1598Rows|Set-Content -LiteralPath $p1598Raw -Encoding UTF8
     if(!$p1598Rows.Count){[IO.File]::WriteAllText($p1598Raw,'')}
     $script:report.p1598PosterTrace=@{status='RAW_ONLY';rows=$p1598Rows.Count;file='p1598-raw.txt';scope='USERLAND_2C_NARROW'}
     $script:report.p1589BootLifecycle=@(Select-String -LiteralPath $raw -Pattern 'NSNull applyUIMode|discrete prox service|backboardd.*exited due to SIGABRT|SpringBoard.*backboardd respawn|p1589-hid:'|Select-Object -First 64|ForEach-Object {$_.Line})
     $script:report.p1590UserCache=@(Select-String -LiteralPath $raw -Pattern 'p1590-user-cache:'|Select-Object -Last 48|ForEach-Object {$_.Line})
     # Existing retained read-only evidence, not a new register read or an
     # attach decision. Snapshots are not necessarily simultaneous.
     $script:report.p1590ChargeEvidence=@{scope='retained_unsynchronized_observations_not_permission';controls=$script:report.ccAuditMid;partition=$script:report.p1589CcMid;raw=$script:report.p1578CcMid;charger=$script:report.lastCharger}
     $script:report.p1588Profile=@{status='RAW_ONLY';rows=$profileRows.Count;file='cpu-profile-raw.txt';scope='HOST_OFFLINE'}
     $parser=Join-Path $PSScriptRoot 'p1590-profile.mjs'
     $index=Join-Path $PSScriptRoot 'P1590-SYMBOLS.json.gz'
     $node=Get-Command node -ErrorAction SilentlyContinue
     if($node -and (Test-Path -LiteralPath $parser -PathType Leaf)){
      if(Test-Path -LiteralPath $index -PathType Leaf){
       $script:report.p1588Profile.indexSha256=(Get-FileHash -LiteralPath $index -Algorithm SHA256).Hash
       & $node.Source $parser $raw $OutDir $index
      }else{& $node.Source $parser $raw $OutDir}
      if($LASTEXITCODE -eq 0){$script:report.p1588Profile.status='PARSED';$script:report.p1588Profile.file='cpu-profile.json'}
      else{$script:report.p1588Profile.status='PARSER_FAILED_RAW_RETAINED'}
     }
    }catch{$script:report.p1588Profile=@{status='PARSER_ERROR';error=$_.Exception.Message}}
    try{
     $script:report.bootXpc85=Get-BootXpc85 @(Get-Content -LiteralPath $raw)
     $script:report.bootXpc85|ConvertTo-Json -Depth 10|Set-Content -LiteralPath (Join-Path $OutDir 'boot-xpc.json') -Encoding UTF8
    }catch{$script:report.bootXpc85=@{coverage='PARSER_ERROR';error=$_.Exception.Message}}
    $render=@(Select-String -LiteralPath $raw -Pattern '^p1550-render: ctx=')
    $script:report.renderCoverage=if($render.Count){'OBSERVED_CUMULATIVE'}else{'NO_RENDER_ROW'}
    $script:report.renderLast=@($render|Select-Object -Last 12|ForEach-Object {$_.Line})
    $script:report.glEfficiencyLast=@(Select-String -LiteralPath $raw -Pattern '^p1552-gl-efficiency:'|Select-Object -Last 12|ForEach-Object {$_.Line})
    $script:report.idleThreadLast=@(Select-String -LiteralPath $raw -Pattern '^p1552-idle(?:-thread)?:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.idleThreadCoverage=if(@($script:report.idleThreadLast|Where-Object {$_ -match '\bmatched=[1-9]\d*\b'}).Count){'PAIRED_RAW_LIBPROC'}elseif($script:report.idleThreadLast.Count){'UNPAIRED_RAW_LIBPROC'}else{'NO_IDLE_THREAD_ROWS'}
    $script:report.ccControlRows=@(Select-String -LiteralPath $raw -Pattern '^p155[678]-cc-controls:'|Select-Object -Last 3|ForEach-Object {$_.Line})
    $script:report.sourceRows=@(Select-String -LiteralPath $raw -Pattern '^p1552-source:|^p1552-input:'|Select-Object -Last 20|ForEach-Object {$_.Line})
    $script:report.lifecycleRows=@(Select-String -LiteralPath $raw -Pattern '^p1553-(irq|lifecycle):'|Select-Object -Last 40|ForEach-Object {$_.Line})
    $script:report.sensorRows=@(Select-String -LiteralPath $raw -Pattern '^p1553-(sensors|sensor-types):'|Select-Object -Last 16|ForEach-Object {$_.Line})
    $script:report.sensorCoverage=if($script:report.sensorRows.Count){'OBSERVED_COUNTERS'}else{'NO_SENSOR_ROWS'}
    $script:report.magClientRows=@(Select-String -LiteralPath $raw -Pattern '^p1555-mag(?:-client)?:'|Select-Object -Last 16|ForEach-Object {$_.Line})
    $script:report.gnssFwRows=@(Select-String -LiteralPath $raw -Pattern 'p1559-gnss-fw:|gnssd .*state:|gnssd .*step:|gnssd .*receiver (on|off)'|Select-Object -Last 16|ForEach-Object {$_.Line})
    $script:report.gnssSessionRows=@(Select-String -LiteralPath $raw -Pattern 'p1560-gnss-session:|p1560-gnss-log:'|Select-Object -Last 24|ForEach-Object {$_.Line})
    $script:report.ccTransactionRows=@(Select-String -LiteralPath $raw -Pattern 'p1561-cc-txn:'|Select-Object -Last 16|ForEach-Object {$_.Line})
    # Raw summary is independent of a stale or absent sysctl snapshot.
    $summary=Select-String -LiteralPath $raw -Pattern 'p1558-cc-controls:'|Select-Object -Last 1
    if($summary){$script:report.ccAuditRaw=Convert-RawCcSummary $summary.Line}
    $script:report.switchRows=@(Select-String -LiteralPath $raw -Pattern 'p1564-switch-boot:|p1564-switch-read:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.initRows=@(Select-String -LiteralPath $raw -Pattern 'p1564-registration:|p1564-open-coord:|p1564-open-stage:|p1565-open-coord:|p1565-stagger:|p1565-dlopen:'|Select-Object -Last 80|ForEach-Object {$_.Line})
    $script:report.p1577ReactivationRows=@(Select-String -LiteralPath $raw -Pattern 'p1577-(reactivation(-pid)?|registration|cap):'|Select-Object -Last 180|ForEach-Object {$_.Line})
    $script:report.p1580PosterDispatchRows=@(Select-String -LiteralPath $raw -Pattern 'p1580-poster-dispatch:'|Select-Object -Last 12|ForEach-Object {$_.Line})
     $script:report.p1587RateRows=@(Select-String -LiteralPath $raw -Pattern '^p1587-rate:'|Select-Object -Last 160|ForEach-Object {$_.Line})
     $script:report.p1587ColdOpenRows=@(Select-String -LiteralPath $raw -Pattern 'p1587-cold-open:|p1587-late-stagger:'|Select-Object -Last 32|ForEach-Object {$_.Line})
     $script:report.p1586PosterGuardRows=@(Select-String -LiteralPath $raw -Pattern 'p1586-poster-guard:'|Select-Object -Last 8|ForEach-Object {$_.Line})
     $script:report.p1585PosterRows=@(Select-String -LiteralPath $raw -Pattern 'p1585-poster-(unmatched|init-tid):'|Select-Object -Last 72|ForEach-Object {$_.Line})
     $script:report.p1584PosterThreadRows=@(Select-String -LiteralPath $raw -Pattern 'p1584-poster-thread(-sample)?:'|Select-Object -Last 48|ForEach-Object {$_.Line})
     $script:report.p1583ContextHistoryRows=@(Select-String -LiteralPath $raw -Pattern 'p1583-context-history:'|Select-Object -Last 72|ForEach-Object {$_.Line})
     $script:report.p1582ContextRows=@(Select-String -LiteralPath $raw -Pattern 'p1582-context:'|Select-Object -Last 24|ForEach-Object {$_.Line})
     $script:report.p1581NativeRows=@(Select-String -LiteralPath $raw -Pattern 'p1581-native-phase:'|Select-Object -Last 96|ForEach-Object {$_.Line})
     $script:report.p1580NativeRows=@(Select-String -LiteralPath $raw -Pattern 'p1580-native-phase:'|Select-Object -Last 128|ForEach-Object {$_.Line})
     $script:report.p1579NativeRows=@(Select-String -LiteralPath $raw -Pattern 'p1579-native-phase:'|Select-Object -Last 160|ForEach-Object {$_.Line})
     $script:report.p1579QueueWarmRows=@(Select-String -LiteralPath $raw -Pattern 'p1579-queue-warm:'|Select-Object -Last 96|ForEach-Object {$_.Line})
     $script:report.p1579PosterInitRows=@(Select-String -LiteralPath $raw -Pattern 'p1579-poster-init:'|Select-Object -Last 12|ForEach-Object {$_.Line})
     $script:report.p1578NativeRows=@(Select-String -LiteralPath $raw -Pattern 'p1578-native-phase:'|Select-Object -Last 96|ForEach-Object {$_.Line})
     $script:report.p1578QueueWarmRows=@(Select-String -LiteralPath $raw -Pattern 'p1578-queue-warm:'|Select-Object -Last 128|ForEach-Object {$_.Line})
     $script:report.p1577NativeRows=@(Select-String -LiteralPath $raw -Pattern 'p1577-native-phase:'|Select-Object -Last 96|ForEach-Object {$_.Line})
    $script:report.p1577SamplerKeyRows=@(Select-String -LiteralPath $raw -Pattern 'p1577-sampler-key:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1577HashRows=@(Select-String -LiteralPath $raw -Pattern 'p1577-hash:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.p1576QueueRows=@(Select-String -LiteralPath $raw -Pattern 'p1576-vt-queue:'|Select-Object -Last 128|ForEach-Object {$_.Line})
    $script:report.p1576AdmissionRows=@(Select-String -LiteralPath $raw -Pattern 'p1576-(admission|poster-seen):'|Select-Object -Last 96|ForEach-Object {$_.Line})
    $script:report.p1576LaunchRows=@(Select-String -LiteralPath $raw -Pattern 'com\.apple\.xpc\.launchd.*(PosterBoard|CollectionsPoster|PridePosterExtension|EmojiPosterExtension|GradientPosterExtension|WeatherPoster|UnityPosterExtension|ExtragalacticPoster).*(launching:|Successfully spawned|service spawned|checked in|exited|endpoint after lookup)'|Select-Object -Last 96|ForEach-Object {$_.Line})
    $script:report.p1576QueryRows=@(Select-String -LiteralPath $raw -Pattern 'p1576-native-query:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.p1575SamplerRows=@(Select-String -LiteralPath $raw -Pattern 'p1575-vt-(sampler|work):'|Select-Object -Last 96|ForEach-Object {$_.Line})
    $script:report.p1575IcdRows=@(Select-String -LiteralPath $raw -Pattern 'p1575-native-(icd|adopt):|p1564-open-stage:'|Select-Object -Last 96|ForEach-Object {$_.Line})
    $script:report.p1573VtRows=@(Select-String -LiteralPath $raw -Pattern 'p157[34]-vt-(install|lazy|real-open|next|compare):|opening the device.*VideoToolbox'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1573MfcRows=@(Select-String -LiteralPath $raw -Pattern 'p157[34]-vt-mfc:|exynos_mfc: interrupts so far:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1573NativeRows=@(Select-String -LiteralPath $raw -Pattern 'p1565-open-coord:.*phase=4|p1573-floor-phase:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1572BoRows=@(Select-String -LiteralPath $raw -Pattern 'p157[23]-bo:'|Select-Object -Last 56|ForEach-Object {$_.Line})
    $script:report.p1572OtherRows=@(Select-String -LiteralPath $raw -Pattern 'p1572-other:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.p1572FloorRows=@(Select-String -LiteralPath $raw -Pattern 'p1572-floor-wait:|p1554-floor:|p1533-floor: terminal'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1571CoreRows=@(Select-String -LiteralPath $raw -Pattern 'p1571-core-account:|p1571-early-cap:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1571PosterRows=@(Select-String -LiteralPath $raw -Pattern 'p157[145]-burst:|p1571-event-stagger:|p1571-event-loader:|p1565-open-coord:.*phase=3'|Select-Object -Last 128|ForEach-Object {$_.Line})
    $script:report.p1571BackendRows=@(Select-String -LiteralPath $raw -Pattern 'p1571-backend:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.p1571CcRows=@(Select-String -LiteralPath $raw -Pattern 'p1571-cc-baseline:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.p1571GnssRows=@(Select-String -LiteralPath $raw -Pattern 'p1571-gnss:'|Select-Object -Last 24|ForEach-Object {$_.Line})
    $script:report.p1570BuckRows=@(Select-String -LiteralPath $raw -Pattern 'p1570-buck:|p1570-hard-event:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1570EarlyRows=@(Select-String -LiteralPath $raw -Pattern 'p1570-early-cap:|p1570-early-loader:|p1570-early-stagger:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1570UploadRows=@(Select-String -LiteralPath $raw -Pattern 'p1570-upload:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.p1570GnssRows=@(Select-String -LiteralPath $raw -Pattern 'p1570-gnss-error:'|Select-Object -Last 24|ForEach-Object {$_.Line})
    $script:report.p1569SourceRows=@(Select-String -LiteralPath $raw -Pattern 'p1569-source:|p1569-switch-status:'|Select-Object -Last 48|ForEach-Object {$_.Line})
    $script:report.p1569LoaderRows=@(Select-String -LiteralPath $raw -Pattern 'p1569-loader:|p1569-stagger:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.p1569GnssRows=@(Select-String -LiteralPath $raw -Pattern 'p1569-gnss:'|Select-Object -Last 24|ForEach-Object {$_.Line})
    $script:report.protectRows=@(Select-String -LiteralPath $raw -Pattern 'p1568-protect:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.handoffRows=@(Select-String -LiteralPath $raw -Pattern 'p1568-handoff:|p1568-cc-passive:'|Select-Object -Last 48|ForEach-Object {$_.Line})
    $script:report.wdtRows=@(Select-String -LiteralPath $raw -Pattern 'p1567-wdt:|p1568-wdt-pd:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.bgRows=@(Select-String -LiteralPath $raw -Pattern 'p1566-bg:'|Select-Object -Last 40|ForEach-Object {$_.Line})
    $script:report.priorityRows=@(Select-String -LiteralPath $raw -Pattern 'p1566-priority:|p1566-priority-summary:'|Select-Object -Last 108|ForEach-Object {$_.Line})
    $script:report.cacheRows=@(Select-String -LiteralPath $raw -Pattern 'p15371-metal:|p15371-metal-hit:|p127141-metal-producer:|shaders cached in ' |Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.mirrorDeferRows=@(Select-String -LiteralPath $raw -Pattern 'p1566-mirror-defer:'|Select-Object -Last 24|ForEach-Object {$_.Line})
    $script:report.mirrorProbeRows=@(Select-String -LiteralPath $raw -Pattern 'p1565-mirror-probe:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.firstUploadRows=@(Select-String -LiteralPath $raw -Pattern 'p1564-first-upload:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.gnssIoRows=@(Select-String -LiteralPath $raw -Pattern 'p1561-gnss-io:'|Select-Object -Last 128|ForEach-Object {$_.Line})
    $script:report.drmRouteRows=@(Select-String -LiteralPath $raw -Pattern 'p1562-drm-route:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.posterFaultRows=@(Select-String -LiteralPath $raw -Pattern 'p1562-poster-fault:|p1562-poster-image:|p1563-poster-exception:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.posterMpsRows=@(Select-String -LiteralPath $raw -Pattern 'native-metal-p11:|native-metal-p12:|native-metal-p1mps:|p1562-poster-burst:'|Select-Object -Last 128|ForEach-Object {$_.Line})
    $script:report.windowRows=@(Select-String -LiteralPath $raw -Pattern 'p1563-big-window:|p1563-poster-window:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.attachRows=@(Select-String -LiteralPath $raw -Pattern 'p1563-attach:|p1563-attach-close:'|Select-Object -Last 40|ForEach-Object {$_.Line})
    $script:report.cacheReasonRows=@(Select-String -LiteralPath $raw -Pattern 'p1563-cache:|p1567-cache:'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.cacheCadenceRows=@(Select-String -LiteralPath $raw -Pattern 'p1535-status:'|Select-Object -Last 16|ForEach-Object {$_.Line})
    $script:report.drmDenyRows=@(Select-String -LiteralPath $raw -Pattern 'p1561-drm-deny:|p12711-describe:|p12711-mali-import:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.importRows=@(Select-String -LiteralPath $raw -Pattern '^p12710-import:|^hakios-gl: frame .*textures refilled'|Select-Object -Last 32|ForEach-Object {$_.Line})
    $script:report.posterRows=@(Select-String -LiteralPath $raw -Pattern 'p1560-metal-dict:|P1 userDictionary SPI:|PridePoster.*(SIGABRT|SIGSEGV|unrecognized selector|exception is thrown|spawned with pid|service has crashed)|^userabort: PridePoster|^ustacks: PridePoster|p1560-burst:'|Select-Object -Last 64|ForEach-Object {$_.Line})
    $script:report.gnssStatusRows=@(Select-String -LiteralPath $raw -Pattern 'p1558-gnss-status:'|Select-Object -Last 12|ForEach-Object {$_.Line})
    $script:report.hidDispatchRows=@(Select-String -LiteralPath $raw -Pattern '^p1558-hid:'|Select-Object -Last 40|ForEach-Object {$_.Line})
    $script:report.wrapEntryRows=@(Select-String -LiteralPath $raw -Pattern '^p1558-wrap-entry:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.wrapHookRows=@(Select-String -LiteralPath $raw -Pattern '^p1556-wrap-hook:|^p1557-hook-ready:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.floorIoRows=@(Select-String -LiteralPath $raw -Pattern '^p1556-floor-io:'|Select-Object -Last 16|ForEach-Object {$_.Line})
    $script:report.wrapStageRows=@(Select-String -LiteralPath $raw -Pattern '^p1555-wrap-stages:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.demandRows=@(Select-String -LiteralPath $raw -Pattern '^p1554-demand:'|Select-Object -Last 24|ForEach-Object {$_.Line})
    $script:report.producerRows=@(Select-String -LiteralPath $raw -Pattern 'p155[34]-wrap(?:-kernel|-caller|-coverage)?:|p1554-publish:'|Select-Object -Last 128|ForEach-Object {$_.Line})
    $script:report.producerCoverage=if(@($script:report.callers|Where-Object {$_.valid -eq '1' -and [uint64]$_.frames -gt 0}).Count){'RETAINED_CALLSITE_NOT_SEAL'}elseif(@($script:report.producerRows|Where-Object {$_ -match 'p155[34]-wrap-caller:'}).Count){'SERIAL_CALLSITE_NOT_SEAL'}elseif($script:report.extent.Count -and (Number $script:report.extent[0] 'count') -gt 0){'RETAINED_EXTENT_ONLY'}elseif($script:report.producerRows.Count){'PARTIAL_EXTENT_OR_CANDIDATE'}else{'NO_PRODUCER_ROWS'}
    $script:report.idKindRows=@(Select-String -LiteralPath $raw -Pattern '^p1553-idle-id:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.floorQueueRows=@(Select-String -LiteralPath $raw -Pattern '^p155[24]-floor:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.cpuTopLast=@(Select-String -LiteralPath $raw -Pattern '^cputop:'|Select-Object -Last 8|ForEach-Object {$_.Line})
    $script:report.metalLast=@(Select-String -LiteralPath $raw -Pattern 'p1547-metal-(function|compute|render):'|Select-Object -Last 12|ForEach-Object {$_.Line})
   }
  }catch{$script:report.logSummaryError=$_.Exception.Message}
  $script:report.lateWindowObserved=$false
  try{
   $last=$script:report.temperatures|Where-Object {$_.values.valid -eq '1' -and $_.values.sample -match '^[1-9]\d*$'}|Select-Object -Last 1
   if($last){
    $script:report.bootAgeLastSec=[double](Number $last.values 'sample')/26000000
    $script:report.lateWindowObserved=($script:report.bootAgeLastSec -ge 450)
   }
  }catch{$script:report.bootAgeSummaryError=$_.Exception.Message}
  $repPath=Join-Path $OutDir 'charger-protect.json'
  $script:report|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $repPath -Encoding UTF8
  try{
   $raw2=Join-Path $OutDir 'serial.log'
   $p1598Parser=Join-Path $PSScriptRoot 'p1598-poster-trace-parse.mjs'
   $node2=Get-Command node -ErrorAction SilentlyContinue
   if($node2 -and (Test-Path -LiteralPath $raw2 -PathType Leaf) -and (Test-Path -LiteralPath $p1598Parser -PathType Leaf)){
    & $node2.Source $p1598Parser $raw2 $OutDir --collector-report $repPath
    if($LASTEXITCODE -eq 0){
     $script:report.p1598PosterTrace.status='PARSED'
     $script:report.p1598PosterTrace.file='p1598-poster-trace.json'
     $script:report|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $repPath -Encoding UTF8
    }
   }
  }catch{$script:report.p1598PosterTrace.parserError=$_.Exception.Message}
  Write-Host "REPORT DIRECTORY: $OutDir"
  Write-Host "RESULT: $($script:report.status)"
 }
 return $(if($script:report.status -in @('OBSERVED_SHORT_SMOKE','OBSERVED_SHORT_SMOKE_BUCK_ONLY_NOT_CHARGING')){0}else{2})
}
# Entry point: no hidden device writes or automatic navigation.
if($PSBoundParameters.ContainsKey('ReplayDir')){
 if($PSBoundParameters.ContainsKey('Port') -or $PSBoundParameters.ContainsKey('OutDir') -or $PSBoundParameters.ContainsKey('Seconds') -or $DiagTrace){
  [Console]::Error.WriteLine('P1598_REPLAY_NO_LIVE_PARAMETERS');exit 2
 }
 try{Load-P1598Receipt $ReceiptPath -AllowLegacy:$AllowLegacyReceiptForReplay;Invoke-P1597Replay $ReplayDir;exit 0}catch{[Console]::Error.WriteLine($_.Exception.Message);exit 2}
}
if($AllowLegacyReceiptForReplay){[Console]::Error.WriteLine('P1598_LEGACY_RECEIPT_REPLAY_ONLY');exit 2}
try{Load-P1598Receipt $ReceiptPath;exit (Invoke-Smoke)}catch{[Console]::Error.WriteLine($_.Exception.Message);exit 2}
