# Changelog

All notable changes to **mob_new** (the project generator for Mob) are documented here.

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versioning: [SemVer](https://semver.org/spec/v2.0.0.html).

Full module documentation: [hexdocs.pm/mob_new](https://hexdocs.pm/mob_new).

---

## [Unreleased]

### Added
- **Android draws `<Image>`'s `grayscale` and `tint`**, also with `zoomable`.
  `grayscale` draws the picture in shades of grey, `tint` multiplies a color
  over it, and the two together draw it in shades of that color. Theme tokens
  and color names in `tint` need mob 0.9.52; an ARGB integer works
  with any. Existing apps copy, from a new project, `MobImageColor.kt` (and its
  test, `MobImageColorTest.kt`), changing their `package` lines to yours, and,
  in `MobBridge.kt`, `imageColorFilter`, `MobImage`, `MobZoomableImage` and
  the `ColorFilter` import.

### Changed
- **mob_new and the apps it generates require Elixir 1.20** (`elixir: "~> 1.20"`
  in the generated `mix.exs`; it was `~> 1.19`, and LiveView apps kept
  Phoenix's older floor). The phone runs OTP 29 and gets its Elixir standard
  library from the machine that builds the app, and Elixir 1.20 is the first
  release that supports OTP 29.
  The generated `.tool-versions` pins `elixir 1.20.5-otp-29`. Install the
  archive with Elixir 1.20 or later (OTP 29 to match the phone).

### Fixed
- **`on_pinch` and `on_rotate` work on Android.** `Mob.Renderer` sent both,
  with their `pinch_config` / `rotate_config`, and mob's Android half could
  deliver them, but `MobBridge.kt` never read the props, so the documented
  events only arrived on iOS. Two fingers on a node now send `{:pinch, tag,
  %{scale: ..}}` and `{:rotate, tag, %{degrees: ..}}` with iOS's phases and
  units, starting where SwiftUI's gestures do by default (1 %, 1°), throttled
  natively per handler. One finger still taps the node or scrolls its parent;
  two belong to the gesture until both are up, so they don't scroll, tap or
  long-press (a list still flinging
  when the first finger lands does keep scrolling). A pinch that navigates
  sends nothing to the next screen. A node with neither prop gets no
  detector. See `decisions/2026-12-31-two-fingers-belong-to-the-gesture.md`.
- **Saving to the Android media library no longer freezes the app.**
  `Mob.Storage.Android.save_to_media_store/3` copied the file on the thread
  that called it, the BEAM's only scheduler by default, so nothing else in the
  app ran until a long video was copied. The copy now runs on a thread of its
  own, one save at a time, so replies keep the order of the calls; they arrive
  after the call has returned.
- **A failed save to the Android media library is reported and cleaned up.**
  When Android gave no output stream for the new entry, the save was reported
  as `:saved_to_library` with nothing in it; it is now `:save_failed`, and so
  is one whose entry Android didn't publish, which stayed hidden. A save that
  fails halfway (a full disk) deletes its hidden, partial entry. On Android 9,
  which this can't save on, the result is `:save_failed` too.

  Existing apps get both fixes by copying, from a new project,
  `MobMediaStoreSave.kt` (and its test, `MobMediaStoreSaveTest.kt`), changing
  their `package` lines to yours, and, in
  `MobBridge.kt`, `mediaStoreSaves`, `storage_save_to_media_store` and
  `saveToMediaStore`. A `MobBridge.kt` from before 0.6.36 has no
  `anyContext()`: write `activityRef?.get()` there instead. Afterwards the app
  must not write to a file it is saving until the result has arrived, for
  example by reusing one temporary path for every save: the saved copy could be
  mixed or cut short. Deleting the file after the call is still fine.

### Upgrading
- Existing Android apps that use `on_pinch` or `on_rotate`: copy
  `MobTwoFingerGesture.kt` from a new app (keep your `package` line), then
  bring over from its `MobBridge.kt` the `nativeSendPinch` /
  `nativeSendRotate` declarations, `MobTwoFingerHandles`, `MobTwoFingerKey`,
  `mobTwoFingerModifier`
  and the "Pinch / rotate" block of `RenderNodeInner` with the `val base` line
  after it, and from `beam_jni.c` the `nativeSendPinch` and `nativeSendRotate`
  functions, with your app's JNI package in their names. Without the
  `beam_jni.c` half the first pinch throws `UnsatisfiedLinkError`. The code
  builds on two earlier bridge changes, which an app from before them ports
  first: `ApplyThrottleConfig` with `nativeSetThrottleConfig` (MOB-134, in
  [0.4.31]) and the `pressModifier` block (MOB-380, "Added" in [0.6.5]). It
  also needs `LocalSlotEpoch` (MOB-146, in [0.4.32]).

## [0.6.37] - 2026-12-31

### Added
- The Android template carries USB control transfers for
  `Mob.VendorUsb.control_transfer/5`, which needs mob 0.9.51.
  An existing app copies `MobBridge.kt`, the new `MobUsbSession.kt` and
  `beam_jni.c` (under `android/app/src/main/`) from an app freshly generated
  with the same name and bundle ID, since those files carry the package name,
  bundle ID and JNI symbol names; with any other app's files, keep your own
  `package` lines, bundle ID, `#define BRIDGE_CLASS` and `Java_…` names.
  Without them, control transfers answer `:unsupported`.
- **Android: `text_field` reads `autocapitalize`, `autocorrect`, `uppercase`
  and `accessibility_label`, as iOS does (thanks @xtian, GenericJam/mob#318).**
  `autocapitalize: :none` turns automatic capitals off and `autocorrect: false`
  turns autocorrect off. The `:email` and `:url` keyboards now get neither.
  `uppercase: true` opens the keyboard in caps and uppercases what the user
  types or pastes, once the IME has committed it. `max_length` counts the
  uppercased text, so `ß` becoming `SS` cannot cross the limit; a committed
  composition is judged as one edit, and an over-long one is undone. A value
  the screen sets is shown as given. `accessibility_label` names the field for
  TalkBack. Existing apps copy the `MobTextField` composable, and the
  `mobTextEdit` and `mobTextCaret` functions and `MobTextEditor` class below
  it, from a freshly generated project's `MobBridge.kt`, with the
  `androidx.compose.ui.text.input.KeyboardCapitalization` import (and
  optionally the JVM test `MobTextEditTest.kt`, with its `package` line
  changed to yours), then rebuild with `mix mob.deploy --native`. Without
  them, Android ignores the four props.

### Changed
- **New apps need mob 0.9.51** (`{:mob, "~> 0.9.51"}`). The generated
  `beam_jni.c` calls `mob_deliver_vendor_usb_control_complete`, which 0.9.51
  exports, and `stop_reading/2` now waits for the reads, which 0.9.51 runs on
  a dirty scheduler. An existing app that copies the new template files needs
  the same floor.
- `Mob.VendorUsb.bulk_write/4` refuses a `:timeout_ms` of `0` ("wait
  forever" to Android) or over 60 s with `:invalid_timeout`, in the template as
  in mob: a session's transfers run one at a time, so it would hold up the rest.

### Fixed
- **USB reads no longer drop what a pausing device sent.** The read loop used
  100 ms `bulkTransfer` calls, and one that timed out in the middle of a
  transfer lost the bytes already received. Reads now stay queued with the
  kernel, 16 at a time, with no timeout, and each `:data` message carries up
  to 16 KiB.
- **USB writes and control transfers run in the order called**, one at a time
  per session. Each write ran on a thread of its own, so two quick
  `Mob.VendorUsb.bulk_write/4` calls could swap places.
- **USB sessions end cleanly.** `stop_reading/2` returns once the queued reads
  are back, with their data delivered first. `close/2` runs after the writes
  and control transfers called before it, and `:closed` is the session's last
  event, with no `:data` after it. On unplug, writes still waiting are dropped and a single
  `:disconnected` (`:detached`, or `:io_error` when the reads notice first)
  comes last; it could come twice before. Two `start_reading/3` calls at once
  start one read loop.

## [0.6.36] - 2026-12-30

### Changed
- **Android apps target and compile against API 37 (Android 17) (MOB-619,
  MOB-508).** `targetSdk` 35 → 37 and `compileSdk` 35 → 37 with
  `compileSdkMinor 1` (SDK Platform 37.1) in `app/build.gradle`. Google Play
  has rejected new apps and updates targeting below 36 since 2026-08-31 and
  requires 37 from 2027-08-31, so apps generated with 35 can no longer ship
  updates. AGP 9.3.3, Kotlin 2.4.21 and Gradle 9.7.0 already support 37.1;
  none moves.
- **Compose BOM 2024.02.00 → 2026.12.00** (Compose 1.13.1, Material3 1.5.0)
  and `activity-compose` 1.8.2 → 1.13.1. Compose 1.13 is what needs the
  37.1 platform (its AAR metadata sets minCompileSdk 37, minor 1) and Java
  11 bytecode: `compileOptions` move from `VERSION_1_8` to `VERSION_11`,
  which built-in Kotlin also takes as its JVM target. Strong skipping stays
  off (`StrongSkipping.disabled()`; turning it on is MOB-162). The renderer
  keeps calling `rememberModalBottomSheetState` and the value-based
  `Slider`, now deprecated, so sheets keep their Material3 1.4 anchor
  behaviour; the new compiler warnings are expected. Newer Compose also
  brings stylus handwriting in text fields.
- **CameraX 1.4.2 → 1.6.2.** 1.6.x needs compileSdk 36 and AGP 8.9.1, which
  the template now has. Its JNI libraries stay 16 KB page-aligned (LOAD
  segments aligned to 0x4000 in every ABI).
- **media3 1.3.1 → 1.11.2, with guava held at 33.7.2-android (MOB-532).**
  media3 1.11.2 still depends on guava 33.3.1-android, and every guava
  before 33.7.2 has CVE-2026-102554 (GHSA-xxph-c9ww-hj94). A dependency
  constraint in `app/build.gradle` raises it; remove it once media3 depends
  on a fixed guava. The unit-test-only `org.json` moves 20231013 → 20261213
  (CVE-2026-59171, fixed 20260719).
- **androidTest: Espresso 3.5.1 → 3.7.0, `androidx.test.ext:junit` 1.1.5 →
  1.3.0.** Apps targeting 37 get Android 17's lock-free `MessageQueue`, and
  Espresso before 3.7.0 reflects on the old one to find an idle main thread.
- CI's `android_jvm` job installs `platforms;android-37.1` instead of
  `platforms;android-35`.
- **Generated `mix.exs` requires Elixir `~> 1.19` (MOB-596).** Raised
  `elixir:` in `priv/templates/mob.new/mix.exs.eex` from `~> 1.18` to
  `~> 1.19` to match `mob`, `mob_dev`, and `mix mob.doctor`.
- **Android: MainActivity starts the runtime through `io.mob.plugin.MobRuntime`
  (mob MOB-638, GenericJam/mob#315).** The BEAM belongs to the process, not
  to the activity: a plugin's background entry point (a `mob_wake`
  WorkManager job after Android reclaimed the app's process) can start it
  with no activity, and an activity created during or after that attaches to
  the same BEAM and shows its current screen. `onCreate` now calls
  `MobRuntime.attachActivity(this)` first and `MobRuntime.ensureStarted(this,
  intent)` last; `MobRuntime` (generated by mob_dev 0.7.47) loads the native
  library, registers the plugins' bridges, extracts the OTP runtime and
  embedded Python, sets `MOB_NODE_SUFFIX` / `MOB_DIST_PORT` from
  `mix mob.deploy`'s launch extras and starts the BEAM on its own thread.
  The activity's own `System.loadLibrary`, `beamStarted` guard,
  `nativeSetActivity` / `nativeStartBeam`, `MOB_RELEASE` and launch-env
  blocks and Python extraction are gone, as are `beam_jni.c`'s two stubs and
  `APP_MODULE`. `MobBridge.kt` gains `initContext(context)`, which mob calls
  once per process with the application context (TTS, the USB receiver, the
  colour scheme with no activity), and no longer extracts the OTP runtime in
  `init(activity)`. Calls that need a Context rather than a window use the
  application context when no activity is attached, so they work in a
  background start: `Mob.Storage` paths and saves to the media store,
  motion sensors, the torch, audio output status and latency, USB host.
  What needs a window (alerts, share, the file picker, recording, playback,
  haptics, clipboard, web views) answers as before without one. **New apps require mob ~> 0.9.49**
  (MobRuntime's JNI
  entry points; on an older mob the app dies at launch with
  `UnsatisfiedLinkError`) **and mob_dev ~> 0.7.47** (which generates
  MobRuntime; with an older one the Android build fails on an unresolved
  reference). **Existing apps** keep working after updating mob and mob_dev
  (`mix deps.update mob mob_dev`): mob ignores the older activity's second
  BEAM start, and a plugin's background start works. But an activity opened
  during such a start repeats the runtime's setup while the BEAM starts
  (`mix mob.deploy --native` and `mix mob.doctor` say so); to move it over,
  using a newly generated app's files for the code:
  1. `MainActivity.kt`: delete the companion's `TAG`, `beamStarted` and
     `init { System.loadLibrary(...) }`, and `external fun nativeSetActivity`
     / `nativeStartBeam`. In `onCreate`, replace `MobBridge.init(this)` with
     `io.mob.plugin.MobRuntime.attachActivity(this)`; delete
     `io.mob.plugin.MobPluginBootstrap.registerAll(this)`, the `MOB_RELEASE`
     block, the `mob_node_suffix` / `mob_dist_port` blocks and
     `extractPythonAssetsIfNeeded()`; replace `nativeSetActivity(this)` and
     the `beamStarted` block with
     `io.mob.plugin.MobRuntime.ensureStarted(this, intent)`. Delete
     `extractPythonAssetsIfNeeded`, `flattenLibDynload` and `copyAssetTree`,
     and the now unused `java.io.File` and `AtomicBoolean` imports.
  2. `beam_jni.c`: delete `Java_<pkg>_MainActivity_nativeSetActivity`,
     `Java_<pkg>_MainActivity_nativeStartBeam` and `#define APP_MODULE`.
  3. `MobBridge.kt`: replace it with a newly generated app's copy (renaming
     its package line to yours, and re-applying any edits of your own).
     Besides the new `appContext` field, `initContext(context)` and the
     reduced `init(activity)` (no more `extractOtpIfNeeded` /
     `copyMobLogos`), every call that only needs a `Context` (storage
     paths, sensors, the torch, audio status and latency, USB, the colour
     scheme) now goes through `anyContext()`, so it works with no activity;
     a hand-edited copy that misses some keeps those activity-only.
  4. `mix mob.deploy --native`.
- **A LiveView app's `MobApp.start/0` ends with `Mob.App.mark_ready()`**
  (mob 0.9.49), which `use Mob.App` does after `on_start/0` in a native app:
  what a plugin's background start on Android waits for before it delivers.
  Existing LiveView apps add the line at the end of `start/0`.
- `.editorconfig`'s ktlint note names current JNI functions.

### Upgrading
- **Existing Android apps (MOB-619)** own their Gradle files; `mix
  mob.doctor` (mob_dev with MOB-619) warns while `targetSdk` is below Play's
  requirement. **First, apps generated before 0.6.16 need the Kotlin 2 /
  AGP 9 migration (MOB-497)**: if `android/build.gradle` still has AGP 8.x
  (`com.android.tools.build:gradle:8.2.0`) or
  `kotlin-gradle-plugin:1.9.22`, or `app/build.gradle` still has
  `id 'kotlin-android'`, `composeOptions { }` (Compose compiler 1.5.8) or
  `kotlinOptions { jvmTarget = '1.8' }`, do every step under
  [0.6.16]'s Upgrading section first (AGP 9.3.3, KGP and
  compose-compiler-gradle-plugin 2.4.21, Gradle 9.7.0 wrapper, built-in
  Kotlin). Compose 1.13 needs Kotlin 2.2+, AGP 9.1+ and Java 11, so none of
  the edits below builds without it. After that migration Kotlin takes its
  JVM target from `compileOptions`, so the Java 11 edit below covers Kotlin
  too; there is no `kotlinOptions` block to change.
  Then install SDK Platform 37.1 (`sdkmanager "platforms;android-37.1"`;
  AGP fetches it itself unless SDK downloads are off), update the default
  plugins first (`{:mob_camera, "~> 0.2.1"}` and `{:mob_biometric,
  "~> 0.2.1"}` in `mix.exs`, then `mix deps.update mob_camera
  mob_biometric`; new apps get these ranges: `mob_biometric` 0.2.0 used
  `FingerprintManager`, which the API 37 SDK removed, and `mob_camera` 0.2.0
  didn't null-check codec capabilities the API 37 SDK marks nullable), then
  make these edits in `android/app/build.gradle`:
  - `compileSdk 35` → `compileSdk = 37`, plus a new line
    `compileSdkMinor = 1` under it
  - `targetSdk 35` → `targetSdk 37`
  - `sourceCompatibility JavaVersion.VERSION_1_8` →
    `sourceCompatibility JavaVersion.VERSION_11`, and the same for
    `targetCompatibility`
  - `platform('androidx.compose:compose-bom:2024.02.00')` →
    `platform('androidx.compose:compose-bom:2026.12.00')`
  - `androidx.activity:activity-compose:1.8.2` → `:1.13.1`
  - `androidx.camera:camera-camera2:1.4.2`, `camera-lifecycle:1.4.2` and
    `camera-view:1.4.2` → `:1.6.2`
  - `androidx.media3:media3-exoplayer:1.3.1` and `media3-ui:1.3.1` →
    `:1.11.2`, and after them, inside `dependencies { }`:

    ```groovy
    constraints {
        implementation('com.google.guava:guava:33.7.2-android') {
            because 'CVE-2026-102554 (GHSA-xxph-c9ww-hj94), fixed in 33.7.2'
        }
    }
    ```
  - `testImplementation 'org.json:json:20231013'` → `'org.json:json:20261213'`
  - `androidTestImplementation 'androidx.test.ext:junit:1.1.5'` → `:1.3.0`
    and `androidx.test.espresso:espresso-core:3.5.1` → `:3.7.0`

  Then `mix mob.deploy --native`. Your own Kotlin (a `NativeView`, an
  ejected composable) may need the same kind of fixes: anything using
  `FingerprintManager` no longer compiles, Material3 1.5 removed
  `RangeSliderState`'s `activeRangeStart`/`activeRangeEnd` (now
  `startValue`/`endValue`) and requires `onValueChange` on the state-based
  `Slider`/`RangeSlider`, and `ExposedDropdownMenu` now needs an import.
  Targeting 37 opts the app into Android 17's behaviour changes; check the
  two that reach Mob apps most: orientation locks are ignored on screens at
  least 600dp wide (MOB-624), and local-network traffic needs
  `ACCESS_LOCAL_NETWORK` (MOB-605). `decisions/2026-12-30-android-api-37.md`
  has the full Android 17 review.

## [0.6.35] - 2026-12-27

### Added
- **Android keeps content clear of the fold (mob MOB-636).** On a half-open
  Android foldable a screen whose root is a `Column`, `Row` or `Box` now has
  its direct children kept off the fold, by the rules iOS follows on a
  half-open iPhone Duo (mob's screen lifecycle guide, "The root keeps clear
  of an active fold"): across the stack, the child that would straddle the
  fold and everything after it move past it when they fit there; along it,
  the whole stack goes to the larger side; a `Box` moves each child that
  would straddle it. Spacers, scrolls, lists and `<Arrangement>`s may
  straddle; `respect_fold: false` on the root opts out; nothing changes
  while the device is flat, or on a phone without a fold (laid out exactly
  as before). `<Arrangement>` splits at an active fold as Apple's view does:
  `:split` puts the primary before the fold and the secondary after it,
  `:overlay` the other way round, `axes:` ruling the fold's direction out
  shows the primary only. New `MobFoldLayout.kt` (the port of mob's
  `ios/MobFoldLayout.swift`, with `MobFoldLayoutTest.kt` mirroring its host
  tests case for case) lays the screen root out; `MobArrangement.kt` splits
  at the fold (`MobArrangementTest.kt` has the order at the fold). The band
  is the fold's `frame` as mob reports it in `assigns.reserved_regions`,
  which mob 0.9.48 widens to 20 dp either side of the fold line; MobFold.kt
  reads it back after every report. **New apps require mob ~> 0.9.48**:
  older mob doesn't export `mob_active_division` or
  `mob_notify_window_layout_sized` and the Android native
  build fails to link. **Existing apps** (after updating to mob 0.9.48,
  `mix deps.update mob`), then rebuild with `mix mob.deploy --native`:
  1. Copy `MobFoldLayout.kt` from a newly generated app into your package
     directory, and replace `MobArrangement.kt` with the new one, keeping
     your `package` line (optionally also `MobFoldLayoutTest.kt` and
     `MobArrangementTest.kt` into `src/test/java/...`).
  2. `MobBridge.kt` (each piece is in a newly generated app's `MobBridge.kt`):
     - add `import androidx.compose.ui.BiasAlignment` and
       `import androidx.compose.runtime.CompositionLocalProvider`;
     - after `val themeColors: State<Map<String, Long>?> get() =
       _themeColors`, add the `_activeDivision` / `activeDivision` state,
       `refreshActiveDivision()` and its private `contentEqualsNullable`
       helper;
     - replace `nativeNotifyWindowLayout`'s declaration with the new one,
       which also takes `windowWidth: Int, windowHeight: Int` (mob 0.9.48
       clips the fold's band to the window), and after
       `nativeNotifyHingeAngle` add
       `@JvmStatic external fun nativeActiveDivision(): DoubleArray?`;
     - after `fun RenderNode(...)`, add `fun RenderScreenRoot(...)`, give
       `RenderNodeInner` a third parameter `screenRoot: Boolean = false`,
       and replace its `"column"`, `"row"` and `"box"` branches with the
       new ones (the screen root's go through `MobRootStack` /
       `MobFoldBox`);
     - after `rowAlignProp`, add `MobRootStack` and `rowAlignBias`;
     - in the anchored panel's `Popup { … }` and in `MobSheet`'s content
       `Column { … }`, wrap the children in
       `CompositionLocalProvider(LocalMobScreenFold provides null) { … }`
       (another window: the screen's fold band doesn't apply there).
  3. `MobFold.kt`, in `report()`, pass `current.width(), current.height()`
     as the last two arguments of `MobBridge.nativeNotifyWindowLayout(...)`,
     and after that call add `MobBridge.refreshActiveDivision()`.
  4. `android/app/src/main/jni/beam_jni.c`: replace
     `Java_..._MobBridge_nativeNotifyWindowLayout` with the new one (it
     takes `jint window_w, jint window_h` and calls
     `mob_notify_window_layout_sized`), and before
     `Java_..._MobBridge_nativeNotifyHingeAngle` add the
     `nativeActiveDivision` function from a newly generated app's
     `beam_jni.c` (it calls `mob_active_division`).
  5. `MainActivity.kt`:
     - in `MobNavHost`, after `var hostBounds by remember { … }`, add
       `val slot = remember { MobScreenSlot() }`;
     - before the screen's `Box(Modifier.fillMaxSize().graphicsLayer { … }`,
       add the `density` / `division` / `screenFold` lines, add
       `.onPlaced { slot.coordinates = it }` after its
       `.background(MaterialTheme.colorScheme.background)` (inside the
       `.graphicsLayer { … }`), and wrap its `NavScreen(shown)` in
       `CompositionLocalProvider(LocalMobScreenFold provides screenFold) { … }`;
     - in `NavScreen`, call `RenderScreenRoot(node, modifier = …)` instead
       of `RenderNode(node, modifier = …)`;
     - add `import androidx.compose.ui.layout.onPlaced`.
  6. `mix.exs`: `{:mob, "~> 0.9.48"}`.

  Without these edits an app keeps working on mob 0.9.48 as before
  (`mob_notify_window_layout` is unchanged); it gets the fold's new margins
  in `assigns.reserved_regions`, unclipped, and no layout change.

## [0.6.34] - 2026-12-26

### Added
- **Android foldables report the fold to mob (MOB-635).** New `MobFold.kt`
  follows Jetpack WindowManager's `FoldingFeature`s for the window (while the
  activity is started) and the hinge-angle sensor (16 ms sampling period,
  `onStart` to `onStop`, telling mob the angle is unknown once stopped),
  and hands them to mob 0.9.47's `mob_notify_window_layout` /
  `mob_notify_hinge_angle`, which fill `assigns.reserved_regions` and
  `Mob.Hinge` on Android. The Foldables demo's badge now shows an Android
  foldable's fold ("fully open, 180° (hinge)", "partially open, 90°
  (hinge)", "closed (hinge)"; without a hinge-angle sensor, "flat (reserved
  regions)" or "half open (reserved regions)"). Android reports the fold
  but doesn't keep anything clear of it yet (MOB-636). `MobFoldTest.kt`
  unit-tests the array mob reads. **New apps require mob ~> 0.9.47**: older
  mob doesn't export the two entry points and the Android native build fails
  to link. **Existing apps** (after updating to mob 0.9.47, `mix deps.update
  mob`), then rebuild with `mix mob.deploy --native`:
  1. `android/app/build.gradle`, in `dependencies { … }`, add
     `implementation 'androidx.window:window:1.5.1'`.
  2. Copy `MobFold.kt` (and optionally `MobFoldTest.kt` into
     `src/test/java/...`) from a newly generated app into your package
     directory, keeping your `package` line.
  3. `MobBridge.kt`, after `nativeNotifyColorScheme`, add:
     ```kotlin
     @JvmStatic external fun nativeNotifyWindowLayout(folds: IntArray, density: Double, fillsDisplay: Boolean)
     @JvmStatic external fun nativeNotifyHingeAngle(degrees: Double)
     ```
  4. `android/app/src/main/jni/beam_jni.c`, after
     `Java_..._MobBridge_nativeNotifyColorScheme`, add the
     `nativeNotifyWindowLayout` and `nativeNotifyHingeAngle` functions from a
     newly generated app's `beam_jni.c` (they call `mob_notify_window_layout`
     and `mob_notify_hinge_angle`).
  5. `MainActivity.kt`: add `private var mobFold: MobFold? = null`; in
     `onCreate`, after `registerNetworkCallback()`, add
     `mobFold = MobFold(this).also { it.start() }`; call `mobFold?.onStart()`
     after `super.onStart()`, `mobFold?.onStop()` first in `onStop()`, and
     `mobFold?.onConfigurationChanged()` in `onConfigurationChanged` after
     `MobBridge.notifyColorSchemeChanged(scheme)`.

## [0.6.33] - 2026-12-26

### Security
- **Android: only the WebView's main-frame page can message the screen
  (mob MOB-634).** The JS bridge was an `addJavascriptInterface` object,
  which Android injects into every frame, and Android never asks the app
  about HTTP(S) iframe navigations: any iframe on an allowed page (an ad, an
  embedded player, user content, from any origin) could call
  `MobNative.postMessage(...)`, and the screen got `{:webview, :message,
  data}` as if the app's page had sent it. The bridge is now androidx.webkit's
  `WebViewCompat.addWebMessageListener`, which reports the sending frame and
  its origin. A message is delivered only from the main frame, and, when
  `allow` is set, only from an origin some `allow` prefix covers (a
  main-frame form POST isn't checked against `allow` by Android, so it can
  reach an unlisted page). With `allow` set, a `file:` or `content:` page
  can't message the screen (its origin is opaque); serve local content over
  `https://` with `WebViewAssetLoader`. Origins are compared in canonical
  form, so write `allow` prefixes that way:
  lowercase scheme and host, no default port (`:443`, `:80`), punycode for
  a non-ASCII host; a page loaded through a non-canonical prefix can't
  message the screen. Others are dropped and logged with the reason
  (`MobBridge: webview: dropped a message from <origin>: it came from an
  iframe`). A same-origin iframe can still call the page's
  `window.mob.send` through `parent`, as it can script the page; keep
  untrusted content in `<iframe sandbox="allow-scripts">` (without
  `allow-same-origin`) or on another origin. `window.mob.send` is
  unchanged. On an Android System WebView older than 83 there is no bridge
  at all (logged once); pages still load. The rule is unit-tested in
  `MobWebViewLifecycleTest.kt`. mob 0.9.46 makes iOS drop iframe messages too
  (MOB-634): **for iOS, update to mob 0.9.46 or later** (`mix deps.update
  mob`). **Needs a native rebuild** (`mix mob.deploy --native`). Existing
  apps keep the hole until they make these edits. If your app has no
  `MobWebViewLifecycle.kt` (generated before 0.6.25), first apply 0.6.25's
  WebView entry, which adds it and the `lifecycle` the steps below use; then:
  1. `android/app/build.gradle`, in `dependencies { … }`, add:
     ```groovy
     implementation 'androidx.webkit:webkit:1.18.0'
     ```
  2. `android/app/src/main/java/<package path>/MobWebViewLifecycle.kt`, in
     `MobWebViewRequest`, after `fun allows(url: String)`, add:
     ```kotlin
     fun allowsOrigin(origin: String): Boolean {
         val prefixes = allowedPrefixes ?: return true
         val root = "$origin/"
         return prefixes.any { root.startsWith(it) || it.startsWith(root) }
     }

     fun acceptsMessage(isMainFrame: Boolean, sourceOrigin: String): Boolean =
         isMainFrame && allowsOrigin(sourceOrigin)
     ```
  3. `MobBridge.kt`: add the imports
     ```kotlin
     import androidx.webkit.WebMessageCompat
     import androidx.webkit.WebViewCompat
     import androidx.webkit.WebViewFeature
     ```
     and, just above `private fun MobWebView(`'s `@Composable`, add:
     ```kotlin
     private val mobWebMessageListenerSupported: Boolean by lazy {
         WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER).also { supported ->
             if (!supported) {
                 Log.w("MobBridge", "webview: this WebView has no web message listener (needs 83+); window.mob.send is not connected")
             }
         }
     }
     ```
     In `MobWebViewSlot`'s `factory`, replace the whole
     `addJavascriptInterface(object : Any() { … }, "MobNative")` call with:
     ```kotlin
     if (mobWebMessageListenerSupported) {
         WebViewCompat.addWebMessageListener(this, "MobNative", setOf("*")) {
                 _, message, sourceOrigin, isMainFrame, _ ->
             val origin = sourceOrigin.toString()
             val json =
                 if (message.type == WebMessageCompat.TYPE_STRING) message.data else null
             val drop = when {
                 !lifecycle.request.acceptsMessage(isMainFrame, origin) ->
                     if (isMainFrame) "allow doesn't cover the page" else "it came from an iframe"
                 json == null -> "it isn't a string"
                 else -> null
             }
             if (drop == null && json != null) {
                 MobBridge.nativeDeliverWebViewMessage(0L, json)
             } else {
                 Log.w("MobBridge", "webview: dropped a message from $origin: $drop")
             }
         }
     }
     ```
     and in its `onRelease`, replace `wv.removeJavascriptInterface("MobNative")`
     with:
     ```kotlin
     if (mobWebMessageListenerSupported) {
         WebViewCompat.removeWebMessageListener(wv, "MobNative")
     }
     ```
  4. Optionally copy the new cases of `MobWebViewLifecycleTest.kt` from a
     newly generated app (`mix mob.new tmp_app`) and change its first line to
     your app's `package`.

### Changed
- **New apps require mob `~> 0.9.46`,** the release that adds `Mob.Hinge`,
  which the new Foldables demo subscribes to.

### Added
- **A Foldables demo screen (MOB-207).** New apps get
  `lib/<app>/duo_screen.ex`, reached from the home screen's "Foldables"
  button: a list and a detail that adapt to the window. In a regular-width
  window (iPhone Duo open, iPad, an unfolded Android foldable, a tablet, a
  large phone in landscape) an `<Arrangement>` shows both and a pick updates
  the detail in place; in a compact one (Duo closed, a phone in portrait, a
  folded foldable in portrait) the list pushes the detail. Folding,
  unfolding, rotating and resizing keep the selection. A
  small badge shows the size class and the fold state, from `Mob.Hinge` on
  iPhone Duo and from `assigns.reserved_regions` otherwise. Its comments
  explain the pattern, and `test/<app>/duo_screen_test.exs` drives every
  shape with `Mob.ScreenCase`. Existing apps need nothing; to add it (with
  mob 0.9.46 or later), copy both files from a newly generated app
  (`mix mob.new tmp_app`), rename the module prefix, and push
  `<YourApp>.DuoScreen` from a button. The screen uses
  `<YourApp>.Showcase.Kit` (`gap/1` and `ios_side_insets/1`): copy
  `ios_side_insets/1` from the new app's `showcase/kit.ex` into yours, or the
  whole module if your app has none (`--blank` apps, apps from before the
  showcase). On Android, an app generated before 0.6.32 first needs 0.6.32's
  `MobArrangement.kt` steps: without them a regular-width window draws
  nothing for the screen's `<Arrangement>`. `--blank` apps don't get the
  screen.

### Fixed
- **iOS: the theme bar sat under iPhone Duo's camera and side status bar
  (MOB-631).** iOS lays a screen's root out under the side safe-area insets,
  which are 84 pt on the right of a closed Duo (on the left once rotated), and
  the template applied none. The home, gallery and component screens now pad
  `safe_area.left` and `safe_area.right` in their root's `ios:` block
  (`Showcase.Kit.ios_side_insets/1`); Android's root already keeps clear of
  every system bar and cutout. The home screen's `:list` sits in a root
  `Column` that carries them. Existing apps can make the same edits: copy
  `ios_side_insets/1` into `showcase/kit.ex`, put `ios:
  Kit.ios_side_insets(assigns)` on the gallery and component screens' roots,
  and wrap the home screen's `:list` in a root `Column` that carries it.

## [0.6.32] - 2026-12-18

### Changed
- **New apps require mob `~> 0.9.45`,** the release that adds
  `<Arrangement>` and `:reserved_regions`.

### Added
- **Android: `<Arrangement>` (mob MOB-203).** A new
  `android/app/src/main/java/MobArrangement.kt` renders mob's `:arrangement`
  node, two views (primary, then secondary) laid out by the rule Apple's
  `ArrangementView` follows with no fold: the window's size class (the one
  `assigns.size_class` reports, 600dp / 480dp) picks side by side or stacked,
  and the arrangement's own shape decides only when both are regular; compact
  in both shows the primary view only, and `overlay` layers the primary over
  the secondary. `automatic` lays out like `split`, and an `axes` that rules
  out the direction picked shows the primary view only. Its rule is
  unit-tested by
  `android/app/src/test/java/MobArrangementTest.kt`. Needs mob 0.9.45 or
  later. Without these edits an existing app draws
  nothing for an arrangement on Android. To add it to an existing app:
  1. Copy `MobArrangement.kt` and `MobArrangementTest.kt` from a newly
     generated app (`mix mob.new tmp_app`) into the same directories of your
     app's `android/app/src/main/java/<package path>/` and
     `android/app/src/test/java/<package path>/`, and change the first line
     of each to your app's `package`.
  2. In `MobBridge.kt`, in `RenderNodeInner`'s `when (node.type)`, after the
     `"anchored" -> MobAnchored(node, m)` line, add:
     ```kotlin
     "arrangement"    -> MobArrangement(node, m)
     ```

## [0.6.31] - 2026-12-17

### Changed
- **New apps require mob_dev `~> 0.7.44`.** It is the first mob_dev that
  passes the iOS SDK defines the generated build files below apply; with an
  older one, code gated on a newer SDK is compiled out without a warning.

### Added
- **iOS: the build files apply mob_dev's iOS SDK defines.** Generated
  `ios/build.zig` and `ios/build_device.zig` take `-Dios_sdk_defines`, a
  comma-separated list mob_dev computes from the version of the SDK the build
  compiles against (`MOB_IOS_SDK_27_1` on an iOS 27.1+ SDK), and pass
  `-D<name>` to the Swift compile and every ObjC compile (mob's, the app's
  and plugin ObjC NIFs). This lets mob write its iPhone Duo code under
  `#if MOB_IOS_SDK_27_1`, so it compiles only against an SDK that declares
  that API while mob still builds with Xcode 27.0 and 26.x (MOB-201); the
  first such code comes with reserved regions (MOB-202). Without
  a mob_dev that passes the option it defaults to empty. Existing apps keep
  building without these edits, with that code compiled out; `mix
  mob.doctor` (mob_dev 0.7.44+) warns about each such file, and so does the
  build when its SDK is 27.1 or later. To take the defines, make these edits
  in **both** files:
  1. After the other `b.option(...)` lines at the top of `build()`, add:
     ```zig
     const ios_sdk_defines = b.option([]const u8, "ios_sdk_defines", "Comma-separated iOS SDK gate names (MOB_IOS_SDK_<MAJOR>_<MINOR>), -D on the Swift and ObjC compiles; empty if none") orelse "";
     const sdk_defines = sdkDefineFlags(b, ios_sdk_defines);
     ```
  2. After `swift_run.addArgs(&.{ "-parse-as-library", "-wmo" });`, add
     `swift_run.addArgs(sdk_defines);`.
  3. In `const ObjcObjectOptions = struct { ... }`, add the field
     `sdk_defines: []const []const u8,`.
  4. In `fn addObjcObject`, after
     `for (opts.extra_flags) |flag| run.addArg(flag);`, add
     `run.addArgs(opts.sdk_defines);`.
  5. In every `addObjcObject(b, .{ ... })` call (the loop over `objc_specs`
     and, if present, the plugin ObjC NIF branch under `plugin_c_nifs`), add
     `.sdk_defines = sdk_defines,`.
  6. At file level, add:
     ```zig
     // -D<name> for each name in the comma-separated ios_sdk_defines option,
     // whitespace around a name trimmed.
     fn sdkDefineFlags(b: *std.Build, names: []const u8) []const []const u8 {
         var flags = std.ArrayList([]const u8).empty;
         var it = std.mem.splitScalar(u8, names, ',');
         while (it.next()) |entry| {
             const name = std.mem.trim(u8, entry, " \t\r\n");
             if (name.len == 0) continue;
             flags.append(b.allocator, b.fmt("-D{s}", .{name})) catch @panic("OOM");
         }
         return flags.items;
     }
     ```

### Fixed
- **iOS: Zig-compiled objects carry the app's iOS 17.0 floor.** The generated
  `ios/build.zig` and `ios/build_device.zig` gave Zig no minimum OS version, so
  Zig 0.17 stamped its own default, iOS 18.0, on the objects it compiles
  (`driver_tab_ios.o`, `enif_keepalive.o` and other C objects). A 17.0 app's
  link then warned "object file … was built for newer 'iOS-simulator' version
  (18.0) than being linked (17.0)" on every native build (MOB-201, found
  building against the iOS 27.3 SDK for the iPhone Duo simulator). Both build
  files now set `.os_version_min` to 17.0 on their Zig target. Existing apps
  add `.os_version_min = .{ .semver = .{ .major = 17, .minor = 0, .patch = 0 } },`
  to the `b.resolveTargetQuery(.{ ... })` at the top of `build()` in both files.

## [0.6.30] - 2026-12-17

### Fixed
- **Android: folding, unfolding and resizing the window keep the screen as
  the user left it.** The generated `MainActivity` did not handle
  `smallestScreenSize`, so a fold, an unfold or entering split screen
  recreated the Activity, and the recreated one showed the BEAM's screen with
  every lazy list back at the top, uncontrolled text fields empty, and focus
  and the keyboard gone. Those changes are now handled in place, like
  rotation, and still report orientation and size class to the BEAM. For the
  recreates that remain (a locale change, the system recreating the
  Activity), `MobBridge.releaseCompositionState()` keeps each lazy list's
  position in a new `LazyListState` instead of clearing it, and text fields
  save their text, selection, focus and whether the keyboard was up
  (`rememberSaveable`; a `secure` field's text is not saved). Tab switching
  is unchanged. The lazy list map is now locked against the BEAM thread's
  clear. Existing apps copy, from a new project:
  `android:configChanges` on `MainActivity` in `AndroidManifest.xml`; in
  `MobBridge.kt`, the `lazyListStates` declaration with
  `getOrCreateLazyListState` and the new `savedStateScope` below it, the body
  of `releaseCompositionState()`, the `synchronized(lazyListStates)` clear in
  `setRootJson`, the state at the top of `MobTextField` (from
  `val controlled =` to the `LaunchedEffect(slotEpoch)` that restores focus;
  `enabled` moved up into it), the `.focusRequester(focusRequester)` and
  `focus.focused = state.isFocused` lines on the `TextField`'s modifier,
  `MobFieldFocus`, `mobFieldFocusSaver` and `mobTextFieldSaver` with their
  constants, `slotEpoch` and `listState` in `MobLazyList`, and the new
  imports (`ViewCompat`, `WindowInsetsCompat`, `FocusRequester`,
  `focusRequester`, `Saver`, `withFrameNanos`). See
  `decisions/2026-12-16-android-state-survives-fold-and-recreate.md`.
  (MOB-620)
- **Android: the generated instrumentation tests compile again.** 0.6.29
  gave `MobLazyListStateIdentity.keyFor` a third `scope` argument (#157), but
  `SheetIdentityTest.kt` still called it with two, so
  `./gradlew connectedDebugAndroidTest` failed to compile in apps generated by
  0.6.29. Existing apps copy `listStateIdentityIgnoresHandleGenerationAndPrefersNodeId`
  from a new project's `app/src/androidTest/java/.../SheetIdentityTest.kt`
  (a `val scope = 0` passed as the third argument of each `keyFor` call). A
  new project also gets `ActivityRecreateStateTest.kt`, which existing apps
  may copy but do not need.

## [0.6.29] - 2026-12-12

### Changed
- **New apps depend on mob `~> 0.9.42` and mob_dev `~> 0.7.41`** (were
  0.9.40 and 0.7.37). mob 0.9.42 re-reads Android insets after a rotation,
  which the new `MainActivity` relies on, and keeps a `:list`'s `:id`; mob_dev
  0.7.41 fixes `mix mob.install` on Windows (GenericJam/mob#306).

### Fixed
- **Android: `assigns.safe_area` no longer includes the on-screen keyboard.**
  The generated `MobBridge.getSafeArea()` read the deprecated system-window
  insets, which include the IME inset while the keyboard is shown, so a screen
  that mounted with the keyboard open (or still closing) got a `bottom` of
  ~300 dp instead of the gesture bar's ~24 and kept it. It now reads the system
  bars and display cutout without the IME (`currentWindowMetrics` on API 30+,
  `stableInset*` before), and `screenInfo()` shares the helper below API 30.
  Below API 30 the generated `MainActivity` now reports a rotation to the BEAM
  after the next layout, once the window holds the new orientation's insets:
  reported straight from `onConfigurationChanged`, the visible screen re-read
  the previous orientation's insets. Existing apps must copy `systemSafeInsets`
  and the two call sites from a new project, and the end of
  `MainActivity.onConfigurationChanged` with `notifyOrientation`. The other
  half, re-reading the insets after a rotation, is in mob 0.9.42. (#155)
- **Android: two lists with the same `:id` under different parents no longer
  share a scroll position.** The generated `MobBridge.kt` kept each lazy list's
  retained `LazyListState` in a process-wide map keyed by the list's `:id`, and
  ids only need to be unique among siblings. Since mob 0.9.42 every `:list`
  keeps its `:id`, so two `<List id={:items}>` on one screen scrolled together.
  The state is now keyed by the id scoped to the list's place in the
  composition. A list still keeps its scroll across re-renders and starts at
  the top after navigation. The content of a `:tab_bar` node is now keyed on
  the active tab, so a list in one tab no longer opens at another tab's scroll
  position. Switching tabs therefore discards the old tab's local state
  (unsubmitted text, focus, a nested scroll position). Before, tabs that looked
  alike leaked that state into each other. List positions are kept per tab
  (decisions/2026-12-12-android-tab-bar-content-keyed-on-tab.md). Existing
  apps must copy `MobLazyListStateKey`, `MobLazyListStateIdentity`,
  `lazyListStates`/`getOrCreateLazyListState`, the start of `MobLazyList` and
  the `key(activeId)` in `MobTabBar` from a new project.
- **Android: `offset_x` / `offset_y` no longer drop a node's `weight` or reset
  the state below it when toggled.** `RenderNode` wrapped a node in
  `Box(Modifier.offset)` only when an offset was non-zero. Inside a Row or
  Column that Box swallowed the parent's `weight`: a weighted node with an
  offset took the whole row, and a weighted sibling got no space. Toggling an
  offset also changed the composition's shape, so everything below lost its
  remembered state and a lazy list's scroll jumped. The offset is now a
  modifier at the head of the node's own chain. It still moves everything the
  node draws and its hit area, and weight now applies, as on iOS. A
  `native_view` keeps its offset wrapper. Existing apps must copy
  `RenderNode`, `mobOffset`, `MobNativeViewNode` and the `native_view` branch
  of `RenderNodeInner` from a new project.

## [0.6.28] - 2026-12-04

### Security
- **Android release builds no longer run Erlang distribution.** Generated
  `MainActivity.kt` sets `MOB_RELEASE=1` for a non-debuggable build before the
  BEAM starts. `Mob.Dist` then starts no EPMD or distribution listener, which
  any app on the phone could otherwise connect to. mob 0.9.41's Android
  launcher does the same for every app, so existing projects are covered by
  updating to mob 0.9.41. Regeneration isn't needed. The template line
  protects a release build whose `deps/mob` predates that fix. (MOB-510)

### Fixed
- **iOS: a header change in mob rebuilds the objects that include it.** The
  generated `ios/build.zig` and `ios/build_device.zig` compile ObjC and Swift
  with `xcrun` steps that zig tracked only by their `.m` / `.swift` inputs. A
  header-only change in mob (a property added to `ios/MobNode.h`) reused the
  old `MobNode.o`, and the app crashed with `unrecognized selector`.
  `addObjcObject` now passes clang `-MD -MF` and registers the dependency
  file with zig (`addDepFileOutputArg2`), so a change to any header a compile
  read (mob's, OTP's, `MobApp-Swift.h`, the SDK's) reruns it; the Swift step
  tracks every mob `ios/*.h`, which it reads through the bridging header.
  (MOB-407)

- **A screen with a `gpu_view` renders the rest of the window on Android
  (MOB-559).** `Mob.UI.gpu_view` was a GLSurfaceView, which switches the
  window to a translucent format and clears a hole in it for the GL layer.
  Under Compose that clear also wiped whatever the window had drawn before
  the view: a moto g power (Android 11) showed black except the GL rectangle
  and the elements after it, a moto e (Android 10) only the GL rectangle,
  and an API 29 emulator lost the elements above the view. `MobBridge.kt`
  now draws the shader into a TextureView (`MobGpuTextureView`), composited
  like any other view, on its own EGL thread paced by vsync that stops while
  the view is hidden. Existing apps: copy `MobGpuTextureView`,
  `MobGpuRenderThread`, `MobGpuRenderer` and the imports from a newly
  generated `MobBridge.kt`; `mix mob.doctor` (mob_dev 0.7.40) flags the old one.

### Upgrading
- **An app generated before this release** gets the iOS lines from mob_dev 0.7.40:
  its native build adds them to `ios/build.zig` and `ios/build_device.zig`
  (and says so) when they're missing. With an older mob_dev, copy them from a
  freshly generated app: the `.h` branch of the Swift step's mob `ios/` glob
  and the two lines before `run.addArg("-c");` in `addObjcObject`. mob_dev
  also adds the armeabi-v7a `-mfloat-abi=softfp` flag (0.6.19) to an Android
  `build.zig` that predates it. (MOB-407, MOB-521)

## [0.6.27] - 2026-12-04

### Added
- **Tests can see and answer alerts on Android (MOB-610).** `MobBridge.kt`
  gains `alert_open`, `action_sheet_open`, `alert_answer` and `alert_dismiss`.
  They keep each dialog under the id mob gives it, with the screen its answer
  goes to, and every way one closes (a button, back, a tap outside, mob's
  `Mob.Test.answer_alert/2`) goes through one completion that claims the id
  first. So an alert is answered once, after it has closed, to the screen
  that showed it (through the new `nativeDeliverAlertAnswer` in
  `beam_jni.c`). `alert_show` and `action_sheet_show` stay for a mob from
  before MOB-610. Generated apps now need mob 0.9.40 (`~> 0.9.40`), the
  release that carries MOB-610: `beam_jni.c` links mob's
  `mob_deliver_alert_answer`. Release mob first. Existing apps copy the
  "Alerts answered by id" section of `MobBridge.kt` and
  `nativeDeliverAlertAnswer` in `beam_jni.c` from a newly generated project;
  without them, alerts still show, but tests can't see or answer them.
- **Generated apps are ready for Insider runtime observation.** The
  generated AGENTS.md gains an "Insider (runtime observation)" section:
  install `insider_lab`, `mix mob.insider` for the node and commands
  (Android: `mix mob.connect --no-iex` first), the start / mark / act /
  digest / stop loop, and that physical iPhones aren't supported (their node
  isn't on loopback). The app needs no `:insider` dependency or config:
  mob_dev marks dev builds deployed with `mix mob.deploy` as development and
  `mix mob.release` builds as production, which Insider refuses.
- **A box's `accessibility_actions` reach TalkBack (MOB-608).** `MobBridge.kt`
  turns mob's `accessibility_actions` (`[{label, {pid, tag}}]`) into
  `CustomAccessibilityAction`s on the box's element (`boxAccessibilityActions`),
  each sending `{:tap, tag}`, as VoiceOver's actions rotor does on iOS. A box
  with actions is merged into one element, as one with a label already is.
  Existing apps copy `boxAccessibilityActions`, the box's semantics block and
  the imports `androidx.compose.ui.semantics.CustomAccessibilityAction` and
  `androidx.compose.ui.semantics.customActions` from a newly generated
  project. Needs mob 0.9.40.
- **Status and navigation bars follow the screen (MOB-604).** `MainActivity`
  applies the root's `system_bars` prop (resolved by mob's renderer on every
  frame) with `enableEdgeToEdge(SystemBarStyle…)`: light icons over a dark
  screen, dark over a light one, whatever the phone's light/dark setting. A
  square Scroll, Column or Row root's opaque `background` is also painted
  behind the status and navigation bars (`rootBarBackground` in
  `MobBridge.kt`), as iOS already draws it under the status bar, so a dark
  camera screen no longer sits under a light strip. Release this together
  with mob's renderer change (mob#287), which resolves `system_bars`:
  without it, Android paints a dark root under the bars but keeps the
  phone-mode icons. Existing apps copy `applySystemBars`, the
  `system_bars` `LaunchedEffect` in `setContent`, the `NavScreen` modifier,
  `rootBarBackground` and the import `androidx.activity.SystemBarStyle` from
  a newly generated project.

### Changed
- **Generated apps require mob_dev `~> 0.7.37`.** It is the first to mark dev
  builds as development for Insider and to force release builds to
  production.
- **Generated `mob.exs` sets `orientations: :all`** instead of
  `ios_orientations: :all` (MOB-607). mob_dev applies `orientations` to both
  the iOS bundle and `android:screenOrientation` on `MainActivity`, so locking
  an app to portrait or landscape is one setting for both platforms. Needs
  mob_dev 0.7.37 or later, which generated apps now require.

### Fixed
- **Apps without exqlite build for Android (MOB-609).** `build.zig` takes
  `-Dexqlite_src` as an optional option and builds no `libsqlite3_nif.so`
  without it; mob_dev passes it only when exqlite is a dependency (needs
  mob_dev 0.7.37). `CMakeLists.txt` builds `sqlite3_nif` only when
  `build.zig` didn't run and `deps/` has exqlite's sources. Existing apps
  without exqlite copy both changes: in `build.zig`,
  `const exqlite_src = b.option([]const u8, "exqlite_src", "...") orelse "";`
  plus `if (exqlite_src.len == 0) return;` before the exqlite / SQLite NIF
  block; in `CMakeLists.txt`, gate the `sqlite3_nif` block on
  `NOT EXISTS "${ZIG_LIB_SO}" AND EXISTS "${MOB_DEPS_DIR}/exqlite/c_src/sqlite3_nif.c"`.
  Apps with exqlite need no change.

## [0.6.26] - 2026-12-03

### Changed
- **The bundle ID prefix is documented (#140).** `mix help mob.new` and the
  README now have a Bundle ID section: the default `com.example` prefix,
  `MOB_BUNDLE_PREFIX=com.acme mix mob.new myapp` for your own, Apple's rules
  (no `com.example.*`, no underscores), `ios_bundle_id` in `mob.exs` for an
  existing project, and which generated files hold the ID. The README's
  generated tree shows the real Kotlin path. Docs only; generated projects are
  unchanged.

## [0.6.25] - 2026-12-02

### Fixed
- **Android WebViews apply `allow` to the initial URL and to later updates
  (MOB-587).** The WebView client now reads the current allow-list prefixes on
  each navigation callback instead of retaining the value from mount, and the initial
  URL and later `url` prop changes use the same check. Blocked URLs are not
  loaded and report `{:webview, :blocked, url}`, matching iOS. An absent or
  empty `allow` still allows every URL; an explicit empty list from current mob
  blocks every URL. The native view is keyed by requested URL and effective
  policy, independently of navigation animation: changing either releases the
  old page (including a redirected page) before a replacement can load, while
  an identical permitted re-render retains it. Empty URLs remain idle and
  repeated blocked renders report once. Release cancels any file chooser and
  in-flight load, removes the native JavaScript interface, clears its clients,
  and destroys the WebView.
  The list filters navigation, not subresources, and Android WebView does not
  consult it for POST form submissions or HTTP(S) iframe navigations. Upgrading an
  existing generated app: add the new `MobWebViewLifecycle.kt`, then copy the
  updated `MobWebView` and `MobWebViewSlot` sections from the generated
  `MobBridge.kt`; no navigation-host changes are required. Replacing the entire
  generated bridge is the safest option when it has no app-local edits.

## [0.6.24] - 2026-12-01

### Added
- **Gallery pages for the seven mob_mishka composites the default app
  lacked (MOB-561):** Rating, Text input, Card, List item, Dock (with
  `MishkaDockItem`) and Calendar, six pages registered in `Showcase`'s catalog.
  Ported from pages run on iOS in a generated app, then updated for
  mob_mishka 0.2 (List item's top alignment is `align: :top`; Calendar's day
  and agenda rows use 12-hour times, which the 52-wide time column now fits)
  and fixed in review: the range calendar no longer vanishes after its first
  tap (handed a nil end date its expander raised, which `Mob.Composite`
  renders as an empty node; it now gets a one-day range until the end is
  picked), and the text input empties its field on submit rather than from
  a Clear button, which iOS ignores while the field has focus. Existing apps: copy
  the six `showcase/components/*.ex` files and their catalog entries.

### Fixed
- **Gallery props tables no longer break a default mid-word.** The
  type/default column had a fixed third of the row, too narrow for
  `default :surface_raised` once mob's iOS Row divides weights by ratio
  (MOB-569), as Compose always did. The name now takes the rest of the row
  and the type and default hug their content on a line each, right-aligned
  with `text_align: "right"` (neither renderer reads `"end"`, so they sat
  left); a template test caps either line at 30 characters. Existing apps:
  `prop_row/1` in `showcase/kit.ex`.
- **Tooltip page: open bubbles no longer cover the triggers next to them.**
  A bubble floats and takes no space, so the side, align and colour examples
  now leave each trigger the clearance mob_mishka's `MishkaTooltip` docs give
  (`side_offset` + 52 on the bubble's side) and centre it, so a bubble beside
  one has room too. The `side` prop row says the bubble floats rather than
  stacks.
- **No page-authored fixed-size Box carries padding.** iOS lays padding
  outside a node's width and height, so the overflow list's resizable rail
  came out 16 wider and taller than its `width` × 56 (also the floating
  window's 104-wide buttons, the drawer's account avatar and the scroll
  area's 120-tall box).
  The padding moved to a child, or the avatar centres with `align`; a
  template test sweeps every page.
- **Generated apps pre-trust every signed first-party plugin** (MOB-594).
  `mob.exs` said every official plugin was pre-trusted but listed 11, so
  adding e.g. `mob_wake`, `mob_nfc`, `mob_secure_store`, `mob_speech` or
  `mob_webrtc` stopped the build at the trust gate until
  `mix mob.plugin.trust <name>`. `:trusted_plugins` now covers all 30
  first-party plugins that ship a signed manifest on Hex (`mob_deliver`, the
  30th, still only with `--deliver`), each with the fingerprint of its own
  published `priv/mob_plugin.pub`: the shared mob release key, and
  `mob_webrtc`'s own key. Existing apps: run `mix mob.plugin.trust <name>`
  for a plugin you add, or copy the `:trusted_plugins` block from a freshly
  generated `mob.exs`.

## [0.6.23] - 2026-11-27

### Changed
- **Generated apps take mob ≥ 0.9.33, mob_dev ≥ 0.7.32 and mob_mishka 0.2.**
  The app-icon boot screen (0.6.22) needs both halves: mob_dev 0.7.32 makes
  the `MobLaunchIcon` the iOS launch screen shows, and mob 0.9.33's boot
  screen draws it in the same place. mob_mishka 0.2 carries the MOB-571
  composite fixes (a `MishkaTooltip` no longer eats the next tap anywhere on
  the page; opt back in with `close_on_outside_tap`).
- **Dice screen: the Rolls and Average cards share their row equally.**
  Each stat Column carries `weight: 1` and the Row `fill_width`. On iOS the
  cards used to fill only because every iOS Column filled its parent; mob
  MOB-564 makes a Column hug its content as on Android, where these cards
  were already only as wide as their text. Existing apps: the `stat/2`
  helper and the stats Row in `dice_screen.ex`. (MOB-564)

### Fixed
- **Android: a push no longer sometimes appears without its slide.** A
  screen that re-renders a few ms after its mount, as one loading its data
  does, sends a second tree with no transition; when both arrived before the
  frame that starts the animation, `MobNavHost` saw only the second and showed
  the screen in place. `RootState.transition` now carries the transition of
  the navigation that set `navKey` through the re-renders after it. On a moto
  g power 2021, a screen re-rendering 2–20 ms after mount slid in on 13 of 20
  pushes before and 20 of 20 after. Existing apps: the `navTransition` line in
  `MobBridge.setRootJson`.
- **Holding a control on a gallery page now does something (MOB-570).** A
  hold arrives as `{:long_press, tag}`, and `ComponentScreen` had no clause
  for it, so every `on_long_press` in the showcase (theme icon labels, tooltip
  "hold to reveal", context-menu rows, popover, preview-card, toolbar and tree
  holds) fell through to the catch-all. It now routes to the page's
  `handle/2` like a tap. The code samples on those pages showed `{:tap, _}`
  for the hold and now show `{:long_press, _}`. Existing apps: one
  `handle_info/2` clause in `showcase/component_screen.ex`.
- **`Kit.compact_button/2` no longer carries `weight: 1`.** A weight is read by
  whichever Row or Column the button lands in, so outside `Kit.grid/1` it
  squeezed its Row neighbours or grew tall in a Column. `grid/1` now puts the
  weight on each cell itself.
- **Gallery page fixes.** Captions on the autocomplete, combobox, json_input,
  segmented_control, tags_input and toggle pages no longer carry their source
  indentation mid-sentence. The code page says `scroll={false}` wraps a long
  line (it never clipped). The tooltip page no longer opens two dismissible
  hints at mount, which caught taps meant for the controls around them. The
  "Styled by props" examples on segmented_control, toggle and toggle_group,
  and the checkbox colour example, give every hex fill a hex label colour, so
  labels and selections stay readable in the dark theme.

## [0.6.22] - 2026-11-27

### Security
- **Generated apps no longer name a distribution cookie** (MOB-554, #124).
  `Mob.Dist.ensure_started/1` is called without `cookie: :mob_secret`; every
  mob the generated `mix.exs` allows already uses the private per-app cookie
  mob_dev manages (MOB-49), so nothing changes at runtime. The AGENTS.md IEx
  example loads that cookie with `MobDev.DistCookie.for_project!/0`.

### Changed
- **Generated apps take mob_location 0.3 and mob_biometric 0.2.** The
  showcase pinned `mob_location ~> 0.1.5` and `mob_biometric ~> 0.1`, which
  kept new apps on the 0.1 releases. mob_location 0.3 adds `speed`, `course`
  and `time` to every fix; mob_biometric 0.2 adds `MobBiometric.availability/0`.
  Both need mob ≥ 0.9.15, which every generated app has.
- **The boot screen is the app's own icon with a loading indicator, from the
  tap on.** It used to be a spinner and the startup phase ("Starting BEAM…")
  on a dark screen, shown only once the app's first frame was up. Now the
  app's launcher icon sits at the centre of a white screen (black in dark
  mode) from the moment the system shows the app, and three dots pulse
  under it once the app has drawn, until the first screen renders. Nothing
  of Mob's shows. The startup phase is still the screen's accessibility
  description, and a failed boot still shows the error.
  - Android: the theme's window background is the launcher icon on the
    system's white or black (`res/drawable/mob_window_background.xml`, with
    `values(-night)/mob_window.xml`), and the theme draws edge to edge from
    the first frame, so the system's starting window shows the icon exactly
    where `StartupStatus` then draws it. On Android 12+, whose own splash
    replaces the starting window, `values-v31/styles.xml` gives that splash
    the same background and the same 96dp icon, and `MainActivity` removes
    it without its default fade, which dimmed the icon for a moment.
    Once `Mob.Theme` is set the window background becomes the theme's
    background colour, so the frame or two of bare window on resume matches
    the app (it was always black).
  - iOS: `Info.plist`'s `UILaunchScreen` shows `MobLaunchIcon`, which
    mob_dev now makes from `AppIcon` at build time; Mob's boot screen draws
    the same image in the same place.
  - Existing apps: copy `StartupStatus`, `LauncherIcon` and `LoadingDots`,
    the window background code and the splash exit from `MainActivity.kt`,
    the `res/` files above (`values/styles.xml` now defines `MobBootTheme`
    with `AppTheme` on top), and the `UILaunchScreen` dict from
    `ios/Info.plist`.

- **Android navigation slides the incoming screen over the outgoing one,
  which stays on screen throughout.** A push slides the incoming screen in
  from the right over the outgoing one, which shifts a quarter-width left; a
  pop slides the outgoing screen off to the right, uncovering the incoming
  one; a reset cross-fades. 400ms on Material 3's emphasized easing, and no
  opacity in a push or pop. Since MOB-146 the outgoing screen vanished on the
  first frame and the incoming one slid in over the background. `MobNavHost`
  now copies the window (`PixelCopy`) when a navigation lands, holding the
  outgoing tree unrecomposed until the copy is taken, and animates that copy
  against the live incoming tree: no second tree is mounted, so re-renders
  cost what they did. A copy is 18–32ms on a moto g power 2021 and a moto e
  (Android 10/11, 720px wide), 40–63ms the first time. The animation starts
  only after the incoming tree has been drawn, so a slow build delays the
  transition rather than eating its first frames. Nothing takes input during
  the transition, the copy includes SurfaceViews (gpu_view, camera preview),
  and the held tree keeps its own render epoch, so a slider reused across a
  navigation takes the incoming screen's value. See
  `decisions/2026-11-27-android-navigation-transition-over-a-window-copy.md`.
- **Android `Mob.RenderStats.native_*` times a navigation on the frame that
  builds the incoming screen.** With the outgoing screen held for its copy,
  the frame after a navigation's `set_root` is no longer the one that renders
  it; `setRootJson` now parks the sample and `MobNavHost` arms it
  (`MobBridge.navigationComposing/1`) when it lets the incoming tree in. The
  copy is excluded and logged under the `MobNav` tag. Existing apps that copy
  the new `MobNavHost` need the matching `MobBridge.kt` change as well.

### Fixed
- **The generated showcase test passes against mob_mishka 0.1.6.** 0.1.6
  draws a `MishkaDrawer.trigger/2` string trigger as a tappable Box holding
  its label instead of a `:button` (Android's button padding left a trigger in
  a shared row no room for its label), so the drawer test's
  `find(view, :button, text: "Open the sheet")` found nothing and every
  `mix test` of a generated app, and mob_new's ejected-composite end-to-end
  test, failed with a `BadMapError`. It now finds the trigger by its
  `test_id` and checks the label. Generated apps require
  `{:mob_mishka, "~> 0.1.6"}`, the release the showcase relies on.
- **Android: no flash at the start of a push or pop.** The incoming screen
  was drawn in place for one frame before its slide began, because the
  `LaunchedEffect` that parked it runs after that frame. Seen with
  `adb screenrecord` on a moto g power 2021 and 2024; reported in
  gitlab.com/MegaJ/mob-exploration#1. Existing apps: copy `MobNavHost` and
  everything below it up to `StartupStatus` from the template into
  `android/app/src/main/java/<package>/MainActivity.kt`, with the imports,
  and `navigationComposing` plus the end of `setRootJson` into `MobBridge.kt`.

## [0.6.21] - 2026-11-21

### Added
- **Android `clip_width` / `clip_height` on every rendered node — the Android
  half of mob's `clip_width` / `clip_height`.** Each is the fraction f (0..1)
  of the node's own laid-out width / height that stays visible, and each cuts
  at one line only: `clip_width` at the leading edge + f × width (leading is
  the left in LTR, the right in RTL) and keeps everything on the leading side
  of it, `clip_height` at the top + f × height and keeps everything above it.
  An axis with no prop is not cut; both together keep the intersection. Absent
  or `>= 1` clips nothing, `<= 0` draws nothing. `nodeModifier` now starts
  with a `drawWithContent { clipRect { drawContent() } }`, so the cut covers
  the node's background, border and children while its measured size, its
  parent's layout and hit testing are unchanged; a `native_view`, which never
  gets `nodeModifier`, is wrapped in a `Box` carrying the same clip when either
  prop is set. This is what draws the half star in `MishkaRating` (MOB-536).
  Not cut: a `sheet`'s container (its content is), an `anchored` panel (a
  separate popup window) and a `gpu_view`'s GLSurfaceView (composited outside
  the canvas). A `native_view` remounts when its clip crosses 1 (the wrapper
  `Box` comes and goes), so its native view is recreated.

### Changed
- New projects depend on `{:mob, "~> 0.9.32"}`, the first mob that draws
  `clip_width` / `clip_height` on iOS.

### Upgrading
- Existing apps ignore both props on Android until their
  `android/.../MobBridge.kt` has them: regenerate the app, or copy
  `MOB_CLIP_UNBOUNDED` and `mobFractionClip` from a freshly generated
  `MobBridge.kt`, make `nodeModifier` start with
  `var m: Modifier = mobFractionClip(props)`, replace the `"native_view"` arm
  of `RenderNodeInner`, and add the `androidx.compose.ui.draw.drawWithContent`
  and `androidx.compose.ui.graphics.drawscope.clipRect` imports.

## [0.6.20] - 2026-11-19

### Added
- **Android `MobBridge.shareFile(pid, path, mime, title)` — the Android half of
  `Mob.Share.file/3`.** Resolves a `content://` URI through `FileProvider`
  (`${activity.packageName}.fileprovider`, covering the cache directory) and
  launches an `Intent.ACTION_SEND` chooser with `ClipData` and
  `FLAG_GRANT_READ_URI_PERMISSION`, reporting setup errors back via
  `nativeDeliverAtom3(pid, "mob_share", "error", reason)`.

### Changed
- New projects depend on `{:mob, "~> 0.9.31"}`, the first mob with
  `Mob.Share.file/3`.

### Fixed
- **Android file picker (`MobBridge.handleFilesResult`): picking from Downloads
  no longer comes back `{:files, :cancelled}`.** A Downloads document id is a
  path, so using `uri.lastPathSegment` as the cache file name failed the copy.
  Each picked document now goes to a `File.createTempFile("mob_file_", ...)`
  copy in the cache that keeps a plain extension from the display name (else
  `.tmp`), the name comes from `OpenableColumns.DISPLAY_NAME` (falling back to
  `"file_$i"`), the JSON is built with `org.json`, both streams are closed, a
  null stream is an error, and every copy is deleted if any file fails.
  (MOB-525)

### Upgrading
- Existing apps: `Mob.Share.file/3` answers `{:mob_share, :error, :unsupported}`
  on Android until their `android/.../MobBridge.kt` has `shareFile`. Copy the
  `shareFile` method (and the `android.content.ActivityNotFoundException`
  import) from a freshly generated app, and replace `handleFilesResult` the same
  way for the MOB-525 fix.

## [0.6.19] - 2026-11-13

### Fixed
- **Android armeabi-v7a: C now does float math on the FPU.** Zig treats
  `arm-linux-androideabi` as a soft-float ABI, so the generated
  `android/app/src/main/jni/build.zig` compiled every 32-bit ARM C object
  (`beam_jni.c`, project and plugin C NIFs, SQLite) with float and double ops
  lowered to compiler-rt calls (`__aeabi_fmul`, `__aeabi_dadd`, ...). Its C
  flags and SQLite flags now carry `-mfloat-abi=softfp` for armeabi-v7a: VFP
  instructions with the soft calling convention, which is Android's
  armeabi-v7a ABI, so the objects still link with the soft-float ones and
  with the NDK's libc and libm. An audio mixer went from 298 % to 53 % of
  real time on a moto e. arm64-v8a and x86_64 are unchanged. Zig's own
  codegen (`mob_nif.zig`, `mob_beam.zig`, Zig NIFs) has no such switch and
  stays soft-float; those objects do little float work. (MOB-522)

### Upgrading
- **An app generated before this release** gets FPU float math on
  armeabi-v7a by adding this line to `android/app/src/main/jni/build.zig`,
  right after `for (base_c_flags) |f| c_flags_buf.append(b.allocator, f) catch unreachable;`
  (so before the `nif_c_flags` snapshot, which C NIFs copy):
  `if (std.mem.eql(u8, abi, "armeabi-v7a")) c_flags_buf.append(b.allocator, "-mfloat-abi=softfp") catch unreachable;`.
  That covers `beam_jni.c` and every C NIF. SQLite has its own flag list; to
  cover it too, port the template's `float_abi_flags` and the
  `sqlite_base_flags` / `std.mem.concat` pair. Don't add the flag
  unconditionally: clang rejects `-mfloat-abi` for arm64 and x86_64. (MOB-522)

## [0.6.18] - 2026-11-13

### Added
- **Android bridge for `on_touch` (mob MOB-518): every finger on a node,
  with its position inside it.** `RenderNodeInner` gains an Initial-pass
  `pointerInput` that reports each pointer's down, moves, and up or cancel
  through three new JNI calls, without consuming anything, and a node that
  declares `on_touch` routes its tap through the identity-tolerant
  `nativeSendPressTap` (its down usually re-renders the screen). (MOB-518)

### Changed
- **New projects depend on mob `~> 0.9.29`**, the first release that
  exports `mob_touch_down` / `mob_touch_move` / `mob_touch_end`, which the
  generated `beam_jni.c` calls; on an older mob the Android build fails to
  link. (MOB-518)

### Upgrading
- **An app generated before this release** gets `on_touch` by porting:
  in `MobBridge.kt`, the `nativeTouchDown` / `nativeTouchMove` /
  `nativeTouchEnd` externals on `MobBridge`, `MobTouchConfig` /
  `mobTouchConfig` / `MobTouchPointer` / `MobTouchKey`, the `on_touch` clause in
  `mobIsPressNode`, and the "Per-pointer touch (MOB-518)" block in
  `RenderNodeInner` (it builds `touchModifier` on `gestureModifier`, and the
  press block then builds on `touchModifier`); in `beam_jni.c`, the three
  `Java_<pkg>_MobBridge_nativeTouch*` stubs. Without them the prop is
  ignored on Android. Then raise the app's mob to `~> 0.9.29`. (MOB-518)

## [0.6.17] - 2026-10-24

### Added
- **Android `MobBridge.dismissKeyboard()` — the Android half of
  `Mob.Keyboard.dismiss/1` (mob#173).** Hides the soft keyboard
  (`InputMethodManager.hideSoftInputFromWindow`) and clears focus on the UI
  thread, so the field's `on_blur` fires as it does on iOS. mob's NIF looks
  it up by name and `()V` with `cacheOptional`; without it `dismiss/1` is a
  no-op on Android.

### Changed
- **New projects depend on mob `~> 0.9.26` and mob_dev `~> 0.7.31`.** The
  generated `.tool-versions` pins Zig 0.17.0: mob_dev 0.7.31 is the first
  to accept it (older ones require the 0.17.0-dev nightly exactly), and
  mob's Android NIF compiles under it from 0.9.26. mob 0.9.26 also has
  `Mob.Keyboard.dismiss/1`, which the template's `MobBridge.dismissKeyboard`
  serves.
- **Zig pin is 0.17.0.** Generated `.tool-versions` and `priv/zig-version`
  replace `0.17.0-dev.269+ebff43698`. Companion to mob and mob_dev.
- **iOS `build.zig` / `build_device.zig`: glob Swift sources with
  `std.Io.Dir.openDirAbsolute`.** Zig 0.17.0 removed `Build.build_root`;
  the old `b.build_root.handle.openDir` fails at configure. The glob also
  declares `mob/ios` with `b.dependOnDirectoryContents`: 0.17.0 caches the
  configure phase, and without it a Swift file mob adds was missed until the
  zig cache was cleared.

### Upgrading
- **Existing apps: update mob and mob_dev first.** Run `mix deps.update mob
  mob_dev` (to mob 0.9.26 and mob_dev 0.7.31, which your `~>` constraints
  already allow): mob_dev 0.7.30 accepts only the Zig nightly, and mob
  0.9.25's Android NIF doesn't compile on 0.17.0. Then set `zig 0.17.0`
  in `.tool-versions` (`mise use zig@0.17.0` installs it and edits the file;
  `mise install zig@0.17.0` alone leaves the app on the nightly) and port
  the Swift glob block in the two iOS build files (or regenerate them);
  `mix mob.doctor` flags both the old form and a glob without
  `dependOnDirectoryContents`. Android `build.zig` from current templates
  needs no change.
- Existing Android apps that want `Mob.Keyboard.dismiss/1`: copy
  `dismissKeyboard()`, `focusedFieldHost`, the
  `android.view.inputmethod.InputMethodManager` and `LocalView` imports, and
  the `hostView` and `focusedFieldHost` lines in `MobTextField` from a freshly
  generated `MobBridge.kt`. mob 0.9.26 has `Mob.Keyboard.dismiss/1`; without
  these the call is a no-op on Android.

## [0.6.16] - 2026-10-23

### Security
- **New projects depend on mob `~> 0.9.25` and mob_dev `~> 0.7.30` (MOB-493).**
  mob_dev 0.7.30 ships the device runtime on OTP 29.1.2 with OpenSSL 3.5.9.
  Earlier releases ship OTP 29.0, which lacks the fixes for critical TLS
  advisories CVE-2026-89422 and CVE-2026-55953, and push the host's ssl over
  the runtime's. The new runtime's ERTS directory is `erts-17.1.1`; mob
  before 0.9.25 hard-codes `erts-17.0` on Android and the iOS simulator. The
  generated `.tool-versions` already pins erlang 29.1.2 to match.
- **Android template moves to Kotlin 2.4.21 (MOB-497).** The template pinned
  `kotlin-gradle-plugin:1.9.22`, which has CVE-2026-53914
  (GHSA-r937-wjx7-w2jp): code execution through unsafe deserialization of
  Gradle build-cache metadata, fixed only in 2.4.20+. The build is exposed,
  not the shipped app, wherever a shared or remote build cache is used.
- **Known build-time advisories in AGP 9.3.3's own tooling are accepted.**
  osv-scanner over a locked generated project reports Bouncy Castle 1.79,
  commons-lang3 3.16.0, jdom2 2.0.6, jose4j 0.9.5, httpclient 4.5.6 and
  netty 4.1.93/4.1.110. All of them come in through AGP's signing, lint,
  Jetifier, bundletool and test-platform dependencies, and none is in the
  shipped app. 9.3.3 is the newest 9.3.x. AGP 9.4.1 would drop netty and
  the Bouncy Castle GOST advisory, leaving 8 of the 49, but KGP 2.4.21 is
  tested only up to AGP 9.3.1, so the template waits for a Kotlin release that
  covers 9.4. The template does not force versions under AGP. See
  `decisions/2026-10-22-agp-build-time-advisories-accepted.md` for the
  per-advisory reachability table.
- **CI runs osv-scanner over `mix.lock` (MOB-496)**, next to `mix_audit`, whose
  advisory feed lags OSV.dev.

### Fixed
- **Android shows boot progress and boot failures.** The generated
  `MobBridge` now defines the `@JvmStatic setStartupPhase(String)` and
  `setStartupError(String)` that mob's NIF calls during boot. Without them
  the calls were silent no-ops, so a failed boot (for example a missing OTP
  runtime) left a blank screen. Until the first render `MainActivity` shows
  the phase with a spinner, or "Startup Error" and the message in the theme's
  error colour, as iOS does. Existing apps: copy both methods and the
  `StartupStatus` composable from a freshly generated app; `mix mob.doctor`
  warns when they're missing.

### Changed
- Android toolchain: Kotlin 2.4.21 (with the
  `org.jetbrains.kotlin.plugin.compose` Gradle plugin at the same version),
  AGP 9.3.3 and Gradle 9.7.0 (wrapper jar and `gradlew` regenerated). JetBrains
  tests KGP 2.4.21 with Gradle up to 9.7.0 and AGP up to 9.3.1; 9.3.3 is two
  patch releases past that, for the AGP 9.3.2 fix to lint crashing on JDK 17.
  JDK 17 and compileSdk 35 are unchanged.
- `app/build.gradle` uses AGP 9's built-in Kotlin: no `kotlin-android`
  plugin, no `composeOptions`, and `kotlinOptions { jvmTarget = '1.8' }` is now
  `compileOptions` at the same Java 8 target. Compose strong skipping, on
  by default in the Kotlin 2 Compose compiler, is turned off so recomposition
  behaves as before; enabling it is MOB-162. Gradle-9-deprecated
  `prop value` assignments now use `prop = value`.
- **Generated apps' `.tool-versions` pins erlang 29.1.2** (was 29.0), the OTP
  the device runtime is now built from (MOB-493). 29.0 is missing 47 OTP
  security fixes, including two critical TLS client bugs; host and device
  should match. This repo's own `.tool-versions` moves to 29.1.2 too.

### Upgrading
- **Existing apps: move to mob 0.9.25 and mob_dev 0.7.30 (MOB-493).** Their
  `mix.exs` already allows both. Run `mix deps.update mob mob_dev` (mob_dev
  0.7.30 requires mob 0.9.25, so both move), set `erlang 29.1.2` in
  `.tool-versions`, then `mix mob.deploy --native`. mob_dev's 0.7.30
  CHANGELOG has the details.
- Existing apps own their Gradle files. The mob_dev release that carries
  MOB-497 makes `mix mob.doctor` warn while they still pin Kotlin below
  2.4.20. To migrate, copy from a freshly generated app:
  - `android/build.gradle`: AGP `9.3.3`, and on the buildscript classpath
    `org.jetbrains.kotlin:kotlin-gradle-plugin:2.4.21` **and**
    `org.jetbrains.kotlin:compose-compiler-gradle-plugin:2.4.21`. Keep the
    KGP line: AGP 9's built-in Kotlin would otherwise fall back to KGP
    2.2.10, which is still vulnerable.
  - `android/app/build.gradle`: add
    `import org.jetbrains.kotlin.compose.compiler.gradle.ComposeFeatureFlag`
    at the top; in `plugins { }` replace `id 'kotlin-android'` with
    `id 'org.jetbrains.kotlin.plugin.compose'`; delete `composeOptions { }`;
    replace `kotlinOptions { jvmTarget = '1.8' }` with
    `compileOptions { sourceCompatibility JavaVersion.VERSION_1_8; targetCompatibility JavaVersion.VERSION_1_8 }`;
    after the `android { }` block add
    `composeCompiler { featureFlags = [ComposeFeatureFlag.StrongSkipping.disabled()] }`.
  - `android/gradle/wrapper/` and `android/gradlew`: copy
    `gradle-wrapper.jar`, `gradle-wrapper.properties` and `gradlew` from a new
    app. Or, before editing the build files, run
    `cd android && ./gradlew wrapper --gradle-version 9.7.0` (this updates
    only the properties), make the edits above, then run
    `./gradlew wrapper --gradle-version 9.7.0` again under 9.7.0 to update
    the jar and scripts.
  - A build script or plugin that uses the old AGP variant API
    (`applicationVariants`) needs porting to AGP 9's new DSL.

## [0.6.15] - 2026-10-19

### Added
- **Zoomable images** in `MobBridge.kt`, the Android half of mob 0.9.24's
  `zoomable: true` on `:image`: pinch zoom about the pinch (clamped to
  `max_zoom`), double-tap zoom in to `double_tap_zoom` about the tap point and
  back to 1×, one-finger pan while zoomed in, translation clamped so the
  picture's edge never comes inside the frame's, zoom clipped to the frame and
  reset when `src` changes. One-finger moves are consumed only while zoomed in
  and past touch slop, so at 1× a parent scroll or pager still gets the drag;
  downs and ups are never consumed, so an `on_tap` still fires. The picture is
  decoded at up to 4096 px on its long side (never upscaled) so zooming in
  shows detail rather than a magnified screen-sized bitmap.

### Upgrading
- Existing apps own `MobBridge.kt`. Replace its `MobImage` function with the
  template's `MobImage` and `MobZoomableImage`, and add the new imports
  (`coil.request.ImageRequest`, `coil.size.Precision`,
  `androidx.compose.animation.core.animate`,
  `androidx.compose.foundation.gestures.calculateCentroid` / `calculatePan` /
  `calculateZoom`, `androidx.compose.runtime.rememberCoroutineScope`,
  `androidx.compose.ui.graphics.graphicsLayer`,
  `androidx.compose.ui.input.pointer.positionChanged`,
  `androidx.compose.ui.layout.onSizeChanged`). An app generated before
  0.6.5 also needs whichever of these it lacks:
  `androidx.compose.foundation.gestures.awaitEachGesture` /
  `awaitFirstDown`, `androidx.compose.ui.input.pointer.pointerInput`,
  `kotlinx.coroutines.Job` / `launch`, `androidx.compose.ui.unit.IntSize`,
  `androidx.compose.ui.draw.clipToBounds`,
  `androidx.compose.ui.platform.LocalContext`; the Kotlin compiler names
  any that are missing (`Unresolved reference`).

## [0.6.14] - 2026-10-18

### Added
- **Text-to-speech voices, voice ids and end-of-speech events** in
  `MobBridge.kt`, the Android half of mob 0.9.22's `Mob.Speech.voices/0`,
  `speak/3` with `voice: <id>` and `{:speech, :done | :cancelled | :failed}`
  (part of MOB-453). New `ttsVoices()` and `ttsSpeakFor(pid, text, opts)`;
  `ttsSpeak`/`ttsStop` reworked. Options now apply to one utterance (the
  engine kept rate, pitch and voice between calls), and two `speak/3` calls
  before the engine starts no longer drop the first.

### Fixed
- **The manifest declares `android.intent.action.TTS_SERVICE` in
  `<queries>`.** API 30+ hides the system TTS engine from apps that don't, so
  `Mob.Speech` could fail to bind it.

### Upgrading
- Existing apps own `MobBridge.kt` and `AndroidManifest.xml`. Replace the
  `// ── Text-to-speech` block of `MobBridge.kt` (from the comment through
  `fun ttsStop()`) with this release's
  `priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex`
  block, add `ttsAppContext = activity.applicationContext` after
  `activityRef = WeakReference(activity)` in `MobBridge.init`, and add to
  `<queries>`:

  ```xml
  <intent>
      <action android:name="android.intent.action.TTS_SERVICE" />
  </intent>
  ```

  Without the bridge block, mob 0.9.22 still speaks but `Mob.Speech.voices/0`
  returns `{:error, :unsupported}`, `:voice` is a language tag only and no
  events arrive.

## [0.6.13] - 2026-10-15

### Upgrading
- **MOB-487** changes `android/app/src/main/jni/build.zig` and
  `CMakeLists.txt`, and existing apps own those files. Without it the
  Android app's SQLite has no FTS5 (`no such module: fts5`), R*Tree, math
  functions or the rest of exqlite's features, though host tests pass.
  (iOS needs no app edits: mob_dev compiles it, see mob_dev's CHANGELOG.)

  `build.zig`, in `const sqlite_flags`: replace the line
  `"-DSQLITE_THREADSAFE=1",` with

  ```zig
          "-DSQLITE_THREADSAFE=1",
          "-DSQLITE_USE_URI=1",
          "-DSQLITE_LIKE_DOESNT_MATCH_BLOBS=1",
          "-DSQLITE_DQS=0",
          "-DHAVE_USLEEP=1",
          "-DALLOW_COVERING_INDEX_SCAN=1",
          "-DENABLE_FTS3_PARENTHESIS=1",
          "-DENABLE_LOAD_EXTENSION=1",
          "-DENABLE_SOUNDEX=1",
          "-DENABLE_STAT4=1",
          "-DENABLE_UPDATE_DELETE_LIMIT=1",
          "-DSQLITE_ENABLE_FTS3=1",
          "-DSQLITE_ENABLE_FTS4=1",
          "-DSQLITE_ENABLE_FTS5=1",
          "-DSQLITE_ENABLE_GEOPOLY=1",
          "-DSQLITE_ENABLE_MATH_FUNCTIONS=1",
          "-DSQLITE_ENABLE_RBU=1",
          "-DSQLITE_ENABLE_RTREE=1",
          "-DSQLITE_OMIT_DEPRECATED=1",
          "-DSQLITE_ENABLE_DBSTAT_VTAB=1",
  ```

  `CMakeLists.txt`, in the `if(NOT EXISTS "${ZIG_SQLITE_SO}")` block:

  ```diff
       target_compile_definitions(sqlite3_nif PRIVATE
           SQLITE_THREADSAFE=1
  +        SQLITE_USE_URI=1
  +        SQLITE_LIKE_DOESNT_MATCH_BLOBS=1
  +        SQLITE_DQS=0
  +        HAVE_USLEEP=1
  +        ALLOW_COVERING_INDEX_SCAN=1
  +        ENABLE_FTS3_PARENTHESIS=1
  +        ENABLE_LOAD_EXTENSION=1
  +        ENABLE_SOUNDEX=1
  +        ENABLE_STAT4=1
  +        ENABLE_UPDATE_DELETE_LIMIT=1
  +        SQLITE_ENABLE_FTS3=1
  +        SQLITE_ENABLE_FTS4=1
  +        SQLITE_ENABLE_FTS5=1
  +        SQLITE_ENABLE_GEOPOLY=1
  +        SQLITE_ENABLE_MATH_FUNCTIONS=1
  +        SQLITE_ENABLE_RBU=1
  +        SQLITE_ENABLE_RTREE=1
  +        SQLITE_OMIT_DEPRECATED=1
  +        SQLITE_ENABLE_DBSTAT_VTAB=1
       )

       target_link_libraries(sqlite3_nif
           <app_name>
           android
           log
  +        m
       )
  ```

  Then `mix mob.deploy --native`.

### Fixed
- **The Android SQLite is compiled with exqlite's own defines, so it has
  FTS5 (MOB-487).** The generated `build.zig` and `CMakeLists.txt` compiled
  exqlite's SQLite amalgamation with only `-DSQLITE_THREADSAFE=1`, while the
  host NIF (exqlite's Makefile) also enables FTS3/4/5, R*Tree, Geopoly, math
  functions, RBU and dbstat: a query on an FTS5 table passed host tests and
  failed on the phone with `no such module: fts5`. Both now use exqlite's
  Makefile set, the list mob_dev's iOS builds use (`MobDev.Exqlite`), and
  the CMake fallback links libm for the math functions. The set includes
  `SQLITE_DQS=0`, so the device, like the host, rejects double-quoted string
  literals. mob_dev's `MobDev.ExqliteTest` keeps the templates' list equal
  to exqlite's Makefile and to mob_dev's.

## [0.6.12] - 2026-10-15

### Upgrading
- **MOB-394** changes `android/app/src/main/jni/build.zig`,
  `ios/build.zig` and `ios/build_device.zig`, and existing apps own those
  files. Only apps with `nx_tflite_mob` in deps need it: without it, once
  mob_dev 0.7.27 generates the app's driver table, the Android app crashes
  at launch (`cannot locate symbol "tflite_nif_nif_init"`) and the iOS link
  fails (`Undefined symbols: _tflite_nif_nif_init`).
  Also update mob_dev to 0.7.27 or later, which generates the app's
  `priv/generated/driver_tab_*.zig` with the TFLite entry (the next
  `mix mob.deploy --native` does it, or run `mix mob.regen_driver_tab`
  once; commit the result). Without that table `NxTfliteMob` doesn't load
  on either platform.

  Android `build.zig`: remove the line `_ = tflite_lib;` and apply:

  ```diff
  @@ const main_link_cp = addLink(b, native_lib_step, .{
           .nxeigen_static = nxeigen_static,
           .nxeigen_lib = nxeigen_lib,
  +        .tflite_static = tflite_static,
  +        .tflite_lib = tflite_lib,
       });
  @@ const LinkOptions = struct {
       nxeigen_static: bool = false,
       nxeigen_lib: []const u8 = "",
  +    tflite_static: bool = false,
  +    tflite_lib: []const u8 = "",
   };
  @@ fn addLink(b: *std.Build, step: *std.Build.Step, opts: LinkOptions) *std.Build.Step {
       if (opts.nxeigen_static and opts.nxeigen_lib.len > 0) {
           const lp: std.Build.LazyPath = .{ .cwd_relative = opts.nxeigen_lib };
           run.addFileArg(lp);
       }
  +
  +    if (opts.tflite_static and opts.tflite_lib.len > 0) {
  +        const lp: std.Build.LazyPath = .{ .cwd_relative = opts.tflite_lib };
  +        run.addFileArg(lp);
  +        run.addArg(b.fmt("-L{s}/android/app/src/main/jniLibs/{s}", .{ opts.project_root, opts.abi }));
  +        run.addArg("-ltensorflowlite_jni");
  +    }
  ```

  `ios/build.zig` and `ios/build_device.zig`: remove the lines
  `_ = tflite_dir;` and `_ = tflite_framework_dir;` and apply the same hunks
  to both, with `.tflite_slice = "ios-arm64_x86_64-simulator"` in
  `build.zig` and `.tflite_slice = "ios-arm64"` in `build_device.zig`:

  ```diff
  @@ addLink(b, binary_step, .{
           .nxeigen_static = nxeigen_static,
           .nxeigen_dir = nxeigen_dir,
  +        .tflite_static = tflite_static,
  +        .tflite_dir = tflite_dir,
  +        .tflite_framework_dir = tflite_framework_dir,
  +        .tflite_slice = "ios-arm64_x86_64-simulator",
  @@ const LinkOptions = struct {
       nxeigen_static: bool = false,
       nxeigen_dir: []const u8 = "",
  +    tflite_static: bool = false,
  +    tflite_dir: []const u8 = "",
  +    tflite_framework_dir: []const u8 = "",
  +    tflite_slice: []const u8 = "",
  @@ fn addLink(b: *std.Build, step: *std.Build.Step, opts: LinkOptions) void {
       if (opts.nxeigen_static and opts.nxeigen_dir.len > 0) {
           run.addArg(b.fmt("{s}/libnx_eigen.a", .{opts.nxeigen_dir}));
       }
  +
  +    if (opts.tflite_static and opts.tflite_dir.len > 0 and opts.tflite_framework_dir.len > 0) {
  +        run.addFileArg(.{ .cwd_relative = b.fmt("{s}/libtflite_nif.a", .{opts.tflite_dir}) });
  +        for ([_][]const u8{ "TensorFlowLiteC", "TensorFlowLiteCCoreML" }) |fw| {
  +            run.addArgs(&.{ "-F", b.fmt("{s}/{s}.xcframework/{s}", .{ opts.tflite_framework_dir, fw, opts.tflite_slice }) });
  +            run.addArgs(&.{ "-Xlinker", "-framework", "-Xlinker", fw });
  +        }
  +        for ([_][]const u8{ "CoreML", "Metal" }) |fw| {
  +            run.addArgs(&.{ "-Xlinker", "-framework", "-Xlinker", fw });
  +        }
  +    }
  ```

### Fixed
- **Apps with `nx_tflite_mob` link TFLite on Android and iOS (MOB-394).**
  mob_dev builds `libtflite_nif.a` and passes it to the native build
  (`-Dtflite_lib` on Android; `-Dtflite_dir` and `-Dtflite_framework_dir` on
  iOS), and the driver table references `tflite_nif_nif_init`, but the
  generated build files accepted those options and threw them away. On
  Android the app's `.so` failed to load at launch:
  `dlopen failed: cannot locate symbol "tflite_nif_nif_init"`. The Android
  link now takes the archive plus `libtensorflowlite_jni.so` (the TFLite C
  API it calls), which mob_dev copies into `jniLibs/<abi>/` before the link.
  The iOS links take the archive plus the `TensorFlowLiteC` and
  `TensorFlowLiteCCoreML` frameworks from the xcframework slice for the SDK,
  and Core ML and Metal. `AndroidTfliteLinkTest` and `IosTfliteLinkTest` run
  the generated build files and check the link line with TFLite on and off.

## [0.6.11] - 2026-10-15

### Upgrading
- **MOB-120** changes `MainActivity.kt` and `MobBridge.kt`, and existing apps
  own both files. In `MainActivity.kt`, inside
  `MaterialTheme(colorScheme = colorScheme) { … }` in `setContent`, wrap
  `MobNavHost(state)` in
  `CompositionLocalProvider(LocalContentColor provides colorScheme.onSurface) { … }`
  and import `androidx.compose.material3.LocalContentColor`. In `MobBridge.kt`'s
  `MobIcon`, pass `tint = tint.takeOrElse { LocalContentColor.current }` and
  add the same import.
- **MOB-375** is a `MobBridge.kt` change, and existing apps own that file.
  Port `genericFontFamily` and its call at the end of the bundled-font lookup
  in `resolveOneFontName`: diff `mob_new` 0.6.10..0.6.11 `MobBridge.kt.eex`.
- **MOB-422** is a `MobBridge.kt` change, and existing apps own that file.
  Port the `screenshot` / `screenshotOf` hunk and the two helpers below it
  (`withSurfaceViews`, `collectSurfaceViews`): diff `mob_new`
  0.6.10..0.6.11 `MobBridge.kt.eex`. It includes the MOB-426 guard (a
  `try`/`catch (e: IllegalArgumentException) { return null }` around the
  window `PixelCopy.request`).

### Fixed
- **Android: text and icons with no `text_color` are readable on a dark
  theme (MOB-120).** The generated `MainActivity.kt` wrapped every screen in
  `MaterialTheme` but set no content colour (only a `Surface` does), so a
  `<Text>` or switch label without its own colour drew in Compose's default
  black: invisible on the default dark theme. The root now provides the
  theme's `on_surface` as the content colour, which follows `Mob.Theme` light
  and dark. An `<Icon>` without a colour passed no tint at all and drew the
  Material vector's own black; it now takes the content colour too. An
  explicit `text_color` still wins. `UnstyledContentColorTest` (androidTest)
  covers text.
- **Android: `font_weight` and `italic` apply to a generic system font
  (MOB-375).** The generated `MobBridge.kt` wrapped a system family such as
  `font: "monospace"` as one regular `Typeface`, a family with no bold or
  italic face, so `font_weight: "bold"` and `italic: true` were dropped: an
  API 35 emulator drew bold monospace as regular monospace, and an Android 11
  phone fell back to the default sans. `monospace`, `serif`, `sans-serif` and
  `cursive` now resolve to Compose's generic families, which carry every
  weight and style. A bundled font of the same name still wins. Other system
  family names (`sans-serif-condensed`, `casual`, …) are unchanged.
  `font: "sans-serif"` also stops falling through to the theme's
  `font_fallback`: `Typeface.create("sans-serif")` can be the default
  typeface itself, which the not-found check took as a miss.
  `SystemFontWeightTest` (androidTest) covers it.
- **Android screenshots show SurfaceViews (MOB-422).** `MobBridge.screenshot`
  (behind `Mob.Test.screenshot/2` and `:mob_nif.screenshot/3`) copied only
  the window, and a SurfaceView is its own surface composited behind a hole
  in it, so a `mob_scene3d` viewport, a camera preview or a video came out as
  an empty hole. On API 26+ it now copies each visible SurfaceView, places it
  at its window position and draws the window over it, as the screen shows
  it. `ScreenshotSurfaceViewTest` (androidTest) covers it.
- **Android: a screenshot no longer kills the app when another activity
  covers it (MOB-426).** With the system camera (opened by an
  `IMAGE_CAPTURE` intent), a picker or a share sheet over the app, the window
  has no surface and `PixelCopy.request` threw `IllegalArgumentException`;
  uncaught, it took the process down. `MobBridge.screenshot` now returns null
  there, which the NIF reports as `{:error, :no_window}`.

## [0.6.10] - 2026-10-14

### Added
- **`anchor: "bottom"` on `:scroll` renders on Android (MOB-481).** The
  generated `MobBridge.kt` opens such a scroll at the end of its content. When
  content grows or the viewport shrinks while the view is at the end, or
  within 32 dp of it, it moves to the new end; a user who scrolled further up
  is left where they are, including across saved-state restoration. Turning
  the anchor on at runtime moves to the end. Vertical, non-lazy scrolls only,
  as on iOS (mob). The scroll event family now starts from the first measured
  position, so opening at the end is not reported as a scroll.
  `ScrollAnchorBottomTest` (androidTest) covers opening, following, not
  following, a drag and a growth in one frame, restoration, switching the
  anchor on, and `lazy: true` ignoring it.

### Changed
- **New projects depend on mob `~> 0.9.18`**, the release that renders
  `anchor: "bottom"` on iOS, so a generated app gets it on both platforms.

### Upgrading
- Existing apps own their `MobBridge.kt`, which is never re-rendered. For
  `anchor: "bottom"`, port the MOB-481 changes to `MobBridge.kt` (the scroll
  branch, `MobScrollFollowEnd`, and `MobScrollEvents` waiting for the first
  layout; diff `mob_new` 0.6.9..0.6.10 `MobBridge.kt.eex`) and bump mob to
  `~> 0.9.18` for iOS. The MOB-477 fixes are also `MobBridge.kt` changes.

### Fixed
- **Android rounded corners no longer shave padded content (MOB-477).** The
  generated `MobBridge.kt` clipped a `corner_radius` node after its padding,
  rounding the inner content rect with the full radius, so glyphs in its
  corners lost pixels (the T of a top-left "Theme" label). It now clips at the
  node's outer edge.
- **A bare `<Spacer/>` fills the free space on Android (MOB-477).** A spacer
  in a row or column with no positive `size` and no `weight` now takes weight
  1, as on iOS and as the components guide documents, so
  `<Row><Text/><Spacer/><Text/></Row>` pushes its texts to opposite ends.
  It also makes its parent fill a bounded main axis.

## [0.6.9] - 2026-10-09

### Fixed
- **`mix mob.new --local` no longer fails with `undefined variable
  "liveview"` in `AGENTS.md.eex` (MOB-465).** `--local` renders a mob_new
  checkout's templates, but an installed mob_new archive's code ran them, even
  inside that checkout, so a 0.6.7 archive met 0.6.8's templates. Inside a
  checkout, its own code now wins over the archive. Elsewhere, `--local` skips
  a checkout whose `mix.exs` version differs from the running generator, with
  a note, and uses the generator's bundled templates.
- A test renders every template under every combination of `--local`,
  `--blank`, `--liveview`, `--python` and `--deliver` and fails on any compile
  error or warning.

## [0.6.8] - 2026-10-09

### Upgrading
- New projects depend on **mob `~> 0.9.17`**, the first release whose Hex
  package ships `guides/` and `usage-rules.md`, and the release that adds
  `Mob.Socket.start_async/3` / `handle_async/3`. Existing apps can copy the
  generated `AGENTS.md` and `CLAUDE.md` (generate a throwaway project with
  `mix mob.new tmp_app --no-install`) and bump mob to `~> 0.9.17`.

### Added
- **Generated projects get an `AGENTS.md` and a `CLAUDE.md`** so a coding
  agent can find Mob's docs. `AGENTS.md` lists where the docs are, most
  version-exact first (`deps/mob/guides/*.md` and `deps/mob/usage-rules.md`,
  https://hexdocs.pm/mob/llms.txt and the per-page `.md` URLs,
  `mix hex.docs fetch mob`, IEx `h`), the guides to start with, and the app
  rules: async loading with `start_async/3` + `handle_async/3`, never a bare
  `Task.async`; long lists in `<LazyList>`; UI in `~MOB`; tests with
  `Mob.ScreenCase`. It also points usage_rules users at
  `mix usage_rules.sync`. `CLAUDE.md` is a one-line pointer to `AGENTS.md`.
  In a `--liveview` project the Mob section goes in front of the `AGENTS.md`
  that `mix phx.new` writes, and Phoenix's guidelines stay below it.
- `mix mob.new`'s next steps end with a docs line pointing to `AGENTS.md` and
  https://hexdocs.pm/mob/llms.txt.

## [0.6.7] - 2026-10-06

### Upgrading
- Existing Android apps that fail `./gradlew :app:lintRelease` on these
  errors can port the three template fixes below by hand (MOB-402); they
  need no dependency change. To clear mob_location's and mob_bluetooth's
  `MissingPermission` errors too, run `mix deps.update mob_location
  mob_bluetooth` (0.1.6+ / 0.4.2+; MOB-401, MOB-400).
  1. `MainActivity.kt`, `onConfigurationChanged`: read the rotation from
     `display?.rotation` only on API 30+, else
     `@Suppress("DEPRECATION") windowManager.defaultDisplay.rotation`.
  2. `MobBridge.kt`, `NotificationReceiver`: post through a
     `postIfPermitted` helper that returns early on API 33+ without
     `POST_NOTIFICATIONS`, annotated
     `@SuppressLint("NotificationPermission")`.
  3. `AndroidManifest.xml`: add
     `<uses-feature android:name="android.hardware.camera" android:required="false" />`
     and the same for `android.hardware.camera.autofocus`.

### Fixed
- **A freshly generated app passes `./gradlew :app:lintRelease`** (MOB-402),
  with mob_location 0.1.6 (its own `MissingPermission` errors, MOB-401),
  which the generated `~> 0.1.5` requirement picks up. Checked on the
  default showcase plugin set and `--blank`. Three template errors failed
  release lint:
  - `MainActivity.onConfigurationChanged` called `Activity.getDisplay()`,
    API 30, with minSdk 28 [NewApi]. It now uses
    `windowManager.defaultDisplay` below API 30.
  - `NotificationReceiver` posts a notification, but `POST_NOTIFICATIONS`
    is merged into the manifest only when mob_notify (the plugin that
    schedules these) is installed [NotificationPermission]. The post now
    checks the runtime grant first on API 33+ (where the system would drop
    it anyway) and the lint check is suppressed on that one helper.
  - mob_camera merges `CAMERA`, but plugin manifests can't add
    `uses-feature`, so `CAMERA` implied a required rear camera with
    autofocus and Play hid the app from devices without one (most
    Chromebooks) [PermissionImpliesUnsupportedChromeOsHardware]. The
    manifest now declares `android.hardware.camera` and `camera.autofocus`
    with `required="false"`.

## [0.6.6] - 2026-10-04

### Upgrading
- Existing Android apps should port the permission queue (MOB-391): without
  it, two `Mob.Permissions.request/2` calls close together answer the second
  `:denied` without a dialog, and choosing "Approximate" location reports
  `:denied`. No dependency change. Copy, from a freshly generated app (or this
  release's templates):
  1. `MobPermissionQueue.kt` into `android/app/src/main/java/<your package>/`
     (and, optionally, `MobPermissionQueueTest.kt` into
     `android/app/src/test/java/<your package>/`); set the `package` line.
  2. In `MobBridge.kt`, replace `pendingPermissionPid`,
     `pendingPermissionCap`, `request_permission`, `onPermissionResult` and
     the `PERM_REQUEST_CODE` constant with the new `permissionQueue`,
     `request_permission` and `onPermissionResult(requestCode, permissions,
     grantResults)`. Keep any capabilities your app added to the `when`.
     The new `request_permission` posts to `mainHandler`; an app generated
     before mob_new 0.4.32 may not have one, so add
     `private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())`
     to the `MobBridge` object if needed.
  3. In `MainActivity.kt`, make `onRequestPermissionsResult` forward
     everything: `MobBridge.onPermissionResult(requestCode, permissions,
     grantResults)`, and drop the `PackageManager` import if nothing else uses
     it.
  iOS needs nothing from this release's templates. On iOS, update
  mob_location to 0.1.5 (`mix deps.update mob_location`; new apps now require
  `~> 0.1.5`): 0.1.4 answered only the last of overlapping `:location`
  requests, and none made later in the same session after the user had
  answered.

### Fixed
- **Overlapping permission requests on Android (MOB-391).** Android shows one
  permission dialog per activity at a time; a second `requestPermissions`
  while one is up gets empty results at once and never shows its dialog. The
  generated bridge read that as `:denied`, and its single pending pid /
  capability slot sent the first dialog's answer to the second requester
  (seen in Operator: `:notifications` then `:location` a second later gave
  `{:permission, :location, :denied}` with no location dialog, then the
  notification "Allow" as `{:permission, :location, :granted}`). The new
  `MobPermissionQueue` sends requests to the system one at a time, each under
  its own request code and answered once to its own pid; a result for any
  other code is ignored, and an empty (interrupted) result answers from the
  current permission state. A request that is already satisfied is answered
  at once, even while another dialog is up.
- **"Approximate" location now reports `:granted`.** `:location` asks for
  FINE and COARSE; Android 12+ lets the user pick Approximate, which grants
  COARSE only. FINE is now satisfied by COARSE, so that is `:granted`. The
  message carries no precision: an app that needs precise location checks for
  it itself. Asking for `:location` again after Approximate answers
  `:granted` at once; it does not bring up Android's "change to precise"
  dialog.

## [0.6.5] - 2026-10-03

### Upgrading
- New projects depend on **mob `~> 0.9.12`**: the generated `beam_jni.c`
  links `mob_press_begin`, `mob_press_end` and `mob_send_press_tap`. Existing
  apps that want `on_press_in` / `on_press_out` (or `Mob.Test`'s held press)
  on Android bump mob and port the bridge changes listed under Added; apps
  that don't want them need no change.

### Added
- **Press in / out and a held press in the generated Android bridge
  (MOB-380).** `MobBridge.kt` observes `on_press_in` / `on_press_out` on every
  node without consuming the touch, and pairs them through
  `nativePressBegin` / `nativePressEnd` (new `beam_jni.c` stubs into mob's
  `mob_press_begin` / `mob_press_end`), so a press_out survives the re-render
  a press causes. A press node's `on_tap` goes through the new
  `nativeSendPressTap` (mob's identity-tolerant `mob_send_press_tap`), so that
  re-render can't drop the tap; plain taps keep the strict `nativeSendTap`.
  New `pressDownXy` / `pressMoveXy` / `pressUpXy` back
  `Mob.Test.press_down_xy/4` and friends: a real finger held on the app's
  window across calls, auto-cancelled after `maxHoldMs`; the other synthetic
  gestures refuse while it is down. Needs mob 0.9.12. Existing apps copy into
  their `MobBridge.kt`: the three imports (`awaitEachGesture`,
  `awaitFirstDown`, `PointerEventPass`), the `MobPressInOutHandles` /
  `mobIsPressNode` / `pressModifier` block, the held-press section and the
  `heldPress != null` guards it adds to `tapXy`, `longPressXy` and `swipeXy`,
  `sendTapFor` (and its use in the `on_tap` arms of `RenderNodeInner` and
  `MobButton`) and the three externals; and the three stubs into
  `beam_jni.c`. The simplest port is a diff of a freshly generated app's two
  files against the app's own.

## [0.6.4] - 2026-10-03

### Upgrading
- New projects depend on **mob `~> 0.9.11`** and **mob_dev `~> 0.7.12`**
  (deep links, below). Existing apps that want deep links bump both and port
  the native changes listed under Added; apps that don't want deep links need
  no change.
  The iPad keys (`ios_target_devices`, `ios_orientations`, `multi_window`)
  take effect with mob_dev 0.7.9 or later.

### Added
- **Deep links (MOB-379).** An app opened by a `<scheme>://...` URL gets it
  in Elixir as `{:link, %{url: url, source: :launch | :running}}` (see
  `Mob.Link` in mob 0.9.11). Android's MainActivity forwards VIEW intents
  (not `content:`/`file:` documents) through the new
  `MobBridge.nativeDeliverLink` / `beam_jni.c` stub to `mob_deliver_link`, from
  `onCreate`'s no-replay guard and `onNewIntent`; the iOS SceneDelegate forwards
  `connectionOptions.URLContexts` and implements `scene:openURLContexts:`
  (non-file URLs). `mob.exs` carries a commented-out
  `url_schemes: ["<app-name>"]` example (`_` becomes `-`: URI schemes don't
  allow `_`); mob_dev 0.7.12 turns it into the native URL registration.
  Apps that set `url_schemes` must also set
  `android:launchMode="singleTask"` on MainActivity (mob_dev refuses to build
  without it), or a link opened from another app's task starts a second
  MainActivity there. The template keeps `singleTop`, because `singleTask`
  also finishes activities above MainActivity whenever the app is reopened
  from its launcher icon. Floors rise to mob `~> 0.9.11` (beam_jni.c links
  `mob_deliver_link`) and mob_dev `~> 0.7.12`. Existing apps: bump both deps,
  then port `deliverLink` and its two call sites into `MainActivity.kt`, the
  `nativeDeliverLink` external into `MobBridge.kt`, its stub into
  `beam_jni.c`, `deliver_links` and `scene:openURLContexts:` into
  `ios/AppDelegate.m`; to use deep links, add `url_schemes` to
  `config :mob_dev` and set `singleTask` in the manifest.

- **`mob.exs` declares `multi_window: false` (MOB-245).** Set it to `true`
  and iPad users can open several windows of the app, each with its own
  navigation, in one BEAM (`Mob.Scene` in mob). mob_dev stamps it into the
  built app's `Info.plist` as `UIApplicationSupportsMultipleScenes`; the
  template's own plist keeps `false`. mob_dev 0.7.9 and later stamp the key
  (new projects pin 0.7.12), but the per-window navigation needs mob's
  `Mob.Scene` (mob#184, not released yet), so keep `false` on mob 0.9.11;
  the generated comment says so. Native projects only:
  `--liveview` apps render through one WebView and don't get the key.
  Existing apps add the line to `config :mob_dev`. Nothing in the generated
  SceneDelegate changes: mob's hosting controller finds its own window.

### Fixed
- **Generated `.gitignore` covers everything a native build leaves behind
  (MOB-215).** `.cxx/` and `.zig-cache/` were already ignored; added the
  Swift module side outputs `mix mob.release` drops in the project root
  (`*.swiftmodule`, `*.swiftdoc`, `*.swiftsourceinfo`, `*.abi.json`), the
  scripts/projects `mix mob.release` / `mix mob.provision` regenerate
  (`ios/release_device.sh`, `ios/Provision.xcodeproj/`,
  `ios/MobProvision.swift`) and `xcuserdata/`. LiveView projects' patched
  `.gitignore` now also gets `android/.gradle/`, `android/app/build/` and
  `android/local.properties`. Existing apps: copy these lines into your
  `.gitignore`.

### Changed
- **Generated iOS apps run on iPad, rotate and join Split View (MOB-206,
  MOB-165).** `ios/Info.plist` declares `UIDeviceFamily` `[1, 2]`,
  `UIRequiresFullScreen` `false` and all four orientations for iPhone and
  (new) `UISupportedInterfaceOrientations~ipad`. Before, an app ran on iPad
  in iPhone compatibility mode (320x480 on a 13-inch iPad Pro) and never
  resized. `mob.exs` (native and `--liveview`) sets
  `ios_target_devices: [:iphone, :ipad]` and `ios_orientations: :all`; set
  `[:iphone]` or `:portrait` to opt out. The keys take effect with mob_dev
  0.7.9 or later, which stamps them into the built app (new projects pin
  0.7.12); with older mob_dev the plist defaults apply and the opt-out does
  nothing. Existing apps: `mix mob.doctor` warns and prints the fix.
  See `decisions/2026-10-01-universal-ios-template.md`.

## [0.6.3] - 2026-10-01

### Upgrading
- New projects depend on **mob `~> 0.9.8`** and **mob_dev `~> 0.7.7`**. In an
  existing app, update both together (`mix deps.update mob mob_dev`) and
  redeploy (`mix mob.deploy`, with `--native` for iOS): mob 0.9.8 accepts
  only the private per-app distribution cookie that mob_dev 0.7.7 hands over,
  and the redeploy moves the app off the public `mob_secret` cookie.
- Screens receive `{:notification, notif}` with `presentation: :foreground |
  :tap` and `action`; act on taps by matching `presentation: :tap`. Apps
  generated by mob_new 0.1.45–0.4.10 own a `MobFirebaseService` and must add
  `"presentation": "foreground"` to the JSON it passes to
  `MobBridge.nativeDeliverNotification` (see "Changed" below).
- On mob 0.9.8 a screen or component crash is logged without the exception
  message or the screen's data; log what you need yourself.

### Fixed
- **Generated apps activate `mob_mishka`** (MOB-331). The app depended on
  `mob_mishka` but never listed it in `config :mob, :plugins`, so its
  manifest's on_start (`MobMishka.register_all/0`) never ran: `<Mishka…>`
  tags outside the showcase catalog had no composite registered, and
  `config :mob_mishka, :override_namespace` (the ejection override the
  generated comments advertise) did nothing. `mob.exs` now activates
  `:mob_mishka` and pre-trusts it with the first-party fingerprint, and the
  dep is pinned to `~> 0.1.3`, its first release with a signature current
  mob_dev accepts (v2 envelope). `--local` with a
  mob_mishka checkout adds it to `:acknowledge_unsafe_plugins`, since the
  checkout is unsigned. `--blank` still leaves it out.
- **An ejected Mishka composite is what the app renders** (MOB-331). With
  `config :mob_mishka, :override_namespace` set, the plugin's on_start
  registered the ejected copy, but the app's own `Showcase.register_all/0`
  then re-registered the plugin's original for every catalog tag
  (`MishkaDrawer`, `MishkaTabs`, …), undoing the override. It now delegates
  composite registration to `MobMishka.register_all/0`, which honours the
  override. The generated showcase test also no longer reports an ejected
  copy in `lib/<app>/components/` as missing from the catalog. Existing apps:
  in `lib/<app>/showcase.ex`, replace the `Enum.each(composites(), …)` loop in
  `register_all/0` with `MobMishka.register_all()`.
- **A freshly generated app builds natively without `mix mob.install`**
  (MOB-106). The Android manifest names `@mipmap/ic_launcher`, but the
  generator shipped no mipmap resources, so the first
  `mix mob.deploy --native` failed in AAPT with "resource mipmap/ic_launcher
  not found". Generated projects now include the Mob logo as their launcher
  icon: legacy `res/mipmap-*/ic_launcher.png` on Android and a single-size
  1024 `ios/Assets.xcassets/AppIcon.appiconset` on iOS (which previously
  built with a blank icon). `mix mob.icon` (after adding the `image` dep)
  replaces both. The default is deliberately not an adaptive icon, so
  `mix mob.icon` without `--adaptive` still changes what Android 8+ launchers
  show. Existing apps are unaffected; `mix mob.install` still writes the
  placeholder where icons are missing.
- **Android: a controlled `text_field` dropped and reordered characters
  during fast typing** (MOB-309). Every render pushed the value as of the
  keystroke that caused it, and the field adopted it whenever it disagreed,
  rewinding past the keystrokes typed since. A 46-character
  `adb shell input text` burst arrived as
  `abcdefgijklmnopqrstuwxyz…ABCDEFGHIJvh`. The new `MobTextSync.kt` ignores
  renders that echo a value the field itself sent. A value the screen
  changed (a clamp, a transform, a reset) is still adopted, with the caret
  at the end, unless it equals an edit still in flight; see
  `decisions/2026-09-30-android-text-field-echo-filter.md`.
- **Android: a `text_field` with no `value` prop was wiped on every
  re-render** (MOB-309). It is now uncontrolled, as on iOS: renders leave its
  text alone, and a navigation resets it.
- **Android: `text_field` ignored `enabled`/`disabled`, `underline`,
  `text_align`, `max_length`, `lines`, `caret` and its style props**
  (MOB-197). A disabled Mishka mask/number/OTP input stayed editable. These
  props are now read: `enabled: false` or `disabled: true` disables the field;
  `max_length` rejects over-long edits (UTF-16 units); `lines: n` makes the
  field multi-line, with return inserting a newline; `caret: "end"` pins the
  caret; and `underline: false` (or a border of the field's own) removes
  Material's indicator line. The field also now applies `text_color`,
  `placeholder_color`, `background` (container), `caret_color` (default: the
  text colour), `corner_radius`, and the type props `text_size`,
  `font_weight`, `italic`, `font` and `letter_spacing`.

Existing apps: copy `MobTextSync.kt` (and optionally its JVM test
`MobTextSyncTest.kt`) from a freshly generated project, and the
`MobTextField` composable in `MobBridge.kt` together with the imports it
needs:

```kotlin
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.TextRange
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.LocalTextStyle
import androidx.compose.foundation.text.selection.LocalTextSelectionColors
import androidx.compose.foundation.text.selection.TextSelectionColors
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.graphics.takeOrElse
```

### Changed
- Generated apps require **mob `~> 0.9.8`** and **mob_dev `~> 0.7.7`**. mob
  0.9.8 decodes the notification envelope the new Android templates send
  (below) and accepts only the private per-app distribution cookie, which
  mob_dev 0.7.7 delivers (MOB-49); with mob_dev 0.7.6 or older,
  `mix mob.connect` can't reach the app.
- **Android hands every notification to mob as its envelope, and reports
  arrivals** (MOB-316). The generated `NotificationReceiver` builds mob's
  notification envelope with `JSONObject` (a quote in a title used to break the
  hand-built JSON, and the tap arrived with no data), marks the tap
  `presentation: "tap"`, and, while `MainActivity` is between `onResume` and
  `onPause`, delivers the arrival as `presentation: "foreground"`, the moment
  iOS's delegate hears of one. `MainActivity` sends cold and warm taps through
  `MobBridge.nativeDeliverNotification(MobNotifyHub.notifyPid, json)`, and
  skips `onCreate` when the activity is re-created from saved state or
  relaunched from Recents, which replay the launching intent. Removed the
  now-unused `MobBridge.setLaunchNotification`, `nativeSetLaunchNotification`
  and its `beam_jni.c` thunk. Needs mob 0.9.8. Existing apps' `MainActivity`
  keeps working on mob 0.9.8 unchanged: its `setLaunchNotification` calls
  still only store a cold-launch tap. Port the new `MainActivity` and
  `NotificationReceiver` to also get foreground arrivals and warm taps when
  nothing registered through mob_notify. **One change is required** in apps
  generated by mob_new 0.1.45–0.4.10, which own a `MobFirebaseService`: its
  `onMessageReceived` passes a foreground push to
  `MobBridge.nativeDeliverNotification` without `presentation`, which mob
  0.9.8 reads as a tap. Add `"presentation": "foreground"` to that JSON (both
  the `mob_notification_json` string and the object it builds) before the
  call; see mob 0.9.8's CHANGELOG and push notifications guide.
- **iOS: the cold-launch notification tap needs no template change**
  (MOB-178). mob's `mob_init_ui()`, already called from
  `didFinishLaunching`, installs the notification delegate before launch
  finishes; the template now says so, and a generator test pins that the shell
  does not also forward the scene's `notificationResponse`, which would deliver
  the tap twice.

## [0.6.2] - 2026-09-30

### Added
- **Android `MainActivity` reports app lifecycle to `Mob.Device`** (`:app`
  category), through a new `nativeNotifyAppLifecycle` extern and its
  `beam_jni.c` thunk into mob 0.9.6's `mob_send_app_lifecycle`: `onResume` →
  `:did_become_active`, `onPause` → `:will_resign_active`, `onStop` →
  `:did_enter_background`, `onStart` after a stop → `:will_enter_foreground`,
  `onDestroy` while finishing → `:will_terminate`. A configuration change
  (an activity recreated for rotation, locale, …) sends nothing. Before
  this, Android subscribers never got these events and
  `Mob.Device.foreground?/0` was always `true`. Existing apps: see mob's
  CHANGELOG for the lines to copy into their app-owned files.

### Changed
- Generated apps require **mob `~> 0.9.6`** and **mob_dev `~> 0.7.4`**: mob
  0.9.6 starts each activated plugin's OTP application and loads the app's
  `config/*.exs` on the device, which mob_dev 0.7.4 builds into the app. Before
  that, a `--deliver` app had no mob_deliver config or supervision tree on the
  device.
- **`--deliver`** apps depend on **mob_deliver `~> 0.2`** and
  **mob_deliver_server `~> 0.2`** (0.1 doesn't run on mob 0.9.6).
- **`--deliver`** home screen opens the delivered `WelcomeScreen` with a plain
  `push_screen`: mob_deliver's router hook fetches it before navigating, so the
  screen no longer blocks in `MobDeliver.resolve/1` for the whole fetch. The
  comment there and the `mobile/` moduledoc explain naming `mobile/` modules
  only as atoms from `lib/`; for bundled code that must call one directly, the
  moduledoc shows `@compile {:no_warn_undefined, Mod}` plus resolving it first.
- **`--deliver`** config: `req_options` now carries CA certificates (the build
  machine's trust store, read at build time), so HTTPS to the endpoint works
  on Android, whose BEAM has no readable trust store. The endpoint placeholder
  is `https://change-me.invalid/deliver`, and `store_url: nil` is flagged as
  "set this before release" (without it the update screen has no Update
  button).

### Fixed
- The printed next steps run `cd <app>` before `mix deps.get`, and the printed
  "creating" list names the Android package directory the files are actually
  written to (`com/example/<app>`, or `MOB_BUNDLE_PREFIX`), without the
  never-generated `MobScannerActivity.kt`.

## [0.6.1] - 2026-09-30

### Added
- **`mix mob.new --deliver`** wires a native app for mob_deliver (signed OTA
  updates and just-in-time screens). It adds the `:mob_deliver` and dev-only
  `:mob_deliver_server` deps (as `path:` deps under `--local`, via
  `MOB_DELIVER_DIR` / `MOB_DELIVER_SERVER_DIR`), activates the plugin in
  `mob.exs`, boots through `MobDeliver.root_screen/1`, and generates an Ed25519
  publish key (`mob_deliver_signing.key`, 0600, gitignored) whose public half
  goes into `config :mob_deliver`. It also adds an example expansion screen in
  `mobile/<app>/`, which is never compiled into the binary, and a home-screen
  button that fetches it. Off by default: projects generated without the flag
  are byte-identical to before. Rejected together with `--liveview`.

- **Generated iOS apps receive mob_wake silent pushes** (MOB-271).
  `ios/Info.plist` adds `remote-notification` to `UIBackgroundModes`, and
  `ios/AppDelegate.m` implements
  `application:didReceiveRemoteNotification:fetchCompletionHandler:`: a
  payload carrying `mob_wake_id` is handed to mob_wake's `MobWakeDispatcher`
  (looked up by reflection, so apps without mob_wake compile and report
  `NoData`). Existing apps that want `Mob.Wake` silent-push handlers need the
  same two edits.

### Fixed
- **NIF compiles no longer warn `'STATIC_ERLANG_NIF' macro redefined`**
  (MOB-284). The generated iOS `ios/build.zig` / `ios/build_device.zig` and
  Android `jni/build.zig` / `jni/CMakeLists.txt` gave project C NIFs and plugin
  C/ObjC NIFs `STATIC_ERLANG_NIF` alongside `STATIC_ERLANG_NIF_LIBNAME=<name>`;
  `erl_nif.h` already defines the former from the latter, so every such
  compile warned and zig listed it under `failed command:` on an otherwise
  successful build. NIF compiles now get only the LIBNAME define (matching
  mob_dev's own sqlite3_nif compile). Core objects without a LIBNAME
  (`mob_nif.m`/`mob_nif.c`, `beam_jni.c`, `mob_beam.c`, driver tab,
  `enif_keepalive.c`) keep the bare define: Android `build.zig` builds per-NIF
  flags from a `nif_c_flags` snapshot taken before the define is appended, and
  `CMakeLists.txt` sets it per source instead of target-wide. Existing apps:
  apply the same edit to those files.

- **Generated projects commit `mob.exs`** (MOB-286). The generated
  `.gitignore` (native and `--liveview`) ignored `mob.exs`, but it holds project
  config — `config :mob, :plugins`, `:trusted_plugins`, `:styles`. A fresh
  clone had no `mob.exs`, activated no plugins, and built a native binary with
  no plugin NIFs; plugin calls then raised `:nif_not_loaded` at runtime.
  `mob.exs` is now tracked, and machine-specific overrides go in
  `mob.local.exs` — gitignored, imported at the end of `mob.exs` only when it
  exists. `--local` writes its checkout `mob_dir` there instead of into
  `mob.exs`, and no longer pins `elixir_lib` (the portable default resolves
  the running Elixir).

  Existing apps, before committing `mob.exs`:
  1. In `.gitignore`, replace the `mob.exs` line with `mob.local.exs`.
  2. Move any absolute paths from `mob.exs` into a new `mob.local.exs`
     (`import Config` + the same `config :mob_dev, ...` keys).
  3. Keep portable defaults in `mob.exs` rather than deleting the keys.
     `mix mob.install` treats a missing `mob_dir` as unconfigured, and older
     mob_dev versions then rewrite the whole file, dropping `:plugins`:

     ```elixir
     config :mob_dev,
       mob_dir: Path.join(File.cwd!(), "deps/mob"),
       elixir_lib: System.get_env("MOB_ELIXIR_LIB", :code.lib_dir(:elixir) |> to_string() |> Path.dirname())
     ```
  4. Make this the last line of `mob.exs`:

     ```elixir
     if File.exists?(Path.join(__DIR__, "mob.local.exs")), do: import_config("mob.local.exs")
     ```

### Changed
- **Generated apps require mob 0.9.5** (`{:mob, "~> 0.9.5"}`, was
  `~> 0.9.0`). `--deliver` apps rely on `Mob.Device.app_version/0` and
  `Mob.Router.Hooks`, both new in mob 0.9.5; with a lockfile still on 0.9.4
  they compiled, but the forced-update gate silently stayed open.

- The Android manifest template's QR-scanner comment now says mob_scanner
  0.1.3+ contributes `MobScannerActivity` itself via
  `android.manifest_application_snippets`, spliced by `mix mob.deploy --native`
  (MOB-279); no host action needed.

## [0.6.0] - 2026-09-17

### Changed
- **Generated apps no longer vendor Mishka Chelekom composites** (MOB-252).
  `mix mob.new` used to copy 75+ `.ex` files (`lib/<app>/components/mishka_*.ex`)
  and a fenced `config :mob, :extra_tags` block into every project. The template
  now pins `{:mob_mishka, "~> 0.1"}` instead — composites ship as a Hex plugin,
  upgrade like any other dep, and stay swappable via `mix mob_mishka.gen`
  (opt-in vendoring). Existing apps: run `mix mob_mishka.migrate` to convert.
  Requires mob 0.9.0+ (MOB-247 plugin-manifest tag discovery); generated
  `mix.exs` floors `{:mob, "~> 0.9.0"}` accordingly.

### Fixed
- **Generated Android arc handler no longer scales angles by device density**
  (MOB-256). The `arc` op unpacked `start_deg`/`end_deg` with `canvasFloat`,
  which applies `.dp.toPx()` and multiplied 180° into 315° on a 1.75× screen.
  `MishkaSemiCircleProgress` and `MishkaAngleSlider` painted almost anywhere
  except where their contracts said. Angles now use the untransformed
  `numberFloat` helper. `.clipToBounds()` on the Compose Canvas stays for
  iOS-parity when composites deliberately draw outside declared bounds.
- **Generated Android Row and Column honor `gap`** (MOB-234). The bridge maps
  the resolved spacing value to the stack's main-axis Compose arrangement,
  matching the iOS renderer. Existing generated apps must regenerate or copy
  the bridge change.
- **Generated Android constraint modifiers now apply authored dimensions before
  cross-axis fills** (MOB-233), addressing the reported heap-exhaustion case for
  a fixed-width, full-height column with a weighted scroll. Positive fixed
  dimensions also win over same-axis fills, matching iOS.

## [0.5.1] - 2026-09-12

### Fixed
- **Fresh Android native builds failed against mob 0.8.x** (MOB-196). mob's
  `mob_nif.zig` calls libc `open`/`write`/`close` since MOB-180 (mob 0.8.2),
  and the generated `android/app/src/main/jni/build.zig` compiled it without
  `link_libc`, so `mix mob.deploy --native --android` on any app generated by
  0.5.0 stopped with "dependency on libc must be explicitly specified". The
  Zig-object helper now declares it. Existing apps: add `.link_libc = true,`
  to `addZigObject`'s `createModule` call in that file, or regenerate it.

## [0.5.0] - 2026-09-12

### Changed
- **Generated projects now require `{:mob, "~> 0.8.3"}`** (was `"~> 0.7.32"`).
  The generated `config :mob, :extra_tags` is read by the `~MOB` sigil from
  mob 0.8.3, and the vendored popover family's `:anchored` node floats on iOS
  from that release; on an older mob a fresh app compiles with hundreds of
  whitelist warnings and its popovers stack inline (MOB-191).
- **The default native app is now the Mishka Chelekom showcase** (MOB-188).
  `mix mob.new my_app` generates the components and gallery from
  [mishka_chelekom's `development/mob`](https://github.com/mishka-group/mishka_chelekom/tree/master/development/mob):
  a compact icon theme bar (Light / Dark / Material / Glass) replaces the two
  rows of theme tabs, the built-in demos and plugin screens sit under the
  title in a compact "Demos & Device" grid, every component follows as a
  tappable preview card (two per row, virtualized through `:list` so cold
  boot stays fast), and a footer credits Mishka Chelekom with a link to
  https://mishka.tools/chelekom that opens in the browser. `app.ex` registers
  the composites at boot and `config/config.exs` lists their tags under
  `config :mob, :extra_tags` so the `~MOB` sigil accepts `<MishkaChip />`
  (mob 0.8.3 reads it; on an older mob the list is ignored, a fresh app
  compiles with hundreds of whitelist warnings, and it fails under
  `--warnings-as-errors`, which is why the floor moved). `--blank` skips all
  of it and keeps the previous Light / Dark home screen. The generated test
  suite gains the
  Mishka showcase-registry tests; the home-screen scaffold now expands the
  `:list` and the composites before asserting renderability.

### Added
- **`mix mob_new.sync_mishka PATH`** (maintainers only) vendors the Mishka
  app's components, showcase, theme bar and showcase test into
  `priv/templates`, rewriting `MishkaMob` / `mishka_mob` to the template
  assigns, regenerating the `:extra_tags` fence in `config.exs.eex`, and
  recording the upstream commit in `priv/mishka_sync.txt`. Target directories
  are cleared first so a component removed upstream is removed here. The
  published `mishka_chelekom` package ships neither its `priv/mob` templates
  nor a showcase generator, which is why this is vendored rather than
  generated from the dependency.

- **Android `:anchored` node type** (MOB-189). The generated bridge renders
  children `[anchor, panel]` with the anchor in flow and the panel in its own
  window (`androidx.compose.ui.window.Popup`), positioned by
  `MobAnchoredPositionProvider` — the same side / align / offset / flip /
  clamp / edge_padding / panel_max_* arithmetic as the web engines and mob's
  iOS port (MOB-190). `on_tap` on the node is the outside-tap dismiss
  request; the BEAM still owns open/closed. Ported from the Mishka Chelekom
  mob app so the components vendored in #68 render on Android.
- **Android render epoch** (MOB-189). `RootState.epoch` is bumped on every
  `setRootJson` and provided as `LocalRenderEpoch`; `MobTextField` and
  `MobSlider` resync their local copy when a NEW push disagrees with the
  screen, so a value Elixir rejected or clamped — where the corrected value
  equals the previous one — is finally visible. The slider also ignores
  incoming values mid-drag so the round trip cannot yank the thumb.
- **Android Activity relaunch survival** (MOB-189).
  `MobBridge.releaseCompositionState()` drops the composition-bound
  registries before `setContent`, and `MainActivity` starts the BEAM once
  per process (`beamStarted` guard) and re-attaches on later `onCreate`s.
- **Android range slider** (MOB-189). `values: [lo, hi]` on a slider renders
  a two-thumb control with `min_gap` and `collision: "stop" | push`, reporting
  `"lo,hi"` on the change channel; `steps` snaps natively and
  `orientation: "vertical"` rotates the track.
- **Android toggle `track_color`** (MOB-189).

### Known gaps
- The popover-family components (popover, menu, context menu, select,
  combobox, tree select, preview card, navigation menu) emit an `:anchored`
  node. The generated Android bridge renders it as of MOB-189 (verified on a
  Pixel 8 emulator) and mob 0.8.3 renders it on iOS (MOB-190, verified on
  the iPhone simulator). The Android TextField still ignores `enabled`,
  `underline`, `text_align`, `max_length`, `lines` and `caret`, which the
  vendored inputs set (MOB-197); a fresh Android native build also needs
  `link_libc` in the generated `build.zig` after mob #156 (MOB-196) and a
  launcher icon (MOB-106).

### Fixed
- **`mix mob.new --liveview` next-steps output pointed at port 4000** (MOB-78).
  The generator patches the on-device Phoenix endpoint to a per-app hashed
  port in 4200..4999 (deterministic phash2), so the WebView never talks to
  4000 — the next-steps text and moduledoc both misdirected new users. The
  browser-check step still uses 4000 because that's `mix phx.server`'s host
  default (unchanged). Docs-only; no code paths changed.

---

## [0.4.33] - 2026-09-11

### Added
- **Android `MobBridge.uiViewTree()`** (MOB-157 unblocker). The generated
  bridge now walks the current `MobNode` tree and returns the same eight-key
  JSON shape iOS emits — `type / class / label / value / frame / bg_color /
  text_color / children`, wrapped in a synthetic `root` node whose frame is the
  decor view. That closes the `{:error, :not_loaded}` `Mob.Test.view_tree/1`
  returned on Android and unblocks MOB-157's differential iOS/Android detector.

  `label` and `value` come from the usual text-carrying prop names, so a node's
  user-visible content is comparable across platforms. `frame` populates for
  nodes carrying `props["id"]` (already tracked into `elementFramesById` by
  `Modifier.onGloballyPositioned`) and is `null` otherwise — the differential
  detector picks up the difference, and a fixture author chooses which nodes
  need geometry compared. `class`, `bg_color` and `text_color` are `null` for
  now: paint resolution happens after the tree is built, and a partial answer
  would misattribute divergence.

  **iOS files are app-owned** — existing apps need `MobBridge.kt` regenerated
  or hand-ported, as MOB-97 tracked. Verified on an emulator: 4886 bytes of
  JSON, root `[0, 0, 411.4, 914.3]`, `root → scroll → column`, with every
  visible button label carried through. See
  `decisions/2026-09-10-android-view-tree-walks-the-mob-node-tree.md`.
- **`max_lines` on `:text` in the generated Android bridge.** `MobText` reads
  the prop and renders with `maxLines = n, overflow = TextOverflow.Ellipsis`.
  When it is absent the call falls back to Compose's own defaults
  (`Int.MAX_VALUE`, `Clip`), so an existing app renders exactly as before.
  Pairs with the `mob` change that adds the prop to `Mob.Renderer` and the
  iOS renderer; `MobBridge.kt` is generated once and never re-rendered, so an
  existing app must be regenerated (or its bridge re-rendered) to pick it up.
- **Measured `Wrap` layout in generated Android apps** (MOB-175). The Compose
  renderer now maps Mob's `wrap` node to `FlowRow`, including independent
  `spacing` and `run_spacing`, stable child identity, and full-width children.
  Explicit `fill_width: false` also makes a `Box` content-sized while omission
  preserves its historical full-width default. Existing apps must regenerate
  or update their native bridge template to receive this renderer branch.

### Fixed
- **A background launch now boots the BEAM** (MOB-166). Adopting the UIScene
  lifecycle put the boot in `scene:willConnectToSession:`, which only runs when
  a `UIWindowScene` connects — so a launch that connects no scene started the
  app without ever starting the runtime. That includes a background launch and,
  on iOS 15+, a prewarmed launch: for a scene-based app, prewarming calls
  `didFinishLaunchingWithOptions:` and creates no scene.

  `application:didFinishLaunchingWithOptions:` now boots too, unconditionally.
  Both entry points call one file-scope `mob_boot_runtime()` holding the only
  `dispatch_once` in the file, because a second `erl_start` in one process is
  fatal.

  `scene:willConnectToSession:` now also calls `mob_notify_window_connected()`,
  so a screen that painted before the window existed re-reads its safe-area
  insets and repaints. **Both require mob's matching change** and a native
  rebuild. Booting earlier is only safe because the screen no longer keeps a
  reading taken before a window existed, and re-reading on paint only helps if
  something causes the paint — nothing else does when a scene connects. An
  interim version gated the boot on
  `applicationState == UIApplicationStateBackground` instead; that does not
  work, because the state means background-launch *or* prewarm and cannot tell
  them apart.

  **iOS files are app-owned** — existing apps need `ios/AppDelegate.m`
  regenerated or hand-ported, as MOB-97 tracked.

- **Three bridge calls waited on the UI thread with no timeout** (MOB-164).
  `getSafeArea`, `screenInfo` and `clipboardGet` each blocked on an unbounded
  `latch.await()`. These are called from NIFs, and Android runs the BEAM with
  `-S 1:1` — one normal scheduler — so a main thread that never answers was
  not a stall but a hang: no Erlang process on the device would run again.

  Now bounded at 2 seconds, matching the other waits in the bridge. On timeout
  each returns the same value it already returns when there is no activity
  (zeros, or `nil`), so nothing about the contract changes. Pairs with the
  `mob` change that moves these NIFs to a dirty scheduler.

## [0.4.32] - 2026-09-05

### Added

- **Synthetic input in the generated Android bridge** (MOB-160). `tapXy`,
  `longPressXy`, `swipeXy`, `typeText` and `deleteBackward`, so an agent can
  drive a generated app by coordinate over Erlang distribution — no `adb`, and
  no `INJECT_EVENTS`, which is a signature permission no ordinary app can hold.
  Events are dispatched in-process at the activity's decor view. Generated apps
  shipped without any of this until now, so `Mob.Test.tap_xy/3` and friends
  returned `{:error, :not_loaded}`; `MobBridge.kt` is generated once and never
  re-rendered, so an existing app must be regenerated.

  Verified on a physical device: tap navigates between screens, long press
  fires `on_long_press`, swipe scrolls a scroll view, and typing and backspace
  change a focused field.

  Known limits, all deliberate and documented in `Mob.Test`: gestures block for
  their real duration (Android's detectors wait on posted callbacks and frame
  boundaries, and ignore synthesised timestamps); only the activity's own
  window is reachable, so dialogs and modal sheets are not; `typeText` is
  ASCII-only and rejects a whole string containing one unmappable character;
  and `clearText` is **absent on purpose** — two implementations reported
  success while clearing nothing, so `capabilities/1` reports
  `clear_text: false` and calls return `{:error, :not_loaded}`, which is the
  truth. See `decisions/2026-09-05-synthetic-input-runs-on-real-time.md`.

  Requires `mob` with the matching dirty-scheduler change: these NIFs block a
  scheduler for the gesture's duration.
- **Native frame timing in the generated Android bridge** (MOB-146).
  `renderStats()` and `renderStatsEnable()` back `Mob.RenderStats.native_*`,
  which returned `{:error, :unsupported}` on Android because there was no
  native half at all. The ring buffer lives here rather than in the NIF: the
  measurement can only be taken on the main thread, so keeping it beside the
  writer avoids a JNI hop per sample.

  The closing bracket rides the frame — `postFrameCallback` registered
  straight from the calling thread, then a post from inside it, which cannot
  run until the synchronous traversal has measured, laid out and drawn. Both
  obvious alternatives are wrong in ways that produce a plausible number rather
  than an error, and are documented in place: a `MessageQueue.IdleHandler`
  fires while the queue is empty waiting for vsync, and registering from inside
  a posted `Runnable` sits behind `ViewRootImpl`'s sync barrier and lands a
  frame late.

  Requires `mob` with the matching `native_stats` NIFs. `MobBridge.kt` is
  generated once and never re-rendered, so existing apps must be regenerated.

### Changed

- **Android navigation preserves composition identity** (MOB-146). Screens
  rendered through `AnimatedContent(contentKey = { navKey })`, which wraps
  content in `key()` — so every push, pop and reset disposed the outgoing
  composition and rebuilt the incoming one from nothing. Measured on a
  1600-node screen, physical moto g power, baseline and fix back to back:

  | transition | before | after | |
  | --- | --- | --- | --- |
  | `none` | 227ms | 128ms | 44% faster |
  | `push` | 794ms | 374ms | 53% faster |
  | `pop` | 784ms | 440ms | 44% faster |

  A steady-state re-render improves too, because `AnimatedContent`'s machinery
  is gone rather than bypassed. Navigation still costs about three times a
  re-render: nothing in a Mob screen can be skipped (`MobNode` is unstable to
  Compose's inference and this toolchain has no strong skipping), so the node
  building happens either way — what this removes is the dispose and rebuild.
  MOB-162 covers the rest.

  The slide is driven by an animated offset on a single fixed mount point
  instead of an enter/exit transition, because those only fire on insert/remove
  and insert/remove is what cost the time. **The outgoing screen no longer
  slides out simultaneously**; the incoming one slides in over the background.
  Showing both at once needs both mounted, and a parked Compose subtree
  recomposes on every render of the active screen — measured at 151ms → 273ms
  for a re-render, which is more than retention saves.

  The container background is now painted from
  `MaterialTheme.colorScheme.background`. Only one screen is mounted during a
  slide, and the window background beneath is hardcoded black, so a
  light-themed app would otherwise show a black wedge for the whole transition.
  Also gone with the enter/exit transitions: a `reset` no longer cross-fades
  (the default for `Mob.Socket.reset_to/4`), and a push no longer parallaxes
  the outgoing screen.

  The animation is keyed on `navKey` rather than on the whole root state:
  `LaunchedEffect` cancels on key change, so keying it on state meant any
  re-render landing during the slide cancelled the animation and left the
  screen parked off-canvas and **blank**, while the BEAM went on reporting the
  correct screen and assigns.

  See `decisions/2026-09-05-android-navigation-preserves-identity.md`.

## [0.4.31] - 2026-09-04

### Performance
- **The render payload is parsed in one pass on Android.** `setRootJson` went
  through `JSONObject(json).toMobNode()`, which materialised the same payload
  three times: an `org.json` tree, a second copy of every props map, then the
  nodes. `MobJson.parseNode` walks the text once and builds `MobNode`s directly.
  On a Moto G Power with a 148 KB payload, measured in isolation and at steady
  state, p50 drops from 26.1 ms to 18.2 ms — about 8 ms per frame on a dense
  screen. See `decisions/2026-09-02-single-pass-json-parser.md`.

  Prop values keep the exact runtime types `org.json` produced — `Int`/`Long`
  for integrals, `Double` for reals, real `JSONObject`/`JSONArray` for nested
  containers, and `JSONObject.NULL` for a JSON null — because `MobBridge` reads
  them by type and a wrong type reads as null rather than failing loudly. The
  generated app ships 15 JVM unit tests for this, including a differential
  comparison against the old parser, and 40,000 fuzzed trees were checked
  against a vendored copy of the real AOSP implementation during review.

### Added
- **`:scroll` can compose only the rows on screen, with `lazy: true`.** A vertical
  scroll whose sole child is a bare column (props limited to `fill_width` /
  `fill_height`, no child carrying `weight`) renders through `MobLazyList`
  instead of `Column` + `verticalScroll`. On a Moto G Power, toggling only this
  prop on a 500-row screen takes the main-thread frame cost from 498.9 ms to
  115.8 ms (p50) and from 1385.9 ms to 164.8 ms (worst frame). Lazy cost is flat
  in list length where eager grows; short lists are unaffected or marginally
  slower, so this is a long-list optimisation.

  **Opt-in on purpose.** Rows below the fold are never composed, so they never
  register a frame — `Mob.Test.element_frames` and `tap_id` cannot address them
  — and scroll position becomes index-based rather than pixel-based. `lazy_list`
  already makes that trade explicitly; making it the silent default would change
  harness behaviour under apps that never asked for it. See
  `decisions/2026-09-02-lazy-scroll-on-android.md`.

### Fixed
- **Children keep their identity across list edits.** Children of every
  container were composed positionally, so inserting or removing a row made
  each following row adopt the previous occupant's state: typed text, scroll
  offset, focus and in-flight animations all shifted by one. Children now key
  on the author's `:id` when there is one and on position when there is not, so
  nothing changes for code that never opted in. An authored id and a positional
  key live in separate namespaces, so an author whose id is literally `"3"`
  cannot collide with position 3, and a duplicate id falls back to position
  rather than merging two rows.

  Applies to all seven container sites — column, row, box, both scroll axes,
  the lazy list and the sheet body. Paired with mob 0.7.39+ for the iOS half,
  which derives keys the same way from the same rules.

  **The tab bar is not covered on Android.** iOS keys it too; Compose's
  `NavigationBar` still iterates tabs positionally, so reordering or inserting
  a tab moves per-tab state on Android and not on iOS (MOB-127).
- **The dead Android event handlers are wired into the bridge.**
  `on_long_press`, `on_double_tap`, the swipe family, the scroll family and
  `on_drag` were accepted by the Elixir API and registered a handle, but the
  Compose bridge never called them, so they were silently inert on Android
  while working on iOS. Generated apps need this template change to receive
  them (MOB-138).

  **Action required if you worked around this.** A screen that declared one of
  these and never received it may have no matching `handle_info` clause; it
  will now start receiving messages it has never seen. `on_focus` and
  `on_blur` are NOT in this set — contrary to an earlier draft of this entry,
  they were already live in 0.4.30.
- **Throttle config reaches native on Android.** Scroll and drag throttle
  settings were computed on the BEAM side and never sent, so Android ignored
  them and delivered every raw event. The config is now sent per composition
  and applied to the handlers being built. `debounce`, `leading` and `trailing`
  are accepted and stored but not yet acted on by either platform. See
  `decisions/2026-09-03-android-throttle-config-per-composition.md` (MOB-134).
- **The element-frame registry is gated on the nav generation.** `setRootJson`
  cleared the registry on navigation, but the write path had no gate, and
  `AnimatedContent` keeps the outgoing composition mounted for its whole exit
  animation — so a screen sliding away kept firing `onGloballyPositioned` and
  refilled the registry with mid-animation coordinates. `Mob.Test.element_frames`
  and `tap_id` then reported and tapped positions belonging to a screen the user
  was no longer looking at. A tracker now stamps every write with the generation
  current when it first composed, and stale writes are refused under the same
  lock that guards the clear. iOS has carried this since MOB-102/103.

  Two gaps stay open on Android and are NOT fixed here: there is no purge keyed
  on the live id set, so a same-screen re-render that drops an `:id` leaves that
  element's last frame in the registry indefinitely; and there is no
  `onDispose` compare-and-delete, so a lazy row scrolled out of range, an
  inactive tab or a dismissed sheet keeps its last position. See
  `decisions/2026-09-03-android-frame-generation-gate.md` (MOB-142).


## [0.4.30] - 2026-08-31

### Fixed
- **Generated lazy-list scroll state survives event-handle generation changes.**
  List state is retained by the node's canonical `:id` when one exists,
  otherwise by the stable event slot instead of the raw handle (which becomes
  generation-tagged in mob 0.7.38+), and negative unhandled sentinels map to
  no key rather than colliding with slot 255. Scroll position is preserved
  across re-renders with no per-frame growth of the retained-state map. With
  mob ≤ 0.7.37 this degrades to exactly the previous slot behavior; **mob
  0.7.38+ requires a template generated at 0.4.30+** or lazy lists reset
  scroll position on every re-render. Ships a generated instrumentation test.
  Companion to mob#114.

## [0.4.29] - 2026-08-31

### Fixed
- **Android: a replacement sheet no longer inherits its predecessor's hidden
  or already-dismissed state.** The generated sheet renderer keys presentation
  state (visibility + the exactly-once dismissal flag) by the sheet node's
  `id`, canonicalized across every JSON id form (string, number, boolean,
  explicit null, array, object — key order irrelevant; `""`, `0`, `false`,
  and `null` are all distinct from an absent id, which keeps the previous
  slot-scoped behavior). A replaced sheet's presentation is deactivated on
  disposal, so a late dismiss callback can neither hide the new sheet nor
  suppress its `{:dismiss, tag}`; re-renders that keep the same `id` update
  content in place without re-presenting. Ships generated instrumentation
  coverage (`SheetIdentityTest`). A narrow dismiss-races-re-render window
  remains until mob's generation-tagged event handles land (mob#114, in
  revision) — this fix never widens it.

## [0.4.28] - 2026-08-30

### Fixed
- **0.4.27's published package could not compile.** The compile-time Zig-pin
  reader loaded the repository-root `.tool-versions`, which Hex omits from
  packages, so a clean compile of the published artifact raised `File.read!`.
  The pin now ships in `priv/zig-version` (included in the package), a
  lockstep test guards drift against the repo's `.tool-versions`, and a
  packed-archive regression builds and installs the archive from real
  unpacked Hex source. Use 0.4.28 instead of 0.4.27.

## [0.4.27] - 2026-08-30

### Fixed
- **Generated projects pin the Android Zig toolchain.** `.tool-versions` now
  includes `zig 0.17.0-dev.269+ebff43698` (derived at compile time from
  mob_new's own pin), so a first `mix mob.deploy --native` no longer fails
  toolchain detection on Android. LiveView-generated projects, which
  previously received no `.tool-versions`, now get one too; an existing
  `.tool-versions` is never clobbered. The generated header notes that the
  zig dev pin requires mise (asdf cannot fetch historical nightlies).
  Companion to mob_dev 0.6.29's corrected install guidance.

## [0.4.26] - 2026-08-29

### Fixed
- **Generated Android bridge now exposes `MobBridge.screenInfo()`.** Mob's
  optional JNI binding (`nif_screen_info`, mob 0.7+) expects a static
  `screenInfo(): FloatArray` returning `[w, h, density, top, bottom, left,
  right]` in dp; generated bridges omitted it, so `Mob.Test.screen_info/1`
  returned all zeros on Android. Uses `currentWindowMetrics` +
  `getInsetsIgnoringVisibility(systemBars | displayCutout)` on API 30+, with a
  `decorView`/`rootWindowInsets` fallback below. Template lint rejects
  generated bridges that omit or misplace the entrypoint. Existing apps must
  regenerate or hand-port the bridge to pick this up.

## [0.4.25] - 2026-08-27

### Added
- **Generated Android intrinsic Sheet support.** The renderer parses typed
  content detents from the JSON array, hugs short content, caps against the
  configured `max_height` and the current parent constraint, and applies
  internal vertical scrolling to overflow. `:medium`/`:large` behaviour is
  unchanged.
- **Generated Android composite Box accessibility.** `accessibility_label`
  becomes `contentDescription`, an explicit button role is preserved even with
  no tap handle, `disabled` semantics are exposed, disabled interaction does
  not dispatch, and a passive labelled Box does not become a button.

### Fixed
- **A content Sheet containing a scrollable child crashed the app.** The
  content-detent path wrapped the sheet body in `verticalScroll`
  unconditionally, and Compose throws when a scrollable is measured with an
  infinite max height — so a `scroll` or `lazy_list` inside `detents:
  [:content]`, the most natural use of an intrinsic sheet, died at first
  measure with `IllegalStateException: Vertically scrollable component was
  measured with an infinity maximum height constraints`. The sheet now only
  adds its own scroll when the content has none; the height cap applies either
  way and the child keeps owning its scrolling.
- A disabled Box dispatched taps unless it also carried an explicit button
  role, while simultaneously reporting `disabled()` semantics — announced as
  disabled to TalkBack and still firing. iOS disables every Box regardless of
  role, so this was also a platform split.
- A Box declared `accessibility_role: :button` whose tap is handled by an
  ancestor was announced as "button, disabled", because Compose publishes
  disabled semantics whenever `clickable`'s `enabled` is false.
- The Sheet height cap sat outside the node's own padding, so a padded sheet
  overshot `max_height`; iOS caps the already-padded body.

### Changed
- **Generated projects now require `{:mob, "~> 0.7.32"}`** (was `"~> 0.7.31"`).
  Intrinsic Sheet detents and composite Box accessibility only reach the
  generated Android renderer because mob 0.7.32 validates and encodes them; on
  an older mob those props never arrive and the behaviour silently degrades.

## [0.4.24] - 2026-08-27

### Added
- **Android Sheet renderer** — `Mob.UI.sheet/2` now renders on Android as a
  Material 3 `ModalBottomSheet`, matching the iOS `.sheet` primitive that
  shipped in mob 0.7.29. Supports `:detents` (medium-only sheets included),
  `:background`, `:scrim` (applied exactly, unlike iOS where the system owns
  dimming opacity), `:corner_radius`, and the custom drag indicator props.
  Until now `Mob.UI.sheet/2` was an iOS-only primitive in practice: generated
  Android apps had no sheet case at all and rendered nothing.

### Fixed
- **Sheet dismissal delivers `{:dismiss, tag}`, not `{:tap, tag}`.** The
  renderer routed dismissal through `MobBridge.nativeSendTap`, but
  `Mob.UI.sheet/2` documents `:on_dismiss` as `{:dismiss, tag}` and iOS
  delivers that. A screen written to the documented contract never matched:
  `Mob.Screen` forwards the unmatched message to `handle_info`, raising
  `FunctionClauseError` and killing the screen process — or a catch-all
  swallowed it, leaving the BEAM unaware the sheet had closed and unable to
  re-present it. Adds the `nativeSendDismiss` extern on `MobBridge` and the
  matching `beam_jni.c` thunk (MOB-104).
- **`detents` was never read from real BEAM data.** `detentsProp` cast
  `props["detents"] as? List<*>`, but JSON array props arrive as
  `org.json.JSONArray`, which is not a Kotlin `List` — so the cast always
  failed and every sheet silently fell back to `["medium", "large"]`. The
  medium-only detent could only ever trigger from a hand-built `MobNode` in a
  test. Now branches on `is JSONArray`, the pattern already proven for `:tabs`.

### Changed
- **Generated projects now require `{:mob, "~> 0.7.31"}`** (was `"~> 0.7"`).
  The generated Android `beam_jni.c` calls `mob_send_dismiss`, which mob only
  exports from 0.7.31. With the looser constraint an older mob resolved fine
  and then failed late in `mix mob.deploy --android --native` with
  `call to undeclared function 'mob_send_dismiss'`.

### Upgrading
- **Existing Android projects need a hand-port.** `MobBridge.kt` and
  `beam_jni.c` are app-owned and never re-rendered, so regenerating is not
  enough. `mix mob.doctor` (mob_dev) warns when a project still carries the
  old wiring and prints the two-line change. If you worked around the old
  behaviour by matching `handle_info({:tap, tag}, ...)` for a sheet dismissal,
  that clause is now dead — switch it to `{:dismiss, tag}`.

## [0.4.23] - 2026-08-26

### Fixed
- **Generated Android `MobNativeViewRegistry.render()` didn't guard the
  MOB-100 exhaustion sentinel.** mob 0.7.28 fixed native component handle
  pool exhaustion by returning a `-1` sentinel (instead of crashing) when
  the pool is full; iOS's `MobNativeViewRegistry.view(for:)` was updated
  to skip rendering on `-1`, but the generated Android template's
  `render()` still treated any non-null `component_handle` as valid,
  wiring up a native view against an unregistered handle. Now mirrors
  iOS: `if (handle < 0) return`.

## [0.4.22] - 2026-08-26

### Fixed
- **Android JNI owner mismatch for tier-2 native components.**
  `MobBridge.kt.eex` declared `nativeDeliverComponentEvent` as a bare
  `external fun` on `MobNativeViewRegistry`, but the generated JNI export
  is `Java_<pkg>_MobBridge_nativeDeliverComponentEvent` — JNI resolves a
  native method by its declaring class, so a real event from a Compose
  native component threw `UnsatisfiedLinkError`. Moved the declaration
  onto `MobBridge` as `@JvmStatic external fun`, matching every other
  `nativeDeliver*` callback in the file. Added
  `MobNew.Templates.Lint.native_funs_owned_by_mob_bridge/1` (wired into
  the standard `check_kotlin/1` lint pass) — the existing
  `external_fun_jni_consistency/2` only checked that Kotlin and C agreed
  on the function NAME, not which class actually owned the Kotlin
  declaration, so it stayed green through this exact bug; the new check
  is brace-depth aware, catching a native fun nested inside another
  class within `object MobBridge` too, not just one declared on an
  entirely different object. (MOB-98)

## [0.4.21] - 2026-08-25

### Added
- **Generated `MobBridge.kt`'s font resolver now walks mob's font
  fallback chain**, part of the mob custom-fonts feature (see
  [`mob`'s `MOB_FONTS.md`](https://github.com/GenericJam/mob/blob/master/MOB_FONTS.md)).
  `setTheme` parses the `_font_fallback` array pushed by
  `Mob.Theme.set/1` into `MobBridge.fontFallback`; `fontFamilyProp`'s
  `resolveOneFontName` walks `[the node's own font] + fontFallback` in
  order, trying each candidate (bundled `res/font/` resource first,
  then a raw system family name) until one resolves.

### Fixed
- **The fallback chain above never actually triggered a fallback.**
  `Typeface.create(String, Int)` never returns null and rarely throws
  for an unrecognized family name — per its own documentation it
  silently substitutes `Typeface.DEFAULT`. `resolveOneFontName`'s
  `try/catch` around it never caught this, so the first fallback
  candidate always "succeeded" (as the system default) and the walk
  never reached the real fallback font. Found via physical-device
  verification (Android emulator running Android 15) immediately
  after this feature's own device check — row C of the test screen
  showed the plain system font instead of the expected fallback.
  Now detects failure via reference-equality against `Typeface.DEFAULT`
  and logs + continues the walk instead. Re-verified on the same
  emulator: the fallback font renders correctly. (MOB-94)

## [0.4.20] - 2026-07-07

### Added
- **Scaffolded `MobBridge` audio-probe Kotlin methods** backing mob 0.7.18's
  `Mob.Audio` probes. `audioOutputStatus()` (volume / mute / route / other-audio
  via `AudioManager`) and `audioOutputLevel(source)` (peak/RMS dB from a
  short-lived `Visualizer` on `Mob.Audio`'s own player session, which works with
  `RECORD_AUDIO`; length-1 error codes the NIF maps to atoms). Plus mic
  `input_level` metering via `MediaRecorder.getMaxAmplitude` for the agent
  "ears" (MOB-35). Device-verified on a Moto G power (2021). (#25, #31)

---

## [0.4.19] - 2026-07-04

### Added
- **Generated `MobBridge` keep-awake method** for `Mob.Device.keep_awake/1`
  (mob 0.7.17). Generated Android apps get a `MobBridge.keepAwake(Int)` that
  toggles the window's `FLAG_KEEP_SCREEN_ON` on the UI thread — no permission.
  Adds the `android.view.WindowManager` import. Requires mob 0.7.17+.
  Device-verified on moto g power (2021). (MOB-20, #30)

## [0.4.18] - 2026-07-04

### Added
- **Generated Android network-connectivity callback** for
  `Mob.Device.network_state/0` (mob 0.7.16). `MainActivity` registers a
  `ConnectivityManager.NetworkCallback` that maps `NetworkCapabilities` to
  online / transport / expensive / validated and delivers the snapshot to the
  BEAM through a `beam_jni.c` trampoline (`nativeNotifyConnectivity` →
  `mob_send_connectivity_changed`); `onLost` re-queries the active network
  rather than assuming offline. Adds `ACCESS_NETWORK_STATE` to the manifest.
  Generator test covers the rendered extern / thunk / permission. Device-verified
  on moto g power (2021). (MOB-14, #28)
- **`mob_audio_capture` pre-trusted in generated apps** so the plugin activates
  without a manual trust prompt. (MOB-34, #29)

## [0.4.17] - 2026-07-04

### Added
- **Generated `MobBridge` torch method** for `Mob.Torch` (mob 0.7.15). Generated
  Android apps get a `MobBridge.torch(String)` that toggles the rear-camera torch
  via `CameraManager.setTorchMode` — no capture session, no `CAMERA` permission.
  It finds a camera with a flash unit, no-ops on flash-less devices, and swallows
  transient camera-access failures. Adds a not-required `android.hardware.camera.flash`
  `<uses-feature>` so flash-less devices still install. Requires mob 0.7.15+.
  Device-verified on moto g power (2021). (MOB-15, #27)

## [0.4.16] - 2026-07-04

### Added
- **Generated `MobBridge` registers the magnetometer / compass path** for
  `Mob.Motion`'s `:magnetometer` sensor (mob 0.7.14). `motion_start` parses the
  requested sensor set out of its spec arg and, only when `:magnetometer` was
  asked for, registers `TYPE_MAGNETIC_FIELD` + `TYPE_ROTATION_VECTOR` and routes
  through the new `nativeDeliverMotionMag` JNI thunk (with the matching
  `beam_jni.c` binding to `mob_deliver_motion_mag`). Accel/gyro-only apps keep
  the byte-identical 3-key path. Requires mob 0.7.14+. (MOB-6, #26)

### Added
- **`MobBridge.openSettings/1` scaffolding** for `Mob.Device.open_settings/1`
  (mob 0.7.8). Generated Android apps can now open an OS settings screen by
  target: `:app` (app details / permissions), `:notifications`, or
  `:exact_alarm` (with the correct SDK 31+ guard and a fallback to the app
  page). iOS needs no companion (the NIF opens the single app settings page).

## [0.4.14] - 2026-06-25

### Added
- **Device-orientation lock works out of the box.** Generated apps now ship the
  companion native hooks that `Mob.Device.lock_orientation/1` /
  `unlock_orientation/0` need to actually hold a rotation (mob 0.7.7+):
  - iOS: `AppDelegate` returns `mob_locked_orientation_mask()` from
    `application:supportedInterfaceOrientationsForWindow:` (the window-level
    override that holds the lock over the root view controller), and `Info.plist`
    declares the landscape + upside-down `UISupportedInterfaceOrientations`.
  - Android: `MobBridge.orientationLock/1` → `setRequestedOrientation`, and
    `MainActivity.onConfigurationChanged` forwards rotations to the BEAM via a
    `nativeNotifyOrientation` → `mob_send_orientation_changed` JNI thunk, so
    `Mob.Device.orientation/0` and the `:display` subscription track rotations.

## [0.4.13] - 2026-06-24

### Added
- **The generated demo's theme picker now offers Material 3 and Liquid Glass**
  alongside Light and Dark (a 2×2 grid). "Material 3" applies
  `MobThemes.Material3` (M3 baseline palette + shape scale); "Liquid Glass"
  applies `MobThemes.ObsidianGlass`, which renders real `glassEffect` translucent
  surfaces on iOS 26+ (`.ultraThinMaterial` fallback on iOS 17–25). Both themes
  already shipped in the `mob_themes` dependency; this just wires them into the
  picker. The new tabs are gated behind the showcase (non-`--blank`) build, so a
  `--blank` app, which doesn't depend on `mob_themes`, stays clean and keeps just
  Light/Dark.

### Fixed
- **Tapping a local notification now brings the generated Android app to the
  foreground.** The template's `NotificationReceiver.onReceive` built and posted
  the notification but never set a content intent, so the tap was a no-op in
  every scaffolded app. It now attaches a `PendingIntent` that relaunches
  `MainActivity` (singleTop) carrying the payload under `mob_notification_json`
  — the exact key `MainActivity.onCreate`/`onNewIntent` already read to forward
  it to the BEAM. A `ProjectGeneratorTest` case asserts the rendered
  `MobBridge.kt` wires `setContentIntent` + `PendingIntent.getActivity` + the
  payload key, so the template can't silently regress. Verified end-to-end on a
  physical device. (#23)

  Known limitation (not fixed here): for *local* notifications, a warm tap
  forwards the payload on the next screen mount rather than to the live screen,
  since `MobBridge.notifyPid` is only set by the push-registration path. The tap
  reliably foregrounds the app; live in-app delivery on a warm tap needs
  separate core/host plumbing.

---

## [0.4.11] - 2026-06-19

### Changed (default scaffolding)
- **Generated Android apps no longer ship a foreground service or Firebase by
  default.** Removed the `dataSync` `BeamForegroundService`, the FCM
  `MobFirebaseService`, the `google-services` plugin/classpath + firebase
  dependency, the placeholder `google-services.json`, the FGS permissions, and
  the `MobBridge` background-keep-alive methods from the template. Both drew
  Google Play policy scrutiny (unused `dataSync` FGS / `c2dm` permissions) on
  apps that used neither. They are now opt-in: background keep-alive via the
  `mob_background` plugin, FCM via the `mob_notify` plugin (whose `gradle_dep`
  auto-merges; the host service + `google-services` are documented
  `host_requirements`). `POST_NOTIFICATIONS` stays (local notifications).

---

## [0.4.10] - 2026-06-19

### Added
- **`build.zig` links plugin `:cpp_archive` static libs** via
  `-Dplugin_static_libs` across the android JNI, iOS sim, and iOS device
  templates — pairs with mob_dev 0.6.10's cpp_archive plugin path. (#22)
- **`mix mob.new` scaffolds a `Mob.ScreenCase` test** for the generated home
  screen (`test/<app>/home_screen_test.exs`), pairs with mob 0.7.2. (#21)

---

## [0.4.9] - 2026-06-17

### Fixed
- **Generated Android apps now support 16 KB memory page sizes** (Google Play
  requirement on Android 15+). The android `build.zig` links `lib<app>.so` and
  `libsqlite3_nif.so` with `-Wl,-z,max-page-size=16384`, so their LOAD segments
  align to 16 KB. Without it, Play rejects the AAB with "app does not support
  16 KB memory page sizes". The prebuilt ERTS `lib*.so` were already 16 KB-aligned
  by the OTP NDK build; only the two zig-linked app libs needed the flag. Pinned
  by a generator test. (Apps generated before 0.4.9 need the flag added to their
  app-owned `android/app/src/main/jni/build.zig`.)

---

## [0.4.5] - 2026-06-16

### Added
- **Android x86_64 emulator slice in generated apps** (resolves GenericJam/mob#20).
  `build.gradle` abiFilters gains `x86_64` + `OTP_RELEASE_X86_64`; `CMakeLists.txt`
  and `build.zig` handle the x86_64 ABI. Pairs with mob_dev 0.6.4's x86_64 OTP
  runtime, so generated apps run on x86_64 emulators (Intel / CI hosts).

## [0.4.4] - 2026-06-16

### Added
- Generated `mob.exs` ships `config :mob, :trusted_plugins` with the shared mob
  first-party signing-key fingerprint for all official plugins. The bundled
  showcase plugins (now signed on Hex) clear the signature gate out of the box —
  no `acknowledge_unsafe_plugins` needed — and any other first-party plugin a
  user activates is pre-trusted.

## [0.4.3] - 2026-06-15

### Fixed
- **Android `build.zig`: wire `erts`/`jni` imports for plugin zig NIFs.** The
  plugin-zig-NIF compile path passed `.mob_dir` to `addZigObject`, but the
  `ZigObjectOptions` struct had no such field and the helper never wired the
  `@import("erts")` / `@import("jni")` named modules a plugin NIF needs — so any
  app activating a zig-NIF plugin (camera/location/biometric all ship one)
  failed to build for Android. Added the field + module wiring (mob_erts.zig /
  mob_zig.zig, std-only + PIC). Found + fixed verifying the showcase on a
  physical Android phone.

## [0.4.2] - 2026-06-15

### Added
- **Showcase plugins by default.** Generated apps now depend on `mob_camera`,
  `mob_location`, `mob_biometric`, and `mob_themes`, activate them in `mob.exs`
  (`config :mob, :plugins` / `:styles` / `:default_style`), and the home screen
  enumerates `Mob.Plugins.screens/0` to auto-list each plugin's demo screen — so
  a fresh app demonstrates real device capabilities out of the box (the mob
  analogue of `mix phx.new` shipping Ecto). Remove any plugin from `mix.exs` +
  `mob.exs` to drop it; the home list and native build adjust with no other edits.

### Fixed
- `--local` (path-dep) generation now marks the `:mob` path dep `override: true`,
  so a local mob checkout satisfies the `mob ~> 0.7` requirement the Hex showcase
  plugins declare (Mix won't otherwise use a path dep for a Hex sub-requirement).

## [0.4.1] - 2026-06-12

### Fixed
- The sample `CameraScreen` template survived the 0.4.0 capability strip while
  its native half didn't — generated apps warned on the removed `Mob.Camera`
  core API and would crash on that screen. Removed the screen and its home
  nav entry (caught by the published-archive smoke test).

## [0.4.0] - 2026-06-12

### Changed
- **Generated apps target mob 0.7 / mob_dev 0.6** (the plugin-extraction majors).
- **Templates stripped of the extracted capabilities** — camera capture/frame-stream Kotlin, camera/scanner/notify code, media-read + notification permissions, the scanner `<activity>`, and the preset-theme switcher (now Light/Dark baseline; presets ship in the `mob_themes` style package). The plugins re-supply each via their manifests on activation.
- iOS plugin objc NIFs build with Apple clang (`addObjcObject`); Android `build.zig` gains the `plugin_zig_nifs`/`plugin_jni_sources` options.
- Notification delivery state rides the generated `io.mob.plugin.MobNotifyHub` (host code and the `mob_notify` plugin share it without cross-package references).

### Fixed
- Dead dotfile templates deleted (byte-diff-proven); `.credo.exs` now actually ships in archive-generated apps (it was silently dropped by the archive's dotfile-excluding wildcard); the inline `.tool-versions` pins Elixir 1.20.0 final (was rc.5 — the on-device stdlib-skew version).

## [0.3.16]

### Fixed
- **Generated Android apps are now shippable to Play out of the box.** The `android/app/build.gradle` template was missing three things every release build needs, so a freshly generated app crashed or got rejected at the Play Store (all three hit while shipping a real app):
  - **`useLegacyPackaging true`** (new `packagingOptions { jniLibs { … } }` block). AGP defaults release App Bundles to `extractNativeLibs=false`, leaving native libs packed in the APK — but the BEAM `dlopen`s `lib<app>.so` by absolute path and execs `inet_gethost`/`epmd` as real processes, so they must be on the filesystem. Without this the app crashes on launch on a Play-installed split (`dlopen … library not found`); debug builds default to `true`, which masked it.
  - **Release `signingConfigs`** reading `android/keystore.properties` (generated by `mix mob.setup.google_play`), wired into `buildTypes.release` — otherwise the release AAB is unsigned and Play rejects it.
  - **`compileSdk`/`targetSdk` 34 → 35** — Play requires API 35 for new apps and updates.

## [0.3.15]

### Added
- **Test-harness driving in `MobBridge.kt.eex` (Kotlin side of mob #40; companion to mob 0.6.23).** Generated apps gain the bridge methods mob's Zig NIFs call so a remotely-connected agent can capture, scroll, and locate elements over Erlang dist with no `adb`: `screenshot(format, quality, scale)` (`PixelCopy` → PNG/JPEG bytes, decor-view `draw` fallback pre-API-26); an id-keyed `ScrollHandle` registry with `scrollInfo(id)`/`scrollTo(id, x, y)` (`pixel` for `ScrollState`/`verticalScroll`, `index` for `LazyListState`); and `frameTrackingModifier(id)` (`testTag` + `onGloballyPositioned`) feeding `elementFrames()` → JSON `{id:[x,y,w,h]}` in dp. Opt-in per `:id`; untagged nodes get no tracking modifier. Registries clear on navigation. Verified end-to-end on a moto g power (Android 11) via a generated app.
- **Android WebView handles HTML file inputs.** `MobWebView` wires `onShowFileChooser`, so `<input type="file">` in an embedded page now opens the system picker instead of silently doing nothing.

### Fixed
- **Bridge scroll/element-frame registries are now thread-safe.** `scrollHandlesById` and `elementFramesById` are written from the Compose main thread (registration / `onGloballyPositioned`) and read from the NIF/binder thread (`scrollInfo`/`scrollTo`/`elementFrames`). They were plain `mutableMapOf`, so a concurrent layout during a read could throw `ConcurrentModificationException`. Both are now `ConcurrentHashMap` (weakly-consistent iteration, no CME), and `scrollHandle/1` uses `computeIfAbsent` so a registration race can't drop a handle. (iOS already guarded its registry with `@synchronized`.)

## [0.3.13]

### Fixed
- **Generated `.credo.exs` now actually runs ex_slop.** The template registered `{ExSlop, []}` under `checks.enabled`, but ex_slop ≥ 0.4.2 is a Credo *plugin* — listed as a check it's ignored as an "undefined check" and runs *zero* ex_slop checks, silently (the build still passes, so the regression is invisible). Generated projects have had AI-slop linting disabled. Now registered under `plugins:`, with the dep pinned to `~> 0.4.2` (the plugin-API version) so config and version can't drift. A generator test pins it. (The mob/mob_dev/mob_new repos themselves are unaffected — they're on ex_slop 0.4.0, where ExSlop is still a check and the existing wiring is correct.)

## [0.3.12]

### Fixed
- **Generated `.gitignore` now excludes native build artifacts and signing secrets.** The template only ignored `_build`/`deps`/`*.beam`/`android/app/build/`, so a fresh project that ran a native build and then `git add -A` would commit `.cxx/` and `.zig-cache/` outputs, the bundled OTP zip (~19 MB), compiled `*.o`/`*.so`/`*.a`, and — worst — the Android signing keystore + `keystore.properties`. Both generation paths are covered: the bare-Mob `.gitignore` heredoc, and `patch_gitignore/1` on the LiveView path now appends the native-excludes block to Phoenix's own `.gitignore` (idempotent, sentinel-guarded). A generator test pins the critical patterns. Surfaced when pushing a fresh project to GitHub and finding build junk staged.

## [0.3.11]

### Fixed
- **Android WebView now fills its bounds** — `MobWebView` sets `MATCH_PARENT` layout params plus `useWideViewPort` / `loadWithOverviewMode`. The WebView previously defaulted to `wrap_content`, so any full-viewport page loaded into it (CSS `100vh` / `100%` — e.g. an embedded xterm.js terminal) measured its container as 0px and rendered blank. Surfaced while building a terminal-in-mob proof-of-concept; fix verified on a physical Android device (xterm.js terminal renders and accepts input). iOS WKWebView is unaffected — it's sized by its SwiftUI frame, so `vh` units already resolve.

## [0.3.10]

### Added
- **`MobBridge.kt.eex` ships `audio_play_at` and supporting WAV chunk walker.** Pairs with `Mob.Audio.play_at/4` in mob 0.6.17 — sample-accurate scheduled playback against the Android audio hardware clock via `AudioTrack` in `MODE_STREAM`. Coarse `Thread.sleep` + 3 ms busy-wait for sub-buffer-tick wakeup precision, `THREAD_PRIORITY_AUDIO` to favour scheduling, 64 KB chunked feed from `RandomAccessFile` so multi-MB stems don't load fully into memory. Per-device output-latency calibration via `AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER` / `PROPERTY_OUTPUT_SAMPLE_RATE`, cached after first probe.
- WAV header parser handles intermediate `LIST` / `INFO` chunks between `fmt ` and `data` — ffmpeg-generated WAVs often emit metadata chunks the naive "header is at byte 44" approach would skip.

### Fixed
- `audio_stop_playback` no longer bails early when no legacy `MediaPlayer` is active. Previously the `audioPlayer ?: return` short-circuit prevented the scheduled-track cleanup from running, so apps using `audio_play_at` exclusively had a Stop call that silently no-op'd on the audio path while the UI thought it had stopped.

## [0.3.9]

### Fixed
- **Android `build.zig.eex` template now exposes `tflite_static` as a `b.option`** and threads it into the `driver_tab_android` build options alongside `nx_eigen_static`. Without this, any newly-scaffolded project that adds a static NIF and runs `mix mob.regen_driver_tab` would fail to compile with `error: root source file struct 'options' has no member named 'tflite_static'` — the driver_tab generator unconditionally references `build_options.tflite_static`, but the template only declared `nx_eigen_static`. Asymmetry surfaced while wiring up a fresh rustler-using test app; the fix restores symmetry between the two guarded NIFs that mob_dev's StaticNifs defaults declare.

## [0.3.8]

### Added
- **`project_swift_sources` build hook on iOS templates.** Both `ios/build.zig.eex` and `ios/build_device.zig.eex` now accept `-Dproject_swift_sources=<absolute,paths>` — a comma-separated list of extra Swift sources to compile into the same `swiftc` invocation as Mob's bridge sources. Empty/unset is a no-op. Paired with `mob_dev`'s `:project_swift_sources` mob.exs key (mob_dev#6) so downstream apps can ship project Swift without patching the generator. Originally proposed by @dl-alexandre.
- `MobBridge.kt.eex`: `MobTextField` now honours `secure: true`. Applies
  `PasswordVisualTransformation()` to mask input and overrides the
  keyboard type to `KeyboardType.Password` (autocorrect off, no
  suggestions strip). Mirrors the iOS-side `secure` prop landing in
  mob 0.6.x. The Elixir cleartext still reaches the BEAM via
  `on_change` so apps hash/store the value as normal.

  Existing apps generated from prior templates are unaffected — the
  prop is a no-op there. Regenerating or hand-porting `MobBridge.kt`
  enables masking.

## [0.3.7]

### Added
- **MaterialTheme follows BEAM-side `Mob.Theme` out of the box.** Apps generated from `mix mob.new` now wire Compose's MaterialTheme to the BEAM-pushed theme so Material 3 system widgets (NavigationBar, Button, …) match whatever `Mob.Theme.set(...)` the host has active — no more white-on-light NavigationBar over a dark Obsidian / ObsidianGlass page. Two pieces:
  - `MobBridge.kt`: `setTheme(json)` JNI handler called by `mob 0.6.14`'s new `:mob_nif.set_theme/1`. Decodes the resolved palette JSON into a `mutableStateOf<Map<String, Long>?>` (Compose-observable; cross-thread-safe via a main-looper hop).
  - `MainActivity.kt`: reads `MobBridge.themeColors` and builds `darkColorScheme(...)` from it. Mob's `surface_raised` / `muted` map onto Material 3's `surfaceVariant` / `onSurfaceVariant` (same role). Stock `darkColorScheme()` covers the brief gap between `setContent` and the BEAM's first theme push.
- Requires `mob ≥ 0.6.14`. Older runtimes don't define the `setTheme` Bridge method or call the NIF, so MaterialTheme just stays on the fallback — no breakage, but the system widgets won't follow `Mob.Theme.set/1`.

## [0.3.6]

### Added
- **`Mob.Camera.start_frame_stream/2` Android support baked into the template.** Apps generated from `mix mob.new` now ship the Kotlin side (`camera_start_frame_stream`, `camera_stop_frame_stream`, `deliverFrame`, `centerCropAndScale`, `bitmapToRgbF32`, `bitmapToBgraU8`) plus the JNI thunk (`nativeDeliverCameraFrame`) wired through to `mob_deliver_camera_frame`. Prior to this, projects generated from `mob_new` ≤ 0.3.5 would fail at NIF load against `mob ≥ 0.6.8` — the new JNI bindings for `camera_start_frame_stream` / `camera_stop_frame_stream` are `cacheRequired`, so missing static methods caused the app to crash on launch.
- **`aspect_ratio` modifier prop** in `nodeModifier` (Android) — wraps `Modifier.aspectRatio(r)`. Useful for locking camera + canvas overlays to a 1:1 square so model-space coordinates align with the visible preview area.

### Fixed
- **`MobCameraPreview` Z-order and stability fixes** so Compose overlays (status text, bounding boxes, etc.) drawn on top of the camera actually render:
  - Switched `PreviewView` from default `ImplementationMode.PERFORMANCE` (SurfaceView, punches through above Compose and hides overlays) to `COMPATIBLE` (TextureView, renders inside the normal Compose Z-order).
  - Moved the camera bind out of `AndroidView.update` (which re-runs on every recomposition and caused continual `unbindAll` / `bindToLifecycle` cycles whenever any sibling state ticked — e.g. an FPS counter — making the surface flicker and fight with overlays) into a `LaunchedEffect(frameActive, cameraSelector)` keyed only on values that should trigger a rebind.
  - Added `Modifier.clipToBounds()` to the `AndroidView` wrapping the `PreviewView` so the surface texture can't bleed past its declared layout bounds.
  - `PreviewView.scaleType = FILL_CENTER` to match the model-side center-crop in `MobBridge.deliverFrame`, so overlay-canvas coords align with the preview underneath.
## [0.3.5]

### Fixed
- `beam_jni.c.eex`: restored the closing `}` for `nativeDeliverVendorUsbEvent`. Without it, clang sees nested function definitions and rejects every `JNIEXPORT` that follows ("function definition is not allowed here") — C compilation fails immediately on any project generated from 0.3.3/0.3.4.
- `MobBridge.kt.eex`: removed three duplicate imports (`IntentFilter`, `ConcurrentHashMap`, `AtomicInteger`). Each now appears exactly once in the alphabetised bottom-of-file import block. kotlinc was rejecting with "Conflicting import" so `gradleDebug` failed on any project generated from 0.3.3/0.3.4.
- `beam_jni.c.eex`: removed a 276-line duplicate Bluetooth Classic JNI block (lines 533-808 mirrored 256-531 verbatim). Caused "redefinition of `Java_..._MobBridge_nativeDeliverBt*`" errors at compile time. The canonical first block stays. (Surfaced by the new `clang -fsyntax-only` test below — string-match generator-test assertions still passed because the substrings exist, just twice.)

All three regressions were introduced by the 0.3.3 BT-PR merge taking the union of imports / blocks during conflict resolution, when the 0.3.2 fix had specifically de-duplicated them. Reported by external user on master 2026-05-17.

### Added
- `MobNew.Templates.Lint` — module of structural lints for generator-rendered native source files. 8 checks: `balanced_braces`, `balanced_parens`, `balanced_brackets`, `no_eex_leaks`, `unique_kotlin_imports`, `unique_swift_imports`, `external_fun_jni_consistency`, plus `check_kotlin/1` / `check_c/1` / `check_swift/1` aggregate functions. Returns a list of issue maps; empty list = clean. 25 unit tests cover each check red-then-green.
- Generator tests now use `Lint.check_kotlin/1` and `Lint.check_c/1` instead of inline brace-counting + import-dedup logic. Single source of truth; clearer failure messages.
- New cross-file consistency test: asserts every `external fun nativeFoo(...)` in MobBridge.kt has a matching `Java_..._MobBridge_nativeFoo(...)` JNI thunk in beam_jni.c. Catches "added the Kotlin side but forgot the C thunk" (or the reverse).
- New `clang -fsyntax-only` test (`@tag :requires_android_ndk`) that invokes the NDK's clang against the rendered `beam_jni.c`. Catches the full class of "actually broken C" — typos, wrong arg counts, duplicate definitions — that tier-1 structural lints can miss. Skips cleanly when the Android NDK isn't installed (mirrors the existing `:requires_zig` pattern).

## [0.3.4]

### Added
- `CLAUDE.md` "Release flow" section pointing at the canonical process
  in [`mob/RELEASE.md`](https://github.com/GenericJam/mob/blob/master/RELEASE.md)
  (URL form so it resolves without a local mob checkout). mob_new
  specifics: generator tests need `MOB_DIR=/Users/kevin/code/mob` set
  when running from a worktree (the resolver looks for `mob` alongside
  the project and the worktree path breaks that assumption).
- `.githooks/pre-push` — same script shipped in mob (cheap preflight
  always, release preflight when `mix.exs` changed). Activate per
  clone or worktree with `git config core.hooksPath .githooks`.

## [0.3.3]

### Added
- Bluetooth Classic peripheral codegen (`MobBridge.kt.eex`, `beam_jni.c.eex`, `AndroidManifest.xml.eex`) — generated apps now include the Kotlin BroadcastReceivers, JNI native_* externs, and Android permissions for the `Mob.Bt` runtime API (HFP / SPP / HID). Companion to `mob` 0.6.5's `Mob.Bt` module. Contributed by [@HeroesLament](https://github.com/HeroesLament) ([#4](https://github.com/GenericJam/mob_new/pull/4)).

## [0.3.2]

### Fixed
- HexDocs `source_url` and `source_url_pattern` pointed at the wrong repo (`mob` instead of `mob_new`) and at a non-existent `/mob_new/` subdirectory prefix; the rendered `</>` glyphs all 404'd. Corrected to `github.com/genericjam/mob_new/blob/master/...`.
- Template fix: `beam_jni.c.eex` was missing the closing `}` for `nativeDeliverVendorUsbEvent` before the BT JNI thunks began — every subsequent `JNIEXPORT void JNICALL` was rejected by clang with "function definition is not allowed here". Generator tests never caught this because they grep rendered output, not compile it.
- Template fix: `MobBridge.kt.eex` duplicated three imports (`IntentFilter`, `ConcurrentHashMap`, `AtomicInteger`) alongside the BT Bluetooth* imports; kotlinc rejected with "Conflicting import".
- Template fix: `MobBridge.kt.eex` missing `androidx.compose.foundation.layout.fillMaxSize` import for the GpuView compile-error overlay.
- Template fix: orphan comment in the import block confused ktlint's `import-ordering` rule (no autocorrect available when imports are interleaved with comments).

### Added
- `.github/workflows/test.yml` — runs `mix test`, `mix format --check-formatted`, `mix credo --strict`, and `mix deps.audit` on push to master and on every PR.
- `.github/workflows/release.yml` — on tag push, creates a GitHub Release whose body is the matching `## [X.Y.Z]` section from this changelog.

## [0.3.1]

### Added
- Bluetooth Classic template scaffolding: `MobBridge.kt.eex` gains the Kotlin BroadcastReceivers, `external fun nativeDeliver*` JNI declarations, and Compose wiring for the `Mob.Bt` runtime API (HFP / SPP / HID). `AndroidManifest.xml.eex` gains the matching modern + legacy Bluetooth permissions. `beam_jni.c.eex` gains the per-event JNI thunks. (Generator tests cover the rendered template's external strings; manual on-device verification per the CLAUDE.md convention.)
- `Mob.GpuView` Android backend (GLES 3.0): `MobBridge.kt.eex` gains `MobGpuView` composable + `MobGpuSurfaceView` + `MobGpuRenderer`, mirroring the iOS `MobGpuView.swift` shipped in mob 0.6.4. Same `%{ios: "...MSL...", android: "...GLSL ES..."}` cross-platform shader contract; std140-ish uniform packing matches the iOS Swift packer (scalar/vec2/vec4 with natural alignment). Translucent red compile-error overlay on shader failure, matching iOS behavior.
- Generator-test coverage for both surfaces — asserts the rendered template contains the expected composables, classes, imports, and dispatch entries.

## [0.3.0] and earlier

Earlier releases predate this changelog; consult the [tag list](https://github.com/genericjam/mob_new/tags) and the per-tag commit messages for history.
