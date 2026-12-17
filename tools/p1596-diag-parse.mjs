#!/usr/bin/env node
/* Offline P1596-DIAG decoder. Untrusted/missing counters remain UNKNOWN. */
import fs from 'node:fs';
import path from 'node:path';
import {mandatoryMif,windowEstimate,ringRanges,seqCoverage} from './p1596-hostv2-coverage.mjs';
import {analyzeSerial} from './p1596-diag-serial.mjs';
const [input, output] = process.argv.slice(2);
if (!input) { console.error('usage: node tools/p1596-diag-parse.mjs <charger-protect.json> [report.json]'); process.exit(2); }
const report = JSON.parse(fs.readFileSync(input,'utf8').replace(/^\uFEFF/,''));
const baseline=report.diagTrace===undefined && (report.scope==='read_only_p1596_mif676_residency_storm598_not_periodic_or_watts' || Array.isArray(report.mifReadings));
const trace=baseline ? {batches:[]} : report.diagTrace;
if (!baseline && (!trace || trace.schema!==1 || !Array.isArray(trace.batches))) {
 console.error('Not a recognized P1596 baseline or schema=1 DIAG capture.');process.exit(2);
}
const integer = s => /^-?[0-9]+$/.test(String(s)) ? Number(s) : null;
const base16 = s => /^[0-9a-f]+$/i.test(String(s)) ? parseInt(s,16) : null;
const trMap = new Map(), clMap = new Map(), invalid = [];
function unpack(value, kind, id) {
 if (!value || value === '-') return [];
 return String(value).split(',').map(s=>{
  const fields=s.split(':');
  const expected=kind==='trace'?12:11;
  if (fields.length!==expected) { invalid.push({kind,id,raw:s,issue:'TRUNCATED_OR_MISSING_FIELD'}); return null; }
  const v=fields.map((x,i)=>(kind==='trace' && (i===5||i===6))||(kind==='clock' && (i===4||i===5||i===6||i===7||i===8))?base16(x):integer(x));
  if (v[0]<1 || v.some(x=>x===null || !Number.isSafeInteger(x))) { invalid.push({kind,id,raw:s,issue:'INVALID_NUMBER'});return null; }
  if(kind==='trace'){
   const [seq,ticks,episode,ev,stage,src,block,from,to,rc,aux,dt]=v;
   return {seq,ticks,episode,ev,stage,src,block,from,to,rc,aux,dt};
  }
  const [seq,ticks,episode,phase,quality,pll_a,pll_b,mux_a,mux_b,pll_khz,ddr_khz]=v;
  return {seq,ticks,episode,phase,quality,pll_a,pll_b,mux_a,mux_b,pll_khz,ddr_khz};
 }).filter(Boolean);
}
const batches=trace.batches;
const batchCoverage=[];
let conflicting=0,unstablePages=0;
for(const [bi,b] of batches.entries()){
 const heads=new Set((b.pages||[]).map(p=>p.head));
 const clockHeads=new Set((b.clocks||[]).map(p=>p.head));
 const batchTrace=[],batchClock=[];
 const moved=heads.size>1 || clockHeads.size>1 ||
  (b.before&&b.after&&(b.before.next!==b.after.next || b.before.clock_next!==b.after.clock_next));
 if(moved)unstablePages++;
 for(const p of b.pages||[]) for(const row of unpack(p.rows,'trace',bi)){
  batchTrace.push(row.seq);
  const old=trMap.get(row.seq);
  if(old && JSON.stringify(old)!==JSON.stringify(row)) conflicting++;
  else trMap.set(row.seq,row);
 }
 for(const p of b.clocks||[]) for(const row of unpack(p.rows,'clock',bi)){
  batchClock.push(row.seq);
  const old=clMap.get(row.seq);
  if(old && JSON.stringify(old)!==JSON.stringify(row)) conflicting++;
  else clMap.set(row.seq,row);
 }
 const last=batches[bi-1]?.before;
 // First burst: retained range. Later: new sequences since prior pre-read head.
 const target=b.after||{};
 batchCoverage.push({index:bi,moved:!!moved,
  trace:seqCoverage(last?.next??target.oldest,target.next,batchTrace),
  clock:last?seqCoverage(last.clock_next,target.clock_next,batchClock):ringRanges(target,[],batchClock).clock});
}
const tr=[...trMap.values()].sort((a,b)=>a.seq-b.seq);
const clocks=[...clMap.values()].sort((a,b)=>a.seq-b.seq);
function gaps(rows) {let n=0;for(let i=1;i<rows.length;i++)n+=Math.max(0,rows[i].seq-rows[i-1].seq-1);return n;}
const evs={1:'ENTER_BEGIN',2:'STEP',3:'ENTER_OK',4:'ENTER_ABORT',5:'RESTORE_BEGIN',6:'RESTORE_DONE',7:'RESTORE_FAILED',8:'WAKE',9:'BLOCK',10:'CLOCK',11:'NO_SETTLED',12:'FVP'};
const phase={1:'PRE',2:'LOW',3:'POST'};
function clockEvidence(c) {
 const bits=c.quality;
 let status='UNVERIFIED';
 if(bits & 1)status='MAP_FAIL';
 else if(bits&2)status='MIF_UNSTABLE';
 else if(bits&8)status='MUX_BUSY';
 else if(bits&16)status='ALT_PARENT_UNDECODED';
 else if(bits&4)status='PLL_INVALID';
 else if(bits&32)status='PLL_DECODED_NOT_DRAM_RATE';
 return {...c,phaseName:phase[c.phase]||'UNKNOWN',state:status,topUnstable:!!(bits&64)};
}
const episodes = new Map();
for(const t of tr){
 if(!episodes.has(t.episode))episodes.set(t.episode,{episode:t.episode,events:[],wakeEvent:null,restoreBegin:null,restoreDone:null,restore:'UNKNOWN',enter:'UNKNOWN',durationTicks:null});
 const e=episodes.get(t.episode);e.events.push(t);
 if(t.ev===3)e.enter='ENTER_OK';
 if(t.ev===4)e.enter='ENTER_ABORT';
 if(t.ev===8)e.wakeEvent=t;
 if(t.ev===5)e.restoreBegin=t;
 if(t.ev===6){e.restore='RESTORE_OK';e.restoreDone=t;}
 if(t.ev===7)e.restore='RESTORE_FAILED';
 if(t.ev===5 && e.events.find(x=>x.ev===3)){const a=e.events.find(x=>x.ev===3);e.durationTicks=t.ticks-a.ticks;}
}
const clockTable=clocks.map(clockEvidence);
const wakeTable=[...episodes.values()].filter(x=>x.episode!==0).map(e=>({
 episode:e.episode,enter:e.enter,
 // WAKE=8 captures the first-source in aux and coalesced source mask in src.
 wakeMasks:e.wakeEvent?[e.wakeEvent.src]:[],
 firstWake:e.wakeEvent?(e.wakeEvent.aux||null):'UNKNOWN',
 sourceMask:e.wakeEvent?.src??null,firstSourceBit:e.wakeEvent?.aux??null,
 wakeTicks:e.wakeEvent?.ticks??null,restoreBeginTicks:e.restoreBegin?.ticks??null,
 restoreDoneTicks:e.restoreDone?.ticks??null,
 restoreMs:e.restoreBegin&&e.restoreDone?+((e.restoreDone.ticks-e.restoreBegin.ticks)/26000).toFixed(3):null,
 restore:e.restore,durationMs:e.durationTicks===null?null:+(e.durationTicks/26000).toFixed(3),
 abortedStage:e.events.filter(x=>x.ev===4).map(x=>x.stage),
 failedSteps:e.events.filter(x=>x.ev===2 && x.rc!==0).map(x=>({stage:x.stage,from:x.from,to:x.to,rc:x.rc}))
}));
function tempByWindow(start,end) {
 const unique=new Map();
 for(const row of report.temperatures||[]){
  const v=row.values||{},tick=integer(v.sample);
  if(tick!==null && tick>=start*26000000 && tick<end*26000000)unique.set(tick,v);
 }
 const vals=[...unique.values()];
 const average=k=>{
  const a=vals.map(v=>integer(v[k])).filter(v=>v!==null);
  if(!a.length)return null;
  return +(a.reduce((x,y)=>x+y,0)/a.length/(k==='battery'?1:1000)).toFixed(2);
 };
 return {samples:vals.length,big:average('big'),little:average('little'),gpu:average('gpu'),battery:average('battery')};
}
const serialPath=path.join(path.dirname(input),'serial.log');
const serial=fs.existsSync(serialPath)?fs.readFileSync(serialPath,'utf8'):null;
const mif=mandatoryMif(report,serial);
const periods=[[64,150],[150,295],[295,475],[475,600]];
const residency=periods.map(([from,to])=>{
 const t=tempByWindow(from,to);
 const b=batches.filter(x=>{const boot=integer(x.temp?.sample);return boot!==null && boot/26000000>=from && boot/26000000<to && integer(x.mif?.mif_ms)!==null;});
 let percent=null,measuredSeconds=null;
 if(b.length>=2) {
  const first=b[0],last=b.at(-1),dt=(integer(last.temp.sample)-integer(first.temp.sample))/26000000;
  const low=integer(last.mif.mif_ms)-integer(first.mif.mif_ms);
  if(dt>0 && low>=0){percent=+(100*low/(dt*1000)).toFixed(2);measuredSeconds=+dt.toFixed(2);}
 }
 const burstSpan=b.length>=2 && measuredSeconds!==null ?
   [integer(b[0].temp.sample)/26000000,integer(b.at(-1).temp.sample)/26000000]:null;
 return {bootWindow:[from,to],temperatures:t,mandatoryMif:windowEstimate(mif,from,to),
   burstOnly:{governorResidencyPercent:percent,measurementSpanSeconds:measuredSeconds,bootSpan:burstSpan,
    unsampledEdgesSeconds:burstSpan?[+(burstSpan[0]-from).toFixed(3),+(to-burstSpan[1]).toFixed(3)]:null},
   clockResidencyPercent:null,qualifier:'governor_accounting_only_not_verified_physical_clock'};
});
const info=trace.last||batches.at(-1)?.after||trace.first||{};
const traceOverflowBatches=batches.filter(b=>b.incompleteTrace===true).length;
const clockOverflowBatches=batches.filter(b=>b.incompleteClock===true).length;
const sampledRing=ringRanges(info,[...trMap.keys()],[...clMap.keys()]);
const quality={captureMode:baseline?'NO_BURSTS':'DIAG',sampledRing,batchCoverage,finalHeadAtStopKnown:!!trace.last,bootAgeFirstSec:report.bootAgeFirstSec??null,bootAgeLastSec:report.bootAgeLastSec??null,
 sourceStatus:report.status??'UNKNOWN',batches:batches.length,traceRecords:tr.length,clockRecords:clocks.length,
 minSeq:tr[0]?.seq??null,maxSeq:tr.at(-1)?.seq??null,
 missingSeqInsideObservedRange:gaps(tr),clockMissingSeqInsideObservedRange:gaps(clocks),
 conflictingRows:conflicting,invalidRecords:invalid.length,invalid,
 pagesChangedDuringRead:unstablePages,traceOverflowBatches,clockOverflowBatches,
 overwritten:integer(info.overwritten),unattributed:integer(info.unattrib),
 irqDeferred:integer(info.irq_deferred),restoreFailed:integer(info.restore_failed),
 traceStatus:baseline?'NO_BURSTS':invalid.length || conflicting || gaps(tr) || gaps(clocks) || unstablePages || sampledRing.trace.status!=='COMPLETE_TO_SAMPLED_HEAD' || sampledRing.clock.status!=='COMPLETE_TO_SAMPLED_HEAD' || traceOverflowBatches || clockOverflowBatches?'PARTIAL_OR_UNCERTAIN':'OBSERVED_RANGE_ONLY_NOT_FULL_COVERAGE',
 usbReadCommands:report.readCommands??null
};
const auditPath=path.join(path.dirname(input),'P1590-JOB-AUDIT.txt');
const audit=fs.existsSync(auditPath)?fs.readFileSync(auditPath,'utf8'):'';
const observedKernelSha=(audit.match(/kernel_commit=([0-9a-f]{40})/i)||[])[1]??null;
const provenanceStatus=observedKernelSha===null?'UNKNOWN':
 observedKernelSha==='62595c6c42abfb3cc141a8408eb4b58a6eacc48f'?'MATCHED_DIAG_KERNEL':'DIFFERENT_KERNEL_STOP_COMPARISON';
