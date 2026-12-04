# Template-assertion test: guards the generated Android half of a box's
# `accessibility_actions` (MOB-608). TalkBack is the only consumer, and a
# regression is silent: the actions menu is just empty.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidAccessibilityActionsTest do
  use ExUnit.Case, async: true

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )

  setup_all do
    {:ok, src: File.read!(@bridge)}
  end

  test "each action reads mob's wire shape and fires its handle as a tap", %{src: src} do
    [body] =
      Regex.run(
        ~r/internal fun boxAccessibilityActions\(props: Map<String, Any\?>\): List<CustomAccessibilityAction> \{(.*?)\n\}/s,
        src,
        capture: :all_but_first
      )

    # Mob.Renderer sends [{"label" => ..., "on_action" => handle}].
    assert body =~ ~s/props["accessibility_actions"] as? JSONArray/
    assert body =~ ~s/entry.optString("label")/
    assert body =~ ~s/entry.optInt("on_action")/
    # A tap, so the screen gets {:tap, tag} as on iOS (mob_send_tap).
    assert body =~ "CustomAccessibilityAction(label) { MobBridge.nativeSendTap(handle); true }"
  end

  test "a box with actions is one element that carries them", %{src: src} do
    # Without merging, the actions would sit on a container TalkBack walks
    # into rather than on the element it announces.
    assert src =~
             ~r/mergeDescendants = accessibilityLabel != null \|\| isButton \|\|\s+accessibilityActions.isNotEmpty\(\)/

    assert src =~ "if (accessibilityActions.isNotEmpty()) customActions = accessibilityActions"
  end
end
