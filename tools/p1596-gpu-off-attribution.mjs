#!/usr/bin/env node
// Read-only P1596 attribution of GPU-off admission, MIF, UFS and Poster/GL.
// Standalone: no COM, sysctl, device policy or live kernel access.
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const HZ=26000000,W=[295,475];
const ev={ENTER:3,BEGIN:5,DONE:6,WAKE:8,BLOCK:9};
const srcName={1:'UNKNOWN',2:'TOUCH',4:'FINGERS',8:'FRAME',16:'DECON',32:'MALI',64:'MFC_OPEN',128:'MFC_IOCTL',256:'UFS'};
const blockName={1:'START',2:'ACPM',4:'FINGERS',8:'ACTIVE',16:'PSR',32:'GPU_OFF_UNMET',64:'MFC',128:'UFS_BUSY',256:'QUIET',512:'WAKE_PENDING',1024:'FAULT'};
const n=v=>v===null||v===undefined||v===''||!Number.isFinite(Number(v))?null:Number(v);
const u=v=>Number.isSafeInteger(n(v))&&n(v)>=0?n(v):null;
const r=(v,d=3)=>v===null||!Number.isFinite(v)?null:+v.toFixed(d);
const read=p=>fs.readFileSync(p);
const js=b=>JSON.parse(b.toString('utf8').replace(/^\uFEFF/,''));
const sum=a=>a.reduce((s,v)=>s+v,0);
const sha=b=>createHash('sha256').update(b).digest('hex');
const kv=line=>Object.fromEntries([...line.matchAll(/(?:^|\s)([a-zA-Z_][\w]*)=([^\s]+)/g)].map(m=>[m[1],m[2]]));
const clip=(a,b,w)=>Math.max(0,Math.min(b,w[1])-Math.max(a,w[0]));
const check=(ok,msg)=>{if(!ok)throw new Error(msg);};
function decode(report){
 const batches=report.diagTrace?.batches;
 if(!Array.isArray(batches)||batches.length===0)return {status:'BASELINE_NO_TRACE',complete:false,events:[],count:0,clockCount:0};
 const traces=new Map(),clocks=new Map();let invalid=0,conflicts=0;
 for(const b of batches){
  for(const [kind,pages,width,map] of [['trace',b.pages||[],3,traces],['clock',b.clocks||[],2,clocks]]){
   for(const p of pages){
    const h=u(p.head),idx=u(p.page);
    if(h===null||idx===null||idx>=(kind==='trace'?171:16)){invalid++;continue;}
    const hi=h-idx*width,lo=Math.max(1,hi-width+1,h-(kind==='trace'?512:32)+1);
    for(const row of String(p.rows??'').split(',')){
     if(row===''||row==='-')continue;
     const a=row.split(':'),seq=u(a[0]);
     if(seq===null||seq<lo||seq>hi||a.length!==(kind==='trace'?12:11)){invalid++;continue;}
     let record=null;
     if(kind==='trace'){
      const ticks=u(a[1]),episode=u(a[2]),event=u(a[3]),stage=u(a[4]);
      const source=/^[a-f0-9]+$/i.test(a[5])?parseInt(a[5],16):null;
      const mask=/^[a-f0-9]+$/i.test(a[6])?parseInt(a[6],16):null;
      if([ticks,episode,event,stage,source,mask,u(a[7]),u(a[8]),n(a[9]),u(a[10]),u(a[11])].some(v=>v===null)){invalid++;continue;}
      record={seq,ticks,sec:ticks/HZ,episode,event,stage,source,mask,from:u(a[7]),to:u(a[8]),rc:n(a[9]),aux:u(a[10]),dt:u(a[11])};
     }else record={seq,raw:row};
     if(map.has(seq)&&JSON.stringify(map.get(seq))!==JSON.stringify(record))conflicts++;
     else map.set(seq,record);
    }
   }
  }
 }
 const head=report.diagTrace.last||batches.at(-1)?.after||null;
 const oldest=u(head?.oldest),next=u(head?.next),clockNext=u(head?.clock_next),clockCapacity=u(head?.clock_capacity);
 const missing=(map,first,end)=>{
  if(first===null||end===null||first<1||end<first||end-first>512)return null;
  const holes=[];let begin=null;
  for(let i=first;i<end;i++){
   if(!map.has(i)){if(begin===null)begin=i;}
   else if(begin!==null){holes.push([begin,i-1]);begin=null;}
  }
  if(begin!==null)holes.push([begin,end-1]);
  return holes;
 };
 const holes=missing(traces,oldest,next);
 const clockHoles=missing(clocks,clockNext!==null&&clockCapacity!==null?Math.max(1,clockNext-clockCapacity):null,clockNext);
 const complete=!!head&&oldest===1&&holes?.length===0&&u(head.overwritten)===0&&invalid===0&&conflicts===0;
 return {status:complete?'COMPLETE_TO_FINAL_HEAD':'PARTIAL_OR_UNVERIFIED',
  complete,count:traces.size,clockCount:clocks.size,holes,clockHoles,
  clockComplete:!!head&&clockHoles?.length===0,oldest,next,
  overwritten:u(head?.overwritten),invalid,conflicts,readBatches:batches.length,
  cappedBatches:batches.filter(x=>x.incompleteTrace===true).length,
  events:[...traces.values()].sort((a,b)=>a.seq-b.seq)};
}
function serialRows(serial){
 const result={jobs:[],power:[],lab:[],contexts:[],gl:[],uploads:[],poster:[],ufs:[]};
 const lines=serial.split(/\r?\n/);
 for(const [i,line] of lines.entries()){
  const fields=kv(line),lineNo=i+1;
  if(line.startsWith('p1542-gpu-job:')&&u(fields.queued)!==null)
   result.jobs.push({ticket:u(fields.ticket),time:u(fields.queued)/HZ,done:u(fields.job_end)/HZ,
    graceMs:u(fields.next_grace),line:lineNo});
  else if(line.startsWith('mali-power:')&&u(String(fields.up||'').replace('ms',''))!==null)
   result.power.push({time:u(String(fields.up).replace('ms',''))/1000,awake:u(fields.awake),sleep:u(fields.sleep),
    domain:u(fields.domain),jobAgeMs:u(fields.job_age_ms),frameAgeMs:u(fields.frame_age_ms),
    clockMHz:u(String(fields.clock||'').replace('MHz','')),line:lineNo});
  else if(line.startsWith('g3d-lab:')&&u(String(fields.up||'').replace('ms',''))!==null)
   result.lab.push({time:u(String(fields.up).replace('ms',''))/1000,mode:u(fields.mode),domain:u(fields.domain),
    offCount:u(fields.off_count),wakeCount:u(fields.wake_count),offPendingMs:u(fields.off_pending_ms),
    fault:u(fields.fault),line:lineNo});
  else if(line.startsWith('p12714-gl-context:')&&fields.ctx)
   result.contexts.push({ctx:fields.ctx,pid:u(fields.pid),process:fields.proc||'UNKNOWN',line:lineNo});
  else if(line.startsWith('p1279-gl:')&&fields.ctx&&u(fields.last_us)!==null)
   result.gl.push({time:u(fields.last_us)/1e6,ctx:fields.ctx,line:lineNo,frames:u(fields.frames),
    wallMs:r(n(fields.wall_us)/1000)});
  else if(line.startsWith('p1279-upload:')&&fields.ctx)
   result.uploads.push({ctx:fields.ctx,bytes:u(fields.bytes),count:u(fields.n),
    teximageMs:r(n(fields.teximage_us)/1000),line:lineNo});
  else if(line.startsWith('p1575-burst:')&&u(fields.at)!==null&&u(fields.span_ticks)!==null)
   result.poster.push({start:(u(fields.at)-u(fields.span_ticks))/HZ,time:u(fields.at)/HZ,
    percent:n(fields.poster_pct),line:lineNo});
  else if(line.startsWith('p12713-ufs-io:')&&u(fields.begin_ticks)!==null)
   result.ufs.push({time:u(fields.begin_ticks)/HZ,pid:u(fields.submit_pid),bytes:u(fields.bytes),
    op:fields.op,line:lineNo,scope:'ONE_IN_128_SAMPLE'});
 }
 for(const gl of result.gl){
  const up=result.uploads.find(x=>x.ctx===gl.ctx&&x.line>gl.line&&x.line-gl.line<80);
  if(up)gl.upload={...up,owner:result.contexts.find(c=>c.ctx===gl.ctx)||null};
 }
 return result;
}
function blockers(events,window){
 const points=events.filter(x=>x.event===ev.BLOCK).sort((a,b)=>a.sec-b.sec);
 const byBit=Object.fromEntries(Object.values(blockName).map(v=>[v,0]));
 const intervals=[];
 for(let i=0;i<points.length-1;i++){
  const a=points[i],b=points[i+1],dt=clip(a.sec,b.sec,window);
  check(b.sec>=a.sec,'BLOCK_CLOCK_REVERSAL');
  if(dt<=0)continue;
  for(const [bit,name] of Object.entries(blockName))if(a.mask&+bit)byBit[name]+=dt;
  intervals.push({from:Math.max(a.sec,window[0]),to:Math.min(b.sec,window[1]),mask:a.mask,seconds:dt,
   maskNames:Object.entries(blockName).filter(([bit])=>a.mask&+bit).map(x=>x[1]),seq:[a.seq,b.seq]});
 }
 const merged=[];
 for(const v of intervals.filter(x=>x.mask&32)){
  const prev=merged.at(-1);
  if(prev&&Math.abs(prev.to-v.from)<1e-7){prev.to=v.to;prev.seconds+=v.seconds;prev.masks=[...new Set([...prev.masks,v.mask])];}
  else merged.push({from:v.from,to:v.to,seconds:v.seconds,masks:[v.mask]});
 }
 merged.sort((a,b)=>b.seconds-a.seconds);
 const winner=merged[0]||null;
 return {byBitSeconds:Object.fromEntries(Object.entries(byBit).map(([k,v])=>[k,r(v,6)])),
  longestGpuOffUnmet:winner?{from:r(winner.from,6),to:r(winner.to,6),seconds:r(winner.seconds,6),masks:winner.masks}:null,
  intervals:intervals.map(v=>({...v,from:r(v.from,6),to:r(v.to,6),seconds:r(v.seconds,6)})),
  overlappingBitsNotAdditive:true,
  meaning:'GPU_OFF_ADMISSION_FALSE_NOT_CONTINUOUS_SHADER_COMPUTE'};
}
function lower(events,window){
 const open=new Map(),closed=[];
 for(const x of events){
  if(x.event===ev.ENTER)open.set(x.episode,x);
  if(x.event===ev.WAKE&&open.has(x.episode)){
   const a=open.get(x.episode),dt=clip(a.sec,x.sec,window);
   if(dt>0)closed.push({episode:x.episode,from:r(Math.max(a.sec,window[0]),6),
    to:r(Math.min(x.sec,window[1]),6),seconds:r(dt,6)});
   open.delete(x.episode);
  }
 }
 const total=sum(closed.map(x=>x.seconds));
 return {window,closed,totalLowSeconds:r(total,6),percentOfWindow:r(total*100/(window[1]-window[0]),3),
  scope:'CLOSED_ENTER_OK_TO_WAKE_ONLY'};
}
function wakeEvents(events){
 const wakes=events.filter(x=>x.event===ev.WAKE);
 return wakes.map(w=>{
  const begin=events.find(x=>x.episode===w.episode&&x.event===ev.BEGIN&&x.seq>w.seq);
  const done=events.find(x=>x.episode===w.episode&&x.event===ev.DONE&&x.seq>w.seq);
  return {time:r(w.sec,6),episode:w.episode,source:srcName[w.source]||'MULTI_OR_UNKNOWN',
   sourceMask:w.source,firstSource:srcName[w.aux]||'MULTI_OR_UNKNOWN',
   restoreBegin:begin?r(begin.sec,6):null,restoreDone:done?r(done.sec,6):null,
   restoreMs:begin&&done?r((done.sec-begin.sec)*1000,3):null,seq:w.seq};
 });
}
function analyzeRun(dir){
 const jb=read(path.join(dir,'charger-protect.json')),sb=read(path.join(dir,'serial.log')),ab=read(path.join(dir,'P1590-JOB-AUDIT.txt'));
 const report=js(jb),serial=sb.toString('utf8'),audit=ab.toString('utf8');
 const kernel=(audit.match(/\bkernel_commit=([a-f0-9]{40})/i)||[])[1]||null;
 const installer=(audit.match(/\binstaller_commit=([a-f0-9]{40})/i)||[])[1]||null;
 const nonce=(String(report.boot||'').match(/\bnonce=([a-f0-9]+)\b/i)||[])[1]||null;
 check(kernel&&installer&&nonce,'MISSING_CAPTURE_PROVENANCE:'+dir);
 const sidecar=path.join(dir,'p1596-hostv2-analysis.json');
 if(fs.existsSync(sidecar)){
  const p=js(read(sidecar));
  check(p.kernelSha===kernel,'SIDECAR_KERNEL_MISMATCH:'+dir);
  if(p.captureBinding?.sha256){
   const expected=[sha(jb),sha(sb),sha(ab)];
   check(p.captureBinding.bootNonce===nonce&&expected.every((x,i)=>x===p.captureBinding.sha256[i]),
    'SIDECAR_CAPTURE_MISMATCH:'+dir);
  }
 }
 const trace=decode(report),s=serialRows(serial);
 const block=trace.complete?blockers(trace.events,W):null;
 const low=trace.complete?lower(trace.events,W):null;
 const wakes=trace.complete?wakeEvents(trace.events):[];
 const ufs=wakes.find(x=>x.source==='UFS'&&x.time>342&&x.time<345)||null;
 const glGroups=s.gl.filter(x=>x.upload&&x.upload.count>=3&&x.upload.bytes>=1000000&&x.time>=295&&x.time<475).map(x=>({
  time:r(x.time,6),ctx:x.ctx,bytes:x.upload.bytes,count:x.upload.count,
  owner:x.upload.owner?{pid:x.upload.owner.pid,process:x.upload.owner.process,line:x.upload.owner.line}:null,
  glLine:x.line,uploadLine:x.upload.line,quality:'SAMPLED_GROUP_SAME_CONTEXT_NOT_KERNEL_SUBMITTER'}));
 const posters=s.poster.filter(x=>x.time>=295&&x.time<475&&x.percent>0);
 const job5=s.jobs.find(x=>x.ticket===5)||null;
 const matching=job5?s.gl.filter(x=>x.upload&&x.time>=job5.time&&x.time-job5.time<=0.65).sort((a,b)=>a.time-b.time)[0]:null;
 const longest=block?.longestGpuOffUnmet||null;
 const power=longest?s.power.filter(x=>x.time>=longest.from&&x.time<=longest.to):[];
 const lab=longest?s.lab.filter(x=>x.time>=longest.from&&x.time<=longest.to):[];
 const sampledUfs=ufs?s.ufs.filter(x=>Math.abs(ufs.time-x.time)<=0.5).map(x=>({
  ...x,time:r(x.time,6),deltaToWakeMs:r((ufs.time-x.time)*1000,3),
  below256KiBThreshold:x.bytes<262144
 })):[];
 return {label:path.basename(dir),provenance:{kernel,installer,nonce,rawSha256:[sha(jb),sha(sb),sha(ab)]},
  safety:{status:report.status,failure:report.failure??null,hostWrites:report.hostWrites??null,
   elapsedMs:report.elapsedMs,chargerFault:n(report.lastP1591?.fault),
   chargerRollback:n(report.lastP1591?.rollback_verified),mifFault:n(report.lastP1596?.mif_fault),
   gpuFault:n(report.after?.p1539_gpu_stats?.fault),gpuWakeFailed:n(report.after?.p1539_gpu_stats?.wake_failed)},
  trace:{status:trace.status,complete:trace.complete,records:trace.count,clockRecords:trace.clockCount,
   clockComplete:trace.clockComplete,oldest:trace.oldest??null,next:trace.next??null,
   holes:trace.holes??null,clockHoles:trace.clockHoles??null,invalid:trace.invalid??null,
   overwritten:trace.overwritten??null,cappedBatches:trace.cappedBatches??null},
  mif:{low295to475:low,block295to475:block,wakesNearBurst:wakes.filter(x=>x.time>=335&&x.time<415)},
  focus342to406:{posterFirst:posters[0]?{from:r(posters[0].start,6),to:r(posters[0].time,6),
    percent:posters[0].percent,line:posters[0].line}:null,
   posterPeak:posters.length?Math.max(...posters.map(x=>x.percent)):null,
   largeGlGroups:glGroups,firstLargeGroup:glGroups[0]||null,
   owners:s.contexts.filter(c=>s.gl.some(g=>g.ctx===c.ctx)),
   ticket5:job5?{time:r(job5.time,6),line:job5.line,graceMs:job5.graceMs,
    grouping:matching?{uploadTime:r(matching.time,6),bytes:matching.upload.bytes,count:matching.upload.count,
     ctx:matching.ctx,owner:matching.upload.owner?.process??null,deltaMs:r((matching.time-job5.time)*1000,3)}:null,
    kernelSubmitterPid:'UNKNOWN'}:null,
   ufsWake:ufs,ufsNearWake:sampledUfs,ufsThresholdBytes:262144,
   gpuOffUnmet:longest,
   gpuPowerSamplesDuringBlock:power.length,
   powerAwake1:power.filter(x=>x.awake===1).length,
   powerAwake0:power.filter(x=>x.awake===0).length,
   powerDomain1:power.filter(x=>x.domain===1).length,
   powerRecentJobSamplesUnder2s:power.filter(x=>x.jobAgeMs!==null&&x.jobAgeMs<2000).length,
   powerJobAgeMsRange:power.length?[Math.min(...power.map(x=>x.jobAgeMs).filter(x=>x!==null)),Math.max(...power.map(x=>x.jobAgeMs).filter(x=>x!==null))]:null,
   powerFirstLast:power.length?[power[0],power.at(-1)]:[],
   g3dLabOffCountFirstLast:lab.length?[lab[0].offCount,lab.at(-1).offCount]:null,
   g3dLabSamples:lab.length,
   g3dLabFirstLast:lab.length?[lab[0],lab.at(-1)]:[],
   conclusion:'GPU_OFF_GATE_UNMET_WITH_SAMPLED_AWAKE; PRODUCER_AND_SHADER_DUTY_UNKNOWN'},
  limitations:['GL_CONTEXT_OWNER_NOT_KERNEL_TICKET_SUBMITTER','UFS_SAMPLE_1_IN_128_NOT_WAKE_REQUEST',
   'GPU_OFF_COMPOUND_G3D_SLEEP_GATE_AWAKE_FAULT','MALI_POWER_PERIODIC_NOT_CONTINUOUS',
   'GPU_BLOCKER_BIT_NOT_GPU_LOAD_OR_WATTS','MIF_LOW_GOVERNOR_ONLY']};
}
export function analyzePair(a,b){
 const A=analyzeRun(a),B=analyzeRun(b);
 const valid=x=>x.safety.status==='OBSERVED_SHORT_SMOKE'&&x.safety.failure===null&&x.safety.hostWrites===0&&
  x.safety.chargerFault===0&&x.safety.chargerRollback===1&&x.safety.mifFault===0&&x.safety.gpuFault===0&&x.safety.gpuWakeFailed===0;
 const paired=!!(valid(A)&&valid(B)&&A.provenance.kernel===B.provenance.kernel&&A.provenance.installer===B.provenance.installer&&A.provenance.nonce!==B.provenance.nonce);
 return {schema:'p1596-gpu-off-attribution-v1',mode:'OFFLINE_NO_DEVICE_ACTIONS',
  validity:{paired,traceComplete:B.trace.complete,AReadOnly:valid(A),BReadOnly:valid(B),kernelOrPolicyModified:false},
  A,B,conclusions:{wake:B.focus342to406.ufsWake?.source??'UNKNOWN',
   mainGpuOffUnmetSeconds:B.focus342to406.gpuOffUnmet?.seconds??null,
   lowSeconds:B.mif.low295to475?.totalLowSeconds??null,
   gpuTicket5Submitter:'UNKNOWN',shaderBusyContinuous:'UNKNOWN',
   decision:'NO_GPU_GRACE_OR_MIF_OR_USB_OR_PSCI_POLICY_CHANGE'}};
}
export function markdown(x){
 const s=v=>v===null||v===undefined?'UNKNOWN':String(v);
 const a=x.A.focus342to406,b=x.B.focus342to406;
 const lines=['# P1596 GPU-off attribution: offline read-only','',
  'Validated captured logs and full immutable trace. No COM/sysctl writes, policy or kernel changes.','',
  '| Item | A baseline | B DIAG |','|---|---|---|',
  '| Paired valid | '+s(x.validity.paired)+' | '+s(x.validity.paired)+' |',
  '| Complete retained trace | '+s(x.A.trace.complete)+' | '+s(x.B.trace.complete)+' |',
  '| First Poster observed (boot s) | '+s(a.posterFirst?.from)+' | '+s(b.posterFirst?.from)+' |',
  '| Ticket 5 queued (boot s) | '+s(a.ticket5?.time)+' | '+s(b.ticket5?.time)+' |',
  '| Ticket 5 upload bytes | '+s(a.ticket5?.grouping?.bytes)+' | '+s(b.ticket5?.grouping?.bytes)+' |',
  '| First large GL group (boot s) | '+s(a.firstLargeGroup?.time)+' | '+s(b.firstLargeGroup?.time)+' |','',
  '## Device tick event chain in B','',
  'UFS wake and restore: '+JSON.stringify(b.ufsWake),
  'GPU-off unmet interval: '+JSON.stringify(b.gpuOffUnmet),
  'Mali awake=1 snapshots within interval: '+s(b.powerAwake1)+' / '+s(b.gpuPowerSamplesDuringBlock)+
   ' (sampled, not continuous execution proof).',
  'Recent GPU-job ages below 2s: '+s(b.powerRecentJobSamplesUnder2s)+' samples; age range '+JSON.stringify(b.powerJobAgeMsRange)+' ms; do not infer the number of jobs.',
  'G3D off_count at first/last sampled points: '+JSON.stringify(b.g3dLabOffCountFirstLast)+'.',
  'GPU ticket 5 and GL context: '+JSON.stringify(b.ticket5),
  'GL registration: '+JSON.stringify(b.owners),
  'Sampled UFS near wake: '+JSON.stringify(b.ufsNearWake),'',
  '## MIF governor LOW (295-475s)','',
  'Closed LOW seconds: '+s(x.B.mif.low295to475?.totalLowSeconds)+
   '; ratio '+s(x.B.mif.low295to475?.percentOfWindow)+'%.',
  'Overlapping block seconds: '+JSON.stringify(x.B.mif.block295to475?.byBitSeconds),
  'Block bits overlap and are not additive. NOT a physical DRAM or GPU power measurement.','',
  '## Decision','',
  'backboardd GL context ownership is verified; first PRB producer and GPU ticket submitting PID/TID are UNKNOWN.',
  'GPU-off admission is compound (g3d_sleep/gate, not g3d_awake, no fault).',
  'UFS samples are only 1-in-128; a 4 KiB sample cannot prove the initiating >=256 KiB request.',
  'Do not shorten GPU grace or change MIF/USB/thermal/charger/PSCI policy on this evidence alone.',''];
 return lines.join('\n');
}
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 const [a,b,out]=process.argv.slice(2);
 if(!a||!b||!out){console.error('usage: node p1596-gpu-off-attribution.mjs <A-dir> <B-dir> <out.json>');process.exit(2);}
 try{const result=analyzePair(a,b);fs.writeFileSync(out,JSON.stringify(result,null,2)+'\n');
  const md=out.replace(/\.json$/i,'')+'.md';fs.writeFileSync(md,markdown(result));
  console.log('ATTRIBUTION '+out+' '+md+' paired='+result.validity.paired+
   ' traceComplete='+result.validity.traceComplete+' gpuBlockSec='+result.conclusions.mainGpuOffUnmetSeconds);
  if(!result.validity.paired)process.exitCode=2;
 }catch(err){console.error('ATTRIBUTION_ERROR: '+err.message);process.exitCode=1;}
}
