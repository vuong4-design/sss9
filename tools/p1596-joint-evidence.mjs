#!/usr/bin/env node
// Offline reader. No device transport, sysctl writes or inferred clock residency.
import fs from 'node:fs';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
const HZ=26_000_000n, Q=new Set(['ok','map_fail','busy','unstable','invalid_parent']);
const P=['pll_shared0','pll_shared1','pll_shared0_div2','pll_shared1_div2','pll_shared2','pll_shared0_div4','pll_shared2_div2','oscclk'];
const S=new Set(['unknown_timing','held_later_activity','held_cooldown','no_shorter_grace','timing_only_unqualified']);
const keys=['ddr_mux_a','ddr_mux_b','top_mux_a','top_mux_b','top_gate_a','top_gate_b','source_a','source_b','div_a','div_b','div2_a','div2_b'];
function fields(raw){
 const vals={};
 for(const m of raw.matchAll(/(?:^|\s)([a-z0-9_]+)=([^\s]+)/g)){
  if(Object.hasOwn(vals,m[1]))return null;
  vals[m[1]]=m[2];
 }
 return vals;
}
const u=(v,max=Number.MAX_SAFE_INTEGER)=>typeof v==='string'&&/^\d{1,15}$/.test(v)&&Number(v)<=max?Number(v):null;
const t=v=>typeof v==='string'&&/^\d{1,20}$/.test(v)&&BigInt(v)>0n?BigInt(v):null;
const hasBit=(v,b)=>(Number(v)&b)!==0;
function sec(ticks) {return Number(ticks/HZ)+Number(ticks%HZ)/Number(HZ);}
function mif(row){
 const at=t(row.at),khz=u(row.ddrphy2x_khz,10_000_000);
 if(row.version!=='2'||row.gate!=='raw_only'||row.scope!=='selected_leaf_not_dram'||!at||khz===null||!Q.has(row.quality)||
    keys.some(k=>typeof row[k]!=='string'||!/^0x[0-9a-f]{1,8}$/i.test(row[k])))return null;
 if(row.quality!=='ok') {
  if(khz!==0||(row.parent!=='unknown'&&!(row.quality==='invalid_parent'&&[...P,'pll_mif'].includes(row.parent))))return null;
  return {bootSeconds:sec(at),selectedKHz:null,quality:row.quality,raw:row};
 }
 const alt=hasBit(row.ddr_mux_b,1),parent=alt?P[Number(row.top_mux_b)&7]:'pll_mif';
 if(khz===0||row.parent!==parent||row.ddr_mux_a!==row.ddr_mux_b||hasBit(row.ddr_mux_b,65536)||
    row.source_a!==row.source_b||(alt&&(row.top_mux_a!==row.top_mux_b||hasBit(row.top_mux_b,65536)||row.top_gate_a!==row.top_gate_b)))return null;
 const ndiv=parent==='pll_shared0_div4'?2:parent.endsWith('_div2')?1:0;
 const bit=x=>Number(x)&1;
 const N=Number(row.source_b), p=(N>>>8)&63,m=(N>>>16)&1023, sh=N&7;
 if(ndiv&&(row.div_a!==row.div_b||hasBit(row.div_b,65536)))return null;
 if(ndiv===2&&(row.div2_a!==row.div2_b||hasBit(row.div2_b,65536)))return null;
 if(parent!=='oscclk'&&(!p||!m||(N>>>29&5)!==5))return null;
 let expect=parent==='oscclk'?26000:Math.floor(26000*m/(p*2**sh));
 if(ndiv)expect=Math.floor(expect/(1+bit(row.div_b)));
 if(ndiv===2)expect=Math.floor(expect/(1+bit(row.div2_b)));
 if(khz!==expect)return null;
 return {bootSeconds:sec(at),selectedKHz:khz,quality:row.quality,raw:row};
}
function shadow(row){
 const at=t(row.at), ticket=u(row.ticket,24), gainMs=u(row.gain_ms,15000);
 if(row.version!=='1'||row.phase!=='off'||row.scope!=='retrospective_no_write'||!at||!ticket||
    gainMs===null||row.shadow_ms!=='5000'||!S.has(row.reason))return null;
 const g=u(row.grace_ms,15000),c=u(row.cooldown_ms,15000);
 if(!g||g!==c||gainMs>Math.max(0,g-5000)||['quiet_age','wake_age','first_job_age','delayed_activity'].some(x=>u(row[x])===null)||
    (row.reason!=='timing_only_unqualified'&&gainMs!==0))return null;
 return {bootSeconds:sec(at),ticket,gainMs,reason:row.reason,raw:row};
}
export function analyze(serial){
 const rows=String(serial).split(/\r?\n/), nonces=new Set(), starts=new Map(), mc=[], gc=[], errors=[];
 for(const [i,l] of rows.entries()){
  if(/kern\.hakios\.p1273_boot_identity\s*=/.test(l)){
   const nonce=l.match(/\bnonce=([a-f0-9]{16})\b/i)?.[1].toLowerCase();
   if(nonce)nonces.add(nonce);
  }
  const job=l.match(/p1542-gpu-job:\s+ticket=(\d+).*\bjob_end=(\d+)/);
  if(job){const ticket=u(job[1],24);if(ticket){if(!starts.has(ticket))starts.set(ticket,[]);starts.get(ticket).push({i,at:t(job[2])});}}
  const a=l.match(/\bkern\.hakios\.p1596_mif_switch_v2\s*=\s*(version=.*)$/);
  const b=l.match(/\bp1596-gpu-shadow:\s*(version=.*)$/);
  if(a||b){
   const f=fields((a||b)[1]); const parsed=f&&(a?mif(f):shadow(f));
   if(!parsed) errors.push({line:i+1,kind:a?'MIF_V2':'GPU_SHADOW'});
   else (a?mc:gc).push({line:i+1,...parsed});
  }
 }
 const unique=nonces.size===1;
 for(const x of gc){
  const matches=starts.get(x.ticket)||[];
  x.ticketWitness=unique&&matches.length===1&&matches[0].i<x.line-1&&matches[0].at&&matches[0].at<=BigInt(x.raw.at)?'SAME_CAPTURE_TICKET':'UNKNOWN';
 }
 return {schema:'p1596-joint-evidence-v1',bootNonce:unique?[...nonces][0]:null,bootBinding:unique?'SINGLE_OBSERVED_NONCE':'UNKNOWN',
  mifStatus:mc.length?'OBSERVED_ROWS_ONLY':'NOT_CAPTURED',shadowStatus:gc.length?'OBSERVED_ROWS_ONLY':'NOT_CAPTURED',
  mif:mc,gpuShadow:gc,rejectedRows:errors,
  caution:'Selected clock is not DRAM or residence. Shadow is retrospective, keeps active post-wake cooldown and never classifies a periodic workload.'};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){
 if(process.argv.length!==3){console.error('usage: node p1596-joint-evidence.mjs <serial.log>');process.exitCode=2;}
 else console.log(JSON.stringify(analyze(fs.readFileSync(process.argv[2],'utf8')),null,2));
}
