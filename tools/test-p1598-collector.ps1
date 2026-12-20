#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptPath = Join-Path $here 's9-p1598-2c-smoke.ps1'

# 1. PowerShell AST syntax check
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errors)
if ($errors.Count -gt 0) {
  throw "Syntax errors in s9-p1598-2c-smoke.ps1: $($errors | Out-String)"
}

# 2. Verify no hardcoded CI #29 epoch=1797742431 or g3b5bf64b lock remains in banner verification
$raw = Get-Content -LiteralPath $scriptPath -Raw -Encoding UTF8
if ($raw -match 'epoch=1797742431') { throw 'Hardcoded CI #29 epoch still present' }
if ($raw -match 'g3b5bf64b') { throw 'Hardcoded P1597 commit still present' }
if ($raw -notmatch 'p1598-\(init\|act\|xpc\|cache\|snap\):') { throw 'Missing p1598-* filter in collector' }

# 3. Extract and unit-test Load-P1598Receipt + Record-P1597BootLine + Assert-P1597Boot against a synthetic P1598 receipt
$tmp = Join-Path $here (".p1598-coll-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  $lockedArgs = 'cpus=8 bootcpu=2 ufs=3 ufs_write=1 wifi=1 cam=5 brightness_bridge=1 camtl=0 metal=2 mfc=5 poster_retry=2 system_apfs=ufs_SYSTEM var_hfs=ufs_USERDATA_data shub=6 bt=7 fps_log=1 hi=2 panel=1 p122=1 p12_gpu_boot_auto=1 mali_gov=1 mali_gov_frame=450 mali_probe=1 p3power=1 max77705_fg_s=10 p1273=1 p1274=1 p1275=1 p12751=1 p12752=1 p12753=1 p12754=1 p127545_qch=1 p127545_disp=1 p127545_ect=1 p1277=1 p1278=2 p1279=1 c68=1'
  $receiptObj = @{
    version = 1
    profile = 'P1598_POSTER_TRACE_2C_FOLLOWUP_BOOT_ONLY'
    trace_contract = 2
    boot_write_target = 'BOOT'
    userdata_format_payload = $false
    existing_system_required = $true
    companion_system_packaged = $false
    crash_diagnostics = $false
    bundled_ssh = $false
    runtime = 'metal2vulkan-720ef1ce9ae2-c22927fe6fb4edb4'
    kernel_commit = 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
    installer_commit = '1111111122222222333333334444444455555555'
    packaging_commit = '54ae71c61be964582d2b97b5f3e5cee9fee481a9'
    boot_epoch = 1798001122
    boot_args = $lockedArgs
    profiler_dylib_path = '/redwood/lib/libhakios.profiler.dylib'
    profiler_dylib_type = 'regular'
    profiler_dylib_sha256 = ('ab' * 32)
  }
  $receiptFile = Join-Path $tmp 'P1598-POSTER-TRACE-2C-BOOT-ONLY.json'
  $receiptObj | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $receiptFile -Encoding UTF8

  # Load only the function definitions up to Get-P1597Uint into an isolated scriptblock
  $idxStart = $raw.IndexOf('$script:P1597Kernel=')
  $idxEnd = $raw.IndexOf('function Get-P1597Uint')
  if ($idxStart -lt 0 -or $idxEnd -le $idxStart) { throw 'Failed to locate receipt/banner block' }
  $snippet = $raw.Substring($idxStart, $idxEnd - $idxStart)
  $ReceiptPath = $receiptFile
  . ([scriptblock]::Create($snippet))

  Load-P1598Receipt $receiptFile
  $goodBanner = "com.apple.xpc.launchd|0 <Notice>: boot-args = debug=0x8 rd=md0 ufs_shared_pa=0x80000000 hakios_kver=2.1.13-scion-darwin22.5-exynos9810-ga1b2c3d4 loader_return_after=0 epoch=1798001122 $lockedArgs"
  Record-P1597BootLine $goodBanner
  $prov = Assert-P1597Boot 'version=1 nonce=0123456789abcdef'
  if ($prov.trace_contract -ne 2) { throw 'Wrong trace contract in provenance' }
  if ($prov.epoch -ne 1798001122) { throw 'Epoch mismatch in provenance' }
  if ($prov.profiler_dylib_sha256 -cne ('ab' * 32)) { throw 'Profiler SHA mismatch in provenance' }

  # Wrong epoch must fail
  $script:P1597BootArgs = $null
  $badEpochBanner = $goodBanner.Replace('epoch=1798001122', 'epoch=1797742431')
  Record-P1597BootLine $badEpochBanner
  $threw = $false
  try { [void](Assert-P1597Boot 'version=1 nonce=0123456789abcdef') } catch { $threw = $true }
  if (-not $threw) { throw 'Expected wrong epoch banner to be rejected' }

  # Wrong kernel commit short SHA must fail
  $script:P1597BootArgs = $null
  $badKverBanner = $goodBanner.Replace('ga1b2c3d4', 'g3b5bf64b')
  Record-P1597BootLine $badKverBanner
  $threw = $false
  try { [void](Assert-P1597Boot 'version=1 nonce=0123456789abcdef') } catch { $threw = $true }
  if (-not $threw) { throw 'Expected wrong kver banner to be rejected' }

  function Expect-Error($Block,[string]$Match){
    try { & $Block | Out-Null } catch { if($_.Exception.Message -match $Match){return};throw }
    throw "Expected error: $Match"
  }
  $script:P1597BootArgs=$null
  $script:P1597SerialRemainder=''
  Observe-P1597Serial ('prelude'+[char]13+$goodBanner.Substring(0,35))
  Observe-P1597Serial ($goodBanner.Substring(35)+[char]13)
  Observe-P1597Serial ([string][char]10+'following'+[char]10)
  $prov = Assert-P1597Boot 'version=1 nonce=0123456789abcdef'
  if($prov.trace_contract -ne 2){throw 'CR-only/CRLF boot marker split failed'}
  Expect-Error {Assert-P1597Boot 'version=1 nonce=0000000000000000'} 'NONCE_INVALID'
  Expect-Error {Record-P1597BootLine $goodBanner} 'MULTIPLE_BOOT_BANNERS'

  $bad = $receiptObj.Clone(); $bad.trace_contract = '2'
  $badFile = Join-Path $tmp 'string-contract.json'
  $bad | ConvertTo-Json | Set-Content -LiteralPath $badFile -Encoding UTF8
  Expect-Error { Load-P1598Receipt $badFile } 'RECEIPT_TRACE_CONTRACT'
  $bad = $receiptObj.Clone(); $bad.userdata_format_payload = $true
  $unsafeFile = Join-Path $tmp 'unsafe-receipt.json'
  $bad | ConvertTo-Json | Set-Content -LiteralPath $unsafeFile -Encoding UTF8
  Expect-Error { Load-P1598Receipt $unsafeFile } 'RECEIPT_BOOT_ONLY_SCOPE'

  $legacy=$receiptObj.Clone()
  $legacy.profile='P1598_POSTER_TRACE_2C_BOOT_ONLY'
  $legacy.Remove('trace_contract')
  $legacyFile=Join-Path $tmp 'v1-receipt.json'
  $legacy|ConvertTo-Json|Set-Content -LiteralPath $legacyFile -Encoding UTF8
  Expect-Error { Load-P1598Receipt $legacyFile } 'RECEIPT_TRACE_CONTRACT'
  Load-P1598Receipt $legacyFile -AllowLegacy
  if($script:P1598TraceContract -ne 1){throw 'Legacy replay contract not reported'}

  # Invoke the same entry point as the user against a synthetic raw log only.
  # The ReplayDir route cannot open COM; the live route is never called by this test.
  function Map($s){
    $out=@{}
    foreach($p in ($s -split ' ')){$k,$v=$p.Split('=',2);$out[$k]=$v}
    return $out
  }
  $gpu='version=1 scope=physical_gate_first_job fault=0 wake_failed=0 used=0 active=0 domain=1 safe=1 mode=2 auto=1 gates=0 jobs=0 off_ms=0 stop=0 limit=0 forced=0 elapsed_ms=0 remaining_ms=0'
  $life='version=1 scope=closed_auto_leases enabled=1 job_fail_boot=0 wake_fail_boot=0 sessions=0 closed_ms=0 closed_gates=0 closed_off_ms=0 last_clean=0 stop=0 stop_mask=0 active=0 madvise_unlocked=0'
  $charger='version=1 enabled=1 raise_writes=0 enable_writes=0 seq=2 at=100 age_ms=0 epoch=1 valid=1 cc_valid=1 temp_valid=1 host=1 state=3 input_ma=475 charge_ma=450 rp_ma=3000 cdp_preview=0 stable=3 guard=1024 action=0 result=0 writes=0 verified=0 errors=0 kicks=0 downs=0 offs=0 flags=0 session=1 source=2 charging_s=0'
  $guard='version=1 enabled=1 vsafe0v_fix=1 sink_pd19_wdt=1 scope=p1591_vsafe0v_cdp_input_lease irq_block=0 input_ma=475 active=0 raised=0 rollback_verified=0 fault=0 guard=0 path=0'
  $temp='version=1 big=60000 little=58000 gpu=58000 battery=35 age_ms=1 valid=1 state=0 sample=1000'
  $nonce='version=1 nonce=0123456789abcdef'
  $serial=@(
    $goodBanner
    "usb: kern.hakios.p1530_temperature = $temp"
    "usb: kern.hakios.p1273_boot_identity = $nonce"
    "usb: kern.hakios.p1539_gpu_stats = $gpu"
    "usb: kern.hakios.p1547_gpu_stats = $life"
    "usb: kern.hakios.p1549_charger_stats = $charger"
    "usb: kern.hakios.p1591_charger_stats = $guard"
  )
  $replay=Join-Path $tmp 'offline-fixture'
  New-Item -ItemType Directory -Path $replay | Out-Null
  $serialFile=Join-Path $replay 'serial.log'
  [IO.File]::WriteAllText($serialFile,($serial -join [char]13),[Text.UTF8Encoding]::new($false))
  @{status='STOPPED_THERMAL';failure='THERMAL_LIMIT';boot=$nonce;before=@{p1539_gpu_stats=(Map $gpu);p1547_gpu_stats=(Map $life)}} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $replay 'charger-protect.json') -Encoding UTF8
  $powershell=Join-Path $PSHOME 'powershell.exe'
  if(!(Test-Path -LiteralPath $powershell -PathType Leaf)){$powershell=Join-Path $PSHOME 'pwsh.exe'}
  function Run-Collector([string[]]$Extra){
    # Windows PowerShell 5.1 native stderr is ErrorRecord under redirection.
    $prior=$ErrorActionPreference
    try{
      $ErrorActionPreference='Continue'
      $message= & $powershell -NoProfile -ExecutionPolicy Bypass -File $scriptPath -ReplayDir $replay @Extra 2>&1
      return @{code=$LASTEXITCODE;message=($message -join [Environment]::NewLine)}
    }finally{$ErrorActionPreference=$prior}
  }
  $run=Run-Collector @('-ReceiptPath',$receiptFile)
  if($run.code -ne 0){throw "Valid replay failed: $($run.message)"}
  $result=$run.message|ConvertFrom-Json
  if($result.provenance.trace_contract -ne 2 -or $result.status -ne 'REPLAY_PARTIAL_NOT_LIVE_PASS' -or $result.captureFailure -ne 'THERMAL_LIMIT'){
    throw "Incorrect provenance or censored replay status: $($run.message)"
  }
  $run=Run-Collector @('-ReceiptPath',$legacyFile,'-AllowLegacyReceiptForReplay')
  if($run.code -ne 0 -or ($run.message|ConvertFrom-Json).provenance.trace_contract -ne 1){throw 'Explicit legacy replay must bind as v1'}
  $run=Run-Collector @('-ReceiptPath',$legacyFile)
  if($run.code -ne 2 -or $run.message -notmatch 'RECEIPT_TRACE_CONTRACT'){throw 'Legacy replay must be explicit'}
  $hot=($serial -join [char]13).Replace('big=60000','big=70000')
  [IO.File]::WriteAllText($serialFile,$hot,[Text.UTF8Encoding]::new($false))
  $run=Run-Collector @('-ReceiptPath',$receiptFile)
  if($run.code -ne 2 -or $run.message -notmatch 'THERMAL_LIMIT'){throw 'Exact entry point did not retain thermal stop'}
  Write-Host 'PASS P1598 v2 collector syntax, strict receipt, provenance, real offline entry point, and unmodified thermal stop'
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
