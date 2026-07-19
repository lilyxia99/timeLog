# iOS TimeLog Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to
> implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for
> tracking.

**Goal:** Ship a working iOS app (SwiftUI + SwiftData) with a Timeline tab
(grid/list/week), category Settings, manual WebDAV backup, a Home Screen
widget, and a Live Activity/Dynamic Island that all read/write the same
shared data store, per
`docs/superpowers/specs/2026-07-18-ios-timelog-phase1-design.md`.

**Architecture:** XcodeGen-generated multi-target Xcode project
(`project.yml` checked into git, `.xcodeproj` gitignored/regenerated).
Three targets: `TimeLog` (app), `TimeLogWidget` (WidgetKit extension,
hosts both the Home Screen widget and the Live Activity), `TimeLogTests`
(XCTest, logic-only). A `Shared/` source folder compiles into both
`TimeLog` and `TimeLogWidget` so models, SwiftData container setup, time
formatting, tracking logic, App Intents, and the Live Activity data
contract are defined once and used identically from both processes.

**Tech Stack:** Swift 5/6, SwiftUI, SwiftData, WidgetKit, ActivityKit,
App Intents, XcodeGen, XCTest, iOS 17.0 minimum, Xcode 26.3 /
iPhone 17 Pro simulator (installed on this machine, supports Dynamic
Island simulation).

## Global Constraints

- Minimum deployment target: iOS 17.0 (interactive widget/Live Activity
  buttons require it).
- Bundle IDs: app `com.homarr.timelog`, widget extension
  `com.homarr.timelog.widget`. App Group: `group.com.homarr.timelog`.
- No paid Apple Developer account — all builds use automatic/local
  ("Sign to Run Locally") signing and run on the iOS Simulator.
- Default categories/colors and the `fmtClock`/`fmtDur` time-format rules
  must match the source web app exactly (see Task 2 and Task 3 code).
- Single-running-entry invariant: starting a category always ends whatever
  entry is currently running first.
- No app launch required to switch category from widget/Live
  Activity/Lock Screen — all interactive buttons are backed by App
  Intents that mutate the shared store directly.

---

## Task 1: Project scaffold (XcodeGen, 3 targets, builds green)

**Files:**
- Create: `project.yml`
- Create: `.gitignore`
- Create: `Shared/PlaceholderShared.swift` (temporary, removed in Task 2)
- Create: `App/TimeLogApp.swift`
- Create: `App/TimeLog.entitlements`
- Create: `App/Resources/Assets.xcassets/Contents.json` (+ AppIcon,
  AccentColor stub sets)
- Create: `TimeLogWidget/TimeLogWidgetBundle.swift`
- Create: `TimeLogWidget/TimeLogWidget.entitlements`
- Create: `TimeLogTests/PlaceholderTests.swift`

**Interfaces:**
- Produces: buildable `TimeLog` app scheme, buildable `TimeLogWidget`
  extension scheme, buildable `TimeLogTests` scheme — all later tasks
  assume `xcodegen generate` + these three schemes exist.

- [ ] **Step 1: Write `.gitignore`**

```
# .gitignore
.DS_Store
*.xcodeproj/
DerivedData/
xcuserdata/
.build/
```

- [ ] **Step 2: Write `project.yml`**

```yaml
name: TimeLog
options:
  bundleIdPrefix: com.homarr.timelog
  deploymentTarget:
    iOS: "17.0"
settings:
  base:
    SWIFT_VERSION: "5.0"
    CODE_SIGN_STYLE: Automatic
    DEVELOPMENT_TEAM: ""
targets:
  TimeLog:
    type: application
    platform: iOS
    sources:
      - path: Shared
      - path: App
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.homarr.timelog
        GENERATE_INFOPLIST_FILE: YES
        INFOPLIST_KEY_UILaunchScreen_Generation: YES
        INFOPLIST_KEY_CFBundleDisplayName: TimeLog
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor
        CODE_SIGN_ENTITLEMENTS: App/TimeLog.entitlements
    dependencies:
      - target: TimeLogWidget
        embed: true
    entitlements:
      path: App/TimeLog.entitlements
      properties:
        com.apple.security.application-groups:
          - group.com.homarr.timelog
  TimeLogWidget:
    type: app-extension
    platform: iOS
    sources:
      - path: Shared
      - path: TimeLogWidget
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.homarr.timelog.widget
        GENERATE_INFOPLIST_FILE: YES
        INFOPLIST_KEY_CFBundleDisplayName: TimeLog Widget
        INFOPLIST_KEY_NSExtension_NSExtensionPointIdentifier: com.apple.widgetkit-extension
        CODE_SIGN_ENTITLEMENTS: TimeLogWidget/TimeLogWidget.entitlements
    entitlements:
      path: TimeLogWidget/TimeLogWidget.entitlements
      properties:
        com.apple.security.application-groups:
          - group.com.homarr.timelog
  TimeLogTests:
    type: bundle.unit-test
    platform: iOS
    sources:
      - path: Shared
      - path: TimeLogTests
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.homarr.timelog.tests
        GENERATE_INFOPLIST_FILE: YES
schemes:
  TimeLog:
    build:
      targets:
        TimeLog: all
        TimeLogTests: [test]
    test:
      targets: [TimeLogTests]
  TimeLogWidget:
    build:
      targets:
        TimeLogWidget: all
```

- [ ] **Step 3: Write placeholder shared file (removed in Task 2)**

```swift
// Shared/PlaceholderShared.swift
enum SharedPlaceholder {}
```

- [ ] **Step 4: Write app entry point**

```swift
// App/TimeLogApp.swift
import SwiftUI

@main
struct TimeLogApp: App {
    var body: some Scene {
        WindowGroup {
            Text("TimeLog")
        }
    }
}
```

- [ ] **Step 5: Write app entitlements**

```xml
<!-- App/TimeLog.entitlements -->
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.application-groups</key>
    <array>
        <string>group.com.homarr.timelog</string>
    </array>
</dict>
</plist>
```

- [ ] **Step 6: Write minimal asset catalog**

```json
// App/Resources/Assets.xcassets/Contents.json
{"info":{"author":"xcode","version":1}}
```

```json
// App/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json
{"images":[{"idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
```

```json
// App/Resources/Assets.xcassets/AccentColor.colorset/Contents.json
{"colors":[{"idiom":"universal"}],"info":{"author":"xcode","version":1}}
```

- [ ] **Step 7: Write widget extension bundle + entitlements**

```swift
// TimeLogWidget/TimeLogWidgetBundle.swift
import WidgetKit
import SwiftUI

@main
struct TimeLogWidgetBundle: WidgetBundle {
    var body: some Widget {
        EmptyWidgetPlaceholder()
    }
}

struct EmptyWidgetPlaceholder: Widget {
    let kind = "EmptyWidgetPlaceholder"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: EmptyProvider()) { _ in
            Text("TimeLog")
        }
        .configurationDisplayName("TimeLog")
        .description("Placeholder — replaced in Task 8.")
    }
}

struct EmptyEntry: TimelineEntry { let date: Date }

struct EmptyProvider: TimelineProvider {
    func placeholder(in context: Context) -> EmptyEntry { EmptyEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (EmptyEntry) -> Void) {
        completion(EmptyEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<EmptyEntry>) -> Void) {
        completion(Timeline(entries: [EmptyEntry(date: .now)], policy: .never))
    }
}
```

```xml
<!-- TimeLogWidget/TimeLogWidget.entitlements -->
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.application-groups</key>
    <array>
        <string>group.com.homarr.timelog</string>
    </array>
</dict>
</plist>
```

- [ ] **Step 8: Write placeholder test**

```swift
// TimeLogTests/PlaceholderTests.swift
import XCTest

final class PlaceholderTests: XCTestCase {
    func testTrue() {
        XCTAssertTrue(true)
    }
}
```

- [ ] **Step 9: Generate the Xcode project and build both schemes**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodegen generate`
Expected: `Created project at .../TimeLog.xcodeproj`

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 10: Run the placeholder test**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: `Test Suite 'All tests' passed` including `testTrue`

- [ ] **Step 11: Commit**

```bash
git add project.yml .gitignore Shared App TimeLogWidget TimeLogTests
git commit -m "Scaffold XcodeGen project with app, widget extension, and test targets"
```

---

## Task 2: SwiftData models + default category seed + shared ModelContainer

**Files:**
- Create: `Shared/Models/Category.swift`
- Create: `Shared/Models/TimeEntry.swift`
- Create: `Shared/Models/DefaultCategorySeed.swift`
- Create: `Shared/Services/AppGroup.swift`
- Create: `Shared/Services/ModelContainerFactory.swift`
- Delete: `Shared/PlaceholderShared.swift`
- Create: `TimeLogTests/ModelContainerFactoryTests.swift`
- Delete: `TimeLogTests/PlaceholderTests.swift`

**Interfaces:**
- Consumes: nothing (first real logic layer).
- Produces:
  - `final class Category { var id: UUID; var name: String; var colorHex: String; var sortOrder: Int }`
  - `final class TimeEntry { var id: UUID; var category: Category?; var startTs: Date; var endTs: Date?; var notes: String; var isRunning: Bool { get } }`
  - `enum AppGroup { static let id: String }`
  - `enum ModelContainerFactory { static func makeShared() -> ModelContainer; static func makeInMemoryForTesting() -> ModelContainer }`
  - `enum DefaultCategorySeed { static let items: [(name: String, colorHex: String)] }`

- [ ] **Step 1: Write the failing test**

```swift
// TimeLogTests/ModelContainerFactoryTests.swift
import XCTest
import SwiftData
@testable import TimeLog

