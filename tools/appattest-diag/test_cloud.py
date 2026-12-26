"""Host checks for the sanitized iCloud protocol, replay and assembled IPA."""
import io
import json
from pathlib import Path
import plistlib
import unittest
from zipfile import ZipFile

import build
import collect
from cloud_events import STATES


def parse(blob):
    dst = io.StringIO()
    totals = collect.collect(io.BytesIO(blob), dst)
    return [json.loads(line) for line in dst.getvalue().splitlines()], totals


class CloudLogs(unittest.TestCase):
    def test_same_status_must_not_cross_api_boundaries(self):
        for api, states in STATES.items():
            for state in states:
                line = f"S9IC/1 api={api} state={state} utc=2026-12-25T11:01:15Z"
                event = "keychain_probe" if api == "local_keychain" else "cloud_probe"
                self.assertEqual(collect.classify(line), dict(event=event, api=api, state=state))
        for line in ("S9IC/1 api=drive state=no_account", "S9IC/1 api=cloudkit state=available",
                     "S9IC/1 api=local_keychain state=restricted", "S9IC/1 api=other state=error"):
            self.assertIsNone(collect.classify(line))

    def test_indeterminate_does_not_say_logged_out(self):
        records, summary = parse(b"S9IC/1 api=cloudkit state=present\n"
                                 b"S9IC/1 api=cloud_account state=not_configured\n"
                                 b"S9IC/1 api=drive state=indeterminate\n")
        self.assertEqual(summary["counts"]["cloud_probe"], 3)
        self.assertNotIn("no_account", [r["state"] for r in records])
        self.assertNotIn("available", [r["state"] for r in records])

    def test_cloudkit_error_requires_exact_domain(self):
        for code, label in [(3, "networkUnavailable"), (8, "missingEntitlement"),
                            (9, "notAuthenticated"), (25, "quotaExceeded"),
                            (36, "accountTemporarilyUnavailable"), (91, "unknownCode")]:
            for line in (f"Error Domain=CKErrorDomain Code={code} userInfo=FAKE",
                         f'S9IC/1 CKErrorDomain Code={code}', f'(CKErrorDomain error {code}.)',
                         f'{{"domain":"CKErrorDomain","code":{code}}}'):
                self.assertEqual(collect.classify(line), dict(event="cloud_error", code=code, name=label))
        self.assertIsNone(collect.classify("other Error Domain=NSURLErrorDomain Code=9"))
        self.assertEqual(collect.classify("CloudKit: Error Domain=NSURLErrorDomain Code=9"),
                         dict(event="cloud_failure", service="cloud"))
        self.assertIsNone(collect.classify("FakeCKErrorDomain Code=8"))

    def test_status_error_types_are_kept_separate(self):
        account = collect.classify("S9IC/1 api=cloud_account state=error code=8")
        keychain = collect.classify("S9IC/1 api=local_keychain state=add_failed code=-34018")
        self.assertEqual(account, dict(event="cloud_probe", api="cloud_account", state="error",
                                       code=8, name="missingEntitlement"))
        self.assertEqual(keychain, dict(event="keychain_probe", api="local_keychain",
                                        state="add_failed", code=-34018, name="missingEntitlement"))
        self.assertNotIn("code", collect.classify("S9IC/1 api=local_keychain state=passed code=7"))

    def test_icloud_services_only(self):
        self.assertIsNone(collect.classify("WiFiCloudAssetsXPCService service state: running"))
        self.assertIsNone(collect.classify("com.apple.cloudd.plist"))
        self.assertIsNone(collect.classify("com.apple.cloudd error = 0"))
        self.assertEqual(collect.classify("(com.apple.cloudd [22]) service state: running"),
                         dict(event="cloud_service", service="cloudd", state="running"))
        self.assertEqual(collect.classify("com.apple.icloud.searchpartyd.foo failed: error = 3"),
                         dict(event="cloud_failure", service="searchpartyd", service_code=3))

    def test_auth_and_security_daemons_passive_filter(self):
        for daemon in ("akd", "securityd", "trustd"):
            self.assertEqual(
                collect.classify(f"(user/501/com.apple.{daemon} [64]) <Notice>: service state: running"),
                dict(event="auth_service", service=daemon, state="running"),
            )
            self.assertEqual(
                collect.classify(f"(user/501/com.apple.{daemon} [64]) <Notice>: job state = running"),
                dict(event="auth_service", service=daemon, state="running"),
            )
            self.assertEqual(
                collect.classify(f"(user/501/com.apple.{daemon} [64]) <Notice>: Successfully spawned {daemon}[64] because ipc (mach)"),
                dict(event="auth_service", service=daemon, state="spawned"),
            )
            self.assertEqual(
                collect.classify(f"(user/501) <Warning>: failed lookup: name = com.apple.{daemon}, error = 3: No such process"),
                dict(event="auth_failure", service=daemon, service_code=3),
            )
            self.assertEqual(
                collect.classify(f"(user/501/com.apple.{daemon} [64]) <Notice>: Service exited with abnormal code: 1"),
                dict(event="auth_failure", service=daemon),
            )
        # Guard against telemetry, plist listings, lint warnings and partial token matches.
        for noise in (
            "-rw-r--r-- 1 684 /redwood/LaunchDaemons/com.apple.akd.plist",
            "(user/501/com.apple.trustd) <Warning>: (lint): _PanicOnCrash key: AutomationOnly not enabled",
            "p1585-xpc-cpu: pid=64 proc=securityd valid=1 faults=268 pageins=57",
            "p127141-cpu: pid=56 proc=trustd threads=6 running=3 valid=1",
            "(user/501/com.apple.akd) <Notice>: internal event: SPAWNED, code = 0",
            "com.apple.securityd_system service state: running",
            "untrusted caller failed: error = 1",
        ):
            self.assertIsNone(collect.classify(noise), noise)
        events, summary = parse(
            b"com.apple.xpc.launchd|2026-12-24 15:28:48.033083 (user/501/com.apple.akd [100]) <Notice>: service state: running\n"
            b"com.apple.xpc.launchd|2026-12-24 15:28:48.033152 (user/501/com.apple.securityd [62]) <Error>: secret=FAKE failed error = 1\n"
        )
        self.assertEqual([e["event"] for e in events], ["auth_service", "auth_failure"])
        self.assertEqual(summary["counts"]["auth_service"], 1)
        self.assertEqual(summary["counts"]["auth_failure"], 1)
        self.assertNotIn("FAKE", json.dumps([events, summary]))

    def test_log_states_and_failure_events(self):
        for state in ("ok", "unavailable", "partial", "timeout"):
            self.assertEqual(collect.classify("S9IC/1 log=" + state), dict(event="cloud_log", state=state))
        self.assertEqual(collect.classify("S9IC/1 CloudKit fault"),
                         dict(event="cloud_failure", service="cloud"))

    def test_mixed_stream_does_not_export_raw_fields(self):
        events, summary = parse(
            b"secret@example.invalid X-Session=FAKE \x00 S9IC/1 api=drive state=indeterminate\r\n"
            b"S9IC/1 CKErrorDomain Code=9 userInfo={private=FAKE} uid=599123\n"
            b"S9IC/1 api=local_keychain state=cleanup_failed code=-25308 account=FAKE\n"
            b"Error Domain=DCErrorDomain Code=1 user=FAKE\n"
            b"S9DC/1 api=app_attest state=unsupported token=FAKE\n"
            b"com.apple.icloud.fmfd <Error> owner=FAKE\n")
        self.assertEqual([e["event"] for e in events], ["cloud_probe", "cloud_error",
                         "keychain_probe", "dc_error", "support", "cloud_failure"])
        self.assertEqual(summary["lines"], 6)
        for secret in ("FAKE", "599123", "secret@", "token=", "userInfo"):
            self.assertNotIn(secret, json.dumps([events, summary]))


