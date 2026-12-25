#pragma once
// Shared by the app and the host tests. Keys, query objects and user data stay
// in the iOS adapter. A failed add must never be followed by a read or delete.
#include <stdbool.h>
#include <stdint.h>

typedef enum { CreateItem, ReadItem, DeleteItem, VerifyAbsence } KeyStep;
typedef int32_t (*KeyAction)(void *context, KeyStep step, bool *matches);
typedef struct { const char *state; int32_t code; } KeyResult;

static inline KeyResult RunKeyTest(void *context, KeyAction action, int32_t notFound) {
    bool matches = false;
    int32_t add = action(context, CreateItem, &matches);
    if (add) return (KeyResult){"add_failed", add};
    int32_t read = action(context, ReadItem, &matches);
    int32_t cleanup = action(context, DeleteItem, &matches);
    if (cleanup) return (KeyResult){"cleanup_failed", cleanup};
    int32_t verify = action(context, VerifyAbsence, &matches);
    if (verify != notFound) return (KeyResult){"cleanup_unconfirmed", verify};
    if (read) return (KeyResult){"read_failed", read};
    if (!matches) return (KeyResult){"mismatch", 0};
    return (KeyResult){"passed", 0};
}

static inline const char *AccountState(int status, bool hasError) {
    if (hasError) return "error";
    switch (status) {
        case 1: return "available";
        case 2: return "restricted";
        case 3: return "no_account";
        case 4: return "temporarily_unavailable";
        default: return "indeterminate";
    }
}
