"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"


def process(*args, cwd=ROOT, data=b"", fail=False):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if (result.returncode == 0) == fail:
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    return result.stdout


def run(*args, **options):
    return process("moonrun", BINARY, "--", *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit("Run moon build --target wasm first.")


from xdg.DesktopEntry import DesktopEntry


path = ROOT / "examples/studio.desktop"
reference = DesktopEntry(str(path))
reference.validate()
for desktop in ["GNOME", "KDE", "XFCE"]:
    summary = json.loads(run("show", path, "--desktop", desktop))
    assert summary["entry_type"] == reference.getType()
    assert summary["actions"] == reference.getActions()
    assert summary["visibility"]["visible"] == (desktop in reference.getOnlyShowIn())
    assert summary["name"] == reference.content["Desktop Entry"]["Name"]
names = ["my file.svg", "图纸 2.svg", "%c"]
argv = json.loads(run("preview", path, "--locale", "zh_CN.UTF-8", "--", *names))
localized = reference.content["Desktop Entry"]["Name[zh_CN]"]
assert argv == ["sketch", "--icon", reference.getIcon(), "--title", localized, *names]
assert json.loads(run("preview", path, "--action", "New")) == ["sketch", "--new"]
with tempfile.TemporaryDirectory(prefix="entry-") as temp:
    bad = Path(temp) / "bad.desktop"
    for value in ["app %U %f", "app %Z", "app | x", "app \"unclosed"]:
        bad.write_text(f"[Desktop Entry]\nName=App\nType=Application\nExec={value}\n", encoding="utf-8")
        assert run("check", bad, fail=True) == ""
print("PASS: PyXDG accepts the fixture, menu decisions and translated arguments agree.")
