# Template-assertion test: guards where the generated Android lazy list keeps
# its retained scroll state.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidListStateScopeTest do
  use ExUnit.Case, async: true

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )

  setup_all do
    {:ok, source: File.read!(@bridge)}
  end

  test "retained list state is scoped to the list's place in the composition", %{source: src} do
    # Ids only need to be unique among siblings, and since mob #305 every :list
    # keeps its :id. Keyed by the id alone, two `<List id={:items}>` under
    # different parents shared one LazyListState: scrolling one moved the other.
    # The composite key hash folds in the keyed ancestors, which tells them apart.
    assert src =~ "internal data class MobLazyListStateKey(val scope: Int, val identity: Any)"
    assert src =~ "MobLazyListStateIdentity.keyFor(node, handle, currentCompositeKeyHash)"
    assert src =~ "mutableMapOf<MobLazyListStateKey, LazyListState>()"
    refute src =~ "mutableMapOf<Any, LazyListState>()"
  end

  test "a list still re-creates its state on navigation", %{source: src} do
    # The composition survives navigation (MOB-146), so the remember has to key
    # on the slot epoch or a list in the same slot opens the next screen at the
    # previous one's offset.
    assert src =~ "val slotEpoch = MobBridge.LocalSlotEpoch.current"
    assert src =~ "remember(stateKey, slotEpoch) { MobBridge.getOrCreateLazyListState(stateKey) }"
  end

  test "a list with no identity keeps its position through saved state", %{source: src} do
    # It has no registry entry, so before MOB-620 an Activity recreate reopened
    # it at the top. Saveable state survives the recreate and is still dropped
    # when a tab switch disposes the list.
    assert src =~
             ~r/key\(slotEpoch, MobBridge\.savedStateScope\) \{\s+rememberSaveable\(saver = LazyListState\.Saver\) \{ LazyListState\(\) \}/

    refute src =~ "else LazyListState()"
  end

  test "tab_bar content is keyed on the active tab", %{source: src} do
    # Unkeyed, every tab rendered into the same composition slot, so both the
    # remembered state and the composite key hash were the previous tab's: a
    # list in tab B opened at tab A's scroll position.
    tab_bar =
      src
      |> String.split("private fun MobTabBar(")
      |> Enum.at(1)
      |> String.split("\n}\n")
      |> hd()

    assert tab_bar =~ "key(activeId) {"
  end

  test "RenderNode keeps one composition shape whatever the offset", %{source: src} do
    # A Box(Modifier.offset) only around offset nodes made toggling offset_y
    # change the composition: the composite key hash under it moved, so a lazy
    # list below switched to another retained state and its scroll jumped.
    render_node =
      src
      |> String.split("fun RenderNode(node: MobNode, modifier: Modifier = Modifier) {")
      |> Enum.at(1)
      |> String.split("\n}\n")
      |> hd()
      |> String.replace(~r{^\s*//.*$}m, "")

    assert render_node =~ "RenderNodeInner(node, modifier.then(mobOffset(node.props)))"
    refute render_node =~ "Box("
  end

  test "a native view, which never gets the node modifier, still applies its offset", %{
    source: src
  } do
    native =
      src
      |> String.split(~s|"native_view"    -> {|)
      |> Enum.at(1)
      |> String.split(~s|"canvas"|)
      |> hd()

    assert native =~ "val offset = mobOffset(node.props)"
    assert native =~ "else Box(modifier = offset) { MobNativeViewNode(node) }"
  end
end
