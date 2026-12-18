import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {analyze,markdown} from './p1596-pride-crash-lease.mjs';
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
 const rows=[];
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
 const ipsDir=path.join(tmp,'copied-crashes');fs.mkdirSync(ipsDir);
 fs.writeFileSync(path.join(ipsDir,'PridePosterExtension-test.ips'),
  JSON.stringify({procName:'PridePosterExtension',exception:{type:'EXC_BAD_ACCESS'},faultingThread:0,
   threads:[{threadState:{pc:{value:'0xabc'},far:{value:'0xdef'}},frames:[{symbol:'MPSImage+0x123',imageIndex:0,imageOffset:291}]}],
   usedImages:[{name:'MPSImage',uuid:'1111-2222'}]}));
 const withIps=analyze(A,B,ipsDir);
 assert.equal(withIps.B.pride.crashReport.faultContextAvailable,true);
 assert.equal(withIps.B.pride.crashReport.rootCauseProved,false);
 assert.equal(withIps.B.pride.crashReport.files[0].pc,'0xabc');
 assert.equal(withIps.B.pride.crashReport.files[0].far,'0xdef');
 assert.equal(withIps.B.pride.crashReport.files[0].firstFrame.imageName,'MPSImage');
 console.log('PASS synthetic: copied .ips yields PC, FAR, first-frame and UUID, not asserted as root cause');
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
}finally{fs.rmSync(tmp,{recursive:true,force:true});}
