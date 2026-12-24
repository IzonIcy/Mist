# Mist

A tiling window manager for macOS. Swift, SwiftPM, no third-party dependencies.

## Targets

- `MistCore` holds all logic. Config parsing, layout, the engine, and the event bus live here, which makes them testable headlessly. It imports AppKit only in `AccessibilityDiscovery`, for `NSWorkspace` app enumeration.
- `Mist` is the menu-bar app. It owns the accessibility connection and applies the layout to real windows.
- `MistCLI` is the `mist` command, a thin client over the app's unix socket. Its product is named `mist-cli` because a product literally named `mist` collides with `Mist` on a case-insensitive filesystem.

Keep new logic in `MistCore`. If it needs AppKit to run, it belongs in the app target.

## Commands

```sh
swift build                 # debug build
./Scripts/build-app.sh      # assembles build/Mist.app
swift test                  # runs with Command Line Tools; a stale SwiftPM cache can break the test plugin
```

## Layout

```
Sources/MistCore/Accessibility/  permission trust, AX scan
Sources/MistCore/Configuration/  TOML parser, loader, mapper
Sources/MistCore/Core/           AppCoordinator, EventBus, Logger, MistError
Sources/MistCore/Displays/       display model, CG display-frame provider
Sources/MistCore/Hotkeys/        hotkey model, parser, conflict manager
Sources/MistCore/IPC/            command model, unix socket server and client
Sources/MistCore/Tree/           the container tree and its frame math
Sources/MistCore/LayoutEngine/   BSP, tree, stack, horizontal, vertical, monocle, floating
Sources/MistCore/Presets/        preset model, parser, window planner
Sources/MistCore/Rules/          rule model, conditions, actions
Sources/MistCore/WindowManager/  window model, AX move/resize/focus, tiler, geometry
Sources/MistCore/Workspaces/     workspace model, layout sharing, window parking
Sources/Mist/                    app target
Sources/MistCLI/                 the mist command
Tests/MistCoreTests/
Support/mist.toml                commented example config
```

## Known limitations

The README status block is the source of truth for what is wired. As of December 2026, `tree` is the default layout, `workspace_1` through `workspace_9` switch workspaces by moving windows outside the target past the bottom edge of the display, the `mist` command drives focus, split, resize, float, workspace and query over a unix socket, and presets tile and raise a named set of apps. `monitor` still does not move the real window. `always_on_top`, `animate`, and `animation` are rejected at parse time, not applied. Do not describe any of those as working.

## Conventions

- Config is validated at parse time and errors are `MistError.invalidConfiguration` with the offending value quoted. A binding that cannot work should fail loudly, not bind and stay silent.
- Pure functions in `MistCore`, side effects at the app boundary.
- Every rule action or hotkey action needs a test in `Tests/MistCoreTests`.

## Verification

`swift build` must pass. For logic changes, add a test and run `swift test` on a toolchain that has the testing backend. For anything that touches the accessibility layer, say plainly that it was not verified headlessly.
