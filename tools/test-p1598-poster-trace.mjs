#!/usr/bin/env node
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { parseP1598Trace } from "./p1598-poster-trace-parse.mjs";

// 1. CHECK_IN vs RUN + async upd_seq propagation across first-unlock + CANDIDATE_MATCH (never proven_same_request)
{
  const log = [
    "p1598-init: pid=101 at=1000 burst=1 proc=SpringBoard hooked=9 sb_uuid_ok=1 scope=userland_2c_narrow",
    "p1598-init: pid=202 at=1100 burst=1 proc=PosterBoard hooked=23 bs_ctx=1 req_get=1 fb_cs=1 scope=userland_2c_narrow",
    "p1598-act: pid=101 at=2000 burst=1 side=sb op=criteria src=XPC_ACTIVITY_CHECK_IN update=1",
    "p1598-act: pid=101 at=5000 burst=1 side=sb op=execute upd_seq=1 src=XPC_ACTIVITY_RUN update=1",
    "p1598-act: pid=101 at=5200 burst=1 side=sb op=will_begin upd_seq=1 update=1",
    "p1598-xpc: pid=101 at=5300 burst=1 side=cli op=send cli_seq=1 upd_seq=1 sel=prewarmWithCompletion:",
    "p1598-xpc: pid=202 at=5500 burst=1 side=srv op=recv srv_seq=1 remote_pid=101 remote=com.apple.springboard sel=prewarmWithCompletion:",
    "p1598-xpc: pid=202 at=6000 burst=1 side=srv op=reply srv_seq=1 sel=prewarmWithCompletion: err_dom=none err_code=0",
    "p1598-xpc: pid=101 at=6100 burst=1 side=cli op=done cli_seq=1 upd_seq=1 sel=prewarmWithCompletion: err_dom=none err_code=0",
  ].join("\n");

  const r = parseP1598Trace(log);
  assert.equal(r.summary.sb_criteria_by_src.XPC_ACTIVITY_CHECK_IN, 1);
  assert.equal(r.summary.sb_execute_by_src.XPC_ACTIVITY_RUN, 1);
  assert.deepEqual(r.sb_updates[0].cli_seqs, [1]);
  assert.equal(r.sb_updates[0].will_begin_at, 5200);
  assert.equal(r.xpc_server_recvs[0].correlation.status, "CANDIDATE_MATCH");
  assert.equal(r.xpc_server_recvs[0].correlation.proven_same_request, false);
  assert.equal(r.xpc_server_recvs[0].correlation.candidates[0].upd_seq, 1);
}

// 2. Overlapping concurrent sends of same (remote_pid, sel) => AMBIGUOUS_OVERLAP + UNKNOWN_SENDER
{
  const log = [
    "p1598-xpc: pid=101 at=10000 burst=1 side=cli op=send cli_seq=1 upd_seq=1 sel=fetchPosterSnapshotsWithRequest:completion:",
    "p1598-xpc: pid=101 at=10100 burst=1 side=cli op=send cli_seq=2 upd_seq=2 sel=fetchPosterSnapshotsWithRequest:completion:",
    "p1598-xpc: pid=202 at=10200 burst=1 side=srv op=recv srv_seq=1 remote_pid=101 remote=com.apple.springboard sel=fetchPosterSnapshotsWithRequest:completion:",
    "p1598-xpc: pid=202 at=10300 burst=1 side=srv op=recv srv_seq=2 remote_pid=-1 remote=UNKNOWN_SENDER sel=prewarmWithCompletion:",
  ].join("\n");

  const r = parseP1598Trace(log);
  assert.equal(r.xpc_server_recvs[0].correlation.status, "AMBIGUOUS_OVERLAP");
  assert.equal(r.xpc_server_recvs[0].correlation.proven_same_request, false);
  assert.equal(r.xpc_server_recvs[0].correlation.candidates.length, 2);
  assert.equal(r.xpc_server_recvs[1].correlation.status, "UNKNOWN_SENDER");
  assert.equal(r.xpc_server_recvs[1].correlation.proven_same_request, false);
}

