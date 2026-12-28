"""End-to-end audit checks shared by the Wasm and installed native CLIs."""

import json
import os
from pathlib import Path
import tempfile


def verify_audit(run, examples):
    studio, viewer = examples / "studio.desktop", examples / "viewer.desktop"
    flags = ["--locale", "zh_CN.UTF-8", "--locale", "fr_CA",
             "--desktop", "GNOME", "--desktop", "XFCE"]
    files = [examples / name for name in ("graphics.directory", "spec.desktop",
                                         "studio.desktop", "viewer.desktop")]
    checks = json.loads(run("check", "--recursive", "--json", examples))
    assert checks == [dict(path=str(p), ok=True, errors=[]) for p in files]
    data = json.loads(run("audit", "--json", "--recursive", *flags, examples))
    assert data["summary"] == dict(
        files=4, failed=0, invalid=0,
        locales={"zh_CN": dict(exact=9, total=9), "fr_CA": dict(exact=0, total=9)},
        desktops={"GNOME": dict(visible=4, hidden=0), "XFCE": dict(visible=3, hidden=1)},
    )
    assert [row["path"] for row in data["files"]] == list(map(str, files))
    for item in data["files"]:
        assert item["ok"] and not item["errors"]
        assert [d["desktop"] for d in item["desktops"]] == ["GNOME", "XFCE"]
        assert [row["locale"] for row in item["locales"]] == ["zh_CN", "fr_CA"]
        for row in item["locales"]:
            assert row["total"] == row["exact"] + len(row["gaps"])
            missing = json.loads(run("translations", item["path"], row["locale"], "--missing"))
            assert [(gap["group"], gap["selected"], gap["value"]) for gap in row["gaps"]] == [
                (field["group"], field["selected"], field["value"]) for field in missing
            ]
    assert data["files"][3]["locales"][1]["gaps"][0] == dict(
        group="Desktop Entry", target="Name[fr_CA]", selected="Name[fr]",
        line=4, reason="fallback", value="Visionneuse",
    )
    text = run("audit", *flags, "--require-visible", studio, viewer, fail=True)
    assert "FAIL  " + str(studio) in text and "OK  " + str(viewer) in text
    assert "Files 2 | Failed 1 | Invalid 0" in text
    assert "XFCE  hidden (no matching desktop)" in text
    assert "Name[fr_CA] <- Name[fr] (line 4, fallback)" in text
    assert "zh_CN  7/7 exact" in text
    run("audit", "--locale", "zh_CN", "--require-exact", "--require-visible",
        "--desktop", "Other:GNOME", "--recursive", examples)
    subset = json.loads(run("audit", "--json", "--locale", "fr", "--require-exact",
                            viewer, studio, fail=True))
    assert [row["ok"] for row in subset["files"]] == [True, False]
    assert subset["summary"]["locales"]["fr"] == dict(exact=4, total=7)
    assert subset["summary"]["desktops"] == {}
    for args in [[], ["--json"], ["--locale"], ["--desktop", "X::Y"],
                 ["--locale", "fr", "--locale", "fr.UTF-8"],
                 ["--desktop", "KDE", "--desktop", "KDE"],
                 ["--desktop", "KDE", "--require-exact"],
                 ["--locale", "fr", "--require-visible"],
                 ["--locale", "fr", "--json", "--json"],
                 ["--locale", "fr", "--recursive", "--recursive"]]:
        assert run("audit", studio, *args, fail=True) == ""
    assert run("audit", "--locale", "fr", fail=True) == ""
    assert run("check", "--locale", "fr", studio, fail=True) == ""
    with tempfile.TemporaryDirectory(prefix="entries-") as temp:
        root = Path(temp) / "nested"
        empty = Path(temp) / "empty"
        sub = root / "含 空格"
        sub.mkdir(parents=True)
        empty.mkdir()
        (empty / "readme.txt").write_bytes(b"ignore")
        bad = root / "a-broken.desktop"
        bad.write_bytes(b"[Desktop Entry]\nType=Link\nName=URL missing\n")
        (root / "skip.desktop.bak").write_bytes(b"ignore")
        good = sub / "tools.directory"
        good.write_bytes(b"[Desktop Entry]\nType=Directory\nName=Tools\nName[fr]=Outils\n")
        if os.name == "posix":
            (root / "loop").symlink_to(root, target_is_directory=True)
            (root / "duplicate.desktop").symlink_to(good)
            (root / "dangling.desktop").symlink_to(root / "missing")
            os.mkfifo(root / "unused.desktop")
            paths = [root / "unused.desktop", root / "loop", good]
            errors = json.loads(run("check", "--json", *paths, fail=True))
            assert [row["ok"] for row in errors] == [False, False, True]
            assert "regular file" in errors[0]["errors"][0]["message"]
            assert run("show", paths[0], fail=True, errors=("regular file",)) == ""
            # The final directory is still a symlink with trailing slashes or dots.
            loop = str(root / "loop")
            for path in [loop, loop + "/", loop + "/.", loop + "//././/", root / "duplicate.desktop"]:
                rows = json.loads(run("check", "--recursive", "--json", path, good, fail=True))
                assert [row["ok"] for row in rows] == [False, True]
                assert "regular file or directory" in rows[0]["errors"][0]["message"]
            assert run("check", root / "duplicate.desktop").strip() == "OK"
        broken = Path(temp) / "absent"
        inputs = [empty, root, broken, "-", "-", studio]
        stdin = b"[Desktop Entry]\nType=Directory\nName=Other\nName[fr]=\n"
        batch = json.loads(run("audit", "--json", "--locale", "fr", "--recursive", "--require-exact",
                               *inputs, data=stdin, fail=True))
        expected = [empty, bad, good, broken, "-", "-", studio]
        checked = json.loads(run("check", "--json", "--recursive", *inputs, data=stdin, fail=True))
        assert [item["path"] for item in checked] == list(map(str, expected))
        assert [item["path"] for item in batch["files"]] == list(map(str, expected))
        assert [item["ok"] for item in checked] == [False, False, True, False, True, False, True]
        assert batch["summary"] == dict(files=7, failed=6, invalid=4,
                                        locales={"fr": dict(exact=1, total=5)}, desktops={})
        for item, check in zip(batch["files"], checked):
            assert item["errors"] == check["errors"]
            if item["errors"]:
                assert not item["locales"] and not item["desktops"]
        assert "no .desktop" in checked[0]["errors"][0]["message"]
        assert checked[1]["errors"][0]["key"] == "URL"
        assert "only be read once" in checked[5]["errors"][0]["message"]
        assert batch["files"][4]["locales"][0]["gaps"][0]["reason"] == "blank"
        assert run("check", "--recursive", empty, fail=True, errors=("no .desktop",)) == ""
        (root / "--file").write_bytes(stdin)
        run("audit", "--locale", "fr", "--", "--file", cwd=root)
