"""Check the moon package archive and run the README as an external module."""

import re
import subprocess
import tempfile
import zipfile
from collections import Counter
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MODULE = "Sidney-sunny/desktop_entry"


def expected_files():
    paths = {"LICENSE", "README.md", "moon.mod"}
    for directory in (".", "cmd/main", "cmd/desktop-entry", "internal/cli"):
        package = ROOT / directory
        paths.add((package / "moon.pkg").relative_to(ROOT).as_posix())
        for pattern in ("*.mbt", "*.mbti"):
            paths.update(p.relative_to(ROOT).as_posix() for p in package.glob(pattern))
    for pattern in ("examples/*.desktop", "examples/*.directory", "tests/verify_*.py"):
        paths.update(p.relative_to(ROOT).as_posix() for p in ROOT.glob(pattern))
    return paths


def check_package(work):
    manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    (version,) = re.findall(r'^version = "(\d+\.\d+\.\d+)"$', manifest, re.MULTILINE)
    if f'name = "{MODULE}"' not in manifest or 'license = "Apache-2.0"' not in manifest:
        raise ValueError("Unexpected module or license")
    archive = ROOT / "_build/publish" / f"{MODULE.replace('/', '-')}-{version}.zip"
    expected = expected_files()
    with zipfile.ZipFile(archive) as package:
        names = package.namelist()
        duplicates = [name for name, n in Counter(names).items() if n > 1]
        if duplicates:
            raise ValueError(f"Found duplicate package paths: {duplicates}")
        if set(names) != expected:
            raise ValueError(f"Unexpected or missing files: {set(names) ^ expected}")
        if (ROOT / ".git").exists():
            tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT)
            untracked = expected.difference(tracked.decode().split("\0"))
            if untracked:
                raise ValueError(f"Untracked files in package: {untracked}")
        for name in names:
            if package.read(name) != (ROOT / name).read_bytes():
                raise ValueError(f"Package differs from source: {name}")
        package.extractall(work / "package")
    print(f"PASS: {archive.name}, {len(names)} files identical to source.", flush=True)
    return version


def check_examples(work, version):
    readme = (work / "package/README.md").read_text(encoding="utf-8")
    if f"moon install {MODULE}/cmd/desktop-entry@{version}" not in readme or (
        f"moon add {MODULE}@{version}" not in readme
    ):
        raise ValueError("README install commands must match moon.mod")
    (imports,) = re.findall(r"^```moon\.pkg\n(.*?)^```$", readme, re.MULTILINE | re.DOTALL)
    examples = re.findall(r"^```mbt\n(.*?)^```$", readme, re.MULTILINE | re.DOTALL)
    if len(examples) != 2 or not all('test "' in block for block in examples):
        raise ValueError("Expected both README tests")
    # Resolve the package from the extracted archive, even before publication.
    (work / "moon.work").write_text('members = ["./package", "./consumer"]\n', encoding="utf-8")
    consumer = work / "consumer"
    consumer.mkdir()
    (consumer / "moon.mod").write_text(
        'name = "sample/consumer"\nversion = "0.1.0"\n'
        f'import {{ "{MODULE}@{version}", }}\n',
        encoding="utf-8",
    )
    (consumer / "moon.pkg").write_text(imports, encoding="utf-8")
    (consumer / "usage_test.mbt").write_text("\n".join(examples), encoding="utf-8")
    subprocess.run(
        ["moon", "test", "--target", "all", "--deny-warn", "-p", "sample/consumer"],
        cwd=work,
        check=True,
    )


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        workspace = Path(folder)
        check_examples(workspace, check_package(workspace))
