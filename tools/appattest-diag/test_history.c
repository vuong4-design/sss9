// Exercise the actual on-device snapshot code, independently of UIKit.
#include "HistoryPolicy.h"
#include <assert.h>
#include <inttypes.h>
#include <stdio.h>

static HistorySnapshot base(const char *account) {
    HistorySnapshot run = {0};
    const char *states[] = {"unsupported", "supported", "present", account, "indeterminate",
                            "passed", "ok", "partial"};
    for (int i = 0; i < HResult; i++) {
        assert(HistoryAdd(&run, HistoryFields[i].key, states[i], false, 0));
    }
    return run;
}

static void test_retention(void) {
    int runs[HLimit] = {0};
    size_t count = 0;
    for (int n = 1; n <= 25; n++) {
        for (int update = 0; update <= 1; update++) {
            HistoryTail tail = HistoryKeep(count, update);
            assert(tail.start + tail.length <= count);
            memmove(runs+1, runs+tail.start, tail.length * sizeof(int));
            runs[0] = n;
            count = tail.length + 1;
            assert(count == (size_t)(n < HLimit ? n : HLimit));
            for (size_t i = 0; i < count; i++) assert(runs[i] == n-(int)i);
        }
    }
    HistoryTail cleared = HistoryKeep(0, true);
    assert(cleared.start == 0 && cleared.length == 0);
}

static void test_values(void) {
    HistorySnapshot a = base("not_configured");
    assert(!HistoryComplete(&a));
    assert(HistoryAdd(&a, "sync.result", "not_configured", false, 0));
    assert(HistoryComplete(&a));
    assert(!HistoryAdd(&a, "sync.result", "passed", false, 0));
    assert(!HistoryAdd(&a, "sync.fetch", "ok extra", false, 0));
    assert(!HistoryAdd(&a, "sync.fetch", "ok", true, 1));
    assert(!HistoryAdd(&a, "probe.other", "ok", false, 0));
    HistorySnapshot b = a;
    int codes[] = {9, 0, -1, 9};
    for (int i = 0; i < 4; i++) {
        assert(HistoryAdd(&a, "log_entry.cloudkit", "error", true, codes[i]));
        assert(HistoryAdd(&b, "log_entry.cloudkit", "error", true, codes[3-i]));
    }
    for (int i = 0; i < HFields; i++) assert(HistoryEqual(&a, &b, i));
    assert(HistoryAdd(&b, "log_entry.cloudkit", "error", true, 9));
    assert(!HistoryEqual(&a, &b, HCloudLog));
    assert(HistoryEqual(&a, &b, HDeviceLog));
    for (int i = 4; i < HMaxEntries; i++) {
        assert(HistoryAdd(&a, "log_entry.device_check", "fault", false, 0));
    }
    assert(!HistoryAdd(&a, "log_entry.cloudkit", "fault", false, 0));
    assert(!HistoryEqual(&a, &b, HDeviceLog));

    HistorySnapshot real = base("available");
    assert(HistoryAdd(&real, "sync.result", "passed", false, 0));
    assert(!HistoryComplete(&real));
    const char *stages[] = {"ok", "ok", "ok", "ok", "absent"};
    for (int i = HAuth; i <= HVerify; i++) {
        assert(!HistoryComplete(&real));
        assert(HistoryAdd(&real, HistoryFields[i].key, stages[i-HAuth], false, 0));
    }
    assert(HistoryComplete(&real));
    assert(!HistoryEqual(&a, &real, HVerify));
    assert(!HistoryEqual(&a, &real, HResult));
    assert(HistoryAdd(&b, "sync.save", "ok", false, 0));
    assert(!HistoryComplete(&b));
}

// Optional parity check driven by the synthetic fixtures in test_compare.py.
static int diff(void) {
    HistorySnapshot runs[2] = {0};
    char line[160], field[64], state[40];
    while (fgets(line, sizeof(line), stdin)) {
        int which;
        int32_t code = 0;
        int n = sscanf(line, "%d %63s %39s %" SCNd32, &which, field, state, &code);
        if (n < 3 || which < 0 || which > 1 ||
            !HistoryAdd(&runs[which], field, state, n == 4, code)) return 1;
    }
    if (!HistoryComplete(&runs[0]) || !HistoryComplete(&runs[1])) return 1;
    for (int i = 0; i < HFields; i++) {
        if (!HistoryEqual(&runs[0], &runs[1], i)) puts(HistoryFields[i].key);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--diff")) return diff();
    test_retention();
    test_values();
    puts("PASS: retention, update, invalid snapshots, P7 completion and log comparison");
    return 0;
}
