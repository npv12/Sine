#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

import argparse
import hashlib
import html
import json
import shutil
import subprocess
import tempfile
import urllib.request
import zipfile
from pathlib import Path

BOOTLOADER = {
  "program.zip": "55cc14ebd141a32d746cfe93fc8ad9856eb0d553cc3727d3e408617e73d4ac4d",
  "profile.zip": "285b3d589cc979f11f01c9c77410b717694ccc4f32cc1cb08bd6d8909fb98e00",
}


def run(*args):
  return subprocess.check_output(args, text=True).strip()


def export_commit(repository, destination):
  commit = run("git", "-C", str(repository), "rev-parse", "HEAD")
  archive = destination.with_suffix(".tar")
  with archive.open("wb") as target:
    subprocess.run(
      ["git", "-C", str(repository), "archive", "--format=tar", commit],
      stdout=target,
      check=True,
    )
  destination.mkdir()
  subprocess.run(["/usr/bin/tar", "-xf", str(archive), "-C", str(destination)], check=True)
  for path in destination.rglob("*"):
    if path.is_symlink():
      raise ValueError(f"Symlinks in archived source are not supported: {path}")
  return commit


def build(args):
  installer_repository = Path(__file__).resolve().parent.parent.parent
  output = args.output.resolve()
  output.mkdir(parents=True, exist_ok=True)
  title = "Sine Reinstall" if args.kind == "sine" else "Nebula Update"
  identifier = f"io.github.npv12.zen.{args.kind}"
  with tempfile.TemporaryDirectory(prefix="zen-pkg-", dir=output) as work:
    work = Path(work)
    source = work / "source"
    commit = export_commit(args.source.resolve(), source)
    installer_source = work / "installer-source"
    installer_commit = export_commit(installer_repository, installer_source)
    scripts_source = installer_source / "scripts" / "macos"
    if Path(__file__).read_bytes() != (scripts_source / "build.py").read_bytes():
      raise ValueError("Commit the running builder before producing a package")
    scripts = work / "scripts"
    scripts.mkdir()
    payload = scripts / "payload"
    payload.mkdir()
    for name in ("installer.sh", "configure.jxa"):
      shutil.copy2(scripts_source / name, scripts / name)
    (scripts / "kind").write_text(args.kind + "\n")
    for phase in ("preinstall", "postinstall"):
      wrapper = scripts / phase
      wrapper.write_text(
        f'#!/bin/bash\nexec /bin/bash "$(dirname "$0")/installer.sh" {phase} "$@"\n'
      )
      wrapper.chmod(0o755)
    if args.kind == "sine":
      shutil.copy2(scripts_source / "THIRD_PARTY_NOTICES.txt", payload / "THIRD_PARTY_NOTICES.txt")
      shutil.copytree(source / "src", payload / "engine")
      shutil.copytree(source / "locales", payload / "engine" / "locales")
      engine = json.loads((source / "engine.json").read_text())
      if engine["bootloader"] != "0.1.4":
        raise ValueError("Update the pinned bootloader before packaging this engine")
      (payload / "engine" / "engine.json").write_text(
        json.dumps(engine["updates"][0], indent=2) + "\n"
      )
      for name, digest in BOOTLOADER.items():
        archive = work / name
        if args.bootloader_dir:
          shutil.copy2(args.bootloader_dir / name, archive)
        else:
          url = f"https://github.com/sineorg/bootloader/releases/download/v0.1.4/{name}"
          with urllib.request.urlopen(url, timeout=60) as response:
            archive.write_bytes(response.read())
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
          raise ValueError(f"Bootloader checksum mismatch: {name}")
        destination = payload / name.removesuffix(".zip")
        with zipfile.ZipFile(archive) as zipped:
          for member in zipped.infolist():
            relative = Path(member.filename)
            if relative.is_absolute() or ".." in relative.parts:
              raise ValueError(f"Unsafe archive member: {member.filename}")
          zipped.extractall(destination)
      scope = (
        "Reinstalls Sine and bootloader 0.1.4 in /Applications/Zen.app and the "
        "logged-in user's sole default Zen profile. Use again after Homebrew "
        "replaces Zen. Existing mods and settings are preserved. Sine engine "
        "automatic updates are disabled; use this fork's packages instead."
      )
      signing = (
        "Like the official Sine installer, this adds autoconfig files inside "
        "Zen.app. This invalidates Zen's resource seal. It does not re-sign Zen "
        "or disable macOS security checks. App changes run as its owner, not "
        "root. Zen must be owned by the logged-in user, as with Homebrew. "
        "After a Homebrew upgrade, launch Zen successfully once, then quit it "
        "before running this package."
      )
    else:
      theme = payload / "theme"
      theme.mkdir()
      for name in ("nebula", "js"):
        shutil.copytree(source / name, theme / name)
      for name in ("theme.json", "preferences.json", "userChrome.css", "userContent.css"):
        shutil.copy2(source / name, theme / name)
      managed_paths = []
      for path in sorted(theme.rglob("*")):
        if path.is_file():
          managed_paths.append("./" + str(path.relative_to(theme)))
      (scripts / "theme-files").write_text("\n".join(managed_paths) + "\n")
      scope = (
        "Updates an existing Sine-managed Nebula installation in the logged-in "
        "user's sole default Zen profile. Preserves nebula/config.css, custom "
        "userChrome.css, and custom userContent.css except Nebula's old content "
        "import. Other mods and preferences are preserved. Nebula is pointed "
        "at npv12/Zen-Nebula with its automatic updates disabled. Sets "
        "browser.tabs.allow_transparent_browser=false; browser sidebar glass "
        "remains transparent."
      )
      signing = "This package does not modify or re-sign Zen.app."
    shutil.copy2(source / "LICENSE", payload / "LICENSE")
    provenance = {
      "kind": args.kind,
      "version": args.version,
      "commit": commit,
      "installer_commit": installer_commit,
      "source": "git archive",
      "bootloader": "0.1.4" if args.kind == "sine" else None,
    }
    (payload / "source.json").write_text(json.dumps(provenance, indent=2) + "\n")
    checksums = []
    for path in sorted(payload.rglob("*")):
      if path.is_file():
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        checksums.append(f"{digest}  {path.relative_to(scripts)}")
    (scripts / "payload.sha256").write_text("\n".join(checksums) + "\n")
    resources = work / "resources"
    resources.mkdir()
    (resources / "readme.html").write_text(
      f"<html><body><h1>{title}</h1><p>{html.escape(scope)}</p>"
      "<p>Quit Zen before continuing. Install on the startup disk while logged "
      "into the account whose profile you want to update. Installation stops "
      "if more than one default profile is registered or its directories and "
      "backups are on different filesystems.</p>"
      f"<p>{html.escape(signing)}</p>"
      "<p>Profile backups: ~/Library/Application Support/ZenForkBackups. "
      "Managed preferences are appended to user.js. Backups include the previous "
      "user.js and source metadata. Startup caches are moved into the backup; "
      "Zen rebuilds them on its next launch.</p>"
      "<p>Unsigned and not notarized. Browser/runtime tests have not been run. "
      "See scripts/macos/README.md in npv12/Sine for recovery instructions.</p>"
      "</body></html>"
    )
    (resources / "conclusion.html").write_text(
      "<html><body><h1>Installation complete</h1><p>Open Zen normally. "
      "Do not re-enable upstream automatic updates for this patched component. "
      "Backups are in ~/Library/Application Support/ZenForkBackups.</p></body></html>"
    )
    component = work / "component.pkg"
    subprocess.run(
      [
        "/usr/bin/pkgbuild",
        "--nopayload",
        "--identifier",
        identifier,
        "--version",
        args.version,
        "--scripts",
        str(scripts),
        str(component),
      ],
      check=True,
    )
    distribution = work / "distribution.xml"
    distribution.write_text(
      '<?xml version="1.0" encoding="utf-8"?>\n'
      '<installer-gui-script minSpecVersion="2">'
      f"<title>{title}</title>"
      '<options customize="never" hostArchitectures="arm64,x86_64"/>'
      '<domains enable_anywhere="false" enable_currentUserHome="false" '
      'enable_localSystem="true"/>'
      '<readme file="readme.html"/><conclusion file="conclusion.html"/>'
      '<choices-outline><line choice="install"/></choices-outline>'
      f'<choice id="install" visible="false"><pkg-ref id="{identifier}"/></choice>'
      f'<pkg-ref id="{identifier}" version="{args.version}">component.pkg</pkg-ref>'
      "</installer-gui-script>\n"
    )
    package = output / f"{title.replace(' ', '-')}-{args.version}.pkg"
    subprocess.run(
      [
        "/usr/bin/productbuild",
        "--distribution",
        str(distribution),
        "--resources",
        str(resources),
        "--package-path",
        str(work),
        str(package),
      ],
      check=True,
    )
    digest = hashlib.sha256(package.read_bytes()).hexdigest()
    package.with_suffix(".pkg.sha256").write_text(f"{digest}  {package.name}\n")
    print(package)


if __name__ == "__main__":
  parser = argparse.ArgumentParser()
  parser.add_argument("kind", choices=("sine", "nebula"))
  parser.add_argument("--source", type=Path, required=True)
  parser.add_argument("--output", type=Path, required=True)
  parser.add_argument("--version", required=True)
  parser.add_argument("--bootloader-dir", type=Path)
  build(parser.parse_args())
