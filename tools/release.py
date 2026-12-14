#!/usr/bin/env python3
"""Check and install the Beta or prepare a reviewable Stable patch."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import io
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

import package


ROOT = package.ROOT
BETA = "Open Session Panel Beta"
STABLE = "Open Session Panel"
DEFAULT_MODS = Path.home() / (
    ".local/share/Steam/steamapps/compatdata/1167630/pfx/drive_c/users/"
    "steamuser/Documents/Teardown/mods"
)
BACKUPS = Path.home() / "Misc/Backups/Teardown/OpenSessionPanel"
PROMOTED_PATHS = (
    "mod/main.lua", "mod/options.lua", "mod/scripts", "mod/ui", "tests",
    ":(exclude)tests/test_release.py",
)
VERSION = rb'(OSP\s*=\s*\{\s*version\s*=\s*")(\d+\.\d+\.\d+)(")'
IDENTITY = ((b"osp_beta", b"osp"), (BETA.encode(), STABLE.encode()), (b"OpenSessionPanelBeta", b"OpenSessionPanel"))


def git(root, *args, allowed=(0,)):
    # A caller such as a Git hook may export another worktree or index.
    env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    result = subprocess.run(
        ["git", "-c", "core.autocrlf=false", *args], cwd=root, env=env, capture_output=True,
    )
    if result.returncode not in allowed:
        raise ValueError(result.stderr.decode(errors="replace").strip() or f"git {args[0]} failed")
    return result


def check(root):
    subprocess.run([sys.executable, str(root / "tools/check.py")], cwd=root, check=True)


def verified_install_zip(dist, version):
    install = f"OpenSessionPanelBeta-{version}.zip"
    source = f"OpenSessionPanelBeta-{version}-source.zip"
    manifest = (dist / "SHA256SUMS").read_text().splitlines()
    if len(manifest) != 2:
        raise ValueError("SHA256SUMS must contain the two Beta packages")
    checksums = dict(reversed(line.split(maxsplit=1)) for line in manifest)
    if set(checksums) != {install, source}:
        raise ValueError("SHA256SUMS refers to the wrong packages")
    payload = (dist / install).read_bytes()
    if hashlib.sha256(payload).hexdigest() != checksums[install] or package.sha256(dist / source) != checksums[source]:
        raise ValueError("Package checksum mismatch")
    return payload


def zip_files(payload):
    files = {}
    names = set()
    with zipfile.ZipFile(io.BytesIO(payload)) as archive:
        for item in archive.infolist():
            name = PurePosixPath(item.filename)
            if (len(name.parts) < 2 or name.parts[0] != BETA or name.as_posix() != item.filename
                    or ".." in name.parts or "\\" in item.filename or ":" in item.filename
                    or name.name.casefold() == "id.txt" or item.external_attr >> 28 == 0xA):
                raise ValueError(f"Unexpected path in Beta ZIP: {item.filename}")
            relative = Path(*name.parts[1:])
            folded = relative.as_posix().casefold()
            if folded in names:
                raise ValueError(f"Duplicate path in Beta ZIP: {item.filename}")
            names.add(folded)
            files[relative] = archive.read(item)
    if not {Path(name) for name in ("main.lua", "options.lua", "info.txt", "LICENSE", "ADDITIONAL-PERMISSION")} <= files.keys():
        raise ValueError("Incomplete Beta ZIP")
    info = files[Path("info.txt")].decode("utf-8")
    if not re.search(r"(?m)^name\s*=\s*Open Session Panel Beta\s*$", info):
        raise ValueError("Package does not identify itself as the Beta")
    return files


def snapshot(directory):
    contents = {}
    for path in directory.rglob("*"):
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise ValueError(f"Unsupported entry in installation: {path}")
        contents[path.relative_to(directory)] = path.read_bytes() if path.is_file() else None
    return contents


def backup_installation(target, contents, backup_root):
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    folder = backup_root / f"{stamp}-antes-instalar-beta"
    folder.mkdir(parents=True)
    archive = folder / "before.tar.gz"
    with tarfile.open(archive, "w:gz") as tar:
        tar.add(target, arcname=BETA)
    with tarfile.open(archive) as tar:
        saved = {}
        for entry in tar.getmembers():
            if entry.name != BETA:
                path = Path(entry.name).relative_to(BETA)
                saved[path] = tar.extractfile(entry).read() if entry.isfile() else None
        if contents != saved:
            raise ValueError("Installation changed during backup")
    (folder / "SHA256SUMS").write_text(f"{package.sha256(archive)}  {archive.name}\n")
    print(f"Backup: {archive}", flush=True)


def workshop_id(data):
    if data is None:
        return None
    match = re.match(rb"\s*(\d+)(?:\r?\n|$)", data.strip())
    if not match:
        raise ValueError("Unrecognized Workshop ID")
    return int(match[1])


def verify_installation(target, expected):
    if snapshot(target) != expected:
        raise ValueError("Installed files differ from the staged copy")


def install_beta(payload, mods_dir, backup_root):
    files = zip_files(payload)
    mods = mods_dir.resolve(strict=True)
    target = mods / BETA
    stable = mods / STABLE
    if target.is_symlink() or (target.exists() and (not target.is_dir()
            or stable.exists() and os.path.samefile(target, stable))):
        raise ValueError("Unsafe Beta installation directory")
    lock = mods / ".osp-beta-install.lock"
    lock.mkdir()
    try:
        had_beta = target.exists()
        original = snapshot(target) if had_beta else {}
        stable_id = mods / STABLE / "id.txt"
        beta_id = workshop_id(original.get(Path("id.txt")))
        if beta_id is not None and stable_id.is_file() and beta_id == workshop_id(stable_id.read_bytes()):
            raise ValueError("Beta and Stable share a Workshop ID")
        with tempfile.TemporaryDirectory(prefix=".osp-beta-", dir=mods) as temporary:
            staged = Path(temporary) / "new"
            previous = Path(temporary) / "previous"
            if had_beta:
                backup_installation(target, original, backup_root)
                shutil.copytree(target, staged)
            else:
                staged.mkdir()
            staged_files = snapshot(staged)
            if staged_files != original:
                raise ValueError("Installation changed during staging")
            for relative, data in files.items():
                destination = staged / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                destination.write_bytes(data)
            expected = snapshot(staged)
            if (target.exists() != had_beta or target.is_symlink()
                    or had_beta and snapshot(target) != original):
                raise ValueError("Installation changed before replacement")
            try:
                if had_beta:
                    target.rename(previous)
                staged.rename(target)
                verify_installation(target, expected)
            except BaseException:
                if not staged.exists() and target.exists():
                    target.rename(staged)
                if previous.exists():
                    previous.rename(target)
                raise
        print(f"Beta: {target} ({len(files)} arquivos do pacote conferidos)")
    finally:
        lock.rmdir()


def resolve_commit(root, ref):
    return git(root, "rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}").stdout.decode().strip()


def is_ancestor(root, older, newer):
    return git(root, "merge-base", "--is-ancestor", older, newer, allowed=(0, 1)).returncode == 0


def extract_tree(root, commit, path):
    data = git(root, "archive", "--format=tar", commit).stdout
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        if any(not (member.isfile() or member.isdir()) for member in archive.getmembers()):
            raise ValueError("Promotion requires a tree of regular files and directories")
        archive.extractall(path, filter="data")


def stable_identity(data, isolation_test=False):
    if data is None:
        return None
    # The Lua test doubles compare fixed-length prefixes as well as their text.
    data = re.sub(
        rb"""(:sub\(1,)(\d+)(\)\s*==\s*['"])(savegame\.mod\.osp_beta\.[^'"]*)""",
        lambda m: m[1] + str(int(m[2]) - len(b"_beta")).encode() + m[3] + m[4]
        if int(m[2]) == len(m[4]) else m[0],
        data,
    )
    if isolation_test:
        # This fixture also plants a notice in the other edition's registry.
        data = data.replace(b"savegame.mod.osp.", b"savegame.mod.__other_osp__.")
    for beta, stable in IDENTITY:
        data = data.replace(beta, stable)
    if isolation_test:
        data = data.replace(b"savegame.mod.__other_osp__.", b"savegame.mod.osp_beta.")
        data = data.replace(b"stable notices are untouched", b"Beta notices are untouched")
    return data


def regular_bytes(root, relative):
    path = root / relative
    if path.is_symlink() or not path.resolve().is_relative_to(root) or (path.exists() and not path.is_file()):
        raise ValueError(f"Promotion requires regular files: {relative}")
    return path.read_bytes() if path.exists() else None


def merge_file(scratch, current, before, after):
    if current == before or current == after:
        return after, False
    if before == after:
        return current, False
    if any(data is None or b"\0" in data for data in (current, before, after)):
        return None, True
    sides = ["stable", "before", "after"]
    for name, data in zip(sides, (current, before, after)):
        (scratch / name).write_bytes(data)
    result = git(scratch, "merge-file", "-p", *sides, allowed=range(128))
    return result.stdout, result.returncode != 0


def version_tuple(value):
    if not re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", value):
        raise ValueError("Version must be MAJOR.MINOR.PATCH")
    return tuple(map(int, value.split(".")))


def prepare_patch(root, from_ref, to_ref, base_ref, version, output):
    start, end, base = (resolve_commit(root, ref) for ref in (from_ref, to_ref, base_ref))
    beta = resolve_commit(root, "refs/heads/beta")
    main = resolve_commit(root, "refs/heads/main")
    if start == end or not is_ancestor(root, start, end) or not is_ancestor(root, end, beta):
        raise ValueError("Choose a nonempty, forward interval from the Beta branch")
    if not is_ancestor(root, base, main):
        raise ValueError("Stable base must be a commit on main")
    requested_version = version_tuple(version)
    if output.exists() or output.is_symlink():
        raise ValueError(f"Patch already exists: {output}")
    changes = git(root, "diff", "--name-only", "--no-renames", "-z", start, end, "--", *PROMOTED_PATHS)
    files = [Path(os.fsdecode(name)) for name in changes.stdout.split(b"\0") if name]
    if not files:
        raise ValueError("No runtime, UI asset or test changes in the selected interval")

    with tempfile.TemporaryDirectory(prefix="osp-promote-") as temporary:
        scratch = Path(temporary).resolve()
        current, before, after = (scratch / name for name in ("candidate", "base-beta", "end-beta"))
        for commit, folder in ((base, current), (start, before), (end, after)):
            folder.mkdir()
            extract_tree(root, commit, folder)
        git(current, "init", "-q", "--template=")
        git(current, "add", "-f", "-A")
        base_tree = git(current, "write-tree").stdout.decode().strip()
        common = Path("mod/scripts/common.lua")
        old_version = re.search(VERSION, (current / common).read_bytes())
        if old_version is None or requested_version <= version_tuple(old_version[2].decode()):
            raise ValueError("Choose a version higher than the Stable base")
        conflicts = []
        for relative in files:
            old, new = (regular_bytes(folder, relative) for folder in (before, after))
            if relative.suffix == ".lua":
                isolation_test = relative == Path("tests/test_debug.lua")
                old, new = stable_identity(old, isolation_test), stable_identity(new, isolation_test)
                if relative == common:
                    if old is None or new is None:
                        raise ValueError("Promotion requires the product version in both Beta revisions")
                    old, new = (re.sub(VERSION, rb"\g<1>" + old_version[2] + rb"\g<3>", data) for data in (old, new))
            original = regular_bytes(current, relative)
            merged, conflict = merge_file(scratch, original, old, new)
            if conflict:
                conflicts.append(relative.as_posix())
            elif merged is None:
                (current / relative).unlink(missing_ok=True)
            elif merged != original:
                (current / relative).parent.mkdir(parents=True, exist_ok=True)
                (current / relative).write_bytes(merged)
        if conflicts:
            raise ValueError("Promotion conflicts: " + ", ".join(conflicts))
        # An older Stable base can already contain a localized Beta pause label.
        for name in ("strings.lua", "spanish.lua"):
            path = current / "mod/scripts" / name
            if path.is_file():
                content, changed = re.subn(rb'(pause_button\s*=\s*"[^"\n]*) Beta"', rb'\1"', path.read_bytes())
                if changed:
                    path.write_bytes(content)
        code, replacements = re.subn(VERSION, rb"\g<1>" + version.encode() + rb"\g<3>", (current / common).read_bytes())
        if replacements != 1:
            raise ValueError("Unexpected product version declaration")
        (current / common).write_bytes(code)
        for file in (current / "mod").rglob("*.lua"):
            if any(beta_name in file.read_bytes() for beta_name, _ in IDENTITY):
                raise ValueError(f"Beta identity in candidate: {file.relative_to(current)}")
        git(current, "add", "-f", "-A")
        patch = git(current, "diff", "--cached", "--binary", "--full-index", "--no-ext-diff", "--no-textconv", base_tree).stdout
        check(current)
        patch = (
            f"OSP Stable {version}\n\nBase-Commit: {base}\nBeta-From: {start}\nBeta-To: {end}\n\n".encode()
            + patch
        )
        candidate_patch = scratch / "promotion.patch"
        candidate_patch.write_bytes(patch)
        git(current, "read-tree", "--reset", "-u", base_tree)
        git(current, "apply", "--check", "--index", str(candidate_patch))
        with tempfile.TemporaryDirectory(prefix=".osp-patch-", dir=output.parent) as temporary_output:
            staged_patch = Path(temporary_output) / "release.patch"
            staged_patch.write_bytes(patch)
            os.link(staged_patch, output)
    print(f"Patch: {output}\nSHA256: {hashlib.sha256(patch).hexdigest()}\nBase: {base}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    beta = commands.add_parser("beta", help="Check, package and optionally install the Beta")
    beta.add_argument("--install", action="store_true")
    beta.add_argument("--mods-dir", type=Path, default=DEFAULT_MODS)
    promote = commands.add_parser("promote", help="Prepare and verify a patch for Stable")
    for flag in ("from", "to", "base", "version"):
        promote.add_argument(f"--{flag}", required=True)
    promote.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.command == "beta":
            if package.MOD_ARCHIVE_ROOT != BETA:
                raise ValueError("Use the Beta checkout for beta delivery")
            check(ROOT)
            subprocess.run([sys.executable, str(ROOT / "tools/package.py")], cwd=ROOT, check=True)
            payload = verified_install_zip(package.DIST, package.product_version())
            print("SHA256: pacotes Beta conferidos")
            if args.install:
                install_beta(payload, args.mods_dir, BACKUPS)
        else:
            prepare_patch(ROOT, getattr(args, "from"), args.to, args.base, args.version, args.output)
        return 0
    except (OSError, ValueError, subprocess.CalledProcessError, zipfile.BadZipFile, tarfile.TarError) as error:
        print(f"Entrega interrompida: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
