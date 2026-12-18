import {strict as a} from 'node:assert';
import {analyze} from './p1596-joint-evidence.mjs';

const boot='usb: kern.hakios.p1273_boot_identity = version=1 nonce=0123456789abcdef';
const mk=(n,q='ok')=>'usb: kern.hakios.p1596_mif_switch_v2 = version=2 quality='+q+' ddrphy2x_khz='+n+
 ' ddr_mux_a=0x1 ddr_mux_b=0x1 top_mux_a=0x4 top_mux_b=0x4 top_gate_a=0x10000000 top_gate_b=0x10000000'+
 ' source_a=0xa1900d00 source_b=0xa1900d00 div_a=0x0 div_b=0x0 div2_a=0x0 div2_b=0x0'+
 ' parent='+(q==='ok'?'pll_shared2':'unknown')+' gate=raw_only scope=selected_leaf_not_dram at=5200000000';
const j='p1542-gpu-job: ticket=4 off_at=1 wake_begin=10 wake_end=11 job_end=12 owner=0';
const g='p1596-gpu-shadow: version=1 ticket=4 phase=off at=390000000112 shadow_ms=5000 grace_ms=15000 cooldown_ms=15000 quiet_age=15000 wake_age=15008 first_job_age=15008 delayed_activity=8 gain_ms=8 reason=timing_only_unqualified scope=retrospective_no_write';
const data=analyze([boot,mk(800000),mk(0,'unstable'),j,g].join('\n'));
a.equal(data.bootNonce,'0123456789abcdef');
a.equal(data.mif[0].selectedKHz,800000);
a.equal(data.mif[1].selectedKHz,null);
a.equal(data.mif[0].bootSeconds,200);
a.equal(data.gpuShadow[0].gainMs,8);
a.equal(data.gpuShadow[0].ticketWitness,'SAME_CAPTURE_TICKET');
a.deepEqual(data.rejectedRows,[]);
a.equal(analyze([boot,mk(676000)].join('\n')).rejectedRows.length,1);
a.equal(analyze([boot,mk(800000).replace('top_mux_b=0x4','top_mux_b=0x6')].join('\n')).rejectedRows.length,1);
a.equal(analyze([boot,g.replace('cooldown_ms=15000','cooldown_ms=5000')].join('\n')).rejectedRows.length,1);
a.equal(analyze([boot,g.replace('gain_ms=8','gain_ms=8 gain_ms=9')].join('\n')).rejectedRows.length,1);
a.equal(analyze([boot,j,g.replace('reason=timing_only_unqualified','reason=held_later_activity')].join('\n')).rejectedRows.length,1);
a.equal(analyze([boot,j,g.replace('reason=timing_only_unqualified','reason=held_later_activity').replace('gain_ms=8','gain_ms=0')].join('\n')).gpuShadow[0].reason,'held_later_activity');
a.equal(analyze([boot,j,g,boot.replace('0123456789abcdef','1111456789abcdef')].join('\n')).gpuShadow[0].ticketWitness,'UNKNOWN');
a.equal(analyze([boot,j,j,g].join('\n')).gpuShadow[0].ticketWitness,'UNKNOWN');
a.equal(analyze([boot,g].join('\n')).gpuShadow[0].ticketWitness,'UNKNOWN');
a.equal(analyze(boot).mifStatus,'NOT_CAPTURED');
a.equal(analyze(boot).shadowStatus,'NOT_CAPTURED');
console.log('P1596 joint evidence: V2 coherent source, retrospective shadow and unavailable coverage PASS');
