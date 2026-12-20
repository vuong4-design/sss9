#!/usr/bin/env node
/**
 * Offline parser & conservative correlator for P1598 Userland 2C Poster Trace.
 *
 * Strictly enforces:
 * - Cross-process XPC pairing is NEVER claimed as proven identity:
 *   unique (remote_pid, sel) within window => CANDIDATE_MATCH (proven_same_request: false);
 *   multiple overlapping candidates => AMBIGUOUS_OVERLAP;
 *   missing remoteProcess context => UNKNOWN_SENDER.
 * - Cache states stay strictly separated:
 *   CACHE_DISABLED_BY_REQUEST, EXISTS_YES_NOT_PROVEN_USED vs EXISTS_YES_REUSED,
 *   REACHABILITY_FALSE vs UNKNOWN_NO_FETCH, IMAGE_FETCH_FAILED, RESERVATION_ERR.
 * - Snapshotter 5-milestone lifecycle stays strictly separated (no conflated
 *   EXECUTION_PROOF label); incomplete snapshots record CUT_BY_HOST_STOP when
 *   collector metadata reports thermal/host stop.
 */
import fs from "node:fs";
import path from "node:path";

const TAG_RE = /(p1598-(?:init|act|xpc|cache|snap)):(.*)$/;
// 26 MHz ARM generic timer on Exynos 9810 => 26,000,000 ticks/s; default XPC candidate window = 2s.
const DEFAULT_TICKS_PER_SEC = 26_000_000;
const DEFAULT_XPC_WINDOW_TICKS = 2 * DEFAULT_TICKS_PER_SEC;

function parseKv(rest) {
  const out = {};
  for (const tok of rest.trim().split(/\s+/)) {
    if (!tok) continue;
    const eq = tok.indexOf("=");
    if (eq <= 0) continue;
    out[tok.slice(0, eq)] = tok.slice(eq + 1);
  }
  return out;
}

function toInt(v, fallback = 0) {
  if (v === undefined || v === null || v === "") return fallback;
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}

