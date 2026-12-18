// Offline, fail-closed .ips attribution. Filename and image UUID alone do not identify a boot.
import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';

const PROC='PridePosterExtension';
const ID='com.apple.PridePoster.PridePosterExtension';
const MAX_BYTES=4*1024*1024, MAX_FILES=256, MAX_DEPTH=3;
const HZ=26000000;
const isObject=x=>!!x&&typeof x==='object'&&!Array.isArray(x);
const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(x)?x.toLowerCase():null;
const int=x=>Number.isSafeInteger(x)&&x>=0?x:null;
function addr(x){
 const v=isObject(x)?x.value:x;
 if(typeof v==='string'&&/^(?:0[xX][0-9a-fA-F]+|[0-9]+)$/.test(v))return int(Number(v));
 return int(v);
}
function when(s){
 const m=typeof s==='string'&&/^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}:\d{2})(?:\.(\d{1,9}))?\s*(Z|([+-])(\d{2}):?(\d{2}))?$/.exec(s.trim());
 if(!m)return null;
 const iso=m[1]+'T'+m[2], ms=Date.parse(iso+'Z');
 if(!Number.isFinite(ms)||new Date(ms).toISOString().slice(0,19)!==iso)return null;
 if(m[4]&&m[4]!=='Z'&&(+m[6]>14||+m[7]>=60||(+m[6]===14&&+m[7]!==0)))return null;
 const wall=ms/1000+Number('0.'+(m[3]||'0'));
 const offset=!m[4]?null:m[4]==='Z'?0:(m[5]==='-'?-1:1)*(+m[6]*3600 + +m[7]*60);
 return {wall,offset,utc:offset===null?null:wall-offset};
}
function decoded(s){
 const clean=s.replace(/^\uFEFF/,'').trim();
 try{
  const body=JSON.parse(clean);
  return isObject(body)?{meta:{},body}:null;
 }catch{
  const i=clean.indexOf('\n');
  if(i<0)return null;
  try{
   const meta=JSON.parse(clean.slice(0,i)), body=JSON.parse(clean.slice(i+1));
   return isObject(meta)&&isObject(body)?{meta,body}:null;
  }catch{return null;}
 }
}
function list(dir, extra){
 const files=[],warnings=[];
 const seenPaths=new Set(),seenHash=new Set();
 let scanned=0;
 let fileLimitReported=false;
 function scan(folder,label,depth){
  try{
   const st=fs.lstatSync(folder);
   if(st.isSymbolicLink()||!st.isDirectory()){warnings.push({folder:label,issue:'UNSUPPORTED_DIRECTORY_TYPE'});return;}
   if(depth>MAX_DEPTH){warnings.push({folder:label,issue:'DEPTH_LIMIT'});return;}
   for(const e of fs.readdirSync(folder,{withFileTypes:true}).sort((a,b)=>a.name.localeCompare(b.name))){
    if(scanned>=MAX_FILES){
     if(!fileLimitReported)warnings.push({folder:label,issue:'REPORT_SCAN_LIMIT'});
     fileLimitReported=true;break;
    }
    const absolute=path.join(folder,e.name),relative=label+'/'+e.name;
    if(e.isDirectory()){scan(absolute,relative,depth+1);continue;}
    if(!e.isFile()||!/\.(?:ips(?:\.synced)?|crash)$/i.test(e.name)||seenPaths.has(absolute))continue;
    seenPaths.add(absolute);scanned++;
    try{
     const st=fs.lstatSync(absolute);
     if(st.isSymbolicLink()||!st.isFile())continue;
     if(st.size>MAX_BYTES){warnings.push({file:relative,issue:'FILE_TOO_LARGE'});continue;}
     const raw=fs.readFileSync(absolute), item=decoded(raw.toString('utf8'));
     if(raw.length>MAX_BYTES){warnings.push({file:relative,issue:'FILE_TOO_LARGE'});continue;}
     if(!/PridePosterExtension/i.test(e.name)&&
        item?.body.procName!==PROC&&item?.body.bundleInfo?.CFBundleIdentifier!==ID&&
        item?.body.codeSigningID!==ID&&item?.meta.bundleID!==ID&&item?.meta.app_name!==PROC)continue;
     const sha256=createHash('sha256').update(raw).digest('hex');
     if(seenHash.has(sha256))continue;
     seenHash.add(sha256);
     files.push({file:relative,sha256,bytes:raw.length,item});
    }catch(e){warnings.push({file:relative,issue:e.code||'READ_FAILED'});}
   }
  }catch(e){if(e.code!=='ENOENT')warnings.push({folder:label,issue:e.code||'READ_FAILED'});}
 }
 scan(path.join(dir,'crash'),'crash',0);
 scan(path.join(dir,'crash-reports'),'crash-reports',0);
 if(extra)scan(path.resolve(extra),'provided-crash-dir',0);
 return {files,warnings};
}
function readRun(lines, bootNonce){
 const nonces=new Set(),builds=new Map(),images=new Map(),offsets=new Set();
 let verifiedTimebase=false;
 for(const [i,l] of lines.entries()){
  const n=/^usb:\s+kern\.hakios\.p1273_boot_identity\s*=.*\bnonce=([a-f0-9]{16})\b/i.exec(l);
  if(n)nonces.add(n[1].toLowerCase());
  const timebase=/^p1585-xpc-clock:.*\boffset_sec=(-?\d+) valid=1 numer=500 denom=13\b/.exec(l);
  if(timebase){offsets.add(+timebase[1]);verifiedTimebase=true;}
  if(/^usb:\s+kern\.hakios\.p1596_diag_trace_info\s*=.*\bticks_per_sec=26000000\b/.test(l))verifiedTimebase=true;
  const build=/^HakiosMetal\[PridePosterExtension (\d+)\]: P12751 layout .*?\bos=([0-9A-Z]+)\b/.exec(l);
  if(build){const pid=+build[1];if(!builds.has(pid))builds.set(pid,[]);builds.get(pid).push({line:i+1,build:build[2]});}
  const image=/^HakiosMetal\[PridePosterExtension (\d+)\]: p1562-poster-image: pid=(\d+) cache_base=([a-f0-9]+) cache_length=(\d+)\b/i.exec(l);
  if(image&&image[1]===image[2]){
   const pid=+image[1],base=addr('0x'+image[3]),size=addr(image[4]);
   if(base===null||size===null)continue;
   if(!images.has(pid))images.set(pid,[]);
   images.get(pid).push({line:i+1,base,size});
  }
 }
 return {identityVerified:nonces.size===1&&nonces.has(bootNonce?.toLowerCase()),builds,images,offsets,verifiedTimebase};
}
function shaLabel(build){return typeof build==='string'&&/^[0-9A-Z]{3,15}$/.test(build)?build:null;}
function reportContext(item){
 if(!item)return {recognized:false,validExecutable:false,parseNote:'NO_STRUCTURED_IPS_BODY'};
 const {meta,body}=item, bundle=body.bundleInfo?.CFBundleIdentifier;
 const procPath=typeof body.procPath==='string'?path.posix.basename(body.procPath):null;
 const names=[body.codeSigningID,bundle,meta.bundleID].filter(x=>x!==undefined&&x!==null);
 const validExecutable=body.procName===PROC&&(procPath===PROC||names.includes(ID))&&
  (procPath===null||procPath===PROC)&&names.every(x=>x===ID)&&
  (meta.app_name===undefined||meta.app_name===PROC);
 const idx=int(body.faultingThread), threads=Array.isArray(body.threads)?body.threads:[];
 const thread=idx===null?null:threads[idx];
 const marked=threads.filter(t=>t?.triggered===true);
 const crashedThreadValid=isObject(thread)&&(!marked.length||(marked.length===1&&marked[0]===thread));
 const state=thread?.threadState,frame=thread?.frames?.[0];
 const imageIndex=int(frame?.imageIndex), image=imageIndex===null?null:body.usedImages?.[imageIndex]??body.binaryImages?.[imageIndex];
 const pc=addr(state?.pc),far=addr(state?.far),offset=addr(frame?.imageOffset),base=addr(image?.base),size=addr(image?.size),imageUuid=uuid(image?.uuid);
 const frameMatchesPc=pc!==null&&pc>0&&base!==null&&offset!==null&&size!==null&&offset<size&&pc===base+offset&&imageUuid!==null;
 const type=typeof body.exception?.type==='string'?body.exception.type:null;
 const signal=typeof body.exception?.signal==='string'?body.exception.signal:null;
 return {recognized:!!(type&&crashedThreadValid),validExecutable,procName:body.procName===PROC?PROC:null, pid:int(body.pid),
  procLaunch:when(body.procLaunch)?body.procLaunch:null,captureTime:when(body.captureTime)?body.captureTime:null,
  uptimeSec:int(body.uptime),procStartTicks:addr(body.procStartAbsTime),procExitTicks:addr(body.procExitAbsTime),
  osBuild:shaLabel(body.osVersion?.build),exceptionType:type,signal,crashedThread:idx,threadId:int(thread?.id),pc,far,
  pcMatchesMappedFrame:frameMatchesPc,firstFrame:frame?{symbol:frame.symbol||null,imageOffset:offset,imageName:image?.name??null}:null,
  binaryImageUuid:imageUuid,sharedCache:body.sharedCache?{base:addr(body.sharedCache.base),size:addr(body.sharedCache.size),uuid:uuid(body.sharedCache.uuid)}:null};
}
function eventDelta(serialWall,reportWall,knownOffsets){
 if(!serialWall||!reportWall||reportWall.offset===null)return Infinity;
 if(knownOffsets.size===1)return Math.abs(serialWall.wall-(reportWall.utc+[...knownOffsets][0]));
 if(knownOffsets.size>1)return Infinity; // a timezone change needs more explicit anchors
 return Math.abs(serialWall.wall-reportWall.wall); // corroborated separately with a per-process cache witness
}
const seconds=(ticks,timebase)=>ticks!==null&&timebase?+(ticks/HZ).toFixed(6):null;
function match(c, meta, serial, evidence, verifiedTimebase){
 if(!c.recognized)return {status:'UNMATCHED',reason:'UNPARSED_OR_NO_CRASHED_THREAD'};
 if(!c.validExecutable)return {status:'UNMATCHED',reason:'EXECUTABLE_MISMATCH'};
 if(c.signal!=='SIGSEGV')return {status:'UNMATCHED',reason:'NO_MATCHING_SIGNAL_TYPE'};
 if(!serial.identityVerified||!meta.distinctBoot)return {status:'UNMATCHED',reason:'CAPTURE_BOOT_IDENTITY_UNVERIFIED'};
 if(!c.pid||!c.procLaunch||!c.captureTime||c.uptimeSec===null)return {status:'UNMATCHED',reason:'MISSING_REPORT_LIFECYCLE'};
 const exit=when(c.captureTime),launch=when(c.procLaunch);
 const matches=evidence.crashes.filter(x=>x.pid===c.pid&&x.signal===c.signal&&x.spawn&&
  eventDelta(when(x.deviceWall),exit,serial.offsets)<=2&&
  eventDelta(when(x.spawn.deviceWall),launch,serial.offsets)<=1);
 if(matches.length!==1)return {status:'UNMATCHED',reason:matches.length?'AMBIGUOUS_PID_LIFECYCLE':'NO_SAME_PID_LAUNCH_EXIT_TIME'};
 const evt=matches[0];
 const inLife=x=>x.line>=evt.spawn.line&&x.line<=evt.line;
 const builds=new Set((serial.builds.get(c.pid)||[]).filter(inLife).map(x=>x.build));
 if(c.osBuild===null||builds.size!==1||!builds.has(c.osBuild))
  return {status:'UNMATCHED',reason:'NO_MATCHING_PROCESS_OS_BUILD'};
 const ims=(serial.images.get(c.pid)||[]).filter(inLife);
 if(!c.sharedCache?.uuid||!ims.length||!ims.every(x=>x.base===c.sharedCache.base&&x.size===c.sharedCache.size))
  return {status:'UNMATCHED',reason:'NO_MATCHING_PROCESS_SHARED_CACHE'};
 const end=meta.bootAgeLastSec;
 const startBootSec=seconds(c.procStartTicks,verifiedTimebase),crashBootSec=seconds(c.procExitTicks,verifiedTimebase);
 if((end!==null&&c.uptimeSec>end+15)||(crashBootSec!==null&&
     ((end!==null&&crashBootSec>end+15)||Math.abs(crashBootSec-c.uptimeSec)>15||
      (startBootSec!==null&&startBootSec>crashBootSec))))
  return {status:'UNMATCHED',reason:'INCOMPATIBLE_REPORT_UPTIME'};
 return {status:'MATCHED_CAPTURE',reason:'EXECUTABLE_PID_LIFECYCLE_OS_SHARED_CACHE_BOOT_NONCE',
  bootNonce:meta.nonce,spawnLine:evt.spawn.line,crashLine:evt.line,sharedCacheLines:ims.map(x=>x.line),
  startBootSec,crashBootSec,tickScope:crashBootSec===null?'NO_VERIFIED_REPORT_TIMEBASE':'REPORT_PROCESS_EXIT_TICKS_NOT_EXACT_FAULT_TICK'};
}

