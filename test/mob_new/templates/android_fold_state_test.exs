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

    assert field =~
             "val fieldFocus = rememberSaveable(slotEpoch, saver = mobFieldFocusSaver(hostView)) { MobFieldFocus() }"

    # What to restore is read in composition: onFocusChanged reports the new
    # field unfocused when its modifier attaches, before any effect runs.
    assert field =~ "val restoreFocus = remember(fieldFocus) { fieldFocus.focused }"
    assert field =~ "val restoreKeyboard = remember(fieldFocus) { fieldFocus.keyboardWasUp }"

    # Focus raises the keyboard; one that was down is put away once the
    # session's show has gone out, not in the same frame.
    assert field =~
             "LaunchedEffect(fieldFocus) { if (!restoreFocus) return@LaunchedEffect focusRequester.requestFocus() if (!restoreKeyboard) { repeat(KEYBOARD_SHOW_FRAMES) { withFrameNanos { } } keyboardController?.hide() } }"

    assert field =~
             ".focusRequester(focusRequester) .onFocusChanged { state -> fieldFocus.focused = state.isFocused"

    # The keyboard is read when the state is saved, from the window's insets.
    assert field =~
             "ViewCompat.getRootWindowInsets(view)?.isVisible(WindowInsetsCompat.Type.ime()) == true -> FIELD_FOCUSED_WITH_KEYBOARD"
  end

  test "a restored controlled field defers to the BEAM's value" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()
    field = region(bridge, "private fun MobTextField(", "private fun MobToggle(")

    assert field =~
             "remember(slotEpoch) { if (controlled && field.text != incoming) { field = TextFieldValue(incoming, TextRange(incoming.length)) } }"
  end

  test "a secure field's text is not put in the saved state" do
    bridge = read("main/java/MobBridge.kt.eex") |> code_only()
    field = region(bridge, "private fun MobTextField(", "private fun MobToggle(")

    assert field =~
             "var field by if (isSecure) { remember(slotEpoch, calculation = initialField) } else { rememberSaveable("
  end
end
