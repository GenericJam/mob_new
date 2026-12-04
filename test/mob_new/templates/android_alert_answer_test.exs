# Template-assertion test: guards the generated bridge's id-tracked alerts
# (MOB-610). mob_nif.zig reaches alert_open, action_sheet_open, alert_answer
# and alert_dismiss by name and descriptor with cacheOptional, so a rename or a
# signature change silently drops the app back to untracked alerts, and
# nothing at compile time notices.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidAlertAnswerTest do
  use ExUnit.Case, async: true

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )
  @jni Application.app_dir(
         :mob_new,
         "priv/templates/mob.new/android/app/src/main/jni/beam_jni.c.eex"
       )

  setup_all do
    {:ok, bridge: File.read!(@bridge), jni: File.read!(@jni)}
  end

  defp squish(s), do: s |> String.replace(~r/\s+/, " ") |> String.trim()

  defp body(src, opener) do
    [_, rest] = String.split(src, opener, parts: 2)
    [body | _] = String.split(rest, "\n    }\n", parts: 2)
    squish(body)
  end

  # Each matches the JNI descriptor mob_nif.zig caches it with.
  test "the alert methods are static with mob_nif.zig's signatures", %{bridge: src} do
    src = squish(src)

    # (JLjava/lang/String;Ljava/lang/String;Ljava/lang/String;)V
    assert src =~
             "@JvmStatic fun alert_open(id: Long, title: String, message: String, buttonsJson: String) {"

    # (JLjava/lang/String;Ljava/lang/String;)V
    assert src =~
             "@JvmStatic fun action_sheet_open(id: Long, title: String, buttonsJson: String) {"

    # (JI)V and (J)V
    assert src =~ "@JvmStatic fun alert_answer(id: Long, index: Int) {"
    assert src =~ "@JvmStatic fun alert_dismiss(id: Long) {"
  end

  test "every way an alert closes goes through the one completion", %{bridge: src} do
    alert = body(src, "fun alert_open(")
    sheet = body(src, "fun action_sheet_open(")

    for button <- ["setPositiveButton", "setNeutralButton", "setNegativeButton"] do
      assert alert =~
               ~r/#{button}\(btn\["label"\]\) \{ _, _ -> completeAlert\(id, actions\[i\]\) \}/
    end

    assert sheet =~
             "builder.setItems(labels) { _, which -> completeAlert(id, actions[nonCancel[which].index]) }"

    assert sheet =~
             ~s|builder.setNegativeButton(btn["label"]) { _, _ -> completeAlert(id, actions[i]) }|

    for shown <- [alert, sheet] do
      assert shown =~ "openAlert(id, builder, actions)"
      refute shown =~ "nativeDeliverAlertAction"
    end

    # Back or a tap outside closes it without a button.
    assert body(src, "private fun openAlert(") =~
             ~s|dialog.setOnDismissListener { completeAlert(id, "dismiss") }|

    assert body(src, "fun alert_answer(") =~ "completeAlert(id, action)"
    assert body(src, "fun alert_dismiss(") =~ "completeAlert(id, null)"
  end

  test "the completion claims the alert, closes it, then answers", %{bridge: src} do
    assert body(src, "private fun completeAlert(") =~
             "val open = openAlerts.remove(id) ?: return " <>
               "if (open.dialog.isShowing) open.dialog.dismiss() " <>
               "if (action != null) nativeDeliverAlertAnswer(id, action)"
  end

  test "beam_jni.c hands the answer and its id to mob", %{bridge: src, jni: jni} do
    assert squish(src) =~
             "@JvmStatic external fun nativeDeliverAlertAnswer(id: Long, action: String)"

    assert squish(jni) =~
             "MobBridge_nativeDeliverAlertAnswer(JNIEnv* env, jclass cls, jlong id, jstring action) {"

    assert jni =~ "mob_deliver_alert_answer(id, ca);"
  end
end