// 3. Cache decision strict separation: CACHE_DISABLED_BY_REQUEST, EXISTS_YES_NOT_PROVEN_USED vs EXISTS_YES_REUSED,
//    REACHABILITY_FALSE vs UNKNOWN_NO_FETCH, IMAGE_FETCH_FAILED
{
  const log = [
    "p1598-cache: pid=202 at=20000 burst=1 op=ds_exec ds_seq=1 reason=prewarm strategy=1 gallery=0 power=1",
    "p1598-cache: pid=202 at=20010 burst=1 op=freshness ds_seq=1 is_fresh=0 bucket=STALE_PROCEED",
    "p1598-cache: pid=202 at=20020 burst=1 op=refresh_state ds_seq=1 needs=1 reason=stale",
    "p1598-cache: pid=202 at=20100 burst=1 op=fulfilled req_seq=1 prov=com.apple.CollectionsPoster intent=1 power=1 lfc=0 ok=0 bucket=CACHE_DISABLED_BY_REQUEST ex=0/0 rerr=0 reach=0/0 fetch=0/0 err_dom=none err_code=0",
    "p1598-cache: pid=202 at=20200 burst=1 op=fulfilled req_seq=2 prov=com.apple.CollectionsPoster intent=1 power=1 lfc=1 ok=1 bucket=EXISTS_YES_NOT_PROVEN_USED ex=1/1 rerr=0 reach=0/1 fetch=0/1 err_dom=none err_code=0",
    "p1598-cache: pid=202 at=20210 burst=1 op=enqueue req_seq=2 prio=1 fulfilled_seen=1 fulfilled=1 built_snap=0 outcome=EXISTS_YES_REUSED",
    "p1598-cache: pid=202 at=20300 burst=1 op=fulfilled req_seq=3 prov=com.apple.CollectionsPoster intent=1 power=1 lfc=1 ok=0 bucket=REACHABILITY_FALSE ex=0/1 rerr=0 reach=1/1 fetch=0/0 err_dom=NSCocoaErrorDomain err_code=260",
    "p1598-cache: pid=202 at=20310 burst=1 op=enqueue req_seq=3 prio=1 fulfilled_seen=1 fulfilled=0 built_snap=1 outcome=ENQUEUED_REBUILD",
    "p1598-cache: pid=202 at=20400 burst=1 op=fulfilled req_seq=4 prov=com.apple.CollectionsPoster intent=1 power=1 lfc=1 ok=0 bucket=UNKNOWN_NO_FETCH ex=0/1 rerr=0 reach=0/0 fetch=0/0 err_dom=none err_code=0",
    "p1598-cache: pid=202 at=20500 burst=1 op=fulfilled req_seq=5 prov=com.apple.CollectionsPoster intent=1 power=1 lfc=1 ok=0 bucket=IMAGE_FETCH_FAILED ex=0/1 rerr=0 reach=0/1 fetch=1/1 err_dom=NSCocoaErrorDomain err_code=257",
    "p1598-cache: pid=202 at=20600 burst=1 op=ds_done ds_seq=1 err_dom=none err_code=0",
  ].join("\n");

  const r = parseP1598Trace(log);
  assert.equal(r.summary.cache_fulfilled_buckets.CACHE_DISABLED_BY_REQUEST, 1);
  assert.equal(r.summary.cache_fulfilled_buckets.EXISTS_YES_NOT_PROVEN_USED, 1);
  assert.equal(r.summary.cache_fulfilled_buckets.REACHABILITY_FALSE, 1);
  assert.equal(r.summary.cache_fulfilled_buckets.UNKNOWN_NO_FETCH, 1);
  assert.equal(r.summary.cache_fulfilled_buckets.IMAGE_FETCH_FAILED, 1);
  assert.equal(r.summary.cache_enqueue_outcomes.EXISTS_YES_REUSED, 1);
  assert.equal(r.summary.cache_enqueue_outcomes.ENQUEUED_REBUILD, 1);
  assert.equal(r.cache_fulfilled.find((x) => x.req_seq === 2).enqueue_outcome, "EXISTS_YES_REUSED");
  assert.equal(r.datastore_updates[0].freshness[0].bucket, "STALE_PROCEED");
}