export function readPrideCrashReports(dir, extra, lines, evidence, meta){
 const {files,warnings}=list(dir,extra), serial=readRun(lines,meta.nonce);
 const verifiedTimebase=serial.verifiedTimebase||meta.traceHz===HZ;
 const analyzed=files.map(({item,...file})=>{
  const c=reportContext(item), m=match(c,meta,serial,evidence,verifiedTimebase);
  return {...file,...c,match:m,
   matchedFaultContextAvailable:m.status==='MATCHED_CAPTURE'&&c.pcMatchesMappedFrame&&c.far!==null};
 });
 // Do not pick between conflicting PC/FAR records for the same captured exit.
 for(const f of analyzed.filter(f=>f.matchedFaultContextAvailable)){
  const same=analyzed.filter(y=>y.matchedFaultContextAvailable&&y.match.crashLine===f.match.crashLine);
  if(new Set(same.map(y=>JSON.stringify([y.pc,y.far,y.binaryImageUuid]))).size>1){
   for(const y of same){y.matchedFaultContextAvailable=false;y.match={status:'UNMATCHED',reason:'CONFLICTING_FAULT_CONTEXT_FOR_CAPTURED_EXIT'};}
  }
 }
 const matchedReports=analyzed.filter(f=>f.match.status==='MATCHED_CAPTURE');
 const count=matchedReports.length;
 const incidentCount=new Set(matchedReports.map(f=>f.match.crashLine)).size;
 const matchedFault=analyzed.some(f=>f.matchedFaultContextAvailable);
 return {status:!analyzed.length?'NO_IPS_OR_CRASH_FILES':matchedFault?'MATCHED_FAULT_CONTEXT':
   count?'MATCHED_INCIDENT_NO_COMPLETE_FAULT_CONTEXT':'CANDIDATE_REPORTS_ONLY',
  files:analyzed, warnings, matchedReportCount:count,matchedIncidentCount:incidentCount,
  candidateFaultContextAvailable:analyzed.some(f=>f.validExecutable&&f.recognized&&f.pcMatchesMappedFrame&&f.far!==null),
  faultContextAvailable:matchedFault,rootCauseProved:false,scope:'COPIED_REPORTS_ONLY_NO_LIVE_DEVICE_ACCESS'};
}
