"""S9 Check 1.3. Parse a closed set of fields, never return raw OS log text."""
import re

EVENTS = ("cloud_probe", "cloud_log", "cloud_error", "cloud_service",
          "cloud_failure", "auth_service", "auth_failure", "keychain_probe", "cloud_sync")
COMMON = {"missing", "timeout", "exception"}
STATES = {
    "cloudkit": COMMON | {"present", "incomplete"},
    "cloud_account": COMMON | {"available", "restricted", "no_account",
                               "temporarily_unavailable", "indeterminate", "not_configured", "error"},
    "drive": COMMON | {"detected", "indeterminate"},
    "local_keychain": {"timeout", "exception", "add_failed", "read_failed", "mismatch",
                       "cleanup_failed", "cleanup_unconfirmed", "passed"},
}
# Numeric values are defined in CloudKit/CKError.h in iPhoneOS16.5.sdk.
CK_NAMES = """unknownCode internalError partialFailure networkUnavailable networkFailure
badContainer serviceUnavailable requestRateLimited missingEntitlement notAuthenticated
permissionFailure unknownItem invalidArguments resultsTruncated serverRecordChanged
serverRejectedRequest assetFileNotFound assetFileModified incompatibleVersion
constraintViolation operationCancelled changeTokenExpired batchRequestFailed zoneBusy
badDatabase quotaExceeded zoneNotFound limitExceeded userDeletedZone tooManyParticipants
alreadyShared referenceViolation managedAccountRestricted participantMayNeedVerification
serverResponseLost assetNotAvailable accountTemporarilyUnavailable""".split()
SEC_NAMES = {-34018: "missingEntitlement", -25299: "duplicateItem", -25300: "itemNotFound",
             -25308: "interactionNotAllowed", -25293: "authFailed", -25291: "notAvailable",
             -50: "param", -4: "unimplemented"}
SYNC_STATES = {
    "account": {"ok", "blocked", "error", "timeout"},
    "save": {"ok", "error", "timeout"},
    "fetch": {"ok", "error", "mismatch", "timeout"},
    "delete": {"ok", "error", "timeout"},
    "verify": {"absent", "error", "timeout"},
    "result": {"not_configured", "missing", "account_unavailable", "not_run", "blocked",
               "account_timeout", "save_failed", "save_unconfirmed", "mismatch", "fetch_failed",
               "fetch_timeout", "cleanup_unconfirmed", "delete_unconfirmed", "passed"},
}
SYNC = re.compile(r"\bS9IC/1 sync=([a-z_]{1,12}) state=([a-z_]{1,32})(?: code=(-?[0-9]{1,9}))?(?=\s|$)")
FLAGS = re.ASCII | re.I
CHECK = re.compile(r"\bS9IC/1 api=([a-z_]{1,24}) state=([a-z_]{1,32})(?: code=(-?[0-9]{1,10}))?(?=\s|$)")
SCAN = re.compile(r"\bS9IC/1 log=(ok|partial|unavailable|timeout)(?=\s|$)")
DOMAIN = re.compile(r"""\bCKErrorDomain\b["']?(?:\s*[,;:])?\s*"""
                    r"""(?:error\s+|["']?code["']?\s*[:=]\s*["']?)(-?[0-9]{1,9})\b""", FLAGS)
DAEMON = re.compile(r"\b(?:com\.apple\.)?(?:icloud\.)?"
                    r"(cloudd|bird|cloudphotod|cloudphotosd|fmfd|fmflocatord|findmydeviced|"
                    r"searchpartyd|icloudsubscriptionoptimizerd)\b", FLAGS)
AUTH_DAEMON = re.compile(r"\b(?:com\.apple\.)?(akd|securityd|trustd)\b", FLAGS)
CLOUD = re.compile(r"\b(?:CloudKit|CKContainer|CloudDocs|iCloud)\b", FLAGS)
LIFECYCLE = re.compile(r"\b(?:service state:\s*|job state\s*=\s*)(running|stopped|exited)\b", FLAGS)
ERRNO = re.compile(r"\berror\s*=\s*([1-9][0-9]{0,4})\b", FLAGS)


def ck_name(code):
    return CK_NAMES[code] if 0 <= code < len(CK_NAMES) else "unknownCode"


def classify_cloud(line, failure_pattern):
    if "S9IC/1" in line:
        sync = SYNC.search(line)
        if sync:
            stage, state, number = sync.groups()
            if state not in SYNC_STATES.get(stage, ()):
                return None
            result = dict(event="cloud_sync", stage=stage, state=state)
            if number and state in {"blocked", "error"}:
                result.update(code=int(number), name=ck_name(int(number)))
            return result
        match = CHECK.search(line)
        if match:
            api, state, number = match.groups()
            if state not in STATES.get(api, ()):
                return None
            key = api == "local_keychain"
            result = dict(event="keychain_probe" if key else "cloud_probe", api=api, state=state)
            if number and state in {"error", "add_failed", "read_failed", "cleanup_failed",
                                     "cleanup_unconfirmed"}:
                code = int(number)
                if -(2**31) <= code < 2**31:
                    result.update(code=code, name=SEC_NAMES.get(code, "unknownCode") if key else ck_name(code))
            return result
        match = SCAN.search(line)
        if match:
            return dict(event="cloud_log", state=match[1])
    match = DOMAIN.search(line)
    if match:
        code = int(match[1])
        return dict(event="cloud_error", code=code, name=ck_name(code))
    daemon = DAEMON.search(line)
    auth = None if daemon else AUTH_DAEMON.search(line)
    if not daemon and not auth and not CLOUD.search(line):
        return None
    service = daemon[1].lower() if daemon else (auth[1].lower() if auth else "cloud")
    fail_event = "auth_failure" if auth else "cloud_failure"
    svc_event = "auth_service" if auth else "cloud_service"
    # Values here are observations, not a CKError or proof of account access.
    if failure_pattern.search(line):
        result = dict(event=fail_event, service=service)
        code = ERRNO.search(line)
        if code:
            result["service_code"] = int(code[1])
        return result
    if daemon or auth:
        state = LIFECYCLE.search(line)
        if state:
            return dict(event=svc_event, service=service, state=state[1].lower())
        if "Successfully spawned" in line:
            return dict(event=svc_event, service=service, state="spawned")
    return None