// 4. 5-Milestone Snapshotter separation + INCOMPLETE_CUT_BY_HOST_STOP + per-burst drop tracking
{
  const log = [
    "p1598-snap: pid=202 at=30000 burst=1 milestone=BOOTUP_DECISION snap=1 val=1 scope=decision_only",
    "p1598-snap: pid=202 at=30100 burst=1 milestone=DISK_POPULATE snap=1 ok=0",
    "p1598-snap: pid=202 at=30200 burst=1 milestone=EXTENSION_LAUNCH_REQUESTED snap=1",
    "p1598-snap: pid=202 at=30300 burst=1 milestone=SCENE_OBSERVED snap=1 content_state=2",
    "p1598-snap: pid=202 at=30400 burst=1 milestone=RENDER_CALLBACK_RETURNED snap=1 err_dom=none err_code=0",
    "p1598-snap: pid=202 at=30500 burst=1 milestone=CACHE_WRITE_RESULT snap=1 ok=1 err_dom=none err_code=0",
    "p1598-snap: pid=202 at=30600 burst=1 milestone=SNAP_FINISHED snap=1 err_dom=none err_code=0",
    // Second snapshot cut off before SNAP_FINISHED + burst drop reported
    "p1598-snap: pid=202 at=50000 burst=2 milestone=BOOTUP_DECISION snap=2 val=1 scope=decision_only bdrop=4 gdrop=0",
    "p1598-snap: pid=202 at=50100 burst=2 milestone=EXTENSION_LAUNCH_REQUESTED snap=2 bdrop=4 gdrop=0",
  ].join("\n");

  const r = parseP1598Trace(log, { collectorStopped: true, collectorStopReason: "RAPID_RISE" });
  assert.equal(r.summary.snapshot_status.FINISHED, 1);
  assert.equal(r.summary.snapshot_status.INCOMPLETE_CUT_BY_HOST_STOP, 1);
  assert.equal(r.summary.snapshot_milestones.bootup_decision_yes, 2);
  assert.equal(r.summary.snapshot_milestones.extension_launch_requested, 2);
  assert.equal(r.summary.snapshot_milestones.scene_observed, 1);
  assert.equal(r.summary.snapshot_milestones.render_completed, 1);
  assert.equal(r.summary.snapshot_milestones.cache_write_ok, 1);
  assert.equal(r.budget[0].bursts_seen, 2);
  assert.equal(r.budget[0].max_bdrop, 4);
  assert.equal(r.budget[0].max_gdrop, 0);
}


const v2 = (tag, at, rest, pid=202) => "p1598-" + tag + ": pid=" + pid + " at=" + at + " burst=3 trace_contract=2 " + rest;
const srv = "srv_seq=1 srv_assoc=SYNC_RECEIVER_CONTEXT";
const ds = "ds_seq=2 ds_assoc=SYNC_DATASTORE_CONTEXT " + srv;
const req = "req_seq=5 req_assoc=SYNC_ENQUEUE_REQUEST " + ds;
const baseV2 = [
  v2("xpc", 81, "side=cli op=send cli_seq=1 sel=prewarmWithCompletion:", 100),
  v2("xpc", 100, "side=srv op=recv srv_seq=1 remote_pid=100 remote=com.apple.springboard sel=prewarmWithCompletion:"),
  v2("cache", 110, "op=ds_exec ds_seq=2 " + srv),
  v2("cache", 120, "op=builder_enter build_seq=3 " + req),
  v2("cache", 130, "op=builder_return build_seq=3 " + req + " nonnull=1 snap=9 snap_assoc=BUILDER_RETURN_OBJECT"),
  v2("cache", 135, "op=enqueue " + req + " fulfilled_seen=1 fulfilled_true=0 builder_entered=1 builder_nonnull=1 queue_commit=UNOBSERVED outcome=BUILDER_RETURNED_OBJECT"),
  v2("snap", 140, "snap=9 milestone=FINISH_ENTER finish_seq=1 finish_depth=1"),
  v2("snap", 145, "snap=9 milestone=FINISH_ENTER finish_seq=2 finish_depth=2"),
  v2("snap", 146, "snap=9 milestone=FINISH_RETURN finish_seq=2 finish_depth=2"),
  v2("snap", 151, "snap=9 milestone=FINISH_RETURN finish_seq=1 finish_depth=1"),
  v2("cache", 152, "op=ds_refresh_summary ds_seq=2 " + srv + " scope=SYNC_CALL_ONLY refresh_yes=9 refresh_no=19 refresh_no_persistent=7 refresh_strategy=2 refresh_other=0 fresh_yes=0 fresh_no=1"),
  v2("cache", 154, "op=ds_done ds_seq=2 " + srv),
].join("\n");

