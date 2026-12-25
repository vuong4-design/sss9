// Exercises the same state transitions used by the iOS CloudKit adapter.
// The host never contacts an Apple service.
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "SyncPolicy.h"

static void take(SyncRun *run, SyncStep step, SyncReply reply, SyncStep next) {
    assert(AdvanceSync(run, step, reply));
    assert(run->step == next);
    assert(!AdvanceSync(run, step, SyncOK));  // duplicate or late callback
    assert(run->step == next);
}

static void run_case(SyncReply fetch, SyncReply deletion, SyncReply verify, const char *outcome) {
    SyncRun run = {.step = SyncAccount};
    assert(!AdvanceSync(&run, SyncSave, SyncOK)); // no bypass of the account preflight
    take(&run, SyncAccount, SyncOK, SyncSave);
    take(&run, SyncSave, SyncOK, SyncFetch);
    take(&run, SyncFetch, fetch, SyncDelete);
    take(&run, SyncDelete, deletion, SyncVerify);
    take(&run, SyncVerify, verify, SyncEnd);
    assert(!strcmp(run.outcome, outcome));
    assert(!run.lateSave);
}

int main(void) {
    SyncReply denied[] = {SyncBlocked, SyncError, SyncTimeout};
    for (int i = 0; i < 3; i++) {
        SyncRun deniedRun = {.step = SyncAccount};
        take(&deniedRun, SyncAccount, denied[i], SyncEnd);
        assert(!strcmp(deniedRun.outcome, i == 2 ? "account_timeout" : "blocked"));
        assert(!AdvanceSync(&deniedRun, SyncDelete, SyncOK));
    }
    for (int timeout = 0; timeout <= 1; timeout++) {
        SyncRun failed = {.step = SyncAccount};
        take(&failed, SyncAccount, SyncOK, SyncSave);
        take(&failed, SyncSave, timeout ? SyncTimeout : SyncError, SyncEnd);
        assert(!strcmp(failed.outcome, timeout ? "save_unconfirmed" : "save_failed"));
        assert(failed.lateSave == (bool)timeout);
        assert(!AdvanceSync(&failed, SyncFetch, SyncOK));
    }
    run_case(SyncOK, SyncOK, SyncAbsent, "passed");
    run_case(SyncDifferent, SyncOK, SyncAbsent, "mismatch");
    run_case(SyncError, SyncOK, SyncAbsent, "fetch_failed");
    run_case(SyncTimeout, SyncOK, SyncAbsent, "fetch_timeout");
    run_case(SyncOK, SyncTimeout, SyncAbsent, "delete_unconfirmed");
    run_case(SyncOK, SyncError, SyncAbsent, "delete_unconfirmed");
    run_case(SyncOK, SyncOK, SyncOK, "cleanup_unconfirmed");
    run_case(SyncDifferent, SyncError, SyncError, "cleanup_unconfirmed");
    run_case(SyncOK, SyncOK, SyncTimeout, "cleanup_unconfirmed");
    printf("PASS: 14 CloudKit sequences including stale callbacks and timeouts\n");
    return 0;
}