const serialEvidence=analyzeSerial(serial,tr,report);
if(report.gpuSnapshot?.status==='GPU_SNAPSHOT_BUSY' ||
 (report.failure==='p1539_gpu_stats refused: error (16)' && report.lastRequest?.name==='p1539_gpu_stats' &&
 /^usb:[ \t]+(?:sysctl[ \t]+)?kern\.hakios\.p1539_gpu_stats:[ \t]*error \(16\)[ \t]*\r?$/m.test(serial||'')))
 serialEvidence.guard.gpuSnapshot={status:'GPU_SNAPSHOT_BUSY',fault:null,wake_failed:null,lockOwner:'UNKNOWN'};
const usbSnapshots=batches.map(b=>({
 bootSeconds:integer(b.temp?.sample)!==null?+(integer(b.temp.sample)/26000000).toFixed(3):null,
 ticks:integer(b.timer?.usbTicks),connectedTicks:integer(b.timer?.connectedTicks),
 overlapTicks:integer(b.timer?.overlapTicks),p125Status:b.timer?.p125Status??null
})).filter(x=>x.ticks!==null||x.p125Status!==null);
const usbRates=[];
for(let i=1;i<usbSnapshots.length;i++){
 const a=usbSnapshots[i-1],b=usbSnapshots[i],dt=b.bootSeconds-a.bootSeconds;
 if(dt>0&&a.ticks!==null&&b.ticks!==null&&b.ticks>=a.ticks)
  usbRates.push({bootA:a.bootSeconds,bootB:b.bootSeconds,ticks:b.ticks-a.ticks,
   rateHz:+((b.ticks-a.ticks)/dt).toFixed(2)});
}
serialEvidence.timer.usbSnapshots=usbSnapshots;
serialEvidence.timer.usbRates=usbRates;
if(usbRates.length)serialEvidence.timer.status='USB_POLL_RATE_MEASURED_TIMER_OWNER_UNKNOWN';
const out={schema:'p1596-diag-offline-v2',source:path.basename(input),
 kernelSha:observedKernelSha,provenanceStatus,
 mifEvidence:mif,clockEvidence:clockTable,wakeAndReentry:wakeTable,residencyAndThermal:residency,traceQuality:quality,
 gpuJobs:serialEvidence.jobs,uiGroups:serialEvidence.groups,
 serialEvidence,timerEvidence:serialEvidence.timer,guardEvidence:serialEvidence.guard,
 caution:'ACK does not confirm DDR rate. Missing trace stays UNKNOWN. Timer ownership requires kernel instrumentation; UTC extrapolation has uncertainty.'};
const dst=output||path.join(path.dirname(input),'p1596-hostv2-analysis.json');
fs.writeFileSync(dst,JSON.stringify(out,null,2)+'\n');
console.log('P1596-DIAG decoded '+tr.length+' events, '+clocks.length+' clocks; seq gaps='+quality.missingSeqInsideObservedRange+' invalid='+quality.invalidRecords);
console.log('Report: '+dst);
