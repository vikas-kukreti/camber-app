# Publishing a stable update

Increase the version in Cargo, XcodeGen, Gradle and the Windows project.
Increase the Apple build number and Android version code together. Use the
same package IDs, asset names and signing keys as the previous release.

After all Native clients jobs pass on `main`, check out that commit and download
its artifacts to a fresh directory. Use Python 3.11+, OpenSSL 3, the Android
SDK (`ANDROID_HOME`) and a JDK on `PATH`.

```sh
gh run download "$RUN_ID" --pattern '*' --dir .build/ci
python3 release/package.py .build/ci .build/packages
(cd .build/packages && sha256sum -c SHA256SUMS)
```

The release machine needs `android-release.p12`, `android-release.pass`,
`sparkle.pem` (Ed25519) and `updates.pem` (P-256) in
`~/.local/share/camber/signing/`. Keep a private backup of those files.
The package script checks the Android signing certificate and the public
keys embedded in the clients.

Attach every file in `packages` to a draft release tagged `vX.Y.Z` at
the tested commit. Verify the uploaded digests, then publish it as latest.
Sparkle reads `appcast.xml` and verifies the DMG. The other clients verify
the signed payload in `updates.json`. Both feeds point to versioned assets,
so a newer release can't change a download already in progress.
