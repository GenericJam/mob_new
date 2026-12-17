# Template-assertion test: MOB-620, screen state across fold, unfold and resize.
defmodule MobNew.Templates.AndroidFoldStateTest do
  use ExUnit.Case, async: true

  @android Application.app_dir(:mob_new, "priv/templates/mob.new/android/app/src")

  defp read(path), do: File.read!(Path.join(@android, path))

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
    |> String.replace(~r/\s+/, " ")
  end

  defp region(source, from, to) do
    [_, rest] = String.split(source, from, parts: 2)
    [body | _] = String.split(rest, to, parts: 2)
    body
  end

  test "MainActivity handles every configuration a fold or a window resize changes" do
    [config_changes] =
      Regex.run(~r/android:configChanges="([^"]+)"/, read("main/AndroidManifest.xml.eex"),
        capture: :all_but_first
      )

    handled = String.split(config_changes, "|")

    # Without smallestScreenSize, folding, unfolding and any resize that crosses
    # the smallest width recreated the Activity instead of calling
    # onConfigurationChanged. These four are the set Android documents for
    # multi-window and foldables.
    for change <- ~w(screenSize smallestScreenSize screenLayout orientation) do
      assert change in handled, "configChanges is missing #{change}"
    end
  end

  test "a configuration change handled in place still reports orientation and size class" do
    main = read("main/java/MainActivity.kt.eex") |> code_only()
    body = region(main, "override fun onConfigurationChanged(", "private fun notifyOrientation(")

    # notifyOrientation carries the size class, and the size class makes every
    # live screen re-read its safe_area (mob_new #155). Both paths call it.
    assert body =~
             "if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) { notifyOrientation(orient) return }"

    assert body =~ "removeOnGlobalLayoutListener(this) notifyOrientation(orient)"
  end

  test "a text field saves its focus and whether the keyboard was up" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()
    field = region(bridge, "private fun MobTextField(", "private fun MobToggle(")

    # Live focus is not keyed on the epoch: the TextField keeps its focus
    # across a navigation (MOB-146). What to restore is a separate saved value.
    assert field =~ "val focus = remember { MobFieldFocus() }"

    assert field =~
             ".focusRequester(focusRequester) .onFocusChanged { state -> focus.focused = state.isFocused"

    assert field =~
             "val restoredFocus = key(slotEpoch, MobBridge.savedStateScope) { rememberSaveable(saver = focusSaver) { FIELD_UNFOCUSED } }"

    # Focus raises the keyboard; one that was down is put away once the
    # session's show has gone out, and only while this field still has focus.
    assert field =~
             "LaunchedEffect(slotEpoch) { if (restoredFocus == FIELD_UNFOCUSED || !enabled) return@LaunchedEffect"

    assert field =~
             "focusRequester.requestFocus() if (restoredFocus == FIELD_FOCUSED) { repeat(KEYBOARD_SHOW_FRAMES) { withFrameNanos { } } if (focus.focused) keyboardController?.hide() } }"

    # The keyboard is read when the state is saved, from the window's insets.
    saver = region(bridge, "private fun mobFieldFocusSaver(", "private fun mobTextFieldSaver(")

    assert saver =~
             "!focus.focused -> FIELD_UNFOCUSED ViewCompat.getRootWindowInsets(view)?.isVisible(WindowInsetsCompat.Type.ime()) == true -> FIELD_FOCUSED_WITH_KEYBOARD"
  end

  test "text field state is saved under the epoch and this process" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()
    field = region(bridge, "private fun MobTextField(", "private fun MobToggle(")

    # rememberSaveable's inputs are not part of its key: the epoch has to be a
    # key() around it, or a navigation during a recreate hands the old screen's
    # text to the new one. The process scope keeps a fresh BEAM's first screen
    # from receiving what the previous process saved.
    assert field =~
             "var field by key(slotEpoch, MobBridge.savedStateScope) { rememberSaveable(saver = fieldSaver) {"

    refute field =~ "rememberSaveable(slotEpoch"
    assert bridge =~ "val savedStateScope: Long = java.util.Random().nextLong()"
  end

  test "a secure field saves no text, through the same saver as any other field" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()
    field = region(bridge, "private fun MobTextField(", "private fun MobToggle(")
    saver = region(bridge, "private fun mobTextFieldSaver(", "private fun MobToggle(")

    # One state holder whatever `secure` says, so a show/hide toggle keeps the text.
    assert field =~ "mobTextFieldSaver(isSecure, incoming.takeIf { controlled })"
    refute field =~ "if (isSecure) { remember("

    assert saver =~
             "save = { state -> if (secure) null else with(TextFieldValue.Saver) { save(state.value) } }"
  end

  test "a restored controlled field defers to the BEAM's value" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()
    saver = region(bridge, "private fun mobTextFieldSaver(", "private fun MobToggle(")

    assert saver =~
             "if (controlledValue != null && restored?.text != controlledValue) { TextFieldValue(controlledValue, TextRange(controlledValue.length)) }"
  end

  test "the lazy list registry is guarded against the NIF thread's clear" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()

    assert bridge =~
             "synchronized(lazyListStates) { lazyListStates.getOrPut(key) { LazyListState() } }"

    assert bridge =~ "synchronized(lazyListStates) { lazyListStates.clear() }"
    assert bridge =~ "synchronized(lazyListStates) { lazyListStates.replaceAll {"
    # No clear outside the lock.
    count = fn pattern -> length(String.split(bridge, pattern)) - 1 end

    assert count.("lazyListStates.clear()") ==
             count.("synchronized(lazyListStates) { lazyListStates.clear() }")
  end
end
