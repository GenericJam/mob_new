# Android `:tab_bar`: each tab's content is keyed on the tab
- Date: 2026-12-12
- Status: accepted

## Context

`MobTabBar` in `MobBridge.kt.eex` renders only the active tab's child, and it
used to do so into one unkeyed composition slot. Tabs whose trees look alike
(say a column holding a `<List id={:items}>` in each tab) therefore reused one
another's composition. Whatever tab A had remembered was handed to tab B: a
list's scroll position, unsubmitted text-field text, focus, a nested `:scroll`'s
`ScrollState`. mob_new #157 scopes retained lazy-list state to the list's place
in the composition (`currentCompositeKeyHash`). Unkeyed, both tabs had the same
place, so that scoping alone did not separate them. On a Pixel 6 AVD (API 35),
tab B opened at tab A's scroll offset with or without the scoped key.

## Decision

- Render the active tab's content inside `key(activeId)`. Each tab is then its
  own composition subtree with its own composite key hash.
- Switching tabs on Android disposes the outgoing tab's composition. Its local
  platform state (unsubmitted text, focus, a nested `ScrollState`, anything else
  held in `remember`) is discarded and starts fresh on return. Lazy lists are
  the exception: their state lives in `MobBridge.lazyListStates` under the tab's
  key, so returning to a tab restores its list position. That map is cleared on
  navigation, as before.
- Before this change, structurally similar tabs leaked that state into each
  other. That was wrong in every case, while a reset is only lossy. State a
  screen must keep across a tab switch belongs in its assigns, which the BEAM
  keeps.

## Consequences

- iOS differs: SwiftUI's `TabView` keeps every tab alive, so unsubmitted text
  and scroll positions survive a switch there. Matching that on Android would
  mean composing every tab at once, which this change does not do.
- An app that relied on Android carrying typed text from one tab into a
  look-alike tab loses it. No such app is known, and that carry-over was the
  leak described above.
