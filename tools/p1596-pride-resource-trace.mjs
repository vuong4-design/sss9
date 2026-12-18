/**
 * Offline parser for the v1 process-local Pride bridge breadcrumbs.
 * IDs are not addresses, cross-process IDs, or GPU tickets.
 */
const marker='p1596-pride-resource:';
const tokens='v pid seq tid up_us event q c t parent kind ok why fmt type usage storage samples mips'.split(' ');
const maxU64=18446744073709551615n;
const starts=/^HakiosMetal\[PridePosterExtension (\d+)\]:\s+p1596-pride-resource:\s+(.+)$/;
const events=new Set('command_create command_variant texture_create texture_view texture_bind dict_enter dict_return commit_request scheduled submit_return owners_release texture_release command_release identity_gap budget'.split(' '));
const maxRows=51;
const bootLine=/^usb:\s+kern\.hakios\.p1273_boot_identity\s*=.*\bnonce=([0-9a-f]{16})(?:\s|$)/i;
const uint=(s,max)=>typeof s==='string'&&/^\d{1,16}$/.test(s)&&Number.isSafeInteger(+s)&&+s<=max?+s:null;

function parseRow(raw,line) {
 const hit=starts.exec(raw);
 if(!hit)return null;
 const fields=hit[2].trim().split(/\s+/);
 if(fields.length!==tokens.length||fields.some((value,i)=>!value.startsWith(tokens[i]+'=')||!/^[a-z_0-9]+=([a-z_]+|[0-9]+)$/.test(value)))return null;
 const f=Object.fromEntries(fields.map(x=>x.split('=')));
 if(f.v!=='1'||!events.has(f.event)||!['0','1'].includes(f.ok)||!/^\d{1,20}$/.test(f.tid)||BigInt(f.tid)>maxU64)return null;
 const out={line,event:f.event,tid:f.tid};
 for(const key of tokens.filter(x=>!['v','event','tid'].includes(x))){
  out[key]=uint(f[key],key==='up_us'?Number.MAX_SAFE_INTEGER:0xffffffff);
  if(out[key]===null)return null;
 }
 if(!out.pid||out.pid!==Number(hit[1])||out.seq<1||out.seq>maxRows||!out.up_us)return null;
 if(out.event==='budget'&&(out.kind>6||out.c||out.q||out.t||out.ok||out.why!==1))return null;
 if(out.event==='identity_gap'&&(out.kind<1||out.kind>3||out.c||out.q||out.t||out.ok||out.why!==1))return null;
 if(out.event==='texture_bind'&&(!out.q||!out.c||out.kind<1||out.kind>5))return null;
 if(out.event==='command_create'&&(!out.q||Boolean(out.c)!==Boolean(out.ok)))return null;
 if(out.event==='command_variant'&&(!out.q||out.c||!out.ok||![1,2].includes(out.kind)))return null;
 if(['dict_enter','dict_return','commit_request','scheduled','submit_return','owners_release','command_release'].includes(out.event)&&(!out.q||!out.c))return null;
 if(['texture_create','texture_view','texture_release'].includes(out.event)&&Boolean(out.t)!==Boolean(out.ok))return null;
 return out;
}
export function analyzePrideResources(lines,{spawns=[],crashes=[],nonce,distinctBoot=true}={}) {
 const observed=new Set(),byPid=new Map();
 let markerRows=0,rejectedRows=0;
 for(const [i,line] of lines.entries()){
  const n=bootLine.exec(line)?.[1];if(n)observed.add(n.toLowerCase());
  if(!line.includes(marker))continue;
  markerRows++;
  const row=parseRow(line,i+1);
  if(!row){rejectedRows++;continue;}
  if(!byPid.has(row.pid))byPid.set(row.pid,[]);
  byPid.get(row.pid).push(row);
 }
 const hasBoot=Boolean(distinctBoot&&typeof nonce==='string'&&observed.size===1&&observed.has(nonce.toLowerCase()));
 const processes=[];
 for(const [pid,rows] of byPid){
  const starts=spawns.filter(x=>x.pid===pid),ends=crashes.filter(x=>x.pid===pid);
  rows.sort((a,b)=>a.seq-b.seq||a.line-b.line);
  const collisions=new Set(rows.map(x=>x.seq)).size!==rows.length;
  const threadTime=new Map();
  let discontinuity=false;
  for(const row of rows){
   if(row.tid==='0')continue;
   if(row.up_us<(threadTime.get(row.tid)??0))discontinuity=true;
   threadTime.set(row.tid,row.up_us);
  }
  const missingSequenceCount=rows.at(-1).seq-new Set(rows.map(x=>x.seq)).size;
  const bucketsSuppressed=rows.filter(x=>x.event==='budget').map(x=>x.kind);
  const identityGapCount=rows.filter(x=>x.event==='identity_gap').length;
  const unknownTextureBinds=rows.filter(x=>x.event==='texture_bind'&&x.ok&&!x.t).length;
  const exactLifecycle=starts.length===1&&ends.length<=1&&
   rows.every(x=>x.line>starts[0].line&&(!ends.length||x.line<ends[0].line));
  const inputStatus=!hasBoot?'UNVERIFIED_BOOT':!exactLifecycle?'UNVERIFIED_PID_LIFECYCLE':
   collisions||discontinuity?'AMBIGUOUS_SEQUENCE_OR_CLOCK':'WITNESSED_PID_IN_CAPTURE';
  const pairs=[];
  if(inputStatus==='WITNESSED_PID_IN_CAPTURE'){
   const seen=new Set();
   for(const row of rows.filter(x=>x.event==='texture_bind'&&x.ok&&x.t)){
    const key=row.c+':'+row.t;
    if(seen.has(key))continue;
    seen.add(key);
    pairs.push({command:row.c,queue:row.q,texture:row.t,firstBindLine:row.line,role:row.kind,
     commandCreateObserved:rows.some(x=>x.event==='command_create'&&x.c===row.c&&x.q===row.q&&x.seq<row.seq),
     textureCreateObserved:rows.some(x=>['texture_create','texture_view'].includes(x.event)&&x.t===row.t&&x.seq<row.seq)});
   }
  }
  processes.push({pid,inputStatus,spawnLine:starts.length===1?starts[0].line:null,
   crashLine:ends.length===1?ends[0].line:null,missingSequenceCount,bucketsSuppressed,identityGapCount,unknownTextureBinds,
   coverage:missingSequenceCount||bucketsSuppressed.length||identityGapCount||unknownTextureBinds?'KNOWN_GAP_OR_CAP':'OBSERVED_ROWS_ONLY_TAIL_UNKNOWN',
   pairs,rows});
 }
 const status=!markerRows?'NOT_CAPTURED':!hasBoot?'UNVERIFIED_BOOT':!processes.length?'NO_VALID_ROWS':
  processes.some(x=>x.inputStatus==='WITNESSED_PID_IN_CAPTURE')?'OBSERVED_BRIDGE_ROWS':'NO_VERIFIED_PID_LIFECYCLE';
 return {status,markerRows,rejectedRows,processes,
  clock:'CLOCK_UPTIME_RAW_US; NO WALL OR KERNEL TICK CONVERSION',
  inference:'BRIDGE_OPERATIONS_ONLY; NO_MPS_FAULT_CAUSE, GPU_OWNER, RENDER_SUCCESS OR COMPLETE_COVERAGE INFERRED'};
}
