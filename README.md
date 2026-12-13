# ![FocusCore — One day. One task at a time.](assets/banner.svg)

Plan your day, start a Pomodoro from any task, and pick up the same timer on
another device. Your plan works offline. Sync is optional and self-hosted.

**Windows · macOS · Android · iOS** — native clients with a shared Rust engine.

This rebuild uses separate local storage and a new relay protocol. For the
previous app and its database, see `v0.3.16`.

## Daily flow

- **Today** shows overdue work, chronological time slots, flexible tasks, and completed items.
- **Plan** selects another day. **Inbox** holds tasks without a date.
- Add a title and press Save for a 25-minute task. Change the minutes, pick an optional
  start time, or repeat daily, on weekdays, weekly, monthly, or yearly.
- Press play on a task. Expand for a quiet timer, or go back to the list without stopping.
  Finishing the planned duration checks off the task or advances the recurring occurrence.
  Stopping early leaves the task open. Choose a 0, 5 or 10 minute break in Settings.

## Pair devices

Local use needs no account. To sync, run a personal relay on a machine reachable
by the devices. Use the same server URL and token in each client's settings.
On Android, tap the connection status in the upper right.

```sh
cargo build --locked --release --manifest-path engine/Cargo.toml --features server --bin relay
export DAY_TOKEN="$(openssl rand -hex 32)"
export DAY_FILE="$HOME/planner-relay.json"
engine/target/release/relay
```

Save the generated `DAY_TOKEN` for pairing and reuse it when restarting the relay.
The relay listens on `127.0.0.1:5123` by default. Use an HTTPS reverse proxy for
remote access or set `DAY_BIND` to a private VPN address and port. The relay
itself speaks HTTP. Allow held POSTs to `/sync` for at least 240 seconds.
One file and token represent one private plan. Each client stores the token in
its local plan file.

The first connection imports the current local plan. Paired clients persist
offline edits and retry them in order. The relay acknowledges per-device sequence
numbers, checks task versions and session IDs, and sends the winning plan to
connected clients. Concurrent conflicting actions may be rejected. A timer is a
deadline, not a stream of ticks: clients sleep until a change or phase boundary.
The relay saves on changes, and also handles expired phases on the next connection.

- Windows runs in the tray after closing the window. Quit from the tray menu.
- macOS has a menu bar timer and quick starts.
- Android uses a foreground countdown with native actions, a Today widget and
  optional **Listen for sessions in the background**. This opt-in keeps a
  notification present to receive remote starts when the app is not visible.
  Android 14+ can allow dismissal, and Doze or force-stop can delay updates.
- iOS uses ActivityKit, WidgetKit and local phase alerts. Live sync runs while
  the process is active. Starting or changing a Live Activity remotely while
  suspended requires an APNs integration, which is not included.

## Build

Download builds from a successful [Native clients run](https://github.com/vikas-kukreti/focuscore/actions/workflows/native.yml)
on `main`. Each push builds the following GitHub Actions artifacts:

| Artifact | Contents |
| --- | --- |
| `android-debug` | Debug APK for ARM64 and x86-64 |
| `desktop-windows` | Windows x64 app and engine; requires the .NET 11 Desktop Runtime |
| `desktop-macos` | Ad-hoc signed macOS app in a ZIP |
| `ios-simulator` | App and Live Activity extension for the iOS Simulator |
| `ios-unsigned` | Device build for signing with an Apple development team |
| `relay-linux` | Linux sync server |

### Build locally

Use stable Rust with Cargo and run these commands from the repository root.

**Android** (API 26+, ARM64 or x86-64): set `ANDROID_HOME`, use JDK 25,
install `platforms;android-37.1`, `build-tools;37.0.0` and `ndk;28.2.13676358`.

```sh
rustup target add aarch64-linux-android x86_64-linux-android
bash clients/android/native.sh
cargo build --locked --manifest-path engine/Cargo.toml --features android-test
cd clients/android
./gradlew testDebugUnitTest assembleDebug
```

**Windows**: use .NET 11 Desktop SDK and the MSVC Rust toolchain. Keep the native
`planner_engine.dll` alongside the published desktop executable.

```powershell
cargo build --locked --release --manifest-path engine/Cargo.toml
dotnet publish clients/windows -c Release -o build
```

**Apple**: use Xcode and XcodeGen (`brew install xcodegen`). Select `macosx`,
`iphonesimulator`, or `iphoneos`. For a physical phone, set a signing team for
the app and LiveTimer extension in the generated Xcode project.

```sh
bash clients/apple/build.sh macosx
bash clients/apple/build.sh iphonesimulator
```

**Engine tests** (two-device integration test uses Linux):

```sh
cd engine
cargo test --locked --all-features
cargo build --locked --features server
python3 tests/devices.py
```

## Rebranding

Edit the name, tagline and colors in [`brand/brand.json`](brand/brand.json).
To change the symbol, edit [`brand/mark.svg`](brand/mark.svg). Keep its 100×100
view box and two filled paths (`ring` and `core`), with transforms baked in.
From the repository root, using Python 3.11+ in a virtual environment:

```sh
python -m pip install -r brand/requirements.txt
python brand/generate.py
```

Review and commit the generated assets and platform settings with the source
changes. Regular builds use these files directly. Leave `app.focuscore.planner`,
the storage paths and `planner_engine` unchanged during a rename so app updates
keep existing plans, pairing and native bindings.
