# The Android JVM unit-test lane skips externalNativeBuild and borrows mob_dev's plugin sources
- Date: 2026-12-30
- Status: accepted

## Context

The Android template ships JVM unit tests for its pure Kotlin rules
(`android/app/src/test/java/*Test.kt.eex`), but nothing ran them: the
template-assertion tests read the files as text, so reverting a rule such as
`mobArrangementMode` left CI green (MOB-632). Running `./gradlew
testDebugUnitTest` in a freshly generated app hits two things a real app has
already been through `mix mob.deploy` for:

1. AGP resolves the pinned NDK (`ndkVersion`, 27.2) while *configuring* any
   project that declares `externalNativeBuild`, even when no task that needs
   it runs. With SDK downloads on it fetches the whole NDK (about 2.5 GB
   unpacked) on every cold runner; with them off, configuration fails with
   "NDK not configured". The GitHub Ubuntu image carries 27.3, not 27.2.
2. `MainActivity.kt` and `MobBridge.kt` reference `io.mob.plugin.*`
   (`MobPluginBootstrap`, `MobNotifyHub`, ...), which mob_dev writes into the
   app on every native build (`apply_plugin_android_kotlin!`). A generated app
   that has not been built does not compile without them.

## Decision

`test/mob_new/templates/android_jvm_unit_tests_test.exs` (tag
`:android_jvm`, excluded by default, its own CI job) generates an app and:

- runs Gradle with an init script that clears
  `externalNativeBuild.cmake.path` from AGP's `finalizeDsl` hook, AGP's public
  API for changing the DSL before variants are built. The generated
  `build.gradle` stays as shipped, and the unit-test tasks never needed CMake.
  `-Pandroid.builder.sdkDownload=false` makes any SDK package AGP would fetch
  a failure, so the lane cannot silently start downloading the NDK if the
  hook ever stops working.
- writes the `io.mob.plugin` sources with mob_dev's own generators
  (`MobDev.NativeBuild.__bootstrap_kotlin__/1` and friends, the bootstrap
  with no plugin bridges), compiled from the mob_dev checkout CI already uses
  for other template tests, paired by branch name like the `templates` job.
- asserts every template `*Test.kt.eex` class produced results with at least
  one test and no failures, so a test file that stops compiling into the
  unit-test source set fails the lane instead of passing it.

Ruled out: installing NDK 27.2 in CI (a download per cold run, or a
multi-gigabyte cache, for a toolchain no unit test touches); a property in
the template that drops `externalNativeBuild` (a build path every generated
app would carry for CI's sake); stub `io.mob.plugin` files kept in mob_new
(they would drift from what mob_dev writes, which is what apps compile
against).

## Consequences

- The lane does not prove the CMake configuration or the native build; that
  is rung 4 of the fidelity ladder (`mix mob.deploy --native`).
- If mob_dev adds another generated `io.mob.plugin` source the template
  references, the lane fails to compile until the test writes it too; the
  list is `@plugin_glue` in the test.
- `NativeBuild` is compiled outside its project with undefined-call warnings
  off; only its pure string generators run. If it gains a compile-time
  dependency on another mob_dev module (a struct, a macro), the test compiles
  that file first, as it does for `MobDev.Device`.
- When AGP's default build-tools move past 36.0.0 and the runner image lacks
  the new version, the lane fails with sdkDownload off until the workflow's
  `setup-android` packages are updated.
