import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
const dir=fs.mkdtempSync(path.join(os.tmpdir(),'p1596-diag-'));
const infile=path.join(dir,'capture.json'),outfile=path.join(dir,'report.json');
const node=(x)=>spawnSync(process.execPath,[path.resolve('tools/p1596-diag-parse.mjs'),infile,outfile],{encoding:'utf8'});
const record=(seq,ev,stage=0,src='0',rc=0)=>
 `${seq}:${26000000+seq*1000}:1:${ev}:${stage}:${src}:0:1794000:676000:${rc}:0:0`;
const clk=(seq,phase,quality='20')=>
 `${seq}:${26000000+seq*1000}:1:${phase}:${quality}:e01a0200:e01a0200:0:0:3588000:3588000`;
const sample=(sample,mifMs)=>({
 atMs:sample/26000,before:{next:'3',overwritten:'0'},after:{next:'4',overwritten:'0'},
 pages:[{page:0,head:'3',rows:[record(3,6),record(2,5,0,'a'),record(1,3)]}],
 clocks:[{page:0,head:'2',rows:[clk(2,2,'04'),clk(1,1)]}],
 mif:{mif_ms:String(mifMs)},temp:{sample:String(sample)}
});
const data={status:'OBSERVED_SHORT_SMOKE',bootAgeFirstSec:60,bootAgeLastSec:500,
 diagTrace:{schema:1,first:{next:'1'},last:{next:'4',overwritten:'0',unattrib:'2',irq_deferred:'1',restore_failed:'0'},
 batches:[sample(26000000*200,40000),sample(26000000*220,50000)]},
 temperatures:[{values:{sample:String(26000000*200),big:'59000',little:'58000',gpu:'57000',battery:'37'}}]};
fs.writeFileSync(infile,JSON.stringify(data));
let r=node();assert.equal(r.status,0,r.stderr);
let out=JSON.parse(fs.readFileSync(outfile,'utf8'));
assert.equal(out.wakeAndReentry.length,1);
assert.equal(out.wakeAndReentry[0].restore,'RESTORE_OK');
assert.equal(out.wakeAndReentry[0].firstWake,'UNKNOWN'); // event 5 is RESTORE_BEGIN, not WAKE
assert.equal(out.wakeAndReentry[0].sourceMask,null);
assert.equal(out.clockEvidence[1].state,'PLL_INVALID');
assert.equal(out.traceQuality.traceRecords,3);
assert.equal(out.residencyAndThermal[1].burstOnly.governorResidencyPercent,50);
for(const b of data.diagTrace.batches)b.pages[0].rows=record(1,3)+','+record(3,6);
fs.writeFileSync(infile,JSON.stringify(data));r=node();assert.equal(r.status,0,r.stderr);
out=JSON.parse(fs.readFileSync(outfile,'utf8'));assert.equal(out.traceQuality.missingSeqInsideObservedRange,1);
data.diagTrace.batches[0].pages[0].rows='bad:record';
fs.writeFileSync(infile,JSON.stringify(data));r=node();assert.equal(r.status,0,r.stderr);
out=JSON.parse(fs.readFileSync(outfile,'utf8'));assert(out.traceQuality.invalidRecords>0);
delete data.diagTrace;fs.writeFileSync(infile,JSON.stringify(data));r=node();assert.equal(r.status,2);
fs.rmSync(dir,{recursive:true,force:true});
console.log('PASS P1596-DIAG offline parser: rows, missing, duplicates, clock status and absent schema');
