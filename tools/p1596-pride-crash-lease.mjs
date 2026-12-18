#!/usr/bin/env node
/**
 * P1596 PridePoster crash/relaunch <-> GL/Mali attribution.
 * OFFLINE ONLY: reads captured logs, audit and optional copied .ips/.crash;
 * never opens COM/SSH, writes sysctls or changes kernel/USB/GPU/charger policy.
 */
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {analyzePair as gpuPair} from './p1596-gpu-off-attribution.mjs';
import {readPrideCrashReports} from './p1596-pride-report-match.mjs';
import {analyzePrideResources} from './p1596-pride-resource-trace.mjs';
const HZ=26000000;
const num=x=>x!==null&&x!==undefined&&String(x)!==''&&Number.isFinite(Number(x))?Number(x):null;
const uint=x=>Number.isSafeInteger(num(x))&&num(x)>=0?num(x):null;
const round=(x,n=3)=>x===null||!Number.isFinite(x)?null:+x.toFixed(n);
const fields=s=>Object.fromEntries([...s.matchAll(/(?:^|\s)([A-Za-z_][\w]*)=([^\s]+)/g)].map(m=>[m[1],m[2]]));
const ISO=/\b(20\d\d-\d\d-\d\d \d\d:\d\d:\d\d\.\d{1,6})/;
const epoch=x=>{const m=ISO.exec(x);return m?Date.parse(m[1].replace(' ','T')+'Z')/1000:null;};
const before=(a,b)=>a.line<b.line;

