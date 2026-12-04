# Template-assertion test: guards the generated Android half of per-screen
# system bars (MOB-604). The Kotlin can't run here, and a mismatch is silent:
# the bars just show the wrong icons over the wrong colour.
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidSystemBarsTest do
  use ExUnit.Case, async: true

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )

  test "the roots painted behind the bars are the ones mob's renderer resolves against" do
    # Mob.Renderer's @bar_backed_roots picks `system_bars` against an opaque Scroll
    # root's, or a square opaque Column/Row root's, own background, because iOS draws that
    # colour under the status bar. If Android painted a different set, a
    # dark Scroll root would get light icons over the theme's light strip.
    [body] =
      Regex.run(
        ~r/internal fun rootBarBackground\(node: MobNode\): Color\? \{(.*?)\n\}/s,
        File.read!(@bridge),
        capture: :all_but_first
      )

    types =
      ~r/node\.type != "(\w+)"/
      |> Regex.scan(body, capture: :all_but_first)
      |> List.flatten()
      |> Enum.uniq()
      |> Enum.sort()

    assert types == ["column", "row", "scroll"]
    # Same square/opaque rules as the renderer: a rounded Column or Row is cut
    # to its own frame (a Scroll never rounds), and a translucent root shows
    # the theme through it.
    assert body =~
             ~s/node.type != "scroll" && (floatProp(node.props, "corner_radius") ?: 0f) > 0f) return null/

    assert body =~ ~s/longColorProp(node.props, "background")?.takeIf { it.alpha == 1f }/
  end
end
