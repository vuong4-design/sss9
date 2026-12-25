#pragma once
#include <stdbool.h>

// One private record per attempt. Only a confirmed create can lead to a delete.
typedef enum { SyncAccount, SyncSave, SyncFetch, SyncDelete, SyncVerify, SyncEnd } SyncStep;
typedef enum { SyncOK, SyncBlocked, SyncError, SyncDifferent, SyncAbsent, SyncTimeout } SyncReply;
typedef struct {
    SyncStep step;
    const char *outcome;
    bool lateSave;
} SyncRun;

static inline const char *SyncStepName(SyncStep step) {
    const char *names[] = {"account", "save", "fetch", "delete", "verify", "result"};
    return names[step];
}

static inline const char *SyncReplyName(SyncReply reply) {
    const char *names[] = {"ok", "blocked", "error", "mismatch", "absent", "timeout"};
    return names[reply];
}

// The controller serializes transitions. A timer and a reply may race, but only
// the first event for a given step advances the run.
static inline bool AdvanceSync(SyncRun *run, SyncStep step, SyncReply reply) {
    if (run->step != step || step == SyncEnd) return false;
    run->step = SyncEnd;
    switch (step) {
        case SyncAccount:
            if (reply == SyncOK) run->step = SyncSave;
            else run->outcome = reply == SyncTimeout ? "account_timeout" : "blocked";
            break;
        case SyncSave:
            if (reply == SyncOK) run->step = SyncFetch;
            else {
                run->lateSave = (reply == SyncTimeout);
                run->outcome = run->lateSave ? "save_unconfirmed" : "save_failed";
            }
            break;
        case SyncFetch:
            // Preserve the read failure, but still clean up the item we created.
            run->outcome = reply == SyncOK ? "passed" :
                           reply == SyncDifferent ? "mismatch" :
                           reply == SyncTimeout ? "fetch_timeout" : "fetch_failed";
            run->step = SyncDelete;
            break;
        case SyncDelete:
            // Do not mark a failed delete as a fully successful run, even if
            // verification later shows that the cloud no longer has the item.
            if (reply != SyncOK) run->outcome = "delete_unconfirmed";
            run->step = SyncVerify;
            break;
        case SyncVerify:
            if (reply != SyncAbsent) run->outcome = "cleanup_unconfirmed";
            break;
        case SyncEnd: break;
    }
    return true;
}
