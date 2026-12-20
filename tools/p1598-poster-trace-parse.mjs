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
import { pathToFileURL } from "node:url";

const TAG_RE = /(p1598-(?:init|act|xpc|cache|snap)):(.*)$/;
// 26 MHz ARM generic timer on Exynos 9810 => 26,000,000 ticks/s; default XPC candidate window = 2s.
const DEFAULT_TICKS_PER_SEC = 26_000_000;
const DEFAULT_XPC_WINDOW_TICKS = 2 * DEFAULT_TICKS_PER_SEC;

function parseKv(rest) {
  const out = Object.create(null);
  let malformed = false;
  for (const tok of rest.trim().split(/\s+/)) {
    if (!tok) continue;
    const eq = tok.indexOf("=");
    if (eq <= 0) continue;
    const key = tok.slice(0, eq);
    if (Object.hasOwn(out, key)) malformed = true;
    out[key] = tok.slice(eq + 1);
  }
  return { kv: out, malformed };
}

function toInt(v, fallback = 0) {
  if (v === undefined || v === null || v === "") return fallback;
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}


const UINT32_MAX = 0xffffffff;
const positiveId = (v) => typeof v === "string" && /^[1-9]\d{0,9}$/.test(v) && Number(v) <= UINT32_MAX;
const ticksValid = (v) => typeof v === "string" && /^[1-9]\d{0,15}$/.test(v) && Number.isSafeInteger(Number(v));
const localKey = (r, kind) => positiveId(r.kv[kind]) ? [r.kv.pid, r.kv[kind]].join(":") : null;
const lineRef = (r) => ({ line: r.line, at: Number(r.kv.at) });
const countField = (v) => v === "0" || positiveId(v);
function enqueueObservation(row) {
  const kv = row.kv;
  const fields = ["fulfilled_seen", "fulfilled_true", "builder_entered", "builder_nonnull"];
  if (kv.queue_commit !== "UNOBSERVED" || !fields.every((f) => countField(kv[f]))) return null;
  const counts = Object.fromEntries(fields.map((f) => [f, Number(kv[f])]));
  if (counts.fulfilled_true > counts.fulfilled_seen || counts.builder_nonnull > counts.builder_entered) return null;
  const expected = counts.builder_nonnull ? "BUILDER_RETURNED_OBJECT" :
    counts.builder_entered ? "BUILDER_RETURNED_NIL" :
    counts.fulfilled_true ? "FULFILLED_NO_BUILDER_OBSERVED" : "NO_BUILDER_OBSERVED";
  return kv.outcome === expected ? { ...lineRef(row), ...counts, outcome: expected, queue_commit: "UNOBSERVED" } : null;
}
const beforeOrAt = (a, b) => Number(a.kv.at) <= Number(b.kv.at);

