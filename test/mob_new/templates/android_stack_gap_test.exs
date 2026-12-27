# Source-contract tests for Row and Column spacing in the generated Android bridge (MOB-234).
# credo:disable-for-this-file Jump.CredoChecks.VacuousTest
defmodule MobNew.Templates.AndroidStackGapTest do
  use ExUnit.Case, async: true

  @bridge Application.app_dir(
            :mob_new,
            "priv/templates/mob.new/android/app/src/main/java/MobBridge.kt.eex"
          )

  setup_all do
    {:ok, source: File.read!(@bridge)}
  end

  test "column maps gap to its vertical arrangement", %{source: source} do
    column_branch =
      source
      |> String.split(
        ~s|"column" -> if (screenRoot) MobRootStack(node, m, vertical = true) else Column(|
      )
      |> Enum.at(1)
      |> String.split(~s|"row" -> |)
      |> hd()

    assert column_branch =~
             ~r/verticalArrangement\s*=\s*Arrangement\.spacedBy\(\s*\(floatProp\(node\.props, "gap"\) \?: 0f\)\.dp\s*\)/
  end

  test "row maps gap to its horizontal arrangement", %{source: source} do
    row_branch =
      source
      |> String.split(
        ~s|"row" -> if (screenRoot) MobRootStack(node, m, vertical = false) else Row(|
      )
      |> Enum.at(1)
      |> String.split(~s|"wrap" -> FlowRow(|)
      |> hd()

    assert row_branch =~
             ~r/horizontalArrangement\s*=\s*Arrangement\.spacedBy\(\s*\(floatProp\(node\.props, "gap"\) \?: 0f\)\.dp\s*\)/
  end

  # The screen's root Column and Row (MOB-636) take the same gap.
  test "a root stack maps gap to its spacing", %{source: source} do
    root =
      source
      |> String.split("private fun MobRootStack(")
      |> Enum.at(1)
      |> String.split("\n}\n", parts: 2)
      |> hd()

    assert root =~ ~s|spacingDp = floatProp(node.props, "gap") ?: 0f,|
  end
end
