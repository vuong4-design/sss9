import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import path from 'node:path';
const env={...process.env};
if(process.platform==='win32'){
 const git=path.join(process.env.ProgramFiles||'C:\\Program Files','Git'),bash=path.join(git,'bin','bash.exe');
 if(!env.BASH_PATH && existsSync(bash))env.BASH_PATH=bash;
 env.Path=[path.join(git,'bin'),path.join(git,'cmd'),env.Path||env.PATH||''].join(path.delimiter);env.PATH=env.Path;
}
function check(cmd,args){
 return new Promise((resolve,reject)=>{
  const child=spawn(cmd,args,{env,stdio:'inherit'});
  child.once('error',reject);
  child.once('close',(code,signal)=>code===0?resolve():reject(new Error(`${args.join(' ')}: exit ${code??signal}`)));
 });
}
// Independent shell guard uses its own temporary lock directory. Host mocks
// and firmware checks retain their original serial order; no test is skipped.
// Run both lanes to completion within the standard verification timeout.
async function hostChecks(){
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1545-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1546-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1547-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1548-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1549-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1550-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1551-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1552-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1553-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1554-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1555-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1556-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1557-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1558-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1559-auto.ps1']);
 await check(process.execPath,['tools/test-p1559-firmware.mjs']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1560-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1561-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1562-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1563-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1564-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1565-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1566-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1567-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1568-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1569-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1570-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1571-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1572-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1573-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1574-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1575-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1576-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1577-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1578-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1579-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1580-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1581-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1582-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1583-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1584-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1585-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1587-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1588-auto.ps1']);
 await check(process.execPath,['tools/test-p1588-profile.mjs']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1589-auto.ps1']);
 await check(process.execPath,['tools/test-p1589-profile.mjs']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1590-auto.ps1']);
 await check(process.execPath,['tools/test-p1590-profile.mjs']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1591-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1592-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1593-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1594-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1595-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-s9-rev1596-auto.ps1']);
 await check(process.platform==='win32'?'powershell.exe':'pwsh',['-NoProfile','-ExecutionPolicy','Bypass','-File','tools/test-p1596-hostv2-collector.ps1']);
}
const results=await Promise.allSettled([
 check(process.execPath,['tools/test-p1273-build-guard.mjs']),
 check(process.execPath,['tools/test-p1596-diag.mjs']),
 check(process.execPath,['tools/test-p1596-hostv2.mjs']),
 hostChecks(),
]);
for(const r of results)if(r.status==='rejected'){console.error(r.reason);process.exitCode=1;}
if(!process.exitCode)console.log('PASS P1596 installer guard and host mocks (native and device validation separate)');
