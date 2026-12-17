import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {seqCoverage,mandatoryMif,windowEstimate} from './p1596-hostv2-coverage.mjs';
import {analyzeSerial,TICKS_PER_SEC as T} from './p1596-diag-serial.mjs';
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'p1596-hostv2-'));
const parse=(source,out)=>spawnSync(process.execPath,[path.resolve('tools/p1596-diag-parse.mjs'),source,out],{encoding:'utf8'});
const fields=(seq,event,stage,src,aux,ticks,dt=0,ep=1)=>({seq,ev:event,stage,src,aux,ticks,dt,ep,rc:0,from:0,to:0});
try{
 const wakeStart=200*T,entry=2;
 const events=[
   fields(1,3,0,0,0,wakeStart-43*T),
   fields(2,8,0,0x12,2,wakeStart+10),
   fields(3,5,0,0x12,2,wakeStart+30),
   ...[0,1,2,3,4].map(i=>fields(4+i,2,9,0,0,wakeStart+1000*(i+1),1000)),
   fields(9,6,0,0,0,wakeStart+6500)
 ];
 const anchors=[
  'p1585-xpc-clock: at=26000000 before=25900000 clock_begin=26000000 clock_end=26000010 wall_sec=1797489800 wall_usec=0 offset_sec=0 valid=1 numer=500 denom=13',
  'p1585-xpc-clock: at=52000000 before=51900000 clock_begin=52000000 clock_end=52000010 wall_sec=1797489801 wall_usec=0 offset_sec=0 valid=1 numer=500 denom=13'
 ];
 const job='p1542-gpu-job: ticket=1 off_at=4990000000 wake_begin='+wakeStart+
   ' wake_end='+(wakeStart+7000)+' job_end='+(wakeStart+10000)+
   ' owner=1 queued='+(wakeStart-2000)+' fragment=0 input_quiet=1 next_grace=15000';
 const serial=[...anchors,job,
   'p12710-surface: ctx=0x99 id=205 w=128 h=54 stride=128 alloc=6912 format=41303038',
   'p1279-gl: ctx=0x99 first_us=150000000 last_us=200050000 frames=1 wall_us=24000',
   'p1279-upload: ctx=0x99 n=1 bytes=6912 teximage_us=3900',
   'cputop: 198 s: 30% in all: PosterBoard[123] 20% backboardd[18] 10%'].join('\n');
 const toy=analyzeSerial(serial,events,{status:'OBSERVED_SHORT_SMOKE',temperatures:[]});
 assert.equal(toy.jobs.length,1);
 assert.equal(toy.jobs[0].trace.complete,true);
 assert.equal(toy.jobs[0].trace.firstSource,'TOUCH');
 assert.equal(toy.jobs[0].trace.sourceMask,0x12);
 assert.equal(toy.jobs[0].trace.mifSteps,5);
 assert.equal(toy.jobs[0].gl.uploadBytes,6912);
 assert.equal(toy.jobs[0].surface.id,205);
 assert.equal(toy.jobs[0].posterBefore.posterPeakPercent,20);
 assert.equal(toy.timer.threadOwner,'UNKNOWN');
 const incomplete=analyzeSerial(serial,events.filter(x=>x.ev!==6),{});
 assert.equal(incomplete.jobs[0].trace.complete,false);
 assert.equal(incomplete.jobs[0].trace.restoreMs,null);
 assert.equal(analyzeSerial(null,[],{}).status,'NO_SERIAL_LOG');
 console.log('PASS Hostv2 synthetic: first source vs mask, restore stages, missing events, GL, clock and timer UNKNOWN');

 // Real logs are optional in CI and never modified. When mounted locally,
 // require the invariants derived from the actual two P1596-DIAG captures.
 const root=path.resolve('..','logs');
 const names=['rev1596-20261216-232534','rev1596-20261216-234740'];
 const real=names.map(n=>path.join(root,n,'charger-protect.json'));
 if(real.every(fs.existsSync)){
  let complete=0,minute=0,large=0,ufs=0,clock=0;
  for(let i=0;i<real.length;i++){
   const outfile=path.join(tmp,'real-'+i+'.json');
   const p=parse(real[i],outfile);
   assert.equal(p.status,0,p.stderr);
   const r=JSON.parse(fs.readFileSync(outfile,'utf8'));
   assert.equal(r.schema,'p1596-diag-offline-v2');
   assert.equal(r.provenanceStatus,'MATCHED_DIAG_KERNEL');
   assert.equal(r.gpuJobs.length,5);
   assert.equal(r.timerEvidence.threadOwner,'UNKNOWN');
   complete+=r.gpuJobs.filter(j=>j.trace.complete&&j.trace.source==='MALI'&&j.trace.mifSteps===5).length;
   minute+=r.gpuJobs.filter(j=>j.classification==='MINUTE_SMALL').length;
   large+=r.gpuJobs.filter(j=>j.classification==='LARGE_UI_BURST'&&j.gl.uploadCount===3&&j.gl.uploadBytes===10921472).length;
   ufs+=r.wakeAndReentry.filter(e=>e.sourceMask===256).length;
   clock+=r.gpuJobs.filter(j=>j.utc?.includes('T06:4')).length;
   assert.equal(r.guardEvidence.status,'STOPPED_THERMAL');
   assert.equal(r.traceQuality.invalidRecords,0);
   for(const j of r.gpuJobs.filter(j=>!j.trace.complete))
    assert.notEqual(j.trace.reason,'COMPLETE');
  }
  assert.equal(complete,5,'five complete Mali/restore paths');
  assert.equal(minute,8,'eight minute-aligned UI jobs');
  assert.equal(large,2,'two big UI bursts');
  assert.equal(ufs,1,'one UFS wake in retained ring');
  assert.equal(clock,10);
  console.log('PASS Hostv2 real 232534 + 234740: 5 complete Mali, 8 minute UI, 2 large, 1 UFS; missing is UNKNOWN');
 }else console.log('SKIP real device logs (not present in CI); synthetic coverage retained');
 // Actual A/B fixtures are optional in CI; fail, don't silently skip a partial pair.
 const ab=['A','B'].map(n=>path.join(root,'hostv2-'+n,'charger-protect.json'));
 if(ab.some(fs.existsSync)){
  for(const [i,file] of ab.entries()){
   const out=path.join(tmp,'ab-'+i+'.json'),run=parse(file,out);
   assert.equal(run.status,0,run.stderr);
   const r=JSON.parse(fs.readFileSync(out,'utf8')),w=r.residencyAndThermal[1],q=r.traceQuality;
   assert.deepEqual(w.bootWindow,[150,295]);assert.equal(r.mifEvidence.readings.length,62);
   assert.equal(r.mifEvidence.invalid,0);assert.equal(r.provenanceStatus,'MATCHED_DIAG_KERNEL');
   assert.equal(w.clockResidencyPercent,null);assert.equal(r.timerEvidence.threadOwner,'UNKNOWN');
   const [lo,hi]=w.mandatoryMif.fullWindowEstimatePercent;
   assert(lo<=75&&hi>=75);assert(hi-lo<3);
   if(!i){
    assert.equal(r.guardEvidence.failure,'RAPID_RISE');assert.equal(q.captureMode,'NO_BURSTS');
    assert.equal(w.burstOnly.governorResidencyPercent,null);assert(lo>74.7&&hi<77.9);
   }else{
    assert.equal(r.guardEvidence.status,'STOPPED_INCOMPLETE');
    assert.equal(r.guardEvidence.gpuSnapshot.status,'GPU_SNAPSHOT_BUSY');
    assert.equal(r.guardEvidence.gpuSnapshot.fault,null);
    assert.equal(w.burstOnly.measurementSpanSeconds,121.02);assert.equal(w.burstOnly.governorResidencyPercent,73.62);
    assert.deepEqual([q.traceRecords,q.clockRecords,q.pagesChangedDuringRead,q.missingSeqInsideObservedRange],[113,12,2,0]);
    assert.deepEqual(q.sampledRing.trace.missing,[[1,47]]);assert.deepEqual(q.sampledRing.clock.missing,[]);
    assert.equal(q.finalHeadAtStopKnown,false);assert(lo>73.9&&hi<76);
    assert.equal(r.gpuJobs.filter(j=>j.trace.complete&&j.trace.source==='MALI'&&Number.isSafeInteger(j.trace.episode)).length,3);
    assert.equal(r.gpuJobs.at(-1).trace.source,'UNKNOWN');
   }
  }
  console.log('PASS real hostv2-A/B through parser CLI: common MIF, missing burst coverage, EBUSY, sequence tails and 3 Mali restores');
 }else console.log('SKIP real hostv2-A/B (not mounted)');
 assert.deepEqual(seqCoverage(96,102,[100,99,98,98,97,96]).missing,[[101,101]]);
 const cross=events.map(e=>({...e,episode:e.ev===8?2:1}));
 assert.equal(analyzeSerial(serial,cross,{}).jobs[0].trace.complete,false);
 // Timed host records use both sides of a counter read, not optional bursts.
 const temperatures=[90,91,99,101,109,111,119,121,129,131].map(s=>({
   sendMs:s*1000,receiveMs:s*1000+2,values:{valid:'1',age_ms:'500',sample:(s-.5)*T}}));
 const mifReadings=[90.5,100,110,120,130].map(s=>({sendMs:s*1000,receiveMs:s*1000+1,mif_ms:s*500}));
 const timed=mandatoryMif({mifReadings,temperatures},null);
 assert.equal(timed.readings.length,5);assert.equal(timed.readings[0].lo,89999);
 assert.equal(windowEstimate(timed,100,120).status,'BOUNDED_ESTIMATE_NOT_ACCEPTANCE');
 assert.equal(windowEstimate(timed,80,120).fullWindowEstimatePercent,null);
 assert.equal(windowEstimate(mandatoryMif({mifReadings:[...mifReadings,{sendMs:132000,receiveMs:132010,mif_ms:0}],temperatures},null),100,120).fullWindowEstimatePercent,null);
 console.log('PASS synthetic mandatory timing, unobserved endpoint/reset, episode mismatch and moving final head');
 // BOM handling is necessary on Windows; do not let JSON parse fail.
 const sample={status:'STOPPED_THERMAL',diagTrace:{schema:1,batches:[],first:{next:'1'},last:{next:'1',overwritten:'0'}}};
 const f=path.join(tmp,'bom.json'),o=path.join(tmp,'bom-out.json');
 fs.writeFileSync(f,'\uFEFF'+JSON.stringify(sample));
 const r=parse(f,o);assert.equal(r.status,0,r.stderr);
 assert.equal(JSON.parse(fs.readFileSync(o,'utf8')).serialEvidence.status,'NO_SERIAL_LOG');
 console.log('PASS Hostv2 missing serial and UTF-8 BOM');
}finally{fs.rmSync(tmp,{recursive:true,force:true});}
