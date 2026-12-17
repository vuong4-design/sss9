#!/usr/bin/env node
// Offline only. No device read/write, kernel policy, boot arg or PSCI changes.
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const HZ=26_000_000, WINDOWS=[[150,295],[295,475],[475,600],[600,700]];
const valid=n=>n!==null&&n!==undefined&&n!==''&&Number.isFinite(Number(n));
const number=n=>valid(n)?Number(n):null;
const safe=n=>Number.isSafeInteger(number(n))?number(n):null;
const round=(n,d=2)=>Number.isFinite(n)?Number(n.toFixed(d)):null;
const mean=a=>a.length?round(a.reduce((s,n)=>s+n,0)/a.length):null;
const maximum=a=>a.length?round(Math.max(...a)):null;
const read=p=>JSON.parse(fs.readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const inside=(v,w)=>v>=w[0]&&v<w[1];
const fields=s=>Object.fromEntries([...s.matchAll(/(?:^|\s)(\w+)=([^\s]+)/g)].map(x=>[x[1],x[2]]));
function parseSerial(text,analyzed){
 const cpu=[],ufs=[];
 for(const line of text.split(/\r?\n/)){
  const m=/^cputop:\s+(\d+)\s+s:\s+(\d+)% in all:(.*)$/.exec(line);
  if(m){
   const row={sec:+m[1],total:+m[2],poster:0,backboardd:0};
   for(const p of m[3].matchAll(/([A-Za-z][\w.-]*)\[\d+\]\s+(\d+)%/g)){
    if(/poster/i.test(p[1]))row.poster+=+p[2];
    if(p[1]==='backboardd')row.backboardd+=+p[2];
   }
   cpu.push(row);
  }
  if(line.startsWith('p12713-ufs-io:')){
   const v=fields(line),ticks=safe(v.begin_ticks);
   if(ticks!==null)ufs.push({bootSeconds:ticks/HZ,op:v.op,error:safe(v.error),pid:safe(v.submit_pid)});
  }
 }
 const jobs=(analyzed?.gpuJobs||[]).filter(x=>safe(x.queuedTicks)!==null).map(x=>({
  ticket:safe(x.ticket),bootSeconds:safe(x.queuedTicks)/HZ,
  classification:x.classification||'UNKNOWN',traceComplete:!!x.trace?.complete,
  traceStatus:x.trace?.reason??'UNKNOWN',restoreMs:x.trace?.restoreMs??null,
  uploadBytes:x.gl?.uploadBytes??null
 }));
 const usbRates=(analyzed?.timerEvidence?.usbRates||[]).map(r=>({
  start:number(r.bootA),end:number(r.bootB),rateHz:number(r.rateHz)
 })).filter(r=>r.start!==null&&r.end!==null&&r.end>r.start&&r.rateHz!==null);
 return {cpu,ufs,jobs,usbRates};
}
function thermal(report,w){
 const readings=new Map();
 for(const t of report.temperatures||[]){
  const v=t.values||{},tick=safe(v.sample);
  if(tick!==null&&tick>0&&String(v.valid)==='1'&&number(v.big)!==null&&number(v.little)!==null&&number(v.gpu)!==null)
   readings.set(tick,{sec:tick/HZ,v});
 }
 const rows=[...readings.values()].sort((a,b)=>a.sec-b.sec).filter(x=>inside(x.sec,w));
 const result={clock:'DEVICE_TMU_26MHZ',samples:rows.length,firstBootSec:rows.length?round(rows[0].sec,3):null,
  lastBootSec:rows.length?round(rows.at(-1).sec,3):null};
 for(const [key,divisor] of [['big',1000],['little',1000],['gpu',1000],['battery',1]]){
  const nums=rows.map(r=>number(r.v[key])).filter(x=>x!==null).map(x=>x/divisor);
  result[key+'C']={mean:mean(nums),max:maximum(nums)};
 }
 let maxRise=null,witness=null;
 for(let i=1;i<rows.length;i++){
  const prev=rows[i-1],cur=rows[i],dt=cur.sec-prev.sec;
  if(dt<0.2)continue;
  for(const name of ['big','little','gpu']){
   const rise=(number(cur.v[name])-number(prev.v[name]))/(1000*dt);
   if(maxRise===null||rise>maxRise){maxRise=rise;witness={sensor:name,fromBootSec:round(prev.sec,3),toBootSec:round(cur.sec,3)};}
  }
 }
 result.maxAdjacentRiseCPerSec=round(maxRise,3);
 result.riseWitness=witness;
 result.maxGuardState=maximum(rows.map(x=>number(x.v.state)).filter(x=>x!==null));
 return result;
}
function windowStats(report,parsed,analysis,w){
 const cp=parsed.cpu.filter(x=>inside(x.sec,w));
 // Do not double count multiple cputop lines in one integral uptime second.
 const perSecond=new Map();
 for(const row of cp){const old=perSecond.get(row.sec);if(!old||old.total<row.total)perSecond.set(row.sec,row);}
 const seconds=[...perSecond.values()];
 const io=parsed.ufs.filter(x=>inside(x.bootSeconds,w));
 const m=analysis?.residencyAndThermal?.find(x=>x.bootWindow?.[0]===w[0]&&x.bootWindow?.[1]===w[1]);
 return {bootWindow:w,thermal:thermal(report,w),
  cpu:{clock:'CPUTOP_INTEGER_UPTIME_APPROX',rawRows:cp.length,uniqueSeconds:seconds.length,
   totalPercentPeak:maximum(seconds.map(x=>x.total)),totalPercentMeanOfSecondPeaks:mean(seconds.map(x=>x.total)),
   posterPercentPeak:maximum(seconds.map(x=>x.poster)),posterObservedSeconds:seconds.filter(x=>x.poster>0).length,
   backboarddPercentPeak:maximum(seconds.map(x=>x.backboardd)),cpuMilliseconds:null,
   scope:'sampled_user_sys_percent_not_IRQ_WFI_or_per_thread_CPU_ms'},
  ufs:{sampledRecords:io.length,sampledWrites:io.filter(x=>x.op==='W').length,
   sampledErrors:io.filter(x=>x.error!==0).length,scope:'sample_1_in_128_not_total_or_PRB_identity'},
  gpuJobs:parsed.jobs.filter(x=>inside(x.bootSeconds,w)).map(j=>({
   ticket:j.ticket,bootSeconds:round(j.bootSeconds,3),classification:j.classification,
   traceComplete:j.traceComplete,traceStatus:j.traceStatus,
   preceding30sPosterPeakPercent:maximum(parsed.cpu.filter(p=>p.sec>=j.bootSeconds-30&&p.sec<j.bootSeconds).map(p=>p.poster)),
   producer:'UNKNOWN_NOT_PROVEN_BY_CPU_BURST'})),
  mif:m?{boundsPercent:m.mandatoryMif?.fullWindowEstimatePercent??null,
   status:m.mandatoryMif?.status??'UNKNOWN',source:m.mandatoryMif?.source??null,
   clockResidencyPercent:m.clockResidencyPercent??null,
   scope:'governor_counter_not_verified_physical_DDR_rate'}:
   {boundsPercent:null,status:'PARSER_ANALYSIS_MISSING',clockResidencyPercent:null},
  usbCallbackPeriodsOverlapping:parsed.usbRates.filter(r=>r.start<w[1]&&r.end>w[0]),
 };
}
export function analyzeRun(directory){
 const dir=path.resolve(directory);
 const report=read(path.join(dir,'charger-protect.json'));
 if(!report.status||!Array.isArray(report.temperatures)||!Array.isArray(report.samples))
  throw new Error('UNRECOGNIZED_COLLECTOR:'+directory);
 const serialText=fs.readFileSync(path.join(dir,'serial.log'),'utf8');
 const analysisFile=path.join(dir,'p1596-hostv2-analysis.json');
 const analysis=fs.existsSync(analysisFile)?read(analysisFile):null;
 const auditFile=path.join(dir,'P1590-JOB-AUDIT.txt');
 const audit=fs.existsSync(auditFile)?fs.readFileSync(auditFile,'utf8'):'';
 const kernelSha=(audit.match(/kernel_commit=([0-9a-f]{40})/i)||[])[1]||null;
 const installerSha=(audit.match(/installer_commit=([0-9a-f]{40})/i)||[])[1]||null;
 if(analysis&&analysis.kernelSha!==kernelSha)throw new Error('SHA_MISMATCH:'+directory);
 const parsed=parseSerial(serialText,analysis);
 const queued=parsed.jobs.find(x=>x.ticket===5);
 const ticket5=queued?{bootSeconds:round(queued.bootSeconds,3),classification:queued.classification,
  uploadBytes:queued.uploadBytes,traceComplete:queued.traceComplete,
  posterPeakPrior30s:maximum(parsed.cpu.filter(p=>p.sec>=queued.bootSeconds-30&&p.sec<queued.bootSeconds).map(p=>p.poster)),
  sourceProcess:'UNKNOWN'}:null;
 const rates=parsed.usbRates.map(r=>r.rateHz);
 return {label:path.basename(dir),
  sourceFiles:['charger-protect.json','serial.log','P1590-JOB-AUDIT.txt','p1596-hostv2-analysis.json'].filter(s=>fs.existsSync(path.join(dir,s))),
  provenance:{kernelSha,installerSha,analysisMatches:!!analysis&&analysis.kernelSha===kernelSha,
   expectedKernel:kernelSha==='62595c6c42abfb3cc141a8408eb4b58a6eacc48f'},
  collector:{status:report.status,failure:report.failure??null,requestedSeconds:report.observationSeconds??null,
   elapsedMs:report.elapsedMs??null,readCommands:report.readCommands??null,hostWrites:report.hostWrites??null,
   firstBootSec:report.bootAgeFirstSec??null,lastBootSec:report.bootAgeLastSec??null},
  baseline:{bigFirstC:round(number(report.temperatures[0]?.values?.big)/1000),
   batteryFirstC:number(report.temperatures[0]?.values?.battery),
   chargerFirstMa:number(report.p1591First?.input_ma),chargerLastMa:number(report.lastP1591?.input_ma),
   chargerFault:number(report.lastP1591?.fault),mifFault:number(report.lastP1596?.mif_fault),
   gpuWakeFailed:number(report.after?.p1539_gpu_stats?.wake_failed)},
  trace:{mode:analysis?.traceQuality?.captureMode||'UNKNOWN',status:analysis?.traceQuality?.traceStatus||'UNKNOWN',
   records:analysis?.traceQuality?.traceRecords??null,missingInside:analysis?.traceQuality?.missingSeqInsideObservedRange??null,
   missingRanges:analysis?.traceQuality?.sampledRing?.trace?.missing??null,
   restoreFailed:analysis?.traceQuality?.restoreFailed??null},
  gpuTicket5:ticket5,
  usb:{source:'P6_CONNECTED_THREAD_CALL_NOT_IRQ',rates:parsed.usbRates,
   rangeHz:rates.length?[round(Math.min(...rates)),round(Math.max(...rates))]:null,
   meanHz:mean(rates),timerOwner:analysis?.timerEvidence?.threadOwner||'UNKNOWN',
   runtimeAdmissionReasons:'UNKNOWN_NOT_INSTRUMENTED',
   stockConnectedPollMs:2,linkDownPollMs:20,screenOffOptInDefaultMs:0,
   explicitOptInLogged:serialText.includes('p9-usb:')?'OBSERVED':'NOT_OBSERVED_NOT_PROOF_OF_NO_CHANGE',
   p125Snapshots:(analysis?.timerEvidence?.usbSnapshots||[]).map(s=>({bootSeconds:s.bootSeconds,
    displayOn:s.p125Status?.display_on??null,active:s.p125Status?.active??null})),
   kernelSource:'_diag_kernel/drivers/usb/hakios.dwc3.c:2326-2343',
   quietGate:['connected','!link_stopped','shot.phase==SHOT_OFF','ring_head==ring_tail','display_off','off_ms_admitted'],
   noPolicyChanges:true},
  windows:WINDOWS.map(w=>windowStats(report,parsed,analysis,w)),
  limits:['CPU_MS_IRQ_WFI_UNKNOWN','USB_ENDPOINT_LOG_ADMISSION_UNKNOWN','PRB_PRODUCER_UNKNOWN',
   'LOW_MIF_DDR_PARENT_UNDECODED','A_B_INITIAL_THERMAL_NOT_MATCHED']};
}
export function analyzePair(aDir,bDir){
 const A=analyzeRun(aDir),B=analyzeRun(bDir);
 const compared=WINDOWS.map((w,i)=>{
  const a=A.windows[i].mif.boundsPercent,b=B.windows[i].mif.boundsPercent;
  return {bootWindow:w,A_GovernorMifPercent:a,B_GovernorMifPercent:b,
   BminusABoundsPercent:a&&b?[round(b[0]-a[1]),round(b[1]-a[0])]:null,
   A_BigMeanC:A.windows[i].thermal.bigC.mean,B_BigMeanC:B.windows[i].thermal.bigC.mean};
 });
 const pass=[A,B].every(r=>r.provenance.expectedKernel&&r.provenance.analysisMatches&&r.collector.status==='OBSERVED_SHORT_SMOKE'&&
  r.collector.hostWrites===0&&r.baseline.chargerFault===0&&r.baseline.mifFault===0);
 return {schema:'p1596-poster-usb-offline-v1',runMode:'OFFLINE_READ_ONLY',
  safety:{logsSuitableForOfflineComparison:pass,deviceActions:0,kernelOrBootArgChanges:0},
  A,B,compared,conclusions:{poster:'TEMPORAL_CORRELATION_NOT_WAKE_OWNER',
   usb:'P6_CALLBACK_RATE_NOT_GIC_IRQ; ADMISSION_REASONS_UNKNOWN',
   mif:'GOVERNOR_RESIDENCY_NOT_PHYSICAL_DDR_CLOCK; IDLE_WINDOW_BELOW_75',
   next:'KEEP_SAFETY_AND_POLICY; NO_KERNEL_BUILD_UNTIL_ATTRIBUTION_IS_AVAILABLE'}};
}
export function markdown(r){
 const s=x=>x===null||x===undefined?'UNKNOWN':String(x);
 const b=x=>x?x.map(s).join('–'):'UNKNOWN';
 const out=['# P1596 offline Poster / USB forensic report','',
  'Read-only analysis of captured logs; no device access, build or policy changes.','',
  '| Metric | Baseline A | DIAG B |','|---|---|---|',
  '| Status | '+s(r.A.collector.status)+' | '+s(r.B.collector.status)+' |',
  '| Initial BIG temperature °C | '+s(r.A.baseline.bigFirstC)+' | '+s(r.B.baseline.bigFirstC)+' |',
  '| Initial battery temperature °C | '+s(r.A.baseline.batteryFirstC)+' | '+s(r.B.baseline.batteryFirstC)+' |',
  '| USB connected callbacks/s | '+b(r.A.usb.rangeHz)+' | '+b(r.B.usb.rangeHz)+' |',
  '','## Windows: device boot time, not process age','',
  '| Boot window | MIF A bounded % | MIF B bounded % | BIG mean °C A/B | Poster CPU sampled peak % A/B |',
  '|---|---|---|---|---|'];
 for(let i=0;i<r.compared.length;i++){
  const c=r.compared[i],wa=r.A.windows[i],wb=r.B.windows[i];
  out.push('| '+b(c.bootWindow)+'s | '+b(c.A_GovernorMifPercent)+' | '+b(c.B_GovernorMifPercent)+' | '+
   s(c.A_BigMeanC)+' / '+s(c.B_BigMeanC)+' | '+s(wa.cpu.posterPercentPeak)+' / '+s(wb.cpu.posterPercentPeak)+' |');
 }
 out.push('','## GPU ticket 5','',
  'A: '+JSON.stringify(r.A.gpuTicket5),'',
  'B: '+JSON.stringify(r.B.gpuTicket5),'',
  '## Interpretation and next action','',
  '- PosterBoard sample load preceding ticket #5 does not prove its timer/PRB producer.',
  '- Cputop is approximate uptime sampling, not per-process CPU-ms, GIC IRQ or WFI residency.',
  '- UFS rows are sampled 1-in-128; missing paths do not prove absence of PRB/file work.',
  '- MIF residence percentages come from governor counters; physical 676 MHz DDR remains unverified.',
  '- P6 connected callback cadence is not a GIC timer IRQ or exact timer thread owner.',
  '- Current binary has no per-condition USB admission refusal counters: identify link, EP, pending log and screen status before changing polling.',
  '- Initial device/battery thermal and charger states differ; heat delta is not proof of DIAG impact.',
  '- Do not bypass thermal/charger/USB recovery guards, lower MIF OPP or enable PSCI.','');
 return out.join('\n');
}
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 const [a,b,out]=process.argv.slice(2);
 if(!a||!b||!out){console.error('usage: node p1596-poster-usb-forensics.mjs <A-dir> <B-dir> <out.json>');process.exit(2);}
 try{
  const report=analyzePair(a,b);fs.writeFileSync(out,JSON.stringify(report,null,2)+'\n');
  const md=out.replace(/\.json$/i,'')+'.md';fs.writeFileSync(md,markdown(report));
  console.log('OFFLINE '+out+' + '+md+' | valid='+report.safety.logsSuitableForOfflineComparison);
 }catch(e){console.error('OFFLINE_ERROR: '+e.message);process.exitCode=1;}
}
