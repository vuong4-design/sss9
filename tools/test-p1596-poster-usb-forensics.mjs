import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {analyzeRun,analyzePair,markdown} from './p1596-poster-usb-forensics.mjs';

const here=path.dirname(fileURLToPath(import.meta.url));
const project=path.resolve(here,'..');
const root=path.resolve(project,'..','logs');
const tmp=fs.mkdtempSync(path.join(project,'.p1596-forensic-test-'));
const sha='62595c6c42abfb3cc141a8408eb4b58a6eacc48f';
const installer='ef66da158a3427e8413a817c2416842273de7369';
const writeJSON=(p,v)=>fs.writeFileSync(p,JSON.stringify(v));
function fixture(dir,mode,withAnalysis=true){
 fs.mkdirSync(dir);
 const therm=[150,160,290,295,325,342,350,470,475,500,600,650,700].map((s,i)=>({
  sendMs:s*1000,receiveMs:s*1000+10,
  values:{sample:String(s*26_000_000),valid:'1',age_ms:'50',
   big:String(55000+i*100),little:String(54000+i*100),gpu:String(53000+i*100),battery:'35',state:'0'}
 }));
 writeJSON(path.join(dir,'charger-protect.json'),{
  status:'OBSERVED_SHORT_SMOKE',failure:null,observationSeconds:650,elapsedMs:650250,hostWrites:0,
  readCommands:1200,bootAgeFirstSec:100,bootAgeLastSec:750,temperatures:therm,samples:[{}],
  p1591First:{input_ma:'500'},lastP1591:{input_ma:'475',fault:'0'},lastP1596:{mif_fault:'0'},
  after:{p1539_gpu_stats:{wake_failed:'0'}}
 });
 const lines=[
  'cputop: 320 s: 120% in all: PosterBoard[15] 80% backboardd[10] 20%',
  'cputop: 320 s: 180% in all: PosterBoard[15] 100% backboardd[10] 20%',
  'cputop: 321 s: 50% in all: PosterBoard[15] 35% backboardd[10] 15%',
  'p12713-ufs-io: op=W begin_ticks='+String(341*26_000_000)+' end_ticks=8866000000 submit_pid=15 part=17 bytes=4096 error=0 sample=1in128',
  'cputop: 500 s: 12% in all: backboardd[10] 6%',
 ].join('\n');
 fs.writeFileSync(path.join(dir,'serial.log'),lines);
 fs.writeFileSync(path.join(dir,'P1590-JOB-AUDIT.txt'),
  'p1590-build: kernel_commit='+sha+' installer_commit='+installer+'\n');
 if(withAnalysis){
  const windows=[[150,295],[295,475],[475,600],[600,700]].map(([a,b])=>({
   bootWindow:[a,b],mandatoryMif:{fullWindowEstimatePercent:[69,71],status:'BOUNDED_ESTIMATE_NOT_ACCEPTANCE',source:'HOST_REQUEST_REPLY_TMU'},
   clockResidencyPercent:null
  }));
  writeJSON(path.join(dir,'p1596-hostv2-analysis.json'),{
   kernelSha:sha,residencyAndThermal:windows,
   traceQuality:{captureMode:mode,traceStatus:mode==='DIAG'?'PARTIAL_OR_UNCERTAIN':'NO_BURSTS',
    traceRecords:mode==='DIAG'?100:0,missingSeqInsideObservedRange:mode==='DIAG'?25:0,
    sampledRing:{trace:{missing:mode==='DIAG'?[[20,44]]:null}},restoreFailed:0},
   timerEvidence:{threadOwner:'UNKNOWN',usbRates:mode==='DIAG'?[{bootA:200,bootB:300,rateHz:486.5}]:[]},
   gpuJobs:[{ticket:5,queuedTicks:String(342*26_000_000),classification:'LARGE_UI_BURST',
    gl:{uploadBytes:10921472},trace:{complete:false,reason:'NO_MATCHED_RESTORE_TRACE'}}]
  });
 }
}
try{
 const a=path.join(tmp,'A'),b=path.join(tmp,'B');
 fixture(a,'NO_BURSTS');fixture(b,'DIAG');
 const r=analyzePair(a,b);
 assert.equal(r.safety.logsSuitableForOfflineComparison,true);
 assert.equal(r.safety.deviceActions,0);
 assert.equal(r.A.gpuTicket5.bootSeconds,342);
 assert.equal(r.B.gpuTicket5.sourceProcess,'UNKNOWN');
 assert.equal(r.A.windows[1].cpu.uniqueSeconds,2);
 assert.equal(r.A.windows[1].cpu.totalPercentPeak,180);
 assert.equal(r.A.windows[1].cpu.posterPercentPeak,100);
 assert.equal(r.A.windows[1].cpu.cpuMilliseconds,null);
 assert.equal(r.A.windows[1].ufs.sampledRecords,1);
 assert.equal(r.A.windows[1].ufs.sampledWrites,1);
 assert.equal(r.B.usb.meanHz,486.5);
 assert.equal(r.B.usb.runtimeAdmissionReasons,'UNKNOWN_NOT_INSTRUMENTED');
 assert.deepEqual(r.compared[1].BminusABoundsPercent,[-2,2]);
 assert(markdown(r).includes('producer'));
 const bare=path.join(tmp,'bare');fixture(bare,'NO_BURSTS',false);
 assert.equal(analyzeRun(bare).windows[1].mif.status,'PARSER_ANALYSIS_MISSING');
 const analysisPath=path.join(b,'p1596-hostv2-analysis.json');
 const change=JSON.parse(fs.readFileSync(analysisPath));
 change.kernelSha='0'.repeat(40);writeJSON(analysisPath,change);
 assert.throws(()=>analyzeRun(b),/SHA_MISMATCH/);
 console.log('PASS synthetic: duplicate cputop seconds, GPU5 time and UNKNOWN producer, sample-only UFS, USB callback not IRQ, SHA lock, missing analysis');
 const realA=path.join(root,'newhostv2-A'),realB=path.join(root,'newhostv2-B');
 if(fs.existsSync(path.join(realA,'p1596-hostv2-analysis.json'))&&fs.existsSync(path.join(realB,'p1596-hostv2-analysis.json'))){
  const actual=analyzePair(realA,realB);
  assert.equal(actual.safety.logsSuitableForOfflineComparison,true);
  assert.equal(actual.A.collector.hostWrites,0);assert.equal(actual.B.collector.hostWrites,0);
  assert.equal(actual.A.windows[2].mif.boundsPercent[0],68.83);
  assert.equal(actual.B.windows[2].mif.boundsPercent[1],69.33);
  assert.equal(actual.B.trace.missingInside,103);
  assert.equal(actual.A.usb.rangeHz,null);
  assert(actual.B.usb.rangeHz[0]>480&&actual.B.usb.rangeHz[1]<492);
  assert.equal(actual.B.gpuTicket5.sourceProcess,'UNKNOWN');
  assert.equal(actual.B.gpuTicket5.traceComplete,false);
  assert(actual.A.windows[1].cpu.posterPercentPeak>300);
  console.log('PASS real newhostv2-A/B: correct 650s evidence, bounded MIF, 103 trace holes, UFS/USB limits, ticket5 producer unknown');
 }else console.log('SKIP real logs not mounted in CI');
}finally{fs.rmSync(tmp,{recursive:true,force:true});}