final class ModelContainerFactoryTests: XCTestCase {
    func testInMemoryContainerSeedsTenDefaultCategories() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let categories = try context.fetch(FetchDescriptor<Category>())
        XCTAssertEqual(categories.count, 10)
        XCTAssertTrue(categories.contains { $0.name == "创作" && $0.colorHex == "#E2637A" })
        XCTAssertTrue(categories.contains { $0.name == "狗" && $0.colorHex == "#8A7A2E" })
    }

    func testSeedingIsIdempotent() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        ModelContainerFactory.seedDefaultCategoriesIfNeeded(in: container)
        let categories = try context.fetch(FetchDescriptor<Category>())
        XCTAssertEqual(categories.count, 10, "seeding twice must not duplicate categories")
    }

    func testTimeEntryIsRunningReflectsNilEndTs() {
        let cat = Category(name: "test", colorHex: "#000000", sortOrder: 0)
        let running = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let finished = TimeEntry(category: cat, startTs: .now, endTs: .now)
        XCTAssertTrue(running.isRunning)
        XCTAssertFalse(finished.isRunning)
    }
}
```

- [ ] **Step 2: Delete the placeholder test and run to confirm failure**

Run: `rm TimeLogTests/PlaceholderTests.swift && cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'ModelContainerFactory' in scope` (types don't exist yet)

- [ ] **Step 3: Write the models**

```swift
// Shared/Models/Category.swift
import SwiftData
import Foundation

@Model
final class Category {
    @Attribute(.unique) var id: UUID
    var name: String
    var colorHex: String
    var sortOrder: Int

    init(id: UUID = UUID(), name: String, colorHex: String, sortOrder: Int) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }
}
```

```swift
// Shared/Models/TimeEntry.swift
import SwiftData
import Foundation

@Model
final class TimeEntry {
    @Attribute(.unique) var id: UUID
    var category: Category?
    var startTs: Date
    var endTs: Date?
    var notes: String

    init(id: UUID = UUID(), category: Category?, startTs: Date, endTs: Date? = nil, notes: String = "") {
        self.id = id
        self.category = category
        self.startTs = startTs
        self.endTs = endTs
        self.notes = notes
    }

    var isRunning: Bool { endTs == nil }
}
```

```swift
// Shared/Models/DefaultCategorySeed.swift
enum DefaultCategorySeed {
    static let items: [(name: String, colorHex: String)] = [
        ("创作", "#E2637A"),
        ("工事要务", "#3F7FC4"),
        ("wellness", "#3CB878"),
        ("生活起居", "#F0A7B9"),
        ("研读学习", "#E6C34A"),
        ("通勤", "#8B8F97"),
        ("玩手机", "#DD579C"),
        ("吃喝玩乐", "#9A70D6"),
        ("睡觉", "#202F6E"),
        ("狗", "#8A7A2E"),
    ]
}
```

- [ ] **Step 4: Write the shared App Group id and ModelContainerFactory, delete the placeholder**

```swift
// Shared/Services/AppGroup.swift
enum AppGroup {
    static let id = "group.com.homarr.timelog"
}
```

```swift
// Shared/Services/ModelContainerFactory.swift
import SwiftData
import Foundation

