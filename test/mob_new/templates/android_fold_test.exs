# Template-assertion test: MOB-635, an Android foldable's fold reported to mob.
# The packing is exercised by the generated MobFoldTest.kt (`./gradlew
# testDebugUnitTest` in a generated app) and the mapping by mob's
# android/jni/fold_mapping.zig tests; this checks the wiring between them.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidFoldTest do
  use ExUnit.Case, async: true

  @android Application.app_dir(:mob_new, "priv/templates/mob.new/android")
  @java Path.join(@android, "app/src")
  @activity Path.join(@java, "main/java/MainActivity.kt.eex")
  @bridge Path.join(@java, "main/java/MobBridge.kt.eex")
  @fold Path.join(@java, "main/java/MobFold.kt.eex")
  @fold_test Path.join(@java, "test/java/MobFoldTest.kt.eex")
  @jni Path.join(@java, "main/jni/beam_jni.c.eex")
  @gradle Path.join(@android, "app/build.gradle.eex")

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
    |> String.replace(~r/\s+/, " ")
  end

  test "MainActivity makes one MobFold and forwards its lifecycle and configuration" do
    code = @activity |> File.read!() |> code_only()

    assert code =~ "mobFold = MobFold(this).also { it.start() }"
    assert code =~ "super.onStart() mobFold?.onStart()"
    assert code =~ "override fun onStop() { mobFold?.onStop()"
    assert code =~ "MobBridge.notifyColorSchemeChanged(scheme) mobFold?.onConfigurationChanged()"
  end

  test "MobFold follows WindowManager while started and reports through MobBridge" do
    code = @fold |> File.read!() |> code_only()

    assert code =~ "activity.repeatOnLifecycle(Lifecycle.State.STARTED)"

    assert code =~
             "WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity).collect"

    assert code =~ "filterIsInstance<FoldingFeature>()"
    assert code =~ "MobBridge.nativeNotifyWindowLayout( mobFoldInts(folds),"
    # The window's size, which mob clips the fold's band to (MOB-636).
    assert code =~ "onDefaultDisplay(), ), current.width(), current.height(), )"
    assert code =~ "MobBridge.nativeNotifyHingeAngle(event.values[0].toDouble())"
    assert code =~ "sensorManager?.getDefaultSensor(Sensor.TYPE_HINGE_ANGLE)"
    assert code =~ "registerListener(this, sensor, MOB_HINGE_SAMPLING_US)"
    assert code =~ "internal const val MOB_HINGE_SAMPLING_US = 16_000"
    assert code =~ "feature.state == FoldingFeature.State.HALF_OPENED"
  end

  test "the bridge's natives reach mob's fold entry points" do
    bridge = @bridge |> File.read!() |> code_only()
    jni = @jni |> File.read!() |> code_only()

    assert bridge =~
             "@JvmStatic external fun nativeNotifyWindowLayout( folds: IntArray, density: Double, fillsDisplay: Boolean, windowWidth: Int, windowHeight: Int, )"

    assert bridge =~ "@JvmStatic external fun nativeNotifyHingeAngle(degrees: Double)"

    assert jni =~
             "mob_notify_window_layout_sized((const int32_t*)ints, ints ? (int)count : 0, density, fills_display ? 1 : 0, window_w, window_h);"

    assert jni =~ "(*env)->ReleaseIntArrayElements(env, folds, ints, JNI_ABORT);"
    assert jni =~ "mob_notify_hinge_angle(degrees);"
    assert jni =~ "Java_<%= jni_package %>_MobBridge_nativeNotifyWindowLayout("
    assert jni =~ "Java_<%= jni_package %>_MobBridge_nativeNotifyHingeAngle("
  end

  test "the app depends on Jetpack WindowManager" do
    assert File.read!(@gradle) =~ "implementation 'androidx.window:window:1.5.1'"
  end

  test "MobFold ships with its unit test, and both land in a generated project" do
    assert File.read!(@fold_test) =~ "mobFoldInts(listOf(flat))"

    tmp = Path.join(System.tmp_dir!(), "fold_gen_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(tmp) end)

    assert {:ok, _dir} = MobNew.ProjectGenerator.generate("genapp", tmp, no_ios: true)

    base = Path.join([tmp, "genapp", "android", "app", "src"])
    source = Path.join([base, "main", "java", "com", "example", "genapp", "MobFold.kt"])
    test = Path.join([base, "test", "java", "com", "example", "genapp", "MobFoldTest.kt"])

    assert File.read!(source) =~ "package com.example.genapp"
    assert File.read!(test) =~ "package com.example.genapp"
    refute File.read!(source) =~ "<%="
  end
end
