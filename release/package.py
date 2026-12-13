"""Package a verified Native clients run. Keep all signing keys outside the checkout."""

import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import tomllib
import zipfile

ROOT = Path(__file__).resolve().parents[1]
KEYS = Path.home() / ".local/share/camber/signing"
TOOLS = Path(os.environ["ANDROID_HOME"]) / "build-tools/37.0.0"
RELEASES = "https://github.com/vikas-kukreti/camber-app/releases"
CERT = "07b7ffdb6215e5d4b91937af2758c0249b180453da33cf16c47d381911c46853"


def run(*args, data=None):
    return subprocess.check_output(args, input=data)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def encode(data):
    return base64.b64encode(data).decode("ascii")


def sha(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def sign_android(ci, apk, version, build):
    source = ci / "android-release-unsigned/app-release-unsigned.apk"
    with tempfile.TemporaryDirectory() as scratch:
        aligned = Path(scratch) / "aligned.apk"
        run(TOOLS / "zipalign", "-f", "-P", "16", "4", source, aligned)
        run(TOOLS / "apksigner", "sign", "--ks-type", "PKCS12", "--ks", KEYS / "android-release.p12",
            "--ks-key-alias", "camber", "--ks-pass", f"file:{KEYS}/android-release.pass",
            "--v4-signing-enabled", "false", "--out", apk, aligned)
    run(TOOLS / "zipalign", "-c", "-P", "16", "4", apk)
    certs = run(TOOLS / "apksigner", "verify", "--print-certs", apk).decode()
    require(f"certificate SHA-256 digest: {CERT}" in certs, "APK signer changed")
    details = run(TOOLS / "aapt2", "dump", "badging", apk).decode()
    require(f"name='app.focuscore.planner' versionCode='{build}' versionName='{version}'" in details
            and "application-debuggable" not in details, "Wrong Android build")
    with zipfile.ZipFile(apk) as archive:
        for abi in ("arm64-v8a", "x86_64"):
            archive.getinfo(f"lib/{abi}/libplanner_engine.so")
    print(details.splitlines()[0])


def ios(source, dest, version, build):
    with zipfile.ZipFile(source) as archive:
        for bundle in ("Camber.app/", "Camber.app/PlugIns/LiveTimer.appex/"):
            info = plistlib.loads(archive.read(bundle + "Info.plist"))
            require(info["CFBundleShortVersionString"] == version and info["CFBundleVersion"] == str(build),
                    f"Wrong version in {source}")
            with archive.open(bundle + info["CFBundleExecutable"]) as binary:
                require(struct.unpack("<II", binary.read(8)) == (0xfeedfacf, 0x0100000c), "Expected arm64")
    shutil.copyfile(source, dest)


def feeds(out, dmg, exe, apk, version, build):
    sparkle = KEYS / "sparkle.pem"
    updates = KEYS / "updates.pem"
    ed_key = run("openssl", "pkey", "-in", sparkle, "-pubout", "-outform", "DER")
    ec_key = run("openssl", "pkey", "-in", updates, "-pubout", "-outform", "DER")
    require(encode(ed_key[-32:]) in (ROOT / "clients/apple/project.yml").read_text(), "Wrong Sparkle key")
    for file in ("windows/Updates.cs", "apple/App/PreviewUpdates.swift",
                 "android/app/src/main/java/app/focuscore/planner/Updates.kt"):
        require(encode(ec_key) in (ROOT / "clients" / file).read_text(), f"Wrong update key for {file}")

    signature = run("openssl", "pkeyutl", "-sign", "-rawin", "-inkey", sparkle, "-in", dmg)
    (out / "appcast.xml").write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Camber</title>
    <item>
      <title>Camber {version}</title>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="{RELEASES}/download/v{version}/{dmg.name}" length="{dmg.stat().st_size}"
                 type="application/octet-stream" sparkle:edSignature="{encode(signature)}"/>
    </item>
  </channel>
</rss>
""")
    payload = json.dumps(dict(version=version, build=build, windows=sha(exe),
                              windowsBytes=exe.stat().st_size, android=sha(apk))).encode()
    signature = run("openssl", "dgst", "-sha256", "-sign", updates, data=payload)
    envelope = dict(payload=encode(payload), signature=encode(signature))
    (out / "updates.json").write_text(json.dumps(envelope) + "\n")


def package(ci, out):
    version = tomllib.loads((ROOT / "engine/Cargo.toml").read_text())["package"]["version"]
    require(re.fullmatch(r"\d+\.\d+\.\d+", version), "Expected a stable version")
    project = (ROOT / "clients/apple/project.yml").read_text()
    build = int(re.search(r"CURRENT_PROJECT_VERSION: (\d+)", project)[1])
    out.mkdir()
    dmg = out / "Camber-macOS-arm64.dmg"
    exe = out / "Camber-windows-x64.exe"
    apk = out / "Camber-android.apk"
    shutil.copyfile(ci / "desktop-macos" / dmg.name, dmg)
    shutil.copyfile(ci / "desktop-windows" / exe.name, exe)
    with dmg.open("rb") as disk, exe.open("rb") as setup:
        disk.seek(-512, 2)
        require(disk.read(4) == b"koly" and setup.read(2) == b"MZ", "Invalid desktop package")
    ios(ci / "ios-unsigned/Camber.zip", out / "Camber-iOS-unsigned.zip", version, build)
    ios(ci / "ios-simulator/Camber.zip", out / "Camber-iOS-simulator-arm64.zip", version, build)
    relay = ci / "relay-linux/relay"
    relay.chmod(0o755)
    with tarfile.open(out / "camber-relay-linux-x64.tar.gz", "w:gz") as archive:
        archive.add(relay, arcname="relay")
    sign_android(ci, apk, version, build)
    feeds(out, dmg, exe, apk, version, build)
    sums = "".join(f"{sha(path)}  {path.name}\n" for path in sorted(out.iterdir()))
    (out / "SHA256SUMS").write_text(sums)
    print(sums)


if __name__ == "__main__":
    package(Path(sys.argv[1]), Path(sys.argv[2]))
