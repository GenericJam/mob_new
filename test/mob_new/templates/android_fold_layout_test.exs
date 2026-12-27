# Template-assertion test: MOB-636, the screen root keeping its children off an
# active fold on Android. The layout itself is exercised by the generated
# MobFoldLayoutTest.kt (`./gradlew testDebugUnitTest` in a generated app) and
# the band by mob's android/jni/fold_mapping.zig tests; this checks the wiring
# between them.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidFoldLayoutTest do
  use ExUnit.Case, async: true

  @java Application.app_dir(:mob_new, "priv/templates/mob.new/android/app/src")
  @activity Path.join(@java, "main/java/MainActivity.kt.eex")
  @bridge Path.join(@java, "main/java/MobBridge.kt.eex")
  @fold Path.join(@java, "main/java/MobFold.kt.eex")
  @layout Path.join(@java, "main/java/MobFoldLayout.kt.eex")
  @layout_test Path.join(@java, "test/java/MobFoldLayoutTest.kt.eex")
  @jni Path.join(@java, "main/jni/beam_jni.c.eex")

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
    |> String.replace(~r/\s+/, " ")
  end

  test "the band is the active division mob reports, read back after every report" do
    fold = @fold |> File.read!() |> code_only()
    bridge = @bridge |> File.read!() |> code_only()
    jni = @jni |> File.read!() |> code_only()

    # After the layout is reported, never instead of it: mob computes the
    # band (fold_mapping.zig) from what was just reported.
    assert fold =~
             ~r/MobBridge\.nativeNotifyWindowLayout\(.*\) MobBridge\.refreshActiveDivision\(\) \}/

    assert bridge =~ "@JvmStatic external fun nativeActiveDivision(): DoubleArray?"
    assert bridge =~ "val next = nativeActiveDivision()"

    assert jni =~
             "Java_<%= jni_package %>_MobBridge_nativeActiveDivision(JNIEnv* env, jclass cls)"

    assert jni =~ "if (!mob_active_division(frame)) return NULL;"
    assert jni =~ "(*env)->SetDoubleArrayRegion(env, out, 0, 4, frame);"
  end

  test "the nav host hands the slot's active division to the screen" do
    code = @activity |> File.read!() |> code_only()

    assert code =~ "val division by MobBridge.activeDivision"

    assert code =~
             "MobScreenFold(mobSlotDivision(d, density, hostBounds?.left ?: 0f, hostBounds?.top ?: 0f), slot)"

    # Inside the transition's graphicsLayer: the root is measured where it
    # rests, wherever the slide has it.
    assert code =~
             ".graphicsLayer { if (out != null) NavMotion.enter(this, out.transition, progress, widthPx) } " <>
               ".background(MaterialTheme.colorScheme.background) .onPlaced { slot.coordinates = it }"

    assert code =~
             "CompositionLocalProvider(LocalMobScreenFold provides screenFold) { NavScreen(shown) }"

    assert code =~ "RenderScreenRoot(node, modifier = rootModifier.safeDrawingPadding())"
  end

  test "only the screen's root Column, Row and Box take the fold layout" do
    code = @bridge |> File.read!() |> code_only()

    assert code =~
             "fun RenderScreenRoot(node: MobNode, modifier: Modifier = Modifier) { " <>
               "RenderNodeInner(node, modifier.then(mobOffset(node.props)), screenRoot = true) }"

    assert code =~
             ~s|"column" -> if (screenRoot) MobRootStack(node, m, vertical = true) else Column(|

    assert code =~ ~s|"row" -> if (screenRoot) MobRootStack(node, m, vertical = false) else Row(|
    assert code =~ "respectsFold = mobRespectsFold(node.props),"
    assert code =~ "val childModifier = Modifier.mobFoldChild(child, mobChildWeight(child))"

    assert code =~
             "MobFoldBox( horizontalBias = bias.horizontalBias, verticalBias = bias.verticalBias,"

    assert code =~ "key(keys[i]) { RenderNode(child, Modifier.mobFoldChild(child, null)) }"
    # Every other node renders as before, children included.
    assert code =~ "RenderNodeInner(node, modifier.then(mobOffset(node.props))) }"
  end

  test "Spacers, scrolls, lists and arrangements may straddle, as on iOS" do
    code = @layout |> File.read!() |> code_only()

    # ios/MobFoldRoot.swift's mobFoldExempt: .spacer, .scroll, .lazyList, .arrangement.
    assert code =~
             ~s|type == "spacer" \|\| type == "scroll" \|\| type == "lazy_list" \|\| type == "arrangement"|
  end

  test "the layout ships with its unit test, and both land in a generated project" do
    assert File.read!(@layout_test) =~ "mobFoldStack(vertical, specs.map { it.child }"

    tmp = Path.join(System.tmp_dir!(), "fold_layout_gen_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(tmp) end)

    assert {:ok, _dir} = MobNew.ProjectGenerator.generate("genapp", tmp, no_ios: true)

    base = Path.join([tmp, "genapp", "android", "app", "src"])
    source = Path.join([base, "main", "java", "com", "example", "genapp", "MobFoldLayout.kt"])
    test = Path.join([base, "test", "java", "com", "example", "genapp", "MobFoldLayoutTest.kt"])

    assert File.read!(source) =~ "package com.example.genapp"
    assert File.read!(test) =~ "package com.example.genapp"
    refute File.read!(source) =~ "<%="
  end

  test "a sheet or an anchored panel, another window, gets no fold band" do
    bridge = @bridge |> File.read!() |> code_only()
    layout = @layout |> File.read!() |> code_only()

    # Compose can't relate coordinates across windows (it throws), and the
    # screen slot's band means nothing there.
    assert bridge =~
             "CompositionLocalProvider(LocalMobScreenFold provides null) { Box(modifier = Modifier.widthIn(max = maxW).heightIn(max = maxH)) { RenderNode(panel) } }"

    assert bridge =~
             "CompositionLocalProvider(LocalMobScreenFold provides null) { mobChildKeys(node.children).let { keys ->"

    assert layout =~
             "if (slot.findRootCoordinates() !== coordinates.findRootCoordinates()) return null"
  end
end
