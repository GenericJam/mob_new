# on_pinch / on_rotate consume two fingers on the Initial pass, and never one
- Date: 2026-12-31
- Status: accepted

## Context

`on_pinch` and `on_rotate` were sent by `Mob.Renderer` and documented, but
`MobBridge.kt` never read them. A two-finger gesture shares its node with
`on_tap`, `on_touch`, a parent scroll and possibly scrolling or tappable
children, and in Compose whoever consumes first wins.

## Decision

- One detector per node handles both props (`detectMobTwoFingers` in
  `MobTwoFingerGesture.kt`), attached only when one of them is declared.
- With one finger down it consumes nothing. Once two are down it consumes every
  pressed finger's change, the second finger's down included, on the
  **Initial** pass. That pass runs parent first, before any child, the node's
  own clickable or an ancestor's scroll acts on the Main pass, so all of them
  give up, including a drag under way.
- It keeps consuming until the last finger is up, although the gesture ends at
  the first lift. Compose's drag detector waits for the first change nobody
  consumed and then drags from the original down (`processAwaitGesturePickup`
  in `Draggable.kt`), so letting go of the second finger early made a parent
  list jump by the whole distance the fingers had moved.
- The detector and its handles are keyed on `LocalSlotEpoch`: navigation keeps
  the composition (`2026-09-05-android-navigation-preserves-identity.md`), and
  a pinch that closes a screen would otherwise go on, without a `began`, in a
  pinch node of the next screen in the same slot. A gesture starts only when a
  finger lands. The "consume until up" flag is not keyed, because the fingers
  are still down after the navigation.
- Lifts are never consumed: `on_touch` reads a consumed lift as `:cancel`.
- The detector ignores what others consumed, so nested nodes that both declare
  `on_pinch` both report, as iOS's simultaneous gestures do, and an `on_pinch`
  on a zoomable image reports while the image zooms itself.
- Compose's `detectTransformGestures` is not used: it claims one-finger pans,
  reports per-event factors rather than the scale since the start, and has no
  end callback.
- No throttle in Kotlin. `mob_send_pinch` / `mob_send_rotate` already apply
  the per-handle one, as for scroll and drag.

## Consequences

- Two fingers resting on a node with `on_pinch` don't tap or long-press it,
  even if they never move.
- A list whose rows declare `on_pinch` can't be scrolled with two fingers
  that both land on one row.
- After one finger lifts, the other does nothing until it is up too; a second
  finger landing beside it starts a new gesture.
- A list still flinging when the first finger lands keeps scrolling under the
  pinch. Its scroll takes that drag at once and consumes on the Initial pass
  ahead of the node inside it, which a child can't prevent.
- A gesture cut off by a navigation, or by a render that drops the prop, sends
  no `ended`: mob refuses the old handle once the next tree is committed.
  Delivering it would take what `mob_touch_down` does for `on_touch`, routing
  copied natively at `began`, which `mob_send_pinch` / `mob_send_rotate` don't
  have.
- `test/android_jvm/MobTwoFingerPointerTest.kt.eex` drives this with real
  pointer events under Robolectric. It is not part of the template: the
  `android_jvm` lane copies it, and Robolectric, into the app it generates, so
  generated apps don't carry the dependency.
