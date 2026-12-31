# Template-assertion test: MobBridge.storage_save_to_media_store is called on a
# BEAM scheduler, so the copy into the media library must not run in the call.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidMediaStoreSaveTest do
  use ExUnit.Case, async: true

  alias MobNew.Templates.Lint

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )

  setup_all do
    bridge = File.read!(@bridge)
    [_, rest] = String.split(bridge, "fun storage_save_to_media_store(", parts: 2)
    [entry, rest] = String.split(rest, "private fun saveToMediaStore(", parts: 2)
    [save | _] = String.split(rest, "// ── Camera preview", parts: 2)
    {:ok, bridge: bridge, entry: entry, save: save}
  end

  test "the call only opens the file and queues the save", %{bridge: bridge, entry: entry} do
    assert Lint.jvm_static_fun_owned_by_mob_bridge?(bridge, "storage_save_to_media_store")

    [before_queue, queued] = String.split(entry, "mediaStoreSaves.execute {", parts: 2)
    assert queued =~ "source.use { saveToMediaStore(pid, path, type, it) }"
    refute before_queue =~ "saveToMediaStore("

    # Opened before the call returns: an app may delete the file right after it.
    assert before_queue =~ "java.io.FileInputStream(path)"

    for slow <- ["contentResolver", "copyTo", "nativeDeliver"], do: refute(entry =~ slow)
  end

  test "saves run one at a time, so replies keep the order of the calls", %{bridge: bridge} do
    assert bridge =~
             "private val mediaStoreSaves = java.util.concurrent.Executors.newSingleThreadExecutor"
  end

  # The copy's own failures are covered by MobMediaStoreSaveTest.kt on the JVM.
  test "a save copies the stream it was given and always replies", %{save: save} do
    assert save =~ "val input = source ?: throw"
    assert save =~ ~r/mobSaveToMediaStore\(\s+source  = input,/
    refute save =~ "file.inputStream()"

    assert save =~ ~s|nativeDeliverAtom3(pid, "storage", "error", "no_context")|
    assert save =~ ~s|nativeDeliverFileResult(pid, "storage", "saved_to_library", json)|
    assert save =~ ~s|nativeDeliverAtom3(pid, "storage", "error", "save_failed")|
  end
end