// 5. A v2 record adds explicit local associations; XPC stays a candidate.
// Nested finishes pair by call token rather than assigning another snapshot.
{
  const r = parseP1598Trace(baseV2);
  const e = r.evidence_v2;
  assert.equal(r.schema, "p1598-poster-trace-2c-v2");
  assert.equal(e.datastore[0].srv_key, "202:1");
  assert.equal(e.datastore[0].refresh.refresh_yes, 9);
  assert.equal(e.datastore[0].done.at, 154);
  assert.equal(e.requests[0].ds_key, "202:2");
  assert.equal(e.requests[0].queue_commit, "UNOBSERVED");
  assert.equal(e.requests[0].enqueue_wrapper_counts[0].builder_nonnull, 1);
  assert.equal(r.summary.snapshot_milestones.finish_return_paired, 1);
  assert.equal(r.summary.snapshot_milestones.finished, 0);
  assert.deepEqual(e.builders.map((x) => [x.nonnull, x.returned_snap_key]), [[1, "202:9"]]);
  assert.equal(e.snapshot_associations[0].req_key, "202:5");
  assert.deepEqual(e.finish_calls.map((x) => [x.snap_key, x.entered.at, x.returned.at]), [["202:9", 140, 151], ["202:9", 145, 146]]);
  assert.equal(r.xpc_server_recvs[0].correlation.status, "CANDIDATE_MATCH");
  assert.equal(r.xpc_server_recvs[0].correlation.proven_same_request, false);
}

// 6. Nearby, bare or mismatched IDs, plus orphan returns, never acquire proof.
{
  const lines = [
    v2("xpc", 100, "side=srv op=recv srv_seq=1 remote_pid=100 remote=com.apple.springboard sel=prewarmWithCompletion:"),
    v2("cache", 100, "op=ds_exec ds_seq=1 srv_seq=1 srv_assoc=UNKNOWN"),
    v2("cache", 110, "op=fulfilled req_seq=1 req_assoc=STANDALONE_CALL ds_seq=1 ds_assoc=UNKNOWN"),
    v2("cache", 120, "op=builder_return build_seq=50 req_seq=1 req_assoc=SYNC_ENQUEUE_REQUEST nonnull=1 snap=50 snap_assoc=BUILDER_RETURN_OBJECT"),
    v2("cache", 125, "op=builder_enter build_seq=51 req_seq=1 req_assoc=STANDALONE_CALL"),
    v2("cache", 126, "op=builder_return build_seq=51 req_seq=1 req_assoc=STANDALONE_CALL nonnull=0 snap=0 snap_assoc=UNKNOWN"),
    v2("snap", 140, "snap=0 milestone=FINISH_ENTER finish_seq=1 finish_depth=1"),
    v2("snap", 145, "snap=4 milestone=FINISH_RETURN finish_seq=1 finish_depth=1"),
    v2("snap", 146, "snap=4 milestone=FINISH_RETURN finish_seq=8 finish_depth=1"),
  ];
  const e = parseP1598Trace(lines.join("\r")).evidence_v2;
  assert.equal(e.datastore[0].srv_key, null);
  assert.equal(e.requests[0].ds_key, null);
  assert.equal(e.builders.find((b) => b.build_key === "202:51").nonnull, 0);
  assert.deepEqual(e.snapshot_associations, []);
  assert(e.finish_calls.every((c) => c.snap_key === null));
}

