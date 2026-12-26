# The Foldables demo navigates when compact, and template screens pad the side insets on iOS only

- Date: 2026-12-26
- Status: accepted
- Tickets: MOB-207 (the demo screen), MOB-631 (side insets)

## Context

MOB-207 asks for a template screen that teaches list/detail on foldables and
large screens with mob's `<Arrangement>`, size class, reserved regions and
hinge. Apple's arrangement picks its split from the window's size class
(mob's `decisions/2026-10-01-fold-aware-layouts.md`, MOB-203 addendum):
compact/regular stacks the two views, half the window each, and
compact/compact shows the primary only. A closed iPhone Duo and an iPhone in
portrait are compact/regular; an iPhone in landscape and a closed Duo
rotated are compact/compact.

MOB-631: on a closed iPhone Duo the theme bar's outer chips sat under the
camera and the vertical status bar. iOS's screen root ignores the bottom and
horizontal safe area (`MobRootView` `.ignoresSafeArea(.container, edges:
[.bottom, .horizontal])`), so a side inset (84 pt on a closed Duo) is the
screen's to apply. Android's root composable already applies
`safeDrawingPadding()` on every side.

## Decision

1. **Compact width navigates; regular width arranges.** `DuoScreen` renders
   `<Arrangement style={:split}>` only when the width class is regular. When
   it is compact it shows the list, and a pick pushes
   `DuoScreen.Detail`. Stacking a list over its detail on a phone, or showing
   no detail at all in landscape, is the arrangement doing what Apple
   documents, not what a list/detail app wants on a phone.
2. **The selection lives in the list screen.** A pick in compact assigns the
   selection, then pushes. `Detail` pops itself when the width turns regular,
   and the split underneath shows the same item. When the width turns
   compact with a selection, the list pushes its detail, as UIKit's split
   view collapses to the secondary. The list keeps the width it last laid out
   for, so a rotation that stays compact (a closed Duo turning from portrait
   to landscape) pushes nothing.
3. **The Arrangement is the root Column's only child.** The root keeps its
   children off an active fold and exempts an arrangement, but along the
   stack one straddling child moves the whole stack into one side
   (MOB-202). A header beside the arrangement would do that, so the header
   and the badge sit in the list pane.
4. **Side insets go in the root's `ios:` block.**
   `Showcase.Kit.ios_side_insets/1` returns `%{padding_left:,
   padding_right:}` from `assigns.safe_area`, and the home, gallery,
   component and Duo screens put it under their root's `ios:` key. Android
   ignores the block, so its root's own padding isn't doubled. Under
   `Mob.ScreenCase` there is no `:safe_area`, and the helper returns `%{}`.
5. **The home `:list` moves into a root Column.** Per-edge padding on the
   list replaces its `:space_lg` on that edge, so the inset goes on a
   non-scrolling Column around it. The list still owns the scrolling, so the
   LazyColumn-in-a-scroll crash the home screen's comment describes can't
   happen.

## Consequences

- The hinge only drives the badge. The screen subscribes with `throttle:
  100` and stays subscribed while `Detail` covers it.
- The other demo screens (text, dice, rock paper scissors, webview, audio,
  storage) still ignore the side insets on iOS. They have no theme bar and
  were outside MOB-631.
- If mob's iOS root starts honouring the horizontal safe area, the `ios:`
  padding doubles it there; drop the helper then.
