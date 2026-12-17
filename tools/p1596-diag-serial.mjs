/* P1596 Host v2 serial correlator.
 * All timestamps are ticks on the same 26MHz monotonic clock unless marked
 * as wall UTC. Incomplete/missing evidence stays null (UNKNOWN), never 0.
 */
export const TICKS_PER_SEC = 26000000;
const T = TICKS_PER_SEC;
const safeNumber=x=>x===undefined||x===null||x===''?null:(/^-?\d+(?:\.\d+)?$/.test(String(x))&&Number.isSafeInteger(Number(x))?Number(x):null);
const rounded=(x,d=3)=>x===null||!Number.isFinite(x)?null:+x.toFixed(d);
const fields=line=>Object.fromEntries([...line.matchAll(/([a-zA-Z][a-zA-Z0-9_]*)=([^\s]+)/g)].map(m=>[m[1],m[2]]));
const within=(a,b,w)=>a!==null&&b!==null&&Math.abs(a-b)<=w;
const classifySource=mask=>mask===null?'UNKNOWN':(mask===32?'MALI':mask===256?'UFS':mask===16?'DECON':mask===2?'TOUCH':mask===4?'FINGERS':mask===8?'FRAME':mask===64?'MFC_OPEN':mask===128?'MFC_IOCTL':mask===1?'UNKNOWN_SOURCE':mask===0?'NONE':'MULTI_OR_OTHER');
function parseRows(serial){
 const rows=serial.split(/\r?\n/);
 const out={anchors:[],jobs:[],surfaces:[],gl:[],uploads:[],cpu:[],post:[],timer:[],invalid:[]};
 const dedup=new Set();
 for(let i=0;i<rows.length;i++){
  const raw=rows[i];
  let kind=null;
  for(const [prefix,k] of [['p1585-xpc-clock:','anchors'],['p1542-gpu-job:','jobs'],
   ['p12710-surface:','surfaces'],['p1279-gl:','gl'],['p1279-upload:','uploads'],
   ['p1575-burst:','post'],['p125-timer:','timer']]){
    if(raw.startsWith(prefix)){kind=k;break}
  }
  if(raw.startsWith('cputop:')){
    const m=raw.match(/^cputop:\s*(\d+)\s*s:\s*(\d+)%\s+in all:(.*)$/);
    if(m){
     const ps=m[3].match(/(?:^|\s)PosterBoard\[(\d+)\]\s+(\d+)%/);
     const ext=m[3].match(/(?:^|\s)(?:PridePosterExtension|EmojiPosterExtension|CollectionsPoster)\[(\d+)\]\s+(\d+)%/);
     out.cpu.push({line:i+1,bootSecond:+m[1],totalPercent:+m[2],posterPercent:ps?+ps[2]:null,posterPid:ps?+ps[1]:null,extensionPercent:ext?+ext[2]:null});
    }
    continue;
  }
  if(!kind)continue;
  if(!dedup.has(kind+':'+raw)){
   dedup.add(kind+':'+raw);
   out[kind].push({line:i+1,...fields(raw)});
  }
 }
 return out;
}
function getClock(anchors,jobTick){
 const usable=anchors.map(a=>{
  const tick=safeNumber(a.clock_begin),end=safeNumber(a.clock_end);
  const sec=safeNumber(a.wall_sec),usec=safeNumber(a.wall_usec);
  const num=safeNumber(a.numer),den=safeNumber(a.denom),valid=a.valid==='1';
  if(!valid||tick===null||end===null||sec===null||usec===null||num===null||den===null||den===0||num/den!==500/13||usec>=1e6||tick>end)return null;
  const midpoint=(tick+end)/2;
  return {tick:midpoint,epoch:sec+usec/1e6+(safeNumber(a.offset_sec)||0),offset:sec+usec/1e6+(safeNumber(a.offset_sec)||0)-midpoint/T};
 }).filter(Boolean);
 if(usable.length<2)return {utc:null,quality:'NO_VALID_CLOCK_ANCHORS',residualMs:null};
 const offset=[...usable].sort((a,b)=>a.offset-b.offset)[Math.floor(usable.length/2)].offset;
 const jitter=Math.max(...usable.map(a=>Math.abs(a.offset-offset)*1000));
 if(jitter>30)return {utc:null,quality:'INCONSISTENT_CLOCK_ANCHORS',residualMs:rounded(jitter,2)};
 const epoch=jobTick/T+offset;
 const minTick=Math.min(...usable.map(a=>a.tick)),maxTick=Math.max(...usable.map(a=>a.tick));
 return {utc:new Date(epoch*1000).toISOString(),quality:jobTick>=minTick&&jobTick<=maxTick?'INTERPOLATED_CLOCK':'EXTRAPOLATED_CLOCK',
   residualMs:rounded(jitter,3),extrapolationSeconds:rounded(jobTick<T?0:Math.max(0,(jobTick-maxTick)/T,(minTick-jobTick)/T),2)};
}
function decodeTraceJob(job,events){
 const start=safeNumber(job.wake_begin),end=safeNumber(job.wake_end);
 if(start===null||end===null||end<start)return {complete:false,source:'UNKNOWN',restoreMs:null,mifSteps:null,mifMs:null,outsideRestoreMs:null,reason:'MISSING_GPU_WAKE_TICKS'};
 const starts=events.filter(e=>e.ev===5&&e.ticks>=start-0.04*T&&e.ticks<=end+0.04*T).sort((a,b)=>Math.abs(a.ticks-start)-Math.abs(b.ticks-start));
 for(const st of starts){
  const id=st.episode??st.ep;
  if(!Number.isSafeInteger(id))continue;
  const same=e=>(e.episode??e.ep)===id;
  const w=events.find(e=>same(e)&&e.ev===8&&e.seq<st.seq&&e.ticks<=st.ticks&&st.ticks-e.ticks<0.1*T);
  const done=events.find(e=>same(e)&&e.ev===6&&e.seq>st.seq&&e.ticks>=st.ticks&&e.ticks<=end+0.08*T);
  const step=events.filter(e=>same(e)&&e.ev===2&&e.stage===9&&e.seq>st.seq&&(!done||e.seq<done.seq));
  const sourceMask=w?.src??null,firstSource=w?.aux??null;
  const doneMs=done?rounded((done.ticks-st.ticks)*1000/T):null;
  const mifMs=done?rounded(step.reduce((s,x)=>s+x.dt,0)*1000/T):null;
  return {complete:!!(w&&done&&step.length===5),
   source:classifySource(sourceMask),sourceMask,firstSource:classifySource(firstSource),firstSourceBit:firstSource,
   restoreMs:doneMs,mifSteps:done?step.length:null,mifMs,
   outsideRestoreMs:doneMs!==null?rounded((end-start)*1000/T-doneMs):null,
   reason:w&&done&&step.length===5?'COMPLETE':'INCOMPLETE_TRACE',
   episode:id};
 }
 return {complete:false,source:'UNKNOWN',sourceMask:null,firstSource:'UNKNOWN',firstSourceBit:null,
  restoreMs:null,mifSteps:null,mifMs:null,outsideRestoreMs:null,reason:'NO_MATCHED_RESTORE_TRACE'};
}
const nearCpu=(samples,time,start=5)=>{
 const window=samples.filter(s=>s.bootSecond>=time-start&&s.bootSecond<=time);
 if(!window.length)return {posterPeakPercent:null,totalPeakPercent:null,posterSeen:false};
 const pp=window.map(s=>s.posterPercent).filter(x=>x!==null);
 return {posterPeakPercent:pp.length?Math.max(...pp):null,totalPeakPercent:Math.max(...window.map(s=>s.totalPercent)),posterSeen:pp.length>0};
};
const tempAt=(report,time)=>{
 const a=(report.temperatures||[]).map(x=>x.values).filter(Boolean).map(v=>({sec:safeNumber(v.sample)/T,big:safeNumber(v.big),little:safeNumber(v.little),gpu:safeNumber(v.gpu),battery:safeNumber(v.battery)}));
 const hit=a.filter(v=>Number.isFinite(v.sec)&&within(v.sec,time,3)).sort((x,y)=>Math.abs(x.sec-time)-Math.abs(y.sec-time))[0];
 return hit?{bootSeconds:rounded(hit.sec),bigC:rounded(hit.big/1000),littleC:rounded(hit.little/1000),gpuC:rounded(hit.gpu/1000),batteryC:hit.battery}:null;
};
export function analyzeSerial(serial,events,report){
 if(!serial)return {status:'NO_SERIAL_LOG',jobs:[],groups:[],clockAnchors:0,guard:{status:report.status??'UNKNOWN',failure:report.failure??null},timer:{status:'NO_SERIAL_LOG',threadOwner:'UNKNOWN'}};
 const rows=parseRows(serial);
 const jobs=rows.jobs.map(j=>{
  const queued=safeNumber(j.queued),begin=safeNumber(j.wake_begin),end=safeNumber(j.wake_end),jobEnd=safeNumber(j.job_end);
  if(queued===null||begin===null||end===null||jobEnd===null)return {ticket:safeNumber(j.ticket),classification:'UNKNOWN',trace:'MISSING_JOB_FIELDS'};
  const queuedSec=queued/T,utc=getClock(rows.anchors,queued);
  const candidates=rows.gl.filter(x=>safeNumber(x.last_us)!==null&&safeNumber(x.last_us)>=queuedSec*1e6-10000&&safeNumber(x.last_us)<=queuedSec*1e6+600000);
  const nearest=candidates.sort((a,b)=>safeNumber(a.last_us)-safeNumber(b.last_us))[0];
  const gl=nearest??null;
  const up=gl?rows.uploads.filter(x=>x.ctx===gl.ctx && x.line>gl.line && x.line<gl.line+80)[0]:null;
  // The surface line often follows the GPU job log by ~20 lines; it has no
  // timestamp. Match only same context and bounded log-line proximity.
  const sur=gl?rows.surfaces.filter(x=>x.ctx===gl.ctx&&safeNumber(x.w)===128&&safeNumber(x.h)===54&&x.line>j.line&&x.line-j.line<110).sort((a,b)=>a.line-b.line)[0]:null;
  const bytes=up?safeNumber(up.bytes):null;
  const n=up?safeNumber(up.n):null;
  const trace=decodeTraceJob(j,events);
  const cpu=nearCpu(rows.cpu,queuedSec,5);
  const minute=utc.utc&&new Date(utc.utc).getUTCSeconds()===0&&new Date(utc.utc).getUTCMilliseconds()<250;
  let classification='UNKNOWN';
  if(bytes!==null&&bytes>=1e6&&n!==null&&n>=3)classification='LARGE_UI_BURST';
  else if(bytes===6912&&minute)classification='MINUTE_SMALL';
  return {ticket:safeNumber(j.ticket),queuedTicks:queued,queuedBootSeconds:rounded(queuedSec),
   utc:utc.utc,utcQuality:utc.quality,clockResidualMs:utc.residualMs,clockExtrapolationSec:utc.extrapolationSeconds??null,
   wakeMs:rounded((end-begin)*1000/T),offToWakeSeconds:j.off_at?rounded((begin-safeNumber(j.off_at))/T):null,
   gpuJobEndBootSeconds:rounded(jobEnd/T),nextGraceMs:safeNumber(j.next_grace),
   classification,gl:gl?{context:gl.ctx,frames:safeNumber(gl.frames),wallMs:rounded(safeNumber(gl.wall_us)/1000),
    uploadCount:n,uploadBytes:bytes,uploadWallMs:up?rounded(safeNumber(up.teximage_us)/1000):null,scope:'SAMPLED_GL_GROUP_NOT_GPU_COMPLETION'}:null,
   surface:sur?{id:safeNumber(sur.id),width:safeNumber(sur.w),height:safeNumber(sur.h),stride:safeNumber(sur.stride),allocatedBytes:safeNumber(sur.alloc),format:sur.format,match:'SAME_CONTEXT_NEAR_SERIAL_LINES_NOT_PRODUCER_PROOF'}:null,
   posterBefore:cpu,temperature:tempAt(report,queuedSec),trace};
 }).sort((a,b)=>(a.queuedTicks??Infinity)-(b.queuedTicks??Infinity));
 for(let i=0;i<jobs.length-1;i++){
  if(jobs[i].gpuJobEndBootSeconds!==null&&jobs[i+1].queuedBootSeconds!==null){
   const next=rows.jobs.find(x=>safeNumber(x.ticket)===jobs[i+1].ticket);
   const off=safeNumber(next?.off_at);
   const end=rows.jobs.find(x=>safeNumber(x.ticket)===jobs[i].ticket);
   const ended=safeNumber(end?.job_end);
   jobs[i].jobEndToGpuOffMs=off!==null&&ended!==null?rounded((off-ended)*1000/T):null;
   const nextTrace=events.filter(e=>e.ev===3&&e.ticks>off).sort((a,b)=>a.ticks-b.ticks)[0];
   jobs[i].gpuOffToBusEnterMs=off!==null&&nextTrace&&nextTrace.ticks-off<5*T?rounded((nextTrace.ticks-off)*1000/T):null;
  }
 }
 const groups=[
  {name:'minuteSmall',jobs:jobs.filter(x=>x.classification==='MINUTE_SMALL').map(x=>x.ticket)},
  {name:'largeUiBurst',jobs:jobs.filter(x=>x.classification==='LARGE_UI_BURST').map(x=>x.ticket)},
  {name:'unknown',jobs:jobs.filter(x=>x.classification==='UNKNOWN').map(x=>x.ticket)}
 ];
 return {status:'SERIAL_READ_ONLY',jobs,groups,clockAnchors:rows.anchors.length,
  guard:{status:report.status??'UNKNOWN',failure:report.failure??null,bootAgeLastSec:report.bootAgeLastSec??null},
  timer:{status:'NOT_MEASURED_BY_P1596_DIAG',threadOwner:'UNKNOWN',physicalCpuMap:'UNKNOWN',
    hasSerialTimerRows:rows.timer.length>0,explanation:'P1598 timer ownership requires separate kernel instrumentation; P1596 trace does not expose PID/TID of timed waits.'}};
}
