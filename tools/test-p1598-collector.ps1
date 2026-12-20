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
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("p1598-coll-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  $lockedArgs = 'cpus=8 bootcpu=2 ufs=3 ufs_write=1 wifi=1 cam=5 brightness_bridge=1 camtl=0 metal=2 mfc=5 poster_retry=2 system_apfs=ufs_SYSTEM var_hfs=ufs_USERDATA_data shub=6 bt=7 fps_log=1 hi=2 panel=1 p122=1 p12_gpu_boot_auto=1 mali_gov=1 mali_gov_frame=450 mali_probe=1 p3power=1 max77705_fg_s=10 p1273=1 p1274=1 p1275=1 p12751=1 p12752=1 p12753=1 p12754=1 p127545_qch=1 p127545_disp=1 p127545_ect=1 p1277=1 p1278=2 p1279=1 c68=1'
  $receiptObj = @{
    version = 1
    profile = 'P1598_POSTER_TRACE_2C_BOOT_ONLY'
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

  Write-Host 'PASS P1598 collector syntax, receipt loader, dynamic epoch/kver lock, and filter checks'
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