export function parseP1598Trace(serialText, opts = {}) {
  const xpcWindowTicks = opts.xpcWindowTicks ?? DEFAULT_XPC_WINDOW_TICKS;
  const collectorStopped = Boolean(opts.collectorStopped);
  const collectorStopReason = opts.collectorStopReason || null;

  const initRows = [];
  const sbCriteria = [];
  const sbUpdates = new Map(); // upd_seq -> object
  const sbFinishes = [];
  const cliSends = []; // {pid, at, cli_seq, upd_seq, sel, done_at, err_dom, err_code, has_resp}
  const cliByKey = new Map(); // `${pid}:${cli_seq}`
  const srvRecvs = []; // {pid, at, srv_seq, remote_pid, remote, sel, reply_at, err_dom, err_code, has_resp, correlation}
  const srvByKey = new Map(); // `${pid}:${srv_seq}`

  const dsExecs = new Map(); // `${pid}:${ds_seq}` -> object
  const cacheFulfilled = [];
  const cacheByReq = new Map(); // `${pid}:${req_seq}`
  const cacheEnqueues = [];
  const snapshots = new Map(); // `${pid}:${snap}` -> object
  const budgetByPid = new Map(); // pid -> {bursts:Set, max_bdrop, max_gdrop, rows}

  const lines = serialText.split(/\r?\n/);
  let totalP1598Lines = 0;

  for (let lineNo = 0; lineNo < lines.length; lineNo++) {
    const line = lines[lineNo];
    const m = TAG_RE.exec(line);
    if (!m) continue;
    totalP1598Lines++;
    const tag = m[1];
    const kv = parseKv(m[2]);
    const pid = toInt(kv.pid, -1);
    const at = toInt(kv.at, 0);
    const burst = toInt(kv.burst, 0);
    const bdrop = toInt(kv.bdrop, 0);
    const gdrop = toInt(kv.gdrop, 0);

    if (!budgetByPid.has(pid)) {
      budgetByPid.set(pid, { pid, bursts: new Set(), max_bdrop: 0, max_gdrop: 0, rows: 0 });
    }
    const bud = budgetByPid.get(pid);
    bud.rows++;
    if (burst > 0) bud.bursts.add(burst);
    if (bdrop > bud.max_bdrop) bud.max_bdrop = bdrop;
    if (gdrop > bud.max_gdrop) bud.max_gdrop = gdrop;

    if (tag === "p1598-init") {
      initRows.push({ line: lineNo + 1, pid, at, ...kv });
    } else if (tag === "p1598-act") {
      const op = kv.op || "";
      if (op === "criteria") {
        sbCriteria.push({ line: lineNo + 1, pid, at, src: kv.src || "UNKNOWN", update: toInt(kv.update, -1) });
      } else if (op === "execute") {
        const seq = toInt(kv.upd_seq, 0);
        sbUpdates.set(`${pid}:${seq}`, {
          pid,
          upd_seq: seq,
          at,
          src: kv.src || "UNKNOWN",
          update: toInt(kv.update, -1),
          will_begin_at: null,
          cli_seqs: [],
        });
      } else if (op === "will_begin") {
        const seq = toInt(kv.upd_seq, 0);
        const key = `${pid}:${seq}`;
        if (!sbUpdates.has(key)) {
          sbUpdates.set(key, {
            pid,
            upd_seq: seq,
            at: null,
            src: "UNOBSERVED_EXECUTE",
            update: toInt(kv.update, -1),
            will_begin_at: at,
            cli_seqs: [],
          });
        } else {
          sbUpdates.get(key).will_begin_at = at;
        }
      } else if (op === "did_finish") {
        sbFinishes.push({
          line: lineNo + 1,
          pid,
          at,
          update: toInt(kv.update, -1),
          err_dom: kv.err_dom || "none",
          err_code: toInt(kv.err_code, 0),
        });
      }
    } else if (tag === "p1598-xpc") {
      const side = kv.side || "";
      const op = kv.op || "";
      if (side === "cli" && op === "send") {
        const cseq = toInt(kv.cli_seq, 0);
        const useq = toInt(kv.upd_seq, 0);
        const rec = {
          pid,
          at,
          cli_seq: cseq,
          upd_seq: useq,
          sel: kv.sel || "UNKNOWN",
          done_at: null,
          has_resp: null,
          err_dom: null,
          err_code: null,
        };
        cliSends.push(rec);
        cliByKey.set(`${pid}:${cseq}`, rec);
        if (useq > 0 && sbUpdates.has(`${pid}:${useq}`)) {
          sbUpdates.get(`${pid}:${useq}`).cli_seqs.push(cseq);
        }
      } else if (side === "cli" && op === "done") {
        const cseq = toInt(kv.cli_seq, 0);
        const rec = cliByKey.get(`${pid}:${cseq}`);
        if (rec) {
          rec.done_at = at;
          rec.has_resp = kv.has_resp !== undefined ? toInt(kv.has_resp, 0) : null;
          rec.err_dom = kv.err_dom || "none";
          rec.err_code = toInt(kv.err_code, 0);
        }
      } else if (side === "srv" && op === "recv") {
        const sseq = toInt(kv.srv_seq, 0);
        const rpid = toInt(kv.remote_pid, -1);
        const rbundle = kv.remote || "UNKNOWN_SENDER";
        const rec = {
          pid,
          at,
          srv_seq: sseq,
          remote_pid: rpid,
          remote: rbundle,
          sel: kv.sel || "UNKNOWN",
          ext: kv.ext || null,
          reply_at: null,
          has_resp: null,
          err_dom: null,
          err_code: null,
          correlation: null,
        };
        srvRecvs.push(rec);
        srvByKey.set(`${pid}:${sseq}`, rec);
      } else if (side === "srv" && op === "reply") {
        const sseq = toInt(kv.srv_seq, 0);
        const rec = srvByKey.get(`${pid}:${sseq}`);
        if (rec) {
          rec.reply_at = at;
          rec.has_resp = kv.has_resp !== undefined ? toInt(kv.has_resp, 0) : null;
          rec.err_dom = kv.err_dom || "none";
          rec.err_code = toInt(kv.err_code, 0);
        }
      }
    } else if (tag === "p1598-cache") {
      const op = kv.op || "";
      if (op === "ds_exec") {
        const dseq = toInt(kv.ds_seq, 0);
        dsExecs.set(`${pid}:${dseq}`, {
          pid,
          ds_seq: dseq,
          at,
          reason: kv.reason || "UNKNOWN",
          strategy: toInt(kv.strategy, -1),
          gallery: toInt(kv.gallery, 0),
          power: toInt(kv.power, 0),
          freshness: [],
          refresh_states: [],
          done_at: null,
          err_dom: null,
          err_code: null,
        });
      } else if (op === "freshness") {
        const dseq = toInt(kv.ds_seq, 0);
        const rec = dsExecs.get(`${pid}:${dseq}`);
        if (rec) {
          rec.freshness.push({ at, is_fresh: toInt(kv.is_fresh, 0), bucket: kv.bucket || "UNKNOWN" });
        }
      } else if (op === "refresh_state") {
        const dseq = toInt(kv.ds_seq, 0);
        const rec = dsExecs.get(`${pid}:${dseq}`);
        if (rec) {
          rec.refresh_states.push({ at, needs: toInt(kv.needs, 0), reason: kv.reason || "UNKNOWN" });
        }
      } else if (op === "ds_done") {
        const dseq = toInt(kv.ds_seq, 0);
        const rec = dsExecs.get(`${pid}:${dseq}`);
        if (rec) {
          rec.done_at = at;
          rec.err_dom = kv.err_dom || "none";
          rec.err_code = toInt(kv.err_code, 0);
        }
      } else if (op === "fulfilled") {
        const rseq = toInt(kv.req_seq, 0);
        const rec = {
          pid,
          at,
          req_seq: rseq,
          prov: kv.prov || "UNKNOWN",
          intent: toInt(kv.intent, 0),
          power: toInt(kv.power, 0),
          lfc: toInt(kv.lfc, 2),
          ok: toInt(kv.ok, 0),
          bucket: kv.bucket || "UNKNOWN_STATE",
          ex: kv.ex || "0/0",
          rerr: toInt(kv.rerr, 0),
          reach: kv.reach || "0/0",
          fetch: kv.fetch || "0/0",
          err_dom: kv.err_dom || "none",
          err_code: toInt(kv.err_code, 0),
          enqueue_outcome: null,
        };
        cacheFulfilled.push(rec);
        cacheByReq.set(`${pid}:${rseq}`, rec);
      } else if (op === "enqueue") {
        const rseq = toInt(kv.req_seq, 0);
        const rec = {
          pid,
          at,
          req_seq: rseq,
          prio: toInt(kv.prio, 0),
          fulfilled_seen: kv.fulfilled_seen !== undefined ? toInt(kv.fulfilled_seen, 1) : 1,
          fulfilled: toInt(kv.fulfilled, 0),
          built_snap: toInt(kv.built_snap, 0),
          outcome: kv.outcome || "UNKNOWN",
        };
        cacheEnqueues.push(rec);
        if (rseq > 0 && cacheByReq.has(`${pid}:${rseq}`)) {
          cacheByReq.get(`${pid}:${rseq}`).enqueue_outcome = rec.outcome;
        }
      }
    } else if (tag === "p1598-snap") {
      const snapId = toInt(kv.snap, 0);
      const key = `${pid}:${snapId}`;
      if (!snapshots.has(key)) {
        snapshots.set(key, {
          pid,
          snap: snapId,
          bootup_decisions: [],
          disk_populate: [],
          asset_populate: [],
          extension_launch_requested_at: null,
          scene_observed: [],
          render_completed: [],
          cache_write_results: [],
          finished: null,
          status: "INCOMPLETE_UNFINISHED",
        });
      }
      const s = snapshots.get(key);
      const ms = kv.milestone || "";
      if (ms === "BOOTUP_DECISION") {
        s.bootup_decisions.push({ at, val: toInt(kv.val, 0), scope: kv.scope || "decision_only" });
      } else if (ms === "DISK_POPULATE") {
        s.disk_populate.push({ at, ok: toInt(kv.ok, 0) });
      } else if (ms === "ASSET_POPULATE") {
        s.asset_populate.push({ at, ok: toInt(kv.ok, 0) });
      } else if (ms === "EXTENSION_LAUNCH_REQUESTED") {
        if (s.extension_launch_requested_at === null) s.extension_launch_requested_at = at;
      } else if (ms === "SCENE_OBSERVED") {
        s.scene_observed.push({ at, content_state: toInt(kv.content_state, -1) });
      } else if (ms === "RENDER_CALLBACK_RETURNED") {
        s.render_completed.push({ at, err_dom: kv.err_dom || "none", err_code: toInt(kv.err_code, 0) });
      } else if (ms === "CACHE_WRITE_RESULT") {
        s.cache_write_results.push({ at, ok: toInt(kv.ok, 0), err_dom: kv.err_dom || "none", err_code: toInt(kv.err_code, 0) });
      } else if (ms === "SNAP_FINISHED") {
        s.finished = { at, err_dom: kv.err_dom || "none", err_code: toInt(kv.err_code, 0) };
        s.status = "FINISHED";
      }
    }
  }

  // Conservative XPC cross-process candidate matching (NEVER claims proven identity)
  for (const srv of srvRecvs) {
    if (srv.remote_pid < 0 || srv.remote === "UNKNOWN_SENDER") {
      srv.correlation = {
        status: "UNKNOWN_SENDER",
        proven_same_request: false,
        candidates: [],
      };
      continue;
    }
    const cands = cliSends.filter((cli) => {
      if (cli.pid !== srv.remote_pid || cli.sel !== srv.sel) return false;
      const dt = srv.at - cli.at;
      if (dt < 0 || dt > xpcWindowTicks) return false;
      // If cli already completed BEFORE srv received, it cannot be this request.
      if (cli.done_at !== null && cli.done_at < srv.at) return false;
      return true;
    });
    if (cands.length === 0) {
      srv.correlation = {
        status: "UNMATCHED_REMOTE_SENDER",
        proven_same_request: false,
        candidates: [],
      };
    } else if (cands.length === 1) {
      srv.correlation = {
        status: "CANDIDATE_MATCH",
        proven_same_request: false,
        candidates: [{ pid: cands[0].pid, cli_seq: cands[0].cli_seq, upd_seq: cands[0].upd_seq, delta_ticks: srv.at - cands[0].at }],
      };
    } else {
      srv.correlation = {
        status: "AMBIGUOUS_OVERLAP",
        proven_same_request: false,
        candidates: cands.map((c) => ({ pid: c.pid, cli_seq: c.cli_seq, upd_seq: c.upd_seq, delta_ticks: srv.at - c.at })),
      };
    }
  }

  // Finalize unfinished snapshots with explicit CUT_BY_HOST_STOP vs INCOMPLETE_UNFINISHED
  for (const s of snapshots.values()) {
    if (s.finished === null) {
      s.status = collectorStopped ? "INCOMPLETE_CUT_BY_HOST_STOP" : "INCOMPLETE_UNFINISHED";
    }
  }

  // Summary counters
  const countBy = (arr, fn) => {
    const out = {};
    for (const x of arr) {
      const k = fn(x);
      out[k] = (out[k] || 0) + 1;
    }
    return out;
  };

  const snapList = Array.from(snapshots.values());
  const sbUpdateList = Array.from(sbUpdates.values());
  const dsList = Array.from(dsExecs.values());
  const budgetList = Array.from(budgetByPid.values()).map((b) => ({
    pid: b.pid,
    rows: b.rows,
    bursts_seen: b.bursts.size,
    max_bdrop: b.max_bdrop,
    max_gdrop: b.max_gdrop,
  }));

  return {
    schema: "p1598-poster-trace-2c-v1",
    total_p1598_lines: totalP1598Lines,
    collector_stopped: collectorStopped,
    collector_stop_reason: collectorStopReason,
    init: initRows,
    budget: budgetList,
    summary: {
      sb_criteria_by_src: countBy(sbCriteria, (x) => x.src),
      sb_execute_by_src: countBy(sbUpdateList, (x) => x.src),
      xpc_srv_by_sel: countBy(srvRecvs, (x) => x.sel),
      xpc_srv_by_remote: countBy(srvRecvs, (x) => x.remote),
      xpc_correlation_status: countBy(srvRecvs, (x) => x.correlation.status),
      cache_fulfilled_buckets: countBy(cacheFulfilled, (x) => x.bucket),
      cache_enqueue_outcomes: countBy(cacheEnqueues, (x) => x.outcome),
      snapshot_status: countBy(snapList, (x) => x.status),
      snapshot_milestones: {
        bootup_decision_yes: snapList.filter((s) => s.bootup_decisions.some((d) => d.val === 1)).length,
        bootup_decision_no: snapList.filter((s) => s.bootup_decisions.some((d) => d.val === 0)).length,
        extension_launch_requested: snapList.filter((s) => s.extension_launch_requested_at !== null).length,
        scene_observed: snapList.filter((s) => s.scene_observed.length > 0).length,
        render_completed: snapList.filter((s) => s.render_completed.length > 0).length,
        cache_write_ok: snapList.filter((s) => s.cache_write_results.some((w) => w.ok === 1)).length,
        cache_write_fail: snapList.filter((s) => s.cache_write_results.some((w) => w.ok === 0)).length,
        finished: snapList.filter((s) => s.finished !== null).length,
      },
    },
    sb_criteria: sbCriteria,
    sb_updates: sbUpdateList,
    sb_finishes: sbFinishes,
    xpc_client_sends: cliSends,
    xpc_server_recvs: srvRecvs,
    datastore_updates: dsList,
    cache_fulfilled: cacheFulfilled,
    cache_enqueues: cacheEnqueues,
    snapshots: snapList,
  };
}

