defmodule MobNew.Templates.AndroidReleaseModeTest do
  # MOB-510: a release APK must run with MOB_RELEASE=1, or Mob.Dist starts EPMD
  # and a distribution listener that any app on the phone can reach.
  use ExUnit.Case, async: true

  @main Application.app_dir(
          :mob_new,
          "priv/templates/mob.new/android/app/src/main/java/MainActivity.kt.eex"
        )

  defp code_only(source) do
    source
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
    |> String.replace(~r/\s+/, " ")
  end

  test "a non-debuggable build sets MOB_RELEASE=1 before the BEAM starts" do
    main = @main |> File.read!() |> code_only()
    [_, on_create] = String.split(main, "override fun onCreate(", parts: 2)

    guard =
      "if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0 && " <>
        ~s|android.system.Os.getenv("MOB_RELEASE") != "1" ) | <>
        ~s|{ android.system.Os.setenv("MOB_RELEASE", "1", true) }|

    [before_guard, after_guard] = String.split(on_create, guard, parts: 2)

    refute before_guard =~ "nativeStartBeam()"
    refute before_guard =~ "nativeSetActivity(this)"
    assert after_guard =~ "nativeStartBeam()"
  end
end
