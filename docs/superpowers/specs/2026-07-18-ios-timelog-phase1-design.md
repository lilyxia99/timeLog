# Homarr TimeLog — iOS App, Phase 1 Design

## Background

The existing app is a Chinese-language time-tracking web prototype (a Claude
"Design Center" artifact, `TimeLog.dc.html` + `support.js`) with a dark UI,
color-coded categories, and four tabs: 时间线 (timeline: grid/list/week views),
计划 (plan: schedule + recurring todos), 统计 (stats: pie chart + notes feed),
and 小组件 (widget) — the last of which is currently just an in-app *preview*
mockup of a widget, not a real one. Data lives only in browser localStorage.

The user wants a native iOS app with **real** Home Screen widgets and a
**Dynamic Island / Live Activity** that mirrors the widget preview: current
category, live elapsed time, remaining time in the day, and a tappable grid
of categories to switch tracking directly from the Lock Screen / Dynamic
Island / widget — no need to open the app.

This project is too large for a single spec, so it is split into phases:

- **Phase 1 (this spec)**: foundation + Timeline tab + Settings +
  Home Screen widget + Live Activity/Dynamic Island + manual WebDAV backup.
- **Phase 2 (future)**: 计划 (Plan) tab — schedule grid, plan/actual overlay,
  recurring todos.
- **Phase 3 (future)**: 统计 (Stats) tab — pie chart, notes waterfall.
- **Explicitly deferred, no committed phase**: importing old web/localStorage
  data, iCloud/CloudKit sync, Lock Screen accessory widgets (stretch-only in
  Phase 1 if time allows).

## Goals

- Track time against user-defined categories with one tap, from the app, a
  Home Screen widget, or the Lock Screen/Dynamic Island — with zero
  navigation required to switch categories.
- Live Activity auto-starts when tracking starts and shows a live-updating
  elapsed clock without polling.
- Visual/interaction parity with the original web app's Timeline tab (grid,
  list, week views) and category settings.
- Manual, on-demand backup/restore of local data to a user-supplied WebDAV
  server (no auto-sync, no conflict resolution).

## Non-goals (Phase 1)

- Plan tab, Stats tab, data import from the old web export, iCloud sync,
  automatic/background WebDAV sync, App Store distribution.

## Architecture

- **SwiftUI** app, minimum deployment target **iOS 17.0** (required for
  interactive App Intents buttons in widgets/Live Activities).
- **SwiftData** for persistence, single store shared via an **App Group**
  container across three targets:
  1. Main app
  2. WidgetKit extension (Home Screen widgets)
  3. Live Activity (ActivityKit), hosted in the widget extension bundle per
     Apple's standard setup
- **App Intents** implement the "switch category" and "stop tracking"
  actions. These intents are invoked directly from widget/Live Activity
  buttons: they write to the shared SwiftData store, then trigger
  `WidgetCenter.shared.reloadAllTimelines()` and `Activity.update(...)` so
  everything reflects the change immediately, without launching the app.
- No paid Apple Developer account is required for any of this — App Groups,
  WidgetKit, and ActivityKit all work under free personal-team signing for
  simulator and on-device (7-day) testing.

## Data Model

```
Category
  id: UUID
  name: String
  colorHex: String
  sortOrder: Int

TimeEntry
  id: UUID
  category: Category (relationship)
  startTs: Date
  endTs: Date?         // nil = currently running
  notes: String
```

Seeded on first launch with the original app's 10 default categories and
colors (creation/work/wellness/life/study/commute/phone/fun/sleep/dog —
exact Chinese names and hex values carried over from the source app), fully
editable afterward via Settings.

Derived values (computed, not stored):
- **Elapsed** (running entry) = now − startTs
- **今剩 (remaining)** = 24h − sum of all entries' durations for the
  selected day (running entry counted up to now), floored at 0 — same
  formula as the original web app.

## Main App UI (Phase 1: 2 tabs)

### 时间线 (Timeline) tab
- Week strip navigation (‹ 7 days ›) + tap-to-open calendar picker for
  jumping to any date.
- **Grid view**: 24 hour rows, colored time blocks positioned at adjustable
  granularity (preset buttons 5/10/15/20/30/60 min + slider), tap a block to
  edit start/end/category/notes, drag on empty space to create a new entry,
  drag block edges to resize. Category palette shown alongside for quick
  entry creation.
- **List view**: chronological list of entries for the day with duration,
  category tag, inline note field (autosaves on change), gaps between
  entries rendered as tappable "未记录" rows to backfill. When idle (nothing
  running), a category chip grid ("点击下方分类，开始不间断记录") starts
  tracking on tap.
- **Week view**: 7-day heatmap-style grid of the whole week at once.
- View switcher cycles grid → list → week (icon button, top right).
- Starting a category always ends whichever entry is currently running
  first (single-running-entry invariant, matching the source app).

### 设置 (Settings) tab
- Category list: add / rename / reorder (up/down) / delete, color assigned
  from the same fixed palette used by the original app.
- WebDAV backup section (see below).

## Widget / Live Activity / Dynamic Island

### Live Activity (ActivityKit)
- Starts automatically the instant a category starts tracking; ends when
  tracking stops (no running entry).
- **Dynamic Island — compact**: category name + live elapsed clock (e.g.
  "玩手机 0:08"), matching the reference screenshot.
- **Dynamic Island — expanded** and **Lock Screen banner** (same content,
  ActivityKit renders both from one view): category name + dot, live
  elapsed clock, "今剩" remaining, full tappable category grid (App
  Intent-backed — tapping switches category immediately, ends previous
  entry), and a stop button (ends tracking, no new entry starts, Live
  Activity ends).
- Elapsed time uses SwiftUI `Text(timerInterval:)` for live ticking with no
  polling/refresh calls needed.

### Home Screen widget (WidgetKit)
- **Small**: current category name + live elapsed clock + remaining time,
  tap opens the app (no room for the category grid).
- **Medium**: same status row plus the tappable category grid (App
  Intent-backed, same switch/stop behavior as the Live Activity).
- Replaces the old in-app "小组件" preview tab entirely — that tab is
  removed from the ported app since it's now a real widget.

### Stretch (only if time allows within Phase 1)
- Lock Screen accessory widgets (accessoryRectangular/accessoryCircular) —
  lower priority since the Live Activity already covers the Lock Screen
  while actively tracking.

## WebDAV Backup (manual, Phase 1)

- Settings screen: WebDAV server URL + username + password fields (password
  stored in Keychain, not SwiftData).
- **备份到WebDAV**: serializes all categories + entries to JSON, `PUT`s to
  the configured URL.
- **从WebDAV恢复**: `GET`s the JSON and replaces local data — destructive,
  shows a confirmation dialog before overwriting.
- No automatic/background sync, no conflict resolution/merging — purely a
  manual snapshot save/restore, triggered by explicit user action.

## Testing Plan

- Primary development/verification loop: iOS Simulator (iPhone 16 Pro, which
  supports Dynamic Island simulation) — build, run, and manually exercise:
  starting/stopping tracking, category switching from widget/Live
  Activity/app, grid/list/week views, WebDAV backup/restore against a test
  server.
- No paid developer account or physical device is required to fully verify
  this phase. On-device testing (if desired later) works with free
  personal-team signing (7-day reinstall cycle).

## Open Questions / Risks

- None blocking — all major decisions (scope, persistence, sync approach,
  interactivity level, testing approach) were confirmed with the user during
  brainstorming.