IPA = Path(__file__).resolve().parent / "build" / "S9Check-v1.3.ipa"


@unittest.skipUnless(IPA.exists(), "build the local IPA to run packaging checks")
class Package(unittest.TestCase):
    def test_identity_and_target(self):
        with ZipFile(IPA) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(sorted(archive.namelist()), ["Payload/S9Check.app/Info.plist",
                                                         "Payload/S9Check.app/S9Check"])
            plist = plistlib.loads(archive.read("Payload/S9Check.app/Info.plist"))
            self.assertEqual(plist["CFBundleIdentifier"], "org.hakios.tools.s9check")
            self.assertEqual((plist["CFBundleShortVersionString"], plist["CFBundleVersion"]), ("1.3", "4"))
            self.assertEqual(plist["MinimumOSVersion"], "16.5")
            self.assertIs(plist["S9CloudKitProvisioned"], False)
            binary = "Payload/S9Check.app/" + plist["CFBundleExecutable"]
            self.assertEqual((archive.getinfo(binary).external_attr >> 16) & 0o777, 0o755)
            build.verify(archive.read(binary))

    def test_probe_symbols_and_scope(self):
        with ZipFile(IPA) as archive:
            data = archive.read("Payload/S9Check.app/S9Check")
        for name in (b"isSupported", b"storeWithScope:error:", b"CKContainer",
                     b"accountStatusWithCompletionHandler:", b"ubiquityIdentityToken",
                     b"SecItemAdd", b"SecItemCopyMatching", b"SecItemDelete",
                     b"kSecAttrAccessibleWhenUnlockedThisDeviceOnly", b"kSecAttrSynchronizable",
                     b"privateCloudDatabase", b"saveRecord:completionHandler:",
                     b"fetchRecordWithID:completionHandler:", b"deleteRecordWithID:completionHandler:",
                     b"S9CheckProbe", b"initForExportingURLs:asCopy:", b"s9check/1",
                     b"dataWithJSONObject:options:error:", b"S9Check-history-v1.json", b"s9check-diff/1",
                     b"S9HistoryList", b"S9Detail", b"showHistory", b"changesFrom:", b"confirmClear",
                     b"jsonLinesForArchive:", b"openSelection", b"record:"):
            self.assertTrue(name in data, name)
        for name in (b"generateKeyWithCompletionHandler:", b"generateTokenWithCompletionHandler:",
                     b"SecItemUpdate", b"kSecAttrAccessGroup", b"kSecMatchLimitAll",
                     b"publicCloudDatabase", b"sharedCloudDatabase", b"performQuery:inZoneWithID:completionHandler:",
                     b"fetchAllRecordZonesWithCompletionHandler:", b"fetchUserRecordIDWithCompletionHandler:"):
            self.assertFalse(name in data, name)


if __name__ == "__main__":
    unittest.main()
