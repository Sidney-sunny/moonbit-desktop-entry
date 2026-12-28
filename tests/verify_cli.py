"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import subprocess
import tempfile

from verify_audit import verify_audit

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
arguments.add_argument("--linux", action="store_true",
                       help="also compare with GLib and desktop-file-validate")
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
    # A crash must never satisfy a negative test.
    if result.returncode != (1 if fail else 0):
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    if fail:
        assert result.stdout or result.stderr, args
    if result.stdout and fail:
        assert not result.stderr, result.stderr
    for message in errors:
        assert message.encode("utf-8") in result.stderr, result.stderr
    return result.stdout


def run(*args, **options):
    return process(*CLI, *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")

if not __debug__:
    raise SystemExit("Run verification without Python -O so assertions are enabled.")


from xdg.DesktopEntry import DesktopEntry


def check_linux(*files):
    if not options.linux:
        return
    from gi.repository import GLib

    process("desktop-file-validate", *files)
    for source in files:
        keyfile = GLib.KeyFile()
        keyfile.load_from_file(str(source), GLib.KeyFileFlags.KEEP_TRANSLATIONS)
        for locale in ("zh_CN", "fr", "fr_CA", "de_DE"):
            fields = json.loads(run("translations", source, locale))
            for field in fields:
                value = keyfile.get_locale_string(field["group"], field["key"], locale)
                assert value == field["value"], (source, locale, field, value)


path = ROOT / "examples/studio.desktop"
reference = DesktopEntry(str(path))
reference.validate()
link = ROOT / "examples/spec.desktop"
directory = ROOT / "examples/graphics.directory"
viewer = ROOT / "examples/viewer.desktop"
usage = run("--help")
for name in ("check", "audit", "show", "translations", "preview", "set", "unset"):
    assert "  " + name + " " in usage
unknown = subprocess.run([*CLI, "no-such-command"], input=b"", capture_output=True,
                         timeout=15, check=False)
assert unknown.returncode == 2 and not unknown.stdout and b"MoonDesktopEntry" in unknown.stderr
assert run("check", path, link, directory, viewer).strip() == "OK"
check_linux(path, link, directory, viewer)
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
    fields = json.loads(run("translations", fixture, "zh_CN"))
    assert [field for field in fields if field["key"] == "Icon"] == [
        dict(group="Desktop Entry", key="Icon", selected="Icon", exact=False, value=entry.getIcon())
    ]
    assert json.loads(run("translations", fixture, "zh_CN", "--missing", "--require-exact")) == []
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
assert json.loads(run("preview", path, "--all", "--locale", "zh_CN", "--", *names)) == [argv]
assert json.loads(run("preview", viewer, "--locale", "fr_CA", "--all", "--", *names)) == [
    ["paper-viewer", "--title=Visionneuse", "--file=" + name] for name in names
]
urls = ["file:///my%20art.pdf", "https://example.org/?id=%F"]
assert json.loads(run("preview", viewer, "--all", "--action", "Open-URL", "--", *urls)) == [
    ["paper-viewer", "--url=" + url] for url in urls
]
assert json.loads(run("preview", viewer, "--all", "--", "--all"))[0][-1] == "--file=--all"
assert json.loads(run("translations", path, "zh_CN.UTF-8", "--missing", "--require-exact")) == []
assert json.loads(run("translations", viewer, "fr", "--require-exact", "--missing")) == []
for command, flags in [
    ("show", ["--desktop", "GNOME::KDE"]),
    ("show", ["--desktop", "GNOME;KDE"]),
    ("show", ["--desktop", "GNOME\u3000KDE"]),
    ("show", ["--locale", "fr", "--locale", "de"]),
    ("show", ["--desktop", "GNOME", "--desktop", "KDE"]),
    ("show", ["--action", "New"]),
    ("show", ["--locale", "fr_"]),
    ("preview", ["--locale", "--"]),
    ("preview", ["--action", "New", "--action", "New"]),
    ("preview", ["--desktop", "GNOME"]),
    ("preview", ["--locale"]),
    ("preview", ["--all", "--all"]),
    ("translations", ["fr", "--missing", "--missing"]),
    ("translations", ["fr", "--require-exact", "--require-exact"]),
    ("translations", ["fr", "--other"]),
    ("unset", ["Comment", "--desktop", "XFCE"]),
]:
    assert run(command, path, *flags, fail=True) == ""
# A pipeline must transmit the entry verbatim, even without a final newline.
original_bytes = path.read_bytes().replace(b"\n", b"\r\n").rstrip(b"\r\n")
updated = run("set", "-", "Name", "Nouveau", "--action", "New", "--locale", "fr_CA",
              data=original_bytes).encode()
assert updated == original_bytes + b"\r\nName[fr_CA]=Nouveau"
assert run("check", "-", viewer, data=updated).strip() == "OK"
assert json.loads(run("translations", "-", "fr_CA", data=updated))[-1]["exact"]
assert json.loads(run("show", "-", "--locale", "zh_CN", data=updated))["name"] == "绘图工作室"
assert run("unset", "-", "Name", "--action", "New", "--locale", "fr_CA",
           data=updated).encode() == original_bytes
assert json.loads(run("preview", "-", data=b"[Desktop Entry]\nType=Application\nName=Demo\nExec=app %k")) == ["app", ""]
assert run("check", "--json", "--json", path, fail=True) == ""
assert run("check", "--unknown", path, fail=True) == ""
assert run("check", "--", path).strip() == "OK"
mixed = json.loads(run("check", "--json", "-", "-", viewer, data=b"\xff", fail=True))
assert [item["ok"] for item in mixed] == [False, False, True]
assert "UTF-8" in mixed[0]["errors"][0]["message"]
assert "only be read once" in mixed[1]["errors"][0]["message"]
blank = b"[Desktop Entry]\nName=Folder\nType=Directory\nName[fr]=\n"
labels = json.loads(run("translations", "-", "fr", "--missing", "--require-exact",
                        data=blank, fail=True))
assert len(labels) == 1 and labels[0]["exact"] and labels[0]["value"] == ""
for space in ("\u3000", "\u00a0"):
    data = blank.replace(b"[fr]=\n", f"[fr]={space}\n".encode())
    result = json.loads(run("audit", "--json", "--locale", "fr", "--require-exact",
                            "-", data=data, fail=True))
    assert result["files"][0]["locales"][0]["gaps"][0]["reason"] == "blank"
    assert result["summary"]["locales"]["fr"] == {"exact": 0, "total": 1}
encoded = b"[Desktop Entry]\nType=Directory\nName=Folder\nName[fr.UTF-8]=Dossier  \n"
assert json.loads(run("translations", "-", "fr", "--require-exact", data=encoded)) == [
    dict(group="Desktop Entry", key="Name", selected="Name[fr.UTF-8]", exact=True, value="Dossier  ")
]
assert run("set", "-", "Name", "Outils", "--locale", "fr", data=encoded).encode() == (
    encoded.replace(b"Dossier  ", b"Outils")
)
# When only an action localizes its icon, the main icon remains shared.
localized_action = (b"[Desktop Entry]\nType=Application\nName=App\nName[fr]=Appli\n"
                    b"Icon=shared\nExec=app\nActions=New;\n[Desktop Action New]\n"
                    b"Name=New\nName[fr]=Nouveau\nIcon=canvas\nIcon[de]=leinwand\nExec=app --new\n")
action_gap = json.loads(run("translations", "-", "fr", "--missing", "--require-exact",
                            data=localized_action, fail=True))
assert action_gap == [dict(group="Desktop Action New", key="Icon", selected="Icon",
                           exact=False, value="canvas")]
assert json.loads(run("translations", "-", "fr", "--missing", "--require-exact",
                      data=localized_action + b"Icon[fr]=toile\n")) == []
blank_icon = json.loads(run("translations", "-", "fr", "--missing", "--require-exact",
                            data=localized_action + b"Icon[fr]=\n", fail=True))
assert blank_icon == [dict(group="Desktop Action New", key="Icon", selected="Icon[fr]",
                           exact=True, value="")]
with tempfile.TemporaryDirectory(prefix="entry-") as temp:
    # A preview must only render arguments, even for an installed executable.
    marker = Path(temp) / "unexpected-launch"
    sample = b"[Desktop Entry]\nType=Application\nName=Text\nExec=touch unexpected-launch %F\n"
    assert json.loads(run("preview", "-", "--", "%c", "--locale", cwd=temp, data=sample)) == [
        "touch", "unexpected-launch", "%c", "--locale"
    ]
    assert run("check", "-", cwd=temp, data=sample).strip() == "OK"
    assert run("set", "-", "Name", "New", cwd=temp, data=sample).encode() == sample.replace(b"Text", b"New")
    assert not marker.exists()
    literal = Path(temp) / "--json"
    literal.write_bytes(original_bytes)
    assert run("check", "--", "--json", cwd=temp).strip() == "OK"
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
    assert json.loads(run("translations", path2, "fr_CA", "--require-exact", fail=True)) == report
    assert run("unset", path2, "Name", "--locale", "fr") == original
    action = run("set", path2, "Name", "Nouveau", "--action", "New", "--locale", "fr_CA")
    path2.write_bytes(action.encode())
    localized = DesktopEntry(str(path2))
    localized.validate()
    assert localized.content["Desktop Action New"]["Name[fr_CA]"] == "Nouveau"
    assert json.loads(run("translations", path2, "fr_CA"))[-1]["exact"]
    gaps = json.loads(run("translations", path2, "fr_CA", "--missing", "--require-exact", fail=True))
    assert gaps == [row for row in report if row["group"] == "Desktop Entry" and row["key"] != "Icon"]
    assert json.loads(run("translations", path2, "fr_CA", "--missing")) == gaps
    assert run("unset", path2, "Name", "--action", "New", "--locale", "fr_CA") == update
    check_linux(path2)
    assert json.loads(run("preview", path2, "--locale", "fr_CA"))[-1] == "Studio de dessin"
    icon = run("set", path2, "Icon", "studio-fr", "--locale", "fr")
    path2.write_bytes(icon.encode())
    expected_icon = DesktopEntry(str(path2)).content["Desktop Entry"]["Icon[fr]"]
    assert json.loads(run("preview", path2, "--locale", "fr_CA"))[1:3] == ["--icon", expected_icon]
    assert json.loads(run("show", path2, "--locale", "fr_CA"))["icon"] == expected_icon
    icon_gap = dict(group="Desktop Entry", key="Icon", selected="Icon[fr]", exact=False,
                    value=expected_icon)
    assert json.loads(run("translations", path2, "fr_CA", "--missing")) == gaps + [icon_gap]
    assert run("unset", path2, "Icon", "--locale", "fr") == action
    base_icon = run("set", path2, "Icon", "document-new", "--action", "New")
    action_icon = run("set", "-", "Icon", "canvas-ca", "--action", "New", "--locale", "fr_CA",
                      data=base_icon.encode())
    path2.write_bytes(action_icon.encode())
    icons = [row for row in json.loads(run("translations", path2, "fr_CA.UTF-8")) if row["key"] == "Icon"]
    assert icons == [icon_gap, dict(group="Desktop Action New", key="Icon", selected="Icon[fr_CA]",
                                  exact=True, value="canvas-ca")]
    assert json.loads(run("translations", path2, "fr_CA", "--missing")) == gaps + [icon_gap]
    assert run("unset", path2, "Icon", "--locale", "fr_CA", "--action", "New") == base_icon
    check_linux(path2)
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
verify_audit(run, ROOT / "examples")
print("PASS: Batch checks, audits, recursive discovery, PyXDG, translation gaps, edits and launch previews.")
if options.linux:
    print("PASS: desktop-file-validate and GLib locale comparisons.")
