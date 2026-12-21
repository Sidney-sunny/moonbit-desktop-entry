"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
options = arguments.parse_args()
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def process(*args, cwd=ROOT, data=b"", fail=False, errors=()):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if (result.returncode == 0) == fail:
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    if errors:
        assert result.returncode == 1, result.returncode
    for message in errors:
        assert message.encode("utf-8") in result.stderr, result.stderr
    return result.stdout


def run(*args, **options):
    return process(*CLI, *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")


from xdg.DesktopEntry import DesktopEntry


path = ROOT / "examples/studio.desktop"
reference = DesktopEntry(str(path))
reference.validate()
link = ROOT / "examples/spec.desktop"
directory = ROOT / "examples/graphics.directory"
assert run("check", path, link, directory).strip() == "OK"
for fixture in [link, directory]:
    entry = DesktopEntry(str(fixture))
    if fixture == link:
        # PyXDG 0.28 validate() incorrectly requires Type=URL for the URL key.
        assert entry.getType() == "Link"
        assert entry.getURL() == "https://specifications.freedesktop.org/desktop-entry/latest-single/"
    else:
        entry.validate()
    summary = json.loads(run("show", fixture, "--locale", "zh_CN"))
    assert summary["entry_type"] == entry.getType()
    assert summary["name"] == entry.content["Desktop Entry"]["Name[zh_CN]"]
    assert summary["icon"] == entry.getIcon()
    if fixture == link:
        assert summary["url"] == entry.getURL()
    assert run("preview", fixture, fail=True) == ""
for desktop in ["GNOME", "KDE", "XFCE"]:
    summary = json.loads(run("show", path, "--desktop", desktop))
    assert summary["entry_type"] == reference.getType()
    assert summary["actions"] == reference.getActions()
    assert summary["visibility"]["visible"] == (desktop in reference.getOnlyShowIn())
    assert summary["name"] == reference.content["Desktop Entry"]["Name"]
menu = json.loads(run("show", path, "--desktop", "XFCE:KDE:GNOME"))["visibility"]
assert menu == dict(visible=True, reason="OnlyShowIn", matched_desktop="KDE",
                    only_show_in=["GNOME", "KDE"], not_show_in=[])
names = ["my file.svg", "图纸 2.svg", "%c"]
argv = json.loads(run("preview", path, "--locale", "zh_CN.UTF-8", "--", *names))
localized = reference.content["Desktop Entry"]["Name[zh_CN]"]
assert argv == ["sketch", "--icon", reference.getIcon(), "--title", localized, *names]
assert json.loads(run("preview", path, "--action", "New")) == ["sketch", "--new"]
assert json.loads(run("preview", path, "--", "--locale", "--"))[-2:] == ["--locale", "--"]
for command, flags in [
    ("show", ["--locale", "fr", "--locale", "de"]),
    ("show", ["--desktop", "GNOME", "--desktop", "KDE"]),
    ("show", ["--action", "New"]),
    ("show", ["--locale", "fr_"]),
    ("preview", ["--locale", "--"]),
    ("preview", ["--action", "New", "--action", "New"]),
    ("preview", ["--desktop", "GNOME"]),
    ("preview", ["--locale"]),
    ("unset", ["Comment", "--desktop", "XFCE"]),
]:
    assert run(command, path, *flags, fail=True) == ""
with tempfile.TemporaryDirectory(prefix="entry-") as temp:
    path2 = Path(temp) / "localized.desktop"
    original = path.read_bytes().decode("utf-8")
    update = run("set", path, "Name", "Studio de dessin", "--locale", "fr")
    path2.write_bytes(update.encode())
    french = DesktopEntry(str(path2))
    french.validate()
    assert french.content["Desktop Entry"]["Name[fr]"] == "Studio de dessin"
    report = json.loads(run("translations", path2, "fr_CA.UTF-8"))
    assert report[0] == dict(group="Desktop Entry",key="Name",selected="Name[fr]",exact=False,value="Studio de dessin")
    assert report[-1]["group"] == "Desktop Action New" and report[-1]["selected"] == "Name"
    assert run("unset", path2, "Name", "--locale", "fr") == original
    action = run("set", path2, "Name", "Nouveau", "--action", "New", "--locale", "fr_CA")
    path2.write_bytes(action.encode())
    localized = DesktopEntry(str(path2))
    localized.validate()
    assert localized.content["Desktop Action New"]["Name[fr_CA]"] == "Nouveau"
    assert json.loads(run("translations", path2, "fr_CA"))[-1]["exact"]
    assert json.loads(run("preview", path2, "--locale", "fr_CA"))[-1] == "Studio de dessin"
    icon = run("set", path2, "Icon", "studio-fr", "--locale", "fr")
    path2.write_bytes(icon.encode())
    expected_icon = DesktopEntry(str(path2)).content["Desktop Entry"]["Icon[fr]"]
    assert json.loads(run("preview", path2, "--locale", "fr_CA"))[1:3] == ["--icon", expected_icon]
    assert run("unset", path2, "Icon", "--locale", "fr") == action
    assert run("set", path, "Name", "二号", "--locale", "zh_CN") == original.replace("绘图工作室","二号")
    for params in [("unset",path,"Name"), ("set",path,"Exec","other"),
                   ("unset",path,"Comment"), ("set",path,"Name","X","--locale","fr","--locale","de"),
                   ("set",path,"Name","X","--action","Missing")]:
        assert run(*params, fail=True) == ""
    assert path.read_bytes() == original.encode()
    bad = Path(temp) / "bad.desktop"
    for value in ["app %U %f", "app %Z", "app | x", "app \"unclosed"]:
        bad.write_text(f"[Desktop Entry]\nName=App\nType=Application\nExec={value}\n", encoding="utf-8")
        assert run("check", bad, fail=True) == ""
    assert run("check", path).strip() == "OK"
    assert run("check", path, path2).strip() == "OK"
    assert run("check", fail=True) == ""
    missing = Path(temp) / "missing.desktop"
    broken = Path(temp) / "broken name.desktop"
    broken.write_text("[Desktop Entry]\nType=Link\nName=Site\n", encoding="utf-8")
    assert run("check", bad, path, missing, broken, fail=True,
               errors=(str(bad), "unterminated quoted argument", str(missing),
                       str(broken), "missing URL")) == ""
    reports = json.loads(run("check", "--json", path, link, directory))
    assert reports == [dict(path=str(p), ok=True, errors=[]) for p in (path, link, directory)]
    bad.write_bytes(b"[Desktop Entry]\r\nName=Bad\r\nType=Application\r\n"
                    b"Actions=New;Gone;\r\nExec=demo %Z\r\n[Desktop Action New]\r\nName=New")
    inputs = (bad, path, missing, broken)
    report = json.loads(run("check", "--json", *inputs, fail=True))
    assert [item["path"] for item in report] == list(map(str, inputs))
    assert [item["ok"] for item in report] == [False, True, False, False]
    assert report[0]["errors"] == [
        dict(line=4, group="Desktop Entry", key="Actions", message="missing action group for Gone"),
        dict(line=5, group="Desktop Entry", key="Exec", message="unsupported Exec code %Z"),
        dict(line=6, group="Desktop Action New", key="Exec", message="missing Exec"),
    ]
    assert report[2]["errors"][0]["message"]
    assert report[3]["errors"] == [
        dict(line=1, group="Desktop Entry", key="URL", message="missing URL")
    ]
    assert run("check", "--json", fail=True) == ""
    assert run("check", bad, fail=True, errors=(
        "line 4: [Desktop Entry] Actions:", "line 5: [Desktop Entry] Exec:",
        "line 6: [Desktop Action New] Exec: missing Exec")) == ""
print("PASS: Batch checks, PyXDG comparisons, metadata edits and previews passed.")
