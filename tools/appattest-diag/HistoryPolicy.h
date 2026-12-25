#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "SyncPolicy.h"

// The same bounded projection is used for the history view and the JSONL diff.
// An empty state means that an optional P7 stage was never reached.
enum {
    HAttest, HDevice, HCloud, HAccount, HDrive, HKeychain, HDeviceLog, HCloudLog,
    HResult, HAuth, HSave, HFetch, HDelete, HVerify, HFields,
    HLimit = 10, HMaxEntries = 32
};

// Prepend one new snapshot, keeping this range of the previous newest-first list.
typedef struct { size_t start, length; } HistoryTail;

static inline HistoryTail HistoryKeep(size_t count, bool update) {
    size_t skip = update && count ? 1 : 0;
    size_t keep = count - skip;
    return (HistoryTail){skip, keep < HLimit ? keep : HLimit-1};
}

typedef struct {
    const char *key;
    const char *states;
} HistoryField;

static const HistoryField HistoryFields[HFields] = {
    {"probe.app_attest", "supported unsupported missing exception timeout"},
    {"probe.device_check", "supported unsupported missing exception timeout"},
    {"probe.cloudkit", "present incomplete missing exception timeout"},
    {"probe.cloud_account", "available restricted no_account temporarily_unavailable indeterminate "
                            "not_configured error missing exception timeout"},
    {"probe.drive", "detected indeterminate missing exception timeout"},
    {"probe.local_keychain", "passed timeout exception add_failed read_failed mismatch "
                             "cleanup_failed cleanup_unconfirmed"},
    {"log.device_check", "ok partial unavailable timeout"},
    {"log.cloudkit", "ok partial unavailable timeout"},
    {"sync.result", "not_configured missing account_unavailable not_run blocked account_timeout "
                    "save_failed save_unconfirmed mismatch fetch_failed fetch_timeout "
                    "cleanup_unconfirmed delete_unconfirmed passed"},
    {"sync.account", "ok blocked error timeout"},
    {"sync.save", "ok error timeout"},
    {"sync.fetch", "ok error mismatch timeout"},
    {"sync.delete", "ok error timeout"},
    {"sync.verify", "absent error timeout"}
};

typedef struct {
    char state[32];
    bool hasCode;
    int32_t code;
} HistoryReading;

typedef struct {
    int faults, count;
    int32_t codes[HMaxEntries];
} HistoryLog;

typedef struct {
    HistoryReading values[HFields];
    HistoryLog logs[2];
} HistorySnapshot;

static inline bool HistoryAllowed(const char *words, const char *state) {
    size_t n = strlen(state);
    if (!n || n >= sizeof(((HistoryReading *)0)->state) || strchr(state, ' ')) return false;
    while (words) {
        if (!strncmp(words, state, n) && (words[n] == ' ' || !words[n])) return true;
        words = strchr(words, ' ');
        if (words) words++;
    }
    return false;
}

static inline bool HistoryAdd(HistorySnapshot *run, const char *key, const char *state,
                              bool hasCode, int32_t code) {
    if (!strcmp(key, "log_entry.cloudkit") || !strcmp(key, "log_entry.device_check")) {
        HistoryLog *log = &run->logs[!strcmp(key, "log_entry.cloudkit")];
        if (run->logs[0].count + run->logs[1].count +
            run->logs[0].faults + run->logs[1].faults >= HMaxEntries) return false;
        if (!hasCode && !strcmp(state, "fault")) { log->faults++; return true; }
        if (!hasCode || strcmp(state, "error")) return false;
        // Sort codes but keep repeats. Callback and log order carry no meaning.
        int i = log->count++;
        while (i > 0 && log->codes[i-1] > code) {
            log->codes[i] = log->codes[i-1];
            i--;
        }
        log->codes[i] = code;
        return true;
    }
    for (int i = 0; i < HFields; i++) {
        if (strcmp(key, HistoryFields[i].key)) continue;
        HistoryReading *v = &run->values[i];
        if (*v->state || !HistoryAllowed(HistoryFields[i].states, state)) return false;
        if (hasCode && !((i == HAccount && !strcmp(state, "error")) ||
                         (i == HKeychain && HistoryAllowed("add_failed read_failed cleanup_failed cleanup_unconfirmed", state)) ||
                         (i >= HAuth && HistoryAllowed("blocked error", state)))) return false;
        memcpy(v->state, state, strlen(state) + 1);
        v->hasCode = hasCode;
        v->code = hasCode ? code : 0;
        return true;
    }
    return false;
}

static inline bool HistoryComplete(const HistorySnapshot *run) {
    const HistoryReading *v = run->values;
    for (int i = 0; i <= HResult; i++) if (!*v[i].state) return false;
    const char *account = v[HAccount].state;
    if (!*v[HAuth].state) {
        for (int i = HSave; i <= HVerify; i++) if (*v[i].state) return false;
        const char *gate = !strcmp(account, "available") ? "not_run" :
                           !strcmp(account, "missing") ? "missing" :
                           !strcmp(account, "not_configured") ? "not_configured" : "account_unavailable";
        return !strcmp(v[HResult].state, gate);
    }
    if (strcmp(account, "available")) return false;
    // Replay P7's own transition policy to reject incomplete/contradictory runs.
    SyncRun sync = {.step = SyncAccount};
    for (int i = HAuth; i <= HVerify; i++) {
        if (!*v[i].state) continue;
        int reply = SyncOK;
        while (reply <= SyncTimeout && strcmp(v[i].state, SyncReplyName((SyncReply)reply))) reply++;
        if (reply > SyncTimeout || !AdvanceSync(&sync, (SyncStep)(i-HAuth), (SyncReply)reply)) return false;
    }
    return sync.step == SyncEnd && sync.outcome && !strcmp(sync.outcome, v[HResult].state);
}

static inline bool HistoryEqual(const HistorySnapshot *a, const HistorySnapshot *b, int field) {
    const HistoryReading *x = &a->values[field], *y = &b->values[field];
    if (strcmp(x->state, y->state) || x->hasCode != y->hasCode || x->code != y->code) return false;
    if (field != HDeviceLog && field != HCloudLog) return true;
    const HistoryLog *l = &a->logs[field-HDeviceLog], *r = &b->logs[field-HDeviceLog];
    return l->faults == r->faults && l->count == r->count &&
           !memcmp(l->codes, r->codes, (size_t)l->count * sizeof(int32_t));
}