// 7. Exact duplicate wires are only counted once; different witnesses using
// the same key or a snapshot with conflicting requests fail closed.
{
  const v = baseV2.split("\n");
  const repeated = parseP1598Trace([v[1], ...v].join("\n")).evidence_v2;
  assert.equal(repeated.coverage.duplicate_wire_rows, 1);
  assert.equal(repeated.datastore[0].srv_key, "202:1");
  const conflict = parseP1598Trace([
    ...v,
    v2("xpc", 101, "side=srv op=recv srv_seq=1 remote_pid=103 remote=com.apple.other sel=prewarmWithCompletion:"),
    v2("cache", 160, "op=builder_enter build_seq=4 req_seq=6 req_assoc=SYNC_ENQUEUE_REQUEST"),
    v2("cache", 161, "op=builder_return build_seq=4 req_seq=6 req_assoc=SYNC_ENQUEUE_REQUEST nonnull=1 snap=9 snap_assoc=BUILDER_RETURN_OBJECT"),
    v2("snap", 152, "snap=10 milestone=FINISH_RETURN finish_seq=1 finish_depth=1"),
  ].join("\n")).evidence_v2;
  assert.equal(conflict.datastore[0].srv_key, null);
  assert.deepEqual(conflict.snapshot_associations, []);
  assert.equal(conflict.finish_calls.find((x) => x.finish_key === "202:1").state, "UNKNOWN");
}

// 8. Missing terminal partner is not successful completion; coverage also
// labels ring/burst censoring and disallows multi-boot false joins.
{
  const v = baseV2.split("\n").filter((line) => !line.includes("FINISH_RETURN"));
  for (let i = 0; i < 130; i++) v.push(v2("snap", 200 + i, "snap=9 milestone=ASSET_POPULATE ok=0 bdrop=45"));
  const r = parseP1598Trace(v.join("\n"), { collectorStopped: true, collectorStopReason: "THERMAL_LIMIT" });
  assert(r.evidence_v2.finish_calls.every((x) => x.state === "ENTRY_ONLY_CUT_BY_HOST_STOP"));
  assert.deepEqual(r.budget.find((x) => x.pid === 202).bursts_with_128_or_more_rows, [3]);
  assert.equal(r.budget.find((x) => x.pid === 202).max_bdrop, 45);
  const mixed = parseP1598Trace(v.join("\n") + "\np1598-act: pid=202 at=150 op=did_finish");
  assert.equal(mixed.evidence_v2.scope, "MIXED_OR_MULTIPLE_BOOT_UNVERIFIED");
  assert.deepEqual(mixed.evidence_v2.snapshot_associations, []);
}

// 9. End-to-end Node CLI, legacy PowerShell BOM, mixed CR/LF line indexes,
// and no overwriting an existing analysis.
{
  const here = path.dirname(fileURLToPath(import.meta.url));
  const parser = path.join(here, "p1598-poster-trace-parse.mjs");
  const tmp = fs.mkdtempSync(path.join(here, ".p1598-parser-"));
  try {
    const serial = path.join(tmp, "serial.log");
    const report = path.join(tmp, "charger-protect.json");
    const lines = baseV2.split("\n").filter((l) => !l.includes("FINISH_RETURN"));
    fs.writeFileSync(serial, "\uFEFFheader\r" + lines.slice(0, 1).join("\r") + "\r\n" + lines.slice(1).join("\n"));
    fs.writeFileSync(report, "\uFEFF" + JSON.stringify({ status: "STOPPED_THERMAL", failure: "THERMAL_LIMIT", trace_contract: 2 }));
    const args = [parser, serial, tmp, "--collector-report", report];
    const run = spawnSync(process.execPath, args, { encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr);
    const summaryFile = path.join(tmp, "p1598-poster-trace.json");
    const prior = fs.readFileSync(summaryFile, "utf8");
    const r = JSON.parse(prior);
    assert.equal(r.collector_stop_reason, "THERMAL_LIMIT");
    assert.equal(r.evidence_v2.datastore[0].srv.line, 3);
    assert.equal(r.evidence_v2.finish_calls[0].state, "ENTRY_ONLY_CUT_BY_HOST_STOP");
    assert.notEqual(spawnSync(process.execPath, args).status, 0);
    assert.equal(fs.readFileSync(summaryFile, "utf8"), prior);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

console.log("PASS P1598 v1/v2 parser, explicit associations, cap/conflict/finish, and BOM CLI (9 suites)");
