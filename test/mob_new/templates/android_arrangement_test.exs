# Template-assertion test: MOB-203, `<Arrangement>` on Android. The rule itself
# is exercised by the generated MobArrangementTest.kt (`./gradlew
# testDebugUnitTest` in a generated app); this checks the wiring around it.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidArrangementTest do
  use ExUnit.Case, async: true

  @java Application.app_dir(:mob_new, "priv/templates/mob.new/android/app/src")
  @bridge Path.join(@java, "main/java/MobBridge.kt.eex")
  @arrangement Path.join(@java, "main/java/MobArrangement.kt.eex")
  @arrangement_test Path.join(@java, "test/java/MobArrangementTest.kt.eex")

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
    |> String.replace(~r/\s+/, " ")
  end

  test "the dispatch table routes :arrangement to MobArrangement" do
    assert @bridge |> File.read!() |> code_only() =~ ~s|"arrangement" -> MobArrangement(node, m)|
  end

  test "the size class is mob's: the activity configuration against 600dp and 480dp" do
    code = @arrangement |> File.read!() |> code_only()

    # The breakpoints android/jni/mob_nif.zig's readSizeClass uses for
    # assigns.size_class; the two must agree or a screen sees one size class
    # while its arrangement lays out for another.
    assert code =~ "internal const val MOB_REGULAR_WIDTH_DP = 600"
    assert code =~ "internal const val MOB_REGULAR_HEIGHT_DP = 480"
    assert code =~ "val cfg = LocalConfiguration.current"
    assert code =~ "horizontalRegular = cfg.screenWidthDp >= MOB_REGULAR_WIDTH_DP"
    assert code =~ "verticalRegular = cfg.screenHeightDp >= MOB_REGULAR_HEIGHT_DP"
  end

  test "the primary stays first and on top, and the secondary leaves when hidden" do
    code = @arrangement |> File.read!() |> code_only()

    # One pair of call sites whether or not a fold decides the panes, so the
    # primary keeps its state when the device half-opens (MOB-636).
    assert code =~
             "Box(modifier = Modifier.offset(primaryPane[0], primaryPane[1]).size(primaryPane[2], primaryPane[3]).zIndex(1f)) { " <>
               "RenderNode(primary) } if (secondaryPane != null) {"

    assert code =~ "secondaryPane = if (mode == MobArrangementMode.PRIMARY_ONLY) { null }"
  end

  test "an active fold across the arrangement decides the panes (MOB-636)" do
    code = @arrangement |> File.read!() |> code_only()

    assert code =~ "val fold = LocalMobScreenFold.current"
    # Globally positioned: an ancestor's move re-measures the band (onPlaced
    # misses it); a fresh frame whenever the fold comes or goes.
    assert code =~ "Modifier.onGloballyPositioned { frame = fold.rectOf(it) }"
    assert code =~ "var frame by remember(fold != null) { mutableStateOf<MobFoldRect?>(null) }"

    assert code =~
             "val atFold = band?.let { mobArrangementAtFold(style, axes, constraints.maxWidth, constraints.maxHeight, it) }"

    assert code =~ "if (atFold != null) {"
  end

  test "the rule ships with its unit test, and both land in a generated project" do
    assert File.read!(@arrangement_test) =~ "mobArrangementMode(style, axes, width, height"

    tmp = Path.join(System.tmp_dir!(), "arrangement_gen_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(tmp) end)

    assert {:ok, _dir} = MobNew.ProjectGenerator.generate("genapp", tmp, no_ios: true)

    base = Path.join([tmp, "genapp", "android", "app", "src"])
    source = Path.join([base, "main", "java", "com", "example", "genapp", "MobArrangement.kt"])
    test = Path.join([base, "test", "java", "com", "example", "genapp", "MobArrangementTest.kt"])

    assert File.read!(source) =~ "package com.example.genapp"
    assert File.read!(test) =~ "package com.example.genapp"
    refute File.read!(source) =~ "<%="
  end
end
