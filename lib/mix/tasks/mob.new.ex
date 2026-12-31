defmodule Mix.Tasks.Mob.New do
  use Mix.Task

  @shortdoc "Create a new Mob mobile app project"

  @moduledoc """
  Creates a new Mob project with Android and iOS boilerplate.

      mix mob.new APP_NAME [--liveview] [--python] [--blank] [--deliver] [--ios | --android] [--no-install] [--dest DIR] [--local]

  ## Platform selection

  By default the generator emits boilerplate for both Android and iOS. Pass
  one of the platform flags to scope it to a single platform:

      mix mob.new my_app --ios        # iOS only — no android/ directory generated
      mix mob.new my_app --android    # Android only — no ios/ directory generated
      mix mob.new my_app              # both (default)

  `--no-ios` and `--no-android` are equivalent inverse forms (kept for
  back-compat). `mix mob.install`, `mix mob.deploy`, and `mix mob.doctor`
  detect the project's platform set from on-disk layout, so a single-platform
  project skips the absent platform's setup automatically.

  ## Bundle ID

  The app's bundle ID (iOS `CFBundleIdentifier`, Android `applicationId` and
  Kotlin package) is `PREFIX.APP_NAME`. The prefix is `com.example` unless the
  `MOB_BUNDLE_PREFIX` environment variable sets your own reverse-DNS prefix:

      MOB_BUNDLE_PREFIX=com.acme mix mob.new myapp   # bundle ID com.acme.myapp

  Apple rejects `com.example.*` IDs and IDs with underscores, so an app you
  publish on iOS needs a real prefix and, for a name like `my_app`, an iOS ID
  without the underscore. For that, set `ios_bundle_id` in `mob.exs`: mob_dev
  stamps it into the iOS build and Android keeps the generated ID. See
  "1.1 Pick a real bundle ID" in mob_dev's "Publishing to TestFlight" guide.

  The generator writes the ID into `ios/Info.plist`, `android/app/build.gradle`,
  `AndroidManifest.xml`, and the package declaration and directory of every
  generated Kotlin file. Setting `MOB_BUNDLE_PREFIX` afterwards doesn't rewrite
  them, so pick the prefix before you generate.

  ## Options

    * `--liveview`     — generate a Phoenix LiveView app wrapped in a Mob WebView.
                         Calls `mix phx.new` to scaffold a Phoenix project, then
                         adds the Mob native boilerplate and LiveView bridge patches
                         (MobHook in app.js, mob-bridge element in root.html.heex,
                         MobScreen, mob.exs with liveview_port). Requires
                         `phx_new` archive to be installed (`mix archive.install hex phx_new`).
    * `--ios`          — generate iOS boilerplate only (skip android/)
    * `--android`      — generate Android boilerplate only (skip ios/)
    * `--no-ios`       — alias for `--android` (skip iOS boilerplate)
    * `--no-android`   — alias for `--ios` (skip Android boilerplate)
    * `--python`       — pre-configure embedded CPython via Pythonx (iOS only).
                         Adds `:pythonx` to deps, generates a
                         `<App>.PythonPaths` detection module, and gates
                         `:pythonx, :uv_init` in `config.exs` on
                         `MOB_TARGET=ios`. Mirrors `mix mob.enable pythonx`
                         post-scaffold. Bundle size ~70 MB; iOS only —
                         Android Python is intentionally out of scope. See
                         the `Embedded CPython` guide in mob_dev's docs.
    * `--blank`        — minimal native app: just `app.ex`, `home_screen.ex`,
                         and `repo.ex`. Skips the demo/sample screens (text,
                         dice, audio, webview, storage, list) and the showcase
                         plugins (`mob_camera`/`mob_location`/`mob_biometric`/
                         `mob_mishka`/`mob_themes`), leaving `config :mob, :plugins, []`. The
                         home screen still auto-lists any plugins you add later.
                         Ignored in `--liveview` mode (which has no native demo
                         screens to begin with).
    * `--deliver`      — wire the app for mob_deliver: signed OTA updates and
                         just-in-time screen delivery. Adds the `:mob_deliver`
                         dep (plus `:mob_deliver_server`, dev-only, for
                         `mix mob_deliver.publish`), activates the plugin in
                         `mob.exs`, boots through `MobDeliver.root_screen/1`,
                         generates an Ed25519 signing key
                         (`mob_deliver_signing.key`, mode 0600, gitignored)
                         with its public half in `config/config.exs`, and an
                         example expansion screen in `mobile/APP_NAME/`.
                         `mobile/` is never compiled into the app binary.
                         Native projects only — rejected with `--liveview`.
    * `--no-install`   — skip running `mix deps.get` after generation
    * `--dest DIR`     — create project in DIR (default: current directory)
    * `--local`        — use `path:` deps pointing to local mob/mob_dev repos
                         instead of hex version constraints, AND render from
                         the local mob_new checkout's templates (not the
                         installed archive's, which can be stale relative to
                         master). **For Mob framework contributors only** —
                         not intended for app developers.

                         Mob paths resolved from `MOB_DIR` / `MOB_DEV_DIR`
                         env vars, falling back to `./mob` / `./mob_dev`,
                         then `../mob` / `../mob_dev`. mob_new template path
                         resolved from `MOB_NEW_DIR`, falling back to
                         `$HOME/code/mob_new`. Writes the local `mob_dir` to
                         a gitignored `mob.local.exs` (imported by the
                         committed `mob.exs`) so `mix mob.install` skips
                         path configuration prompts. With `--deliver`,
                         mob_deliver / mob_deliver_server resolve the same
                         way from `MOB_DELIVER_DIR` / `MOB_DELIVER_SERVER_DIR`.

                         If the local mob_new checkout can't be found, falls
                         back to the installed archive's templates and notes
                         it in the build output.

  ## What gets generated (native mode, default)

      APP_NAME/
        mix.exs
        AGENTS.md                # where Mob's docs are + app rules, for coding agents
        CLAUDE.md                # one-line pointer to AGENTS.md
        lib/APP_NAME/app.ex
        lib/APP_NAME/home_screen.ex
        android/
          settings.gradle
          build.gradle
          app/
            build.gradle
            src/main/
              AndroidManifest.xml
              java/com/example/APP_NAME/MainActivity.kt
              java/com/example/APP_NAME/MobBridge.kt
              java/com/example/APP_NAME/MobImageColor.kt
              java/com/example/APP_NAME/MobJson.kt
              java/com/example/APP_NAME/MobMediaStoreSave.kt
              java/com/example/APP_NAME/MobNode.kt
              java/com/example/APP_NAME/MobPermissionQueue.kt
              java/com/example/APP_NAME/MobTextSync.kt
              java/com/example/APP_NAME/MobTwoFingerGesture.kt
          gradle.properties
        ios/
          beam_main.m
          Info.plist

  ## What gets generated (--liveview mode)

  Everything `mix phx.new APP_NAME --no-install` generates, plus:

      APP_NAME/
        lib/APP_NAME/mob_screen.ex      # Mob.Screen wrapping the Phoenix WebView
        mob.exs                          # Mob project config (commit it); on-device Phoenix port defaults to a per-app hash in 4200..4999
        CLAUDE.md                        # one-line pointer to AGENTS.md
        android/                         # same Android boilerplate as native mode
        ios/                             # same iOS boilerplate as native mode

  Patches applied to the Phoenix project:
    - `assets/js/app.js`                — MobHook definition + registration
    - `lib/APP_NAME_web/.../root.html.heex` — mob-bridge hidden div
    - `lib/APP_NAME/application.ex`     — Mob.App child in supervision tree
    - `mix.exs`                          — mob / mob_dev deps added
    - `AGENTS.md`                        — Mob docs pointers + rules prepended to Phoenix's guidelines

  After generation, run:

      cd APP_NAME
      mix mob.install    # first-run setup: local paths, OTP runtime

  The generated project ships the Mob logo as its launcher icon on both
  platforms. To replace it, add `{:image, "~> 0.54"}` to the deps and run
  `mix mob.icon --source logo.png`.

  """

  # NOTE: do NOT add `no_ios:`/`no_android:` boolean switches here. OptionParser
  # auto-derives the `--no-<flag>` form of every boolean switch, so `--no-ios`
  # already parses as `ios: false` (the negation of the `ios:` switch) and
  # `--no-android` as `android: false`. Declaring separate `no_ios:`/`no_android:`
  # switches makes those `--no-*` forms route to the negation of `ios:`/`android:`
  # instead, leaving the dedicated switches permanently unset — which silently
  # broke platform skipping. See `resolve_platforms/1`.
  @switches [
    no_install: :boolean,
    ios: :boolean,
    android: :boolean,
    dest: :string,
    local: :boolean,
    liveview: :boolean,
    python: :boolean,
    blank: :boolean,
    deliver: :boolean
  ]

  @impl Mix.Task
  def run(argv) do
    {opts, args, _} = OptionParser.parse(argv, strict: @switches)
    app_name = parse_app_name!(args)
    {dest_dir, liveview, gen_opts} = parse_gen_opts(opts)
    project_dir = Path.join(Path.expand(dest_dir), app_name)

    log_flags(gen_opts, liveview)
    Mix.shell().info([:green, "* creating ", :reset, project_dir])

    case generate(app_name, dest_dir, liveview, gen_opts) do
      {:error, reason} -> Mix.raise(reason)
      {:ok, project_dir} -> post_generate(project_dir, app_name, liveview, gen_opts, opts)
    end
  end

  defp parse_app_name!([name | _]), do: validate_app_name!(name)
  defp parse_app_name!([]), do: Mix.raise("Usage: mix mob.new APP_NAME")

  defp validate_app_name!(name) do
    unless valid_app_name?(name) do
      Mix.raise("App name must be lowercase letters, digits, and underscores only (e.g. my_app).")
    end

    name
  end

  defp parse_gen_opts(opts) do
    dest_dir = opts[:dest] || "."
    liveview = opts[:liveview] || false
    deliver = opts[:deliver] || false

    if liveview and deliver do
      Mix.raise("--deliver is for native Mob projects; it cannot be combined with --liveview.")
    end

    {no_ios, no_android} = resolve_platforms!(opts)

    gen_opts = [
      local: opts[:local] || false,
      no_ios: no_ios,
      no_android: no_android,
      python: opts[:python] || false,
      blank: opts[:blank] || false,
      deliver: deliver
    ]

    {dest_dir, liveview, gen_opts}
  end

  defp resolve_platforms!(opts) do
    case resolve_platforms(opts) do
      {:ok, result} ->
        result

      {:error, msg} ->
        Mix.raise(msg)
    end
  end

  @doc """
  Resolves the platform-selection flags into `{:ok, {no_ios?, no_android?}}`
  or `{:error, message}`.

  Only `ios:`/`android:` switches exist (see `@switches`). OptionParser maps:

    * `--ios`        → `ios: true`        → iOS only (skip android)
    * `--android`    → `android: true`    → Android only (skip ios)
    * `--no-ios`     → `ios: false`       → skip iOS (keep android)
    * `--no-android` → `android: false`   → skip Android (keep ios)

  Positive flags (`--ios`/`--android`) are "this platform only"; negative
  flags (`--no-ios`/`--no-android`) drop the named platform. Passing flags
  that exclude both platforms is an error. Public for testing.
  """
  @spec resolve_platforms(keyword()) ::
          {:ok, {boolean(), boolean()}} | {:error, String.t()}
  def resolve_platforms(opts) do
    # `--ios` ⇒ iOS only ⇒ no android. `--no-android` ⇒ android: false ⇒ no android.
    no_android? = opts[:ios] == true or opts[:android] == false
    # `--android` ⇒ Android only ⇒ no ios. `--no-ios` ⇒ ios: false ⇒ no ios.
    no_ios? = opts[:android] == true or opts[:ios] == false

    if no_ios? and no_android? do
      {:error,
       "Cannot exclude both platforms. Pass at most one of --ios, --android, --no-ios, --no-android."}
    else
      {:ok, {no_ios?, no_android?}}
    end
  end

  defp log_flags(gen_opts, liveview) do
    if gen_opts[:local] do
      Mix.shell().info([
        :yellow,
        "* local mode: path: deps for mob/mob_dev + templates from local mob_new checkout",
        :reset
      ])
    end

    if gen_opts[:no_ios] do
      Mix.shell().info([:yellow, "* iOS skipped — Android-only project", :reset])
    end

    if gen_opts[:no_android] do
      Mix.shell().info([:yellow, "* Android skipped — iOS-only project", :reset])
    end

    if liveview do
      Mix.shell().info([
        :cyan,
        "* --liveview: generating Phoenix LiveView app with Mob bridge",
        :reset
      ])
    end

    if gen_opts[:python] do
      Mix.shell().info([
        :cyan,
        "* --python: enabling embedded CPython (iOS only). See python_embedding guide.",
        :reset
      ])
    end

    if gen_opts[:blank] do
      Mix.shell().info([
        :cyan,
        "* --blank: minimal app (no demo screens or showcase plugins)",
        :reset
      ])
    end

    if gen_opts[:deliver] do
      Mix.shell().info([
        :cyan,
        "* --deliver: mob_deliver OTA + just-in-time screens (mobile/ is never bundled)",
        :reset
      ])
    end
  end

  defp generate(app_name, dest_dir, true = _liveview, gen_opts) do
    MobNew.ProjectGenerator.liveview_generate(app_name, dest_dir, gen_opts)
  end

  defp generate(app_name, dest_dir, false = _liveview, gen_opts) do
    MobNew.ProjectGenerator.generate(app_name, dest_dir, gen_opts)
  end

  defp post_generate(project_dir, app_name, liveview, gen_opts, opts) do
    unless liveview, do: print_created_files(project_dir, app_name, gen_opts)
    unless opts[:no_install], do: fetch_deps(project_dir)

    if liveview do
      print_liveview_next_steps(app_name, opts[:no_install])
    else
      print_next_steps(app_name, opts[:no_install], gen_opts)
    end

    # Best-effort "newer mob.new available?" hint (phx.new style). Never fatal,
    # capped by a short timeout — the project is fully generated by this point.
    MobNew.VersionCheck.print_notice()
  end

  # ── private ──────────────────────────────────────────────────────────────────

  defp fetch_deps(project_dir) do
    Mix.shell().info("")
    Mix.shell().info("Fetching dependencies...")
    mix = System.find_executable("mix")
    abs_dir = Path.expand(project_dir)

    case System.cmd(mix, ["deps.get"], cd: abs_dir, into: IO.stream()) do
      {_, 0} ->
        :ok

      {_, _} ->
        Mix.shell().info([
          :yellow,
          "* deps.get failed — run it manually inside #{project_dir}",
          :reset
        ])
    end
  end

  defp print_created_files(project_dir, app_name, gen_opts) do
    no_ios = gen_opts[:no_ios] || false
    no_android = gen_opts[:no_android] || false

    common = [
      "mix.exs",
      "AGENTS.md",
      "CLAUDE.md",
      "lib/#{app_name}/app.ex",
      "lib/#{app_name}/home_screen.ex"
    ]

    deliver_files =
      if gen_opts[:deliver],
        do: ["mobile/#{app_name}/welcome_screen.ex", MobNew.ProjectGenerator.deliver_key_file()],
        else: []

    # Same package directory the generator writes to (bundle prefix + app name).
    java_dir =
      "android/app/src/main/java/" <>
        String.replace("#{MobNew.ProjectGenerator.bundle_prefix()}.#{app_name}", ".", "/")

    android_files =
      if no_android,
        do: [],
        else: [
          "android/settings.gradle",
          "android/build.gradle",
          "android/app/build.gradle",
          "android/app/src/main/AndroidManifest.xml",
          "#{java_dir}/MainActivity.kt",
          "#{java_dir}/MobBridge.kt",
          "#{java_dir}/MobImageColor.kt",
          "#{java_dir}/MobJson.kt",
          "#{java_dir}/MobMediaStoreSave.kt",
          "#{java_dir}/MobNode.kt",
          "#{java_dir}/MobPermissionQueue.kt",
          "#{java_dir}/MobTextSync.kt",
          "#{java_dir}/MobTwoFingerGesture.kt",
          "android/gradle.properties"
        ]

    ios_files = if no_ios, do: [], else: ["ios/beam_main.m", "ios/Info.plist"]

    Enum.each(common ++ deliver_files ++ android_files ++ ios_files, fn f ->
      Mix.shell().info([:green, "* creating ", :reset, Path.join(project_dir, f)])
    end)
  end

  @docs_hint "Docs: AGENTS.md says where Mob's docs are (for you and your coding agent);\n" <>
               "the index is https://hexdocs.pm/mob/llms.txt"

  defp print_next_steps(app_name, no_install, gen_opts) do
    install_hint =
      if no_install,
        do: "\n    mix deps.get",
        else: ""

    {paths_hint, binaries_hint} = platform_specific_hints(gen_opts)
    provision_hint = ios_provision_hint(gen_opts)

    Mix.shell().info("""

    Your Mob app #{app_name} is ready!

        cd #{app_name}#{install_hint}
        mix mob.install                # first-run setup: local paths, OTP runtime
    #{provision_hint}
    Machine-specific overrides (e.g. a custom mob_dir) go in mob.local.exs
    (gitignored), not mob.exs, which is project config to commit.#{paths_hint}

    First deploy — build native binaries (#{binaries_hint}), install on device,
    and push BEAMs:

        mix mob.deploy --native        # first time, or after native code changes

    Day-to-day development — just push changed BEAMs, no native rebuild needed:

        mix mob.deploy                 # fast push + restart
        mix mob.watch                  # auto-push on file save

    #{@docs_hint}
    """)

    if gen_opts[:deliver], do: print_deliver_next_steps(app_name)
  end

  defp print_deliver_next_steps(app_name) do
    bundle_id = "#{MobNew.ProjectGenerator.bundle_prefix()}.#{app_name}"
    key_file = MobNew.ProjectGenerator.deliver_key_file()
    out = MobNew.ProjectGenerator.deliver_publish_dir()

    Mix.shell().info("""
    mob_deliver — signed OTA updates + just-in-time screens:

      * mobile/ holds expansion screens. It is never compiled into the app
        binary; the installed app fetches each one the first time it's opened.
        Screens in lib/#{app_name}/ ship in the binary as usual.
      * #{key_file} is the publish signing key (mode 0600, gitignored).
        Keep it out of version control; store it as a CI secret. Its public
        half is already in config/config.exs as :trusted_publish_key.
      * Point `endpoint:` in config/config.exs at your server, then publish:

        mix mob_deliver.publish --app #{bundle_id} --key-file #{key_file} --out #{out}

      * Serve #{out}/ with MobDeliverServer.Plug, e.g. in a Phoenix router:

        forward "/deliver", MobDeliverServer.Plug,
          storage: {MobDeliverServer.Storage.FS, root: "#{out}"}
    """)
  end

  # Returns a `mix mob.provision` callout when the project includes iOS, or
  # an empty string otherwise. Required as a one-time setup step before
  # `mix mob.deploy --native` can install to a physical iPhone (registers
  # the bundle ID with Apple and downloads a development provisioning
  # profile). Skipped for sim-only flows since simctl install doesn't sign.
  defp ios_provision_hint(gen_opts) do
    if gen_opts[:no_ios] do
      ""
    else
      """

          mix mob.provision              # iOS only, one-time: register bundle ID
                                         # + download provisioning profile (skip if
                                         # you're only running on the simulator)
      """
    end
  end

  defp platform_specific_hints(gen_opts) do
    no_ios = gen_opts[:no_ios] || false
    no_android = gen_opts[:no_android] || false

    case {no_android, no_ios} do
      # iOS only — no Android SDK path needed
      {true, false} -> {"", "iOS app"}
      # Android only
      {false, true} -> {"\nEdit android/local.properties with your local paths.", "APK"}
      # Both
      _ -> {"\nEdit android/local.properties with your local paths.", "APK + iOS app"}
    end
  end

  defp print_liveview_next_steps(app_name, no_install) do
    install_hint =
      if no_install,
        do: "\n    mix deps.get",
        else: ""

    Mix.shell().info("""

    Your Mob LiveView app #{app_name} is ready!

    Next steps:

    1. Commit mob.exs (project config). Put machine-specific overrides
       (e.g. a custom mob_dir) in mob.local.exs, which is gitignored.
    2. Edit android/local.properties with your Android SDK path.
    3. Run first-time setup:

        cd #{app_name}#{install_hint}
        mix mob.install                # first-run setup: local paths, OTP runtime

    4. Configure your database in config/dev.exs and run:

        mix ecto.create && mix ecto.migrate

    5. Run the Phoenix server once to download JS/CSS dependencies and compile
       assets. This is required before deploying — skipping it will result in
       missing assets on device:

        mix phx.server

       Open http://localhost:4000 in your browser to confirm it loads, then
       stop the server (Ctrl-C).

    6. iOS only — if you're targeting a physical iPhone, register the bundle
       ID with Apple and download a provisioning profile (one-time setup;
       skip for the simulator):

        mix mob.provision

    7. Deploy to device (first time — builds native APK/iOS app):

        mix mob.deploy --native

    The Mob WebView will load your Phoenix app at
    http://127.0.0.1:<liveview_port>/, where liveview_port defaults to a
    per-app hash in 4200..4999 (avoids collisions when multiple Mob LV
    apps run on the same device). Override in mob.exs with
    `config :mob, liveview_port: <port>`. Verify `window.mob.send` in
    browser devtools routes through `pushEvent` (not `postMessage`) to
    confirm the LiveView bridge is active.

    Day-to-day development:

        mix mob.deploy                 # fast push + restart
        mix mob.watch                  # auto-push on file save

    #{@docs_hint}
    """)
  end

  defp valid_app_name?(name) do
    case name do
      <<first, rest::binary>> when first in ?a..?z ->
        rest
        |> :binary.bin_to_list()
        |> Enum.all?(fn c -> c in ?a..?z or c in ?0..?9 or c == ?_ end)

      _ ->
        false
    end
  end
end
