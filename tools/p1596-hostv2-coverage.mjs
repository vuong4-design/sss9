// Offline only. Device time in milliseconds; the two clocks never share an origin.
const uint = v => /^\d+$/.test(String(v)) && Number.isSafeInteger(+v) ? +v : null;
const round = n => +n.toFixed(3);
const tempNow = t => {
 const sample=uint(t?.sample), age=uint(t?.age_ms);
 return String(t?.valid)==='1' && sample>0 && age!==null && age<=2000 ? sample/26000 + age : null;
};
function legacy(serial) {
 const rows=[]; let prev=null, prev2=null;
 for(const [i,line] of (serial||'').split(/\r?\n/).entries()){
  // Match only a completed ACM reply, not the echoed request or kernel chatter.
  const m=/^usb:[ \t]+(?:sysctl[ \t]+)?kern\.hakios\.(\w+)(?:[ \t]+=[ \t]+|:[ \t]*)(.*)$/.exec(line);
  if(!m)continue;
  const f=Object.fromEntries([...m[2].matchAll(/(?:^|\s)(\w+)=(\S+)/g)].map(x=>[x[1],x[2]]));
  if(m[1]==='p1530_temperature') rows.push({kind:'temp',time:tempNow(f),line:i+1});
  if(m[1]==='p1596_mif676_stats' && (prev==='p1595_mif_stats'||(prev==='p1530_temperature'&&prev2==='p1596_revision')))
   rows.push({kind:'mif',counter:uint(f.mif_ms),line:i+1});
  prev2=prev;prev=m[1];
 }
 return rows;
}
export function mandatoryMif(report,serial) {
 const timed=Array.isArray(report.mifReadings);
 const rows=timed ? [...(report.temperatures||[]).map(x=>({kind:'temp',time:tempNow(x.values),sendMs:uint(x.sendMs),receiveMs:uint(x.receiveMs)})),
  ...report.mifReadings.map(x=>({kind:'mif',counter:uint(x.mif_ms),sendMs:uint(x.sendMs),receiveMs:uint(x.receiveMs)}))]
  .sort((a,b)=>a.sendMs-b.sendMs || a.receiveMs-b.receiveMs || (a.kind==='temp'?-1:1)) : legacy(serial);
 let prev=null,waiting=[],readings=[],unbracketed=0,invalid=0,previousCounter=null;
 let lastNow=null;
 for(const r of rows){
  if(timed && (r.sendMs===null||r.receiveMs===null||r.receiveMs<r.sendMs)){invalid++;continue}
  if(r.kind==='temp'){
   if(r.time===null)continue;
   if(lastNow!==null && r.time+1<lastNow)invalid++;
   lastNow=r.time;
   for(const p of waiting){
    if(!prev || r.time+1<prev.time || (timed && (prev.receiveMs>p.sendMs || p.receiveMs>r.sendMs))){unbracketed++;continue}
    // A TMU reply timestamps a recent *sample*: add age_ms rather than
    // treating a cached sample tick as the sysctl reply time. Allow ms quantization.
    readings.push({...p,lo:prev.time-1,hi:r.time+1});
   }
   prev=r;waiting=[];
  }else{
   if(r.counter===null || (previousCounter!==null && r.counter<previousCounter)){invalid++;continue}
   previousCounter=r.counter;
   waiting.push(r);
  }
 }
 return {source:timed?'HOST_REQUEST_REPLY_TMU':'SERIAL_MANDATORY_TMU_BRACKETS',readings,unbracketed:unbracketed+waiting.length,invalid};
}
export function windowEstimate(data,from,to){
 const a=from*1000,b=to*1000,w=b-a;
 const pts=data.readings, inside=pts.filter(p=>p.lo>=a && p.hi<=b);
 const span=inside.length>=2?Math.max(0,inside.at(-1).lo-inside[0].hi):0;
 const out={source:data.source,windowSeconds:w/1000,bracketedReadsInside:inside.length,
  guaranteedInteriorSeconds:round(span/1000),interiorBootSeconds:inside.length>=2 && span>0?[round(inside[0].hi/1000),round(inside.at(-1).lo/1000)]:null,
  fullWindowEstimatePercent:null,status:'INSUFFICIENT_ENDPOINT_COVERAGE'};
 if(data.invalid){out.status='INVALID_TIMELINE_OR_COUNTER';return out}
 if(!pts.some(p=>p.hi<=a)||!pts.some(p=>p.lo>=b))return out;
 // C(t) is monotone and gains at most 1 ms/ms. Do not interpolate or
 // assume constant load between observations. Allow integer-ms quantization.
 const bound=t=>[Math.max(0,...pts.map(p=>p.counter-Math.max(0,p.hi-t)-1)),
  Math.min(...pts.map(p=>p.counter+Math.max(0,t-p.lo)+1))];
 const [al,ah]=bound(a),[bl,bh]=bound(b);
 const low=Math.max(0,bl-ah),high=Math.min(w,bh-al);
 if(al>ah || bl>bh || high<low){out.status='INCONSISTENT_COUNTER_BOUNDS';return out}
 out.fullWindowEstimatePercent=[Math.floor(10000*low/w)/100,Math.ceil(10000*high/w)/100];
 out.status='BOUNDED_ESTIMATE_NOT_ACCEPTANCE';return out;
}
// Ranges are inclusive. No enumeration of untrusted near-2^53 sequence counts.
export function seqCoverage(oldest,next,seqs){
 oldest=uint(oldest);next=uint(next);
 if(oldest===null || next===null || oldest<1 || next<oldest)return {status:'UNKNOWN',expected:null,missing:null};
 const missing=[];let cursor=oldest;
 for(const n of [...new Set(seqs)].sort((a,b)=>a-b)){
  if(n<cursor || n>=next)continue;
  if(n>cursor)missing.push([cursor,n-1]);cursor=n+1;
 }
 if(cursor<next)missing.push([cursor,next-1]);
 return {status:missing.length?'PARTIAL':'COMPLETE_TO_SAMPLED_HEAD',expected:next>oldest?[oldest,next-1]:[],missing};
}
export function ringRanges(info,traceSeqs,clockSeqs){
 const next=uint(info?.clock_next),capacity=uint(info?.clock_capacity);
 return {trace:seqCoverage(info?.oldest,info?.next,traceSeqs),
  clock:seqCoverage(capacity>0&&next!==null?Math.max(1,next-capacity):null,next,clockSeqs)};
}
