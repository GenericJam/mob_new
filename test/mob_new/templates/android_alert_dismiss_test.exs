# Template-assertion test: guards the generated bridge's alert_dismiss
# (MOB-610). mob_nif.zig reaches it by name and descriptor with cacheOptional,
# so a rename, an instance method or a parameter makes Mob.Test.answer_alert/3
# answer {:error, :not_loaded}, and nothing at compile time notices.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidAlertDismissTest do
  use ExUnit.Case, async: true

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )

  setup_all do
    {:ok, bridge: File.read!(@bridge)}
  end

  defp squish(s), do: s |> String.replace(~r/\s+/, " ") |> String.trim()

  defp body(src, opener) do
    [_, rest] = String.split(src, opener, parts: 2)
    [body | _] = String.split(rest, "\n    }\n", parts: 2)
    squish(body)
  end

  test "alert_dismiss is static and takes nothing, matching mob_nif.zig's ()V",
       %{bridge: src} do
    assert squish(src) =~ "@JvmStatic fun alert_dismiss() {"
  end

  test "alerts and action sheets are both shown through the bookkeeping alert_dismiss reads",
       %{bridge: src} do
    for opener <- ["fun alert_show(", "fun action_sheet_show("] do
      shown = body(src, opener)
      assert shown =~ "showAlert(builder)", "#{opener} shows its dialog untracked"
      refute shown =~ "builder.show()", "#{opener} shows its dialog untracked"
    end

    assert body(src, "private fun showAlert(") =~
             "dialog.setOnDismissListener { openAlerts.remove(dialog) } openAlerts.add(dialog)"
  end

  test "alert_dismiss closes without delivering an answer", %{bridge: src} do
    dismiss = body(src, "fun alert_dismiss()")

    # dismiss(), not cancel(): cancel() runs the cancel listener, which would
    # deliver {:alert, :dismiss} on top of the answer Mob.Test delivers.
    assert dismiss =~ "dialog.dismiss()"
    refute dismiss =~ "cancel()"
    refute dismiss =~ "nativeDeliverAlertAction"
  end
end
