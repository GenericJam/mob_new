# Android: fold and resize are handled in place; a recreate keeps screen state
- Date: 2026-12-16
- Status: accepted

## Context

Google Play's large-screen quality bar (Tier 3, "Adaptive ready", required
from April 2027) wants an app to keep its state across rotation, fold, unfold
and window resize: scroll position, typed text with the keyboard, media
position. MOB-620.

On a Pixel 9 Pro Fold AVD (API 36), the generated app lost the position of
every lazy list, the text of every uncontrolled text field, focus and the
keyboard on fold, unfold and entering split screen. Rotation kept everything.
Two causes:

- `configChanges` had no `smallestScreenSize`. Folding, unfolding and any
  resize that crosses the smallest width recreated `MainActivity` instead of
  calling `onConfigurationChanged`. Rotation keeps the smallest width, so it
  stayed in place.
- On the recreate, `MainActivity.onCreate` calls
  `MobBridge.releaseCompositionState()`, which cleared `lazyListStates`, and
  the uncontrolled field kept its text and focus in plain `remember`. The
  BEAM and `MobBridge.rootState` outlive the Activity, so the recreated one
  showed the same screen with the list at the top and the field empty.
  A `:scroll` kept its offset: `rememberScrollState()` is saveable.

`releaseCompositionState()` clears for a real reason (MOB-189): a
`LazyListState` holds handles into the composition that laid it out (its
remeasurement modifier, a prefetch handle on a precomposed item, pinned
items). Handing the object to a new Activity's composition corrupted the
SlotTable, and the crash surfaced a dispose later, out of `SlotWriter.close`.

## Decision

1. Add `smallestScreenSize` to `configChanges`. Fold, unfold and resize now
   reach `onConfigurationChanged`, which already reports orientation and size
   class to the BEAM, and every live screen re-reads its `safe_area` from that
   report (mob_new #155). Nothing is recreated, so all state, including state
   held in plain `remember`, the IME and focus, simply stays.
2. For the recreates that remain (a configuration not in the list, such as
   locale or font weight, or the system recreating the Activity while the
   process lives), state is kept where it already lives:
   - **Lazy lists with an identity** live in `MobBridge.lazyListStates`, which
     also keeps a tab's list position across a tab switch. That is process
     memory that outlives the Activity, the same as the BEAM's screen, so it
     is the right store. `releaseCompositionState()` now replaces each entry
     with a new `LazyListState` at the old index and offset instead of
     clearing the map: the position crosses, the composition handles do not.
     Moving these lists to `rememberSaveable` instead would lose the per-tab
     retention, since a tab switch disposes the list.
   - **State the composition owns** (an uncontrolled field's text and
     selection, its focus, an id-less list's position) moves to
     `rememberSaveable`, keyed as before on the navigation epoch. Saved state
     survives a recreate and is dropped when its composable leaves the
     composition, so tab switching keeps the 0.6.29 behaviour
     (`2026-12-12-android-tab-bar-content-keyed-on-tab.md`): text and focus
     reset, list positions kept.
   - Focus is saved as a small `MobFieldFocus`; whether the keyboard was up is
     read from the window's IME insets when the state is saved. A restored
     focused field asks for focus, which raises the keyboard; if the keyboard
     was down it is hidden again two frames later, once the input session's
     show has gone out (hidden at once, the show landed after the hide). The
     restored flags are read during composition: `onFocusChanged` reports the
     new field as unfocused as soon as its modifier attaches, before any
     effect, and overwrote them.
3. A `secure` field's text is not saved: saved instance state leaves the
   process. A controlled field's text is the BEAM's, so a restored controlled
   field that disagrees with the current `value` takes the BEAM's value.

Rejected: keeping the old `LazyListState` objects across the recreate
(reintroduces the MOB-189 crash and leaks the old Activity through the layout
nodes they reference), and a `SaveableStateHolder` per screen (it would
retain more than wanted across tab switches and duplicates what the registry
already does for lists).

## Consequences

- Fold, unfold, rotation and split-screen resize keep every kind of screen
  state on a Pixel 9 Pro Fold AVD (API 36), keyboard included, with no
  recreate. A forced recreate (a per-app locale change) keeps list and scroll
  positions, text, focus and the keyboard, up or down.
- Folding on that AVD always shows the "swipe up to continue" keyguard (the
  image has no `config_fold_lock_behavior`, so the stay-awake setting is
  ignored); "swipe up to continue" is also Android's default fold behaviour.
  The app keeps its state through it.
- An app with its own `configChanges` (or an old template) still recreates on
  fold. Existing apps copy the manifest line and the `MobBridge.kt` hunks
  (CHANGELOG).
- Saved text goes into the Activity's saved instance state. Very large text in
  many uncontrolled fields could approach the Binder transaction limit; text
  that large belongs in assigns.
- The process-death case is unchanged: the BEAM restarts and the screen
  mounts fresh, so a saved position for a screen that no longer exists has
  nothing to restore into.
- The two-frame wait before hiding the keyboard is empirical (Compose BOM
  2024.02). If a later Compose shows the keyboard later than that, a field
  restored with the keyboard down would come back with it up; nothing else
  is lost. Compose 1.7's `KeyboardOptions.showKeyboardOnFocus` can replace
  the wait once the template's Compose BOM reaches it.
