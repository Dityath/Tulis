# Development guide

[Documentation index](README.md) · [App guide](../README.md)

## Requirements

- macOS 14 or later; the app and native tests depend on AppKit.
- Swift 6 or later, provided by Command Line Tools or Xcode.
- Network access on the first build to resolve Swift package dependencies.
- Xcode with Icon Composer support in `actool` to compile `Support/AppIcon.icon`.
  The app can be bundled without it using the checked-in ICNS fallback.

`Package.swift` defines the targets and minimum platform; `Package.resolved` pins
resolved dependencies. Run the commands below from the repository root.

## Repository layout

| Path | Purpose |
| :--- | :--- |
| `Sources/Tulis/` | SwiftUI document app, AppKit editor, presentation, commands, and Undo |
| `Sources/TulisCore/` | Markdown analysis, projection, edits, tables, assets, and encoding |
| `Tests/TulisTests/` | Native editor regression tests and performance harness |
| `Tests/TulisCoreTests/` | Core behavior tests |
| `Tests/ScriptTests/` | Tests for `tulis` and `install.sh` |
| `Support/` | Bundle metadata, Icon Composer asset, ICNS, and PNG exports |
| `scripts/` | Build, test, performance, and icon helpers |
| `docs/` | Architecture, backlog, verification, and historical research |

## Build and package

```sh
swift build
scripts/bundle.sh
open build/Tulis.app
```

The bundle script defaults to release. It copies the executable, `Info.plist`,
icon resources, and the `tulis` command-line launcher (`scripts/tulis`) into
`build/Tulis.app`, then applies an ad-hoc signature.
It replaces the previous bundle at that path. It does not notarize, create an
installer, or publish a release.

For a debug bundle or an alternate SwiftPM build directory:

```sh
scripts/bundle.sh debug
scripts/bundle.sh release --scratch-path /path/to/build-cache
```

Additional arguments are forwarded to `swift build`; the final app remains in
`build/Tulis.app`. Fully quit the running app before opening a rebuilt bundle.
See the [icon guide](../Support/Icons/README.md) for asset regeneration.

To use the build daily, `scripts/install.sh [bin-dir]` runs the bundle script, copies
the app into `/Applications`, registers it with Launch Services, and links
`tulis` into `bin-dir` (default `~/.local/bin`). `tulis file.md` opens files through
`open -b com.dityath.Tulis`, creating missing files empty first; it rejects
directories.

## Run tests

```sh
scripts/test.sh
scripts/test.sh --filter SourceDiffTests
bash Tests/ScriptTests/run.sh
scripts/perf.sh
```

Use `scripts/test.sh` for both core and native tests. It configures Swift Testing
search paths for Command Line Tools and checks that started test runs print a
completion summary. Extra arguments are forwarded to `swift test`. The script tests run
separately with `Tests/ScriptTests/run.sh`.

Run `scripts/perf.sh` separately when collecting timings; parallel suites compete
for CPU and distort measurements. See the [performance baseline](perf-baseline.md)
for the fixture, recorded results, and measurement limits.

Automated tests do not establish packaged-app behavior for OS mouse input, IME,
save/close/autosave, or appearance. Use the [manual checklist](priority-1-verification.md)
and record the tested commit, environment, and results.

## Documentation maintenance

Keep user-facing behavior in the root README, implementation details in
[architecture.md](architecture.md), and open work in [feature-gaps.md](feature-gaps.md).
Record benchmark results with their commit and environment; retain earlier results
as history. Keep manual checks pending until they have been exercised in the app.
The [Typora study](typora-architecture-study.md) is historical research, not the
implementation plan for the current native editor.
