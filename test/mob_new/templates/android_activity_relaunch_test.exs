defmodule MobNew.Templates.AndroidActivityRelaunchTest do
  use ExUnit.Case, async: true

  @dir Application.app_dir(:mob_new, "priv/templates/mob.new/android/app/src/main/java")

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
  end

  defp region(source, from, to) do
    [_, rest] = String.split(source, from, parts: 2)
    [body | _] = String.split(rest, to, parts: 2)
    body
  end

  defp squish(source), do: String.replace(source, ~r/\s+/, " ")

  setup_all do
    bridge = File.read!(Path.join(@dir, "MobBridge.kt.eex"))
    main = File.read!(Path.join(@dir, "MainActivity.kt.eex"))
    %{bridge: bridge |> code_only() |> squish(), main: main |> code_only() |> squish()}
  end

  test "the bridge can drop every composition-bound holder", %{bridge: bridge} do
    body = region(bridge, "fun releaseCompositionState() {", "fun frameTrackingModifier")
    # Under the same lock setRootJson takes, with the generation bumped first,
    # so a late frame write from the disposed composition is refused.
    assert body =~ "synchronized(frameLock) { frameGeneration++ elementFramesById.clear() }"
    assert body =~ "scrollHandlesById.clear()"
  end

  test "the release keeps list positions in new holders", %{bridge: bridge} do
    # MOB-620: a recreate (fold, resize) shows the screen the BEAM still has, so
    # a list reopens where it was. The old LazyListState object must not cross:
    # it holds handles into the disposed composition.
    body = region(bridge, "fun releaseCompositionState() {", "fun frameTrackingModifier")
    refute body =~ "lazyListStates.clear()"

    assert body =~
             "lazyListStates.replaceAll { _, old -> LazyListState(old.firstVisibleItemIndex, old.firstVisibleItemScrollOffset) } }"
  end

  test "onCreate releases composition state before setContent", %{main: main} do
    on_create = region(main, "override fun onCreate(", "override fun onNewIntent(")
    [before_content | _] = String.split(on_create, "setContent {", parts: 2)
    assert before_content =~ "MobBridge.releaseCompositionState()"
  end

  # MOB-638: the BEAM belongs to the process. A background entry point (a
  # mob_wake job after Android reclaimed the process) may have started it with
  # no activity; this activity then attaches to it rather than starting another
  # (a second erl_start aborts the process).
  test "every create attaches to the process's runtime and starts it only through MobRuntime",
       %{main: main} do
    on_create = region(main, "override fun onCreate(", "override fun onNewIntent(")

    [before_attach, after_attach] =
      String.split(on_create, "io.mob.plugin.MobRuntime.attachActivity(this)", parts: 2)

    # Attached before the first native call (the network callback and the
    # launch tap/link deliveries are JNI), which needs the library loaded.
    refute before_attach =~ "registerNetworkCallback()"
    refute before_attach =~ "deliverNotificationTap(intent)"

    # Started after attaching, so a cold start waits for this window's frame.
    [_, started] =
      String.split(after_attach, "io.mob.plugin.MobRuntime.ensureStarted(this, intent)", parts: 2)

    assert String.trim(started) == "}"

    refute main =~ "nativeStartBeam"
    refute main =~ "System.loadLibrary"
    refute main =~ "MobPluginBootstrap.registerAll"
  end

  test "the bridge's process-wide setup needs no activity", %{bridge: bridge} do
    init_context =
      region(bridge, "fun initContext(context: Context) {", "fun init(activity: Activity)")

    assert init_context =~ "ttsAppContext = context"
    assert init_context =~ "ensureUsbReceiver(context)"
    refute bridge =~ "extractOtpIfNeeded"
  end

  # A background start has no activity, and Mob.Storage.dir/1 in on_start/0 or
  # a wake handler must still get a path (nil crashes the caller).
  test "Context-only calls fall back to the application context", %{bridge: bridge} do
    assert bridge =~ "private fun anyContext(): Context? = activityRef?.get() ?: appContext"

    for fun <- [
          "fun storage_dir(type: String): String? {",
          "fun storage_external_files_dir(type: String): String? {",
          "fun storage_save_to_media_store(pid: Long, path: String, type: String"
        ] do
      [_, body] = String.split(bridge, fun, parts: 2)
      [first | _] = String.split(body, "val ctx = ", parts: 2) |> tl()
      assert String.starts_with?(first, "anyContext()"), "#{fun} still needs an activity"
    end
  end
end
