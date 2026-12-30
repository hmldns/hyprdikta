#!/usr/bin/env python3
"""Per-user setup. With DESTDIR, exercise packaging without touching the desktop."""

import gzip
import hashlib
import json
import os
import shutil
import subprocess as sp
import sys
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parents[1]
os.chdir(repo)
os.environ["PATH"] = str(Path.home() / ".cargo/bin") + os.pathsep + os.environ["PATH"]
staged = bool(os.environ.get("DESTDIR"))
home = Path(os.environ.get("DESTDIR") or Path.home()).resolve()
app = home / ".local/share/hyprdikta"
manifest = app / ".installed.json"
launcher = home / ".local/bin/hyprdikta"
units = home / ".config/systemd/user"
engine, widget = "hyprdikta.service", "hyprdikta-ui.service"
external = {
    launcher: "hyprdikta",
    units / engine: "scripts/" + engine,
    units / widget: "scripts/" + widget,
    home / ".local/share/applications/hyprdikta.desktop": "scripts/hyprdikta.desktop",
}


def run(*cmd):
    sp.run(cmd, check=True)


def system(*cmd):
    if not staged:
        run("systemctl", "--user", *cmd)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify():
    if not manifest.is_file() or app.is_symlink():
        sys.exit("No managed installation.")
    records = json.loads(manifest.read_text())
    for item in app.rglob("*"):
        if item.is_symlink() or (
            item.is_file()
            and item != manifest
            and str(item.relative_to(home)) not in records
        ):
            sys.exit(
                f"Unmanaged file under installation, move it before updating: {item}"
            )
    for name, expected in records.items():
        file = home / name
        if file.is_symlink() or not file.is_file() or digest(file) != expected:
            sys.exit(f"Missing or changed installed file: {file}")
    print("Verified", app)


def require(*commands):
    for exe in commands:
        if not shutil.which(exe):
            sys.exit("Missing dependency: " + exe)


def build():
    require("cargo", "git", "gzip", "sha256sum", "bash", "head")
    run("scripts/models")
    # Keep developer paths out of source locations embedded in release binaries.
    # Pass each flag as a TOML string so checkout names may include spaces.
    cargo_home = Path(os.environ.get("CARGO_HOME", Path.home() / ".cargo")).resolve()
    flags = [
        f"--remap-path-prefix={Path.home()}=/build/home",
        f"--remap-path-prefix={cargo_home}=/cargo",
        f"--remap-path-prefix={repo}=/src/hyprdikta",
    ]
    for action in ("build", "test"):
        run(
            "cargo", action, "--locked", "--release", "--target-dir", "target",
            "--config", "build.rustflags=" + json.dumps(flags, ensure_ascii=False),
        )


catalog = {p["id"]: p["languages"] for p in json.loads(Path("src/packs.json").read_text())}
default_pack = "en-ru-uk"


def list_languages():
    for pack, languages in catalog.items():
        names = ", ".join(f"{label} ({code})" for code, label in languages.items())
        installed = " [installed]" if (app / "models" / f"{pack}.tzf").is_file() else ""
        print(f"{pack:20} {names}{installed}")


def selected_packs(by_code):
    requested = set(os.environ.get("PACKS", "").split())
    if by_code:
        codes = os.environ.get("CODE", "").split()
        if not codes:
            sys.exit("Specify a language, e.g. make install-language CODE=de")
        for code in codes:
            # Catalog order prefers dedicated models for Bengali and Persian.
            pack = next((k for k, options in catalog.items() if code in options), None)
            if not pack:
                sys.exit(f"Unknown language {code!r}. Run make list-languages.")
            requested.add(pack)
    unknown = requested.difference(catalog)
    if unknown:
        sys.exit(f"Unknown packs {sorted(unknown)}. Run make list-languages.")
    installed = {f.stem for f in (app / "models").glob("*.tzf")}
    return requested | installed | {default_pack}


def stage_models(folder, packs):
    assets = Path("spikes/tinyasr/assets")
    folder.mkdir()
    for name in (f"{default_pack}.tzf", "silero_vad.onnx"):
        shutil.copy2(assets / name, folder / name)
    # Read exact Git objects from the same pinned revision as the library.
    # A partial clone fetches missing blobs on demand and caches them for updates.
    rev = Path("scripts/tinyasr.rev").read_text().strip()
    for pack in sorted(packs - {default_pack}):
        if pack not in catalog:
            sys.exit(f"Installed pack {pack!r} is absent from the current catalog.")
        print(f"Preparing {pack}.tzf", flush=True)
        with tempfile.TemporaryFile() as archive:
            sp.run(["git", "-C", "spikes/tinyasr/upstream", "-c", "fetch.fsckObjects=true",
                    "cat-file", "blob", f"{rev}:models/{pack}.tzf.gz"], check=True, stdout=archive)
            archive.seek(0)
            with gzip.GzipFile(fileobj=archive) as data, (folder / f"{pack}.tzf").open("wb") as out:
                shutil.copyfileobj(data, out)


def install(by_code=False):
    packs = selected_packs(by_code)
    require("pw-record", "hyprctl", "timeout", "qs", "sed", "cp", "mkdir")
    if not staged:
        require("systemctl")
    existing = manifest.is_file()
    if existing:
        verify()
    elif app.exists() or any(p.exists() or p.is_symlink() for p in external):
        sys.exit("Refusing to replace an unmanaged hyprdikta installation.")
    app.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=app.parent) as tmp:
        dest = Path(tmp) / "app"
        dest.mkdir()
        run("scripts/prepare-ui", dest / "ui")
        shutil.copy2("target/release/hyprdikta", dest / "engine")
        shutil.copy2("target/release/hyprdikta-type", dest / "hyprdikta-type")
        shutil.copy2("LICENSE", dest)
        shutil.copy2("spikes/tinyasr/upstream/LICENSE", dest / "TinyASR.LICENSE")
        stage_models(dest / "models", packs)
        records = {
            str((app / file.relative_to(dest)).relative_to(home)): digest(file)
            for file in dest.rglob("*")
            if file.is_file()
        }
        records.update(
            {
                str(path.relative_to(home)): digest(Path(source))
                for path, source in external.items()
            }
        )
        (dest / manifest.name).write_text(json.dumps(records, indent=2))
        if existing:
            system("stop", widget, engine)
            app.rename(Path(tmp) / "prior")
        dest.rename(app)
        for path, source in external.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, path)
    system("daemon-reload")
    verify()
    system("start", engine, widget)


def uninstall():
    verify()
    system("disable", "--now", widget)
    system("stop", engine)
    files = json.loads(manifest.read_text())
    for file in [*external, *(p for p in app.rglob("*") if p.is_file())]:
        if str(file.relative_to(home)) in files:
            file.unlink()
    manifest.unlink()
    for folder in [
        *sorted((p for p in app.rglob("*") if p.is_dir()), reverse=True),
        app,
    ]:
        if not any(folder.iterdir()):
            folder.rmdir()
    system("daemon-reload")
    print("Removed managed files. User settings retained.")


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["list-languages"]:
            list_languages()
        case ["install-language"]:
            install(by_code=True)
        case ["install"]:
            install()
        case ["build"]:
            build()
        case ["verify"]:
            verify()
        case ["uninstall"]:
            uninstall()
        case _:
            sys.exit("Use make help to list available targets.")