enum ModelContainerFactory {
    static func makeShared() -> ModelContainer {
        let schema = Schema([Category.self, TimeEntry.self])
        guard let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id) else {
            fatalError("App Group container unavailable — check entitlements for \(AppGroup.id)")
        }
        let storeURL = groupURL.appendingPathComponent("TimeLog.sqlite")
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        do {
            let container = try ModelContainer(for: schema, configurations: [configuration])
            seedDefaultCategoriesIfNeeded(in: container)
            return container
        } catch {
            fatalError("Failed to create shared ModelContainer: \(error)")
        }
    }

    static func makeInMemoryForTesting() -> ModelContainer {
        let schema = Schema([Category.self, TimeEntry.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        guard let container = try? ModelContainer(for: schema, configurations: [configuration]) else {
            fatalError("Failed to create in-memory ModelContainer")
        }
        seedDefaultCategoriesIfNeeded(in: container)
        return container
    }

    static func seedDefaultCategoriesIfNeeded(in container: ModelContainer) {
        let context = ModelContext(container)
        let existing = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        guard existing.isEmpty else { return }
        for (index, item) in DefaultCategorySeed.items.enumerated() {
            context.insert(Category(name: item.name, colorHex: item.colorHex, sortOrder: index))
        }
        try? context.save()
    }
}
```

Run: `rm Shared/PlaceholderShared.swift`

- [ ] **Step 5: Run tests to verify they pass**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodegen generate && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: `** TEST SUCCEEDED **`, all 3 tests pass

- [ ] **Step 6: Commit**

```bash
git add Shared TimeLogTests
git commit -m "Add SwiftData models, default category seed, and shared ModelContainer"
```

---

## Task 3: Time formatting helpers (fmtClock / fmtDur)

**Files:**
- Create: `Shared/Services/TimeFormatting.swift`
- Create: `TimeLogTests/TimeFormattingTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces: `enum TimeFormatting { static func fmtClock(_ ms: Double) -> String; static func fmtDur(_ ms: Double) -> String }` — used by TrackingService, widget views, Live Activity views, and the Timeline UI for all elapsed/duration/remaining display.

- [ ] **Step 1: Write the failing tests**

```swift
// TimeLogTests/TimeFormattingTests.swift
import XCTest
@testable import TimeLog

final class TimeFormattingTests: XCTestCase {
    func testFmtClockUnderAnHour() {
        XCTAssertEqual(TimeFormatting.fmtClock(8_000), "0:08")
        XCTAssertEqual(TimeFormatting.fmtClock(65_000), "1:05")
    }

    func testFmtClockOverAnHour() {
        XCTAssertEqual(TimeFormatting.fmtClock(3_723_000), "1:02:03")
    }

    func testFmtClockNegativeClampsToZero() {
        XCTAssertEqual(TimeFormatting.fmtClock(-500), "0:00")
    }

    func testFmtDurHoursMinutes() {
        XCTAssertEqual(TimeFormatting.fmtDur(7_301_000), "2时1分")
    }

    func testFmtDurMinutesSeconds() {
        XCTAssertEqual(TimeFormatting.fmtDur(65_000), "1分5秒")
    }

    func testFmtDurSecondsOnly() {
        XCTAssertEqual(TimeFormatting.fmtDur(8_000), "8秒")
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'TimeFormatting' in scope`

- [ ] **Step 3: Implement (ported verbatim from the source web app's `fmtClock`/`fmtDur`)**

```swift
// Shared/Services/TimeFormatting.swift
import Foundation

enum TimeFormatting {
    static func fmtDur(_ ms: Double) -> String {
        let sec = max(0, Int(ms / 1000))
        let h = sec / 3600, m = (sec % 3600) / 60, s = sec % 60
        if h > 0 { return "\(h)时\(m)分" }
        if m > 0 { return "\(m)分\(s)秒" }
        return "\(s)秒"
    }

    static func fmtClock(_ ms: Double) -> String {
        let sec = max(0, Int(ms / 1000))
        let h = sec / 3600, m = (sec % 3600) / 60, s = sec % 60
        if h > 0 { return "\(h):\(pad2(m)):\(pad2(s))" }
        return "\(m):\(pad2(s))"
    }

    private static func pad2(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Shared/Services/TimeFormatting.swift TimeLogTests/TimeFormattingTests.swift
git commit -m "Add fmtClock/fmtDur time formatting ported from the web app"
```

---

## Task 4: TrackingService (start/stop, running entry, elapsed, remaining)

**Files:**
- Create: `Shared/Services/TrackingService.swift`
- Create: `TimeLogTests/TrackingServiceTests.swift`

**Interfaces:**
- Consumes: `Category`, `TimeEntry` (Task 2), `ModelContainerFactory.makeInMemoryForTesting()` (Task 2).
- Produces:
  ```swift
  enum TrackingService {
      static func runningEntry(in context: ModelContext) -> TimeEntry?
      @discardableResult
      static func start(category: Category, in context: ModelContext, now: Date = .now) -> TimeEntry
      static func stop(in context: ModelContext, now: Date = .now)
      static func remainingMs(for day: Date, in context: ModelContext, now: Date = .now) -> Double
  }
  ```
  Used by Task 7 (App Intents), Task 11 (Timeline list "idle start" chips), Task 16 (widget), Task 17 (Live Activity).

- [ ] **Step 1: Write the failing tests**

```swift
// TimeLogTests/TrackingServiceTests.swift
import XCTest
import SwiftData
@testable import TimeLog

final class TrackingServiceTests: XCTestCase {
    func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    func testStartWithNoRunningEntryCreatesRunningEntry() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let entry = TrackingService.start(category: cat, in: context)
        XCTAssertTrue(entry.isRunning)
        XCTAssertEqual(entry.category?.id, cat.id)
        XCTAssertEqual(TrackingService.runningEntry(in: context)?.id, entry.id)
    }

    func testStartingNewCategoryEndsPreviousRunningEntry() throws {
        let context = makeContext()
        let categories = try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))
        let first = try XCTUnwrap(categories.first)
        let second = try XCTUnwrap(categories.dropFirst().first)

        let t0 = Date()
        let firstEntry = TrackingService.start(category: first, in: context, now: t0)
        let t1 = t0.addingTimeInterval(120)
        _ = TrackingService.start(category: second, in: context, now: t1)

        XCTAssertFalse(firstEntry.isRunning)
        XCTAssertEqual(firstEntry.endTs, t1)
        XCTAssertEqual(TrackingService.runningEntry(in: context)?.category?.id, second.id)
    }

    func testStopEndsRunningEntryWithoutStartingNew() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let t0 = Date()
        let entry = TrackingService.start(category: cat, in: context, now: t0)
        let t1 = t0.addingTimeInterval(60)
        TrackingService.stop(in: context, now: t1)

        XCTAssertFalse(entry.isRunning)
        XCTAssertEqual(entry.endTs, t1)
        XCTAssertNil(TrackingService.runningEntry(in: context))
    }

    func testStopWithNoRunningEntryIsANoOp() throws {
        let context = makeContext()
        TrackingService.stop(in: context) // must not crash
        XCTAssertNil(TrackingService.runningEntry(in: context))
    }

    func testRemainingMsIsDayMinusLoggedTime() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let dayStart = Calendar.current.startOfDay(for: Date())
        let t0 = dayStart.addingTimeInterval(3600) // 01:00
        _ = TrackingService.start(category: cat, in: context, now: t0)
        let t1 = t0.addingTimeInterval(1800) // ran 30 min
        TrackingService.stop(in: context, now: t1)

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: t1)
        XCTAssertEqual(remaining, 86_400_000 - 1_800_000, accuracy: 1)
    }

    func testRemainingMsClampsAtZero() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let dayStart = Calendar.current.startOfDay(for: Date())
        // one entry spanning the whole day plus a bit — must clamp, not go negative
        let entry = TimeEntry(category: cat, startTs: dayStart, endTs: dayStart.addingTimeInterval(90_000))
        context.insert(entry)
        try context.save()

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: dayStart.addingTimeInterval(90_000))
        XCTAssertEqual(remaining, 0)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'TrackingService' in scope`

- [ ] **Step 3: Implement**

```swift
// Shared/Services/TrackingService.swift
import SwiftData
import Foundation

enum TrackingService {
    static func runningEntry(in context: ModelContext) -> TimeEntry? {
        let descriptor = FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.endTs == nil })
        return (try? context.fetch(descriptor))?.first
    }

    @discardableResult
    static func start(category: Category, in context: ModelContext, now: Date = .now) -> TimeEntry {
        if let running = runningEntry(in: context) {
            running.endTs = now
        }
        let entry = TimeEntry(category: category, startTs: now, endTs: nil, notes: "")
        context.insert(entry)
        try? context.save()
        return entry
    }

    static func stop(in context: ModelContext, now: Date = .now) {
        guard let running = runningEntry(in: context) else { return }
        running.endTs = now
        try? context.save()
    }

    static func remainingMs(for day: Date, in context: ModelContext, now: Date = .now) -> Double {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return 86_400_000 }
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.startTs < dayEnd }
        )
        let entries = (try? context.fetch(descriptor)) ?? []
        let loggedMs = entries.reduce(0.0) { total, entry in
            let effectiveEnd = entry.endTs ?? now
            let clampedStart = max(entry.startTs, dayStart)
            let clampedEnd = min(effectiveEnd, dayEnd)
            return total + max(0, clampedEnd.timeIntervalSince(clampedStart) * 1000)
        }
        return max(0, 86_400_000 - loggedMs)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Shared/Services/TrackingService.swift TimeLogTests/TrackingServiceTests.swift
git commit -m "Add TrackingService: start/stop tracking, running entry, remaining-time calc"
```

---

## Task 5: Live Activity data contract (ActivityAttributes)

**Files:**
- Create: `Shared/Activity/TimeLogActivityAttributes.swift`

**Interfaces:**
- Consumes: nothing (pure data type, no SwiftData dependency — ActivityKit
  content state must be a `Codable` value type, not a model object).
- Produces:
  ```swift
  struct TimeLogActivityAttributes: ActivityAttributes {
      struct ContentState: Codable, Hashable {
          var categoryId: UUID
          var categoryName: String
          var categoryColorHex: String
          var startTs: Date
          var remainingMs: Double
      }
  }
  ```
  Used by Task 6 (WidgetRefresher, to start/update/end the Activity) and
  Task 17 (Live Activity SwiftUI views).

- [ ] **Step 1: Implement**

```swift
// Shared/Activity/TimeLogActivityAttributes.swift
import ActivityKit
import Foundation

struct TimeLogActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var categoryId: UUID
        var categoryName: String
        var categoryColorHex: String
        var startTs: Date
        var remainingMs: Double
    }
}
```

- [ ] **Step 2: Build to verify it compiles (no test — pure data type, exercised by Task 6/17 tests)**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodegen generate && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Commit**

```bash
git add Shared/Activity/TimeLogActivityAttributes.swift
git commit -m "Add Live Activity ActivityAttributes/ContentState data contract"
```

---

## Task 6: WidgetRefresher (decide + apply widget/Live Activity refresh)

**Files:**
- Create: `Shared/Services/WidgetRefresher.swift`
- Create: `TimeLogTests/WidgetRefresherTests.swift`

**Interfaces:**
- Consumes: `TrackingService.runningEntry`/`remainingMs` (Task 4),
  `TimeLogActivityAttributes` (Task 5).
- Produces:
  ```swift
  enum ActivityAction: Equatable {
      case start(TimeLogActivityAttributes.ContentState)
      case update(TimeLogActivityAttributes.ContentState)
      case end
      case none
  }
  enum WidgetRefresher {
      static func decideActivityAction(
          runningEntry: TimeEntry?,
          hasActiveActivity: Bool,
          remainingMs: Double,
          now: Date = .now
      ) -> ActivityAction
      static func refreshAll(context: ModelContext, now: Date = .now) // calls WidgetCenter + ActivityKit, used by Task 7 App Intents and Task 4-driven app-side calls
  }
  ```
  The `decideActivityAction` pure function is what Task 7's tests and this
  task's tests exercise directly; `refreshAll` wraps it with the real
  `WidgetCenter`/`ActivityKit` calls and is verified manually on-device in
  Task 18 (ActivityKit's `Activity.request`/`.update` cannot run inside the
  XCTest process reliably).

- [ ] **Step 1: Write the failing tests**

```swift
// TimeLogTests/WidgetRefresherTests.swift
import XCTest
@testable import TimeLog

final class WidgetRefresherTests: XCTestCase {
    func testNoRunningEntryAndNoActivityMeansNoAction() {
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: nil, hasActiveActivity: false, remainingMs: 1000
        )
        XCTAssertEqual(action, .none)
    }

    func testRunningEntryWithNoActivityStarts() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let entry = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: entry, hasActiveActivity: false, remainingMs: 1000
        )
        guard case .start(let state) = action else {
            return XCTFail("expected .start, got \(action)")
        }
        XCTAssertEqual(state.categoryName, "创作")
        XCTAssertEqual(state.remainingMs, 1000)
    }

    func testRunningEntryWithExistingActivityUpdates() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let entry = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: entry, hasActiveActivity: true, remainingMs: 500
        )
        guard case .update(let state) = action else {
            return XCTFail("expected .update, got \(action)")
        }
        XCTAssertEqual(state.remainingMs, 500)
    }

    func testNoRunningEntryWithExistingActivityEnds() {
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: nil, hasActiveActivity: true, remainingMs: 500
        )
        XCTAssertEqual(action, .end)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'WidgetRefresher' in scope`

- [ ] **Step 3: Implement**

```swift
// Shared/Services/WidgetRefresher.swift
import SwiftData
import WidgetKit
import ActivityKit
import Foundation

enum ActivityAction: Equatable {
    case start(TimeLogActivityAttributes.ContentState)
    case update(TimeLogActivityAttributes.ContentState)
    case end
    case none
}

enum WidgetRefresher {
    static func decideActivityAction(
        runningEntry: TimeEntry?,
        hasActiveActivity: Bool,
        remainingMs: Double,
        now: Date = .now
    ) -> ActivityAction {
        guard let entry = runningEntry, let category = entry.category else {
            return hasActiveActivity ? .end : .none
        }
        let state = TimeLogActivityAttributes.ContentState(
            categoryId: category.id,
            categoryName: category.name,
            categoryColorHex: category.colorHex,
            startTs: entry.startTs,
            remainingMs: remainingMs
        )
        return hasActiveActivity ? .update(state) : .start(state)
    }

    @MainActor
    static func refreshAll(context: ModelContext, now: Date = .now) {
        WidgetCenter.shared.reloadAllTimelines()

        let running = TrackingService.runningEntry(in: context)
        let remaining = TrackingService.remainingMs(for: now, in: context, now: now)
        let existingActivity = Activity<TimeLogActivityAttributes>.activities.first
        let action = decideActivityAction(
            runningEntry: running,
            hasActiveActivity: existingActivity != nil,
            remainingMs: remaining,
            now: now
        )

        switch action {
        case .none:
            break
        case .start(let state):
            let content = ActivityContent(state: state, staleDate: nil)
            _ = try? Activity.request(
                attributes: TimeLogActivityAttributes(),
                content: content
            )
        case .update(let state):
            let content = ActivityContent(state: state, staleDate: nil)
            Task { await existingActivity?.update(content) }
        case .end:
            let finalState = existingActivity?.content.state
            Task {
                if let finalState {
                    await existingActivity?.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
                } else {
                    await existingActivity?.end(dismissalPolicy: .immediate)
                }
            }
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Shared/Services/WidgetRefresher.swift TimeLogTests/WidgetRefresherTests.swift
git commit -m "Add WidgetRefresher: decide+apply widget reload and Live Activity lifecycle"
```

---

## Task 7: App Intents (StartCategoryIntent, StopTrackingIntent)

**Files:**
- Create: `Shared/Intents/StartCategoryIntent.swift`
- Create: `Shared/Intents/StopTrackingIntent.swift`
- Create: `TimeLogTests/AppIntentsTests.swift`

**Interfaces:**
- Consumes: `TrackingService` (Task 4), `WidgetRefresher.refreshAll`
  (Task 6), shared `ModelContainer` (Task 2, via
  `ModelContainerFactory.makeShared()` at intent call time).
- Produces:
  ```swift
  struct StartCategoryIntent: AppIntent {
      var categoryId: String // UUID string, App Intents parameters must be simple Codable/String-convertible types
  }
  struct StopTrackingIntent: AppIntent {}
  ```
  Used directly by Task 16 (Home Screen widget buttons) and Task 17
  (Live Activity buttons) via `Button(intent:)`.

- [ ] **Step 1: Write the failing tests**

```swift
// TimeLogTests/AppIntentsTests.swift
import XCTest
import SwiftData
@testable import TimeLog

final class AppIntentsTests: XCTestCase {
    func testStartCategoryIntentStartsTrackingForGivenCategory() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)

        var intent = StartCategoryIntent()
        intent.categoryId = cat.id.uuidString
        intent.testContainer = container

        _ = try await intent.perform()

        let running = TrackingService.runningEntry(in: context)
        XCTAssertEqual(running?.category?.id, cat.id)
    }

    func testStopTrackingIntentEndsRunningEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        TrackingService.start(category: cat, in: context)

        var intent = StopTrackingIntent()
        intent.testContainer = container
        _ = try await intent.perform()

        XCTAssertNil(TrackingService.runningEntry(in: context))
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'StartCategoryIntent' in scope`

- [ ] **Step 3: Implement**

Both intents expose an internal `testContainer` override so tests can
inject the in-memory container instead of touching the real App Group
store; when `nil` (production/widget/Live Activity use), they fall back to
`ModelContainerFactory.makeShared()`.

```swift
// Shared/Intents/StartCategoryIntent.swift
import AppIntents
import SwiftData
import Foundation

struct StartCategoryIntent: AppIntent {
    static var title: LocalizedStringResource = "开始记录分类"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "分类ID")
    var categoryId: String

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        guard let uuid = UUID(uuidString: categoryId) else { return .result() }
        let descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == uuid })
        guard let category = (try? context.fetch(descriptor))?.first else { return .result() }

        TrackingService.start(category: category, in: context)
        WidgetRefresher.refreshAll(context: context)
        return .result()
    }
}
```

```swift
// Shared/Intents/StopTrackingIntent.swift
import AppIntents
import SwiftData
import Foundation

struct StopTrackingIntent: AppIntent {
    static var title: LocalizedStringResource = "停止记录"
    static var openAppWhenRun: Bool = false

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        TrackingService.stop(in: context)
        WidgetRefresher.refreshAll(context: context)
        return .result()
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add Shared/Intents TimeLogTests/AppIntentsTests.swift
git commit -m "Add StartCategoryIntent/StopTrackingIntent App Intents"
```

---

## Task 8: App shell (2-tab TabView, real ModelContainer wiring, simulator smoke test)

**Files:**
- Modify: `App/TimeLogApp.swift`
- Create: `App/Views/RootTabView.swift`
- Create: `App/Views/Timeline/TimelineView.swift` (stub — filled in Task 11-14)
- Create: `App/Views/Settings/SettingsView.swift` (stub — filled in Task 9-10)

**Interfaces:**
- Consumes: `ModelContainerFactory.makeShared()` (Task 2).
- Produces: running app with a `TabView` of 时间线/设置, each backed by a
  `@Query` against the shared container — later tasks fill in the tab
  bodies without touching this wiring.

- [ ] **Step 1: Write the app entry point**

```swift
// App/TimeLogApp.swift
import SwiftUI
import SwiftData

@main
struct TimeLogApp: App {
    let container = ModelContainerFactory.makeShared()

    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(container)
    }
}
```

- [ ] **Step 2: Write the root tab view**

```swift
// App/Views/RootTabView.swift
import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            TimelineView()
                .tabItem { Label("时间线", systemImage: "clock") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}
```

- [ ] **Step 3: Write stub tab bodies**

```swift
// App/Views/Timeline/TimelineView.swift
import SwiftUI

struct TimelineView: View {
    var body: some View {
        NavigationStack {
            Text("时间线")
                .navigationTitle("时间线")
        }
    }
}
```

```swift
// App/Views/Settings/SettingsView.swift
import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            Text("设置")
                .navigationTitle("设置")
        }
    }
}
```

- [ ] **Step 4: Build, install, launch on simulator, screenshot**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null || true
open -a Simulator
xcrun simctl install booted "$(find ~/Library/Developer/Xcode/DerivedData -type d -name 'TimeLog.app' -path '*Debug-iphonesimulator*' | head -1)"
xcrun simctl launch booted com.homarr.timelog
sleep 2
xcrun simctl io booted screenshot /tmp/timelog_task8_smoke.png
```
Expected: `** BUILD SUCCEEDED **`, app launches without crashing, screenshot
shows a 2-tab app with "时间线"/"设置" tab bar and placeholder text.

- [ ] **Step 5: Commit**

```bash
git add App/TimeLogApp.swift App/Views
git commit -m "Wire up 2-tab app shell against the shared ModelContainer"
```

---

## Task 9: Settings tab — category CRUD + color picker

**Files:**
- Create: `App/Services/CategoryOrdering.swift`
- Create: `TimeLogTests/CategoryOrderingTests.swift`
- Modify: `App/Views/Settings/SettingsView.swift`
- Create: `App/Views/Settings/CategoryRowView.swift`
- Create: `App/Views/Settings/ColorPickerGrid.swift`

**Interfaces:**
- Consumes: `Category` (Task 2).
- Produces: `enum CategoryOrdering { static func moveUp(_ id: UUID, in categories: [Category]); static func moveDown(_ id: UUID, in categories: [Category]); static func nextPaletteColor(existingCount: Int) -> String }` (pure, testable reorder/color-assignment logic — reassigns `sortOrder` in place); `SettingsView` renders the full category list backed by `@Query(sort: \Category.sortOrder)`.

- [ ] **Step 1: Write the failing test**

```swift
// TimeLogTests/CategoryOrderingTests.swift
import XCTest
@testable import TimeLog

final class CategoryOrderingTests: XCTestCase {
    func makeCategories() -> [Category] {
        (0..<3).map { Category(name: "c\($0)", colorHex: "#000000", sortOrder: $0) }
    }

    func testMoveUpSwapsWithPrevious() {
        let cats = makeCategories()
        CategoryOrdering.moveUp(cats[1].id, in: cats)
        XCTAssertEqual(cats.sorted { $0.sortOrder < $1.sortOrder }.map(\.name), ["c1", "c0", "c2"])
    }

    func testMoveUpOnFirstItemIsNoOp() {
        let cats = makeCategories()
        CategoryOrdering.moveUp(cats[0].id, in: cats)
        XCTAssertEqual(cats.sorted { $0.sortOrder < $1.sortOrder }.map(\.name), ["c0", "c1", "c2"])
    }

    func testMoveDownSwapsWithNext() {
        let cats = makeCategories()
        CategoryOrdering.moveDown(cats[0].id, in: cats)
        XCTAssertEqual(cats.sorted { $0.sortOrder < $1.sortOrder }.map(\.name), ["c1", "c0", "c2"])
    }

    func testNextPaletteColorCyclesThroughTenColors() {
        XCTAssertEqual(CategoryOrdering.nextPaletteColor(existingCount: 0), "#E2637A")
        XCTAssertEqual(CategoryOrdering.nextPaletteColor(existingCount: 10), "#E2637A")
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'CategoryOrdering' in scope`

- [ ] **Step 3: Implement the ordering/color logic**

```swift
// App/Services/CategoryOrdering.swift
import Foundation

enum CategoryOrdering {
    static let palette: [String] = DefaultCategorySeed.items.map(\.colorHex)

    static func moveUp(_ id: UUID, in categories: [Category]) {
        let sorted = categories.sorted { $0.sortOrder < $1.sortOrder }
        guard let index = sorted.firstIndex(where: { $0.id == id }), index > 0 else { return }
        swapOrders(sorted[index], sorted[index - 1])
    }

    static func moveDown(_ id: UUID, in categories: [Category]) {
        let sorted = categories.sorted { $0.sortOrder < $1.sortOrder }
        guard let index = sorted.firstIndex(where: { $0.id == id }), index < sorted.count - 1 else { return }
        swapOrders(sorted[index], sorted[index + 1])
    }

    static func nextPaletteColor(existingCount: Int) -> String {
        palette[existingCount % palette.count]
    }

    private static func swapOrders(_ a: Category, _ b: Category) {
        let tmp = a.sortOrder
        a.sortOrder = b.sortOrder
        b.sortOrder = tmp
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Build the Settings UI**

```swift
// App/Views/Settings/ColorPickerGrid.swift
import SwiftUI

struct ColorPickerGrid: View {
    let selected: String
    let onPick: (String) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(CategoryOrdering.palette, id: \.self) { hex in
                Circle()
                    .fill(Color(hex: hex))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle().strokeBorder(.white, lineWidth: selected == hex ? 2 : 0)
                    )
                    .onTapGesture { onPick(hex) }
            }
        }
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}
```

```swift
// App/Views/Settings/CategoryRowView.swift
import SwiftUI

struct CategoryRowView: View {
    @Bindable var category: Category
    let isFirst: Bool
    let isLast: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    @State private var pickerOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(spacing: 2) {
                    Button(action: onMoveUp) { Image(systemName: "chevron.up") }
                        .disabled(isFirst)
                    Button(action: onMoveDown) { Image(systemName: "chevron.down") }
                        .disabled(isLast)
                }
                .font(.caption)

                TextField("分类名称", text: $category.name)
                    .textFieldStyle(.roundedBorder)

                Circle()
                    .fill(Color(hex: category.colorHex))
                    .frame(width: 24, height: 24)
                    .onTapGesture { pickerOpen.toggle() }

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
            }
            if pickerOpen {
                ColorPickerGrid(selected: category.colorHex) { hex in
                    category.colorHex = hex
                    pickerOpen = false
                }
            }
        }
        .padding(.vertical, 4)
    }
}
```

```swift
// App/Views/Settings/SettingsView.swift
import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var body: some View {
        NavigationStack {
            List {
                Section("分类管理") {
                    ForEach(categories) { category in
                        CategoryRowView(
                            category: category,
                            isFirst: category.id == categories.first?.id,
                            isLast: category.id == categories.last?.id,
                            onMoveUp: { CategoryOrdering.moveUp(category.id, in: categories); try? context.save() },
                            onMoveDown: { CategoryOrdering.moveDown(category.id, in: categories); try? context.save() },
                            onDelete: { context.delete(category); try? context.save() }
                        )
                    }
                    Button("+ 新增分类") {
                        let newCategory = Category(
                            name: "新分类",
                            colorHex: CategoryOrdering.nextPaletteColor(existingCount: categories.count),
                            sortOrder: categories.count
                        )
                        context.insert(newCategory)
                        try? context.save()
                    }
                }
                WebDAVBackupSection()
            }
            .navigationTitle("设置")
        }
    }
}
```

- [ ] **Step 6: Add a temporary empty WebDAVBackupSection so the project builds (real implementation in Task 10)**

```swift
// App/Views/Settings/WebDAVBackupSection.swift
import SwiftUI

struct WebDAVBackupSection: View {
    var body: some View {
        EmptyView()
    }
}
```

- [ ] **Step 7: Build and screenshot on simulator**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
xcrun simctl install booted "$(find ~/Library/Developer/Xcode/DerivedData -type d -name 'TimeLog.app' -path '*Debug-iphonesimulator*' | head -1)"
xcrun simctl launch booted com.homarr.timelog
sleep 2
xcrun simctl io booted screenshot /tmp/timelog_task9_settings.png
```
Expected: `** BUILD SUCCEEDED **`; screenshot shows the 设置 tab with the
10 seeded categories, reorder arrows, color dot, delete icon, "+ 新增分类"
button.

- [ ] **Step 8: Commit**

```bash
git add App/Services App/Views/Settings TimeLogTests/CategoryOrderingTests.swift
git commit -m "Add Settings tab: category CRUD, reorder, color picker"
```

---

## Task 10: WebDAV backup/restore

**Files:**
- Create: `App/Services/KeychainStore.swift`
- Create: `App/Services/WebDAVClient.swift`
- Create: `TimeLogTests/WebDAVClientTests.swift`
- Modify: `App/Views/Settings/WebDAVBackupSection.swift`

**Interfaces:**
- Consumes: `Category`, `TimeEntry` (Task 2).
- Produces:
  ```swift
  struct BackupPayload: Codable {
      struct CategoryDTO: Codable { var id: UUID; var name: String; var colorHex: String; var sortOrder: Int }
      struct EntryDTO: Codable { var id: UUID; var categoryId: UUID?; var startTs: Date; var endTs: Date?; var notes: String }
      var categories: [CategoryDTO]
      var entries: [EntryDTO]
  }
  enum WebDAVClient {
      static func backup(_ payload: BackupPayload, to url: URL, username: String, password: String, session: URLSession = .shared) async throws
      static func restore(from url: URL, username: String, password: String, session: URLSession = .shared) async throws -> BackupPayload
  }
  enum KeychainStore {
      static func save(username: String, password: String, url: String)
      static func load() -> (username: String, password: String, url: String)?
  }
  ```

- [ ] **Step 1: Write the failing test (uses `URLProtocol` stubbing — no real network)**

```swift
// TimeLogTests/WebDAVClientTests.swift
import XCTest
@testable import TimeLog

final class StubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = StubURLProtocol.handler else { return }
        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class WebDAVClientTests: XCTestCase {
    func makeStubbedSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testBackupSendsPUTWithBasicAuthAndJSONBody() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let payload = BackupPayload(
            categories: [BackupPayload.CategoryDTO(id: UUID(), name: "创作", colorHex: "#E2637A", sortOrder: 0)],
            entries: []
        )

        var capturedRequest: URLRequest?
        StubURLProtocol.handler = { request in
            capturedRequest = request
            let response = HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }

        try await WebDAVClient.backup(payload, to: url, username: "u", password: "p", session: makeStubbedSession())

        XCTAssertEqual(capturedRequest?.httpMethod, "PUT")
        let auth = try XCTUnwrap(capturedRequest?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(auth.hasPrefix("Basic "))
    }

    func testRestoreParsesReturnedPayload() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let categoryId = UUID()
        let json = """
        {"categories":[{"id":"\\(categoryId.uuidString)","name":"创作","colorHex":"#E2637A","sortOrder":0}],"entries":[]}
        """.data(using: .utf8)!

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let payload = try await WebDAVClient.restore(from: url, username: "u", password: "p", session: makeStubbedSession())
        XCTAssertEqual(payload.categories.count, 1)
        XCTAssertEqual(payload.categories.first?.name, "创作")
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'BackupPayload' in scope`

- [ ] **Step 3: Implement**

```swift
// App/Services/WebDAVClient.swift
import Foundation

struct BackupPayload: Codable {
    struct CategoryDTO: Codable {
        var id: UUID
        var name: String
        var colorHex: String
        var sortOrder: Int
    }
    struct EntryDTO: Codable {
        var id: UUID
        var categoryId: UUID?
        var startTs: Date
        var endTs: Date?
        var notes: String
    }
    var categories: [CategoryDTO]
    var entries: [EntryDTO]
}

enum WebDAVError: Error {
    case badStatus(Int)
}

enum WebDAVClient {
    static func backup(_ payload: BackupPayload, to url: URL, username: String, password: String, session: URLSession = .shared) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(basicAuthHeader(username: username, password: password), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(payload)

        let (_, response) = try await session.data(for: request)
        try assertSuccess(response)
    }

    static func restore(from url: URL, username: String, password: String, session: URLSession = .shared) async throws -> BackupPayload {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(basicAuthHeader(username: username, password: password), forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        try assertSuccess(response)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupPayload.self, from: data)
    }

    private static func assertSuccess(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw WebDAVError.badStatus(status)
        }
    }

    private static func basicAuthHeader(username: String, password: String) -> String {
        let raw = "\(username):\(password)"
        let encoded = Data(raw.utf8).base64EncodedString()
        return "Basic \(encoded)"
    }
}
```

```swift
// App/Services/KeychainStore.swift
import Foundation
import Security

enum KeychainStore {
    private static let service = "com.homarr.timelog.webdav"

    static func save(username: String, password: String, url: String) {
        let payload = try? JSONEncoder().encode(["username": username, "password": password, "url": url])
        guard let data = payload else { return }
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecValueData: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load() -> (username: String, password: String, url: String)? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let dict = try? JSONDecoder().decode([String: String].self, from: data),
              let username = dict["username"], let password = dict["password"], let url = dict["url"]
        else { return nil }
        return (username, password, url)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Build the Settings UI section**

```swift
// App/Views/Settings/WebDAVBackupSection.swift
import SwiftUI
import SwiftData

struct WebDAVBackupSection: View {
    @Environment(\.modelContext) private var context
    @Query private var categories: [Category]
    @Query private var entries: [TimeEntry]

    @State private var urlText: String = KeychainStore.load()?.url ?? ""
    @State private var username: String = KeychainStore.load()?.username ?? ""
    @State private var password: String = ""
    @State private var statusMessage: String = ""
    @State private var showRestoreConfirm = false

    var body: some View {
        Section("WebDAV 备份") {
            TextField("服务器地址", text: $urlText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("用户名", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码", text: $password)

            Button("备份到WebDAV") { Task { await backup() } }
            Button("从WebDAV恢复", role: .destructive) { showRestoreConfirm = true }
                .confirmationDialog("确认覆盖本地数据？", isPresented: $showRestoreConfirm) {
                    Button("确认恢复", role: .destructive) { Task { await restore() } }
                    Button("取消", role: .cancel) {}
                }

            if !statusMessage.isEmpty {
                Text(statusMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func currentPayload() -> BackupPayload {
        BackupPayload(
            categories: categories.map {
                BackupPayload.CategoryDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
            },
            entries: entries.map {
                BackupPayload.EntryDTO(id: $0.id, categoryId: $0.category?.id, startTs: $0.startTs, endTs: $0.endTs, notes: $0.notes)
            }
        )
    }

    private func backup() async {
        guard let url = URL(string: urlText) else { statusMessage = "地址无效"; return }
        KeychainStore.save(username: username, password: password, url: urlText)
        do {
            try await WebDAVClient.backup(currentPayload(), to: url, username: username, password: password)
            statusMessage = "备份成功"
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func restore() async {
        guard let url = URL(string: urlText) else { statusMessage = "地址无效"; return }
        do {
            let payload = try await WebDAVClient.restore(from: url, username: username, password: password)
            for entry in entries { context.delete(entry) }
            for category in categories { context.delete(category) }
            var categoryLookup: [UUID: Category] = [:]
            for dto in payload.categories {
                let category = Category(id: dto.id, name: dto.name, colorHex: dto.colorHex, sortOrder: dto.sortOrder)
                context.insert(category)
                categoryLookup[dto.id] = category
            }
            for dto in payload.entries {
                let entry = TimeEntry(
                    id: dto.id,
                    category: dto.categoryId.flatMap { categoryLookup[$0] },
                    startTs: dto.startTs,
                    endTs: dto.endTs,
                    notes: dto.notes
                )
                context.insert(entry)
            }
            try context.save()
            statusMessage = "恢复成功"
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}
```

- [ ] **Step 6: Build on simulator**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
```
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 7: Commit**

```bash
git add App/Services/KeychainStore.swift App/Services/WebDAVClient.swift App/Views/Settings/WebDAVBackupSection.swift TimeLogTests/WebDAVClientTests.swift
git commit -m "Add manual WebDAV backup/restore"
```

---

## Task 11: Timeline list view (idle start chips, running entry, notes, gaps)

**Files:**
- Create: `App/Services/DayEntries.swift`
- Create: `TimeLogTests/DayEntriesTests.swift`
- Modify: `App/Views/Timeline/TimelineView.swift`
- Create: `App/Views/Timeline/TimelineListView.swift`
- Create: `App/Views/Timeline/EntryEditSheet.swift`

**Interfaces:**
- Consumes: `TimeEntry`, `Category` (Task 2), `TrackingService` (Task 4),
  `TimeFormatting` (Task 3), `WidgetRefresher.refreshAll` (Task 6).
- Produces:
  ```swift
  struct DayGapOrEntry: Identifiable { /* .gap(start, end) or .entry(TimeEntry) */ }
  enum DayEntries {
      static func rows(for day: Date, entries: [TimeEntry], now: Date = .now) -> [DayGapOrEntry]
  }
  ```
  `TimelineListView` renders `DayEntries.rows` and is embedded by
  `TimelineView`, which Task 12/13 extend with grid/week view-mode
  switching (this task hard-codes list-only; the mode switcher itself is
  built in Task 13).

- [ ] **Step 1: Write the failing test**

```swift
// TimeLogTests/DayEntriesTests.swift
import XCTest
@testable import TimeLog

final class DayEntriesTests: XCTestCase {
    func testEmptyDayProducesNoRows() {
        let day = Calendar.current.startOfDay(for: .now)
        XCTAssertTrue(DayEntries.rows(for: day, entries: []).isEmpty)
    }

    func testGapBeforeFirstEntryIsIncluded() {
        let day = Calendar.current.startOfDay(for: .now)
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let entry = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200))

        let rows = DayEntries.rows(for: day, entries: [entry])
        guard case .gap(let start, let end) = rows.first else {
            return XCTFail("expected leading gap, got \(String(describing: rows.first))")
        }
        XCTAssertEqual(start, day)
        XCTAssertEqual(end, day.addingTimeInterval(3600))
    }

    func testGapBetweenTwoEntriesIsIncluded() {
        let day = Calendar.current.startOfDay(for: .now)
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let e1 = TimeEntry(category: cat, startTs: day, endTs: day.addingTimeInterval(3600))
        let e2 = TimeEntry(category: cat, startTs: day.addingTimeInterval(7200), endTs: day.addingTimeInterval(10800))

        let rows = DayEntries.rows(for: day, entries: [e1, e2])
        XCTAssertEqual(rows.count, 3) // entry, gap, entry
        guard case .gap = rows[1] else { return XCTFail("expected gap in the middle") }
    }

    func testRunningEntryProducesNoTrailingGap() {
        let day = Calendar.current.startOfDay(for: .now)
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let running = TimeEntry(category: cat, startTs: day, endTs: nil)

        let rows = DayEntries.rows(for: day, entries: [running], now: day.addingTimeInterval(600))
        XCTAssertEqual(rows.count, 1)
        guard case .entry(let e) = rows[0] else { return XCTFail("expected single running entry row") }
        XCTAssertTrue(e.isRunning)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'DayEntries' in scope`

- [ ] **Step 3: Implement**

```swift
// App/Services/DayEntries.swift
import Foundation

enum DayGapOrEntry: Identifiable {
    case gap(start: Date, end: Date)
    case entry(TimeEntry)

    var id: String {
        switch self {
        case .gap(let start, let end): return "gap-\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)"
        case .entry(let entry): return "entry-\(entry.id.uuidString)"
        }
    }
}

enum DayEntries {
    static func rows(for day: Date, entries: [TimeEntry], now: Date = .now) -> [DayGapOrEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let sorted = entries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? now) > dayStart }
            .sorted { $0.startTs < $1.startTs }

        guard !sorted.isEmpty else { return [] }

        var rows: [DayGapOrEntry] = []
        var cursor = dayStart
        for entry in sorted {
            if entry.startTs > cursor {
                rows.append(.gap(start: cursor, end: entry.startTs))
            }
            rows.append(.entry(entry))
            cursor = entry.endTs ?? min(now, dayEnd)
            if entry.endTs == nil { break } // running entry: nothing follows today
        }
        if let last = sorted.last, last.endTs != nil, cursor < min(now, dayEnd), isSameCalendarDay(day, now) {
            rows.append(.gap(start: cursor, end: min(now, dayEnd)))
        }
        return rows
    }

    private static func isSameCalendarDay(_ a: Date, _ b: Date) -> Bool {
        Calendar.current.isDate(a, inSameDayAs: b)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Build the list view + entry edit sheet**

```swift
// App/Views/Timeline/EntryEditSheet.swift
import SwiftUI
import SwiftData

struct EntryEditSheet: View {
    @Bindable var entry: TimeEntry
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var body: some View {
        NavigationStack {
            Form {
                Section("开始 / 结束") {
                    DatePicker("开始", selection: $entry.startTs, displayedComponents: [.hourAndMinute])
                    if entry.endTs != nil {
                        DatePicker("结束", selection: Binding(
                            get: { entry.endTs ?? entry.startTs },
                            set: { entry.endTs = $0 }
                        ), displayedComponents: [.hourAndMinute])
                    }
                }
                Section("分类") {
                    Picker("分类", selection: Binding(
                        get: { entry.category?.id },
                        set: { newId in entry.category = categories.first { $0.id == newId } }
                    )) {
                        ForEach(categories) { category in
                            Text(category.name).tag(Optional(category.id))
                        }
                    }
                }
                Section("备注") {
                    TextField("备注…自动保存", text: $entry.notes)
                }
                Button("删除该记录", role: .destructive) {
                    context.delete(entry)
                    try? context.save()
                    dismiss()
                }
            }
            .navigationTitle("编辑记录")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { try? context.save(); dismiss() }
                }
            }
        }
    }
}
```

```swift
// App/Views/Timeline/TimelineListView.swift
import SwiftUI
import SwiftData

struct TimelineListView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @State private var editingEntry: TimeEntry?

    private var rows: [DayGapOrEntry] {
        DayEntries.rows(for: day, entries: allEntries)
    }

    var body: some View {
        List {
            ForEach(rows) { row in
                switch row {
                case .gap(let start, let end):
                    Button {
                        let entry = TimeEntry(category: categories.first, startTs: start, endTs: end, notes: "")
                        context.insert(entry)
                        try? context.save()
                        editingEntry = entry
                    } label: {
                        Text("未记录 · \(TimeFormatting.fmtDur(end.timeIntervalSince(start) * 1000))")
                            .foregroundStyle(.secondary)
                    }
                case .entry(let entry):
                    Button { editingEntry = entry } label: {
                        HStack {
                            Circle().fill(Color(hex: entry.category?.colorHex ?? "#8B8F97")).frame(width: 8, height: 8)
                            VStack(alignment: .leading) {
                                Text(entry.category?.name ?? "未分类")
                                if !entry.notes.isEmpty {
                                    Text(entry.notes).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(TimeFormatting.fmtClock((entry.endTs ?? .now).timeIntervalSince(entry.startTs) * 1000))
                                .monospacedDigit()
                        }
                    }
                }
            }

            if TrackingService.runningEntry(in: context) != nil {
                Button("■ 完成本项，记录下一项") {
                    TrackingService.stop(in: context)
                    WidgetRefresher.refreshAll(context: context)
                }
            } else {
                Section("点击下方分类，开始不间断记录") {
                    ForEach(categories) { category in
                        Button(category.name) {
                            TrackingService.start(category: category, in: context)
                            WidgetRefresher.refreshAll(context: context)
                        }
                        .tint(Color(hex: category.colorHex))
                    }
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
    }
}
```

- [ ] **Step 6: Wire the list view into TimelineView (view-mode switch added in Task 13; hard-code list for now)**

```swift
// App/Views/Timeline/TimelineView.swift
import SwiftUI

struct TimelineView: View {
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack {
            TimelineListView(day: selectedDay)
                .navigationTitle("时间线")
        }
    }
}
```

- [ ] **Step 7: Build and screenshot on simulator**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
xcrun simctl install booted "$(find ~/Library/Developer/Xcode/DerivedData -type d -name 'TimeLog.app' -path '*Debug-iphonesimulator*' | head -1)"
xcrun simctl launch booted com.homarr.timelog
sleep 2
xcrun simctl io booted screenshot /tmp/timelog_task11_list.png
```
Expected: `** BUILD SUCCEEDED **`; screenshot shows the idle-start category
buttons; tapping one (via `xcrun simctl` isn't scriptable for taps, so this
tap is verified manually/visually per Task 18) starts a running-entry row.

- [ ] **Step 8: Commit**

```bash
git add App/Services/DayEntries.swift App/Views/Timeline TimeLogTests/DayEntriesTests.swift
git commit -m "Add Timeline list view: idle start chips, running entry, gaps, notes"
```

---

## Task 12: Timeline grid view (hour rows, granularity, drag to create/edit)

**Files:**
- Create: `App/Services/GranularitySnapping.swift`
- Create: `TimeLogTests/GranularitySnappingTests.swift`
- Create: `App/Views/Timeline/TimelineGridView.swift`

**Interfaces:**
- Consumes: `TimeEntry`, `Category` (Task 2), `TimeFormatting` (Task 3).
- Produces: `enum GranularitySnapping { static func snap(minute: Int, granularity: Int) -> Int }` (pure minute-snapping logic used by the grid's drag gesture); `TimelineGridView(day:)`, added as a second view mode in Task 13.

- [ ] **Step 1: Write the failing test**

```swift
// TimeLogTests/GranularitySnappingTests.swift
import XCTest
@testable import TimeLog

final class GranularitySnappingTests: XCTestCase {
    func testSnapsToNearestGranularityMultiple() {
        XCTAssertEqual(GranularitySnapping.snap(minute: 7, granularity: 5), 5)
        XCTAssertEqual(GranularitySnapping.snap(minute: 8, granularity: 5), 10)
        XCTAssertEqual(GranularitySnapping.snap(minute: 22, granularity: 15), 15)
    }

    func testClampsToDayBounds() {
        XCTAssertEqual(GranularitySnapping.snap(minute: -5, granularity: 15), 0)
        XCTAssertEqual(GranularitySnapping.snap(minute: 1450, granularity: 15), 1440)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog && xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30`
Expected: FAIL — `Cannot find 'GranularitySnapping' in scope`

- [ ] **Step 3: Implement**

```swift
// App/Services/GranularitySnapping.swift
import Foundation

enum GranularitySnapping {
    static func snap(minute: Int, granularity: Int) -> Int {
        let clamped = max(0, min(1440, minute))
        let snapped = Int((Double(clamped) / Double(granularity)).rounded()) * granularity
        return max(0, min(1440, snapped))
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -40`
Expected: `** TEST SUCCEEDED **`

- [ ] **Step 5: Build the grid view**

```swift
// App/Views/Timeline/TimelineGridView.swift
import SwiftUI
import SwiftData

struct TimelineGridView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]

    @State private var granularity: Int = 15
    @State private var dragStartMinute: Int?
    @State private var dragCurrentMinute: Int?
    @State private var editingEntry: TimeEntry?

    private let hourHeight: CGFloat = 44
    private let granularityPresets = [5, 10, 15, 20, 30, 60]

    private var dayEntries: [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("精细度", selection: $granularity) {
                ForEach(granularityPresets, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            HStack {
                                Text("\(hour)").font(.caption2).frame(width: 24, alignment: .trailing)
                                Divider()
                            }
                            .frame(height: hourHeight)
                        }
                    }

                    ForEach(dayEntries) { entry in
                        blockView(for: entry)
                    }

                    if let start = dragStartMinute, let current = dragCurrentMinute {
                        dragPreview(start: start, current: current)
                    }
                }
                .gesture(dragGesture)
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
    }

    private func yOffset(forMinute minute: Int) -> CGFloat {
        CGFloat(minute) / 60 * hourHeight
    }

    private func minute(forEntry entry: TimeEntry, dayStart: Date) -> (start: Int, end: Int) {
        let start = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let end = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
        return (start, end)
    }

    private func blockView(for entry: TimeEntry) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let (startMin, endMin) = minute(forEntry: entry, dayStart: dayStart)
        return Rectangle()
            .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
            .frame(height: max(4, yOffset(forMinute: endMin) - yOffset(forMinute: startMin)))
            .overlay(Text(entry.category?.name ?? "").font(.caption2).foregroundStyle(.white).padding(2), alignment: .topLeading)
            .offset(x: 32, y: yOffset(forMinute: startMin))
            .onTapGesture { editingEntry = entry }
    }

    private func dragPreview(start: Int, current: Int) -> some View {
        let startMin = min(start, current)
        let endMin = max(start, current)
        return Rectangle()
            .fill(Color.accentColor.opacity(0.4))
            .frame(height: max(4, yOffset(forMinute: endMin) - yOffset(forMinute: startMin)))
            .offset(x: 32, y: yOffset(forMinute: startMin))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let minute = Int(value.startLocation.y / hourHeight * 60)
                let currentMinute = Int(value.location.y / hourHeight * 60)
                dragStartMinute = GranularitySnapping.snap(minute: minute, granularity: granularity)
                dragCurrentMinute = GranularitySnapping.snap(minute: currentMinute, granularity: granularity)
            }
            .onEnded { _ in
                guard let start = dragStartMinute, let current = dragCurrentMinute, start != current else {
                    dragStartMinute = nil; dragCurrentMinute = nil
                    return
                }
                let dayStart = Calendar.current.startOfDay(for: day)
                let startMin = min(start, current), endMin = max(start, current)
                let entry = TimeEntry(
                    category: categories.first,
                    startTs: dayStart.addingTimeInterval(Double(startMin) * 60),
                    endTs: dayStart.addingTimeInterval(Double(endMin) * 60),
                    notes: ""
                )
                context.insert(entry)
                try? context.save()
                dragStartMinute = nil
                dragCurrentMinute = nil
                editingEntry = entry
            }
    }
}
```

- [ ] **Step 6: Build on simulator**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
```
Expected: `** BUILD SUCCEEDED **` (not yet wired into the tab — Task 13
adds the view-mode switch and screenshots both modes together)

- [ ] **Step 7: Commit**

```bash
git add App/Services/GranularitySnapping.swift App/Views/Timeline/TimelineGridView.swift TimeLogTests/GranularitySnappingTests.swift
git commit -m "Add Timeline grid view: hour rows, granularity control, drag to create"
```

---

## Task 13: Timeline week view + view-mode switch + date navigation

**Files:**
- Create: `App/Views/Timeline/TimelineWeekView.swift`
- Create: `App/Views/Timeline/WeekStripView.swift`
- Modify: `App/Views/Timeline/TimelineView.swift`

**Interfaces:**
- Consumes: `TimeEntry`, `Category` (Task 2), `TimelineListView` (Task
  11), `TimelineGridView` (Task 12).
- Produces: final `TimelineView` with a 3-way grid/list/week switch (icon
  button, cycling) and a 7-day week strip + "今天" button for date
  navigation, matching the source app's `weekStripRowStyle` /
  `toggleLogView` behavior.

- [ ] **Step 1: Build the week strip**

```swift
// App/Views/Timeline/WeekStripView.swift
import SwiftUI

struct WeekStripView: View {
    @Binding var selectedDay: Date

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay) // 1 = Sunday
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        HStack {
            Button("‹") { selectedDay = Calendar.current.date(byAdding: .day, value: -7, to: selectedDay) ?? selectedDay }
            ForEach(weekDays, id: \.self) { day in
                Button {
                    selectedDay = day
                } label: {
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                        Text(day.formatted(.dateTime.day()))
                            .font(.caption)
                            .fontWeight(Calendar.current.isDate(day, inSameDayAs: selectedDay) ? .bold : .regular)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Button("›") { selectedDay = Calendar.current.date(byAdding: .day, value: 7, to: selectedDay) ?? selectedDay }
        }
    }
}
```

```swift
// App/Views/Timeline/TimelineWeekView.swift
import SwiftUI
import SwiftData

struct TimelineWeekView: View {
    let selectedDay: Date
    @Query private var allEntries: [TimeEntry]

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay)
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 4) {
                ForEach(weekDays, id: \.self) { day in
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.day())).font(.caption2)
                        ForEach(entries(for: day)) { entry in
                            Rectangle()
                                .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
                                .frame(height: max(4, (entry.endTs ?? .now).timeIntervalSince(entry.startTs) / 60))
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func entries(for day: Date) -> [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }
}
```

- [ ] **Step 2: Wire the 3-way switch into TimelineView**

```swift
// App/Views/Timeline/TimelineView.swift
import SwiftUI

private enum TimelineMode: String, CaseIterable {
    case grid, list, week

    var next: TimelineMode {
        switch self {
        case .grid: return .list
        case .list: return .week
        case .week: return .grid
        }
    }

    var iconName: String {
        switch self {
        case .grid: return "list.bullet"
        case .list: return "square.grid.2x2"
        case .week: return "rectangle.split.3x1"
        }
    }
}

struct TimelineView: View {
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: TimelineMode = .grid

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .grid:
                    TimelineGridView(day: selectedDay)
                case .list:
                    TimelineListView(day: selectedDay)
                case .week:
                    TimelineWeekView(selectedDay: selectedDay)
                }
            }
            .navigationTitle("时间线")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        mode = mode.next
                    } label: {
                        Image(systemName: mode.iconName)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                }
            }
        }
    }
}
```

- [ ] **Step 3: Build, install, launch, screenshot all three modes**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
xcrun simctl install booted "$(find ~/Library/Developer/Xcode/DerivedData -type d -name 'TimeLog.app' -path '*Debug-iphonesimulator*' | head -1)"
xcrun simctl launch booted com.homarr.timelog
sleep 2
xcrun simctl io booted screenshot /tmp/timelog_task13_grid.png
```
Expected: `** BUILD SUCCEEDED **`; screenshot shows the grid view with the
week strip and granularity segmented control on top. (Cycling to list/week
and re-screenshotting is done manually in Task 18's end-to-end pass, since
tapping the mode-switch button isn't scriptable via `simctl`.)

- [ ] **Step 4: Commit**

```bash
git add App/Views/Timeline
git commit -m "Add Timeline week view, 3-way view-mode switch, week strip navigation"
```

---

## Task 14: Home Screen widget (small + medium, interactive category grid)

**Files:**
- Modify: `TimeLogWidget/TimeLogWidgetBundle.swift`
- Create: `TimeLogWidget/TimeLogHomeWidget.swift`
- Create: `TimeLogWidget/TimeLogWidgetViews.swift`
- Delete: the `EmptyWidgetPlaceholder`/`EmptyProvider`/`EmptyEntry` from Task 1

**Interfaces:**
- Consumes: `ModelContainerFactory.makeShared()` (Task 2),
  `TrackingService` (Task 4), `TimeFormatting` (Task 3),
  `StartCategoryIntent`/`StopTrackingIntent` (Task 7).
- Produces: `TimeLogHomeWidget: Widget` registered in
  `TimeLogWidgetBundle`, small + medium families.

- [ ] **Step 1: Write the widget entry/provider/views**

```swift
// TimeLogWidget/TimeLogHomeWidget.swift
import WidgetKit
import SwiftData
import Foundation

struct TimeLogWidgetEntry: TimelineEntry {
    let date: Date
    let categoryName: String
    let categoryColorHex: String
    let isRunning: Bool
    let elapsedMs: Double
    let remainingMs: Double
    let categories: [(id: UUID, name: String, colorHex: String)]
}

struct TimeLogWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TimeLogWidgetEntry {
        TimeLogWidgetEntry(date: .now, categoryName: "未在记录", categoryColorHex: "#8B8F97", isRunning: false, elapsedMs: 0, remainingMs: 86_400_000, categories: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (TimeLogWidgetEntry) -> Void) {
        completion(buildEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimeLogWidgetEntry>) -> Void) {
        let entry = buildEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 1, to: .now) ?? .now.addingTimeInterval(60)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func buildEntry() -> TimeLogWidgetEntry {
        let container = ModelContainerFactory.makeShared()
        let modelContext = ModelContext(container)
        let categories = (try? modelContext.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let running = TrackingService.runningEntry(in: modelContext)
        let remaining = TrackingService.remainingMs(for: .now, in: modelContext)

        return TimeLogWidgetEntry(
            date: .now,
            categoryName: running?.category?.name ?? "未在记录",
            categoryColorHex: running?.category?.colorHex ?? "#8B8F97",
            isRunning: running != nil,
            elapsedMs: running.map { Date.now.timeIntervalSince($0.startTs) * 1000 } ?? 0,
            remainingMs: remaining,
            categories: categories.map { ($0.id, $0.name, $0.colorHex) }
        )
    }
}

struct TimeLogHomeWidget: Widget {
    let kind = "TimeLogHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TimeLogWidgetProvider()) { entry in
            TimeLogWidgetView(entry: entry)
        }
        .configurationDisplayName("TimeLog")
        .description("显示当前分类与已用时长，点击分类直接切换记录。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
```

```swift
// TimeLogWidget/TimeLogWidgetViews.swift
import SwiftUI
import WidgetKit

struct TimeLogWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TimeLogWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(Color(hex: entry.categoryColorHex)).frame(width: 8, height: 8)
                Text(entry.categoryName).font(.subheadline).bold()
                Spacer()
                Text(TimeFormatting.fmtClock(entry.elapsedMs)).font(.subheadline).monospacedDigit()
            }
            Text("今剩 \(TimeFormatting.fmtDur(entry.remainingMs))")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if family == .systemMedium {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(entry.categories, id: \.id) { category in
                        Button(intent: makeIntent(categoryId: category.id)) {
                            Text(category.name)
                                .font(.caption2)
                                .lineLimit(1)
                                .padding(4)
                                .frame(maxWidth: .infinity)
                                .background(Color(hex: category.colorHex))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding()
    }

    private func makeIntent(categoryId: UUID) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.categoryId = categoryId.uuidString
        return intent
    }
}
```

- [ ] **Step 2: Register the widget and remove the Task 1 placeholder**

```swift
// TimeLogWidget/TimeLogWidgetBundle.swift
import WidgetKit
import SwiftUI

@main
struct TimeLogWidgetBundle: WidgetBundle {
    var body: some Widget {
        TimeLogHomeWidget()
    }
}
```

- [ ] **Step 3: Build the widget extension scheme**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -30
```
Expected: `** BUILD SUCCEEDED **` (widget extension embeds into the app
target build)

- [ ] **Step 4: Install app, add widget to Home Screen via simulator, screenshot**

Run:
```bash
xcrun simctl install booted "$(find ~/Library/Developer/Xcode/DerivedData -type d -name 'TimeLog.app' -path '*Debug-iphonesimulator*' | head -1)"
xcrun simctl launch booted com.homarr.timelog
sleep 2
xcrun simctl io booted screenshot /tmp/timelog_task14_app.png
```
Expected: app launches fine with the widget extension embedded (confirms
no crash from the extension being bundled). Actually placing the widget on
the simulator's Home Screen and confirming it renders/taps correctly is a
manual step in Task 18 (requires interacting with the Home Screen "jiggle
mode" + widget gallery, not scriptable via `simctl`).

- [ ] **Step 5: Commit**

```bash
git add TimeLogWidget
git commit -m "Add Home Screen widget: small/medium, interactive category grid"
```

---

## Task 15: Live Activity + Dynamic Island

**Files:**
- Modify: `TimeLogWidget/TimeLogWidgetBundle.swift`
- Create: `TimeLogWidget/TimeLogLiveActivity.swift`
- Modify: `App/Info.plist` settings in `project.yml` (add
  `NSSupportsLiveActivities`)

**Interfaces:**
- Consumes: `TimeLogActivityAttributes` (Task 5), `TimeFormatting` (Task
  3), `StartCategoryIntent`/`StopTrackingIntent` (Task 7), shared
  `ModelContainer` (Task 2, to populate the category grid buttons — Live
  Activity content state only carries the *running* category, so the
  full category list for the button grid is fetched live inside the
  Live Activity view).
- Produces: `TimeLogLiveActivity: Widget` (an `ActivityConfiguration`)
  registered in the widget bundle, rendering compact/expanded Dynamic
  Island and the Lock Screen presentation.

- [ ] **Step 1: Enable Live Activities in Info.plist via project.yml**

Modify the `TimeLog` target's `settings.base` in `project.yml` to add:

```yaml
        INFOPLIST_KEY_NSSupportsLiveActivities: YES
```

(Insert alongside the existing `INFOPLIST_KEY_*` lines from Task 1.)

- [ ] **Step 2: Implement the Live Activity widget**

```swift
// TimeLogWidget/TimeLogLiveActivity.swift
import ActivityKit
import WidgetKit
import SwiftUI
import SwiftData

struct TimeLogLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimeLogActivityAttributes.self) { context in
            LiveActivityLockScreenView(state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Circle().fill(Color(hex: context.state.categoryColorHex)).frame(width: 10, height: 10)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(elapsedText(from: context.state.startTs))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveActivityExpandedBottomView(state: context.state)
                }
            } compactLeading: {
                Circle().fill(Color(hex: context.state.categoryColorHex)).frame(width: 10, height: 10)
            } compactTrailing: {
                Text(context.state.categoryName)
                    .font(.caption2)
                    .lineLimit(1)
            } minimal: {
                Circle().fill(Color(hex: context.state.categoryColorHex))
            }
        }
    }

    private func elapsedText(from start: Date) -> String {
        TimeFormatting.fmtClock(Date.now.timeIntervalSince(start) * 1000)
    }
}

struct LiveActivityLockScreenView: View {
    let state: TimeLogActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(Color(hex: state.categoryColorHex)).frame(width: 10, height: 10)
                Text(state.categoryName).font(.headline)
                Spacer()
                Text(TimeFormatting.fmtClock(Date.now.timeIntervalSince(state.startTs) * 1000))
                    .monospacedDigit()
            }
            Text("今剩 \(TimeFormatting.fmtDur(state.remainingMs))")
                .font(.caption)
                .foregroundStyle(.secondary)
            LiveActivityExpandedBottomView(state: state)
        }
        .padding()
        .activityBackgroundTint(.black)
    }
}

struct LiveActivityExpandedBottomView: View {
    let state: TimeLogActivityAttributes.ContentState

    private var categories: [(id: UUID, name: String, colorHex: String)] {
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let fetched = (try? context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        return fetched.map { ($0.id, $0.name, $0.colorHex) }
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
            ForEach(categories, id: \.id) { category in
                Button(intent: startIntent(for: category.id)) {
                    Text(category.name)
                        .font(.caption2)
                        .lineLimit(1)
                        .padding(4)
                        .frame(maxWidth: .infinity)
                        .background(category.id == state.categoryId ? Color(hex: category.colorHex) : Color(hex: category.colorHex).opacity(0.5))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(.white, lineWidth: category.id == state.categoryId ? 2 : 0)
                        )
                }
                .buttonStyle(.plain)
            }
            Button(intent: StopTrackingIntent()) {
                Text("■ 停止")
                    .font(.caption2)
                    .padding(4)
                    .frame(maxWidth: .infinity)
                    .background(Color.red)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
    }

    private func startIntent(for categoryId: UUID) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.categoryId = categoryId.uuidString
        return intent
    }
}
```

- [ ] **Step 3: Register the Live Activity in the widget bundle**

```swift
// TimeLogWidget/TimeLogWidgetBundle.swift
import WidgetKit
import SwiftUI

@main
struct TimeLogWidgetBundle: WidgetBundle {
    var body: some Widget {
        TimeLogHomeWidget()
        TimeLogLiveActivity()
    }
}
```

- [ ] **Step 4: Build**

Run:
```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -30
```
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 5: Commit**

```bash
git add TimeLogWidget/TimeLogLiveActivity.swift TimeLogWidget/TimeLogWidgetBundle.swift project.yml
git commit -m "Add Live Activity: Dynamic Island compact/expanded + Lock Screen"
```

---

## Task 16: End-to-end manual verification on simulator

**Files:** none (verification only).

- [ ] **Step 1: Fresh install and launch**

```bash
cd /Users/lilyxia99_mac_mini/Documents/Developer/timeLog
xcrun simctl uninstall booted com.homarr.timelog 2>/dev/null || true
xcodegen generate
xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build 2>&1 | tail -20
xcrun simctl install booted "$(find ~/Library/Developer/Xcode/DerivedData -type d -name 'TimeLog.app' -path '*Debug-iphonesimulator*' | head -1)"
xcrun simctl launch booted com.homarr.timelog
```

- [ ] **Step 2: Manually verify in the Simulator app window** (interactive
  taps — drive via the Simulator UI directly, not `simctl`):
  1. 时间线 tab, idle state → tap "玩手机" → confirm a running row appears
     with a live-updating clock.
  2. Swipe up to the Home Screen (Cmd+Shift+H), long-press to enter jiggle
     mode, tap "+", search "TimeLog", add the medium widget → confirm it
     shows the running category, live elapsed clock, and category grid;
     tap a different category on the widget → confirm the app's list view
     reflects the switch without opening the app.
  3. Pull down Notification Center / check the Dynamic Island area at the
     top → confirm the compact Live Activity shows category + elapsed
     clock; long-press/tap it to expand → confirm the full grid + "今剩" +
     stop button render and a category tap switches tracking live.
  4. Tap "■ 停止" in the expanded Live Activity → confirm the Live Activity
     dismisses and the app's list view shows no running entry.
  5. 设置 tab → rename a category, change its color, reorder it, delete
     one, add one → confirm the Timeline chip grid picks up the changes
     immediately.
  6. WebDAV section → enter a real or local test WebDAV URL, tap "备份到
     WebDAV" → confirm the status line shows success or a clear error.

- [ ] **Step 3: Run the full test suite one final time**

Run: `xcodebuild -project TimeLog.xcodeproj -scheme TimeLog -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -50`
Expected: `** TEST SUCCEEDED **`, all tests from Tasks 2–13 passing.

- [ ] **Step 4: Commit any fixes found during manual verification**

```bash
git add -A
git commit -m "Fix issues found during end-to-end simulator verification"
```
(Only if fixes were needed — skip if step 2 passed clean.)

---

## Self-Review Notes

- **Spec coverage:** Timeline tab (grid/list/week) → Tasks 11–13. Settings/
  category management → Task 9. Home Screen widget → Task 14. Live
  Activity/Dynamic Island → Task 15. Manual WebDAV backup → Task 10.
  Default categories/colors and remaining-time formula → Tasks 2–4,
  ported verbatim from the source app. Testing on simulator without a paid
  account → Tasks 1, 8, 11, 13, 14, 16. Plan/Stats tabs and data import
  are out of scope per the spec and intentionally have no tasks here.
- **Type consistency:** `TrackingService`, `WidgetRefresher`,
  `TimeFormatting`, `DayEntries`, `GranularitySnapping`, `CategoryOrdering`,
  `WebDAVClient`/`BackupPayload`, `StartCategoryIntent`/
  `StopTrackingIntent`, and `TimeLogActivityAttributes` are each defined
  once (Tasks 2–10) and consumed by name-identical signatures in every
  later task (14–16).