function main() {
  const args = process.argv.slice(2);
  if (args.length < 2) {
    console.error("usage: p1598-poster-trace-parse.mjs <serial.log> <out-dir> [--collector-report <report.json>]");
    process.exit(2);
  }
  const serialPath = args[0];
  const outDir = args[1];
  let collectorStopped = false;
  let collectorStopReason = null;
  const repIdx = args.indexOf("--collector-report");
  if (repIdx >= 0 && args[repIdx + 1] && fs.existsSync(args[repIdx + 1])) {
    try {
      const rep = JSON.parse(fs.readFileSync(args[repIdx + 1], "utf8"));
      if (rep && typeof rep.status === "string" && rep.status.startsWith("STOPPED_")) {
        collectorStopped = true;
        collectorStopReason = rep.failure || rep.status;
      }
    } catch {
      // Ignore malformed optional report
    }
  }
  const text = fs.readFileSync(serialPath, "utf8");
  const result = parseP1598Trace(text, { collectorStopped, collectorStopReason });
  fs.mkdirSync(outDir, { recursive: true });
  const outPath = path.join(outDir, "p1598-poster-trace.json");
  fs.writeFileSync(outPath, JSON.stringify(result, null, 2) + "\n", "utf8");
  console.log(
    `P1598 parsed ${result.total_p1598_lines} rows -> ${outPath} ` +
      `(updates=${result.sb_updates.length} srv=${result.xpc_server_recvs.length} ` +
      `fulfilled=${result.cache_fulfilled.length} snaps=${result.snapshots.length})`
  );
}

if (import.meta.url === `file://${process.argv[1]}` || process.argv[1]?.endsWith("p1598-poster-trace-parse.mjs")) {
  main();
}
