// Build on a host with a C11 compiler. No Apple account or keychain required.
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ProbePolicy.h"

enum { NotFound = -25300, Duplicate = -25299, Denied = -34018, Locked = -25308 };

typedef struct {
    int32_t status[4];
    bool match;
    int count;
} FakeItem;

static int32_t FakeAction(void *context, KeyStep step, bool *matches) {
    FakeItem *item = context;
    // Any read/delete after a failed create, skipped cleanup or retry will fail the test.
    assert((int)step == item->count);
    item->count++;
    if (step == ReadItem) *matches = item->match;
    return item->status[step];
}

static void Expect(FakeItem item, const char *expected, int32_t code, int count) {
    KeyResult result = RunKeyTest(&item, FakeAction, NotFound);
    assert(!strcmp(result.state, expected));
    assert(result.code == code && item.count == count);
}

int main(void) {
    Expect((FakeItem){{0, 0, 0, NotFound}, true, 0}, "passed", 0, 4);
    Expect((FakeItem){{Duplicate}, false, 0}, "add_failed", Duplicate, 1);
    Expect((FakeItem){{Denied}, false, 0}, "add_failed", Denied, 1);
    Expect((FakeItem){{0, Locked, 0, NotFound}, false, 0}, "read_failed", Locked, 4);
    Expect((FakeItem){{0, 0, 0, NotFound}, false, 0}, "mismatch", 0, 4);
    Expect((FakeItem){{0, 0, Denied}, true, 0}, "cleanup_failed", Denied, 3);
    Expect((FakeItem){{0, Locked, Denied}, false, 0}, "cleanup_failed", Denied, 3);
    Expect((FakeItem){{0}, true, 0}, "cleanup_unconfirmed", 0, 4);
    Expect((FakeItem){{0, 0, 0, Locked}, true, 0}, "cleanup_unconfirmed", Locked, 4);
    const char *names[] = {"indeterminate", "available", "restricted", "no_account",
                           "temporarily_unavailable", "indeterminate"};
    for (int i = 0; i <= 5; i++) {
        assert(!strcmp(AccountState(i, false), names[i]));
        assert(!strcmp(AccountState(i, true), "error"));
    }
    puts("PASS: 9 keychain sequences and 12 CloudKit account outcomes");
    return 0;
}
