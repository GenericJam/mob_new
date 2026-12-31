defmodule MobNew.LiveViewPatcher do
  @moduledoc """
  Pure helpers for applying the Mob LiveView bridge patches to a freshly
  generated Phoenix project.

  These are duplicated from `MobDev.Enable` (which lives in mob_dev, a separate
  package) to keep mob_new self-contained as a Mix archive with no runtime deps
  on mob_dev.

  ## What gets patched

  1. `assets/js/app.js` — `MobHook` definition inserted after the last import,
     and `MobHook` registered in the `LiveSocket` `hooks:` option.
  2. `lib/<app>_web/components/layouts/root.html.heex` — hidden
     `<div id="mob-bridge" phx-hook="MobHook">` inserted after `<body>`.
  3. `lib/<app>/mob_screen.ex` — generated (the `Mob.Screen` that opens the WebView).
  4. `mob.exs` — placeholder `# config :mob, liveview_port: 4200` added (runtime
     default hashes per app to avoid collisions across multiple installed apps).
  5. `mix.exs` — mob / mob_dev deps injected into the `deps/0` function.
  6. `lib/<app>/application.ex` — `Mob.App` child started in the supervision tree.
  """

  @mob_hook_js ~S"""
  // MobHook — Mob LiveView bridge. Added by `mix mob.new --liveview`.
  //
  // WHY THIS EXISTS: The native WebView injects window.mob pointing at the NIF
  // bridge (postMessage on iOS, JavascriptInterface on Android). In LiveView
  // mode we want window.mob to route through the LiveView WebSocket instead so
  // handle_event/3 in your LiveView receives JS messages and push_event/3
  // delivers server messages back to JS.
  //
  // This hook replaces window.mob on mount. It requires a DOM element with
  // phx-hook="MobHook" — see root.html.heex. Without that element this hook
  // never runs and messages silently use the native bridge instead.
  const MobHook = {
    mounted() {
      window.mob = {
        // JS → LiveView: arrives as handle_event("mob_message", data, socket)
        send: (data) => this.pushEvent("mob_message", data),
        // LiveView → JS: push_event(socket, "mob_push", data) calls all handlers
        onMessage: (handler) => this.handleEvent("mob_push", handler),
        // No-op in LiveView mode. The native bridge calls this to deliver
        // webview_post_message results, but in LiveView mode server messages
        // arrive via handleEvent("mob_push") instead.
        _dispatch: () => {}
      }
    }
  }
  """

  @mob_bridge_element ~s(<div id="mob-bridge" phx-hook="MobHook" style="display:none"></div>)

  # ── Public API ────────────────────────────────────────────────────────────────

  @doc "Returns the hidden bridge element string (for test assertions)."
  def mob_bridge_element, do: @mob_bridge_element

  @doc """
  Sets the project's `elixir:` requirement to `"~> 1.20"`, the same floor the
  native template's `mix.exs` declares.

  The phone runs OTP 29 with the Elixir standard library copied from the build
  machine, and Elixir 1.20 is the first release that supports OTP 29, so a
  Phoenix project's own (older) floor would let `mix` start on an Elixir that
  can't build the app.

  Only the `elixir:` string in the keyword list `def project` returns is
  rewritten, in place: the rest of the file keeps its text and comments. Leaves
  the content unchanged when that key is absent or already `"~> 1.20"`.
  """
  def require_elixir(content) do
    # The literal encoder keeps line/column metadata on the requirement string.
    with {:ok, ast} <-
           Code.string_to_quoted(content,
             columns: true,
             token_metadata: true,
             literal_encoder: &{:ok, {:__block__, &2, [&1]}}
           ),
         {line, column} <- project_elixir_position(ast) do
      replace_string_at(content, line, column, ~s("~> 1.20"))
    else
      _ -> content
    end
  end

  defp project_elixir_position(ast) do
    {_, position} =
      Macro.prewalk(ast, nil, fn
        {:def, _, [{:project, _, args}, [{{:__block__, _, [:do]}, body}]]} = node, nil
        when args in [nil, []] ->
          {node, elixir_requirement_position(body)}

        node, acc ->
          {node, acc}
      end)

    position
  end

  defp elixir_requirement_position({:__block__, _, [keyword]}) when is_list(keyword) do
    Enum.find_value(keyword, fn
      {{:__block__, _, [:elixir]}, {:__block__, meta, [requirement]}}
      when is_binary(requirement) and requirement != "~> 1.20" ->
        if meta[:delimiter] == ~s("), do: {meta[:line], meta[:column]}

      _ ->
        nil
    end)
  end

  defp elixir_requirement_position(_body), do: nil

  defp replace_string_at(content, line, column, replacement) do
    lines = String.split(content, "\n")
    text = Enum.at(lines, line - 1)
    {before, rest} = String.split_at(text, column - 1)
    rest = Regex.replace(~r/\A"(?:[^"\\]|\\.)*"/, rest, replacement)
    lines |> List.replace_at(line - 1, before <> rest) |> Enum.join("\n")
  end

  @doc """
  Injects the MobHook definition and registration into the given `app.js` content.

  Idempotent: returns unchanged content if MobHook is already present.
  """
  def inject_mob_hook(content) do
    if String.contains?(content, "MobHook") do
      content
    else
      content
      |> insert_hook_definition()
      |> register_hook_in_live_socket()
    end
  end

  @doc """
  Injects the hidden bridge `<div>` immediately after the opening `<body>` tag.

  Idempotent: returns unchanged content if mob-bridge is already present.
  """
  def inject_mob_bridge_element(content) do
    if String.contains?(content, "mob-bridge") do
      content
    else
      Regex.replace(
        Regex.compile!("<body([^>]*)>"),
        content,
        "<body\\1>\n    #{@mob_bridge_element}",
        global: false
      )
    end
  end

  @doc """
  Injects mob / mob_dev dependencies into the `deps/0` function in `mix.exs` content.

  `mob_dep` and `mob_dev_dep` are dependency tuple strings (already formatted —
  e.g. `~s({:mob, "~> 0.5"})` or `~s({:mob, path: "/path"})`). They are parsed
  back to AST and inserted at the end of the user's deps list.

  Idempotent: no-op if `:mob` is already declared in the user's deps list,
  regardless of indentation or trailing-comma shape.

  ## Implementation note

  Deps are injected by an AST walk (robust against Phoenix-version / formatter
  variation), then serialized with **stdlib only** (`Macro.to_string` +
  `Code.format_string!`). This module is reachable from `mix mob.new` running as
  a Mix *archive*, and archives don't bundle runtime deps — so it must not call
  any non-stdlib module (an earlier Sourceror-based version crashed every
  installed user with `UndefinedFunctionError`; see issues.md #1).
  """
  def inject_deps(content, mob_dep, mob_dev_dep, mob_mishka_dep \\ nil) do
    case inject_deps_via_ast(content, mob_dep, mob_dev_dep, mob_mishka_dep) do
      {:ok, patched} -> patched
      :unchanged -> content
    end
  end

  defp inject_deps_via_ast(content, mob_dep, mob_dev_dep, mob_mishka_dep) do
    with {:ok, ast} <- Code.string_to_quoted(content),
         false <- mob_already_present?(ast),
         {:ok, mob_quoted} <- parse_dep_tuple(mob_dep),
         {:ok, mob_dev_quoted} <- parse_dep_tuple(mob_dev_dep),
         {:ok, mishka_asts} <- parse_optional_dep(mob_mishka_dep),
         {:ok, patched_ast} <-
           append_to_deps(ast, [mob_quoted, mob_dev_quoted] ++ mishka_asts) do
      {:ok, quoted_to_source(patched_ast)}
    else
      # mob already declared — no-op for idempotency
      true ->
        :unchanged

      # No deps/0 function, a parse failure, or anything unexpected — bail out
      # without mangling the file. Callers see `content` unchanged.
      _ ->
        :unchanged
    end
  end

  defp parse_dep_tuple(tuple_str), do: Code.string_to_quoted(tuple_str)

  # Optional dep — callers that don't pass one (older callers, or the
  # `--blank` template that shouldn't pull in mob_mishka either) get an
  # empty list back so append_to_deps stays a single code path.
  defp parse_optional_dep(nil), do: {:ok, []}

  defp parse_optional_dep(tuple_str) do
    case Code.string_to_quoted(tuple_str) do
      {:ok, ast} -> {:ok, [ast]}
      err -> err
    end
  end

  # Serialize the patched AST back to source with **stdlib only** — NOT Sourceror.
  # This module is reachable from `mix mob.new` running as a Mix *archive*, and
  # archives bundle only their own beams, not runtime deps — so a Sourceror call
  # here raises UndefinedFunctionError for every installed user (see issues.md #1).
  # Trade-off: Macro.to_string reformats and drops comments — acceptable for a
  # freshly generated mix.exs (no user comments to preserve yet); format_string!
  # normalizes the rest.
  defp quoted_to_source(ast) do
    ast
    |> Macro.to_string()
    |> Code.format_string!()
    |> IO.iodata_to_binary()
    |> Kernel.<>("\n")
  end

  defp mob_already_present?(ast) do
    {_, found?} =
      Macro.prewalk(ast, false, fn
        # A dep tuple whose first element is :mob — both `{:mob, "~> 0.5"}` and
        # `{:mob, path: "…"}` parse to a 2-tuple `{:mob, _}` in standard quoted form.
        {:mob, _} = node, _acc ->
          {node, true}

        node, acc ->
          {node, acc}
      end)

    found?
  end

  defp append_to_deps(ast, new_dep_asts) do
    {patched, found?} =
      Macro.prewalk(ast, false, fn
        # Find `def(p) deps do <body> end` (the `, do:` shorthand desugars to the
        # same `[do: body]`) and append the new deps to the list in <body>.
        {defp_or_def, meta, [{:deps, _, args} = head, [{:do, body}]]}, found?
        when defp_or_def in [:def, :defp] and (is_nil(args) or args == []) ->
          new_body = append_to_list_node(body, new_dep_asts)
          {{defp_or_def, meta, [head, [{:do, new_body}]]}, found? or new_body != body}

        node, acc ->
          {node, acc}
      end)

    if found?, do: {:ok, patched}, else: {:error, :no_deps_function}
  end

  defp append_to_list_node(list, new_items) when is_list(list), do: list ++ new_items
  defp append_to_list_node(other, _new_items), do: other

  @doc """
  Generates the MobScreen source file content for the given module name.
  """
  def mob_screen_content(module_name) do
    """
    defmodule #{module_name}.MobScreen do
      @moduledoc \"\"\"
      Mob.Screen that wraps the Phoenix LiveView app in a native WebView.

      This screen is started automatically alongside the Phoenix endpoint.
      You can push events from your LiveViews to JS with:

          push_event(socket, "mob_push", %{type: "my_event", data: ...})

      And receive JS events in your LiveViews with:

          def handle_event("mob_message", data, socket) do
            ...
          end
      \"\"\"
      use Mob.Screen

      def mount(_params, _session, socket) do
        {:ok, socket}
      end

      def render(_assigns) do
        Mob.UI.webview(
          url: Mob.LiveView.local_url("/"),
          show_url: false
        )
      end
    end
    """
  end

  @doc """
  Generates mob.exs config content for a LiveView project.

  The content is portable (no machine paths) so the file can be committed;
  machine-local overrides go in a gitignored `mob.local.exs`, imported last.
  """
  def mob_exs_content do
    """
    # mob.exs — Mob project configuration: plugin activation, plugin trust,
    # styles, and build settings. Commit it — a clone without it activates no
    # plugins, so their NIFs are left out of the native build.
    #
    # Machine-specific overrides (e.g. a local `mob_dir` checkout) go in
    # mob.local.exs, which is gitignored and imported at the end of this file.
    #
    # OTP runtimes for Android and iOS are downloaded automatically by `mix mob.install`.

    import Config

    config :mob_dev,
      # Path to the mob library repo (native source files for iOS/Android builds).
      mob_dir: Path.join(File.cwd!(), "deps/mob"),

      # Path to your Elixir lib dir (e.g. ~/.local/share/mise/installs/elixir/1.20.5-otp-29/lib).
      elixir_lib: System.get_env("MOB_ELIXIR_LIB", :code.lib_dir(:elixir) |> to_string() |> Path.dirname()),

      # Open the app from <scheme>://... links: each arrives in Elixir as
      # {:link, %{url: url, source: :launch | :running}} (see Mob.Link). Takes a
      # native rebuild (mix mob.deploy --native). Schemes can't contain "_".
      # Also set android:launchMode="singleTask" on MainActivity in
      # android/app/src/main/AndroidManifest.xml (mob_dev refuses to build without it).
      # url_schemes: ["my-app"],

      # iOS devices, stamped into the built app's Info.plist (overriding
      # ios/Info.plist). ios_target_devices: [:iphone, :ipad] runs full-screen on
      # iPad, resizes and joins Split View; [:iphone] runs iPad in iPhone
      # compatibility mode. An App Store app that has shipped iPad support can't
      # drop it in an update.
      ios_target_devices: [:iphone, :ipad],

      # Orientations on both platforms (:all, :portrait or :landscape): the
      # iPhone orientations in the built Info.plist (iPad always declares all
      # four), and android:screenOrientation on MainActivity in
      # AndroidManifest.xml.
      orientations: :all

    # The on-device LiveView endpoint port. Defaults to a deterministic
    # value derived from the app name (4200..4999) so multiple Mob LV apps
    # installed on the same device don't collide on a single hardcoded
    # port. Uncomment + set this only if you need a fixed value (e.g.
    # because your test harness pins one).
    # config :mob, liveview_port: 4200

    if File.exists?(Path.join(__DIR__, "mob.local.exs")), do: import_config("mob.local.exs")
    """
  end

  @doc """
  Generates the `mob_app.ex` entry point for a LiveView project.

  This module is called from the Erlang bootstrap (`src/app_name.erl`) instead
  of a native `Mob.App` module. It starts the Phoenix OTP application (which
  boots the endpoint) and then starts `MobScreen` to open the WebView.

  Unlike native Mob apps, this does NOT `use Mob.App` — Phoenix owns the
  supervision tree. Mob is wired in at the BEAM entry level only.

  `secret_key_base` and `signing_salt` are embedded directly because Mix config
  files (`config/*.exs`) are not loaded on-device — `Application.put_env/3` is
  the only way to configure the endpoint before `ensure_all_started/1` runs.
  The on-device port defaults to a per-app hash (4200..4999) — see
  `default_liveview_port/0` and issues.md #4 for the collision rationale.
  """
  def mob_live_app_content(module_name, app_name, secret_key_base, signing_salt) do
    """
    defmodule #{module_name}.MobApp do
      @moduledoc \"\"\"
      BEAM entry point for the LiveView Mob app.

      Called from `src/#{app_name}.erl` by the iOS/Android native launcher.
      Starts the Phoenix OTP application (which boots the endpoint and all
      supervision trees), then opens the MobScreen WebView pointing at
      http://127.0.0.1:<liveview_port>/ (port set in mob.exs).

      This module is the LiveView equivalent of `Mob.App`. It does not use
      `use Mob.App` because Phoenix owns the supervision tree. Mob is added
      only as a WebView wrapper around the running Phoenix endpoint.
      \"\"\"

      def start do
        Mob.NativeLogger.install()

        # On-device, Mix config files are not loaded — set Phoenix endpoint
        # config explicitly before starting applications so the endpoint knows
        # its port, adapter, and secret key base. Watchers and code reload
        # are omitted (no dev tools on-device).
        #
        # Port default is hashed from the app name into 4200..4999 so two
        # Mob LV apps installed on the same device don't fight over a
        # single hardcoded port (Bandit returns :eaddrinuse, the endpoint
        # supervisor crashes, BEAM dies). With 800 candidate ports and
        # `phash2`'s good distribution, collision odds are p<0.5% even
        # at five installed apps. Override in mob.exs by setting
        # `config :mob, liveview_port: <port>` if you need a specific value.
        liveview_port = Application.get_env(:mob, :liveview_port, default_liveview_port())
        Application.put_env(:mob, :liveview_port, liveview_port)
        Application.put_env(:#{app_name}, #{module_name}Web.Endpoint,
          adapter: Bandit.PhoenixAdapter,
          http: [ip: {127, 0, 0, 1}, port: liveview_port],
          check_origin: false,
          debug_errors: true,
          server: true,
          secret_key_base: "#{secret_key_base}",
          pubsub_server: #{module_name}.PubSub,
          live_view: [signing_salt: "#{signing_salt}"],
          # Disable Phoenix LiveReload + code reloader on-device. The host
          # `mac_listener` binary isn't bundled (and couldn't watch a host
          # filesystem from inside an iOS sandbox anyway). Without these
          # flags the boot log gets a warning per missing tool.
          code_reloader: false,
          watchers: [],
          live_reload: false
        )

        # esbuild + tailwind are dev-time asset compilers. They get pulled in
        # as runtime apps but don't have access to their host config (which
        # lives in `config/dev.exs`, not bundled). Set their versions here so
        # the on-device boot log stays clean — they never actually run.
        # Versions match Phoenix 1.7's defaults; bump alongside `mix phx.new`.
        Application.put_env(:esbuild, :version, "0.25.0")
        Application.put_env(:tailwind, :version, "3.4.6")

        # ecto_sqlite3 must be started before #{app_name} so its NIF is loaded
        # before the Repo supervisor tries to open the database.
        {:ok, _} = Application.ensure_all_started(:ecto_sqlite3)

        # Start the Phoenix application and all its children.
        # This boots the endpoint, repo, pubsub, telemetry, etc.
        {:ok, _} = Application.ensure_all_started(:#{app_name})

        # Run any pending Ecto migrations. MOB_BEAMS_DIR is set by the native
        # launcher to the flat deploy directory; migrations are copied there at
        # build time. Falls back to Application.app_dir when running in dev.
        Ecto.Migrator.with_repo(#{module_name}.Repo, fn _repo ->
          Ecto.Migrator.run(#{module_name}.Repo, migrations_dir(), :up, all: true)
        end)

        # ComponentRegistry is normally started by Mob.App but we bypass that.
        # Start it standalone so Mob.Screen.start_root can render components.
        {:ok, _} = Mob.ComponentRegistry.start_link()

        # Start the MobScreen WebView pointing at the local Phoenix endpoint.
        # The WebView loads http://127.0.0.1:<liveview_port>/ (see mob.exs).
        Mob.Screen.start_root(#{module_name}.MobScreen)

        # Start Erlang distribution so `mix mob.connect` can attach. No
        # `:cookie`: the node uses the private per-app cookie that
        # `mix mob.deploy` hands to the app.
        Mob.Dist.ensure_started(node: :"#{app_name}_android@127.0.0.1")

        # The app is up: on Android, a plugin's background entry point waiting
        # for it (a mob_wake job that started the BEAM itself) can deliver.
        # `use Mob.App` does this after on_start/0; this module doesn't use it.
        Mob.App.mark_ready()
      end

      defp migrations_dir do
        case System.get_env("MOB_BEAMS_DIR") do
          nil -> Application.app_dir(:#{app_name}, "priv/repo/migrations")
          beams_dir -> Path.join([beams_dir, "priv", "repo", "migrations"])
        end
      end

      # 4200..4999 inclusive — small enough to leave room above the standard
      # dev range, large enough that birthday-paradox collisions are rare for
      # any reasonable number of installed Mob LV apps. Deterministic, so the
      # WebView URL stays stable across restarts.
      defp default_liveview_port do
        4200 + :erlang.phash2(:#{app_name}, 800)
      end
    end
    """
  end

  @doc """
  Generates `lib/<app>_web/live/page_live.ex` — a minimal starter LiveView
  that replaces the default PageController route.
  """
  def page_live_content(module_name, app_name) do
    """
    defmodule #{module_name}Web.PageLive do
      use #{module_name}Web, :live_view

      def mount(_params, _session, socket) do
        {:ok, assign(socket, :pong, false)}
      end

      def render(assigns) do
        ~H\"\"\"
        <div class="p-8">
          <h1 class="text-2xl font-bold text-zinc-900">#{module_name} on Mob</h1>
          <p class="mt-4 text-zinc-600">
            LiveView is running on-device! Edit
            <code class="text-sm bg-zinc-100 px-1 rounded">lib/#{app_name}_web/live/page_live.ex</code>
            to get started.
          </p>
          <button
            phx-click="ping"
            class="mt-6 px-4 py-2 bg-indigo-600 text-white rounded-lg text-sm font-medium hover:bg-indigo-700"
          >
            Ping
          </button>
          <p :if={@pong} class="mt-4 text-green-600 font-semibold">Pong!</p>
        </div>
        \"\"\"
      end

      def handle_event("ping", _params, socket) do
        {:noreply, assign(socket, :pong, true)}
      end
    end
    """
  end

  @doc "Generates `lib/<app>/repo.ex` — Ecto.Repo backed by SQLite3."
  def repo_content(module_name, app_name) do
    """
    defmodule #{module_name}.Repo do
      use Ecto.Repo,
        otp_app: :#{app_name},
        adapter: Ecto.Adapters.SQLite3

      @impl true
      def init(_type, config) do
        db_path =
          case System.get_env("MOB_DATA_DIR") do
            nil -> config[:database] || Path.join(File.cwd!(), "#{app_name}.db")
            dir -> Path.join(dir, "app.db")
          end

        {:ok, Keyword.merge(config, database: db_path, pool_size: 1)}
      end
    end
    """
  end

  @doc "Generates `lib/<app>/note.ex` — the Note Ecto schema."
  def note_content(module_name) do
    """
    defmodule #{module_name}.Note do
      use Ecto.Schema
      import Ecto.Changeset

      schema "notes" do
        field :title, :string, default: ""
        field :body, :string, default: ""
        timestamps(type: :utc_datetime)
      end

      def changeset(note, attrs) do
        note
        |> cast(attrs, [:title, :body])
      end
    end
    """
  end

  @doc "Generates `lib/<app>/notes.ex` — the Notes context with seed data."
  def notes_content(module_name, _app_name) do
    """
    defmodule #{module_name}.Notes do
      import Ecto.Query
      alias #{module_name}.{Repo, Note}

      @seeds [
        %{title: "Welcome to Mob", body: "LiveView is running on-device inside a WKWebView. The full Phoenix stack — Bandit, Plug, LiveView WebSocket — runs entirely on the device.\\n\\nTry editing this note!"},
        %{title: "How it works", body: "The app boots the BEAM, starts the Phoenix endpoint on 127.0.0.1:<port>, then loads http://127.0.0.1:<port>/ in a native WebView.\\n\\nLiveView handles all UI updates over a WebSocket — no page reloads needed."},
        %{title: "Things to try", body: "• Create a new note with the + button\\n• Edit any note — changes persist to SQLite\\n• Delete notes by tapping the × button\\n• Check out the About tab"},
      ]

      def list do
        Repo.all(from n in Note, order_by: [desc: n.updated_at])
        |> maybe_seed()
      end

      def get(id), do: Repo.get(Note, id)

      def create do
        %Note{}
        |> Note.changeset(%{title: "", body: ""})
        |> Repo.insert!()
      end

      def update(id, attrs) do
        case Repo.get(Note, id) do
          nil -> nil
          note ->
            note
            |> Note.changeset(attrs)
            |> Repo.update!()
        end
      end

      def delete(id) do
        case Repo.get(Note, id) do
          nil -> :ok
          note -> Repo.delete!(note)
        end
        :ok
      end

      defp maybe_seed([]) do
        now = DateTime.utc_now() |> DateTime.truncate(:second)
        @seeds
        |> Enum.with_index()
        |> Enum.each(fn {attrs, i} ->
          ts = DateTime.add(now, -i * 3600, :second)
          Repo.insert!(%Note{title: attrs.title, body: attrs.body, inserted_at: ts, updated_at: ts})
        end)
        Repo.all(from n in Note, order_by: [desc: n.updated_at])
      end
      defp maybe_seed(notes), do: notes
    end
    """
  end

  @doc "Generates the create_notes Ecto migration."
  def migration_content(app_name) do
    module = app_name |> Macro.camelize()

    """
    defmodule #{module}.Repo.Migrations.CreateNotes do
      use Ecto.Migration

      def change do
        create table(:notes) do
          add :title, :string, default: ""
          add :body, :text, default: ""
          timestamps(type: :utc_datetime)
        end
      end
    end
    """
  end

  @doc "Generates `lib/<app>_web/live/notes_list_live.ex`."
  def notes_list_live_content(module_name, _app_name) do
    """
    defmodule #{module_name}Web.NotesListLive do
      use #{module_name}Web, :live_view

      alias #{module_name}.Notes

      def mount(_params, _session, socket) do
        {:ok, assign(socket, notes: Notes.list(), page_title: "Notes")}
      end

      def render(assigns) do
        ~H\"\"\"
        <div class="px-4 pt-4">
          <div class="flex items-center justify-between mb-4">
            <h1 class="text-2xl font-bold text-gray-900">Notes</h1>
            <button
              phx-click="new_note"
              class="w-10 h-10 flex items-center justify-center bg-indigo-600 text-white rounded-full shadow-md text-2xl leading-none"
              aria-label="New note"
            >
              +
            </button>
          </div>

          <ul :if={@notes != []} class="space-y-2">
            <li :for={note <- @notes}>
              <div class="flex items-stretch bg-white rounded-xl shadow-sm border border-gray-100 overflow-hidden">
                <button
                  phx-click="open"
                  phx-value-id={note.id}
                  class="flex-1 text-left px-4 py-3 min-h-[72px]"
                >
                  <p class="font-semibold text-gray-900 leading-tight truncate">
                    {if note.title == "", do: "Untitled", else: note.title}
                  </p>
                  <p class="text-sm text-gray-500 mt-0.5 line-clamp-2">
                    {if note.body == "", do: "No content", else: note.body}
                  </p>
                  <p class="text-xs text-gray-400 mt-1">{format_time(note.updated_at)}</p>
                </button>
                <button
                  phx-click="delete"
                  phx-value-id={note.id}
                  data-confirm="Delete this note?"
                  class="px-4 text-gray-300 hover:text-red-400 border-l border-gray-100 text-xl"
                  aria-label="Delete"
                >
                  ×
                </button>
              </div>
            </li>
          </ul>

          <div :if={@notes == []} class="flex flex-col items-center justify-center mt-24 text-center">
            <p class="text-5xl mb-4">📝</p>
            <p class="text-gray-500 text-lg font-medium">No notes yet</p>
            <p class="text-gray-400 text-sm mt-1">Tap + to create your first note</p>
          </div>
        </div>
        \"\"\"
      end

      def handle_event("new_note", _params, socket) do
        note = Notes.create()
        {:noreply, push_navigate(socket, to: "/notes/\#{note.id}")}
      end

      def handle_event("open", %{"id" => id}, socket) do
        {:noreply, push_navigate(socket, to: "/notes/\#{id}")}
      end

      def handle_event("delete", %{"id" => id}, socket) do
        Notes.delete(id)
        {:noreply, assign(socket, notes: Notes.list())}
      end

      defp format_time(dt) do
        now = DateTime.utc_now()
        diff = DateTime.diff(now, dt, :second)

        cond do
          diff < 60 -> "Just now"
          diff < 3600 -> "\#{div(diff, 60)}m ago"
          diff < 86_400 -> "\#{div(diff, 3600)}h ago"
          true -> Calendar.strftime(dt, "%b %-d")
        end
      end
    end
    """
  end

  @doc "Generates `lib/<app>_web/live/note_editor_live.ex`."
  def note_editor_live_content(module_name, _app_name) do
    """
    defmodule #{module_name}Web.NoteEditorLive do
      use #{module_name}Web, :live_view

      alias #{module_name}.Notes

      def mount(%{"id" => id}, _session, socket) do
        case Notes.get(id) do
          nil ->
            {:ok, push_navigate(socket, to: "/")}

          note ->
            {:ok,
             assign(socket,
               note: note,
               word_count: count_words(note.body),
               saved: true,
               page_title: if(note.title == "", do: "New Note", else: note.title)
             )}
        end
      end

      def render(assigns) do
        ~H\"\"\"
        <div class="flex flex-col h-screen bg-white">
          <div class="flex items-center px-4 pt-4 pb-2 border-b border-gray-100">
            <a
              href="/"
              class="flex items-center text-indigo-600 text-sm font-medium mr-4 min-w-[44px] min-h-[44px] -ml-2 px-2 justify-center"
            >
              <svg xmlns="http://www.w3.org/2000/svg" class="h-5 w-5 mr-1" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                <path stroke-linecap="round" stroke-linejoin="round" d="M15.75 19.5 8.25 12l7.5-7.5" />
              </svg>
              Notes
            </a>
            <span class="ml-auto text-xs text-gray-400">
              {if @saved, do: "Saved", else: "Saving…"}
            </span>
          </div>

          <form phx-change="update_note" class="flex-1 flex flex-col overflow-hidden">
            <input
              type="text"
              name="title"
              value={@note.title}
              placeholder="Title"
              class="w-full px-4 pt-4 pb-2 text-2xl font-bold text-gray-900 placeholder-gray-300 border-none outline-none bg-white"
            />

            <textarea
              name="body"
              placeholder="Start writing…"
              class="flex-1 w-full px-4 py-2 text-base text-gray-800 placeholder-gray-300 border-none outline-none resize-none bg-white leading-relaxed"
            >{@note.body}</textarea>
          </form>

          <div class="px-4 py-3 border-t border-gray-100 flex items-center justify-between mb-16">
            <span class="text-xs text-gray-400">
              {@word_count} {if @word_count == 1, do: "word", else: "words"}
            </span>
            <span class="text-xs text-gray-400">
              {String.length(@note.body)} chars
            </span>
          </div>
        </div>
        \"\"\"
      end

      def handle_event("update_note", %{"title" => title, "body" => body}, socket) do
        note = Notes.update(socket.assigns.note.id, %{title: title, body: body})
        {:noreply, assign(socket,
          note: note,
          word_count: count_words(body),
          saved: true,
          page_title: if(title == "", do: "New Note", else: title)
        )}
      end

      defp count_words(""), do: 0
      defp count_words(text) do
        # Regex.compile!/1 (not ~r/...) — a sigil regex gets precompiled
        # into this beam file using a bytecode format that references
        # :re.import/1, which is missing on OTP 28.0 (the version mob's
        # bundled iOS/Android tarballs ship). Compiling at runtime
        # sidesteps that. Once you upgrade off OTP 28.0 you can switch
        # back to ~r/\\s+/.
        text |> String.split(Regex.compile!("\\s+"), trim: true) |> length()
      end
    end
    """
  end

  @doc "Generates `lib/<app>_web/live/about_live.ex`."
  def about_live_content(module_name, _app_name) do
    """
    defmodule #{module_name}Web.AboutLive do
      use #{module_name}Web, :live_view

      def mount(_params, _session, socket) do
        {:ok,
         assign(socket,
           page_title: "About",
           name: "Anonymous",
           editing_name: false,
           name_draft: "Anonymous",
           blurb: "Write something about yourself here.",
           blurb_word_count: 5
         )}
      end

      def render(assigns) do
        ~H\"\"\"
        <div class="px-4 pt-6 max-w-lg mx-auto">
          <div class="bg-white rounded-2xl shadow-sm border border-gray-100 p-6 mb-4">
            <div class="flex items-center gap-4 mb-4">
              <div class="w-16 h-16 rounded-full bg-indigo-100 flex items-center justify-center text-2xl font-bold text-indigo-600">
                {String.first(@name) |> String.upcase()}
              </div>
              <div class="flex-1 min-w-0">
                <%= if @editing_name do %>
                  <form phx-submit="save_name" class="flex gap-2">
                    <input
                      type="text"
                      name="name"
                      value={@name_draft}
                      phx-change="draft_name"
                      autofocus
                      maxlength="40"
                      class="flex-1 border border-indigo-300 rounded-lg px-3 py-1.5 text-lg font-semibold text-gray-900 outline-none focus:ring-2 focus:ring-indigo-500"
                    />
                    <button
                      type="submit"
                      class="px-3 py-1.5 bg-indigo-600 text-white rounded-lg text-sm font-medium"
                    >
                      Save
                    </button>
                  </form>
                <% else %>
                  <div class="flex items-center gap-2">
                    <p class="text-xl font-bold text-gray-900 truncate">{@name}</p>
                    <button
                      phx-click="edit_name"
                      class="text-gray-400 hover:text-indigo-500 p-1"
                      aria-label="Edit name"
                    >
                      <svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                        <path stroke-linecap="round" stroke-linejoin="round" d="m16.862 4.487 1.687-1.688a1.875 1.875 0 1 1 2.652 2.652L6.832 19.82a4.5 4.5 0 0 1-1.897 1.13l-2.685.8.8-2.685a4.5 4.5 0 0 1 1.13-1.897L16.863 4.487Zm0 0L19.5 7.125" />
                      </svg>
                    </button>
                  </div>
                  <p class="text-sm text-gray-400">Tap the pencil to edit</p>
                <% end %>
              </div>
            </div>
          </div>

          <div class="bg-white rounded-2xl shadow-sm border border-gray-100 p-5 mb-4">
            <div class="flex items-center justify-between mb-3">
              <h2 class="text-sm font-semibold text-gray-500 uppercase tracking-wide">About me</h2>
              <span class="text-xs text-gray-400">
                {@blurb_word_count} {if @blurb_word_count == 1, do: "word", else: "words"}
              </span>
            </div>
            <textarea
              name="blurb"
              phx-change="update_blurb"
              phx-debounce="200"
              placeholder="Write something about yourself…"
              rows="5"
              class="w-full text-base text-gray-700 placeholder-gray-300 border-none outline-none resize-none leading-relaxed"
            >{@blurb}</textarea>
          </div>

          <div class="bg-white rounded-2xl shadow-sm border border-gray-100 p-5">
            <h2 class="text-sm font-semibold text-gray-500 uppercase tracking-wide mb-3">App info</h2>
            <dl class="space-y-2 text-sm">
              <div class="flex justify-between">
                <dt class="text-gray-500">Framework</dt>
                <dd class="font-medium text-gray-800">Phoenix LiveView</dd>
              </div>
              <div class="flex justify-between">
                <dt class="text-gray-500">Runtime</dt>
                <dd class="font-medium text-gray-800">BEAM on device</dd>
              </div>
              <div class="flex justify-between">
                <dt class="text-gray-500">Transport</dt>
                <dd class="font-medium text-gray-800">WebSocket</dd>
              </div>
              <div class="flex justify-between">
                <dt class="text-gray-500">OTP</dt>
                <dd class="font-medium text-gray-800">{:erlang.system_info(:otp_release)}</dd>
              </div>
              <div class="flex justify-between">
                <dt class="text-gray-500">Elixir</dt>
                <dd class="font-medium text-gray-800">{System.version()}</dd>
              </div>
              <div class="flex justify-between">
                <dt class="text-gray-500">Notes stored</dt>
                <dd class="font-medium text-gray-800">{#{module_name}.Notes.list() |> length()}</dd>
              </div>
            </dl>
          </div>
        </div>
        \"\"\"
      end

      def handle_event("edit_name", _params, socket) do
        {:noreply, assign(socket, editing_name: true, name_draft: socket.assigns.name)}
      end

      def handle_event("draft_name", %{"name" => name}, socket) do
        {:noreply, assign(socket, name_draft: name)}
      end

      def handle_event("save_name", %{"name" => name}, socket) do
        name = if String.trim(name) == "", do: "Anonymous", else: String.trim(name)
        {:noreply, assign(socket, name: name, editing_name: false)}
      end

      def handle_event("update_blurb", %{"blurb" => blurb}, socket) do
        # See note in NoteEditorLive.count_words about Regex.compile!/1
        # vs ~r/.../ — OTP 28.0 sigil-regex precompile bug.
        count = blurb |> String.split(Regex.compile!("\\s+"), trim: true) |> length()
        {:noreply, assign(socket, blurb: blurb, blurb_word_count: count)}
      end
    end
    """
  end

  # liveview_build_sh_content/2 was removed in Phase 2 iter 13b. The
  # crypto shim, ssl beam copy, Phoenix asset build, and BEAM glob copy
  # all live in mob_dev's NativeBuild now (gated on liveview_project?/0).

  @doc """
  Generates the Erlang bootstrap for a LiveView project.

  Calls `ModuleName.MobApp.start()` instead of `ModuleName.App.start()`.
  """
  def erlang_entry_content(module_name, app_name) do
    """
    %% #{app_name}.erl — BEAM bootstrap for #{module_name} (LiveView mode).
    %% Called by the iOS/Android native launcher via -eval '#{app_name}:start().'.
    %% Starts the OTP ecosystem, then starts Phoenix + MobScreen via MobApp.
    -module(#{app_name}).
    -export([start/0]).

    start() ->
        step(1, fun() -> application:start(compiler) end),
        step(2, fun() -> application:start(elixir)   end),
        step(3, fun() -> application:start(logger)   end),
        step(4, fun() -> mob_nif:platform()          end),
        step(5, fun() -> 'Elixir.#{module_name}.MobApp':start() end),
        timer:sleep(infinity).

    step(N, Fun) ->
        mob_nif:log("step " ++ integer_to_list(N) ++ " starting"),
        Result = (catch Fun()),
        mob_nif:log("step " ++ integer_to_list(N) ++ " => " ++
                    lists:flatten(io_lib:format("~p", [Result]))).
    """
  end

  # ── Private ───────────────────────────────────────────────────────────────────

  # Insert `hooks: {MobHook}` before the closing `})` of the LiveSocket call.
  # Works by tracking brace depth line by line — avoids regex fights with nested braces.
  defp insert_hooks_before_closing(content) do
    lines = String.split(content, "\n")

    {result_lines, _} =
      Enum.reduce(lines, {[], :before}, fn line, {acc, state} ->
        reduce_line(line, acc, state)
      end)

    Enum.join(result_lines, "\n")
  end

  defp reduce_line(line, acc, :before) do
    if String.contains?(line, "new LiveSocket(") do
      depth = count_brace_depth(line)

      if depth <= 0 do
        patched =
          Regex.replace(Regex.compile!("\\)\\s*$"), line, ", {hooks: {MobHook}})", global: false)

        {acc ++ [patched], :done}
      else
        {acc ++ [line], {:in_call, depth}}
      end
    else
      {acc ++ [line], :before}
    end
  end

  defp reduce_line(line, acc, {:in_call, depth}) do
    new_depth = depth + count_brace_depth(line)
    trimmed = String.trim(line)

    if new_depth <= 0 and (trimmed == "})" or String.starts_with?(trimmed, "})")) do
      {insert_hooks_line(acc, line), :done}
    else
      {acc ++ [line], {:in_call, new_depth}}
    end
  end

  defp reduce_line(line, acc, :done), do: {acc ++ [line], :done}

  defp insert_hooks_line(acc, closing_line) do
    last_acc = List.last(acc)
    last_trimmed = if last_acc, do: String.trim_trailing(last_acc), else: ""

    acc_with_comma =
      if String.ends_with?(last_trimmed, ",") do
        acc
      else
        List.update_at(acc, -1, fn l -> String.trim_trailing(l) <> "," end)
      end

    acc_with_comma ++ ["  hooks: {MobHook}", closing_line]
  end

  # Returns the net brace depth change for a line (opens minus closes).
  defp count_brace_depth(line) do
    opens = line |> :binary.matches("{") |> length()
    closes = line |> :binary.matches("}") |> length()
    opens - closes
  end

  defp insert_hook_definition(content) do
    lines = String.split(content, "\n")

    last_import_idx =
      lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _} -> String.starts_with?(String.trim(line), "import ") end)
      |> Enum.map(fn {_, idx} -> idx end)
      |> List.last()

    insert_at = (last_import_idx || -1) + 1
    hook_lines = String.split(@mob_hook_js, "\n")

    (Enum.take(lines, insert_at) ++ [""] ++ hook_lines ++ Enum.drop(lines, insert_at))
    |> Enum.join("\n")
  end

  defp register_hook_in_live_socket(content) do
    cond do
      String.contains?(content, "hooks: {}") ->
        String.replace(content, "hooks: {}", "hooks: {MobHook}")

      Regex.match?(Regex.compile!("hooks:\\s*\\{"), content) ->
        # hooks key already exists — prepend MobHook to it
        Regex.replace(
          Regex.compile!("(hooks:\\s*\\{)"),
          content,
          "\\1MobHook, ",
          global: false
        )

      true ->
        # No hooks key. Insert `hooks: {MobHook}` into the LiveSocket options.
        #
        # Strategy: process line by line. Once we see `new LiveSocket(`, track
        # nesting depth. When we find the line that closes the options object
        # (depth goes to 0 with `})`), insert `hooks: {MobHook}` before it.
        #
        # This handles both single-line and multiline LiveSocket calls correctly
        # without fighting nested-brace regex limitations.
        insert_hooks_before_closing(content)
    end
  end
end
