import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {analyzePair,markdown} from './p1596-gpu-off-attribution.mjs';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'../..');
const tmp=fs.mkdtempSync(path.join(path.dirname(fileURLToPath(import.meta.url)),'.p1596-gpu-off-test-'));
const kernel='62595c6c42abfb3cc141a8408eb4b58a6eacc48f';
const installer='ef66da158a3427e8413a817c2416842273de7369';
const ticks=x=>Math.round(x*26000000);
const row=(i,time,ep,event,source=0,mask=0,aux=0)=>[
 i,ticks(time),ep,event,0,source.toString(16),mask.toString(16),0,0,0,aux,0].join(':');
function synth(dir,nonce,diag){
 fs.mkdirSync(dir);
 const events=[
  row(1,309.14,5,3),row(2,343.533,5,8,256,0,256),
  row(3,343.533,5,5,256),row(4,343.539145,5,6),
  row(5,344.194,5,9,0,32),row(6,353.217,5,9,0,48),
  row(7,354.221,5,9,0,32),row(8,405.328,5,9,0,256),
  row(9,406.334,6,3),row(10,412.559,6,8,32,0,32)
 ];
 const pages=[];
 for(let page=0;page<4;page++){
  const selected=[];
  for(let j=10-3*page;j>Math.max(0,10-3*(page+1));j--)selected.push(events[j-1]);
  pages.push({head:10,page,rows:selected.join(',')});
 }
 const report={boot:'model=test nonce='+nonce,status:'OBSERVED_SHORT_SMOKE',failure:null,
  elapsedMs:650000,hostWrites:0,after:{p1539_gpu_stats:{fault:'0',wake_failed:'0'}},
  lastP1591:{fault:'0',rollback_verified:'1'},lastP1596:{mif_fault:'0'}};
 if(diag)report.diagTrace={schema:1,batches:[{pages,clocks:[]}],
  last:{oldest:'1',next:'11',clock_next:'1',clock_capacity:'32',overwritten:'0'}};
 fs.writeFileSync(path.join(dir,'charger-protect.json'),JSON.stringify(report));
 fs.writeFileSync(path.join(dir,'P1590-JOB-AUDIT.txt'),'p1590-build: kernel_commit='+kernel+' installer_commit='+installer+'\n');
 const glTime=diag?344.301:352.566,bytes=diag?10921472:6912;
 const lines=[
  'p12714-gl-context: pid=18 proc=backboardd ctx=0xABC api=3 renderer=Mali',
  'p1575-burst: at='+ticks(343.108)+' span_ticks='+ticks(.507)+' poster_pct=45.9',
  'p1542-gpu-job: ticket=5 queued='+ticks(diag?344.185:352.549)+' job_end='+ticks(diag?344.187:352.555)+' next_grace=10000',
  'p1279-gl: ctx=0xABC last_us='+Math.round(glTime*1e6)+' frames=1 wall_us=123000',
  'p1279-upload: ctx=0xABC n='+(diag?3:1)+' bytes='+bytes+' teximage_us=2345',
  'p12713-ufs-io: op=R begin_ticks='+ticks(343.337)+' submit_pid=117 bytes=4096',
  'mali-power: up=344200ms awake=1 sleep=1 domain=1 job_age_ms=0 frame_age_ms=0 clock=260MHz',
  'mali-power: up=360000ms awake=1 sleep=1 domain=1 job_age_ms=0 frame_age_ms=0 clock=260MHz',
  'mali-power: up=400000ms awake=1 sleep=1 domain=1 job_age_ms=0 frame_age_ms=0 clock=260MHz',
  'g3d-lab: up=360000ms mode=3 domain=1 off_count=5 wake_count=5 off_pending_ms=0 fault=0'
 ];
 fs.writeFileSync(path.join(dir,'serial.log'),lines.join('\n'));
}
try{
 const a=path.join(tmp,'A'),b=path.join(tmp,'B');
 synth(a,'abcdef1234567890',false);synth(b,'abcd1234567890ef',true);
 const result=analyzePair(a,b);
 assert.equal(result.validity.paired,true);
 assert.equal(result.validity.traceComplete,true);
 assert.equal(result.B.trace.records,10);
 assert.deepEqual(result.B.trace.holes,[]);
 assert.equal(result.B.focus342to406.ufsWake.source,'UFS');
 assert.equal(result.B.focus342to406.ufsWake.restoreMs,6.145);
 assert.equal(result.B.focus342to406.gpuOffUnmet.seconds,61.134);
 assert.deepEqual(result.B.focus342to406.gpuOffUnmet.masks,[32,48]);
 assert.equal(result.B.focus342to406.powerAwake1,3);
 assert.equal(result.B.focus342to406.ticket5.grouping.owner,'backboardd');
 assert.equal(result.B.focus342to406.ticket5.kernelSubmitterPid,'UNKNOWN');
 assert.equal(result.B.focus342to406.ufsNearWake[0].below256KiBThreshold,true);
 assert.equal(result.A.trace.complete,false);
 assert(markdown(result).includes('61.134'));
 console.log('PASS synthetic: trace pages, E_WAKE/UFS, merge changing GPU+PSR masks, 6.145ms restore, Mali samples, GL context, unknown submitter');
 const bad=JSON.parse(fs.readFileSync(path.join(b,'charger-protect.json')));
 bad.diagTrace.batches[0].pages[0].rows=bad.diagTrace.batches[0].pages[0].rows.replace(/^10:/,'99:');
 fs.writeFileSync(path.join(b,'charger-protect.json'),JSON.stringify(bad));
 assert.equal(analyzePair(a,b).validity.traceComplete,false);
 console.log('PASS fail-closed: malformed page envelope never complete');
 bad.diagTrace.batches[0].pages[0].rows=bad.diagTrace.batches[0].pages[0].rows.replace(/^99:/,'10:');
 fs.writeFileSync(path.join(b,'charger-protect.json'),JSON.stringify(bad));
 bad.boot=JSON.parse(fs.readFileSync(path.join(a,'charger-protect.json'))).boot;
 fs.writeFileSync(path.join(b,'charger-protect.json'),JSON.stringify(bad));
 assert.equal(analyzePair(a,b).validity.paired,false);
 console.log('PASS provenance: duplicate nonce rejects paired comparison');
 const realA=path.join(root,'logs/v2-hostv2-A'),realB=path.join(root,'logs/v2-hostv2-B');
 if(fs.existsSync(path.join(realA,'charger-protect.json'))&&fs.existsSync(path.join(realB,'charger-protect.json'))){
  const actual=analyzePair(realA,realB),focus=actual.B.focus342to406;
  assert.equal(actual.validity.paired,true);
  assert.equal(actual.B.trace.complete,true);
  assert.equal(actual.B.trace.records,345);
  assert.equal(actual.B.trace.clockRecords,12);
  assert.equal(actual.B.trace.invalid,0);
  assert.equal(actual.B.mif.low295to475.totalLowSeconds,83.80337);
  assert.equal(actual.B.mif.low295to475.percentOfWindow,46.557);
  assert(Math.abs(focus.gpuOffUnmet.seconds-61.133774)<.00001);
  assert.equal(focus.powerAwake1,13);
  assert.equal(focus.gpuPowerSamplesDuringBlock,13);
  assert.equal(focus.ufsWake.source,'UFS');
  assert.equal(focus.ufsWake.restoreMs,6.145);
  assert.equal(focus.owners[0].process,'backboardd');
  assert.equal(focus.owners[0].pid,18);
  assert.equal(focus.ticket5.grouping.bytes,10921472);
  assert.equal(actual.A.focus342to406.ticket5.grouping.bytes,6912);
  assert.equal(focus.ticket5.kernelSubmitterPid,'UNKNOWN');
  assert(actual.B.focus342to406.ufsNearWake.some(x=>x.pid===117&&x.bytes===4096&&x.below256KiBThreshold));
  console.log('PASS real v2 A/B: 345/345 trace, 12 clocks, 61.133774s GPU-off blocker, 13/13 Mali awake snapshots, 83.80337s LOW, UFS vs GPU5');
 }else console.log('SKIP real v2 logs unavailable in CI');
 const oldA=path.join(root,'logs/v1-hostv2-A'),oldB=path.join(root,'logs/v1-hostv2-B');
 if(fs.existsSync(path.join(oldA,'charger-protect.json'))&&fs.existsSync(path.join(oldB,'charger-protect.json'))){
  const old=analyzePair(oldA,oldB);
  assert.equal(old.B.trace.complete,false);
  assert.equal(old.B.focus342to406.gpuOffUnmet,null);
  console.log('PASS v1 partial trace: no false exact blocker inference');
 }
}finally{fs.rmSync(tmp,{recursive:true,force:true});}
