defmodule MobNew.ProjectGenerator do
  @moduledoc """
  Generates a new Mob project from EEx templates in `priv/templates/mob.new/`.

  ## Naming conventions

  Given `app_name = "my_cool_app"` and the default bundle prefix:
    - `module_name`  → `"MyCoolApp"`
    - `display_name` → `"MyCoolApp"`
    - `bundle_id`    → `"com.example.my_cool_app"`
    - `java_package` → `"com.example.my_cool_app"`
    - `lib_name`     → `"mycoolapp"` (no underscores, for `System.loadLibrary`)
    - `java_path`    → `"com/example/my_cool_app"` (for directory structure)

  ## Bundle prefix

  The reverse-DNS prefix for the bundle ID defaults to `com.example`, the
  universal "must change before shipping" placeholder. Override at generation
  time with the `MOB_BUNDLE_PREFIX` env var:

      MOB_BUNDLE_PREFIX=net.acme mix mob.new mycoolapp
      # → bundle_id = "net.acme.mycoolapp"

  Apple rejects bundle IDs with underscores, so a snake_case app needs a
  separate iOS ID; see the "Bundle ID" section of `Mix.Tasks.Mob.New`.

  We deliberately do **not** use `com.mob` — that's our reverse-DNS namespace,
  and Apple/Google enforce ownership at submission time, so a project that
  ships with `com.mob.*` would have to be renamed before reaching either store.
  """

  # Compile-time source path: tracked by @external_resource and valid when built as a Mix archive.
  # credo:disable-for-next-line ExSlop.Check.Warning.PathExpandPriv
  @zig_version_path Path.expand("../../priv/zig-version", __DIR__)
  @external_resource @zig_version_path
  @required_zig_version @zig_version_path |> File.read!() |> String.trim()

  # Where the generated docs tell `mix mob_deliver.publish` to write. NOT under
  # priv/: mob_dev copies the app's whole priv/ into the native bundle, which
  # would ship the published mobile/ BEAMs inside the binary.
  @deliver_publish_dir "mob_deliver_publish"
  @deliver_key_file "mob_deliver_signing.key"

  # Template + static roots. Default to the installed archive's priv dir
  # (the loaded mob_new code's :code.priv_dir/1). When the caller asks for
  # local-override behaviour AND a usable mob_new checkout is reachable,
  # use that checkout's priv instead — so `mix mob.new --local` picks up
  # template fixes that haven't been republished to the archive yet.
  #
  # Mob_new's archive install pattern means the templates baked into the
  # archive get stale the moment someone commits a template fix in the
  # repo. `--local` was originally documented as "use path: deps for
  # mob/mob_dev" only, but users (rightly) expected it to also pick up
  # local template fixes — same mental model as `--local` everywhere
  # else in the Mix ecosystem.
  defp templates_root(opts), do: priv_root(opts) |> Path.join("templates/mob.new")
  defp static_root(opts), do: priv_root(opts) |> Path.join("static/mob.new")

  defp priv_root(opts) do
    case local_mob_new_priv(opts) do
      nil -> :code.priv_dir(:mob_new) |> to_string()
      dir -> dir
    end
  end

  # Returns the priv path of a local mob_new checkout when:
  #   1. `opts[:local]` is truthy (user opted in), AND
  #   2. an override path is reachable: `$MOB_NEW_DIR` env var or
  #      `$HOME/code/mob_new` as the fallback location, AND
  #   3. that path actually contains `priv/templates/mob.new/`, AND
  #   4. that checkout is the version of the running generator (its mix.exs
  #      says so, or it has none). Templates read the assigns their own
  #      version's `assigns/2` sets; an older archive rendering a newer
  #      checkout's templates fails on the first assign it doesn't set
  #      (MOB-465), so a mismatched checkout is skipped (noted once by
  #      log_local_priv_once/2).
  # Otherwise returns nil (caller falls back to :code.priv_dir/1).
  #
  # Public for testing — same pattern as other "decide which fixture to
  # use" helpers we expose so tests can stub the env independently of the
  # filesystem.
  @doc false
  @spec local_mob_new_priv(keyword()) :: String.t() | nil
  def local_mob_new_priv(opts) do
    case local_checkout(opts) do
      {:ok, priv} -> priv
      _ -> nil
    end
  end

  # The first candidate with templates is the checkout `--local` means; a
  # version mismatch there falls back to the bundled templates, never on to
  # the next candidate.
  defp local_checkout(opts) do
    if Keyword.get(opts, :local, false) do
      [System.get_env("MOB_NEW_DIR"), Path.expand("~/code/mob_new")]
      |> Enum.reject(&is_nil/1)
      |> Enum.find(&File.dir?(Path.join(&1, "priv/templates/mob.new")))
      |> checkout_status()
    end
  end

  defp checkout_status(nil), do: nil

  defp checkout_status(dir) do
    with {:ok, mix_exs} <- File.read(Path.join(dir, "mix.exs")),
         [_, version] <- Regex.run(~r/^\s*version:\s*"([^"]+)"/m, mix_exs),
         false <- version == MobNew.VersionCheck.current_version() do
      {:skipped, dir, version}
    else
      _ -> {:ok, Path.join(dir, "priv")}
    end
  end

  # Reverse-DNS prefix for the generated bundle id. Honors MOB_BUNDLE_PREFIX
  # (typical value: "com.acme" or "net.you"); defaults to "com.example", the
  # universal "must change before shipping" placeholder. Never defaults to
  # "com.mob" — Apple and Google enforce reverse-DNS ownership at App Store
  # / Play Store submission, so apps generated with our namespace would have
  # to be renamed before reaching either store. Trimmed before the empty
  # check, so a whitespace-only value counts as unset rather than giving the
  # bundle id `.my_app` (MOB-640). Mirrors `MobDev.Config.bundle_prefix/0`.
  @spec bundle_prefix() :: String.t()
  def bundle_prefix do
    case "MOB_BUNDLE_PREFIX" |> System.get_env("") |> String.trim() do
      "" -> "com.example"
      prefix -> prefix
    end
  end

  @doc """
  Returns the EEx template assigns map for `app_name`.

  Options:
  - `:local` — when `true`, generates `path:` deps pointing to local mob/mob_dev
    repos instead of hex version constraints. Paths are resolved from the
    `MOB_DIR` and `MOB_DEV_DIR` environment variables, falling back to
    `../mob` and `../mob_dev` relative to the generated project location.
  - `:deliver` — wires the app for mob_deliver (signed OTA + just-in-time
    screen delivery). Under `:local` its deps resolve from `MOB_DELIVER_DIR` /
    `MOB_DELIVER_SERVER_DIR` the same way. `deliver_public_key` stays `nil`
    here: `generate/3` fills it with the keypair it writes to disk.
  """
  @spec assigns(String.t(), keyword()) :: map()
  def assigns(app_name, opts \\ []) do
    module_name = Macro.camelize(app_name)
    display_name = module_name
    bundle_prefix = bundle_prefix()
    bundle_id = "#{bundle_prefix}.#{app_name}"
    java_package = bundle_id
    lib_name = String.replace(app_name, "_", "")
    java_path = String.replace(bundle_id, ".", "/")

    # JNI method name segment: dots→underscores, then underscores→_1
    # e.g. "com.mob.test_app" → "com_mob_test_1app"
    jni_package =
      java_package
      |> String.replace("_", "_1")
      |> String.replace(".", "_")

    {mob_dep, mob_dev_dep, mob_mishka_dep, mob_local_dir} = resolve_deps(opts)

    blank = Keyword.get(opts, :blank, false)
    deliver = Keyword.get(opts, :deliver, false)
    {mob_deliver_dep, mob_deliver_server_dep} = resolve_deliver_deps(opts)

    %{
      app_name: app_name,
      module_name: module_name,
      display_name: display_name,
      bundle_id: bundle_id,
      java_package: java_package,
      jni_package: jni_package,
      lib_name: lib_name,
      java_path: java_path,
      mob_dep: mob_dep,
      mob_dev_dep: mob_dev_dep,
      mob_mishka_dep: mob_mishka_dep,
      mob_local_dir: mob_local_dir,
      ndk_version: MobNew.NdkVersion.recommended(),
      python: Keyword.get(opts, :python, false),
      blank: blank,
      liveview: Keyword.get(opts, :liveview, false),
      mob_plugins: mob_plugins(blank, deliver),
      unsafe_plugins: unsafe_plugins(blank, mob_mishka_dep, deliver and opts[:local] == true),
      deliver: deliver,
      deliver_public_key: nil,
      deliver_publish_dir: @deliver_publish_dir,
      deliver_key_file: @deliver_key_file,
      mob_deliver_dep: mob_deliver_dep,
      mob_deliver_server_dep: mob_deliver_server_dep
    }
  end

  # Plugins `mob.exs` activates: the showcase trio and mob_mishka unless
  # `--blank`, plus mob_deliver under `--deliver`. mob_mishka must be
  # activated, not just a dep: its manifest's on_start
  # (`MobMishka.register_all/0`) registers the `<Mishka…>` composites and
  # applies `config :mob_mishka, :override_namespace`, and only activated
  # plugins' lifecycles run.
  defp mob_plugins(blank, deliver) do
    showcase =
      if blank, do: [], else: [:mob_camera, :mob_location, :mob_biometric, :mob_mishka]

    if deliver, do: showcase ++ [:mob_deliver], else: showcase
  end

  # Activated plugins that resolve to an unsigned path checkout under
  # `--local` (release CI signs only the Hex packages), so mob.exs must
  # acknowledge them for the trust gate to let the build through.
  defp unsafe_plugins(blank, mob_mishka_dep, deliver_local) do
    mishka = if not blank and path_dep?(mob_mishka_dep), do: [:mob_mishka], else: []
    if deliver_local, do: mishka ++ [:mob_deliver], else: mishka
  end

  defp path_dep?(dep), do: dep =~ ~r/\bpath:/

  @doc """
  Generates a new project at `dest_dir/<app_name>` from the bundled templates.

  Returns `{:ok, project_dir}` or `{:error, reason}`.
  """
  @spec generate(String.t(), String.t(), keyword()) :: {:ok, String.t()} | {:error, term()}
  def generate(app_name, dest_dir \\ ".", opts \\ []) do
    project_dir = Path.join(dest_dir, app_name)

    if File.exists?(project_dir) do
      {:error, "Directory already exists: #{project_dir}"}
    else
      File.mkdir_p!(project_dir)
      {a, deliver_seed} = with_deliver_key(assigns(app_name, opts))
      render_templates(a, project_dir, opts)
      copy_static(project_dir, opts)
      write_dotfiles(project_dir, opts)
      if deliver_seed, do: write_deliver_files(project_dir, deliver_seed)
      write_mob_local_exs(project_dir, a.mob_local_dir)
      if Keyword.get(opts, :python, false), do: apply_python_patches(project_dir, app_name)
      {:ok, project_dir}
    end
  end

  # ── --deliver (mob_deliver) ─────────────────────────────────────────────────

  @doc false
  @spec deliver_key_file() :: String.t()
  def deliver_key_file, do: @deliver_key_file

  @doc false
  @spec deliver_publish_dir() :: String.t()
  def deliver_publish_dir, do: @deliver_publish_dir

  # The signing keypair is made here, once per generation, so the public half
  # rendered into config/config.exs and the private half written to disk match.
  defp with_deliver_key(%{deliver: true} = a) do
    {public, seed} = :crypto.generate_key(:eddsa, :ed25519)
    {%{a | deliver_public_key: "ed25519:" <> Base.encode64(public)}, seed}
  end

  defp with_deliver_key(a), do: {a, nil}

  # The private key in mob_deliver_server's key-file form
  # (`"ed25519-private:" <> base64(seed)`), created 0600 before any key bytes
  # land; plus the ignore entries and formatter coverage for mobile/.
  defp write_deliver_files(project_dir, seed) do
    key_path = Path.join(project_dir, @deliver_key_file)

    File.open!(key_path, [:write, :exclusive, :binary], fn device ->
      File.chmod!(key_path, 0o600)
      IO.binwrite(device, "ed25519-private:" <> Base.encode64(seed) <> "\n")
    end)

    File.write!(
      Path.join(project_dir, ".gitignore"),
      """

      # mob_deliver: the publish signing key (NEVER commit — keep it as a CI
      # secret) and `mix mob_deliver.publish` output
      /#{@deliver_key_file}
      /#{@deliver_publish_dir}/
      """,
      [:append]
    )

    formatter = Path.join(project_dir, ".formatter.exs")

    File.write!(
      formatter,
      formatter
      |> File.read!()
      |> String.replace("{config,lib,test}", "{config,lib,mobile,test}")
    )
  end

  @doc """
  Patches a generated project to enable Pythonx (embedded CPython,
  iOS + Android).

  Two patches:
    * `mix.exs` — adds `{:pythonx, "~> 0.4"}` to deps.
    * `lib/<app>/python_paths.ex` — pure detection module that reads
      `:code.root_dir/0` for iOS and `MOB_PYTHON_HOME` / `MOB_PYTHON_DL`
      env vars (set by Android's `MainActivity`) for Android. Returns
      `:desktop` / `{:ios, paths}` / `{:android, paths}` /
      `{:partial, missing}`.

  Note: deliberately does NOT patch `config/config.exs` — `:pythonx,
  :uv_init` in compile-time config makes `Pythonx.Application.start/2`
  auto-run uv at boot, which fails on device. The generated `app.ex`
  (when --python is set) inlines the pyproject_toml and calls
  `Pythonx.Uv.fetch + init` only on the `:desktop` branch.

  Mirrors `mix mob.enable pythonx` (in `mob_dev`). Idempotent — safe to
  run twice. Public for testing.
  """
  @spec apply_python_patches(String.t(), String.t()) :: :ok
  def apply_python_patches(project_dir, app_name) do
    add_pythonx_dep(project_dir)
    write_python_paths_module(project_dir, app_name)
    :ok
  end

  defp add_pythonx_dep(project_dir) do
    path = Path.join(project_dir, "mix.exs")

    case File.read(path) do
      {:ok, content} ->
        cond do
          String.contains?(content, ":pythonx") ->
            :ok

          Regex.match?(Regex.compile!(~S{defp\s+deps\s+do\s*\[}), content) ->
            patched =
              Regex.replace(
                Regex.compile!(~S{(defp\s+deps\s+do\s*\[)}),
                content,
                ~s(\\1\n      {:pythonx, "~> 0.4"},),
                global: false
              )

            File.write!(path, patched)

          true ->
            :ok
        end

      _ ->
        :ok
    end
  end

  defp write_python_paths_module(project_dir, app_name) do
    module_name = Macro.camelize(app_name)
    dir = Path.join([project_dir, "lib", app_name])
    File.mkdir_p!(dir)
    path = Path.join(dir, "python_paths.ex")

    unless File.exists?(path) do
      File.write!(path, python_paths_module_source(module_name))
    end
  end

  defp python_paths_module_source(module_name) do
    """
    defmodule #{module_name}.PythonPaths do
      @moduledoc \"\"\"
      Detects bundled CPython at runtime and reports the paths needed
      for `Pythonx.init/4` (dl_path, home_path, stdlib_path).

      Pure detection logic — see your app's `App` module for how the
      result is fed into `Pythonx.init/4` at boot.

      ## Per-platform layout

        * **iOS**: `mix mob.deploy --native` bundles `Python.framework`,
          stdlib, and lib-dynload at `<App>.app/otp/python/`. Detection
          reads `:code.root_dir/0` and inspects that subtree.

        * **Android**: `mix mob.deploy --native` bundles libpython.so
          into the APK's `jniLibs/<abi>/` (auto-extracted by the
          installer to `applicationInfo.nativeLibraryDir`) and stdlib
          + lib-dynload into `assets/python/` (extracted to
          `filesDir/python/` by `MainActivity.onCreate` on first
          launch). MainActivity exports the resolved paths via
          `MOB_PYTHON_DL` and `MOB_PYTHON_HOME` env vars before
          starting the BEAM.

      ## Returns

        * `:desktop` — no platform bundle found; the caller should
          drive `Pythonx.Uv.fetch + init` manually.
        * `{:ios, paths}` / `{:android, paths}` — bundle present; pass
          into `Pythonx.init/4`.
        * `{:partial, missing}` — bundle is incomplete; surface to
          the user.
      \"\"\"

      @type python_paths :: %{
              dl_path: String.t(),
              home_path: String.t(),
              stdlib_path: String.t()
            }

      @type detection ::
              :desktop
              | {:ios, python_paths()}
              | {:android, python_paths()}
              | {:partial, [atom()]}

      @python_version "python3.13"

      @spec detect(String.t()) :: detection()
      def detect(otp_root) when is_binary(otp_root) do
        cond do
          android_paths() != nil ->
            paths = android_paths()

            case missing(paths) do
              [] -> {:android, paths}
              missing -> {:partial, missing}
            end

          File.dir?(Path.join(otp_root, "python")) ->
            paths = build_ios_paths(otp_root)

            case missing(paths) do
              [] -> {:ios, paths}
              missing -> {:partial, missing}
            end

          true ->
            :desktop
        end
      end

      @spec build_ios_paths(String.t()) :: python_paths()
      def build_ios_paths(otp_root) when is_binary(otp_root) do
        python_dir = Path.join(otp_root, "python")

        %{
          dl_path: Path.join([python_dir, "Python.framework", "Python"]),
          home_path: python_dir,
          stdlib_path: Path.join([python_dir, "lib", @python_version])
        }
      end

      @spec build_android_paths() :: python_paths() | nil
      def build_android_paths do
        case {System.get_env("MOB_PYTHON_DL"), System.get_env("MOB_PYTHON_HOME")} do
          {dl, home} when is_binary(dl) and is_binary(home) ->
            %{
              dl_path: dl,
              home_path: home,
              stdlib_path: Path.join([home, "lib", @python_version])
            }

          _ ->
            nil
        end
      end

      defp android_paths, do: build_android_paths()

      @spec missing(python_paths()) :: [atom()]
      def missing(%{dl_path: dl, home_path: home, stdlib_path: stdlib}) do
        [
          {:dl_path, File.exists?(dl)},
          {:home_path, File.dir?(home)},
          {:stdlib_path, File.dir?(stdlib)}
        ]
        |> Enum.reject(fn {_, present?} -> present? end)
        |> Enum.map(&elem(&1, 0))
      end
    end
    """
  end

  # `mix archive.build` packages files in `priv/` via `Path.wildcard/2`
  # without `match_dot: true`, which silently drops every dotfile in
  # the template tree. We sidestep that by writing them inline here so
  # the archive packaging never has to know about them. If you need
  # variable substitution in a future dotfile, switch to a non-dot
  # template name (e.g. `dot_tool_versions.eex`) and rename in
  # `expand_path/2` rather than relying on the archive to ship `.eex`
  # dotfiles directly.
  @dotfiles %{
    "android/.editorconfig" => """
    # ktlint configuration for Mob-generated Android projects.
    #
    # package-name: Mob app names use underscores (e.g. my_app → com.example.my_app).
    #   Android allows underscores in package names; the style guide discourages them
    #   but the Mob naming convention requires them.
    #
    # function-naming: JNI bridge functions (nativeNotifyOrientation, nativeSendTap, etc.)
    #   must match the JNI symbol names declared in beam_jni.c. Renaming them to
    #   camelCase would break the native linkage.
    #
    # no-multi-spaces: Mob templates use column-aligned arrows in when expressions
    #   for readability. ktlint cannot auto-correct this, so we suppress it globally.
    [*.kt]
    ktlint_standard_package-name = disabled
    ktlint_standard_function-naming = disabled
    ktlint_standard_no-multi-spaces = disabled
    """,
    ".tool-versions" => """
    # Pinned toolchain versions for Mob development.
    # Both mise and asdf read this file automatically.
    #
    #   mise install    https://mise.jdx.dev  (recommended — brew install mise)
    #
    # OTP 29 matches the device runtime tarballs. Java 17 LTS is required for Gradle.
    # The exact Zig version is deliberate: generated native build files track it.
    erlang 29.1.2
    elixir 1.20.5-otp-29
    java temurin-17.0.18
    zig #{@required_zig_version}
    """,
    ".formatter.exs" => """
    [
      plugins: [Mob.Formatter],
      inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"]
    ]
    """,
    ".gitignore" => """
    /_build/
    /deps/
    /doc/
    /.fetch
    *.ez
    *.beam
    *.o
    *.so
    *.a
    erl_crash.dump

    # Machine-local Mob config overrides (mob.exs itself is project config — commit it)
    mob.local.exs

    # Signing secrets — NEVER commit
    android/keystore.properties
    android/*.keystore

    # Native build caches / outputs
    android/app/src/main/assets/otp.zip
    android/local.properties
    android/.gradle/
    android/app/build/
    android/app/.cxx/
    ios/zig-out/
    ios/.zig-cache/
    **/.zig-cache/
    _build/mob_release/
    # Swift module side outputs `mix mob.release` drops in the project root
    /*.swiftmodule
    /*.swiftdoc
    /*.swiftsourceinfo
    /*.abi.json

    # Regenerated by mix mob.release / mix mob.provision on every run
    ios/release_device.sh
    ios/Provision.xcodeproj/
    ios/MobProvision.swift
    xcuserdata/

    # macOS
    .DS_Store
    """
  }

  defp write_dotfiles(project_dir, opts) do
    no_android = Keyword.get(opts, :no_android, false)
    no_ios = Keyword.get(opts, :no_ios, false)

    Enum.each(@dotfiles, fn {name, content} ->
      skip =
        (no_android and String.starts_with?(name, "android/")) or
          (no_ios and String.starts_with?(name, "ios/"))

      unless skip do
        File.write!(Path.join(project_dir, name), content)
      end
    end)
  end

  @doc false
  @spec write_tool_versions(String.t()) :: :ok
  def write_tool_versions(project_dir) do
    path = Path.join(project_dir, ".tool-versions")

    if not File.exists?(path) do
      File.write!(path, Map.fetch!(@dotfiles, ".tool-versions"))
    end

    :ok
  end

  @doc """
  Generates a LiveView-wrapped Mob project at `dest_dir/<app_name>`.

  This calls `mix phx.new` as a subprocess to create the Phoenix project, then:
  - Patches `mix.exs` to add the mob / mob_dev dependencies
  - Copies the standard Android/iOS native boilerplate
  - Applies the `mix mob.enable liveview` patches:
    - Injects `MobHook` into `assets/js/app.js`
    - Injects the bridge `<div>` into `root.html.heex`
    - Generates `lib/<app>/mob_screen.ex`
    - Writes `mob.exs` with `liveview_port: 4000`
  - Patches `lib/<app>/application.ex` to start `Mob.App` alongside Phoenix

  Returns `{:ok, project_dir}` or `{:error, reason}`.
  """
  @spec liveview_generate(String.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, term()}
  def liveview_generate(app_name, dest_dir \\ ".", opts \\ []) do
    project_dir = Path.join(Path.expand(dest_dir), app_name)

    if File.exists?(project_dir) do
      {:error, "Directory already exists: #{project_dir}"}
    else
      # Mark this as a liveview generation so copy_native_boilerplate skips
      # files Phoenix's `mix phx.new` already created (mix.exs, config/, etc.).
      liveview_opts = Keyword.put(opts, :liveview, true)

      with :ok <- run_phx_new(app_name, dest_dir, opts),
           :ok <- patch_mix_exs(project_dir, opts),
           :ok <- copy_native_boilerplate(app_name, project_dir, liveview_opts),
           :ok <- write_tool_versions(project_dir),
           :ok <- apply_liveview_patches(app_name, project_dir, opts) do
        {:ok, project_dir}
      end
    end
  end

  # ── LiveView generation helpers ───────────────────────────────────────────────

  defp run_phx_new(app_name, dest_dir, _opts) do
    mix = System.find_executable("mix")

    if mix do
      abs_dest = Path.expand(dest_dir)

      args = [
        "phx.new",
        app_name,
        "--no-install",
        "--no-dashboard",
        "--no-mailer",
        "--no-ecto"
      ]

      Mix.shell().info("Running mix phx.new #{app_name} in #{abs_dest}...")

      case System.cmd(mix, args, cd: abs_dest, stderr_to_stdout: true) do
        {_output, 0} ->
          :ok

        {output, exit_code} ->
          {:error, "mix phx.new failed (exit #{exit_code}):\n#{output}"}
      end
    else
      {:error, "mix executable not found in PATH"}
    end
  end

  defp patch_mix_exs(project_dir, opts) do
    path = Path.join(project_dir, "mix.exs")

    if File.exists?(path) do
      a = assigns(Path.basename(project_dir), opts)
      content = File.read!(path)

      patched =
        content
        |> MobNew.LiveViewPatcher.inject_deps(
          a.mob_dep,
          a.mob_dev_dep,
          if(a.blank, do: nil, else: a.mob_mishka_dep)
        )
        |> MobNew.LiveViewPatcher.require_elixir()

      File.write!(path, patched)

      Mix.shell().info([
        :green,
        "* patch ",
        :reset,
        path,
        " (added mob deps, requires Elixir ~> 1.20)"
      ])

      :ok
    else
      {:error, "mix.exs not found in #{project_dir}"}
    end
  end

  defp copy_native_boilerplate(app_name, project_dir, opts) do
    # Render the native templates (android + ios) into a temp dir,
    # then move them into the Phoenix project dir.
    a = assigns(app_name, opts)
    no_ios = Keyword.get(opts, :no_ios, false)
    no_android = Keyword.get(opts, :no_android, false)

    # iOS sim build.sh.eex was eliminated in Phase 2 iter 13b — Mix is now
    # the sole orchestrator for iOS sim builds. LiveView still emits a
    # build.sh dynamically (iter 13c will eliminate that too).
    executable_templates = []
    executable_static = ["android/gradlew"]

    t_root = templates_root(opts)
    s_root = static_root(opts)
    log_local_priv_once(opts, t_root)

    t_root
    |> find_templates()
    |> Enum.filter(&platform_included?(&1, t_root, no_ios, no_android))
    |> Enum.reject(
      &(liveview_phoenix_owned?(&1, t_root, opts) or deliver_excluded?(&1, t_root, opts))
    )
    |> Enum.each(fn template_path ->
      rel = Path.relative_to(template_path, t_root)
      dest_rel = expand_path(rel, a)
      dest = Path.join(project_dir, dest_rel)
      File.mkdir_p!(Path.dirname(dest))
      content = EEx.eval_file(template_path, Map.to_list(a))
      File.write!(dest, content)
      Mix.shell().info([:green, "* create ", :reset, dest])

      if dest_rel in executable_templates, do: File.chmod!(dest, 0o755)
    end)

    # Copy static files (gradlew, wrapper jars, iOS assets, etc.)
    s_root
    |> Path.join("**/*")
    |> Path.wildcard(match_dot: true)
    |> Enum.reject(&File.dir?/1)
    |> Enum.filter(&platform_included?(&1, s_root, no_ios, no_android))
    |> Enum.reject(&liveview_phoenix_owned?(&1, s_root, opts))
    |> Enum.each(fn src ->
      rel = Path.relative_to(src, s_root)
      dest = Path.join(project_dir, rel)
      File.mkdir_p!(Path.dirname(dest))
      File.copy!(src, dest)
      if rel in executable_static, do: File.chmod!(dest, 0o755)
    end)

    :ok
  end

  # One-time log so the user knows their --local is doing what they
  # expect: which checkout's templates are used, or why one was skipped.
  defp log_local_priv_once(opts, t_root) do
    case local_checkout(opts) do
      {:ok, _priv} ->
        Mix.shell().info([:cyan, "* --local: using templates from ", :reset, t_root])

      {:skipped, dir, version} ->
        Mix.shell().info([
          :yellow,
          "* --local: skipping templates in #{dir} (mob_new #{version}); this generator is ",
          "mob_new #{MobNew.VersionCheck.current_version()}. Run `mix mob.new` from inside ",
          "that checkout, or `mix archive.install hex mob_new` to match it.",
          :reset
        ])

      nil ->
        :ok
    end
  end

  @doc """
  When generating a LiveView project, `mix phx.new` already produced its own
  mix.exs, config/, lib/<app>/, lib/<app>_web/, .gitignore, and assets/ — and
  those are the *correct* versions for a Phoenix app (with gettext,
  telemetry_metrics, etc.). The native template's same-named files are
  written for the bare-Mob path and would clobber Phoenix's, leaving the
  project unable to compile.

  When `:liveview` is true in opts, this predicate returns true for any
  template path that Phoenix already owns, so the copy step skips it. Files
  that are unique to Mob (mob.exs, src/<app>.erl, android/, ios/) still get
  emitted normally.

  Public for testing — guards against the regression where a new template
  path lands in the native tree without being added to the LiveView
  blocklist.
  """
  @spec liveview_phoenix_owned?(String.t(), String.t(), keyword()) :: boolean()
  def liveview_phoenix_owned?(path, root, opts) do
    if Keyword.get(opts, :liveview, false) do
      rel = Path.relative_to(path, root)

      cond do
        rel == "mix.exs.eex" -> true
        # phx.new writes its own AGENTS.md; apply_liveview_patches prepends the
        # Mob section to it rather than overwriting it.
        rel == "AGENTS.md.eex" -> true
        String.starts_with?(rel, "config/") -> true
        # Native-template `lib/app_name/` includes sample screens (audio, camera,
        # webview, etc.) that are Mob-native UI — they don't make sense in a
        # LiveView project where the UI is HTML/HEEx, and they collide with
        # Phoenix's own lib/<app>/ contents. Skip the whole subtree; the
        # LiveView-specific MobScreen file is generated by apply_liveview_patches.
        String.starts_with?(rel, "lib/app_name/") -> true
        # priv/repo/migrations is added explicitly by apply_liveview_patches when
        # ecto_sqlite3 is wired up — skip the native template's version.
        String.starts_with?(rel, "priv/") -> true
        # The native test/ scaffolding (test_helper + the Mob.ScreenCase test for
        # the native HomeScreen) doesn't apply to a LiveView app: phx.new already
        # generated its own test/test_helper.exs (with the Ecto sandbox) and there
        # is no native HomeScreen module to test. Skip the whole subtree.
        String.starts_with?(rel, "test/") -> true
        true -> false
      end
    else
      false
    end
  end

  # Decide whether a template/static file should be emitted given the platform
  # exclusion flags. Files outside android/ and ios/ are always included
  # (lib/, mix.exs, etc.). Files under android/ are excluded when no_android,
  # likewise ios/ when no_ios.
  defp platform_included?(path, root, no_ios, no_android) do
    rel = Path.relative_to(path, root)

    cond do
      String.starts_with?(rel, "android/") -> not no_android
      String.starts_with?(rel, "ios/") -> not no_ios
      true -> true
    end
  end

  defp apply_liveview_patches(app_name, project_dir, opts) do
    module_name = Macro.camelize(app_name)
    a = assigns(app_name, opts)

    # 1. Inject MobHook into assets/js/app.js
    patch_app_js(project_dir)

    # 2. Inject bridge element into root.html.heex
    patch_root_html(project_dir, app_name)

    # 3. Generate lib/<app>/mob_screen.ex
    generate_mob_screen(project_dir, app_name, module_name)

    # 4. Generate lib/<app>/mob_app.ex (BEAM entry point for LiveView mode)
    generate_mob_live_app(project_dir, app_name, module_name)

    # 5. Generate src/<app>.erl (Erlang bootstrap, calls MobApp.start/0)
    generate_erlang_entry(project_dir, app_name, module_name)

    # 6. Patch mix.exs to include src/ in erlc_paths
    patch_mix_exs_erlc(project_dir, app_name)

    # 7. Write mob.exs (committed) and, for --local, mob.local.exs (gitignored)
    write_mob_exs(project_dir)
    write_mob_local_exs(project_dir, a.mob_local_dir)

    # 7b. Patch Phoenix's config files to use 4200 (dev) and 4202 (test) so
    #     `mix phx.server` doesn't collide with another LV project on 4000.
    #     The on-device runtime in mob_app.ex already uses 4200 — this lines
    #     up the host-side dev/test endpoints with that.
    patch_config_ports(project_dir)

    # 8. Write .gitignore entry for mob.local.exs (append if file exists)
    patch_gitignore(project_dir)

    # 9. Generate the notes starter app: Repo, Note schema, Notes context,
    #    migration, three LiveViews, and patch router + application.ex + configs.
    inject_ecto_sqlite3_dep(project_dir)
    patch_config_for_ecto(project_dir, app_name, module_name)
    generate_notes_app(project_dir, app_name, module_name)

    # 10. (Phase 2 iter 13b) LiveView's ios/build.sh used to be overwritten
    #     here with crypto-shim/ssl-copy/Phoenix-asset glue. All of that
    #     now lives in mob_dev's NativeBuild as `maybe_install_crypto_shim`,
    #     `maybe_copy_ssl_beams`, `maybe_build_phoenix_assets` — gated on
    #     `liveview_project?/0` (presence of phoenix_live_view dep). No
    #     ios/build.sh emission needed; the iOS sim build.zig handles
    #     native compile + link the same way for vanilla and LV.
    _ = {project_dir, app_name, module_name}

    # 11. Put Mob's agent guidance in front of the AGENTS.md phx.new wrote.
    write_liveview_agents_md(project_dir, %{a | liveview: true}, opts)
  end

  # phx.new writes an AGENTS.md of Phoenix guidelines, so the template is
  # blocked from the copy (liveview_phoenix_owned?/3) and its LiveView-mode
  # rendering goes in front here instead of replacing Phoenix's.
  defp write_liveview_agents_md(project_dir, assigns, opts) do
    path = Path.join(project_dir, "AGENTS.md")
    template = Path.join(templates_root(opts), "AGENTS.md.eex")
    mob_section = EEx.eval_file(template, Map.to_list(assigns))
    phoenix = if File.exists?(path), do: File.read!(path), else: ""
    File.write!(path, mob_section <> phoenix)
    Mix.shell().info([:green, "* patch ", :reset, path, " (added Mob docs pointers)"])
    :ok
  end

  defp patch_app_js(project_dir) do
    path = Path.join([project_dir, "assets", "js", "app.js"])

    if File.exists?(path) do
      content = File.read!(path)
      patched = MobNew.LiveViewPatcher.inject_mob_hook(content)
      File.write!(path, patched)
      Mix.shell().info([:green, "* patch ", :reset, path, " (added MobHook)"])
    else
      Mix.shell().info([
        :yellow,
        "* skip ",
        :reset,
        "assets/js/app.js not found — add MobHook manually"
      ])
    end
  end

  defp patch_root_html(project_dir, app_name) do
    web_name = app_name <> "_web"

    candidates = [
      Path.join([project_dir, "lib", web_name, "components", "layouts", "root.html.heex"]),
      Path.join([project_dir, "lib", web_name, "templates", "layout", "root.html.heex"])
    ]

    path = Enum.find(candidates, &File.exists?/1)

    if path do
      content = File.read!(path)
      patched = MobNew.LiveViewPatcher.inject_mob_bridge_element(content)
      File.write!(path, patched)
      Mix.shell().info([:green, "* patch ", :reset, path, " (added mob-bridge element)"])
    else
      Mix.shell().info([
        :yellow,
        "* skip root.html.heex not found — add mob-bridge element manually:",
        :reset
      ])

      Mix.shell().info("    " <> MobNew.LiveViewPatcher.mob_bridge_element())
    end
  end

  defp generate_mob_screen(project_dir, app_name, module_name) do
    dir = Path.join([project_dir, "lib", app_name])
    path = Path.join(dir, "mob_screen.ex")
    File.mkdir_p!(dir)
    File.write!(path, MobNew.LiveViewPatcher.mob_screen_content(module_name))
    Mix.shell().info([:green, "* create ", :reset, path])
  end

  defp write_mob_exs(project_dir) do
    path = Path.join(project_dir, "mob.exs")
    File.write!(path, MobNew.LiveViewPatcher.mob_exs_content())
    Mix.shell().info([:green, "* create ", :reset, path])
  end

  # `--local` points mob_dir at a machine-specific checkout, so it goes in the
  # gitignored mob.local.exs (imported by mob.exs) rather than the committed
  # mob.exs. elixir_lib is not pinned here: mob.exs already resolves the
  # running Elixir's lib dir at read time, and a path pinned at generation
  # drifts the moment the mise install moves (an old Elixir stdlib copied into
  # a newer OTP tarball breaks Phoenix's Regex layer on device).
  defp write_mob_local_exs(_project_dir, nil), do: :ok

  defp write_mob_local_exs(project_dir, mob_dir) do
    path = Path.join(project_dir, "mob.local.exs")

    File.write!(path, """
    # mob.local.exs — machine-specific Mob overrides. Gitignored; imported at
    # the end of mob.exs when present, so values here win.
    import Config

    config :mob_dev, mob_dir: #{inspect(mob_dir)}
    """)

    Mix.shell().info([:green, "* create ", :reset, path])
  end

  defp generate_mob_live_app(project_dir, app_name, module_name) do
    dir = Path.join([project_dir, "lib", app_name])
    path = Path.join(dir, "mob_app.ex")
    File.mkdir_p!(dir)
    # Extract the secret_key_base phx.new wrote into config/dev.exs so that
    # on-device Application.put_env uses the same key the dev server uses.
    # Falls back to a freshly generated key if extraction fails.
    secret_key_base = extract_secret_key_base(project_dir) || generate_secret_key_base()
    signing_salt = generate_signing_salt()

    content =
      MobNew.LiveViewPatcher.mob_live_app_content(
        module_name,
        app_name,
        secret_key_base,
        signing_salt
      )

    File.write!(path, content)
    Mix.shell().info([:green, "* create ", :reset, path])
  end

  defp inject_ecto_sqlite3_dep(project_dir) do
    path = Path.join(project_dir, "mix.exs")

    if File.exists?(path) do
      content = File.read!(path)

      unless String.contains?(content, "ecto_sqlite3") do
        patched =
          Regex.replace(
            Regex.compile!("(defp deps do\\s*\\[)"),
            content,
            ~s[\\1\n      {:ecto_sqlite3, "~> 0.18"},],
            global: false
          )

        File.write!(path, patched)
        Mix.shell().info([:green, "* patch ", :reset, path, " (added ecto_sqlite3)"])
      end
    end
  end

  # phx.new emits Endpoint http port 4000 in dev.exs, 4002 in test.exs, and a
  # `PORT` env var defaulting to "4000" in runtime.exs. Mob's LiveView mode
  # standardises on 4200 (host dev + on-device runtime — see mob_app.ex), so
  # `mix phx.server` from a generated project doesn't collide with someone
  # else's Phoenix app already on 4000. Idempotent: skips the rewrite if the
  # file's port has already been bumped.
  defp patch_config_ports(project_dir) do
    [
      {"config/dev.exs", Regex.compile!("port:\\s*4000\\b"), "port: 4200",
       "dev port 4000 → 4200"},
      {"config/test.exs", Regex.compile!("port:\\s*4002\\b"), "port: 4202",
       "test port 4002 → 4202"},
      # Phoenix ≤ 1.7: `System.get_env("PORT") || "4000"`.
      {"config/runtime.exs", Regex.compile!(~S{"PORT"\s*\)\s*\|\|\s*"4000"}),
       "\"PORT\") || \"4200\"", "runtime PORT default 4000 → 4200 (legacy ||)"},
      # Phoenix ≥ 1.8: `System.get_env("PORT", "4000")` — two-arg form.
      {"config/runtime.exs", Regex.compile!(~S{"PORT"\s*,\s*"4000"}), "\"PORT\", \"4200\"",
       "runtime PORT default 4000 → 4200"}
    ]
    |> Enum.each(&apply_port_patch(project_dir, &1))

    # Fallback for newer Phoenix versions that omit an explicit `port:` line
    # in config/dev.exs (Phoenix defaults the port to 4000 implicitly). The
    # regex above finds nothing to replace, so we have to inject a port: line
    # into the http: keyword list ourselves. Idempotent.
    ensure_dev_port(project_dir)
  end

  defp ensure_dev_port(project_dir) do
    path = Path.join([project_dir, "config", "dev.exs"])

    with true <- File.exists?(path),
         content <- File.read!(path),
         # Idempotency check tied to the actual target value, not a generic
         # `port:\s*\d+` regex — Phoenix's dev.exs ships an SSL example block
         # in comments that contains `port: 4001`, which would otherwise
         # fool a presence-only check into thinking we already patched.
         false <- String.contains?(content, "port: 4200"),
         # First `http: [` in the file is the Endpoint's. Inject the port
         # at the front of its keyword list. The global: false on
         # String.replace ensures only the first occurrence is touched.
         [match | _] <- Regex.run(~r/http:\s*\[/, content) do
      patched = String.replace(content, match, "#{match}port: 4200, ", global: false)
      File.write!(path, patched)
      Mix.shell().info([:green, "* patch ", :reset, path, " (dev port injected → 4200)"])
    else
      _ -> :ok
    end
  end

  defp apply_port_patch(project_dir, {rel, find, replace, label}) do
    path = Path.join(project_dir, rel)

    if File.exists?(path) do
      content = File.read!(path)
      patched = Regex.replace(find, content, replace, global: false)

      if patched != content do
        File.write!(path, patched)
        Mix.shell().info([:green, "* patch ", :reset, path, " (#{label})"])
      end
    end
  end

  defp patch_config_for_ecto(project_dir, app_name, module_name) do
    config_exs = Path.join([project_dir, "config", "config.exs"])
    dev_exs = Path.join([project_dir, "config", "dev.exs"])

    if File.exists?(config_exs) do
      content = File.read!(config_exs)

      unless String.contains?(content, "ecto_repos") do
        ecto_config = """

        config :#{app_name},
          ecto_repos: [#{module_name}.Repo],
          generators: [timestamp_type: :utc_datetime]
        """

        patched =
          String.replace(content, "import_config", ecto_config <> "\nimport_config",
            global: false
          )

        File.write!(config_exs, patched)
        Mix.shell().info([:green, "* patch ", :reset, config_exs, " (added ecto_repos)"])
      end
    end

    if File.exists?(dev_exs) do
      content = File.read!(dev_exs)

      unless String.contains?(content, "#{module_name}.Repo") do
        repo_config = """

        config :#{app_name}, #{module_name}.Repo,
          database: Path.expand("../priv/repo/#{app_name}_dev.db", __DIR__),
          pool_size: 5
        """

        File.write!(dev_exs, content <> repo_config)
        Mix.shell().info([:green, "* patch ", :reset, dev_exs, " (added Repo dev config)"])
      end
    end
  end

  defp generate_notes_app(project_dir, app_name, module_name) do
    live_dir = Path.join([project_dir, "lib", "#{app_name}_web", "live"])
    lib_dir = Path.join([project_dir, "lib", app_name])
    migrations_dir = Path.join([project_dir, "priv", "repo", "migrations"])
    File.mkdir_p!(live_dir)
    File.mkdir_p!(lib_dir)
    File.mkdir_p!(migrations_dir)

    write = fn path, content ->
      File.write!(path, content)
      Mix.shell().info([:green, "* create ", :reset, path])
    end

    write.(
      Path.join(lib_dir, "repo.ex"),
      MobNew.LiveViewPatcher.repo_content(module_name, app_name)
    )

    write.(
      Path.join(lib_dir, "note.ex"),
      MobNew.LiveViewPatcher.note_content(module_name)
    )

    write.(
      Path.join(lib_dir, "notes.ex"),
      MobNew.LiveViewPatcher.notes_content(module_name, app_name)
    )

    write.(
      Path.join(migrations_dir, "20260424000000_create_notes.exs"),
      MobNew.LiveViewPatcher.migration_content(app_name)
    )

    write.(
      Path.join(live_dir, "notes_list_live.ex"),
      MobNew.LiveViewPatcher.notes_list_live_content(module_name, app_name)
    )

    write.(
      Path.join(live_dir, "note_editor_live.ex"),
      MobNew.LiveViewPatcher.note_editor_live_content(module_name, app_name)
    )

    write.(
      Path.join(live_dir, "about_live.ex"),
      MobNew.LiveViewPatcher.about_live_content(module_name, app_name)
    )

    patch_router_for_notes(project_dir, app_name, module_name)
    patch_application_ex_for_repo(project_dir, app_name, module_name)
  end

  defp patch_router_for_notes(project_dir, app_name, _module_name) do
    web_name = app_name <> "_web"
    path = Path.join([project_dir, "lib", web_name, "router.ex"])

    notes_routes =
      ~s[live "/", NotesListLive\n    live "/notes/:id", NoteEditorLive\n    live "/about", AboutLive]

    if File.exists?(path) do
      content = File.read!(path)

      patched =
        Regex.replace(
          Regex.compile!("get\\s+\"\\/\",\\s+PageController,\\s+:home"),
          content,
          notes_routes,
          global: false
        )

      patched =
        if patched == content do
          # Fallback: replace any existing live "/" route
          Regex.replace(
            Regex.compile!("live\\s+\"\\/\",\\s+\\w+"),
            content,
            notes_routes,
            global: false
          )
        else
          patched
        end

      if patched != content do
        File.write!(path, patched)
        Mix.shell().info([:green, "* patch ", :reset, path, " (notes routes)"])
      end
    end
  end

  defp patch_application_ex_for_repo(project_dir, app_name, module_name) do
    path = Path.join([project_dir, "lib", app_name, "application.ex"])

    if File.exists?(path) do
      content = File.read!(path)

      unless String.contains?(content, "#{module_name}.Repo") do
        patched =
          String.replace(
            content,
            "#{module_name}Web.Endpoint",
            "#{module_name}.Repo,\n      #{module_name}Web.Endpoint",
            global: false
          )

        File.write!(path, patched)
        Mix.shell().info([:green, "* patch ", :reset, path, " (added Repo to supervision tree)"])
      end
    end
  end

  defp extract_secret_key_base(project_dir) do
    dev_exs = Path.join([project_dir, "config", "dev.exs"])

    if File.exists?(dev_exs) do
      content = File.read!(dev_exs)

      case Regex.run(Regex.compile!("secret_key_base:\\s*\"([^\"]{40,})\""), content) do
        [_, key] -> key
        _ -> nil
      end
    end
  end

  defp generate_secret_key_base do
    :crypto.strong_rand_bytes(48) |> Base.encode64(padding: false)
  end

  defp generate_signing_salt do
    :crypto.strong_rand_bytes(8) |> Base.encode64(padding: false)
  end

  defp generate_erlang_entry(project_dir, app_name, module_name) do
    dir = Path.join(project_dir, "src")
    path = Path.join(dir, "#{app_name}.erl")
    File.mkdir_p!(dir)
    File.write!(path, MobNew.LiveViewPatcher.erlang_entry_content(module_name, app_name))
    Mix.shell().info([:green, "* create ", :reset, path])
  end

  defp patch_mix_exs_erlc(project_dir, _app_name) do
    # Phoenix projects don't compile .erl files by default. We need to add:
    #   erlc_paths: ["src"]
    # to the project/0 function so the Erlang bootstrap is compiled.
    path = Path.join(project_dir, "mix.exs")

    if File.exists?(path) do
      content = File.read!(path)

      if String.contains?(content, "erlc_paths") do
        Mix.shell().info("  * skip #{path} (erlc_paths already set)")
      else
        patched =
          Regex.replace(
            Regex.compile!("(def project do\\s*\\[)"),
            content,
            "\\1\n      erlc_paths: [\"src\"],\n      erlc_options: [:debug_info],",
            global: false
          )

        File.write!(path, patched)
        Mix.shell().info([:green, "* patch ", :reset, path, " (added erlc_paths: [\"src\"])"])
      end
    end

    :ok
  end

  defp patch_gitignore(project_dir) do
    path = Path.join(project_dir, ".gitignore")

    if File.exists?(path) do
      content = File.read!(path)

      # Phoenix ships its own .gitignore (so the native template's is blocked
      # by liveview_phoenix_owned?/3), but it knows nothing about Mob's native
      # build: the bundled OTP zip, .cxx/.zig-cache outputs, and Android signing
      # keystores would all be committed on `git add -A`. Append what's missing,
      # each guarded by a sentinel so re-running the generator stays idempotent.
      additions =
        [
          {"mob.local.exs", "# Mob machine-local config overrides\nmob.local.exs\n"},
          {"android/app/.cxx/", mob_native_gitignore_block()}
        ]
        |> Enum.reject(fn {sentinel, _} -> String.contains?(content, sentinel) end)
        |> Enum.map_join("\n", fn {_sentinel, block} -> block end)

      unless additions == "" do
        File.write!(path, content <> "\n" <> additions)
        Mix.shell().info([:green, "* patch ", :reset, path, " (mob excludes)"])
      end
    end
  end

  defp mob_native_gitignore_block do
    """
    # Mob native build caches / outputs and signing secrets
    *.o
    *.so
    *.a
    erl_crash.dump
    android/keystore.properties
    android/*.keystore
    android/app/src/main/assets/otp.zip
    android/local.properties
    android/.gradle/
    android/app/build/
    android/app/.cxx/
    ios/zig-out/
    ios/.zig-cache/
    **/.zig-cache/
    _build/mob_release/
    /*.swiftmodule
    /*.swiftdoc
    /*.swiftsourceinfo
    /*.abi.json
    ios/release_device.sh
    ios/Provision.xcodeproj/
    ios/MobProvision.swift
    xcuserdata/
    """
  end

  # ── Dep resolution ────────────────────────────────────────────────────────────

  defp resolve_deps(opts) do
    if opts[:local] do
      mob_dir = resolve_local_path("MOB_DIR", "mob")
      mob_dev_dir = resolve_local_path("MOB_DEV_DIR", "mob_dev")

      # override: true so the local checkout satisfies the `mob ~> 0.7`
      # requirement that the Hex showcase plugins (mob_camera, mob_themes, …)
      # declare — Mix won't otherwise use a path dep to resolve a Hex
      # sub-dependency requirement.
      mob_dep = ~s({:mob,     path: "#{mob_dir}", override: true})
      mob_dev_dep = ~s({:mob_dev, path: "#{mob_dev_dir}", only: :dev, runtime: false})

      # A local mob_mishka checkout (MOB_MISHKA_DIR, or a sibling
      # mob_mishka/) wins, so composite edits show up without a release;
      # otherwise the signed Hex release.
      mob_mishka_dep = resolve_mob_mishka_dep_local()

      {mob_dep, mob_dev_dep, mob_mishka_dep, mob_dir}
    else
      # Floor at 0.10.0, not "~> 0.10". Generated code depends on a specific
      # mob, and each dependency fails late and confusingly under a looser
      # constraint:
      #
      #   * The generated mix.exs requires Elixir 1.20, as mob 0.10 does, and
      #     MobImageColor.kt resolves `tint` theme tokens that mob 0.10 sends.
      #   * beam_jni.c's `nativeDeliverVendorUsbControlComplete` calls
      #     `mob_deliver_vendor_usb_control_complete`, new in 0.9.51 with
      #     `Mob.VendorUsb.control_transfer/5`, and MobUsbSession's
      #     `stopReading` waits for the reads, which 0.9.51 runs on a dirty
      #     scheduler. On an older mob the Android native build fails to link.
      #   * MainActivity starts the runtime through io.mob.plugin.MobRuntime,
      #     whose JNI entry points mob exports from 0.9.49 (MOB-638: the BEAM
      #     starts per process, so a background worker can start it with no
      #     activity). On an older mob the app builds and dies at launch with
      #     UnsatisfiedLinkError.
      #   * beam_jni.c's `nativeActiveDivision` and `nativeNotifyWindowLayout`
      #     stubs call `mob_active_division` and
      #     `mob_notify_window_layout_sized`, new in 0.9.48 (MOB-636: the band
      #     the screen root and <Arrangement> keep clear of, clipped to the
      #     window). On an older mob the Android native build fails to link.
      #   * beam_jni.c's `nativeNotifyWindowLayout` / `nativeNotifyHingeAngle`
      #     stubs call `mob_notify_window_layout` / `mob_notify_hinge_angle`,
      #     new in 0.9.47 (MOB-635, Android fold state). On an older mob the
      #     Android native build fails to link.
      #   * DuoScreen subscribes to `Mob.Hinge`, which mob adds in 0.9.46
      #     (MOB-243); on 0.9.45 the demo screen warns at compile time and
      #     crashes on mount.
      #   * MobArrangement.kt renders the `:arrangement` node, which mob adds
      #     in 0.9.45 (MOB-203), with :reserved_regions (MOB-202).
      #   * MainActivity reports a rotation below API 30 after layout so the
      #     screens re-read their insets; mob re-reads Android insets on a
      #     configuration change from 0.9.42 (mob_new #155). On 0.9.41 a
      #     screen keeps the insets it read before the rotation.
      #   * beam_jni.c's `nativeDeliverAlertAnswer` stub calls
      #     `mob_deliver_alert_answer`, new in 0.9.40 (MOB-610). On an older
      #     mob the Android native build fails to link.
      #   * The template's iOS launch screen shows MobLaunchIcon, and mob's
      #     boot screen draws the same icon in the same place from 0.9.33; an
      #     older mob hands the icon over to a spinner on black.
      #   * The template's MobBridge draws `clip_width` / `clip_height`, which
      #     mob encodes from 0.9.32 (MOB-536); on an older mob, iOS ignores
      #     them and the two platforms disagree.
      #   * The template's MobBridge.shareFile serves `Mob.Share.file/3`, new
      #     in 0.9.31.
      #   * beam_jni.c's `nativeTouchDown` / `nativeTouchMove` /
      #     `nativeTouchEnd` stubs call `mob_touch_down` / `mob_touch_move` /
      #     `mob_touch_end`, new in 0.9.29 (MOB-518, `on_touch`). On an older
      #     mob the Android native build fails to link.
      #   * The generated .tool-versions pins Zig 0.17.0, and mob's Android
      #     NIF compiles under it from 0.9.26 (0.9.25 calls the removed
      #     std.fmt.bufPrintZ). `Mob.Keyboard.dismiss/1`, which the
      #     template's MobBridge.dismissKeyboard serves, is new in 0.9.26.
      #   * The mob_dev floor below ships the OTP 29.1.2 runtime, whose ERTS
      #     directory is erts-17.1.1. mob finds it at runtime from 0.9.25
      #     (MOB-493); older mob hard-codes erts-17.0 on Android and the iOS
      #     simulator, so those apps die at boot.
      #   * MobBridge.kt renders `<Scroll anchor="bottom">` (MOB-481); the iOS
      #     half is mob's native renderer from 0.9.18. On an older mob the
      #     prop works on Android and is silently ignored on iOS.
      #   * The generated AGENTS.md sends agents to `deps/mob/guides/*.md` and
      #     `deps/mob/usage-rules.md`, which the Hex package ships from 0.9.17,
      #     and its async rule names `Mob.Socket.start_async/3` and
      #     `handle_async/3`, also new in 0.9.17. On an older mob those files
      #     are missing and those functions don't exist.
      #   * beam_jni.c's `nativePressBegin` / `nativePressEnd` /
      #     `nativeSendPressTap` stubs call `mob_press_begin` / `mob_press_end` /
      #     `mob_send_press_tap`, new in 0.9.12 (MOB-380). On an older mob the
      #     Android native build fails to compile.
      #   * beam_jni.c's `nativeDeliverLink` stub and the iOS SceneDelegate
      #     call `mob_deliver_link`, new in 0.9.11 (MOB-379). On an older mob
      #     the native build fails to link.
      #   * MainActivity hands every notification tap, cold and warm, to
      #     `nativeDeliverNotification`, and NotificationReceiver builds the
      #     JSON envelope mob 0.9.8's router decodes (MOB-316, MOB-178). On
      #     0.9.7 a cold tap reaches no screen: that runtime sends the raw
      #     `{:mob_launch_notification, json}` straight to a pid nothing has
      #     registered yet, and keeps no queue for the root screen.
      #   * `Mob.App.start/0` starts every activated plugin's OTP application
      #     and loads the app's config/*.exs onto the device from 0.9.6. On
      #     0.9.5 a plugin's supervision tree never starts and
      #     `Application.get_env` is nil for its config: `--deliver` apps
      #     have no endpoint, and the home screen's plain push of the
      #     delivered WelcomeScreen relies on mob_deliver's router hook.
      #   * `--deliver` apps leave `app_version` out of `config :mob_deliver`
      #     and let mob_deliver read the binary's version through
      #     `Mob.Device.app_version/0`, and mob_deliver's just-in-time screens
      #     use `Mob.Router.Hooks` — both new in 0.9.5.
      #   * The `:mob_mishka` plugin (MOB-246) supplies the ~75 <Mishka…>
      #     composite tags via its manifest — the `~MOB` sigil reads plugin
      #     manifests for tag membership from the mob version that ships
      #     MOB-247. On an older mob those tags are unknown and a fresh app
      #     compiles with hundreds of whitelist warnings.
      #   * The popover family emits `:anchored`, which mob 0.8.3's iOS
      #     renderer draws as a floating panel and lists on its whitelist
      #     (MOB-190). On an older mob it falls to a plain column — popovers
      #     stack inline — and the generated showcase test fails.
      #   * Earlier floors' reasons still hold: beam_jni.c calls
      #     mob_send_dismiss (0.7.31, MOB-104); intrinsic Sheet detents and
      #     Box accessibility props are validated and encoded from 0.7.32.
      #
      # `~>` still allows the whole 0.10.x line above the floor.
      mob_dep = ~s({:mob,     "~> 0.10.0"})
      # mob_dev 0.8 requires Elixir 1.20 and mob 0.10.
      # mob_dev 0.7.47 generates io.mob.plugin.MobRuntime, which MainActivity
      # starts the runtime through (MOB-638); with an older one the Android
      # build fails on an unresolved reference.
      # mob_dev 0.7.44 passes the iOS SDK defines (`-Dios_sdk_defines`) the
      # generated ios/build.zig and build_device.zig apply (MOB-201); an older
      # one passes none, so code gated on a newer SDK is compiled out with no
      # warning.
      # mob_dev 0.7.41 finds the OTP runtime it just extracted on Windows
      # (mob #306); older ones fail `mix mob.install` there.
      # mob_dev 0.7.37 marks dev builds as development for Insider and
      # forces `mix mob.release` builds to production, so the generated app
      # needs no `:insider` dependency or config (AGENTS.md's Insider section).
      # It also stamps `orientations` from mob.exs into both platforms, and
      # passes `-Dexqlite_src` only to apps with exqlite, which the optional
      # option in the Android build.zig relies on (MOB-609).
      # mob_dev 0.7.32 makes the MobLaunchIcon image the template's
      # UILaunchScreen names; an older one leaves the launch screen blank.
      # mob_dev 0.7.31 requires exactly the Zig 0.17.0 the generated
      # .tool-versions pins (older ones require the 0.17.0-dev.269 nightly,
      # so their native build rejects it), and it is the first to accept the
      # templates' iOS Swift glob. mob_dev 0.7.30 ships the OTP 29.1.2 /
      # OpenSSL 3.5.9 runtime
      # (otp-d199a49a, MOB-493/494): older ones ship OTP 29.0, which misses
      # critical TLS fixes (CVE-2026-89422, CVE-2026-55953), and push the
      # host's ssl over the runtime's. The generated .tool-versions pins the
      # matching host erlang 29.1.2. mob_dev 0.7.12 turns mob.exs's
      # `url_schemes` into the Android intent-filter and iOS CFBundleURLTypes
      # (MOB-379); an older one ignores the key and no link opens the app.
      # mob 0.9.8 also accepts only the private per-app distribution cookie
      # that mob_dev 0.7.7 hands over (MOB-49), and 0.7.4 is where mob_dev
      # builds config/*.exs into `mob_app_config`, which mob loads on device.
      mob_dev_dep = ~s({:mob_dev, "~> 0.8.0", only: :dev, runtime: false})
      # 0.1.3 is the first release signed with a v2 envelope (0.1.2's v1
      # signature is refused by current mob_dev); mob.exs activates the
      # plugin, and the trust gate refuses an unsigned or v1-signed one.
      # 0.1.6 is where MishkaDrawer.trigger/2 draws a string trigger as a Box
      # with a label, which the generated showcase and its test rely on; 0.2
      # carries the MOB-571 composite fixes (a tooltip no longer eats the
      # next tap anywhere on the page).
      mob_mishka_dep = ~s({:mob_mishka, "~> 0.2"})

      {mob_dep, mob_dev_dep, mob_mishka_dep, nil}
    end
  end

  # mob_deliver runs on the device; mob_deliver_server is dev-only — it
  # supplies `mix mob_deliver.publish`, which compiles mobile/ against this
  # project. `--local` resolves both like mob / mob_dev.
  defp resolve_deliver_deps(opts) do
    cond do
      not Keyword.get(opts, :deliver, false) ->
        {nil, nil}

      opts[:local] ->
        deliver_dir = resolve_local_path("MOB_DELIVER_DIR", "mob_deliver")
        server_dir = resolve_local_path("MOB_DELIVER_SERVER_DIR", "mob_deliver_server")

        {~s({:mob_deliver, path: "#{deliver_dir}"}),
         ~s({:mob_deliver_server, path: "#{server_dir}", only: :dev, runtime: false})}

      true ->
        {~s({:mob_deliver, "~> 0.2"}),
         ~s({:mob_deliver_server, "~> 0.2", only: :dev, runtime: false})}
    end
  end

  # Prefer a local mob_mishka checkout when one is around, else fall back to
  # the signed Hex release.
  defp resolve_mob_mishka_dep_local do
    cond do
      path = System.get_env("MOB_MISHKA_DIR") ->
        ~s({:mob_mishka, path: "#{Path.expand(path)}"})

      File.dir?(sibling = Path.expand("./mob_mishka")) ->
        ~s({:mob_mishka, path: "#{sibling}"})

      File.dir?(sibling = Path.expand("../mob_mishka")) ->
        ~s({:mob_mishka, path: "#{sibling}"})

      true ->
        ~s({:mob_mishka, "~> 0.2"})
    end
  end

  defp resolve_local_path(env_var, sibling_name) do
    cond do
      path = System.get_env(env_var) ->
        Path.expand(path)

      File.dir?(sibling = Path.expand("./#{sibling_name}")) ->
        sibling

      File.dir?(sibling = Path.expand("../#{sibling_name}")) ->
        sibling

      true ->
        Mix.raise("""
        Could not find local #{sibling_name} directory.
        Set #{env_var} env var or ensure #{sibling_name} exists alongside your project:
          export #{env_var}=/path/to/#{sibling_name}
        """)
    end
  end

  # ── private ──────────────────────────────────────────────────────────────────

  # iOS sim build.sh.eex eliminated in Phase 2 iter 13b. The
  # generate/4 path (used by `mix mob.new`) keeps a local
  # `executable_templates` list because that one occasionally needs
  # a chmod after rendering — see line ~508. THIS path
  # (`generate/3`, the non-LiveView default + library callers) has
  # no executable templates today. Re-add a chmod hook here only
  # when a template needs it; the `@executable_files []` module
  # attribute that used to live here was triggering Elixir 1.20's
  # type checker on a known-always-false `in` check.

  # Demo/sample screens shipped in the native template's lib/<app>/ tree.
  # `--blank` skips these (and their plugins/nav buttons) so the generated app
  # is just app.ex, home_screen.ex, and repo.ex. Keep this list in sync with
  # the demo buttons in the non-blank branch of home_screen.ex.eex.
  @demo_screens ~w(
    audio_screen dice_screen duo_screen list_screen round storage_screen text_screen
    webview_screen
  )

  @doc """
  Whether a template should be skipped because `--deliver` was not requested.

  `mobile/` holds mob_deliver expansion screens — sources `mix
  mob_deliver.publish` compiles and the app fetches at runtime, never
  compiled into the binary — so it only exists in a `--deliver` project.
  Public for testing.
  """
  @spec deliver_excluded?(String.t(), String.t(), keyword()) :: boolean()
  def deliver_excluded?(path, root, opts) do
    not Keyword.get(opts, :deliver, false) and
      String.starts_with?(Path.relative_to(path, root), "mobile/")
  end

  @doc """
  Whether a template should be skipped because `--blank` was requested.

  Only the demo/sample screens under `lib/app_name/` and their tests under
  `test/app_name/` are skipped; the core files (`app.ex`, `home_screen.ex`,
  `repo.ex`) and everything else are kept.
  Returns false when `blank` is not set. Public for testing — a new demo screen
  landing in the tree without being added to `@demo_screens` is a regression
  this guards.
  """
  @spec blank_excluded?(String.t(), String.t(), keyword()) :: boolean()
  def blank_excluded?(path, root, opts) do
    if Keyword.get(opts, :blank, false) do
      rel = Path.relative_to(path, root)
      base = rel |> Path.basename(".ex.eex") |> Path.basename(".ex")

      (String.starts_with?(rel, "lib/app_name/") and base in @demo_screens) or
        demo_screen_test?(rel) or mishka_template?(rel)
    else
      false
    end
  end

  # A demo screen's test, `test/app_name/<screen>_test.exs.eex`.
  defp demo_screen_test?(rel) do
    String.starts_with?(rel, "test/app_name/") and
      Path.basename(rel, "_test.exs.eex") in @demo_screens
  end

  # The Mishka Chelekom showcase: the gallery pages, the theme bar (which
  # needs the mob_themes package a blank app does not depend on), and the
  # showcase test. `home_screen.ex.eex` and `app.ex.eex` gate their
  # references with `blank`. The composite source files that used to live
  # under `lib/app_name/components/` no longer ship here — the `:mob_mishka`
  # plugin owns them (see MOB-246 extraction epic).
  defp mishka_template?(rel) do
    String.starts_with?(rel, "lib/app_name/showcase/") or
      rel in [
        "lib/app_name/showcase.ex.eex",
        "lib/app_name/theme_bar.ex.eex",
        "test/app_name/showcase_test.exs.eex"
      ]
  end

  defp render_templates(assigns, project_dir, opts) do
    no_ios = Keyword.get(opts, :no_ios, false)
    no_android = Keyword.get(opts, :no_android, false)
    t_root = templates_root(opts)
    log_local_priv_once(opts, t_root)

    t_root
    |> find_templates()
    |> Enum.filter(&platform_included?(&1, t_root, no_ios, no_android))
    |> Enum.reject(&(blank_excluded?(&1, t_root, opts) or deliver_excluded?(&1, t_root, opts)))
    |> Enum.each(fn template_path ->
      rel = Path.relative_to(template_path, t_root)
      dest_rel = expand_path(rel, assigns)
      dest = Path.join(project_dir, dest_rel)
      File.mkdir_p!(Path.dirname(dest))
      content = EEx.eval_file(template_path, Map.to_list(assigns))
      File.write!(dest, content)
    end)
  end

  defp find_templates(dir) do
    Path.wildcard(Path.join(dir, "**/*.eex"), match_dot: true)
  end

  @executable_static ["android/gradlew"]

  defp copy_static(project_dir, opts) do
    no_ios = Keyword.get(opts, :no_ios, false)
    no_android = Keyword.get(opts, :no_android, false)
    s_root = static_root(opts)

    s_root
    |> Path.join("**/*")
    |> Path.wildcard(match_dot: true)
    |> Enum.reject(&File.dir?/1)
    |> Enum.filter(&platform_included?(&1, s_root, no_ios, no_android))
    |> Enum.each(fn src ->
      rel = Path.relative_to(src, s_root)
      dest = Path.join(project_dir, rel)
      File.mkdir_p!(Path.dirname(dest))
      File.copy!(src, dest)
      if rel in @executable_static, do: File.chmod!(dest, 0o755)
    end)
  end

  # Replace `app_name` placeholder in directory segments and strip .eex extension.
  defp expand_path(rel, assigns) do
    rel
    # Dotfile templates can't ship in the archive (mix archive.build's
    # wildcard drops dotfiles), so they live under non-dot names and are
    # renamed here — the escape hatch the @dotfiles comment documents.
    |> String.replace("dot_credo.exs", ".credo.exs")
    |> String.replace("app_name", assigns.app_name)
    |> String.replace("java/", "java/#{assigns.java_path}/")
    |> strip_eex()
  end

  defp strip_eex(path) do
    if String.ends_with?(path, ".eex"),
      do: String.slice(path, 0..-5//1),
      else: path
  end
end
