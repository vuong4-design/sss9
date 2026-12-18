#!/usr/bin/env node
/**
 * P1596 PridePoster crash/relaunch <-> GL/Mali attribution.
 * OFFLINE ONLY: reads captured logs, audit and optional copied .ips/.crash;
 * never opens COM/SSH, writes sysctls or changes kernel/USB/GPU/charger policy.
 */
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
import {analyzePair as gpuPair} from './p1596-gpu-off-attribution.mjs';
const HZ=26000000;
const num=x=>x!==null&&x!==undefined&&String(x)!==''&&Number.isFinite(Number(x))?Number(x):null;
const uint=x=>Number.isSafeInteger(num(x))&&num(x)>=0?num(x):null;
const round=(x,n=3)=>x===null||!Number.isFinite(x)?null:+x.toFixed(n);
const fields=s=>Object.fromEntries([...s.matchAll(/(?:^|\s)([A-Za-z_][\w]*)=([^\s]+)/g)].map(m=>[m[1],m[2]]));
const digest=b=>createHash('sha256').update(b).digest('hex');
const requireTrue=(ok,msg)=>{if(!ok)throw new Error(msg)};
const isKnown=v=>v!==null&&v!==undefined;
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
function crashReports(dir,extra){
 const files=[];
 for(const folder of [path.join(dir,'crash-reports'),extra].filter(Boolean)){
  if(!fs.existsSync(folder))continue;
  for(const entry of fs.readdirSync(folder,{withFileTypes:true})){
   if(!entry.isFile()||!/\.(ips|crash)$/i.test(entry.name))continue;
   const absolute=path.join(folder,entry.name);
   const raw=fs.readFileSync(absolute);
   const text=raw.toString('utf8');
   if(!/PridePosterExtension/i.test(entry.name)&&!/PridePosterExtension/i.test(text.slice(0,3000)))continue;
   const rec={file:entry.name,sha256:digest(raw),bytes:raw.length,recognized:false,
    exceptionType:null,crashedThread:null,pc:null,far:null,firstFrame:null,binaryImageUuid:null};
   try{
    const trimmed=text.trim().split(/\r?\n/);
    let body;
    if(trimmed.length>1&&trimmed[0].trim().startsWith('{')&&trimmed[1].trim().startsWith('{'))body=JSON.parse(trimmed.slice(1).join('\n'));
    else body=JSON.parse(text);
    const exception=body.exception||{};
    const idx=uint(body.faultingThread);
    const thread=idx!==null&&Array.isArray(body.threads)?body.threads[idx]:null;
    const state=thread?.threadState||{};
    const frame=thread?.frames?.[0]??null;
    const image=uint(frame?.imageIndex)!==null?body.usedImages?.[uint(frame.imageIndex)]||body.binaryImages?.[uint(frame.imageIndex)]:null;
    rec.recognized=!!(exception.type&&thread);
    rec.exceptionType=exception.type||null;
    rec.crashedThread=idx;
    rec.pc=state.pc?.value??state.pc??null;
    rec.far=state.far?.value??state.far??null;
    rec.firstFrame=frame?{symbol:frame.symbol||null,imageOffset:frame.imageOffset??null,imageName:image?.name||null}:null;
    rec.binaryImageUuid=image?.uuid??null;
   }catch{rec.parseNote='NO_STRUCTURED_THREAD_PC_FROM_THIS_FILE';}
   files.push(rec);
  }
 }
 return {status:files.length?'CRASH_FILES_FOUND':'NO_IPS_OR_CRASH_FILES',files,
  faultContextAvailable:files.some(x=>x.recognized&&isKnown(x.pc)),
  rootCauseProved:false,
  scope:'COPIED_CRASH_REPORTS_ONLY; NO_LIVE_DEVICE_ACCESS'};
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
   const pid=+xpc[1],wall=epoch(line);
   if(line.includes('service spawned with pid ')){
    spawns.push({pid,line:lineNo,wallUtc:wall!==null?new Date(wall*1000).toISOString():null,bootSec:asBoot(wall,clock)});
   }else if(line.includes('exited due to SIGSEGV')){
    crashes.push({pid,line:lineNo,wallUtc:wall!==null?new Date(wall*1000).toISOString():null,bootSec:asBoot(wall,clock),signal:'SIGSEGV'});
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
  return {...c,spawn:prior,spawnToCrashSec:prior?.bootSec!==null&&c.bootSec!==null?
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
export function analyze(aDir,bDir,ipsDir=null){
 const source=gpuPair(aDir,bDir);
 const aReport=JSON.parse(fs.readFileSync(path.join(aDir,'charger-protect.json'),'utf8').replace(/^\uFEFF/,''));
 const bRaw=fs.readFileSync(path.join(bDir,'serial.log'),'utf8');
 const bReport=JSON.parse(fs.readFileSync(path.join(bDir,'charger-protect.json'),'utf8').replace(/^\uFEFF/,''));
 const lines=bRaw.split(/\r?\n/),clock=clockAnchors(lines);
 const b=collect(lines,clock);
 const files=crashReports(bDir,ipsDir);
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
 const allMps=crashes.length>0&&crashes.every(c=>c.matchedMetal.secondGetter&&c.matchedMetal.userDictionaryReturn&&c.matchedMetal.sameCommandBuffer&&c.matchedMetal.mpsStack.length>0);
 const nextGpuOff= b.nextGpuJob?{time:round(gpuOff,6),nextTicket:b.nextGpuJob.ticket}:null;
 const finalUpload=b.large.at(-1)??null;
 return {schema:'p1596-v3-pride-crash-lease-v1',scope:'READ_ONLY_OFFLINE',
  input:{a:path.basename(path.resolve(aDir)),b:path.basename(path.resolve(bDir)),shaA:source.A.provenance.rawSha256,
   shaB:source.B.provenance.rawSha256},
  provenance:{kernelMatch:source.A.provenance.kernel===source.B.provenance.kernel,
   installerMatch:source.A.provenance.installer===source.B.provenance.installer,
   separateBootNonce:source.A.provenance.nonce!==source.B.provenance.nonce,
   kernelSha:source.B.provenance.kernel,installerSha:source.B.provenance.installer},
  pair:{accepted:pairAccepted,reason:pairAccepted?'MATCHED_COMPLETE_SAFE_BOOTS':
   'A_STOPPED_OR_GUARD_NOT_CLOSED; DO_NOT_COMPARE_EFFICIENCY'},
  A:{charger:leaseStatus(aReport,null)},
  B:{status:bReport.status,charger:leaseStatus(bReport,null),traceComplete:source.B.trace.complete,
   traceRecords:source.B.trace.records,clockRecords:source.B.trace.clockRecords,
   timebase:{quality:clock.quality,anchors:clock.anchors.length,maxResidualMs:clock.maxResidualMs,
    anchorRangeBootSeconds:[clock.earliestAnchorBootSec,clock.latestAnchorBootSec],
    crashTimes:'UTC_TO_BOOT_EXTRAPOLATED_PAST_LAST_ANCHOR_NOT_DEVICE_TICK'},
   pride:{crashCount:crashes.length,crashes, allEightRepeatedMpsSignature:allMps,
    crashReport:files,crashToGpu5Offsets:runtime,firstCrashBootSec:crashes[0]?.bootSec??null,
    lastCrashBootSec:crashes.at(-1)?.bootSec??null,
    estimatedCpu:b.cpu,metalSourceObservation:'MUTABLE_NBCommandBuffer.userDictionary RETURN LOG, NOT FAULT_PC'},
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
   rootCause:'UNKNOWN_NO_PC_FAR_CRASHED_THREAD',
   causalChain:'TEMPORAL_CORRELATION_NOT_PROVEN_PRB_OR_GPU_SUBMITTER',
   chargerA:'UNVERIFIED_AFTER_STOP',
   followUp:'COPY_SAME_BOOT_PridePosterExtension.ips_AND_VERIFY_CURRENT_CHARGER_LEASE_BY_SAFE_READ_ONLY_CHECK_BEFORE_NEW_EXPERIMENT',
   policyChange:'NONE'},
 };
}
export function markdown(data){
 const b=data.B,p=b.pride,g=b.gpu;
 const out=['# P1596 v3 PridePoster crash/relaunch and charger safety','',
  'Offline logs only. No device commands, boot args, GPU grace, MIF OPP, USB poll, thermal or charger changes.','',
  'Pair eligible for thermal/power comparison: **'+data.pair.accepted+'** ('+data.pair.reason+').',
  'v3-A charge lease: **'+data.A.charger.classification+'**, final '+JSON.stringify(data.A.charger.finalCaptured)+
   '. Current lease: **UNKNOWN**. No retroactive rollback assertion.','',
  '## Crash / Metal evidence',
  '',
  'Stable clock anchors: '+b.timebase.anchors+'; maximum residual '+b.timebase.maxResidualMs+
   ' ms. Crash UTC is converted to device-boot seconds by **extrapolation** past the last clock anchor (not an exact device-tick event).',
  'Crash reports available: '+p.crashReport.status+'; fault PC/FAR **UNKNOWN** unless a matching .ips supplies them. PC/FAR alone does not prove root cause.',
  'SIGSEGV count: **'+p.crashCount+'**; repeated second-getter and MPS/Pride stack: '+p.allEightRepeatedMpsSignature+'.',
  '',
  '| # | PID | Approx boot s | Second getter | userdict-return | MPS stack | Prev large GL (s) | Next large GL (s) |',
  '|---|---:|---:|---|---|---|---:|---:|'];
 for(const [i,c] of p.crashes.entries())out.push('| '+(i+1)+' | '+c.pid+' | '+c.bootSec+
  ' | '+c.matchedMetal.secondGetter+' | '+c.matchedMetal.userDictionaryReturn+' | '+
  (c.matchedMetal.mpsStack.length>0)+' | '+(c.lastLargeGlGroup?.deltaSec??'UNKNOWN')+
  ' | '+(c.nextLargeGlGroup?.deltaSec??'UNKNOWN')+' |');
 out.push('','## GPU timeline (26 MHz kernel trace for GPU; sampled GL grouping for uploads)','',
  'GPU #5: '+JSON.stringify(g.job5),
  'GPU-off blocker: '+JSON.stringify(g.gpuBlock),
  'Large GL groups: '+JSON.stringify(g.largeGlGroups.map(x=>({bootSec:x.time,bytes:x.bytes,pid:x.contextOwner?.pid}))),
  'Last sampled GL group to GPU off: '+g.gpuOffLessLastGlSec+' s. Not the timestamp of last kernel submit.',
  '',
  'CPU extension sample: '+JSON.stringify(p.estimatedCpu),
  'CPU percent rows are samples, not a measured CPU-seconds integral. Do not claim exactly 17.79 seconds.',
  '',
  '## Safety and next evidence gate','',
  '- v3-A: STOPPED_THERMAL / RAPID_RISE, recorded active=1, 900 mA, rollback_verified=0 at last captured snapshot. No evidence of post-stop rollback. Do NOT claim current live lease is 900 mA either.',
  '- v3-B completed with observed verified charger rollback, but it is a distinct boot and cannot verify v3-A post-stop state.',
  '- Copy the SAME-BOOT PridePosterExtension .ips/.crash from device CrashReporter into the B crash-reports directory and rerun. Need fault PC/FAR, crashed-thread stack, binary UUID for a safe fix.',
  '- Check present device charger state independently using a supported read-only interface before any repeat; do not automatically change charge limits or flash.',
  '- NativeBridgeMetalFrontend.mm userDictionary second getter and MPSImage frames are before SIGSEGV, not the faulting instruction.',
  '- Avoid GPU grace, MIF/USB polling, thermal guard or PSCI policy changes without exact producer and fault information.','');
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
  console.log('PRIDE_DIAG '+out+' '+md+' crashes='+result.B.pride.crashCount+
   ' B_trace='+result.B.traceComplete+' paired='+result.pair.accepted+' A_lease='+result.A.charger.classification);
 }catch(err){console.error('PRIDE_DIAG_ERROR: '+err.message);process.exitCode=1;}
}
