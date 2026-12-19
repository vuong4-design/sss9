#!/usr/bin/env python3
"""Offline fixture for real mk-panvk.sh exit handling; never downloads or builds Mesa."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

COLLECT = Path(__file__).with_name("p1596-panvk-build-diagnostics.py")


def write(path, data, exe=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(data, encoding="utf8")
    if exe:
        path.chmod(0o755)


def build_case(temp, script, phase, rc):
    work = temp / phase
    root = work / "k"
    build = root / "xnu-deps" / "build" / "panvk"
    shim = root / "fake-bin"
    (root / "tools").mkdir(parents=True)
    shutil.copyfile(script, root / "tools" / "mk-panvk.sh")
    write(root / "xnu-env.sh", f'export PATH="{shim}:$PATH"\nexport THEOS="{root}/sdk"\n')
    patch = "fixture: marker only\n"
    write(root / "tools" / "mesa" / "fixture.patch", patch)
    write(root / "tools" / "mesa" / "hakios-drm" / "fixture", "fixture\n")
    write(root / "tools" / "mesa" / "air" / "fixture", "fixture\n")
    write(shim / "curl", """#!/bin/bash
while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then printf 'incomplete fixture\\n' > "$2"; shift; fi
    shift
done
echo 'fixture curl result' >&2
exit "$PANVK_TEST_CURL_RC"
""", True)
    if phase not in ("mesa-download", "mesa-integrity"):
        content = hashlib.sha256(patch.encode()).hexdigest()
        write(build / "mesa-25.0.7" / ".hakios-patches", content + "\n")
        write(build / "mesa-25.0.7" / "src" / "compiler" / "fixture", "local fixture\n")
        write(build / "venv" / "bin" / "python3", "#!/bin/bash\nexit 99\n", True)
        write(shim / "meson", "#!/bin/bash\necho 'meson fixture stdout'\necho 'meson fixture stderr' >&2\nexit 37\n", True)
        write(shim / "ninja", "#!/bin/bash\necho 'ninja fixture stdout'\necho 'ninja fixture stderr' >&2\nexit 42\n", True)
    if phase == "stock-ninja":
        write(build / "build" / "build.ninja", "# fixture\n")
    if phase == "stock-meson":
        write(build / "build" / "meson-logs" / "meson-log.txt",
              "Authorization: Bearer PRIVATE_FIXTURE\nerror on shader.c line 5\n"
              "download https://hidden-user:HIDDEN_PASSWORD@example.invalid/a?token=PRIVATE_QUERY\n"
              "download https://example.invalid/fixed-public-path\n"
              "GITHUB_TOKEN=ANOTHER_PRIVATE_FIXTURE\n"
              "git credential ghp_xxxxxxxxxxx\n")
    with (work / "panvk.log").open("w", encoding="utf8") as log:
        p = subprocess.run(["bash", str(root / "tools" / "mk-panvk.sh")], stdout=log,
                           stderr=subprocess.STDOUT, env=dict(os.environ, P12751_DUAL="0",
                           PANVK_TEST_CURL_RC="0" if phase == "mesa-integrity" else "22"), timeout=20)
    markers = [line for line in (work / "panvk.log").read_text().splitlines() if line.startswith("[panvk] ")]
    assert p.returncode == rc, (phase, p.returncode, markers)
    assert not list(build.glob("*.part.*")), "partial downloads must not remain"
    if phase in ("mesa-download", "mesa-integrity"):
        assert not list(build.glob("*.tar.xz"))
    subprocess.run([sys.executable, str(COLLECT), "--work", str(work), "--status", str(rc)], check=True)
    out = work / "panvk-build-evidence"
    status = json.loads((out / "status.json").read_text())
    assert (status["phase"], status["exit_status"]) == (phase, rc), status
    if phase == "stock-meson":
        saved = (out / "meson-log.txt").read_text()
        assert "error on shader.c line 5" in saved and "<url omitted>" in saved
        for hidden in ("PRIVATE_FIXTURE", "HIDDEN_PASSWORD", "PRIVATE_QUERY", "ghp_xxxxxxxxxxx"):
            assert hidden not in saved
        cfg = (out / "meson-setup.log").read_text()
        assert "meson fixture stdout" in cfg and "meson fixture stderr" in cfg
    if phase == "stock-ninja":
        ninja = (out / "ninja-ios.log").read_text()
        assert "ninja fixture stdout" in ninja and "ninja fixture stderr" in ninja


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: test-p1596-panvk-build-diagnostics.py path/to/mk-panvk.sh")
    script = Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="p1596-panvk-test-") as d:
        temp = Path(d)
        for phase, rc in (("mesa-download", 22), ("mesa-integrity", 1), ("stock-meson", 37), ("stock-ninja", 42)):
            build_case(temp, script, phase, rc)
        missing = temp / "missing-all"
        missing.mkdir()
        subprocess.run([sys.executable, str(COLLECT), "--work", str(missing), "--status", "127"], check=True)
        status = json.loads((missing / "panvk-build-evidence/status.json").read_text())
        assert (status["phase"], status["exit_status"]) == ("unknown", 127)
        assert set(status["logs"].values()) == {"missing"}
    print("PASS PanVK wrapper: download/integrity/meson/ninja failure phases, original status, safe logs, missing-path fallback")


if __name__ == "__main__":
    main()
