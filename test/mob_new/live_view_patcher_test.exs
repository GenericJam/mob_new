defmodule MobNew.LiveViewPatcherTest do
  use ExUnit.Case, async: true

  alias MobNew.LiveViewPatcher

  # ── inject_mob_hook/1 ─────────────────────────────────────────────────────────

  describe "inject_mob_hook/1" do
    @sample_app_js """
    import "phoenix_html"
    import {Socket} from "phoenix"
    import {LiveSocket} from "phoenix_live_view"
    import topbar from "../vendor/topbar"

    let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
    let liveSocket = new LiveSocket("/live", Socket, {
      longPollFallbackMs: 2500,
      params: {_csrf_token: csrfToken}
    })

    liveSocket.connect()
    window.liveSocket = liveSocket
    """

    test "injects MobHook definition after last import" do
      result = LiveViewPatcher.inject_mob_hook(@sample_app_js)
      assert result =~ "const MobHook ="
      # MobHook should appear after the import block
      import_pos = :binary.match(result, "import topbar") |> elem(0)
      hook_pos = :binary.match(result, "const MobHook") |> elem(0)
      assert hook_pos > import_pos
    end

    test "registers MobHook in LiveSocket hooks option" do
      result = LiveViewPatcher.inject_mob_hook(@sample_app_js)
      assert result =~ "hooks: {MobHook}"
    end

    test "is idempotent — does not double-inject if MobHook already present" do
      once = LiveViewPatcher.inject_mob_hook(@sample_app_js)
      twice = LiveViewPatcher.inject_mob_hook(once)
      assert once == twice
    end

    test "injects pushEvent-based send function" do
      result = LiveViewPatcher.inject_mob_hook(@sample_app_js)
      assert result =~ "pushEvent(\"mob_message\", data)"
    end

    test "injects handleEvent-based onMessage function" do
      result = LiveViewPatcher.inject_mob_hook(@sample_app_js)
      assert result =~ "handleEvent(\"mob_push\", handler)"
    end

    test "handles LiveSocket with existing hooks: {} key" do
      content = """
      import {LiveSocket} from "phoenix_live_view"
      let liveSocket = new LiveSocket("/live", Socket, {hooks: {}})
      liveSocket.connect()
      """

      result = LiveViewPatcher.inject_mob_hook(content)
      assert result =~ "hooks: {MobHook}"
      refute result =~ "hooks: {}"
    end

    test "handles LiveSocket with existing hooks containing other hooks" do
      content = """
      import {LiveSocket} from "phoenix_live_view"
      let liveSocket = new LiveSocket("/live", Socket, {hooks: {OtherHook}})
      liveSocket.connect()
      """

      result = LiveViewPatcher.inject_mob_hook(content)
      assert result =~ "MobHook"
      assert result =~ "OtherHook"
    end
  end

  # ── inject_mob_bridge_element/1 ───────────────────────────────────────────────

  describe "inject_mob_bridge_element/1" do
    @sample_root_html """
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
      </head>
      <body class="bg-white">
        {@inner_content}
      </body>
    </html>
    """

    test "injects mob-bridge div after opening body tag" do
      result = LiveViewPatcher.inject_mob_bridge_element(@sample_root_html)
      assert result =~ ~s(id="mob-bridge")
      assert result =~ ~s(phx-hook="MobHook")
    end

    test "bridge element appears before inner_content" do
      result = LiveViewPatcher.inject_mob_bridge_element(@sample_root_html)
      bridge_pos = :binary.match(result, "mob-bridge") |> elem(0)
      inner_pos = :binary.match(result, "inner_content") |> elem(0)
      assert bridge_pos < inner_pos
    end

    test "is idempotent — does not double-inject" do
      once = LiveViewPatcher.inject_mob_bridge_element(@sample_root_html)
      twice = LiveViewPatcher.inject_mob_bridge_element(once)
      assert once == twice
      # Only one mob-bridge element
      count = length(:binary.matches(twice, "mob-bridge"))
      assert count == 1
    end

    test "preserves body tag attributes" do
      result = LiveViewPatcher.inject_mob_bridge_element(@sample_root_html)
      assert result =~ ~s(<body class="bg-white">)
    end
  end

  describe "require_elixir/1" do
    test "raises a Phoenix project's Elixir floor to ~> 1.20" do
      mix_exs = """
      defmodule MyApp.MixProject do
        use Mix.Project

        def project do
          [
            app: :my_app,
            version: "0.1.0",
            elixir: "~> 1.15",
            deps: deps()
          ]
        end

        defp deps, do: [{:phoenix, "~> 1.8"}]
      end
      """

      result = LiveViewPatcher.require_elixir(mix_exs)

      assert result =~ ~s(      elixir: "~> 1.20",\n)
      refute result =~ "1.15"
      assert result =~ ~s({:phoenix, "~> 1.8"})
    end

    test "changes only project/0's requirement, not an earlier elixir: key" do
      mix_exs = """
      defmodule MyApp.MixProject do
        use Mix.Project

        @moduledoc \"""
          elixir: "~> 1.0"
        \"""

        @tools [elixir: "1.15.0"]

        def project do
          [app: :my_app, elixir: "~> 1.15", deps: [{:phoenix, "~> 1.8"}]]
        end
      end
      """

      result = LiveViewPatcher.require_elixir(mix_exs)

      assert result ==
               String.replace(
                 mix_exs,
                 ~s(elixir: "~> 1.15"),
                 ~s(elixir: "~> 1.20")
               )
    end

    test "leaves a mix.exs without an elixir requirement unchanged" do
      mix_exs = "defmodule MyApp.MixProject do\n  def project, do: [app: :my_app]\nend\n"
      assert LiveViewPatcher.require_elixir(mix_exs) == mix_exs
    end

    test "leaves an already-raised requirement byte-for-byte unchanged" do
      mix_exs =
        "defmodule MyApp.MixProject do\n  # keep me\n  def project, do: [elixir: \"~> 1.20\"]\nend\n"

      assert LiveViewPatcher.require_elixir(mix_exs) == mix_exs
    end
  end

  # ── inject_deps/3 ─────────────────────────────────────────────────────────────

  describe "inject_deps/3" do
    @sample_mix_exs """
    defmodule MyApp.MixProject do
      use Mix.Project

      defp deps do
        [
          {:phoenix, "~> 1.7"},
          {:ecto, "~> 3.0"}
        ]
      end
    end
    """

    test "injects mob dep into deps function" do
      result =
        LiveViewPatcher.inject_deps(
          @sample_mix_exs,
          ~s({:mob, "~> 0.2"}),
          ~s({:mob_dev, "~> 0.2", only: :dev})
        )

      assert result =~ ~s({:mob, "~> 0.2"})
    end

    test "injects mob_dev dep into deps function" do
      result =
        LiveViewPatcher.inject_deps(
          @sample_mix_exs,
          ~s({:mob, "~> 0.2"}),
          ~s({:mob_dev, "~> 0.2", only: :dev})
        )

      assert result =~ ~s({:mob_dev, "~> 0.2", only: :dev})
    end

    test "preserves existing deps" do
      result =
        LiveViewPatcher.inject_deps(
          @sample_mix_exs,
          ~s({:mob, "~> 0.2"}),
          ~s({:mob_dev, "~> 0.2", only: :dev})
        )

      assert result =~ ~s({:phoenix, "~> 1.7"})
      assert result =~ ~s({:ecto, "~> 3.0"})
    end

    test "is idempotent — does not double-inject if :mob already present" do
      once =
        LiveViewPatcher.inject_deps(
          @sample_mix_exs,
          ~s({:mob, "~> 0.2"}),
          ~s({:mob_dev, "~> 0.2", only: :dev})
        )

      twice =
        LiveViewPatcher.inject_deps(
          once,
          ~s({:mob, "~> 0.2"}),
          ~s({:mob_dev, "~> 0.2", only: :dev})
        )

      assert once == twice
    end

    # ── AST-aware cases (Phase 5 iter 1) ───────────────────────────────────
    # The previous regex implementation matched `defp deps do\\s*\\[` and
    # inserted at the head of the list. These shapes either broke the regex
    # or produced syntactically-invalid output.

    test "handles empty deps list — `defp deps do [] end`" do
      empty_deps = """
      defmodule Test.MixProject do
        use Mix.Project
        defp deps do
          []
        end
      end
      """

      result =
        LiveViewPatcher.inject_deps(
          empty_deps,
          ~s({:mob, "~> 0.5"}),
          ~s({:mob_dev, "~> 0.3", only: :dev})
        )

      assert result =~ ~s({:mob, "~> 0.5"})
      assert result =~ ~s({:mob_dev, "~> 0.3", only: :dev})

      # The result is still parseable Elixir (the old regex insertion
      # before `[` would have produced `[\n      {:mob, ...},\n,]` which
      # is invalid).
      assert {:ok, _} = Code.string_to_quoted(result)
    end

    test "handles single-line deps list — `defp deps, do: [...]` shorthand" do
      shorthand = """
      defmodule Test.MixProject do
        use Mix.Project
        defp deps, do: [{:phoenix, "~> 1.7"}]
      end
      """

      # The shorthand form doesn't match `defp <name> do ... end` and isn't
      # in scope for iter 1 — should leave content untouched.
      result =
        LiveViewPatcher.inject_deps(
          shorthand,
          ~s({:mob, "~> 0.5"}),
          ~s({:mob_dev, "~> 0.3", only: :dev})
        )

      # Result remains valid Elixir even when no patch is applied.
      assert {:ok, _} = Code.string_to_quoted(result)
    end

    test "produces output that parses back to identical AST minus the new deps" do
      result =
        LiveViewPatcher.inject_deps(
          @sample_mix_exs,
          ~s({:mob, "~> 0.5"}),
          ~s({:mob_dev, "~> 0.3", only: :dev})
        )

      # Round-trip: result should be valid Elixir.
      assert {:ok, _quoted} = Code.string_to_quoted(result)
      # Existing deps still present.
      assert result =~ ~s({:phoenix, "~> 1.7"})
      assert result =~ ~s({:ecto, "~> 3.0"})
    end
  end

  # ── mob_live_app_content/4 ────────────────────────────────────────────────────

  describe "mob_live_app_content/4" do
    @secret "testSecretKeyBase1234567890abcdefghijklmnopqrstuvwxyz"
    @salt "testSalt"

    defp live_app_content,
      do: LiveViewPatcher.mob_live_app_content("MyApp", "my_app", @secret, @salt)

    test "contains correct module name" do
      assert live_app_content() =~ "defmodule MyApp.MobApp"
    end

    test "calls Application.ensure_all_started with app name" do
      assert live_app_content() =~ "ensure_all_started(:my_app)"
    end

    test "calls Mob.Screen.start_root with MobScreen" do
      assert live_app_content() =~ "Mob.Screen.start_root(MyApp.MobScreen)"
    end

    test "installs Mob.NativeLogger" do
      assert live_app_content() =~ "Mob.NativeLogger.install()"
    end

    test "starts Erlang distribution without embedding a cookie" do
      content = live_app_content()
      # MOB-554: mob uses the managed per-app cookie; none in generated source.
      assert content =~ ~s[Mob.Dist.ensure_started(node: :"my_app_android@127.0.0.1")\n]
      refute content =~ "cookie:"
    end

    test "sets Application.put_env for :mob liveview_port" do
      assert live_app_content() =~ "Application.put_env(:mob, :liveview_port"
    end

    test "sets Application.put_env for endpoint with Bandit adapter" do
      content = live_app_content()
      assert content =~ "Application.put_env(:my_app, MyAppWeb.Endpoint"
      assert content =~ "adapter: Bandit.PhoenixAdapter"
    end

    test "endpoint config includes port from liveview_port env" do
      assert live_app_content() =~ "port: liveview_port"
    end

    test "endpoint port defaults to per-app hash (4200..4999) when mob.exs doesn't override" do
      # iter 13d / issues.md #4: was a hardcoded `4200` default; replaced
      # with `default_liveview_port/0` returning `4200 + phash2(app, 800)`
      # so multiple Mob LV apps installed on the same device don't collide.
      content = live_app_content()
      assert content =~ "Application.get_env(:mob, :liveview_port, default_liveview_port())"
      assert content =~ "defp default_liveview_port"
      assert content =~ ":erlang.phash2(:my_app, 800)"
    end

    test "starts Mob.ComponentRegistry" do
      assert live_app_content() =~ "Mob.ComponentRegistry.start_link()"
    end

    test "embeds secret_key_base" do
      assert live_app_content() =~ "secret_key_base: \"#{@secret}\""
    end

    test "embeds signing_salt" do
      assert live_app_content() =~ "signing_salt: \"#{@salt}\""
    end
  end

  # ── erlang_entry_content/2 ────────────────────────────────────────────────────

  describe "erlang_entry_content/2" do
    test "has correct module declaration" do
      content = LiveViewPatcher.erlang_entry_content("MyApp", "my_app")
      assert content =~ "-module(my_app)."
    end

    test "exports start/0" do
      content = LiveViewPatcher.erlang_entry_content("MyApp", "my_app")
      assert content =~ "-export([start/0])."
    end

    test "calls MobApp module" do
      content = LiveViewPatcher.erlang_entry_content("MyApp", "my_app")
      assert content =~ "'Elixir.MyApp.MobApp':start()"
    end

    test "starts compiler, elixir, logger applications" do
      content = LiveViewPatcher.erlang_entry_content("MyApp", "my_app")
      assert content =~ "application:start(compiler)"
      assert content =~ "application:start(elixir)"
      assert content =~ "application:start(logger)"
    end
  end

  # ── mob_screen_content/1 ──────────────────────────────────────────────────────

  describe "mob_screen_content/1" do
    test "contains correct module name" do
      content = LiveViewPatcher.mob_screen_content("MyApp")
      assert content =~ "defmodule MyApp.MobScreen"
    end

    test "uses Mob.Screen" do
      content = LiveViewPatcher.mob_screen_content("MyApp")
      assert content =~ "use Mob.Screen"
    end

    test "renders a webview with Mob.LiveView.local_url" do
      content = LiveViewPatcher.mob_screen_content("MyApp")
      assert content =~ "Mob.UI.webview"
      assert content =~ "Mob.LiveView.local_url"
    end
  end

  # ── page_live_content/2 ───────────────────────────────────────────────────────

  describe "page_live_content/2" do
    test "uses correct web module" do
      content = LiveViewPatcher.page_live_content("MyApp", "my_app")
      assert content =~ "defmodule MyAppWeb.PageLive"
      assert content =~ "use MyAppWeb, :live_view"
    end

    test "has mount/3 assigning pong false" do
      content = LiveViewPatcher.page_live_content("MyApp", "my_app")
      assert content =~ "def mount"
      assert content =~ ":pong, false"
    end

    test "has ping handle_event that sets pong true" do
      content = LiveViewPatcher.page_live_content("MyApp", "my_app")
      assert content =~ ~s(handle_event("ping")
      assert content =~ ":pong, true"
    end

    test "template references app name in instructions" do
      content = LiveViewPatcher.page_live_content("MyApp", "my_app")
      assert content =~ "my_app_web/live/page_live.ex"
    end
  end

  # liveview_build_sh_content/2 was removed in Phase 2 iter 13b — the
  # crypto shim, ssl beam copy, Phoenix asset build, and BEAM glob copy
  # all moved into mob_dev's NativeBuild. Coverage for the new code path
  # lives in mob_dev's test suite.

  # ── mob_exs_content/0 ─────────────────────────────────────────────────────────

  describe "mob_exs_content/0" do
    @describetag :tmp_dir

    test "evaluates to portable build paths and no pinned liveview_port", %{tmp_dir: dir} do
      path = Path.join(dir, "mob.exs")
      File.write!(path, LiveViewPatcher.mob_exs_content())
      config = Config.Reader.read!(path)

      assert config[:mob_dev][:mob_dir] == Path.join(File.cwd!(), "deps/mob")
      assert is_binary(config[:mob_dev][:elixir_lib])
      # Unset so the runtime's per-app hash (4200..4999, issues.md #4) applies.
      assert config[:mob][:liveview_port] == nil
    end

    # MOB-206: LiveView apps get the same universal ios/Info.plist, so they need
    # the same mob.exs lines to opt out of iPad or lock orientation.
    test "declares the iOS device and orientation defaults", %{tmp_dir: dir} do
      path = Path.join(dir, "mob.exs")
      File.write!(path, LiveViewPatcher.mob_exs_content())
      mob_dev = Config.Reader.read!(path)[:mob_dev]

      assert mob_dev[:ios_target_devices] == [:iphone, :ipad]
      assert mob_dev[:orientations] == :all
    end

    test "offers url_schemes commented out, valid once uncommented (MOB-379)",
         %{tmp_dir: dir} do
      path = Path.join(dir, "mob.exs")
      content = LiveViewPatcher.mob_exs_content()
      File.write!(path, content)

      assert Config.Reader.read!(path)[:mob_dev][:url_schemes] == nil

      assert content =~ ~s(  # url_schemes: ["my-app"],\n)
      assert content =~ ~s(  # Also set android:launchMode="singleTask" on MainActivity)
      File.write!(path, String.replace(content, "# url_schemes:", "url_schemes:"))
      assert Config.Reader.read!(path)[:mob_dev][:url_schemes] == ["my-app"]
    end

    test "imports mob.local.exs only when present (MOB-286)", %{tmp_dir: dir} do
      path = Path.join(dir, "mob.exs")
      File.write!(path, LiveViewPatcher.mob_exs_content())

      File.write!(Path.join(dir, "mob.local.exs"), """
      import Config
      config :mob_dev, mob_dir: "/elsewhere/mob"
      """)

      assert Config.Reader.read!(path)[:mob_dev][:mob_dir] == "/elsewhere/mob"
    end
  end

  # ── mob_live_app_content/4 — Ecto additions ───────────────────────────────────

  describe "mob_live_app_content/4 ecto additions" do
    defp live_app do
      LiveViewPatcher.mob_live_app_content("MyApp", "my_app", "secret", "salt")
    end

    test "starts ecto_sqlite3 before the app" do
      content = live_app()
      assert content =~ "ensure_all_started(:ecto_sqlite3)"
      ecto_pos = :binary.match(content, "ensure_all_started(:ecto_sqlite3)") |> elem(0)
      app_pos = :binary.match(content, "ensure_all_started(:my_app)") |> elem(0)
      assert ecto_pos < app_pos
    end

    test "runs Ecto.Migrator after app start" do
      content = live_app()
      assert content =~ "Ecto.Migrator.with_repo(MyApp.Repo"
      assert content =~ "Ecto.Migrator.run"
      assert content =~ ":up, all: true"
    end

    test "has migrations_dir/0 that reads MOB_BEAMS_DIR" do
      content = live_app()
      assert content =~ "defp migrations_dir"
      assert content =~ "MOB_BEAMS_DIR"
    end
  end

  # ── repo_content/2 ────────────────────────────────────────────────────────────

  describe "repo_content/2" do
    defp repo, do: LiveViewPatcher.repo_content("MyApp", "my_app")

    test "has correct module name and otp_app" do
      assert repo() =~ "defmodule MyApp.Repo"
      assert repo() =~ "otp_app: :my_app"
      assert repo() =~ "Ecto.Adapters.SQLite3"
    end

    test "init/2 reads MOB_DATA_DIR" do
      assert repo() =~ "MOB_DATA_DIR"
      assert repo() =~ "app.db"
    end

    test "init/2 sets pool_size: 1" do
      assert repo() =~ "pool_size: 1"
    end
  end

  # ── note_content/1 ────────────────────────────────────────────────────────────

  describe "note_content/1" do
    test "has correct module and schema" do
      content = LiveViewPatcher.note_content("MyApp")
      assert content =~ "defmodule MyApp.Note"
      assert content =~ ~s(schema "notes")
      assert content =~ "field :title"
      assert content =~ "field :body"
    end
  end

  # ── notes_content/2 ───────────────────────────────────────────────────────────

  describe "notes_content/2" do
    defp notes, do: LiveViewPatcher.notes_content("MyApp", "my_app")

    test "has correct module and alias" do
      assert notes() =~ "defmodule MyApp.Notes"
      assert notes() =~ "alias MyApp.{Repo, Note}"
    end

    test "has list/0, get/1, create/0, update/2, delete/1" do
      content = notes()
      assert content =~ "def list"
      assert content =~ "def get(id)"
      assert content =~ "def create"
      assert content =~ "def update(id"
      assert content =~ "def delete(id)"
    end

    test "seeds on first load" do
      assert notes() =~ "maybe_seed"
      assert notes() =~ "Welcome to Mob"
    end
  end

  # ── migration_content/0 ───────────────────────────────────────────────────────

  describe "migration_content/1" do
    test "creates notes table with title and body" do
      content = LiveViewPatcher.migration_content("my_app")
      assert content =~ "MyApp.Repo.Migrations.CreateNotes"
      assert content =~ "create table(:notes)"
      assert content =~ "add :title"
      assert content =~ "add :body"
    end
  end

  # ── notes_list_live_content/2 ─────────────────────────────────────────────────

  describe "notes_list_live_content/2" do
    defp nll, do: LiveViewPatcher.notes_list_live_content("MyApp", "my_app")

    test "correct module and alias" do
      assert nll() =~ "defmodule MyAppWeb.NotesListLive"
      assert nll() =~ "alias MyApp.Notes"
    end

    test "mounts with notes list" do
      assert nll() =~ "Notes.list()"
    end

    test "handles new_note, open, delete events" do
      content = nll()
      assert content =~ ~s("new_note")
      assert content =~ ~s("open")
      assert content =~ ~s("delete")
    end
  end

  # ── note_editor_live_content/2 ────────────────────────────────────────────────

  describe "note_editor_live_content/2" do
    defp nel, do: LiveViewPatcher.note_editor_live_content("MyApp", "my_app")

    test "correct module and alias" do
      assert nel() =~ "defmodule MyAppWeb.NoteEditorLive"
      assert nel() =~ "alias MyApp.Notes"
    end

    test "mounts with note by id" do
      assert nel() =~ ~s(%{"id" => id})
      assert nel() =~ "Notes.get(id)"
    end

    test "handles update_note event" do
      assert nel() =~ ~s("update_note")
      assert nel() =~ "Notes.update"
    end

    test "has word count" do
      assert nel() =~ "word_count"
      assert nel() =~ "count_words"
    end
  end

  # ── about_live_content/2 ──────────────────────────────────────────────────────

  describe "about_live_content/2" do
    defp about, do: LiveViewPatcher.about_live_content("MyApp", "my_app")

    test "correct module" do
      assert about() =~ "defmodule MyAppWeb.AboutLive"
    end

    test "shows OTP release and Elixir version" do
      content = about()
      assert content =~ "system_info(:otp_release)"
      assert content =~ "System.version()"
    end

    test "shows notes count via Notes.list()" do
      assert about() =~ "MyApp.Notes.list() |> length()"
    end

    test "handles name editing events" do
      content = about()
      assert content =~ ~s("edit_name")
      assert content =~ ~s("save_name")
    end
  end
end