function clockAnchors(lines){
 const anchors=[];
 for(const [i,line] of lines.entries()){
  if(!line.startsWith('p1585-xpc-clock:'))continue;
  const v=fields(line),begin=uint(v.clock_begin),end=uint(v.clock_end),secs=uint(v.wall_sec),micros=uint(v.wall_usec);
  if(v.valid!=='1'||begin===null||end===null||secs===null||micros===null||
     end<begin||micros>=1e6||Number(v.numer)!==500||Number(v.denom)!==13)continue;
  const boot=(begin+end)/(2*HZ);
  const wall=secs+micros/1e6+(uint(v.offset_sec)||0);
  anchors.push({line:i+1,boot,wall,offset:wall-boot});
 }
 const offsets=anchors.map(x=>x.offset).sort((a,b)=>a-b);
 const offset=offsets.length>=2?offsets[Math.floor(offsets.length/2)]:null;
 const residual=offset===null?null:Math.max(...offsets.map(x=>Math.abs(x-offset)*1000));
 const earliest=anchors.length?Math.min(...anchors.map(x=>x.boot)):null;
 const latest=anchors.length?Math.max(...anchors.map(x=>x.boot)):null;
 const good=offset!==null&&residual<=30;
 return {anchors,offset:good?offset:null,quality:good?'VALID_WITH_EXTRAPOLATION':'NO_STABLE_CLOCK_ANCHORS',
  maxResidualMs:round(residual,3),earliestAnchorBootSec:round(earliest,6),
  latestAnchorBootSec:round(latest,6)};
}
function asBoot(wall,clock){
 if(wall===null||clock.offset===null)return null;
 return round(wall-clock.offset,6);
}
function collect(lines,clock){
 const crashes=[],spawns=[],metal=new Map(),gl=[],uploads=[],power=[],cpu=[];
 const workIds=new Set();
 let latestCputop=null;
 const context=new Map();
 const jobs=[],post=[];
 for(const [i,line] of lines.entries()){
  const lineNo=i+1,v=fields(line);
  const xpc=/PridePoster\.PridePosterExtension \[(\d+)\]/.exec(line);
  if(xpc){
   const pid=+xpc[1],wall=epoch(line),deviceWall=ISO.exec(line)?.[1]??null;
   if(line.includes('service spawned with pid ')){
    spawns.push({pid,line:lineNo,deviceWall,wallUtc:wall!==null?new Date(wall*1000).toISOString():null,bootSec:asBoot(wall,clock)});
   }else if(line.includes('exited due to SIGSEGV')){
    crashes.push({pid,line:lineNo,deviceWall,wallUtc:wall!==null?new Date(wall*1000).toISOString():null,bootSec:asBoot(wall,clock),signal:'SIGSEGV'});
   }
  }
  const hit=/^HakiosMetal\[PridePosterExtension (\d+)\]:\s+(.*)$/.exec(line);
  if(hit){
   const pid=+hit[1],content=hit[2];workIds.add(pid);
   if(!metal.has(pid))metal.set(pid,[]);
   if(/native-metal-p11:|native-metal-p1mps:|native-metal-p12:|p1560-metal-dict:/.test(content))
    metal.get(pid).push({line:lineNo,text:content});
  }
  if(line.startsWith('p12714-gl-context:')&&v.ctx)context.set(v.ctx,{pid:uint(v.pid),process:v.proc??'UNKNOWN',line:lineNo});
  else if(line.startsWith('p1279-gl:')&&v.ctx&&uint(v.last_us)!==null)
   gl.push({line:lineNo,time:uint(v.last_us)/1e6,ctx:v.ctx,frames:uint(v.frames)});
  else if(line.startsWith('p1279-upload:')&&v.ctx)
   uploads.push({line:lineNo,ctx:v.ctx,count:uint(v.n),bytes:uint(v.bytes)});
  else if(line.startsWith('p1542-gpu-job:')&&v.queued)
   jobs.push({line:lineNo,ticket:uint(v.ticket),time:uint(v.queued)/HZ,
    jobEnd:uint(v.job_end)/HZ,offAt:uint(v.off_at)/HZ,graceMs:uint(v.next_grace)});
  else if(line.startsWith('mali-power:')&&v.up)
   power.push({line:lineNo,time:uint(String(v.up).replace('ms',''))/1000,awake:uint(v.awake),
    domain:uint(v.domain),jobAgeMs:uint(v.job_age_ms)});
  else if(line.startsWith('p1575-burst:')&&v.at)
   post.push({line:lineNo,time:uint(v.at)/HZ,spanTicks:uint(v.span_ticks),posterPercent:num(v.poster_pct)});
  if(line.startsWith('cputop:')){
   const regex=/PridePosterExtension\[(\d+)\]\s+(\d+)%/g;
   const matches=[...line.matchAll(regex)],total=matches.reduce((s,m)=>s+Number(m[2]),0);
   latestCputop=matches.length?{line:lineNo,percent:total,pids:matches.map(m=>+m[1])}:null;
  }else if(line.startsWith('cputop-meta:')){
   const ticks=uint(v.ticks);
   if(latestCputop&&ticks!==null&&lineNo-latestCputop.line<=8)
    cpu.push({...latestCputop,bootSec:ticks/HZ});
   latestCputop=null;
  }
 }
 const glGroups=gl.map(g=>{
  const upload=uploads.find(u=>u.ctx===g.ctx&&u.line>g.line&&u.line-g.line<80);
  return upload?{time:round(g.time,6),ctx:g.ctx,frames:g.frames,
   bytes:upload.bytes,count:upload.count,glLine:g.line,uploadLine:upload.line,
   contextOwner:context.get(g.ctx)||null}:null;
 }).filter(Boolean).sort((a,b)=>a.time-b.time);
 const gpu5=jobs.find(j=>j.ticket===5)||null;
 const next=jobs.find(j=>j.ticket===6)||null;
 const large=glGroups.filter(x=>x.time>=330&&x.time<=410&&x.bytes>=1000000&&x.count>=3);
 const relevant=crashes.map(c=>{
  const prior=spawns.filter(s=>s.pid===c.pid&&s.line<c.line).at(-1)||null;
  const nextSpawn=spawns.find(s=>s.line>c.line)||null;
  const beforeCrash=(metal.get(c.pid)||[]).filter(x=>x.line<c.line&&(prior===null||x.line>=prior.line));
  const close=beforeCrash.filter(x=>c.line-x.line<=80);
  const shape=close.filter(x=>/native-metal-p1mps:/.test(x.text)).at(-1)||null;
  const s11=close.filter(x=>/native-metal-p11:\s+userdict-return/.test(x.text)).at(-1)||null;
  const sameCommand=!!shape&&!!s11&&!!fields(shape.text).command&&
   fields(shape.text).command===fields(s11.text).command&&shape.line<s11.line;
  const mpsFrames=close.filter(x=>/native-metal-p11:\s+stack\[\d+\]=(?:MPSCore|MPSImage|PridePoster)\+/.test(x.text));
  const priorUp=large.filter(x=>c.bootSec!==null&&x.time<=c.bootSec).at(-1)||null;
  const nextUp=large.find(x=>c.bootSec!==null&&x.time>c.bootSec)||null;
  const nearestP=power.filter(x=>c.bootSec!==null&&Math.abs(x.time-c.bootSec)<=3).sort((a,b)=>Math.abs(a.time-c.bootSec)-Math.abs(b.time-c.bootSec))[0]||null;
  return {...c,spawn:prior,spawnToCrashSec:prior?.bootSec!=null&&c.bootSec!==null?
   round(c.bootSec-prior.bootSec,3):null,
   nextSpawn:nextSpawn?{...nextSpawn,secAfterCrash:c.bootSec!==null&&nextSpawn.bootSec!==null?
    round(nextSpawn.bootSec-c.bootSec,3):null}:null,
   matchedMetal:{secondGetter:!!shape&&/read=2/.test(shape.text),shapeLine:shape?.line??null,
    shapeText:shape?.text??null,userDictionaryReturn:!!s11,returnLine:s11?.line??null,
    sameCommandBuffer:sameCommand,nearCrashWithin80Lines:true,
    mpsStack: mpsFrames.map(x=>({line:x.line,frame:x.text})).slice(-7),
    pcAndFar:'UNKNOWN_REQUIRES_SAME_BOOT_CRASH_REPORT'},
   lastLargeGlGroup:priorUp?{time:priorUp.time,bytes:priorUp.bytes,deltaSec:round(c.bootSec-priorUp.time,3),line:priorUp.uploadLine}:null,
   nextLargeGlGroup:nextUp?{time:nextUp.time,bytes:nextUp.bytes,deltaSec:round(nextUp.time-c.bootSec,3),line:nextUp.uploadLine}:null,
   nearestMali:nearestP?{time:round(nearestP.time,6),sampleDistanceSec:round(Math.abs(nearestP.time-c.bootSec),3),
    awake:nearestP.awake,domain:nearestP.domain,jobAgeMs:nearestP.jobAgeMs}:null};
 });
 const coverage=cpu.filter(x=>x.bootSec>=343&&x.bootSec<=396).sort((a,b)=>a.bootSec-b.bootSec);
 let cpuSec=0,observedSpan=0,validPairs=0,missed=0;
 for(let i=0;i<coverage.length-1;i++){
  const dt=coverage[i+1].bootSec-coverage[i].bootSec;
  if(dt>=0.5&&dt<=1.5){cpuSec+=dt*coverage[i].percent/100;observedSpan+=dt;validPairs++;}
  else missed++;
 }
 return {crashes:relevant,spawns,metalProcessPids:[...workIds].sort((a,b)=>a-b),glGroups,large,post,power,jobs,
  gpu5,nextGpuJob:next,
  cpu:{samplePoints:coverage.length,percentPeak:coverage.length?Math.max(...coverage.map(x=>x.percent)):null,
   totalOneSecondEquivalent:round(coverage.reduce((s,x)=>s+x.percent/100,0),3),
   estimatedCpuSecWithinConsecutiveSamples:round(cpuSec,3),
   coveredWallSec:round(observedSpan,3),validPairs,unbridgedGaps:missed,
   cpuTimeActualSec:null,
   scope:'CPUTOP_SAMPLED_USER_SYS; NOT_EXACT_CPU_TIME; INTEGRAL_ONLY_WHERE_DT_0_5_TO_1_5S'},
 };
}
function leaseStatus(report,serial){
 const charger=report.lastP1591??{};
 const final={inputMa:num(charger.input_ma),active:num(charger.active),rollbackVerified:num(charger.rollback_verified),
  fault:num(charger.fault),guard:num(charger.guard)};
 const stop=report.status!=='OBSERVED_SHORT_SMOKE';
 const returnedVerified=final.inputMa!==null&&final.inputMa<=475&&final.active===0&&final.rollbackVerified===1&&final.fault===0;
 // A stopped collector cannot prove an event after stop from its final pre-stop sample.
 const evidence=stop?'UNVERIFIED_AFTER_STOP':returnedVerified?'VERIFIED_BY_CAPTURED_FINAL_SNAPSHOT':'UNVERIFIED_IN_CAPTURE';
 return {collectorStatus:report.status,failure:report.failure??null,bootAgeLastSec:report.bootAgeLastSec??null,
  finalCaptured:final,classification:evidence,
  realTimeCurrentLease:'UNKNOWN_NOT_MEASURED',
  requireSafeReadBeforeAnotherTest:stop||!returnedVerified,
  note:stop?'A historical capture does not establish the current boot lease; no live charge/USB read performed.':
   'A complete run does not replace a current-boot independent check.'};
}
function runEvidence(dir,ipsDir,source,distinctBoot){
 const report=JSON.parse(fs.readFileSync(path.join(dir,'charger-protect.json'),'utf8').replace(/^\uFEFF/,''));
 const lines=fs.readFileSync(path.join(dir,'serial.log'),'utf8').split(/\r?\n/);
 const clock=clockAnchors(lines), collected=collect(lines,clock);
 const crashReport=readPrideCrashReports(dir,ipsDir,lines,collected,{
  nonce:source.provenance.nonce,distinctBoot,bootAgeLastSec:num(report.bootAgeLastSec),
  traceHz:num(report.diagTrace?.last?.ticks_per_sec??report.diagTrace?.first?.ticks_per_sec)});
 for(const c of collected.crashes){
  const matched=crashReport.files.filter(f=>f.match.status==='MATCHED_CAPTURE'&&f.match.crashLine===c.line);
  c.matchedCrashReports=matched.map(f=>({file:f.file,scope:f.match.tickScope,bootSec:f.match.crashBootSec}));
  if(matched.some(f=>f.matchedFaultContextAvailable))c.matchedMetal.pcAndFar='MATCHED_SAME_BOOT_IPS';
 }
 const repeated=collected.crashes.length>0&&collected.crashes.every(c=>c.matchedMetal.secondGetter&&
  c.matchedMetal.userDictionaryReturn&&c.matchedMetal.sameCommandBuffer&&c.matchedMetal.mpsStack.length>0);
 const resourceTrace=analyzePrideResources(lines,{spawns:collected.spawns,crashes:collected.crashes,
  nonce:source.provenance.nonce,distinctBoot});
 const pride={crashCount:collected.crashes.length,crashes:collected.crashes,resourceTrace,
  allRepeatedMpsSignature:repeated,allEightRepeatedMpsSignature:repeated,
  crashReport,firstCrashBootSec:collected.crashes[0]?.bootSec??null,
  lastCrashBootSec:collected.crashes.at(-1)?.bootSec??null,
  estimatedCpu:collected.cpu,metalSourceObservation:'MUTABLE_NBCommandBuffer.userDictionary RETURN LOG, NOT FAULT_PC'};
 const timebase={quality:clock.quality,anchors:clock.anchors.length,maxResidualMs:clock.maxResidualMs,
  anchorRangeBootSeconds:[clock.earliestAnchorBootSec,clock.latestAnchorBootSec],
  crashTimes:'SERIAL_WALL_TO_BOOT_EXTRAPOLATION_OR_UNKNOWN; MATCHED_IPS_TICKS_ARE_SEPARATE'};
 return {report,pride,timebase,collected};
}

