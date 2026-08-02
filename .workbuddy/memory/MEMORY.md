# TimeLog — Project Memory

## Build environment
- **Do NOT rely on shell `xcodebuild` to compile changes that touch `@Model` files.** This shell cannot run Swift macro expansion: the `swift-plugin-server` external plugin is denied ("Operation not permitted"), and `SWIFT_USE_INTEGRATED_PLUGIN_SERVER=YES` + `dangerouslyDisableSandbox` do not resolve it.
- The app is built/verified in **Xcode on the Mac** (user's machine). Simulator: iPhone 17 Pro, iOS 27.0 (UDID `0654F011-4C3B-4A12-B34D-67C91F6597EE`).
- Project uses **XcodeGen** (`project.yml`). Regenerate with `xcodegen generate` after adding files under `Shared`/`App`/`TimeLogWidget`.
- Deployment target: **iOS 27.0** (user's device is iPhone 17 Pro). App Group: `group.com.homarr.timelog`.
- Shared code lives in `Shared/` and is compiled into both the app and the widget extension — any helper used by the widget (e.g. `LiveActivityPreferences`, `WidgetStylePreferences`) must live in `Shared` and avoid app-only APIs.
