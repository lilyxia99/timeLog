# TimeLog Overview

TimeLog is a SwiftUI and SwiftData iOS time-tracking app with timeline, plan,
statistics, goals, widgets, Live Activities, and calendar subscriptions.

## Calendar subscriptions

- Supports ICS, device calendars, Outlook, and Notion database subscriptions.
- Imported events can be completed locally; Notion completion changes are
  written back in the background.
- Notion events can edit title, date, time, and all-day status from TimeLog;
  local changes appear immediately and are then written back to Notion.
- Saved Notion subscriptions expose separate Token (key) and property/filter
  (sliders) entries. Token management opens a Keychain-only sheet; the
  property/filter editor never asks for, or displays, the token.
- The Notion property editor can additionally select any number of database
  properties for display. Their current values are refreshed locally and shown
  in each subscribed task's detail sheet, without writing those values back.
- Reopening a Notion subscription preserves every saved filter choice,
  including multi-selected status/select values. The chosen Notion completion
  checkbox or completed status is also reflected as the local completed state
  in Plan & Changes whenever the subscription refreshes.
- Every imported event can have a private TimeLog category, without altering
  its source calendar. Categorized events have a play/stop control and their
  recorded time is summarized across matching recurring occurrences.
- All-day and multi-day events appear in the Plan & Changes todo-area dropdown
  so multiple events never overlap or block one another's tap targets.
- Dragging an all-day or multi-day Notion task into a concrete grid slot
  collapses its date range to that day immediately, removing it from all other
  days locally before the background Notion update finishes.
- Timed Notion ranges that cross days render as correct daily slices in Plan &
  Changes. Once a TimeLog date write has been acknowledged, a later manual
  edit in Notion takes precedence on the next refresh.
- A Notion task's Plan & Changes detail page includes a confirmed delete
  action: it removes the local item immediately and moves the corresponding
  Notion page to Trash in the background.
- A Notion subscription may select a numeric "actual duration" property.
  Linking a completed actual block writes the linked total in minutes; a
  running linked block writes once when it ends.

## Widgets

- The Today Todo widget combines plans, imported calendar events, and plain
  todos. Pending time-bound items are ordered by their actual start time;
  imported events can be checked off directly in the widget.
- The large Plan & Changes widget shows the next item on its own wrap-capable
  row below the title and date, then displays the two time columns.
- Goal widgets show accumulated medal icons beside a goal title in every
  display mode. Repeatable daily, weekly, or monthly rules generate one award
  for every qualifying period; the widget only counts awards in its currently
  displayed month / selected compact range.

## Goals and medals

- Time-based medals can be awarded for either recording **at least** a chosen
  number of minutes or keeping a concrete day, week, or month **at or below**
  a chosen minute cap. Completion-count medals use the same at-least / at-most
  comparison where a quantity rule is selected.
- Quantity medals can add a second condition joined by **且** or **或**, within
  the same selected day/week/month range. This supports bounded targets such
  as “at least 30 and at most 60 minutes in one day.”

## Navigation

Timeline and Plan views provide a compact date picker beside **今天** for
jumping directly to a chosen date. Their shared week strip arrows jump to the
adjacent week's edge: previous Sunday on the left and next Monday on the right,
regardless of the currently selected weekday.

## Notes and links

- Long notes use a fixed, scrollable editor viewport on every edit, including
  reopening an existing note after leaving it; layout measurement preserves
  the text editor's scroll position instead of snapping it back upward, and
  the half-sheet gives scroll gestures to the editor before handling a detent.
  The scrolling editor renders the full editable text inside a separate UIKit
  scroll viewport, so reopening saved long text and the timeline's per-second
  refresh cannot reset the user's scroll position.
- The note editor keeps scrolling inside its fixed viewport without artificial
  trailing space, so adding a wrapped line does not make UIKit jump past the
  note. Note requests replace stale routing state, preserving both single-tap
  and double-tap entry points.
- The shared note panel clears its presentation request whenever it disappears,
  so later single-tap and double-tap note edits remain available after closing
  a nested detail sheet.
- The note panel has an explicit **换行** control beside **保存**. It inserts a
  line break at the current caret position, including on keyboards where
  Shift+Return cannot be detected reliably.
- In Plan & Changes link mode, pairing a subscribed event with an actual time
  block appends the subscription description to the end of that actual record's
  note (without changing the remote calendar).

## Shortcuts

- **开始待办计时** lists only existing repeating and irregular todos with a
  category. Running it stops any previous timer, starts the selected category,
  links the new actual block to that todo, and appends the todo text to its
  note without duplicate lines.