function grouped(rows, keyField) {
  const groups = new Map();
  for (const row of rows) {
    const key = localKey(row, keyField);
    if (!key) continue;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(row);
  }
  return groups;
}
function sole(groups, key) {
  const group = groups.get(key);
  return group?.length === 1 ? group[0] : null;
}
function evidenceV2(raw, bootConflict, collectorStopped) {
  const invalidRows = [];
  const rows = raw.filter((r) => {
    if (!r.malformed && positiveId(r.kv.pid) && ticksValid(r.kv.at)) return true;
    invalidRows.push(r.line);
    return false;
  });
  const only = (tag, op) => rows.filter((r) => r.tag === tag && (!op || r.kv.op === op));
  const ca = (op) => only("p1598-cache", op);
  const srv = grouped(only("p1598-xpc", "recv").filter((r) => r.kv.side === "srv"), "srv_seq");
  const ds = grouped(ca("ds_exec"), "ds_seq");
  const dsDone = grouped(ca("ds_done"), "ds_seq");
  const dsSummary = grouped(ca("ds_refresh_summary"), "ds_seq");
  const reqRecords = only("p1598-cache").filter((r) => ["fulfilled", "enqueue", "builder_enter", "builder_return"].includes(r.kv.op));
  const req = grouped(reqRecords, "req_seq");
  const builderEnter = grouped(ca("builder_enter"), "build_seq");
  const builderReturn = grouped(ca("builder_return"), "build_seq");
  const sRows = only("p1598-snap");
  const sEnter = grouped(sRows.filter((r) => r.kv.milestone === "FINISH_ENTER"), "finish_seq");
  const sReturn = grouped(sRows.filter((r) => r.kv.milestone === "FINISH_RETURN"), "finish_seq");
  const safe = !bootConflict;
  const linkedDs = new Map();
  const dsEdges = [];
  const reqEdges = [];
  const snapEdges = [];

  for (const [key, group] of ds) {
    const e = sole(ds, key);
    const d = sole(dsDone, key);
    const a = sole(dsSummary, key);
    // Compare explicit associations only; zero/UNKNOWN never becomes proof.
    const claimedSrv = e && e.kv.srv_assoc === "SYNC_RECEIVER_CONTEXT" ? localKey(e, "srv_seq") : null;
    const src = claimedSrv ? sole(srv, claimedSrv) : null;
    const claims = [d, a].filter((r) => r?.kv.srv_assoc === "SYNC_RECEIVER_CONTEXT");
    const contradicted = claims.some((r) => localKey(r, "srv_seq") !== claimedSrv);
    const exact = safe && !!src && beforeOrAt(src, e) && !contradicted;
    const joins = {
      ds_key: key,
      exec: e ? lineRef(e) : null,
      exec_conflict: group.length > 1,
      srv_key: exact ? claimedSrv : null,
      srv: exact ? lineRef(src) : null,
      association: exact ? "SYNC_RECEIVER_CONTEXT" : "UNKNOWN",
      done: safe && d && e && beforeOrAt(e, d) ? lineRef(d) : null,
      refresh: null,
    };
    if (e && a && beforeOrAt(e, a) && a.kv.scope === "SYNC_CALL_ONLY" && safe) {
      const fields = ["refresh_yes", "refresh_no", "refresh_no_persistent", "refresh_strategy", "refresh_other", "fresh_yes", "fresh_no"];
      if (fields.every((k) => a.kv[k] === "0" || positiveId(a.kv[k]))) {
        const counts = Object.fromEntries(fields.map((k) => [k, Number(a.kv[k])]));
        if (counts.refresh_no_persistent + counts.refresh_strategy + counts.refresh_other === counts.refresh_yes) {
          joins.refresh = { ...lineRef(a), scope: "SYNC_CALL_ONLY", ...counts };
        }
      }
    }
    dsEdges.push(joins);
    if (e) linkedDs.set(key, { exec: e, srv: joins.srv_key });
  }

  for (const [key, group] of req) {
    const valid = group.filter((r) => ["SYNC_ENQUEUE_REQUEST", "STANDALONE_CALL"].includes(r.kv.req_assoc));
    const claimed = valid.filter((r) => r.kv.ds_assoc === "SYNC_DATASTORE_CONTEXT");
    const claimKeys = [...new Set(claimed.map((r) => localKey(r, "ds_seq")))];
    const d = claimKeys.length === 1 ? linkedDs.get(claimKeys[0]) : null;
    const assocKinds = new Set(valid.map((r) => r.kv.req_assoc));
    const conflict = assocKinds.size > 1 || claimKeys.length > 1 || (
      !!d?.srv && claimed.some((r) => r.kv.srv_assoc === "SYNC_RECEIVER_CONTEXT" && localKey(r, "srv_seq") !== d.srv)
    );
    const exact = safe && !conflict && !!d && claimed.every((r) => beforeOrAt(d.exec, r));
    reqEdges.push({
      req_key: key,
      ds_key: exact ? claimKeys[0] : null,
      association: exact ? "SYNC_DATASTORE_CONTEXT" : "UNKNOWN",
      explicit_witnesses: exact ? claimed.map(lineRef) : [],
      conflict,
      // An original-call return only says the wrapper returned, not that the queue accepted anything.
      enqueue_return_observed: valid.some((r) => r.kv.op === "enqueue"),
      enqueue_wrapper_counts: valid.filter((r) => r.kv.op === "enqueue").map(enqueueObservation).filter(Boolean),
      queue_commit: "UNOBSERVED",
    });
  }

  const builds = [];
  const buildKeys = new Set([...builderEnter.keys(), ...builderReturn.keys()]);
  for (const key of buildKeys) {
    const enter = sole(builderEnter, key);
    const ret = sole(builderReturn, key);
    const reqKey = enter ? localKey(enter, "req_seq") : null;
    const snapKey = ret ? localKey(ret, "snap") : null;
    const knownReq = reqEdges.find((r) => r.req_key === reqKey);
    const paired = safe && enter && ret && beforeOrAt(enter, ret) &&
      reqKey !== null && reqKey === localKey(ret, "req_seq") &&
      enter.kv.req_assoc === "SYNC_ENQUEUE_REQUEST" && ret.kv.req_assoc === enter.kv.req_assoc &&
      ["ds_seq", "srv_seq", "ds_assoc", "srv_assoc"].every((f) => enter.kv[f] === ret.kv[f]) && !knownReq?.conflict;
    const knownSnap = paired && ret.kv.nonnull === "1" && snapKey && ret.kv.snap_assoc === "BUILDER_RETURN_OBJECT";
    builds.push({
      build_key: key,
      enter: enter ? lineRef(enter) : null,
      returned: ret ? lineRef(ret) : null,
      paired_in_enqueue_context: !!paired,
      nonnull: ret && ["0", "1"].includes(ret.kv.nonnull) ? Number(ret.kv.nonnull) : null,
      returned_snap_key: knownSnap ? snapKey : null,
      req_key: paired ? reqKey : null,
      snap_assoc: ret?.kv.snap_assoc || "UNKNOWN",
      queue_commit: "UNOBSERVED",
    });
  }
  const bySnap = new Map();
  const blockedSnapshots = new Set();
  for (const ret of ca("builder_return")) {
    const key = localKey(ret, "snap");
    if (!key) continue;
    // Even an orphan/conflicting return can invalidate another observed claim.
    // It cannot by itself create an edge when its entry witness was not retained.
    const request = localKey(ret, "req_seq");
    if (request && ret.kv.nonnull === "1" && ret.kv.snap_assoc === "BUILDER_RETURN_OBJECT") {
      if (!bySnap.has(key)) bySnap.set(key, new Set());
      bySnap.get(key).add(request);
    }
    const callKey = localKey(ret, "build_seq");
    if (ret.kv.snap_assoc === "CONFLICT" || (builderReturn.get(callKey)?.length ?? 0) > 1) blockedSnapshots.add(key);
  }
  for (const b of builds) {
    const k = b.returned_snap_key;
    if (!k) continue;
    if (blockedSnapshots.has(k) || bySnap.get(k).size !== 1) {
      b.snap_assoc = "CONFLICT";
      b.returned_snap_key = null;
      continue;
    }
    snapEdges.push({ req_key: b.req_key, snap_key: k, build_key: b.build_key, association: "BUILDER_RETURN_OBJECT", witness: b.returned });
  }

  const finishCalls = [];
  for (const key of new Set([...sEnter.keys(), ...sReturn.keys()])) {
    const enter = sole(sEnter, key);
    const ret = sole(sReturn, key);
    const snapKey = enter ? localKey(enter, "snap") : null;
    const exact = safe && enter && ret && snapKey && !blockedSnapshots.has(snapKey) &&
      snapKey === localKey(ret, "snap") && positiveId(enter.kv.finish_depth) &&
      enter.kv.finish_depth === ret.kv.finish_depth && beforeOrAt(enter, ret);
    finishCalls.push({
      finish_key: key,
      snap_key: exact ? snapKey : null,
      entered: enter ? lineRef(enter) : null,
      returned: ret ? lineRef(ret) : null,
      entered_snap_key: enter ? localKey(enter, "snap") : null,
      returned_snap_key: ret ? localKey(ret, "snap") : null,
      observed_depth: exact ? Number(enter.kv.finish_depth) : null,
      state: exact ? "FINISH_RETURN_OBSERVED" :
        safe && enter && !ret && !sReturn.has(key) ? (collectorStopped ? "ENTRY_ONLY_CUT_BY_HOST_STOP" : "ENTRY_ONLY") :
        safe && ret && !enter && !sEnter.has(key) ? "RETURN_ONLY_NO_ENTRY_WITNESS" : "UNKNOWN",
    });
  }

  return {
    scope: safe ? "EXPLICIT_LOCAL_ASSOCIATIONS_ONLY" : "MIXED_OR_MULTIPLE_BOOT_UNVERIFIED",
    witness_scope: "RETAINED_ROWS_ONLY",
    conflict_coverage: "UNSEEN_CONFLICTS_MAY_BE_CENSORED_BY_BUDGET_OR_CAPTURE",
    invalid_rows: invalidRows,
    datastore: dsEdges,
    requests: reqEdges,
    builders: builds,
    snapshot_associations: snapEdges,
    finish_calls: finishCalls,
    // Always false: there is still no protocol-level client↔server request ID.
    cross_ipc_identity_proven: false,
  };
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

  // PuTTY can mix CR-only, CRLF and LF in one file. Count physical lines once.
  const lines = serialText.replace(/^\uFEFF/, "").split(/\r\n|[\r\n]/);
  const matches = [];
  const seenV2 = new Set();
  let legacyRows = 0;
  let duplicateV2 = 0;
  let totalP1598Lines = 0;
  for (let i = 0; i < lines.length; i++) {
    const m = TAG_RE.exec(lines[i]);
    if (!m) continue;
    totalP1598Lines++;
    const { kv, malformed } = parseKv(m[2]);
    if (kv.trace_contract === "2") {
      const sig = m[1] + ":" + m[2].trim();
      if (seenV2.has(sig)) { duplicateV2++; continue; }
      seenV2.add(sig);
    } else {
      legacyRows++;
    }
    matches.push({ tag: m[1], kv, malformed, line: i + 1 });
  }
  const v2 = matches.filter((r) => r.kv.trace_contract === "2");
  const bootBanners = lines.filter((l) => /^com\.apple\.xpc\.launchd\|[^\r\n]* <Notice>: boot-args = /.test(l)).length;
  const rawNonces = new Set(lines.flatMap((l) => [
    ...l.matchAll(/^usb:\s+(?:sysctl\s+)?kern\.hakios\.p1273_boot_identity\s*=\s*version=1 nonce=([0-9a-f]{16})$/g),
  ].map((m) => m[1])));
  const bootConflict = bootBanners > 1 || rawNonces.size > 1 || (v2.length > 0 && legacyRows > 0);
  const expectV2 = opts.traceContract === 2;
  const evidence = v2.length || expectV2 ? evidenceV2(v2, bootConflict, collectorStopped) : null;
  if (evidence) {
    evidence.coverage = {
      v2_rows: v2.length,
      legacy_rows: legacyRows,
      duplicate_wire_rows: duplicateV2,
      boot_banners: bootBanners,
      distinct_nonce_rows: rawNonces.size,
      missing_rows_are_not_negative_evidence: true,
    };
    if (!v2.length) evidence.scope = "NO_V2_TRACE_OBSERVED";
  }


  for (const { tag, kv, malformed, line: sourceLine } of matches) {
    const isV2 = kv.trace_contract === "2";
    if (isV2 && (malformed || !positiveId(kv.pid) || !ticksValid(kv.at))) continue;
    const lineNo = sourceLine - 1;
    const pid = toInt(kv.pid, -1);
    const at = toInt(kv.at, 0);
    const burst = toInt(kv.burst, 0);
    const bdrop = toInt(kv.bdrop, 0);
    const gdrop = toInt(kv.gdrop, 0);

    if (!budgetByPid.has(pid)) {
      budgetByPid.set(pid, { pid, bursts: new Map(), max_bdrop: 0, max_gdrop: 0, rows: 0 });
    }
    const bud = budgetByPid.get(pid);
    bud.rows++;
    if (burst > 0) bud.bursts.set(burst, (bud.bursts.get(burst) ?? 0) + 1);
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
          built_snap: isV2 ? null : toInt(kv.built_snap, 0),
          ...(isV2 ? { wrapper_counts: enqueueObservation({ kv, line: sourceLine }) } : {}),
          outcome: kv.outcome || "UNKNOWN",
        };
        cacheEnqueues.push(rec);
        if (!isV2 && rseq > 0 && cacheByReq.has(`${pid}:${rseq}`)) {
          cacheByReq.get(`${pid}:${rseq}`).enqueue_outcome = rec.outcome;
        }
      }
    } else if (tag === "p1598-snap") {
      const snapId = toInt(kv.snap, 0);
      if (isV2 && !positiveId(kv.snap)) continue;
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
      } else if (ms === "SNAP_FINISHED" && !isV2) {
        s.finished = { at, err_dom: kv.err_dom || "none", err_code: toInt(kv.err_code, 0) };
        s.status = "FINISHED";
      }
    }
  }

  // Conservative XPC cross-process candidate matching (NEVER claims proven identity)
  for (const srv of srvRecvs) {
    if (bootConflict || srv.remote_pid < 0 || srv.remote === "UNKNOWN_SENDER") {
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

  // The v2 witness says one _finishWithError invocation returned; it is
  // neither the legacy pre-call marker nor asynchronous render completion.
  // Expose it distinctly without redefining historical "finished".
  for (const s of snapshots.values()) {
    const finishCalls = evidence?.finish_calls.filter((c) =>
      c.snap_key === [s.pid, s.snap].join(":"));
    if (finishCalls?.length) {
      s.finish_calls = finishCalls;
      s.status = "FINISH_RETURN_OBSERVED";
    } else if (s.finished === null) {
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
    ...(evidence ? {
      bursts_with_128_or_more_rows: [...b.bursts].filter(([, n]) => n >= 128).map(([id]) => id),
      bursts_above_contract_ceiling: [...b.bursts].filter(([, n]) => n > 128).map(([id]) => id),
      cumulative_admission_caps: { burst: [80, 104, 120, 128], global: [768, 896, 992, 1024] },
      drop_scope: "CUMULATIVE_MISSING_IS_UNKNOWN",
    } : {}),
  }));

  return {
    schema: evidence ? "p1598-poster-trace-2c-v2" : "p1598-poster-trace-2c-v1",
    ...(evidence ? { evidence_v2: evidence } : {}),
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
        ...(evidence ? { finish_return_paired: snapList.filter((s) => s.status === "FINISH_RETURN_OBSERVED").length } : {}),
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
  if (args.length !== 2 && (args.length !== 4 || args[2] !== "--collector-report")) {
    console.error("usage: p1598-poster-trace-parse.mjs <serial.log> <out-dir> [--collector-report <report.json>]");
    process.exit(2);
  }
  const serialPath = args[0];
  const outDir = args[1];
  let collectorStopped = false;
  let collectorStopReason = null;
  let traceContract = null;
  if (args[2] === "--collector-report") {
    try {
      // Windows PowerShell 5.1 Set-Content -Encoding UTF8 writes an opening BOM.
      const rep = JSON.parse(fs.readFileSync(args[3], "utf8").replace(/^\uFEFF/, ""));
      if (!rep || typeof rep.status !== "string") throw new Error("collector status missing");
      collectorStopped = rep.status.startsWith("STOPPED_");
      collectorStopReason = collectorStopped ? (rep.failure || rep.status) : null;
      traceContract = rep.trace_contract === 2 ? 2 : null;
    } catch (err) {
      console.error("P1598 collector report not readable: " + err.message);
      process.exitCode = 2;
      return;
    }
  }
  const text = fs.readFileSync(serialPath, "utf8");
  const result = parseP1598Trace(text, { collectorStopped, collectorStopReason, traceContract });
  fs.mkdirSync(outDir, { recursive: true });
  const outPath = path.join(outDir, "p1598-poster-trace.json");
  fs.writeFileSync(outPath, JSON.stringify(result, null, 2) + "\n", { encoding: "utf8", flag: "wx" });
  console.log(
    `P1598 parsed ${result.total_p1598_lines} rows -> ${outPath} ` +
      `(updates=${result.sb_updates.length} srv=${result.xpc_server_recvs.length} ` +
      `fulfilled=${result.cache_fulfilled.length} snaps=${result.snapshots.length})`
  );
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main();
}