export function analyze(aDir,bDir,ipsDir=null){
 const source=gpuPair(aDir,bDir);
 const distinct=source.A.provenance.nonce!==source.B.provenance.nonce;
 const A=runEvidence(aDir,ipsDir,source.A,distinct),B=runEvidence(bDir,ipsDir,source.B,distinct);
 const {report:bReport,collected:b}=B;
 const hasFault=A.pride.crashReport.faultContextAvailable||B.pride.crashReport.faultContextAvailable;
 const gpuBlock=source.B.focus342to406.gpuOffUnmet;
 const gpuOff=b.nextGpuJob?.offAt??null;
 const pairAccepted=source.validity.paired;
 const crashes=b.crashes;
 const runtime=crashes.map(c=>({
  pid:c.pid,crashBootSec:c.bootSec,crashLine:c.line,spawnBootSec:c.spawn?.bootSec??null,
  gpu5DeltaSec:c.bootSec!==null&&b.gpu5?round(c.bootSec-b.gpu5.time,3):null,
  previousUploadDeltaSec:c.lastLargeGlGroup?.deltaSec??null,
  nextUploadDeltaSec:c.nextLargeGlGroup?.deltaSec??null
 }));
 const nextGpuOff= b.nextGpuJob?{time:round(gpuOff,6),nextTicket:b.nextGpuJob.ticket}:null;
 const finalUpload=b.large.at(-1)??null;
 return {schema:'p1596-pride-crash-lease-v2',scope:'READ_ONLY_OFFLINE',
  input:{a:path.basename(path.resolve(aDir)),b:path.basename(path.resolve(bDir)),shaA:source.A.provenance.rawSha256,
   shaB:source.B.provenance.rawSha256},
  provenance:{kernelMatch:source.A.provenance.kernel===source.B.provenance.kernel,
   installerMatch:source.A.provenance.installer===source.B.provenance.installer,
   separateBootNonce:source.A.provenance.nonce!==source.B.provenance.nonce,
   kernelSha:source.B.provenance.kernel,installerSha:source.B.provenance.installer},
  pair:{accepted:pairAccepted,reason:pairAccepted?'MATCHED_COMPLETE_SAFE_BOOTS':
   'A_STOPPED_OR_GUARD_NOT_CLOSED; DO_NOT_COMPARE_EFFICIENCY'},
  A:{status:A.report.status,charger:leaseStatus(A.report,null),timebase:A.timebase,pride:A.pride},
  B:{status:bReport.status,charger:leaseStatus(bReport,null),traceComplete:source.B.trace.complete,
   traceRecords:source.B.trace.records,clockRecords:source.B.trace.clockRecords,timebase:B.timebase,
   pride:{...B.pride,crashToGpu5Offsets:runtime},
   gpu:{job5:b.gpu5?{time:round(b.gpu5.time,6),line:b.gpu5.line,graceMs:b.gpu5.graceMs}:null,
    gpuOff:nextGpuOff,gpuBlock,
    lastLargeGlGroup:finalUpload,largeGlGroups:b.large,
    glContextOwners:[...new Map(b.large.filter(x=>x.contextOwner).map(x=>[x.ctx,x.contextOwner])).values()],
    blockEnd:gpuBlock?.to??null,
    gpuOffLessLastGlSec:gpuOff!==null&&finalUpload?round(gpuOff-finalUpload.time,3):null,
    sampleAttribution:'GL_CONTEXT_NOT_KERNEL_TICKET_SUBMIT_PID'}},
  conclusions:{firstCrashAfterGpu5:crashes.length&&b.gpu5&&crashes[0].bootSec!==null?
   round(crashes[0].bootSec-b.gpu5.time,3):null,
   repetitionCompatibleWithKeepingGpuAwake:crashes.length>1&&!!gpuBlock,
   rootCause:hasFault?'MATCHED_FAULT_SITE_ONLY_CAUSE_UNPROVEN':'UNKNOWN_NO_PC_FAR_CRASHED_THREAD',
   causalChain:'TEMPORAL_CORRELATION_NOT_PROVEN_PRB_OR_GPU_SUBMITTER',
   chargerA:leaseStatus(A.report,null).classification,
   followUp:hasFault?'REVIEW_MATCHED_CRASHED_THREAD_AND_EXACT_IMAGE_UUID_OFFLINE':
    'USE_EXISTING_SERIAL_AND_SAME_BOOT_COPIED_REPORT_IF_AVAILABLE; NO_BLIND_REBOOT',
   policyChange:'NONE'},
 };
}
export function markdown(data){
 const b=data.B,g=b.gpu;
 const out=['# P1596 PridePoster crash, GL/GPU and charger evidence','',
  'Offline evidence only; no device commands or policy changes.','',
  'Pair evidence gate: **'+data.pair.accepted+'** ('+data.pair.reason+'). '+
   'Passing this gate does not prove matched workload, thermal or charging conditions.',''];
 const cell=s=>String(s??'UNKNOWN').replace(/\r?\n/g,' ').replace(/[|]/g,'/');
 const hex=n=>Number.isSafeInteger(n)?'0x'+n.toString(16):'UNKNOWN';
 for(const arm of ['A','B']){
  const run=data[arm],p=run.pride,r=p.crashReport;
  out.push('## '+arm+': '+p.crashCount+' serial Pride SIGSEGV','',
   'Charger '+run.status+': **'+run.charger.classification+'**. Current device lease is unknown.',
   'Serial wall-to-boot mapping: '+run.timebase.quality+' ('+run.timebase.anchors+' anchors); do not force a time mapping across a clock jump.',
   'Reports: **'+r.status+'**, '+r.matchedIncidentCount+' matched incident(s). Fault context available: **'+r.faultContextAvailable+'**.','');
  const trace=p.resourceTrace;
  if(trace){
   out.push('Bridge resource trace: **'+trace.status+'**, '+trace.markerRows+' marker row(s), '+trace.rejectedRows+' rejected.');
   for(const pr of trace.processes)out.push('- PID '+pr.pid+': '+pr.inputStatus+', '+pr.pairs.length+' observed command/texture pair(s); '+pr.coverage+'.');
   out.push('Bridge trace does not establish MPS fault cause, render completion, GPU owner or complete coverage.','');
  }
  if(r.files.length){
   out.push('| Report | Match / reason | PID | Serial exit line | Matched report exit boot s | Matched PC / FAR |',
    '|---|---|---:|---:|---:|---|');
   for(const f of r.files)out.push('| '+[f.file,f.match.status+' / '+f.match.reason,f.pid,f.match.crashLine,
    f.match.crashBootSec,f.matchedFaultContextAvailable?hex(f.pc)+' / '+hex(f.far):'UNKNOWN'].map(cell).join(' | ')+' |');
  }
  for(const f of r.files.filter(f=>f.matchedFaultContextAvailable)){
   out.push('','- Matched fault: '+cell(f.firstFrame?.imageName)+' + '+hex(f.firstFrame?.imageOffset)+
    ', image UUID '+cell(f.binaryImageUuid)+', '+cell(f.firstFrame?.symbol)+'.');
  }
  if(r.warnings.length)out.push('','Report discovery warnings: '+JSON.stringify(r.warnings));
  out.push('','| PID | Serial exit line | Approx serial boot s | Same-command Metal witness | Matched .ips |',
   '|---:|---:|---:|---|---|');
  for(const c of p.crashes)out.push('| '+[c.pid,c.line,c.bootSec,c.matchedMetal.sameCommandBuffer,
   c.matchedCrashReports.map(f=>f.file).join(', ')||'none'].map(cell).join(' | ')+' |');
  out.push('');
 }
 out.push('## Supplemental B GPU timeline','',
  'Numbered ticket #5: '+JSON.stringify(g.job5)+'. Ticket numbers are not portable across boots.',
  'GPU-off blocker (legacy focus window): '+JSON.stringify(g.gpuBlock),
  'First/last sampled GL group does not identify a kernel submitter or last submit timestamp.','',
  '## Interpretation','',
  '- A matched report can locate the crash site; it does not prove object lifetime, the GPU producer, or root cause.',
  '- Keep the original .ips and serial. An unmatched or missing report does not negate a logged SIGSEGV.',
  '- No forced reproduction, extra device run or policy change is inferred from this report.','');
 return out.join('\n');
}
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 const [a,b,out,crashDir]=process.argv.slice(2);
 if(!a||!b||!out){console.error('usage: node p1596-pride-crash-lease.mjs <A-dir> <B-dir> <out.json> [copied-crash-dir]');process.exit(2);}
 try{
  const result=analyze(a,b,crashDir??null);
  fs.writeFileSync(out,JSON.stringify(result,null,2)+'\n');
  const md=out.replace(/\.json$/i,'')+'.md';
  fs.writeFileSync(md,markdown(result));
  console.log('PRIDE_DIAG '+out+' '+md+' A_crashes='+result.A.pride.crashCount+
   ' B_crashes='+result.B.pride.crashCount+' A_matched_fault='+result.A.pride.crashReport.faultContextAvailable+
   ' B_matched_fault='+result.B.pride.crashReport.faultContextAvailable+' paired='+result.pair.accepted);
 }catch(err){console.error('PRIDE_DIAG_ERROR: '+err.message);process.exitCode=1;}
}
