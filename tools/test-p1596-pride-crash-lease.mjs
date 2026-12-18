import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {analyze,markdown} from './p1596-pride-crash-lease.mjs';
import {analyzePrideResources} from './p1596-pride-resource-trace.mjs';
const parent=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'../..');
const tmp=fs.mkdtempSync(path.join(path.dirname(fileURLToPath(import.meta.url)),'.p1596-pride-lease-test-'));
const K='62595c6c42abfb3cc141a8408eb4b58a6eacc48f';
const I='ef66da158a3427e8413a817c2416842273de7369';
const T=26000000;
const baseWall=1797509784,offset=baseWall-17;
const tick=s=>Math.round(s*T);
const stamp=s=>new Date((offset+s)*1000).toISOString().replace('T',' ').replace('Z','');
function make(dir,nonce,stop,withCrash){
 fs.mkdirSync(dir);
 const report={boot:'s9 nonce='+nonce,status:stop?'STOPPED_THERMAL':'OBSERVED_SHORT_SMOKE',
  failure:stop?'RAPID_RISE':null,hostWrites:0,elapsedMs:stop?283397:654013,bootAgeLastSec:stop?343.971:736.04,
  lastP1591:{input_ma:stop?'900':'475',active:stop?'1':'0',rollback_verified:stop?'0':'1',fault:'0',guard:'0'},
  lastP1596:{mif_fault:'0'},after:{p1539_gpu_stats:{fault:'0',wake_failed:'0'}}};
 fs.writeFileSync(path.join(dir,'charger-protect.json'),JSON.stringify(report));
 fs.writeFileSync(path.join(dir,'P1590-JOB-AUDIT.txt'),'p1590-build: kernel_commit='+K+' installer_commit='+I+'\n');
 const rows=['usb: kern.hakios.p1273_boot_identity = version=1 nonce='+nonce];
 if(withCrash){
  for(const s of [17,22]){
   const wall=baseWall+s-17;
   rows.push('p1585-xpc-clock: at='+tick(s)+' before='+tick(s-5)+
    ' clock_begin='+tick(s)+' clock_end='+tick(s)+' wall_sec='+wall+
    ' wall_usec=0 offset_sec=0 valid=1 numer=500 denom=13');
  }
  rows.push(
   'p12714-gl-context: pid=18 proc=backboardd ctx=0xCTX api=3',
   'p1542-gpu-job: ticket=5 queued='+tick(343)+' job_end='+tick(343.05)+' next_grace=15000',
   'p1279-gl: ctx=0xCTX last_us=343386777 frames=1 wall_us=100000',
   'p1279-upload: ctx=0xCTX n=3 bytes=10921472',
   'com.apple.xpc.launchd|'+stamp(348)+' (pid/121/com.apple.PridePoster.PridePosterExtension [144]) <Notice>: service spawned with pid 144',
   'cputop: 348 s: 124% in all: PridePosterExtension[144] 99%',
   'cputop-meta: ticks='+tick(348),
   'HakiosMetal[PridePosterExtension 144]: P12751 layout source=MTLDeviceSPI os=20F66 bool=B ABI=1 reason=installed',
   'HakiosMetal[PridePosterExtension 144]: p1562-poster-image: pid=144 cache_base=100000 cache_length=2097152 scope=same_boot_symbolication',
   'HakiosMetal[PridePosterExtension 144]: native-metal-p11: stack[3]=MPSImage+0x21c0',
   'HakiosMetal[PridePosterExtension 144]: native-metal-p1mps: command=0xABC read=2 entries=1 committed=0',
   'HakiosMetal[PridePosterExtension 144]: native-metal-p11: userdict-return command=0xABC',
   'com.apple.xpc.launchd|'+stamp(350)+' (pid/121/com.apple.PridePoster.PridePosterExtension [144]) <Notice>: exited due to SIGSEGV | sent by exc handler[144]',
   'com.apple.xpc.launchd|'+stamp(350.4)+' (pid/121/com.apple.PridePoster.PridePosterExtension [145]) <Notice>: service spawned with pid 145',
   'p1279-gl: ctx=0xCTX last_us=351000000 frames=1',
   'p1279-upload: ctx=0xCTX n=43 bytes=95889472',
   'cputop: 351 s: 30% in all: PridePosterExtension[145] 20%',
   'cputop-meta: ticks='+tick(351),
   'mali-power: up=349000ms domain=1 awake=1 job_age_ms=80',
   'p1542-gpu-job: ticket=6 off_at='+tick(395)+' queued='+tick(412)+' job_end='+tick(412.5),
  );
 }
 fs.writeFileSync(path.join(dir,'serial.log'),rows.join('\n'));
}
try{
 const A=path.join(tmp,'A'),B=path.join(tmp,'B');
 make(A,'123456789abcdef0',true,false);
 make(B,'fedcba9876543210',false,true);
 const result=analyze(A,B);
 assert.equal(result.pair.accepted,false);
 assert.equal(result.A.charger.classification,'UNVERIFIED_AFTER_STOP');
 assert.equal(result.A.charger.realTimeCurrentLease,'UNKNOWN_NOT_MEASURED');
 assert.equal(result.A.charger.requireSafeReadBeforeAnotherTest,true);
 assert.equal(result.B.pride.crashCount,1);
 assert.equal(result.B.pride.allEightRepeatedMpsSignature,true);
 assert.equal(result.B.pride.crashes[0].pid,144);
 assert.equal(result.B.pride.crashes[0].bootSec,350);
 assert.equal(result.B.pride.crashes[0].spawnToCrashSec,2);
 assert.equal(result.B.pride.crashes[0].nextSpawn.secAfterCrash,.4);
 assert.equal(result.B.pride.crashes[0].matchedMetal.userDictionaryReturn,true);
 assert.equal(result.B.pride.crashes[0].matchedMetal.sameCommandBuffer,true);
 assert.equal(result.B.pride.crashes[0].matchedMetal.mpsStack.length,1);
 assert.equal(result.B.gpu.largeGlGroups.length,2);
 assert.equal(result.B.gpu.gpuOffLessLastGlSec,44);
 assert.equal(result.B.pride.crashReport.status,'NO_IPS_OR_CRASH_FILES');
 assert.equal(result.B.pride.estimatedCpu.cpuTimeActualSec,null);
 assert(markdown(result).includes('UNVERIFIED_AFTER_STOP'));
 console.log('PASS synthetic: separate nonce, stopped A lease unknown, anchored XPC crash, MPS signature, relaunch, GL grouping');
 const nonce='fedcba9876543210', marker='usb: kern.hakios.p1273_boot_identity = version=1 nonce='+nonce;
 const row=(seq,event,values={})=>{
  const f={v:1,pid:144,seq,tid:'1099511627777',up_us:348000000+seq,event,q:0,c:0,t:0,parent:0,kind:0,ok:1,why:0,
   fmt:0,type:0,usage:0,storage:0,samples:0,mips:0,...values};
  return 'HakiosMetal[PridePosterExtension 144]: p1596-pride-resource: '+Object.entries(f).map(([k,v])=>k+'='+v).join(' ');
 };
 const traceRows=[
  row(1,'command_create',{q:1,c:2}),row(2,'texture_create',{t:3,kind:1,fmt:80,samples:1,mips:1}),
  row(3,'dict_enter',{q:1,c:2}),row(4,'dict_return',{q:1,c:2}),row(5,'texture_bind',{q:1,c:2,t:3,kind:1}),
  row(6,'commit_request',{q:1,c:2}),row(7,'owners_release',{q:1,c:2,why:1}),row(8,'submit_return',{q:1,c:2,ok:0,why:1}),
  row(10,'budget',{kind:4,ok:0,why:1})];
 const within=[marker,'spawn',...traceRows,'exit'];
 const synth={spawns:[{pid:144,line:2}],crashes:[{pid:144,line:within.length}],nonce};
 const witness=analyzePrideResources(within,synth);
 assert.equal(witness.status,'OBSERVED_BRIDGE_ROWS');
 assert.equal(witness.processes[0].rows[0].tid,'1099511627777');
 assert.equal(witness.processes[0].pairs.length,1);
 assert.equal(witness.processes[0].pairs[0].commandCreateObserved,true);
 assert.equal(witness.processes[0].pairs[0].textureCreateObserved,true);
 assert.equal(witness.processes[0].missingSequenceCount,1);
 assert.deepEqual(witness.processes[0].bucketsSuppressed,[4]);
 assert.equal(analyzePrideResources(within,{...synth,distinctBoot:false}).status,'UNVERIFIED_BOOT');
 assert.equal(analyzePrideResources(within,{...synth,nonce:'123456789abcdef0'}).status,'UNVERIFIED_BOOT');
 assert.equal(analyzePrideResources(within,{...synth,spawns:[]}).status,'NO_VERIFIED_PID_LIFECYCLE');
 assert.equal(analyzePrideResources([...within,marker.replace(nonce,'123456789abcdef0')],synth).status,'UNVERIFIED_BOOT');
 const rawTrace=(more)=>analyzePrideResources([marker,'spawn',...more,'exit'],{nonce,spawns:synth.spawns});
 assert.equal(rawTrace([row(1,'command_create',{pid:145,q:1,c:2})]).rejectedRows,1);
 assert.equal(rawTrace([row(1,'command_create',{q:1,c:2}).replace(' mips=0','')]).rejectedRows,1);
 assert.equal(rawTrace([row(1,'command_create',{q:1,c:2}),row(1,'commit_request',{q:1,c:2})]).processes[0].inputStatus,'AMBIGUOUS_SEQUENCE_OR_CLOCK');
 assert.equal(rawTrace([row(1,'command_create',{q:1,c:2}),row(2,'dict_return',{q:1,c:2,up_us:1})]).processes[0].inputStatus,'AMBIGUOUS_SEQUENCE_OR_CLOCK');
 const failedFactory=rawTrace([row(1,'texture_create',{kind:2,ok:0,why:3})]);
 assert.equal(failedFactory.processes[0].pairs.length,0);
 assert.equal(failedFactory.processes[0].rows[0].why,3);
 const missingIdentity=rawTrace([row(1,'command_create',{q:1,c:2}),row(2,'identity_gap',{kind:3,ok:0,why:1}),
  row(3,'texture_bind',{q:1,c:2,kind:1})]).processes[0];
 assert.equal(missingIdentity.identityGapCount,1);
 assert.equal(missingIdentity.unknownTextureBinds,1);
 assert.equal(missingIdentity.pairs.length,0);
 assert.equal(missingIdentity.coverage,'KNOWN_GAP_OR_CAP');
 assert.equal(rawTrace([row(1,'command_create',{q:1,c:2}).replace(' q=1',' q=1=2')]).rejectedRows,1);
 const serial=path.join(B,'serial.log');
 const original=fs.readFileSync(serial,'utf8');
 const exitLine=original.split('\n').find(l=>l.includes('exited due to SIGSEGV'));
 fs.writeFileSync(serial,original.replace(exitLine,[...traceRows,exitLine].join('\n')));
 try{
  const integrated=analyze(A,B);
  assert.equal(integrated.A.pride.resourceTrace.status,'NOT_CAPTURED');
  assert.equal(integrated.B.pride.resourceTrace.status,'OBSERVED_BRIDGE_ROWS');
  assert.equal(integrated.B.pride.resourceTrace.processes[0].pairs[0].texture,3);
  assert(markdown(integrated).includes('Bridge resource trace: **OBSERVED_BRIDGE_ROWS**'));
 }finally{fs.writeFileSync(serial,original);}
 console.log('PASS Pride resource trace: boot identity, PID lifetime, explicit bind, loss, clock, malformed, CLI integration');
 const ipsDir=path.join(tmp,'copied-crashes');fs.mkdirSync(ipsDir);
 const nested=path.join(B,'crash','nested'),legacy=path.join(B,'crash-reports');
 fs.mkdirSync(nested,{recursive:true});fs.mkdirSync(legacy);
 const payload={procName:'PridePosterExtension',pid:144,
  procPath:'/System/Library/PrivateFrameworks/PridePoster.framework/PlugIns/PridePosterExtension.appex/PridePosterExtension',
  codeSigningID:'com.apple.PridePoster.PridePosterExtension',
  procLaunch:stamp(348)+' +0000',captureTime:stamp(350.005)+' +0000',uptime:350,
  procStartAbsTime:tick(348),procExitAbsTime:tick(350),
  osVersion:{build:'20F66'},exception:{type:'EXC_BAD_ACCESS',signal:'SIGSEGV'},faultingThread:0,
  termination:{namespace:'SIGNAL',code:11,byPid:144},
  threads:[{id:558,triggered:true,threadState:{pc:{value:'0x110123'},far:{value:24}},
   frames:[{symbol:'MPSAutoCache',imageIndex:0,imageOffset:291}]}],
  sharedCache:{base:0x100000,size:0x200000,uuid:'e5420db3-30d0-33aa-8b7e-05b5038bb46d'},
  usedImages:[{name:'MPSCore',uuid:'93900a3d-5f3f-34ba-8478-8b721c2b8ae3',base:0x110000,size:0x1000}]};
 const writeIps=(dir,name,change=()=>{})=>{
  const body=structuredClone(payload);change(body);
  const header={app_name:'PridePosterExtension',bug_type:'309',timestamp:stamp(380)+' +0000'};
  fs.writeFileSync(path.join(dir,name),JSON.stringify(header)+'\n'+JSON.stringify(body,null,2)+'\n');
 };
 writeIps(nested,'.PridePosterExtension-ok.ips');
 writeIps(legacy,'PridePosterExtension-duplicate.ips'); // byte-for-byte copy must not count twice
 writeIps(ipsDir,'PridePosterExtension-old.ips',b=>{
  b.procLaunch='2025-12-01 00:00:00.000 +0000';b.captureTime='2025-12-01 00:00:02.000 +0000';
 });
 writeIps(ipsDir,'PridePosterExtension-wrong-process.ips',b=>{b.procName='AnotherProcess';});
 writeIps(ipsDir,'PridePosterExtension-wrong-pid.ips',b=>{b.pid=999;});
 writeIps(ipsDir,'PridePosterExtension-wrong-cache.ips',b=>{b.sharedCache.base=0x200000;});
 writeIps(ipsDir,'PridePosterExtension-wrong-build.ips',b=>{b.osVersion.build='21A123';});
 writeIps(ipsDir,'PridePosterExtension-wrong-uptime.ips',b=>{b.uptime=12;});
 writeIps(ipsDir,'PridePosterExtension-invalid-pc.ips',b=>{b.threads[0].threadState.pc={matchesCrashFrame:1};});
 writeIps(ipsDir,'PridePosterExtension-unmapped-pc.ips',b=>{b.threads[0].threadState.pc={value:'0x220123'};});
 const withIps=analyze(A,B,ipsDir),report=withIps.B.pride.crashReport;
 const byName=s=>report.files.find(f=>f.file.endsWith(s));
 assert.equal(withIps.A.pride.crashReport.faultContextAvailable,false);
 assert.equal(report.status,'MATCHED_FAULT_CONTEXT');
 assert.equal(report.faultContextAvailable,true);
 assert.equal(report.matchedReportCount,3);
 assert.equal(report.rootCauseProved,false);
 const ok=byName('-ok.ips');
 assert.equal(ok.pc,0x110123);
 assert.equal(ok.far,24);
 assert.equal(ok.firstFrame.imageName,'MPSCore');
 assert.equal(ok.match.crashBootSec,350);
 assert.equal(ok.match.bootNonce,'fedcba9876543210');
 assert.equal(ok.matchedFaultContextAvailable,true);
 assert.equal(byName('duplicate.ips'),undefined);
 assert.equal(byName('-old.ips').match.reason,'NO_SAME_PID_LAUNCH_EXIT_TIME');
 assert.equal(byName('-wrong-process.ips').match.reason,'EXECUTABLE_MISMATCH');
 assert.equal(byName('-wrong-pid.ips').match.reason,'NO_SAME_PID_LAUNCH_EXIT_TIME');
 assert.equal(byName('-wrong-build.ips').match.reason,'NO_MATCHING_PROCESS_OS_BUILD');
 assert.equal(byName('-wrong-cache.ips').match.reason,'NO_MATCHING_PROCESS_SHARED_CACHE');
 assert.equal(byName('-wrong-uptime.ips').match.reason,'INCOMPATIBLE_REPORT_UPTIME');
 assert.equal(byName('-invalid-pc.ips').pc,null);
 assert.equal(byName('-invalid-pc.ips').matchedFaultContextAvailable,false);
 assert.equal(byName('-unmapped-pc.ips').pcMatchesMappedFrame,false);
 assert.equal(withIps.B.pride.crashes[0].matchedMetal.pcAndFar,'MATCHED_SAME_BOOT_IPS');
 assert.equal(withIps.conclusions.rootCause,'MATCHED_FAULT_SITE_ONLY_CAUSE_UNPROVEN');
 assert(markdown(withIps).includes('0x110123 / 0x18'));
 assert(!markdown(withIps).includes('0x220123 / 0x18'));
 const conflictName='PridePosterExtension-conflict.ips';
 writeIps(ipsDir,conflictName,b=>{b.threads[0].threadState.far={value:28};});
 try{
  const conflicts=analyze(A,B,ipsDir).B.pride.crashReport;
  assert.equal(conflicts.faultContextAvailable,false);
  assert.equal(conflicts.files.filter(f=>f.match.reason==='CONFLICTING_FAULT_CONTEXT_FOR_CAPTURED_EXIT').length,2);
 }finally{fs.unlinkSync(path.join(ipsDir,conflictName));}
 console.log('PASS paired .ips: hidden, nested, two-object, dedup, stale/mislabeled/PID/build/cache/uptime/PC/conflict gates');
 const serialPath=path.join(B,'serial.log');
 const originalSerial=fs.readFileSync(serialPath,'utf8');
 fs.writeFileSync(serialPath,originalSerial.replace('userdict-return command=0xABC','userdict-return command=0xBAD'));
 assert.equal(analyze(A,B).B.pride.allEightRepeatedMpsSignature,false);
 fs.writeFileSync(serialPath,originalSerial);
 console.log('PASS false attribution gate: different command pointer cannot match a SIGSEGV signature');
 const bad=JSON.parse(fs.readFileSync(path.join(A,'charger-protect.json')));
 bad.boot='s9 nonce=fedcba9876543210';
 fs.writeFileSync(path.join(A,'charger-protect.json'),JSON.stringify(bad));
 assert.equal(analyze(A,B).provenance.separateBootNonce,false);
 assert.equal(analyze(A,B).B.pride.crashReport.faultContextAvailable,false);
 console.log('PASS provenance: same nonce not accepted');
 bad.boot='s9 nonce=123456789abcdef0';
 fs.writeFileSync(path.join(A,'charger-protect.json'),JSON.stringify(bad));
 fs.writeFileSync(path.join(B,'p1596-hostv2-analysis.json'),JSON.stringify({kernelSha:'0'.repeat(40)}));
 assert.throws(()=>analyze(A,B),/SIDECAR_KERNEL_MISMATCH/);
 console.log('PASS fail-closed: inconsistent sidecar SHA rejected');
 const realA=path.join(parent,'logs/v3-hostv2-A'),realB=path.join(parent,'logs/v3-hostv2-B');
 if(fs.existsSync(path.join(realA,'charger-protect.json'))&&fs.existsSync(path.join(realB,'charger-protect.json'))){
  const real=analyze(realA,realB);
  assert.equal(real.pair.accepted,false);
  assert.equal(real.A.charger.classification,'UNVERIFIED_AFTER_STOP');
  assert.equal(real.B.traceComplete,true);
  assert.equal(real.B.traceRecords,371);
  assert.equal(real.B.pride.crashCount,8);
  assert.equal(new Set(real.B.pride.crashes.map(x=>x.pid)).size,8);
  assert.equal(real.B.pride.allEightRepeatedMpsSignature,true);
  assert(Math.abs(real.B.pride.firstCrashBootSec-348.919)<.01);
  assert(Math.abs(real.B.pride.lastCrashBootSec-382.080)<.01);
  assert.equal(real.B.gpu.largeGlGroups.length,7);
  assert.equal(real.B.gpu.glContextOwners[0].pid,18);
  assert.equal(real.B.gpu.gpuOffLessLastGlSec,15.02);
  assert.equal(real.B.pride.crashReport.status,'NO_IPS_OR_CRASH_FILES');
  assert.equal(real.conclusions.rootCause,'UNKNOWN_NO_PC_FAR_CRASHED_THREAD');
  console.log('PASS real v3 A/B: 8 crashes, all MPS dictionary signatures, 7 large GL groups, MALI #5, A lease not verified');
 }else console.log('SKIP real v3 logs unavailable in CI');
 const v4A=path.join(parent,'logs/v4-hostv2-A'),v4B=path.join(parent,'logs/v4-hostv2-B');
 if(fs.existsSync(path.join(v4A,'crash/PridePosterExtension-2026-12-19-000408.ips'))&&
    fs.existsSync(path.join(v4B,'charger-protect.json'))){
  const v4=analyze(v4A,v4B),ar=v4.A.pride.crashReport;
  const matched=ar.files.filter(f=>f.matchedFaultContextAvailable);
  assert.equal(v4.A.pride.crashCount,10);
  assert.equal(v4.B.pride.crashCount,9);
  assert.equal(matched.length,1);
  assert.equal(matched[0].pid,151);
  assert.equal(matched[0].threadId,1507);
  assert.equal(matched[0].firstFrame.imageOffset,0x41b9c);
  assert.equal(matched[0].far,0x18);
  assert.equal(matched[0].match.crashBootSec,355.105974);
  assert.equal(ar.files.find(f=>f.pid===385).matchedFaultContextAvailable,false);
  assert.equal(v4.B.pride.crashReport.faultContextAvailable,false);
  console.log('PASS real v4: A PID 151 attributed, old PID 385 unmatched, B 9 exits / no Pride IPS, clock jump handled');
 }else console.log('SKIP real v4 logs unavailable in CI');
}finally{fs.rmSync(tmp,{recursive:true,force:true});}
