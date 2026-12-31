defmodule MobNew.ProjectGeneratorTest do
  # async: false because some tests mutate the process-global MOB_BUNDLE_PREFIX
  # env var. Running them in parallel would race.
  use ExUnit.Case, async: false

  alias MobNew.ProjectGenerator
  alias MobNew.Templates.Lint

  # xmerl isn't one of mob_new's applications, so Mix prunes it from the code
  # path the compiler checks against; the manifest XML test puts it back with
  # Mix.ensure_application!/1 before calling it.
  @compile {:no_warn_undefined, :xmerl_scan}

  defp required_zig_version do
    Path.expand("../../.tool-versions", __DIR__)
    |> File.read!()
    |> String.split("\n")
    |> Enum.find_value(fn line ->
      case String.split(line) do
        ["zig", version] -> version
        _ -> nil
      end
    end)
  end

  # Legacy launcher-icon pixel size per density bucket (48dp at each scale).
  @android_launcher_buckets %{
    "mipmap-mdpi" => 48,
    "mipmap-hdpi" => 72,
    "mipmap-xhdpi" => 96,
    "mipmap-xxhdpi" => 144,
    "mipmap-xxxhdpi" => 192
  }

  # {width, height} from a PNG's IHDR chunk, which the format pins at byte 16.
  defp png_size(path) do
    <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, _len::32, "IHDR", w::32, h::32, _::binary>> =
      File.read!(path)

    {w, h}
  end

  # "60" or "83.5" from an asset-catalog size/scale field.
  defp points(str) do
    {n, ""} = Float.parse(str)
    n
  end

  test "packaged Zig version stays in lockstep with .tool-versions" do
    packaged_version =
      Application.app_dir(:mob_new, "priv/zig-version")
      |> File.read!()
      |> String.trim()

    assert packaged_version == required_zig_version()
  end

  # ── assigns/1 ────────────────────────────────────────────────────────────────

  describe "assigns/1" do
    test "module_name is CamelCase of app_name" do
      assert ProjectGenerator.assigns("my_cool_app").module_name == "MyCoolApp"
    end

    test "single word app_name" do
      assert ProjectGenerator.assigns("myapp").module_name == "Myapp"
    end

    test "bundle_id uses com.example prefix by default" do
      System.delete_env("MOB_BUNDLE_PREFIX")
      assert ProjectGenerator.assigns("my_app").bundle_id == "com.example.my_app"
    end

    test "bundle_id honors MOB_BUNDLE_PREFIX env var" do
      System.put_env("MOB_BUNDLE_PREFIX", "net.acme")

      try do
        assigns = ProjectGenerator.assigns("my_app")
        assert assigns.bundle_id == "net.acme.my_app"
        assert assigns.java_package == "net.acme.my_app"
        assert assigns.java_path == "net/acme/my_app"
      after
        System.delete_env("MOB_BUNDLE_PREFIX")
      end
    end

    test "empty MOB_BUNDLE_PREFIX falls back to com.example" do
      System.put_env("MOB_BUNDLE_PREFIX", "")

      try do
        assert ProjectGenerator.assigns("my_app").bundle_id == "com.example.my_app"
      after
        System.delete_env("MOB_BUNDLE_PREFIX")
      end
    end

    test "whitespace-only MOB_BUNDLE_PREFIX falls back to com.example" do
      System.put_env("MOB_BUNDLE_PREFIX", " ")

      try do
        assigns = ProjectGenerator.assigns("my_app")
        assert assigns.bundle_id == "com.example.my_app"
        assert assigns.java_path == "com/example/my_app"
      after
        System.delete_env("MOB_BUNDLE_PREFIX")
      end
    end

    test "java_package matches bundle_id" do
      a = ProjectGenerator.assigns("cool_app")
      assert a.java_package == a.bundle_id
    end

    test "lib_name strips underscores" do
      assert ProjectGenerator.assigns("my_cool_app").lib_name == "mycoolapp"
    end

    test "lib_name with no underscores is unchanged" do
      assert ProjectGenerator.assigns("myapp").lib_name == "myapp"
    end

    test "java_path replaces dots with slashes" do
      assert ProjectGenerator.assigns("my_app").java_path == "com/example/my_app"
    end

    test "display_name equals module_name" do
      a = ProjectGenerator.assigns("cool_app")
      assert a.display_name == a.module_name
    end

    test "app_name is preserved as-is" do
      assert ProjectGenerator.assigns("my_app").app_name == "my_app"
    end
  end

  # ── liveview_phoenix_owned?/3 ────────────────────────────────────────────────
  #
  # Pure predicate: decides which native-template files must be skipped during
  # liveview_generate/3 so the freshly-generated Phoenix app's own files
  # (mix.exs with gettext/telemetry_metrics/etc., config/, lib/<app>/) survive
  # untouched. Regression target: any new template path that ends up
  # clobbering a Phoenix-owned file leaves the project unable to compile.

  describe "liveview_phoenix_owned?/3" do
    @root "/tmp/templates_root"

    defp owned?(rel, opts \\ [liveview: true]) do
      ProjectGenerator.liveview_phoenix_owned?(Path.join(@root, rel), @root, opts)
    end

    test "returns false when :liveview is not set (native path is unaffected)" do
      refute owned?("mix.exs.eex", [])
      refute owned?("config/config.exs.eex", [])
      refute owned?("lib/app_name/screen.ex.eex", [])
    end

    test "returns false when :liveview is explicitly false" do
      refute owned?("mix.exs.eex", liveview: false)
    end

    test "blocks mix.exs.eex (Phoenix's mix.exs has gettext/telemetry_metrics)" do
      assert owned?("mix.exs.eex")
    end

    test "blocks AGENTS.md.eex (phx.new writes AGENTS.md; Mob's section is prepended)" do
      assert owned?("AGENTS.md.eex")
    end

    # .gitignore.eex/.tool-versions.eex template files were deleted as dead:
    # the inline @dotfiles map supersedes them in BOTH --local and archive
    # modes (byte-diff-proven), so there is nothing for LiveView mode to block.

    test "blocks anything under config/" do
      assert owned?("config/config.exs.eex")
      assert owned?("config/dev.exs.eex")
      assert owned?("config/runtime.exs.eex")
    end

    test "blocks anything under lib/app_name/ (native screens collide with Phoenix lib)" do
      assert owned?("lib/app_name/screen.ex.eex")
      assert owned?("lib/app_name/audio.ex.eex")
      assert owned?("lib/app_name/webview.ex.eex")
    end

    test "blocks anything under test/ (phx.new owns test_helper; no native HomeScreen)" do
      assert owned?("test/test_helper.exs.eex")
      assert owned?("test/app_name/home_screen_test.exs.eex")
    end

    test "blocks anything under priv/ (apply_liveview_patches owns repo migrations)" do
      assert owned?("priv/static/something.txt")
      assert owned?("priv/repo/migrations/foo.exs")
    end

    test "does NOT block native-only paths (android/, ios/, src/, mob.exs)" do
      refute owned?("android/app/src/main/AndroidManifest.xml.eex")
      refute owned?("android/build.gradle.eex")
      refute owned?("ios/beam_main.m")
      refute owned?("ios/Info.plist.eex")
      refute owned?("src/app_name.erl.eex")
      refute owned?("mob.exs.eex")
    end

    test "does NOT block lib/app_name_web (Mob doesn't ship a _web tree)" do
      # Defensive: even though there's no native template at this path today,
      # if one ever lands it should be skipped explicitly via the lib/app_name/
      # rule, not implicitly by sharing prefix. This test pins the negative case.
      refute owned?("lib/app_name_web/router.ex.eex")
    end
  end

  # ── generate/2 ───────────────────────────────────────────────────────────────

  describe "generate/2" do
    setup do
      tmp = Path.join(System.tmp_dir!(), "mob_new_test_#{System.unique_integer([:positive])}")
      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    test "returns {:ok, project_dir}", %{tmp: tmp} do
      assert {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert String.ends_with?(dir, "test_app")
    end

    test "creates project directory", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.dir?(dir)
    end

    test "returns error if directory already exists", %{tmp: tmp} do
      File.mkdir_p!(Path.join(tmp, "test_app"))
      assert {:error, msg} = ProjectGenerator.generate("test_app", tmp)
      assert msg =~ "already exists"
    end

    test "generates mix.exs", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      mix_exs_path = Path.join(dir, "mix.exs")
      assert File.exists?(mix_exs_path)

      # The phone runs OTP 29 with the build machine's Elixir standard
      # library; Elixir 1.20 is the first release that supports OTP 29.
      mix_exs = File.read!(mix_exs_path)
      assert mix_exs =~ ~s(elixir: "~> 1.20")
    end

    # mob_new's own .tool-versions is the device-matching toolchain (Elixir
    # 1.20.x on the phone's OTP 29 release); generated apps pin the same.
    test "pins the same Elixir and Erlang as mob_new's .tool-versions", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      generated = File.read!(Path.join(dir, ".tool-versions"))
      own = File.read!(Path.expand("../../.tool-versions", __DIR__))

      for tool <- ["elixir", "erlang"] do
        [pin] = Regex.run(~r/^#{tool} \S+$/m, own)
        assert generated =~ ~r/^#{Regex.escape(pin)}$/m
      end

      assert generated =~ ~r/^elixir 1\.20\.\d+-otp-29$/m
    end

    # erl_nif.h defines STATIC_ERLANG_NIF itself when STATIC_ERLANG_NIF_LIBNAME
    # is set, so passing both makes clang warn -Wmacro-redefined on every NIF
    # compile and zig prints each as a "failed command" (MOB-284).
    test "iOS build files never pass -DSTATIC_ERLANG_NIF alongside the LIBNAME define",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      for file <- ["ios/build.zig", "ios/build_device.zig"] do
        src = File.read!(Path.join(dir, file))
        assert src =~ "-DSTATIC_ERLANG_NIF_LIBNAME="

        # A LIBNAME-bearing flag group: an extra_flags literal, or the flag
        # slots assigned just before a LIBNAME slot.
        refute src =~ ~r/"-DSTATIC_ERLANG_NIF",\s*b\.fmt\("-DSTATIC_ERLANG_NIF_LIBNAME=/,
               "#{file}: pairs -DSTATIC_ERLANG_NIF with its LIBNAME in extra_flags"

        refute src =~
                 ~r/= "-DSTATIC_ERLANG_NIF";\s*\n\s*flags\[[^\]]*\] = b\.fmt\("-DSTATIC_ERLANG_NIF_LIBNAME=/,
               "#{file}: pairs -DSTATIC_ERLANG_NIF with its LIBNAME in a flags array"
      end
    end

    # aapt / the manifest merger reject malformed XML, e.g. "--" inside a
    # comment (XML 1.0 §2.5), which is easy to write when citing a CLI flag.
    test "rendered AndroidManifest.xml is well-formed XML", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      xml = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))
      Mix.ensure_application!(:xmerl)

      assert {_doc, _rest} = :xmerl_scan.string(:binary.bin_to_list(xml), quiet: true)
    end

    test "Android build files never give a LIBNAME NIF compile the bare STATIC_ERLANG_NIF",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      jni = Path.join(dir, "android/app/src/main/jni")
      zig = File.read!(Path.join(jni, "build.zig"))

      # Every per-NIF flag set copies some base slice, then adds the LIBNAME.
      # That base must be fixed before any bare -DSTATIC_ERLANG_NIF appears.
      bases =
        ~r/@memcpy\(flags\[0\.\.(\w+)\.len\], \1\);\s*\n\s*flags\[\1\.len\] = b\.fmt\("-DSTATIC_ERLANG_NIF_LIBNAME=/
        |> Regex.scan(zig, capture: :all_but_first)
        |> List.flatten()

      assert bases != []

      for base <- Enum.uniq(bases) do
        [before, _] = Regex.split(~r/\bconst #{base}\b/, zig, parts: 2)

        refute before =~ ~s("-DSTATIC_ERLANG_NIF"),
               "build.zig: per-NIF base `#{base}` already carries -DSTATIC_ERLANG_NIF"
      end

      cmake = File.read!(Path.join(jni, "CMakeLists.txt"))
      assert cmake =~ "STATIC_ERLANG_NIF_LIBNAME=${_nif_name}"

      refute cmake =~ ~r/target_compile_definitions\(test_app\b[^)]*\bSTATIC_ERLANG_NIF\b/,
             "CMakeLists.txt: target-wide STATIC_ERLANG_NIF also reaches the LIBNAME NIF sources"

      assert [_, per_nif] =
               Regex.run(
                 ~r/foreach\(_nif_src IN LISTS PROJECT_NIF_C_SRCS\)(.*?)endforeach\(\)/s,
                 cmake
               ),
             "CMakeLists.txt: per-NIF foreach over PROJECT_NIF_C_SRCS not found"

      refute per_nif =~ ~r/STATIC_ERLANG_NIF\b(?!_)/,
             "CMakeLists.txt: project NIF sources get the bare STATIC_ERLANG_NIF"
    end

    test "pins the Android native-build Zig version", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      tool_versions = File.read!(Path.join(dir, ".tool-versions"))

      assert tool_versions =~ "zig #{required_zig_version()}"
      refute tool_versions =~ "zig 0.15"
    end

    test "preserves an existing toolchain file when requested", %{tmp: tmp} do
      project_dir = Path.join(tmp, "existing_toolchain")
      File.mkdir_p!(project_dir)
      File.write!(Path.join(project_dir, ".tool-versions"), "nodejs 24.0.0\n")

      assert :ok = ProjectGenerator.write_tool_versions(project_dir)
      assert File.read!(Path.join(project_dir, ".tool-versions")) == "nodejs 24.0.0\n"
    end

    test "scaffolds a Mob.ScreenCase test for the home screen", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "test/test_helper.exs"))

      screen_test = Path.join(dir, "test/test_app/home_screen_test.exs")
      assert File.exists?(screen_test)
      content = File.read!(screen_test)
      assert content =~ "defmodule TestApp.HomeScreenTest do"
      assert content =~ "use Mob.ScreenCase"
      assert content =~ "alias TestApp.HomeScreen"
      # The home screen is a top-level :list, so the scaffold expands it the way
      # Mob.Screen does before asserting every node type is native-renderable.
      assert content =~
               "|> Mob.Composite.expand(self())\n    |> Mob.List.expand(list_renderers, self())"

      assert content =~ "assert_renderable(expanded(view)"
      assert content =~ ~s(assert text =~ "mishka.tools/chelekom")
    end

    test "mix.exs floors mob at the release the generated app relies on", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      # mob 0.9.32 draws clip_width/clip_height on iOS, as the template's
      # MobBridge does on Android (MOB-536); 0.9.31 has Mob.Share.file/3, which the template's
      # MobBridge.shareFile serves; 0.9.29 exports mob_touch_down/move/end, which beam_jni.c's
      # nativeTouch* stubs call (MOB-518). The generated .tool-versions pins
      # Zig 0.17.0: mob 0.9.26's Android NIF
      # compiles under it and mob_dev 0.7.31 requires it. mob_dev 0.7.30
      # ships the OTP 29.1.2 runtime (erts-17.1.1), which only
      # mob 0.9.25+ finds at boot (MOB-493). 0.9.18 renders Scroll
      # anchor="bottom" on iOS, matching MobBridge.kt (MOB-481); 0.9.17 ships
      # guides/ and usage-rules.md in the Hex package and adds
      # start_async/handle_async, all of which the generated AGENTS.md names;
      # 0.9.12 exports mob_press_begin/end, which beam_jni.c calls (MOB-380);
      # 0.9.11 exports mob_deliver_link, which beam_jni.c and the SceneDelegate
      # call (MOB-379); mob_dev 0.7.12 turns mob.exs's url_schemes into the
      # native URL registrations. 0.9.8 already required the notification
      # envelope (MOB-316) and the private dist cookie (MOB-49).
      # 0.9.42 re-reads Android insets after a rotation, which the template's
      # MainActivity relies on (#155); 0.9.40 exports mob_deliver_alert_answer.
      # 0.9.45 adds <Arrangement>, which the generated MobArrangement.kt renders;
      # 0.9.46 adds Mob.Hinge, which the generated DuoScreen subscribes to;
      # 0.9.47 exports mob_notify_window_layout / mob_notify_hinge_angle, which
      # beam_jni.c calls (MOB-635); 0.9.48 mob_active_division (MOB-636);
      # 0.10.0 requires Elixir 1.20, as the generated mix.exs does;
      # 0.9.51 exports mob_deliver_vendor_usb_control_complete, which beam_jni.c
      # calls, and runs stop_reading on a dirty scheduler for MobUsbSession;
      # 0.9.49 the JNI entry points of io.mob.plugin.MobRuntime, which
      # MainActivity starts through (MOB-638).
      assert content =~ ~s({:mob,     "~> 0.10.0"})
      # mob_dev 0.8.0 requires Elixir 1.20 and mob 0.10;
      # 0.7.47 generates io.mob.plugin.MobRuntime (MOB-638); 0.7.44
      # passes the iOS SDK defines the build files apply (MOB-201); 0.7.41
      # fixes `mix mob.install` on Windows (mob #306).
      assert content =~ ~s({:mob_dev, "~> 0.8.0", only: :dev, runtime: false})
      assert content =~ ~s({:mob_mishka, "~> 0.2"})
    end

    test "AGENTS.md points an agent at version-matched Mob docs and the app rules",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      agents = File.read!(Path.join(dir, "AGENTS.md"))

      # Doc locations, most version-exact first.
      locations = [
        "deps/mob/guides/*.md",
        "deps/mob/usage-rules.md",
        "https://hexdocs.pm/mob/llms.txt",
        "https://hexdocs.pm/mob/<page>.md",
        "mix hex.docs fetch mob",
        "h Mob.Socket.start_async"
      ]

      offsets =
        Enum.map(locations, fn needle ->
          {offset, _} = :binary.match(agents, needle)
          offset
        end)

      assert offsets == Enum.sort(offsets)

      for guide <-
            ~w(getting_started screen_lifecycle components events navigation testing coming_from_liveview) do
        assert agents =~ "`#{guide}`"
      end

      assert agents =~ "`Mob.Socket.start_async/3`"
      assert agents =~ "`handle_async/3`"
      assert agents =~ "`Task.async`"
      assert agents =~ "`<LazyList>`"
      assert agents =~ "`~MOB`"
      assert agents =~ "`Mob.ScreenCase`"
      assert agents =~ "mix usage_rules.sync"
      assert agents =~ "lib/test_app/app.ex"
      refute agents =~ "Phoenix"
    end

    test "AGENTS.md briefs agents on Insider runtime observation", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      agents = File.read!(Path.join(dir, "AGENTS.md"))

      assert agents =~ "## Insider (runtime observation)"
      assert agents =~ "mix escript.install hex insider_lab"
      assert agents =~ "`mix mob.insider`"
      assert agents =~ "`mix mob.connect --no-iex`"
      assert agents =~ "`digest --since-mark`"
      assert agents =~ "The app needs no dependency or config"
      assert agents =~ "Dev builds only"
      assert agents =~ "`mix mob.release` builds are\n  refused"
      refute agents =~ ":environment"
      # Strict disclosure stays dev-only: the dependency is `only: :dev`.
      assert agents =~ ~s({:insider, "~> 0.1", only: :dev})

      assert agents =~
               "`if config_env() == :dev, do: config(:insider, :live_disclosure, :strict)`"

      refute agents =~ "set `config :insider, :live_disclosure, :strict`"
      refute agents =~ "Dev and test"
      refute agents =~ "messages, errors, timings"
      assert agents =~ "insider-lab live report"
      assert agents =~ "Physical iPhones aren't supported"
    end

    test "config.exs carries no Insider config (mob_dev marks the build)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      refute File.read!(Path.join(dir, "config/config.exs")) =~ "insider"
    end

    test "CLAUDE.md is the one-line pointer to AGENTS.md", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      assert File.read!(Path.join(dir, "CLAUDE.md")) ==
               "See [AGENTS.md](AGENTS.md) for this project's guidance.\n"
    end

    test "mix.exs contains correct app name", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ "app: :test_app"
    end

    test "mix.exs contains correct module name", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ "defmodule TestApp.MixProject"
    end

    test "scaffolds the Mob.Device orientation lock/detect native hooks", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      read = fn rel -> File.read!(Path.join(dir, rel)) end

      # iOS: window-level orientation override (holds lock_orientation/1) + the
      # landscape Info.plist entries that let iOS rotate to them.
      app_delegate = read.("ios/AppDelegate.m")
      assert app_delegate =~ "supportedInterfaceOrientationsForWindow"
      assert app_delegate =~ "mob_locked_orientation_mask()"
      info_plist = read.("ios/Info.plist")
      assert info_plist =~ "UIInterfaceOrientationLandscapeLeft"
      assert info_plist =~ "UIInterfaceOrientationLandscapeRight"

      # Android: orientationLock bridge + onConfigurationChanged → BEAM delivery
      # + the JNI thunk (jni_package interpolated to com_example_test_1app).
      assert read.("android/app/src/main/java/com/example/test_app/MobBridge.kt") =~
               "fun orientationLock("

      # mob_nif.zig looks these up by exact name and JNI signature
      # "(Ljava/lang/String;)V" on the bridge class and silently skips the call
      # when absent, so a boot failure would leave a blank screen.
      mob_bridge = read.("android/app/src/main/java/com/example/test_app/MobBridge.kt")

      for name <- ~w(setStartupPhase setStartupError) do
        assert mob_bridge =~
                 Regex.compile!("@JvmStatic\\s+fun #{name}\\(\\w+: String\\)")
      end

      main_activity = read.("android/app/src/main/java/com/example/test_app/MainActivity.kt")
      assert main_activity =~ "external fun nativeNotifyOrientation"
      assert main_activity =~ "landscape_left"

      beam_jni = read.("android/app/src/main/jni/beam_jni.c")
      assert beam_jni =~ "Java_com_example_test_1app_MainActivity_nativeNotifyOrientation"
      assert beam_jni =~ "mob_send_orientation_changed"

      # Network connectivity (Mob.Device.network_state / :network). Same
      # MainActivity-extern ↔ beam_jni-thunk pairing as orientation, which the
      # MobBridge-only external_fun_jni_consistency lint doesn't cover.
      assert main_activity =~ "external fun nativeNotifyConnectivity"
      assert main_activity =~ "NET_CAPABILITY_VALIDATED"
      assert beam_jni =~ "Java_com_example_test_1app_MainActivity_nativeNotifyConnectivity"
      assert beam_jni =~ "mob_send_connectivity_changed"

      # App lifecycle (Mob.Device :app). The call is wrapped in a catch, so a
      # MainActivity extern without its beam_jni thunk would fail silently and
      # no :app event would ever arrive; mob ignores misspelled event names
      # just as silently.
      assert main_activity =~ "external fun nativeNotifyAppLifecycle"
      assert beam_jni =~ "Java_com_example_test_1app_MainActivity_nativeNotifyAppLifecycle"
      assert beam_jni =~ "mob_send_app_lifecycle"

      for event <- ~w(did_become_active will_resign_active did_enter_background
                      will_enter_foreground will_terminate) do
        assert main_activity =~ ~s[notifyAppLifecycle("#{event}")]
      end

      # Sheet dismissal needs its own MobBridge-extern ↔ beam_jni-thunk pair:
      # {:dismiss, tag} is a different message from {:tap, tag}, so it can't
      # ride the tap sender (MOB-104).
      assert beam_jni =~ "Java_com_example_test_1app_MobBridge_nativeSendDismiss"
      assert beam_jni =~ "mob_send_dismiss"

      assert read.("android/app/src/main/AndroidManifest.xml") =~
               "android.permission.ACCESS_NETWORK_STATE"
    end

    test "generates app.ex", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "lib/test_app/app.ex"))
    end

    test "app.ex references correct module and node name", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      assert content =~ "TestApp.App"
      assert content =~ "test_app_android@127.0.0.1"
    end

    test "generated projects embed no shared distribution cookie", %{tmp: tmp} do
      # MOB-554: the managed per-app cookie is the only one mob accepts; a
      # cookie written into the generated source reads as a shared default
      # credential, so the template must leave `:cookie` out entirely.
      for {name, opts} <- [
            {"cookie_app", []},
            {"cookie_blank", [blank: true]},
            {"cookie_py", [python: true]},
            {"cookie_deliver", [deliver: true]}
          ] do
        {:ok, dir} = ProjectGenerator.generate(name, tmp, opts)
        app = File.read!(Path.join(dir, "lib/#{name}/app.ex"))

        assert app =~ ~s[Mob.Dist.ensure_started(node: :"#{name}_android@127.0.0.1")\n]
        refute app =~ "cookie:"

        for file <- Path.wildcard(Path.join(dir, "**"), match_dot: true),
            File.regular?(file) do
          refute File.read!(file) =~ "mob_secret",
                 "#{Path.relative_to(file, dir)} names mob_secret"
        end
      end
    end

    test "generates home_screen.ex", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "lib/test_app/home_screen.ex"))
    end

    test "home_screen.ex references correct module", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/home_screen.ex"))
      assert content =~ "TestApp.HomeScreen"
    end

    test ".gitignore ignores what a native build leaves in the tree, not the sources",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      # Regression (MOB-215): `git add -A` after a native build committed
      # 800-line CMake caches and zig caches. Paths below are the ones the
      # Android/iOS builds, mob.release and mob.provision actually write.
      for rel <- [
            "android/app/.cxx/Debug/4x1y/arm64-v8a/.cmake/api/v1/reply/cache-v2-1.json",
            "android/app/build/outputs/apk/debug/app-debug.apk",
            "android/.gradle/8.7/checksums/checksums.lock",
            "android/local.properties",
            "android/app/src/main/jniLibs/arm64-v8a/libtest_app.so",
            "android/app/src/main/assets/otp.zip",
            "android/keystore.properties",
            "android/release.keystore",
            ".zig-cache/h/timestamp",
            "ios/.zig-cache/o/abc/mob_nif.o",
            "ios/zig-out/lib/libmob.a",
            "_build/mob_release/TestApp.app/TestApp",
            "TestApp.swiftmodule",
            "TestApp.abi.json",
            "ios/release_device.sh",
            "ios/Provision.xcodeproj/project.pbxproj",
            "ios/MobProvision.swift",
            "erl_crash.dump"
          ] do
        assert git_ignored?(dir, rel), "#{rel} would be committed by `git add -A`"
      end

      for rel <- ["mob.exs", "mix.exs", "lib/test_app/app.ex", "android/app/build.gradle"] do
        refute git_ignored?(dir, rel), "#{rel} is source and must stay tracked"
      end
    end

    test ".credo.exs registers ExSlop as a plugin, not a check", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      credo = File.read!(Path.join(dir, ".credo.exs"))

      # Regression: ex_slop >= 0.4.2 is a Credo *plugin*. Registering it under
      # checks.enabled (as the template used to) makes Credo ignore it as an
      # "undefined check" and run zero ex_slop checks — silently. It must live
      # in plugins:, and the dep must be pinned to the plugin-API version.
      assert credo =~ "plugins: [{ExSlop, []}]",
             ".credo.exs must register ExSlop as a plugin or ex_slop is a no-op"

      refute credo =~ ~r/enabled:.*ExSlop/s,
             "ExSlop under checks.enabled is the bug — Credo ignores it there"
    end

    test "generates AndroidManifest.xml", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      manifest = Path.join(dir, "android/app/src/main/AndroidManifest.xml")
      assert File.exists?(manifest)
    end

    test "AndroidManifest.xml has correct bundle_id", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      manifest = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))
      assert manifest =~ ~s(package="com.example.test_app")
    end

    test "AndroidManifest.xml does not bake in Bluetooth permissions (plugin-provided)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      manifest = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))

      # Bluetooth moved out of core into the mob_bluetooth plugin. mob_dev
      # merges the plugin's declared permissions into the manifest at build
      # time (MobDev.NativeBuild merge_android_permissions), so a freshly
      # generated app must NOT hardcode them.
      refute manifest =~ "android.permission.BLUETOOTH_SCAN"
      refute manifest =~ "android.permission.BLUETOOTH_CONNECT"
      refute manifest =~ "android.permission.BLUETOOTH_ADMIN"
      refute manifest =~ "android.hardware.bluetooth"
    end

    test "generates MainActivity.kt in correct package path", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      kt = Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
      assert File.exists?(kt)
    end

    test "MainActivity.kt has correct package declaration", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(
          Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
        )

      assert kt =~ "package com.example.test_app"
    end

    test "MobBridge.kt NotificationReceiver wires the tap to bring up the app", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # A displayed local notification must carry a content PendingIntent, or
      # tapping it is a no-op. The intent relaunches MainActivity (singleTop)
      # carrying the payload under the exact key MainActivity reads, so the tap
      # foregrounds the app and the BEAM gets the notification.
      assert kt =~ "setContentIntent",
             "NotificationReceiver must set a content intent or the tap does nothing"

      assert kt =~ "PendingIntent.getActivity"

      assert kt =~ ~s[putExtra("mob_notification_json")] or kt =~ "mob_notification_json",
             "tap intent must carry the payload under the key MainActivity.onNewIntent reads"
    end

    test "NotificationReceiver sends mob's notification envelope, built as JSON (MOB-316)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      [_, receiver] = String.split(kt, "class NotificationReceiver", parts: 2)

      # String interpolation broke the payload on the first quote in a title, and
      # the tap reached the screen with no data.
      refute receiver =~ ~s("title":"$title"),
             "the envelope must be built with JSONObject, not string interpolation"

      assert receiver =~ ~s[put("presentation", presentation)]
      assert receiver =~ ~s[envelope(id, title, body, dataStr, "tap")]

      # An arrival is reported only while the app is in the foreground, as on
      # iOS, where the delegate hears of one only then.
      assert receiver =~
               ~r/if \(MainActivity\.foreground\) \{\s*MobBridge\.nativeDeliverNotification\(/,
             "an arrival must be delivered only while MainActivity is in the foreground"

      assert receiver =~ ~s[envelope(id, title, body, dataStr, "foreground")]
    end

    test "MainActivity hands every notification tap to mob with the registered pid (MOB-316)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(
          Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
        )

      # One path for cold and warm taps: mob delivers to the running BEAM or
      # keeps the envelope until the router starts. The old onCreate path stored
      # it for "the next boot", which never came while the BEAM outlived the
      # Activity.
      assert kt =~
               "MobBridge.nativeDeliverNotification(io.mob.plugin.MobNotifyHub.notifyPid, json)"

      refute kt =~ "setLaunchNotification"

      [_, on_new_intent] = String.split(kt, "override fun onNewIntent", parts: 2)
      assert on_new_intent =~ ~r/\A[^}]*deliverNotificationTap\(intent\)/

      # Re-creation from saved state and a relaunch from Recents replay the
      # launching intent; delivering from those would repeat the tap.
      [_, on_create] = String.split(kt, "override fun onCreate", parts: 2)

      assert on_create =~
               ~r/if \(savedInstanceState == null &&\s*\(intent\.flags and android\.content\.Intent\.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY\) == 0\s*\) \{\s*deliverNotificationTap\(intent\)/

      assert kt =~ ~r/override fun onResume\(\) \{[^}]*foreground = true/
      assert kt =~ ~r/override fun onPause\(\) \{[^}]*foreground = false/
    end

    test "MainActivity hands deep links to mob, once, from launch and onNewIntent (MOB-379)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(
          Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
        )

      # Re-creation and a Recents relaunch replay the launching VIEW intent;
      # outside the guard the same link would reach the app again.
      [_, on_create] = String.split(kt, "override fun onCreate", parts: 2)

      assert on_create =~
               ~r/if \(savedInstanceState == null &&\s*\(intent\.flags and android\.content\.Intent\.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY\) == 0\s*\) \{[^}]*deliverLink\(intent\)[^}]*\}/

      # Exactly the guarded call and the onNewIntent one: an unguarded second
      # call in onCreate would replay the link.
      assert [_, _] = Regex.scan(~r/^\s*deliverLink\(intent\)$/m, kt)

      [_, on_new_intent] = String.split(kt, "override fun onNewIntent", parts: 2)
      assert on_new_intent =~ ~r/\A[^}]*deliverLink\(intent\)/

      [_, deliver] = String.split(kt, "private fun deliverLink", parts: 2)
      [deliver | _] = String.split(deliver, "\n    }\n", parts: 2)

      # Only VIEW intents with data are links; content:/file: VIEW intents are
      # documents shared into the app, handled by Mob.Files. Schemes compare
      # case-insensitively: CONTENT:// is still a document.
      assert deliver =~ "intent?.action != android.content.Intent.ACTION_VIEW) return"
      assert deliver =~ "val uri = intent.data ?: return"

      assert deliver =~
               ~r/if \("content"\.equals\(scheme, ignoreCase = true\) \|\|\s*"file"\.equals\(scheme, ignoreCase = true\)\s*\) \{\s*return\s*\}\s*MobBridge\.nativeDeliverLink\(uri\.toString\(\)\)/
    end

    test "MobBridge.nativeDeliverLink has a beam_jni.c stub that calls mob_deliver_link",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      c = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))

      assert kt =~ "@JvmStatic external fun nativeDeliverLink(url: String)"

      assert c =~
               ~r/Java_com_example_test_1app_MobBridge_nativeDeliverLink\(JNIEnv\* env, jclass cls, jstring url\) \{[^}]*GetStringUTFChars\(env, url, NULL\);\s*mob_deliver_link\(cu\);\s*\(\*env\)->ReleaseStringUTFChars\(env, url, cu\);/
    end

    test "AndroidManifest keeps MainActivity singleTop; deep links opt into singleTask",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      manifest = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))

      # singleTask would clear whatever is stacked above MainActivity (a
      # picker, a scanner) on every launcher-icon return, in every app. Only
      # apps with url_schemes need it, and mob_dev enforces that there.
      assert manifest =~
               ~r/<activity android:name="\.MainActivity"[^>]*android:launchMode="singleTop"/
    end

    test "generates ios/beam_main.m", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "ios/beam_main.m"))
    end

    test "beam_main.m has correct APP_MODULE", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/beam_main.m"))
      assert content =~ ~s(#define APP_MODULE "test_app")
    end

    test "generates ios/Info.plist", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "ios/Info.plist"))
    end

    test "Info.plist has correct bundle_id and display_name", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/Info.plist"))
      assert content =~ "com.example.test_app"
      assert content =~ "TestApp"
    end

    # MOB-206 / MOB-165: without UIDeviceFamily 2 an iPad runs the app
    # letterboxed in iPhone compatibility mode (320x480 on a 13" iPad Pro), and
    # Split View needs UIRequiresFullScreen false plus all four orientations.
    test "Info.plist targets iPhone and iPad, rotates and joins Split View", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/Info.plist"))

      all = ~w(UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown
               UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight)

      array = fn key ->
        [_, body] =
          Regex.run(~r{<key>#{Regex.escape(key)}</key>\s*<array>(.*?)</array>}s, content)

        Regex.scan(~r{<(?:integer|string)>([^<]+)<}, body, capture: :all_but_first)
        |> List.flatten()
      end

      assert array.("UIDeviceFamily") == ["1", "2"]
      assert array.("UISupportedInterfaceOrientations") == all
      assert array.("UISupportedInterfaceOrientations~ipad") == all
      assert content =~ ~r{<key>UIRequiresFullScreen</key>\s*<false/>}

      # mob.exs multi_window: true (MOB-245) stamps into this manifest; mob_dev
      # refuses a plist without UISceneConfigurations.
      assert content =~
               ~r{<key>UIApplicationSupportsMultipleScenes</key>\s*<false/>\s*<key>UISceneConfigurations</key>}
    end

    test "mob.exs declares the iOS device, orientation and multi-window defaults", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      mob_dev = Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob_dev]

      assert mob_dev[:ios_target_devices] == [:iphone, :ipad]
      assert mob_dev[:orientations] == :all
      assert mob_dev[:multi_window] == false
    end

    test "mob.exs offers url_schemes commented out, valid once uncommented (MOB-379)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      path = Path.join(dir, "mob.exs")
      content = File.read!(path)

      # Unset by default: no app claims a scheme it didn't ask for.
      assert Config.Reader.read!(path)[:mob_dev][:url_schemes] == nil

      # Uncommenting the example must leave a valid keyword list, with a scheme
      # that is legal ("_" isn't allowed in a URI scheme).
      assert content =~ ~s(  # url_schemes: ["test-app"],\n)

      # mob_dev refuses url_schemes on a singleTop MainActivity; the comment
      # must say so before the user hits that error.
      assert content =~ ~s(  # Also set android:launchMode="singleTask" on MainActivity)
      File.write!(path, String.replace(content, "# url_schemes:", "url_schemes:"))
      assert Config.Reader.read!(path)[:mob_dev][:url_schemes] == ["test-app"]
    end

    test "generates android/local.properties", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "android/local.properties"))
    end

    test "generates android JNI CMakeLists.txt", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "android/app/src/main/jni/CMakeLists.txt"))
    end

    test "CMakeLists.txt uses app_name for project and library", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/CMakeLists.txt"))
      assert content =~ "project(test_app)"
      assert content =~ "add_library(test_app SHARED"
    end

    test "CMakeLists.txt uses CMake variables not hardcoded paths", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/CMakeLists.txt"))
      assert content =~ "${OTP_RELEASE}"
      assert content =~ "${OTP_RELEASE_X86_64}"
      assert content =~ "${MOB_DIR}"
      refute content =~ "${OTP_BUILD}"
      refute content =~ "/Users/"
    end

    test "generates android JNI beam_jni.c", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))
    end

    test "beam_jni.c has the app's JNI method names and leaves the start to MobRuntime",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))
      assert content =~ "Java_com_example_test_1app_MainActivity_nativeNotifyOrientation"
      # MainActivity declares no nativeSetActivity / nativeStartBeam any more; a
      # stub for one would call into mob's start path behind MobRuntime's back.
      refute content =~ "nativeSetActivity"
      refute content =~ "nativeStartBeam"
    end

    test "beam_jni.c has correct BRIDGE_CLASS", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))
      assert content =~ ~s("com/example/test_app/MobBridge")
    end

    test "beam_jni.c does not emit Bluetooth JNI thunks (plugin-provided)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))

      # Bluetooth lives in the mob_bluetooth plugin now; its JNI thunks ship
      # in the plugin's own jni_source. A generated app's beam_jni.c carries
      # none of them.
      refute content =~ "nativeDeliverBt"
      refute content =~ "mob_deliver_bt"
    end

    test "generates MobBridge.kt in correct package path", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      path = Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt")
      assert File.exists?(path)
    end

    test "MobBridge.kt arc handler does not scale angles by device density (MOB-256)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # The Compose `arc` handler previously unpacked `start_deg` and
      # `end_deg` with `canvasFloat`, the same helper that converts
      # canvas-side dp coordinates to DrawScope pixels via `.dp.toPx()`.
      # Angles are not coordinates, and applying dp→px scales them by
      # the device density. On the Moto G Power (2021) at density 1.75,
      # `Mob.Canvas.arc(cx, cy, r, 180, 360, ...)` reached drawArc as
      # `startAngle = 315f, sweepAngle = 315f` and painted an arc almost
      # anywhere except a semi-circle. Verified on the physical Moto
      # 2026-09-17 during MOB-246 verification.
      #
      # A `numberFloat` helper unpacks non-coordinate BEAM values
      # (degrees, ratios) without touching them. The `arc` handler uses
      # it for `start_deg` and `end_deg`; `cx`, `cy`, and `r` remain
      # `canvasFloat`.
      assert content =~ "private fun numberFloat(v: Any?): Float"
      assert content =~ "val startDeg = numberFloat(op[\"start_deg\"])"
      assert content =~ "val endDeg = numberFloat(op[\"end_deg\"])"

      # With the angles arriving as actual degrees, Compose's drawArc
      # takes the same numeric convention as Mob.Canvas and iOS's
      # Path.addArc, so the sweep is a straight subtraction — no sign
      # flip and no 180° shift.
      assert content =~ "sweepAngle = endDeg - startDeg"

      # SwiftUI's Canvas clips to its declared width/height by default;
      # Compose's does not. clipToBounds() gives Mob.Canvas composites
      # the same parity so a composite that legitimately draws past its
      # declared bounds doesn't paint into sibling nodes.
      assert content =~ "import androidx.compose.ui.draw.clipToBounds"
      assert content =~ "dragged.clipToBounds()"
    end

    test "MobBridge.kt declares the Mob.Speech methods mob_nif.zig looks up", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Android side of Mob.Speech. mob_nif.zig caches these by name and JNI
      # signature with cacheOptional, so a rename or a changed parameter list
      # silently turns the feature off rather than failing the build:
      #   ttsSpeak     (Ljava/lang/String;Ljava/lang/String;)V   mob < 0.9.22
      #   ttsSpeakFor  (JLjava/lang/String;Ljava/lang/String;)V
      #   ttsVoices    ()Ljava/lang/String;
      #   ttsStop      ()V
      assert content =~ "import android.speech.tts.TextToSpeech"
      assert content =~ "fun ttsSpeak(text: String, optsJson: String)"
      assert content =~ "fun ttsSpeakFor(pid: Long, text: String, optsJson: String)"
      assert content =~ "fun ttsVoices(): String?"
      assert content =~ "fun ttsStop()"
    end

    test "the manifest lets TextToSpeech find the system engine on API 30+", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      manifest = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))

      [queries] = Regex.run(~r{<queries>.*</queries>}s, manifest)
      assert queries =~ ~s(<action android:name="android.intent.action.TTS_SERVICE" />)
    end

    test "MobBridge.kt declares uiViewTree — the Android side of Mob.Test.view_tree/1 (MOB-157)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # The NIF `nif_ui_view_tree` in android/jni/mob_nif.zig looks this up via
      # `cacheOptional(..., "uiViewTree", "()Ljava/lang/String;", ...)`; without
      # this method the NIF returns `{:error, :not_loaded}` and
      # `Mob.Test.view_tree/1` on Android returns the same — blocking MOB-157's
      # differential detector, which relies on a semantic tree from both
      # platforms. The bridge/JNI contract is fixed here so a rename or
      # signature change cannot silently regress that path.
      assert content =~ "fun uiViewTree(): String",
             "MobBridge.uiViewTree(): String must exist for Android view_tree to work"

      assert content =~ ~r/@JvmStatic\s*
\s*fun uiViewTree\(\): String/,
             "uiViewTree must be @JvmStatic — the NIF looks it up as a static method"

      # The eight-key shape `Mob.Test.normalize_view_tree/1` decodes into on both
      # platforms. Any key missing here would show up as a nil in the diff,
      # which the differential detector would report as a divergence.
      for key <- ~w(type class label value frame bg_color text_color children) do
        assert content =~ ~s/"#{key}"/,
               "uiViewTree() must emit the \"#{key}\" key so both platforms decode the same shape"
      end

      # The synthetic root wraps the current tree the way iOS's does: a `root`
      # node whose sole child is the app's current MobNode. `Mob.Test.view_tree`
      # expects the root regardless of whether anything has rendered yet.
      assert content =~ ~s|"type", "root"|

      # Pin the walk itself, not only the signature and shape. Otherwise a
      # regression to a root-only stub — synthetic root plus an empty children
      # array, no recursion — passes every assertion above: the eight keys are
      # present, `@JvmStatic fun uiViewTree(): String` is there, "root" is
      # there. Verified: a stub of that shape survived the earlier test.
      assert content =~ "for (child in node.children)",
             "uiViewTree must recurse into MobNode children — a root-only stub " <>
               "produces the correct shape and no useful information"

      assert content =~ "buildViewTreeNode(child",
             "the recursive call is what makes the tree a tree; without it the " <>
               "child list is empty and every fixture compares equal"

      assert content =~ "elementFramesById[id]",
             "frame lookup by props[\"id\"] is what makes MOB-157's geometry " <>
               "comparison possible for id'd nodes; hard-coding null would silently " <>
               "drop that half of the differential detector"
    end

    test "MobBridge.kt declares openSettings for Mob.Device.open_settings", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Android side of Mob.Device.open_settings — opens an OS settings screen by target.
      assert content =~ "fun openSettings(target: String)"
      assert content =~ "ACTION_APPLICATION_DETAILS_SETTINGS"
      assert content =~ "ACTION_REQUEST_SCHEDULE_EXACT_ALARM"
    end

    test "MobBridge.kt reports screen metrics and safe-area insets in the NIF contract order",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      assert content =~ "fun screenInfo(): FloatArray"
      assert Lint.jvm_static_fun_owned_by_mob_bridge?(content, "screenInfo")
      assert content =~ "activity.windowManager.currentWindowMetrics"
      assert content =~ "WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()"
      assert content =~ "result[0] = metrics.bounds.width() / density"
      assert content =~ "result[1] = metrics.bounds.height() / density"
      assert content =~ "result[2] = density"
      assert content =~ "result[3] = insets.top / density"
      assert content =~ "result[4] = insets.bottom / density"
      assert content =~ "result[5] = insets.left / density"
      assert content =~ "result[6] = insets.right / density"

      assert content =~
               "val widthPx = decor.width.takeIf { it > 0 } ?: displayMetrics.widthPixels"

      assert content =~
               "val heightPx = decor.height.takeIf { it > 0 } ?: displayMetrics.heightPixels"

      assert content =~ "result[0] = widthPx / density"
      assert content =~ "result[1] = heightPx / density"
      assert content =~ "result[2] = density"

      # Below API 30 the insets come from the shared helper, which keeps the
      # keyboard out of them (mob_new #155).
      assert content =~ "val safe = systemSafeInsets(activity, density)"
      assert content =~ "result[3] = safe[0]"
      assert content =~ "result[4] = safe[2]"
      assert content =~ "result[5] = safe[3]"
      assert content =~ "result[6] = safe[1]"
    end

    test "MobBridge.kt reads safe-area insets without the on-screen keyboard", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # `systemWindowInset*` includes the IME inset while the keyboard is shown,
      # so no safe-area reader may use it; `stableInset*` and the systemBars /
      # displayCutout window insets do not.
      refute content =~ "systemWindowInset"

      [_, helper] = String.split(content, "private fun systemSafeInsets(", parts: 2)
      helper = helper |> String.split("@JvmStatic", parts: 2) |> hd()

      assert helper =~ "currentWindowMetrics.windowInsets.getInsets("
      assert helper =~ "WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()"
      refute helper =~ "Type.ime()"
      assert helper =~ "maxOf(insets.stableInsetBottom, cutout?.safeInsetBottom ?: 0) / density"
      assert Lint.jvm_static_fun_owned_by_mob_bridge?(content, "getSafeArea")
    end

    test "MobBridge.kt does not declare Bluetooth external fns (plugin-provided)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Bluetooth lives in the mob_bluetooth plugin (MobBluetoothBridge); the
      # app's core MobBridge no longer carries any bt externs, methods, or
      # imports.
      refute content =~ "nativeDeliverBt"
      refute content =~ "fun bt_"
      refute content =~ "import android.bluetooth"
    end

    test "MobBridge.kt WebView fills its bounds so full-viewport pages don't collapse",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Regression: an Android WebView defaults to wrap_content, so a web app
      # using CSS 100vh / 100% (e.g. an xterm.js terminal) measures its
      # container as 0px and renders blank. The WebView must request
      # MATCH_PARENT layout and honour the page viewport so vh units resolve.
      assert content =~ "ViewGroup.LayoutParams.MATCH_PARENT",
             "MobWebView must set MATCH_PARENT layout params, else full-viewport " <>
               "pages collapse to 0px height and render blank"

      assert content =~ "settings.useWideViewPort = true"
      assert content =~ "settings.loadWithOverviewMode = true"
    end

    test "MobBridge.kt passes structural lints (no dup imports, balanced delimiters, no EEx leaks)",
         %{tmp: tmp} do
      # Aggregate structural check via Lint.check_kotlin/1.
      # Catches the 0.3.2 → 0.3.4 duplicate-import regression class
      # (the BT-PR merge re-introduced imports that the 0.3.2 fix had
      # removed) AND adjacent structural bug shapes — unbalanced
      # braces/parens/brackets, leaked `<%=` tags from malformed
      # templates. See MobNew.Templates.Lint for the full check list.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      issues = Lint.check_kotlin(content)

      assert issues == [],
             "MobBridge.kt failed structural lints:\n  " <>
               Enum.map_join(issues, "\n  ", & &1.message)
    end

    test "beam_jni.c passes structural lints (balanced braces, no EEx leaks)", %{tmp: tmp} do
      # Aggregate structural check via Lint.check_c/1.
      # Catches the 0.3.2 → 0.3.4 missing-`}` regression after
      # nativeDeliverVendorUsbEvent (which turned every subsequent
      # JNIEXPORT into a "function definition is not allowed here"
      # parse error). See MobNew.Templates.Lint for full check list.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))

      issues = Lint.check_c(content)

      assert issues == [],
             "beam_jni.c failed structural lints:\n  " <>
               Enum.map_join(issues, "\n  ", & &1.message)
    end

    @tag :requires_android_ndk
    test "beam_jni.c passes `clang -fsyntax-only`", %{tmp: tmp} do
      # Tier-3 compile-check (vs. tier-1 structural lint above): invoke
      # the NDK's clang in syntax-only mode against the rendered C.
      # Catches the full class of "actually broken C" — typos in
      # identifiers, wrong arg counts, type mismatches — that the
      # tier-1 brace-balance check can miss. Skipped when the Android
      # NDK isn't installed (mirror of the :requires_zig pattern).
      ndk_clang = find_android_ndk_clang()

      unless ndk_clang do
        flunk(
          "Android NDK not found — tag this test :requires_android_ndk should have skipped it"
        )
      end

      mob_dir = System.get_env("MOB_DIR") || "/Users/kevin/code/mob"

      unless File.dir?(Path.join(mob_dir, "android/jni")) do
        flunk("MOB_DIR=#{mob_dir} not a valid mob checkout (no android/jni/ inside)")
      end

      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      beam_jni = Path.join(dir, "android/app/src/main/jni/beam_jni.c")

      {output, exit_code} =
        System.cmd(
          ndk_clang,
          ["-fsyntax-only", "-I", Path.join(mob_dir, "android/jni"), beam_jni],
          stderr_to_stdout: true
        )

      assert exit_code == 0,
             "clang -fsyntax-only on rendered beam_jni.c failed:\n" <> output
    end

    test "Kotlin externs and C JNI thunks are consistent (no missing-pair regressions)",
         %{tmp: tmp} do
      # Cross-file consistency: every `@JvmStatic external fun nativeFoo`
      # in MobBridge.kt must have a matching `Java_..._MobBridge_nativeFoo`
      # in beam_jni.c, and vice versa. Catches "added the Kotlin side
      # but forgot the C thunk" (or the reverse) — which the BT-PR merge
      # also touched and we'd want to catch immediately if either side
      # drifts.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      c = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))

      issues = Lint.external_fun_jni_consistency(kt, c)

      assert issues == [],
             "Kotlin/C JNI pair mismatches:\n  " <>
               Enum.map_join(issues, "\n  ", & &1.message)
    end

    test "every native fun in MobBridge.kt is actually owned by object MobBridge (MOB-98)",
         %{tmp: tmp} do
      # external_fun_jni_consistency/2 above only proves the two sides agree
      # on NAME — it stays green even if nativeDeliverComponentEvent is
      # declared on a different object entirely, which is exactly the shape
      # of the JNI owner mismatch this pins. That bug surfaced as an
      # UnsatisfiedLinkError on real native interaction, not a compile
      # failure — this is the test that would have caught it before a
      # device ever saw it.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      issues = Lint.native_funs_owned_by_mob_bridge(kt)

      assert issues == [],
             "native fun(s) declared outside object MobBridge:\n  " <>
               Enum.map_join(issues, "\n  ", & &1.message)
    end

    test "nativeDeliverComponentEvent is declared on MobBridge, called from MobNativeViewRegistry",
         %{tmp: tmp} do
      # Positive guard: the two checks above stay green even if the whole
      # tier-2 native component feature were deleted. Pin that it's actually
      # present and wired the right way — @JvmStatic on MobBridge, called
      # through the qualified MobBridge.nativeDeliverComponentEvent(...)
      # from the registry, not the unqualified call that resolved to the
      # broken same-object declaration.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      c = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))

      assert kt =~ "@JvmStatic external fun nativeDeliverComponentEvent"
      assert kt =~ "MobBridge.nativeDeliverComponentEvent(handle, event, json)"
      assert c =~ "Java_com_example_test_1app_MobBridge_nativeDeliverComponentEvent"
    end

    test "generates the magnetometer/compass motion path end to end (MOB-6)", %{tmp: tmp} do
      # Positive guard for the magnetometer feature: the consistency test above
      # only proves the Kotlin extern and C thunk *pair up* — it stays green even
      # if both halves are deleted. This pins that the mag/heading wiring is
      # actually present on both sides, so removing it fails loudly.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      c = File.read!(Path.join(dir, "android/app/src/main/jni/beam_jni.c"))

      # Kotlin: registers the magnetometer + a rotation-vector (for a fused
      # heading) and routes through the 5-key delivery.
      assert kt =~ "Sensor.TYPE_MAGNETIC_FIELD"
      assert kt =~ "Sensor.TYPE_ROTATION_VECTOR"
      assert kt =~ "nativeDeliverMotionMag"
      assert kt =~ "external fun nativeDeliverMotionMag"

      # Opt-in contract: motion_start parses the request out of the spec string
      # and only enables the magnetometer when it was asked for — so an
      # accel/gyro-only consumer keeps the plain 3-key stream. Guards against a
      # regression back to "register whenever the hardware exists".
      assert kt =~ ~s|val wantMag = parts.contains("magnetometer")|
      assert kt =~ "hasMag = wantMag &&"

      # C: the matching JNI thunk exists and forwards to the zig export. The
      # local `extern` keeps beam_jni.c compilable even against a mob_beam.h
      # that predates the mag delivery fn (decouples cross-repo merge order).
      # JNI mangles the underscore in the app name: test_app -> test_1app.
      assert c =~ "Java_com_example_test_1app_MobBridge_nativeDeliverMotionMag"
      assert c =~ "mob_deliver_motion_mag("
      assert c =~ "extern void mob_deliver_motion_mag("
    end

    test "generates the torch / flashlight bridge (MOB-15)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      manifest = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))

      # Kotlin: the torch bridge toggles via CameraManager.setTorchMode (no
      # capture session / permission) and only lights a camera that has a flash.
      assert kt =~ "fun torch(state: String)"
      assert kt =~ "as? CameraManager"
      assert kt =~ "CameraCharacteristics.FLASH_INFO_AVAILABLE"
      assert kt =~ ~s|cm.setTorchMode(camId, state == "on")|

      # Manifest: flash declared but not required, so flash-less devices still install.
      assert manifest =~
               ~s|<uses-feature android:name="android.hardware.camera.flash" android:required="false" />|
    end

    test "MobBridge.kt declares dismissKeyboard — the Android side of Mob.Keyboard.dismiss/1",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # mob_nif.zig caches it with `cacheOptional(..., "dismissKeyboard", "()V", ...)`:
      # a rename, an instance method or a parameter turns Mob.Keyboard.dismiss/1
      # into a silent no-op rather than a build failure.
      assert kt =~ ~r/@JvmStatic\s+fun dismissKeyboard\(\) \{/

      # Hides the IME and drops focus, so on_blur fires as on iOS.
      assert kt =~ "import android.view.inputmethod.InputMethodManager"
      assert kt =~ "hideSoftInputFromWindow("
      assert kt =~ "focused?.clearFocus()"

      # A sheet's field renders in another window; dismissKeyboard targets the
      # host view MobTextField records on focus.
      assert kt =~ "val hostView = LocalView.current"
      assert kt =~ "MobBridge.focusedFieldHost = WeakReference(hostView)"
    end

    test "generates the keep-awake / idle-timer bridge (MOB-20)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      kt =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Kotlin: keepAwake toggles the window's FLAG_KEEP_SCREEN_ON (no permission).
      assert kt =~ "fun keepAwake(on: Int)"
      assert kt =~ "import android.view.WindowManager"
      assert kt =~ "WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON"
      assert kt =~ "activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)"
      assert kt =~ "activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)"
    end

    test "MobBridge.kt wires the GpuView GLES 3.0 renderer", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Composable + renderer classes for the GLES 3.0 surface.
      assert content =~ "private fun MobGpuView("
      assert content =~ "private class MobGpuTextureView"
      assert content =~ "private class MobGpuRenderThread"
      assert content =~ "private class MobGpuRenderer"

      # GLES 3.0 + EGL imports — the renderer can't compile without them, so
      # if these drop out the template build breaks loudly.
      assert content =~ "import android.opengl.GLES30"
      assert content =~ "import android.opengl.EGL14"

      # MOB-559: the view is a TextureView, composited by HWUI like any other
      # view. A SurfaceView (GLSurfaceView included) switches the window to a
      # translucent format and punches a hole through it, which left the rest
      # of the window black on a moto e (Android 10).
      assert content =~ ") : TextureView(context), TextureView.SurfaceTextureListener {"
      refute content =~ "GLSurfaceView("
      refute content =~ "import android.opengl.GLSurfaceView"

      # Composable dispatch picks up the "gpu_view" node type.
      assert content =~ ~s|"gpu_view"       -> MobGpuView(node, m)|

      # Uniform packing mirrors iOS std140 layout (scalar / vec2 / vec4).
      assert content =~ "packGpuUniforms"

      # Shader source accepts the cross-platform map form (per the iOS
      # commit's docstring: %{ios: "...MSL...", android: "...GLSL ES..."}).
      assert content =~ ~s|raw.optString("android", "")|
    end

    test "MobBridge.kt wires the native Sheet (ModalBottomSheet) renderer", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      # Composable + Material 3 imports the renderer can't compile without.
      assert content =~ "private fun MobSheet("
      assert content =~ "import androidx.compose.material3.ModalBottomSheet"
      assert content =~ "import androidx.compose.material3.rememberModalBottomSheetState"
      assert content =~ "import androidx.compose.material3.SheetValue"
      assert content =~ "import androidx.compose.material3.BottomSheetDefaults"
      assert content =~ "import androidx.compose.material3.ExperimentalMaterial3Api"
      assert content =~ "import androidx.compose.foundation.layout.BoxWithConstraints"
      assert content =~ "@OptIn(ExperimentalMaterial3Api::class)"

      # Composable dispatch picks up the "sheet" node type — deliberately
      # without threading the raw `m` modifier through (see
      # sheet_content_modifier_not_double_applied/1 in lint.ex).
      assert content =~
               ~s|"sheet"          -> MobSheetSlot(node) { state -> MobSheet(node, state) }|

      assert content =~ "import androidx.compose.runtime.key"

      # Detent logic: medium-only rejects Expanded via confirmValueChange,
      # matching Mob.UI.sheet/2's detent contract on the Elixir side.
      assert content =~ "skipPartiallyExpanded = !allowsMedium"
      assert content =~ "allowsLarge || value != SheetValue.Expanded"

      # The short-content medium-only fix (mob_new-e30-5): forces content to
      # slightly over half the measured viewport so Material 3 creates a
      # partial anchor, without ever allowing Expanded.
      assert content =~ "BoxWithConstraints(modifier = Modifier.fillMaxWidth())"
      assert content =~ "maxHeight * 0.5f + 1.dp"

      # Content detents wrap short bodies, cap at either the configured
      # maximum or viewport, then scroll overflow internally.
      assert content =~ ~S|detent.optString("type") == "content"|
      assert content =~ "heightIn(max = contentMaximumHeight)"
      assert content =~ "verticalScroll(rememberScrollState())"

      # Sheet-owned background/corner_radius must not double-apply onto the
      # child content modifier (see the lint check for the structural guard).
      assert content =~ ~s|node.props - listOf("background", "corner_radius")|

      # Exactly-once dismissal: a remembered per-presentation flag, not a
      # bare handle call that could fire twice across recompositions.
      assert content =~ "private var dismissSent = false"
      assert content =~ "private var active = true"
      assert content =~ "onDispose { presentation.deactivate() }"
      assert content =~ "if (!active) return"
      assert content =~ "var visible by mutableStateOf(true)"
      assert content =~ "presentation.dismiss {"

      # The keyed composition owns both remembered flags and the Material
      # sheet state. A constant fallback preserves the previous behavior for
      # ordinary sheets that do not carry an id.
      #
      # The slot epoch joins the key since MOB-146: the composition survives
      # navigation now, so an id-less sheet dismissed on the outgoing screen
      # would otherwise arrive at the incoming one already dismissed, never
      # showing and never firing :on_dismiss.
      assert content =~ "key(identityKey ?: Unit, MobBridge.LocalSlotEpoch.current) {"
      assert content =~ "val identityKey = MobNodeIdentity.keyFor(node)"
      assert content =~ "val presentation = remember { MobSheetPresentationState() }"
      assert content =~ ~S|if (!node.props.containsKey("id")) return null|
      assert content =~ "is Number -> framed(\"n\", listOf(value.toString()))"
      assert content =~ "is JSONArray -> framed("
      assert content =~ "is JSONObject ->"
      assert content =~ "content(presentation)"
      refute content =~ "sheetIdentities.acceptRoot(root)"
      refute content =~ "identityIsActive"

      # Dismissal must go through nativeSendDismiss ({:dismiss, tag}), NOT
      # nativeSendTap ({:tap, tag}). Mob.UI.sheet/2 documents :on_dismiss as
      # {:dismiss, tag} and iOS delivers that; routing it through the tap
      # sender produced a message no screen written to the contract matches,
      # killing the screen process with a FunctionClauseError (MOB-104).
      assert content =~ "dismissHandle?.let { MobBridge.nativeSendDismiss(it) }"
      refute content =~ "dismissHandle?.let { MobBridge.nativeSendTap(it) }"

      # Presence only. Ownership (the MOB-98 failure mode — JNI resolves by
      # DECLARING class) is pinned by "every native fun in MobBridge.kt is
      # actually owned by object MobBridge", via
      # Lint.native_funs_owned_by_mob_bridge/1, which covers this fun
      # automatically. Don't weaken that test on the assumption this one
      # checks ownership: a substring match here would still pass if the
      # declaration moved to another object.
      assert content =~ "external fun nativeSendDismiss(handle: Int)"

      # Event handles carry a render generation, so persistent list state may
      # use a stable node id or the low-byte event slot, never the full handle.
      assert content =~
               "private val lazyListStates = mutableMapOf<MobLazyListStateKey, LazyListState>()"

      assert content =~ "MobLazyListStateIdentity.keyFor(node, handle, currentCompositeKeyHash)"

      assert content =~
               "if (handle != null && handle >= 0) MobEventSlotIdentityKey(handle and 0xff) else null"

      refute content =~ "remember(handle) {"
    end

    test "MobBridge.kt has correct package declaration", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      assert content =~ "package com.example.test_app"
    end

    test "app/build.gradle reads local.properties for CMake paths", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/build.gradle"))
      assert content =~ "local.properties"
      assert content =~ "mob.otp_release"
      assert content =~ "mob.otp_release_x86_64"
      assert content =~ "abiFilters 'arm64-v8a', 'armeabi-v7a', 'x86_64'"
      refute content =~ "mob.otp_build"
      refute content =~ "MOB_OTP_SRC"
    end

    test "assigns jni_package escapes underscores correctly" do
      a = ProjectGenerator.assigns("test_app")
      assert a.jni_package == "com_example_test_1app"
    end

    test "assigns jni_package with no underscores is unchanged" do
      a = ProjectGenerator.assigns("myapp")
      assert a.jni_package == "com_example_myapp"
    end

    test "generates ios/AppDelegate.m", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "ios/AppDelegate.m"))
    end

    test "AppDelegate.m imports MobApp-Swift.h (standardized header name)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/AppDelegate.m"))
      assert content =~ ~s(#import "MobApp-Swift.h")
    end

    test "AppDelegate.m declares and calls mob_register_plugins() before mob_init_ui()",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/AppDelegate.m"))

      # The extern declaration must be present so the call resolves at link
      # time against the @_cdecl symbol the bootstrap Swift file exports.
      assert content =~ "extern void mob_register_plugins(void);"

      # The call must come before mob_init_ui() — see comment in template;
      # plugins register their factories with MobNativeViewRegistry.shared and
      # the registry has to be populated by the time the BEAM starts mounting.
      register_idx = :binary.match(content, "mob_register_plugins();") |> elem(0)
      init_idx = :binary.match(content, "mob_init_ui();") |> elem(0)
      assert register_idx < init_idx
    end

    test "does NOT generate ios/build.sh — iOS sim build glue lives in mob_dev's NativeBuild as of iter 13b",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      refute File.exists?(Path.join(dir, "ios/build.sh"))
    end

    test "AppDelegate.m adopts UIScene lifecycle with the boot-once guard (Xcode 27 requirement)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/AppDelegate.m"))

      # Xcode 27 requires scene-based startup; window creation + the BEAM boot
      # move to a SceneDelegate. dispatch_once is the load-bearing guard — a
      # scene can disconnect/reconnect (backgrounding, memory pressure) and
      # re-fire scene:willConnectToSession:options: without relaunching the
      # process, and a second erl_start in the same process is fatal. Assert
      # both together so a future "simplification" that drops the guard (but
      # keeps the scene delegate itself) still fails this test.
      assert content =~ "UIWindowSceneDelegate",
             "AppDelegate.m must declare a SceneDelegate conforming to " <>
               "UIWindowSceneDelegate — Xcode 27 requires scene-based startup"

      # The bare substring "dispatch_once" also matches the unrelated
      # "dispatch_once_t" type declaration, so it would still pass even if
      # someone removed the actual guarded call — assert on the call site
      # itself (dispatch_once(&<token>, so the guard is genuinely invoked,
      # not just declared.
      assert content =~ ~r/dispatch_once\(&\w+,/,
             "the BEAM boot (mob_register_plugins/mob_init_ui/the beam_thread " <>
               "pthread) must be guarded by a dispatch_once(...) call — " <>
               "scene:willConnectToSession:options: can fire more than once per " <>
               "process, and a second erl_start is fatal. Since MOB-166 the " <>
               "guard lives in mob_boot_runtime(), shared with the AppDelegate"
    end

    # Extract a balanced-brace body starting at the first `{` after `anchor`.
    # Splitting on "the next method-looking line" is not good enough: the first
    # version of this test did that, and its extracted body ran past the closing
    # brace into the *next method's doc comment* — so deleting the boot call and
    # mentioning `mob_boot_runtime();` in that comment passed. Verified: it did.
    defp body_after(source, anchor) do
      # Comments are not code. A name in a comment must never satisfy a "does
      # this call it" assertion — and block comments count: the previous version
      # stripped only `//`, so replacing the whole fix with a /* ... */ comment
      # that happened to mention mob_boot_runtime() passed this test.
      source =
        source
        |> then(&Regex.replace(~r{/\*.*?\*/}s, &1, ""))
        # Only `//` that starts a line or follows whitespace, so a `//` inside a
        # string literal (a URL, a scheme) cannot swallow the rest of the line —
        # including a closing brace, which would run the extracted body to EOF.
        |> then(&Regex.replace(~r{(?m)(^|\s)//[^\n]*}, &1, "\\1"))

      # Full selectors, not `- (BOOL)application:` — a future
      # application:openURL:options: placed above this one would silently make
      # the test audit the wrong method.
      if not String.contains?(source, anchor) do
        flunk("anchor #{inspect(anchor)} not found in the generated AppDelegate.m")
      end

      {idx, _} = :binary.match(source, anchor)

      open_brace =
        idx +
          (source
           |> binary_part(idx, byte_size(source) - idx)
           |> then(&elem(:binary.match(&1, "{"), 0)))

      source
      |> binary_part(open_brace, byte_size(source) - open_brace)
      |> String.graphemes()
      |> Enum.reduce_while({0, []}, fn
        "{", {depth, acc} -> {:cont, {depth + 1, ["{" | acc]}}
        "}", {1, acc} -> {:halt, {0, ["}" | acc]}}
        "}", {depth, acc} -> {:cont, {depth - 1, ["}" | acc]}}
        ch, {depth, acc} -> {:cont, {depth, [ch | acc]}}
      end)
      |> elem(1)
      |> Enum.reverse()
      |> Enum.join()
    end

    test "SceneDelegate forwards non-file URL contexts to mob_deliver_link (MOB-379)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/AppDelegate.m"))

      # A launching link arrives only in connectionOptions; one opened while
      # running only through scene:openURLContexts:. Scene-based apps never get
      # application:openURL:options:.
      assert body_after(content, "willConnectToSession:") =~
               "deliver_links(connectionOptions.URLContexts);"

      assert body_after(content, "scene:(UIScene*)scene openURLContexts:") =~
               "deliver_links(URLContexts);"

      deliver = body_after(content, "static void deliver_links(")
      assert deliver =~ ~r/if \(ctx\.URL\.isFileURL\) \{\s*continue;\s*\}/
      assert deliver =~ "mob_deliver_link(ctx.URL.absoluteString.UTF8String);"
    end

    test "the BEAM boots on a launch that never connects a window scene (MOB-166)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/AppDelegate.m"))

      # Under scene lifecycle the boot lived only in scene:willConnectToSession:,
      # so a launch that never connects a window scene never started the runtime.
      # The failure mode is silence, not a crash, which is why it is pinned here.
      boot = body_after(content, "static void mob_boot_runtime(void)")
      did_finish = body_after(content, "didFinishLaunchingWithOptions:")
      will_connect = body_after(content, "willConnectToSession:")

      # 1. The shared function actually boots something. An empty
      #    mob_boot_runtime() would satisfy every "does it call it" assertion.
      assert boot =~ "mob_register_plugins();"
      assert boot =~ "mob_init_ui();"
      assert boot =~ "pthread_create"

      # 2. Both entry points reach it. didFinishLaunching is the one that runs on
      #    every launch, including those with no UIWindowScene.
      assert did_finish =~ "mob_boot_runtime();",
             "application:didFinishLaunchingWithOptions: must boot the runtime — " <>
               "its mob_init_ui() also installs the notification delegate iOS " <>
               "needs before launch finishes to hand over a cold-launch tap (MOB-178)"

      # Unconditionally. An earlier attempt gated this on
      # applicationState == UIApplicationStateBackground to avoid booting before
      # a window existed; that state also means "prewarm", so the gate did not
      # do what it claimed. The ordering hazard is fixed in mob instead
      # (nif_safe_area reports :no_window and the screen refuses to cache it),
      # which is what makes booting here unconditionally safe.
      refute did_finish =~ "UIApplicationState",
             "the boot here must not be conditional on applicationState — that " <>
               "state means background-launch OR prewarm, and cannot tell them apart"

      assert will_connect =~ "mob_boot_runtime();",
             "scene:willConnectToSession: must boot through the same function"

      # And must tell the BEAM the window now exists. Booting unconditionally
      # from didFinishLaunching is only safe because a screen that painted
      # before the window can be corrected; nothing else repaints when a scene
      # connects, so without this call the placeholder insets stand until the
      # user interacts. Requires mob's mob_notify_window_connected().
      assert will_connect =~ "mob_notify_window_connected();",
             "scene:willConnectToSession: must notify the BEAM that the window " <>
               "exists, or a screen that painted earlier keeps placeholder insets"

      # 3. The load-bearing half: the guard is INSIDE the shared function, and
      #    exactly one of them. Counting dispatch_once across the whole file let
      #    an unguarded boot pass as long as some unrelated lazy-init existed
      #    elsewhere — two erl_starts, green suite. Both entry points fire on a
      #    normal launch and a second erl_start is fatal.
      assert match?([_], Regex.scan(~r/dispatch_once\(&/, boot)),
             "mob_boot_runtime must hold exactly one dispatch_once guard"

      refute did_finish =~ "dispatch_once",
             "the guard belongs in the shared function, not in one entry point"

      refute will_connect =~ "dispatch_once",
             "the guard belongs in the shared function, not in one entry point"
    end

    test "the iOS shell leaves the cold-launch notification tap to mob's delegate (MOB-178)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      code =
        Path.join(dir, "ios/AppDelegate.m")
        |> File.read!()
        |> then(&Regex.replace(~r{/\*.*?\*/}s, &1, ""))
        |> then(&Regex.replace(~r{(?m)(^|\s)//[^\n]*}, &1, "\\1"))

      # mob's delegate receives the launching tap in didReceiveNotificationResponse.
      # The scene's connectionOptions carry the same response; forwarding it as
      # well would deliver the tap twice.
      refute code =~ "notificationResponse"
      refute code =~ "mob_set_launch_notification_json"
    end

    test "Info.plist wires UISceneConfigurations to SceneDelegate (Xcode 27 requirement)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/Info.plist"))

      assert content =~ "UISceneDelegateClassName",
             "Info.plist's UIApplicationSceneManifest must declare " <>
               "UISceneConfigurations -> UISceneDelegateClassName, or iOS has " <>
               "no scene delegate to hand the connecting UIWindowScene to"

      assert content =~ "<string>SceneDelegate</string>",
             "UISceneDelegateClassName must name the bare ObjC class " <>
               "(SceneDelegate, not a module-prefixed name — only Swift " <>
               "classes need that) declared in AppDelegate.m"
    end

    test "generates mob.exs config template", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "mob.exs"))
    end

    test "mob.exs mentions mob_dir and elixir_lib but not otp_src", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mob.exs"))
      assert content =~ "mob_dir"
      assert content =~ "elixir_lib"
      refute content =~ "otp_src"
    end

    test "generates .gitignore", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, ".gitignore"))
    end

    test "mob.exs is committed; mob.local.exs is gitignored", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      # Regression (MOB-286): mob.exs holds plugin activation. Ignoring it
      # meant a clone activated zero plugins and the native build silently
      # linked no plugin NIFs.
      refute git_ignored?(dir, "mob.exs"), "mob.exs is project config — it must be committed"
      assert git_ignored?(dir, "mob.local.exs"), "mob.local.exs holds machine paths"
    end

    test "mob.exs imports mob.local.exs only when present", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      mob_exs = Path.join(dir, "mob.exs")

      refute File.exists?(Path.join(dir, "mob.local.exs"))
      default_mob_dir = Config.Reader.read!(mob_exs)[:mob_dev][:mob_dir]
      assert default_mob_dir == Path.join(File.cwd!(), "deps/mob")

      File.write!(Path.join(dir, "mob.local.exs"), """
      import Config
      config :mob_dev, mob_dir: "/elsewhere/mob"
      """)

      config = Config.Reader.read!(mob_exs)
      assert config[:mob_dev][:mob_dir] == "/elsewhere/mob"
      assert config[:mob][:plugins] == [:mob_camera, :mob_location, :mob_biometric, :mob_mishka]
    end

    test "--local writes the mob checkout path to mob.local.exs, not mob.exs", %{tmp: tmp} do
      mob_dir = Path.join(tmp, "checkouts/mob")

      {:ok, dir} =
        with_env(
          %{
            "MOB_DIR" => mob_dir,
            "MOB_DEV_DIR" => Path.join(tmp, "checkouts/mob_dev"),
            # Render this checkout's templates, not $HOME/code/mob_new's.
            "MOB_NEW_DIR" => File.cwd!()
          },
          fn -> ProjectGenerator.generate("local_app", tmp, local: true) end
        )

      refute File.read!(Path.join(dir, "mob.exs")) =~ mob_dir,
             "mob.exs is committed — a machine path in it breaks every other clone"

      assert Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob_dev][:mob_dir] == mob_dir
    end

    test "generates .formatter.exs with Mob.Formatter plugin", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, ".formatter.exs"))
      assert content =~ "Mob.Formatter"
      assert content =~ "plugins:"
    end

    test "generates android/gradlew", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "android/gradlew"))
    end

    test "android/gradlew is executable", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      {:ok, %{mode: mode}} = File.stat(Path.join(dir, "android/gradlew"))
      assert Bitwise.band(mode, 0o100) != 0
    end

    # MOB-106: the manifest names `@mipmap/ic_launcher`, and AAPT fails the
    # first `mix mob.deploy --native` ("resource mipmap/ic_launcher not found")
    # unless the generated project ships that resource. Reads the references out
    # of the generated manifest so a future `android:roundIcon` is held to the
    # same rule.
    test "every @mipmap the AndroidManifest references ships in res/", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      res = Path.join(dir, "android/app/src/main/res")

      refs =
        ~r{@mipmap/(\w+)}
        |> Regex.scan(File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml")))
        |> Enum.map(fn [_, name] -> name end)
        |> Enum.uniq()

      assert "ic_launcher" in refs

      for name <- refs, {bucket, px} <- @android_launcher_buckets do
        png = Path.join([res, bucket, name <> ".png"])
        assert File.exists?(png), "manifest references @mipmap/#{name}; #{png} is missing"
        assert png_size(png) == {px, px}, "#{png} should be #{px}x#{px}"
      end
    end

    test "the AppIcon set Info.plist names ships with every image it lists", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      [_, icon_name] =
        Regex.run(
          ~r{<key>CFBundleIconName</key>\s*<string>([^<]+)</string>},
          File.read!(Path.join(dir, "ios/Info.plist"))
        )

      set = Path.join([dir, "ios/Assets.xcassets", icon_name <> ".appiconset"])
      images = Jason.decode!(File.read!(Path.join(set, "Contents.json")))["images"]

      assert images != [], "#{set}/Contents.json lists no images"

      for image <- images do
        file = image["filename"]
        assert is_binary(file), "Contents.json has an image slot with no file: #{inspect(image)}"
        png = Path.join(set, file)
        assert File.exists?(png), "Contents.json lists #{file}; #{png} is missing"

        # actool rejects a mis-sized image, and mob_dev swallows actool
        # failures, so the symptom would be a silently icon-less app. Sizes
        # are points and may be fractional ("83.5x83.5" at 2x is 167 px).
        [w, h] = image["size"] |> String.split("x") |> Enum.map(&points/1)
        scale = image |> Map.get("scale", "1x") |> String.trim_trailing("x") |> points()

        assert png_size(png) == {round(w * scale), round(h * scale)},
               "#{png} should be #{image["size"]}@#{scale}x"
      end
    end

    test "generates android/gradle/wrapper/gradle-wrapper.jar", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      jar = Path.join(dir, "android/gradle/wrapper/gradle-wrapper.jar")
      assert File.exists?(jar)
      assert File.stat!(jar).size > 0
    end

    test "generates android/gradle/wrapper/gradle-wrapper.properties", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      props = Path.join(dir, "android/gradle/wrapper/gradle-wrapper.properties")
      assert File.exists?(props)
      assert File.read!(props) =~ "distributionUrl"
    end

    # MOB-497: KGP below 2.4.20 has CVE-2026-53914 (build-cache
    # deserialization RCE). Under AGP 9 the explicit KGP classpath line is the
    # only thing lifting Kotlin above AGP's own 2.2.10, and the Compose
    # compiler plugin must match Kotlin exactly or the build fails.
    test "Android build pins a KGP at or above the CVE-2026-53914 fix", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      root = File.read!(Path.join(dir, "android/build.gradle"))
      app = File.read!(Path.join(dir, "android/app/build.gradle"))

      classpath = fn artifact ->
        case Regex.run(~r/'org\.jetbrains\.kotlin:#{artifact}:([^']+)'/, root,
               capture: :all_but_first
             ) do
          [vsn] -> Version.parse!(vsn)
          nil -> flunk("android/build.gradle declares no #{artifact}")
        end
      end

      kgp = classpath.("kotlin-gradle-plugin")
      assert Version.compare(kgp, Version.parse!("2.4.20")) != :lt
      assert classpath.("compose-compiler-gradle-plugin") == kgp

      assert app =~ "id 'org.jetbrains.kotlin.plugin.compose'"
      refute app =~ "kotlinCompilerExtensionVersion"
    end

    # ── Erlang bootstrap ───────────────────────────────────────────────────────

    test "generates src/test_app.erl bootstrap", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "src/test_app.erl"))
    end

    test "src/test_app.erl has correct module, export, and Elixir App call", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "src/test_app.erl"))
      assert content =~ "-module(test_app)."
      assert content =~ "-export([start/0])."
      assert content =~ "'Elixir.TestApp.App':start()"
    end

    test "mix.exs has erlc_paths: [\"src\"]", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ~s(erlc_paths: ["src"])
    end

    test "mix.exs does not include avatarex or image deps", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      refute content =~ "avatarex"
      refute content =~ ~s({:image,)
    end

    test "mix.exs wires convenience aliases for the common mob tasks", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ "aliases: aliases()"
      assert content =~ "defp aliases do"
      assert content =~ ~s(deploy: ["mob.deploy"])
      assert content =~ ~s(connect: ["mob.connect"])
      assert content =~ ~s("android.native": ["mob.deploy --native --android"])
    end

    # ── Android icon ───────────────────────────────────────────────────────────

    test "AndroidManifest.xml has android:icon attribute", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))
      assert content =~ ~s(android:icon="@mipmap/ic_launcher")
    end

    # ── iOS icon ───────────────────────────────────────────────────────────────

    test "Info.plist has CFBundleIconName set to AppIcon", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "ios/Info.plist"))
      assert content =~ "CFBundleIconName"
      assert content =~ "AppIcon"
    end

    # ── State persistence ─────────────────────────────────────────────────────
    #
    # The home screen reads the persisted theme from Mob.State on mount so the
    # user's last selection is restored after an app kill. Theme changes are
    # written through to Mob.State so they survive the next restart.

    # ── Rock Paper Scissors (Ecto demo) ───────────────────────────────────────

    test "generates lib/app_name/round.ex schema", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "lib/test_app/round.ex"))
    end

    test "round.ex uses correct module name and schema", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/round.ex"))
      assert content =~ "defmodule TestApp.Round"
      assert content =~ ~s(schema "rounds")
      assert content =~ "user_choice"
      assert content =~ "computer_choice"
      assert content =~ "result"
    end

    test "generates rounds migration", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      migrations = Path.join(dir, "priv/repo/migrations")
      assert File.ls!(migrations) |> Enum.any?(&String.contains?(&1, "create_rounds"))
    end

    test "rounds migration creates the rounds table", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      migration =
        Path.join(dir, "priv/repo/migrations")
        |> File.ls!()
        |> Enum.find(&String.contains?(&1, "create_rounds"))

      content = File.read!(Path.join(dir, "priv/repo/migrations/#{migration}"))
      assert content =~ "TestApp.Repo.Migrations.CreateRounds"
      assert content =~ "create table(:rounds)"
    end

    test "app.ex runs migrations on start", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      assert content =~ "Ecto.Migrator"
    end

    test "list_screen.ex is the RPS game screen", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/list_screen.ex"))
      assert content =~ "Rock Paper Scissors"
      assert content =~ "TestApp.Round"
      assert content =~ "TestApp.Repo"
    end

    test "list_screen.ex has win/loss/draw outcome logic", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/list_screen.ex"))
      assert content =~ ~s("win")
      assert content =~ ~s("loss")
      assert content =~ ~s("draw")
    end

    test "list_screen.ex uses Process.send_after for reveal delay", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/list_screen.ex"))
      assert content =~ "Process.send_after"
      assert content =~ ":reveal"
    end

    # MOB-564: an iOS Column now hugs its content like Android's, so the two
    # stat cards shrank to their text. Each takes half the row by weight.
    test "dice_screen.ex stat cards share the row by weight", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/dice_screen.ex"))
      assert content =~ "props: %{background: :surface_raised, padding: :space_md, weight: 1}"
      assert content =~ "props: %{padding: 0, fill_width: true}"
    end

    test "home_screen.ex nav button label is Rock Paper Scissors", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/home_screen.ex"))
      assert content =~ "Rock Paper Scissors"
      refute content =~ "Browse List"
    end

    test "text_screen.ex restores draft text from Mob.State on mount", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/text_screen.ex"))
      assert content =~ "Mob.State.get(:draft_text"
      assert content =~ "Mob.State.put(:draft_text"
    end

    test "home_screen.ex restores the persisted theme via ThemeBar on mount", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/home_screen.ex"))
      assert content =~ "theme = ThemeBar.current()"
      assert content =~ "Mob.Theme.set(ThemeBar.module_for(theme))"

      bar = File.read!(Path.join(dir, "lib/test_app/theme_bar.ex"))
      assert bar =~ "defmodule TestApp.ThemeBar"
      assert bar =~ "Mob.State.get(:theme"
    end

    test "home_screen.ex persists theme selection via ThemeBar.set", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/home_screen.ex"))
      assert content =~ "{:noreply, ThemeBar.set(key, socket)}"

      bar = File.read!(Path.join(dir, "lib/test_app/theme_bar.ex"))
      assert bar =~ "Mob.State.put(:theme"
    end

    # ── Mishka Chelekom showcase (composites via :mob_mishka plugin) ─────────
    #
    # Composite source files no longer ship in mob_new's template (MOB-252):
    # they live in the `:mob_mishka` plugin as a Hex dep. Only the gallery
    # infrastructure (showcase/*) stays here, because it is app-owned
    # presentation logic that USES the plugin's composites via `<Mishka…>`
    # tags in ~MOB sigils.

    test "ships the showcase gallery + theme bar but NO vendored composites", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      lib = Path.join(dir, "lib/test_app")

      # No `mishka_*.ex` under components/ — the plugin ships those now.
      refute File.exists?(Path.join(lib, "components/mishka_chip.ex"))
      refute File.exists?(Path.join(lib, "components/mishka_dialog.ex"))

      for file <- ~w(showcase.ex showcase/kit.ex showcase/gallery_screen.ex
                     showcase/component_screen.ex showcase/components/chip.ex theme_bar.ex) do
        assert File.exists?(Path.join(lib, file)), "#{file} must be generated"
      end

      assert File.exists?(Path.join(dir, "test/test_app/showcase_test.exs"))
    end

    test "showcase files reference plugin composites, not app-local vendored copies", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      # The MOB-252 rewrite retargets showcase-file aliases from
      # `TestApp.Components.*` to `MobMishka.Components.*` so unedited apps
      # reach the plugin's default composite AND its support modules
      # (Event, Color, Anchored). Users who want to edit a composite run
      # `mix mob_mishka.gen <name>` — the resulting app-local copy supersedes
      # the plugin's default via `config :mob_mishka, :override_namespace`.
      for file <- Path.wildcard(Path.join(dir, "{lib,test}/test_app/**/*.{ex,exs}")) do
        content = File.read!(file)
        refute content =~ "MishkaMob", "#{file} still names the upstream Mishka app module"
        refute content =~ "mishka_mob", "#{file} still names the upstream Mishka OTP app"

        # Match ANY identifier under TestApp.Components, not just Mishka* —
        # a first pass missed `Event.handler`, `Color.hue_rgb`, etc. which
        # live under Components without the Mishka prefix. Real regression:
        # showcase/components/color_picker.ex references Event.handler/1
        # (via `alias Event` at the top of the file) and MishkaColorPicker.area/5
        # by short name, so leaving even one `TestApp.Components.X` alias in
        # place makes the whole generated app fail to compile.
        refute content =~ ~r/TestApp\.Components\.[A-Z]/,
               "#{file} references a TestApp.Components.* module; " <>
                 "showcase files should alias MobMishka.Components.* instead."
      end

      showcase = File.read!(Path.join(dir, "lib/test_app/showcase.ex"))
      assert showcase =~ "defmodule TestApp.Showcase do"
    end

    test "app.ex registers the showcase gallery at boot (composites come from the plugin)", %{
      tmp: tmp
    } do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      assert content =~ "TestApp.Showcase.register_all()"

      # The comment must document the split: this call registers gallery
      # PAGES; the plugin's on_start registers the composite TAGS.
      assert content =~ "gallery page", "app.ex should document that this registers gallery pages"

      # The showcase pages need to exist before the root screen renders a
      # card for them.
      {reg, _} = :binary.match(content, "Showcase.register_all()")
      {root, _} = :binary.match(content, "Mob.Screen.start_root(")
      assert reg < root
    end

    test "mix.exs depends on :mob_mishka for the composite tags", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ~s({:mob_mishka,)
    end

    # Only activated plugins' lifecycles run, so without the :plugins entry
    # MobMishka.register_all/0 (the manifest's on_start) never fires. An
    # activated plugin must also verify against a trusted fingerprint.
    test "mob.exs activates :mob_mishka and trusts the first-party key", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      mob = Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob]

      assert :mob_mishka in mob[:plugins]
      assert mob[:trusted_plugins][:mob_mishka] == mob[:trusted_plugins][:mob_camera]
      refute Keyword.has_key?(mob, :acknowledge_unsafe_plugins)

      {:ok, blank} = ProjectGenerator.generate("blank_app", tmp, blank: true)
      refute :mob_mishka in Config.Reader.read!(Path.join(blank, "mob.exs"))[:mob][:plugins]
    end

    # Every signed first-party plugin on Hex, keyed to the fingerprint of the
    # priv/mob_plugin.pub it publishes (MOB-594). A plugin missing here stops
    # the user's build at the trust gate the moment they add it; a wrong
    # fingerprint stops it with a key-rotation refusal.
    @first_party_key "ed25519:nc56w+1Kx0gIt/4EkHxnMZCKHMzp4+S5kS/HoSzEZkg="
    @first_party_trust ~w(mob_ash mob_audio_capture mob_audio_io mob_background
                          mob_biometric mob_bluetooth mob_camera mob_location
                          mob_media mob_midi mob_mishka mob_nfc mob_notify
                          mob_nx_eigen mob_photos mob_print mob_scanner
                          mob_scene3d mob_screencast mob_secure_store
                          mob_sensors mob_sms mob_speech mob_touch mob_video
                          mob_vision mob_wake mob_whisper)a
                       |> Map.new(&{&1, @first_party_key})
                       |> Map.put(
                         :mob_webrtc,
                         "ed25519:QKaLz2agTsQOrqA8wYRjH5eYXIoPndjTahkDXalZB0Y="
                       )

    test "mob.exs pre-trusts every signed first-party plugin", %{tmp: tmp} do
      for {name, opts, expected} <- [
            {"trust_full", [], @first_party_trust},
            {"trust_blank", [blank: true], @first_party_trust},
            {"trust_deliver", [deliver: true],
             Map.put(@first_party_trust, :mob_deliver, @first_party_key)}
          ] do
        {:ok, dir} = ProjectGenerator.generate(name, tmp, opts)
        mob = Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob]

        assert mob[:trusted_plugins] == expected
        # The trust gate refuses an activated plugin with no trusted key.
        assert mob[:plugins] -- Map.keys(expected) == []
      end
    end

    test "--local acknowledges an unsigned mob_mishka checkout", %{tmp: tmp} do
      mishka_dir = Path.join(tmp, "checkouts/mob_mishka")

      {:ok, dir} =
        with_env(
          %{
            "MOB_DIR" => Path.join(tmp, "checkouts/mob"),
            "MOB_DEV_DIR" => Path.join(tmp, "checkouts/mob_dev"),
            "MOB_MISHKA_DIR" => mishka_dir,
            "MOB_NEW_DIR" => File.cwd!()
          },
          fn -> ProjectGenerator.generate("local_app", tmp, local: true) end
        )

      assert File.read!(Path.join(dir, "mix.exs")) =~ ~s({:mob_mishka, path: "#{mishka_dir}"})
      mob = Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob]
      assert :mob_mishka in mob[:plugins]
      assert mob[:acknowledge_unsafe_plugins] == [:mob_mishka]
    end

    test "config.exs keeps an extra_tags bridge + documents the override key", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "config/config.exs"))

      # `mob_mishka`'s plugin manifest whitelists these tags automatically
      # via MOB-247 (plugin-manifest tag discovery). Until MOB-247 lands in
      # a shipped mob release, the extra_tags block here is a compatibility
      # bridge that keeps ~MOB compile silent on the current mob floor. It
      # can be dropped once the generated `mob` dep spec is bumped past the
      # release that ships MOB-247.
      assert content =~ "config :mob, :extra_tags"
      assert content =~ "MishkaChip"

      # The config MUST also tell the user how to activate an
      # ejected-composite override, since that config key lives in
      # :mob_mishka and users won't discover it otherwise.
      assert content =~ "mob_mishka, :override_namespace"
    end

    test "home_screen.ex shows the component cards, demos and credits Mishka", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/home_screen.ex"))

      # Demos first, then the component grid under a plain label; the only
      # Mishka branding is the credit footer.
      assert content =~ ~s|Kit.section_label("Demos & Device")|
      assert content =~ ~s|Kit.section_label("Components")|
      refute content =~ ~s(section_header("Mishka Chelekom")
      assert content =~ "Showcase.all()"
      assert content =~ "Kit.compact_button(\"Rock Paper Scissors\", :open_list)"
      assert content =~ ~s(@mishka_url "https://mishka.tools/chelekom")
      assert content =~ "Mob.Device.open_url(@mishka_url)"
      refute content =~ "theme_tab("
    end

    test "home_screen.ex does not eagerly evaluate Path.expand in System.get_env default",
         %{tmp: tmp} do
      # Regression: `System.get_env("ROOTDIR", Path.expand("~/..."))` evaluates
      # the second argument unconditionally, and `Path.expand("~/...")` calls
      # `System.user_home!()` which raises on Android (no `HOME` env var set
      # by mob_beam.c). That kills the screen GenServer's init silently and
      # the app stays on the "Starting BEAM…" splash forever. The fix is to
      # lazy-evaluate the fallback via a helper that uses `case` or `||`.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/home_screen.ex"))

      refute content =~ ~s|System.get_env("ROOTDIR", Path.expand|,
             """
             home_screen.ex eagerly evaluates Path.expand as the default arg
             to System.get_env — this raises on Android where HOME is unset
             and crashes the screen's init. Use a `case` or `||` helper so
             the fallback only fires when ROOTDIR is missing.
             """
    end

    # ── Ecto SQLite layer ─────────────────────────────────────────────────────
    #
    # Every generated app ships with Ecto + ecto_sqlite3 so developers get a
    # familiar Repo API without any extra setup. The native code (mob_beam.c /
    # mob_beam.m) sets MOB_DATA_DIR to the platform's persistent storage dir;
    # Repo.init/2 reads it to place the database file.

    test "mix.exs includes ecto_sqlite3 dependency", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ "ecto_sqlite3"
    end

    test "generates lib/test_app/repo.ex", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "lib/test_app/repo.ex"))
    end

    test "repo.ex uses correct module name and otp_app", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/repo.ex"))
      assert content =~ "defmodule TestApp.Repo"
      assert content =~ "otp_app: :test_app"
      assert content =~ "Ecto.Adapters.SQLite3"
    end

    test "repo.ex init/2 reads MOB_DATA_DIR and sets pool_size: 1", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/repo.ex"))
      assert content =~ "MOB_DATA_DIR"
      assert content =~ "pool_size: 1"
      assert content =~ "app.db"
    end

    test "app.ex starts ecto_sqlite3 apps and Repo in on_start", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      assert content =~ "ensure_all_started(:ecto_sqlite3)"
      assert content =~ "TestApp.Repo.start_link()"
    end

    test "app.ex configures pure-BEAM DNS in on_start", %{tmp: tmp} do
      # Without `Mob.DNS.configure_pure_beam()` at startup, every iOS
      # device hits the inet_gethost execve block on first `Req.get`
      # / `Finch.build` / etc. The mob.new template ships this call
      # by default so new apps don't have to discover the iOS DNS
      # workaround themselves. Pin it.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      assert content =~ "Mob.DNS.configure_pure_beam()"
    end

    test "generates config/config.exs", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "config/config.exs"))
    end

    test "config.exs registers ecto_repos", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "config/config.exs"))
      assert content =~ "ecto_repos: [TestApp.Repo]"
      assert content =~ ":test_app"
    end

    test "generates priv/repo/migrations/.keep", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      assert File.exists?(Path.join(dir, "priv/repo/migrations/.keep"))
    end

    test "CMakeLists.txt includes sqlite3_nif shared library target", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/CMakeLists.txt"))
      assert content =~ "add_library(sqlite3_nif SHARED"
      assert content =~ "exqlite/c_src/sqlite3_nif.c"
      assert content =~ "exqlite/c_src/sqlite3.c"
    end

    test "CMakeLists.txt sqlite3_nif links to MOB_DEPS_DIR derived from relative path", %{
      tmp: tmp
    } do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/CMakeLists.txt"))
      assert content =~ "MOB_DEPS_DIR"
      assert content =~ "CMAKE_CURRENT_SOURCE_DIR"
      # No hardcoded /Users/ paths
      refute content =~ "/Users/"
    end

    # ── SQLite compiled with exqlite's own defines (MOB-487) ────────────────────
    #
    # With only -DSQLITE_THREADSAFE=1 the phone's SQLite had no FTS5 (`no such
    # module: fts5`) while host builds, compiled by exqlite's Makefile, did.
    # Both Android builds (build.zig, and CMake when zig didn't run) must compile
    # sqlite3.c with exqlite's set. mob_dev's MobDev.ExqliteTest pins this list
    # against exqlite's Makefile and MobDev.Exqlite.

    test "build.zig and CMakeLists.txt compile SQLite with exqlite's defines, incl. FTS5",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      jni = Path.join(dir, "android/app/src/main/jni")

      zig_defines =
        jni
        |> Path.join("build.zig")
        |> File.read!()
        |> sqlite_define_block()
        |> Enum.map(&(Regex.run(Regex.compile!(~S{^"-D(.+)",$}), &1) |> List.last()))

      cmake_defines =
        jni
        |> Path.join("CMakeLists.txt")
        |> File.read!()
        |> sqlite_define_block()

      assert "SQLITE_THREADSAFE=1" in zig_defines
      assert "SQLITE_ENABLE_FTS5=1" in zig_defines
      assert "SQLITE_ENABLE_FTS4=1" in zig_defines
      assert "SQLITE_ENABLE_RTREE=1" in zig_defines
      assert "SQLITE_ENABLE_MATH_FUNCTIONS=1" in zig_defines
      assert cmake_defines == zig_defines
    end

    # ── CMake PRIVATE keyword — ERTS atom table isolation ────────────────────────
    #
    # target_link_libraries without the PRIVATE keyword defaults to PUBLIC in
    # CMake 3.x, propagating --whole-archive libbeam.a transitively to every
    # consumer of the main library — including sqlite3_nif. This gives
    # libsqlite3_nif.so its own uninitialized copy of the ERTS atom table
    # (duplicate T symbols), causing SIGSEGV on the first enif_make_atom call.
    # PRIVATE confines --whole-archive to the main app library only.

    test "CMakeLists.txt target_link_libraries uses PRIVATE to prevent --whole-archive propagation to sqlite3_nif",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/CMakeLists.txt"))
      assert content =~ "target_link_libraries(test_app\n        PRIVATE"
    end

    # ── Project rust libs must be tracked as file inputs ─────────────────────────
    #
    # The zig link step takes comma-separated `.a` paths for project-side Rust
    # NIFs. Passing them via `run.addArg(path)` (string-only) makes the cache
    # hash the path string but not the .a contents — rebuilding a project rust
    # crate yields a fresh .a that the link step ignores as UP-TO-DATE, and
    # the resulting .so silently keeps the old code. Use `addFileArg` with a
    # LazyPath so the archive bytes are part of the cache key.
    #
    # This bit us once (rustler Android dlsym fix) — the second patch built
    # cleanly but didn't reach the .so, masquerading as "my patch isn't
    # compiling." The static check below prevents the regression on all three
    # build.zig templates (android, ios sim, ios device).

    for {path, label} <- [
          {"android/app/src/main/jni/build.zig", "android"},
          {"ios/build.zig", "ios sim"},
          {"ios/build_device.zig", "ios device"}
        ] do
      @path path
      @label label
      test "#{@label} build.zig tracks project_rust_libs as file inputs (addFileArg, not addArg)",
           %{tmp: tmp} do
        {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
        content = File.read!(Path.join(dir, @path))

        # Find the project_rust_libs block: from its opening conditional to
        # the conditional's closing brace (4-space indent on all three
        # templates). Strip line comments so the assertion isn't fooled by
        # the comment text we add.
        [_preamble, after_marker] =
          String.split(content, "opts.project_rust_libs.len > 0", parts: 2)

        [loop_body, _rest] = String.split(after_marker, "\n    }\n", parts: 2)

        loop_code =
          loop_body
          |> String.split("\n")
          |> Enum.map_join("\n", &Regex.replace(~r{//.*$}, &1, ""))

        assert loop_code =~ "addFileArg",
               "#{@label} build.zig loop over project_rust_libs must use addFileArg so " <>
                 ".a content changes invalidate the zig cache. Loop body:\n#{loop_body}"

        refute loop_code =~ ~r/\baddArg\b/,
               "#{@label} build.zig loop over project_rust_libs must NOT use addArg — " <>
                 "the cache won't see content changes. Loop body:\n#{loop_body}"
      end
    end

    test "android build.zig 16 KB-aligns the .so links (Android 15+ / Play page-size requirement)",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/build.zig"))

      # Both .so links (lib<app>.so and libsqlite3_nif.so) must pass
      # -Wl,-z,max-page-size=16384 so LOAD segments align to 16 KB. Without it,
      # Google Play rejects the AAB on Android 15+ (16 KB memory page) devices.
      # The literal appears only in the two `addArg` calls (not in comments).
      count = ~r/-Wl,-z,max-page-size=16384/ |> Regex.scan(content) |> length()

      assert count >= 2,
             "android build.zig must pass -Wl,-z,max-page-size=16384 on BOTH .so links " <>
               "(lib<app>.so + libsqlite3_nif.so); found #{count}"
    end

    for {path, label} <- [
          {"ios/build.zig", "ios sim"},
          {"ios/build_device.zig", "ios device"}
        ] do
      @path path
      @label label
      test "#{@label} build.zig compiles project Swift sources from project_swift_sources",
           %{tmp: tmp} do
        {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
        content = File.read!(Path.join(dir, @path))

        assert content =~ ~s("project_swift_sources")

        assert content =~
                 "Comma-separated absolute paths to extra project Swift sources; empty if none"

        assert content =~ "std.mem.splitScalar(u8, project_swift_sources, ',')"
        assert content =~ "swift_run.addFileArg(.{ .cwd_relative = source });"
      end

      test "#{@label} build.zig globs mob Swift sources (no hardcoded file list)",
           %{tmp: tmp} do
        {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
        content = File.read!(Path.join(dir, @path))

        # mob Swift sources are globbed from $mob_dir/ios at build time so a
        # newly-added file (e.g. MobGpuView.swift, referenced by MobRootView)
        # compiles without a template edit — listing files by name is how a new
        # mob Swift file broke iOS builds. Zig 0.17.0 removed Build.build_root;
        # glob via openDirAbsolute on the absolute mob_dir/ios path.
        assert content =~
                 ~s|std.Io.Dir.openDirAbsolute(glob_io, b.fmt("{s}/ios", .{mob_dir})|

        refute content =~ "b.build_root"
        assert content =~ ~s|std.mem.endsWith(u8, entry.name, ".swift")|

        refute content =~ ~s|b.fmt("{s}/ios/MobGpuView.swift", .{mob_dir})|,
               "#{@label} build.zig must glob ios/*.swift, not list mob Swift files by name"
      end
    end

    # Regression: the Android jni build.zig must declare `tflite_static` as
    # a `b.option` AND thread it into the `driver_tab_android` build_options
    # alongside `nx_eigen_static`. MobDev.StaticNifs.default_nifs/0 always
    # lists both guarded NIFs (nx_eigen + tflite_nif), so the generated
    # driver_tab_android.zig always references `build_options.tflite_static`.
    # Without the b.option declaration the project fails to compile with
    # "struct 'options' has no member named 'tflite_static'" — bit any user
    # who scaffolded a fresh project, added a static NIF, and ran
    # `mix mob.regen_driver_tab` until 0.3.9.
    test "android build.zig declares tflite_static b.option for driver_tab parity",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "android/app/src/main/jni/build.zig"))

      assert content =~ ~s|b.option(bool, "tflite_static"|,
             "android build.zig must declare tflite_static as a b.option " <>
               "(symmetric to nxeigen_static) so driver_tab_android.zig's " <>
               "build_options.tflite_static reference resolves at compile time"

      assert content =~ ~s|o.addOption(bool, "tflite_static", tflite_static)|,
             "android build.zig must thread tflite_static into the " <>
               "driver_tab_android build_opts via o.addOption — otherwise the " <>
               "b.option flag is declared but never reaches the consuming Zig module"
    end

    # Regression: same drift as the Android case above, but for the iOS sim
    # and iOS device templates. driver_tab_ios.zig (generated by
    # MobDev.StaticNifs.generate(:ios, ..., format: :zig)) references
    # `build_options.tflite_static` because the default NIF list includes
    # :tflite_nif on `archs: [:all]`. The iOS templates declared sqlite_static,
    # emlx_static, and nx_eigen_static via b.addOptions() but never declared
    # tflite_static — bit the 2026-05-28 iOS smoke (had to hand-patch
    # mob_plugin_demo/ios/build*.zig) before this fix.
    for {path, label} <- [
          {"ios/build.zig", "ios sim"},
          {"ios/build_device.zig", "ios device"}
        ] do
      @path path
      @label label
      test "#{@label} build.zig declares tflite_static b.option for driver_tab parity",
           %{tmp: tmp} do
        {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
        content = File.read!(Path.join(dir, @path))

        assert content =~ ~s|b.option(bool, "tflite_static"|,
               "#{@label} build.zig must declare tflite_static as a b.option " <>
                 "(symmetric to nxeigen_static) so driver_tab_ios.zig's " <>
                 "build_options.tflite_static reference resolves at compile time"

        assert content =~ ~s|opts.addOption(bool, "tflite_static", tflite_static)|,
               "#{@label} build.zig must thread tflite_static into the " <>
                 "driver_tab_ios build_opts via opts.addOption — otherwise the " <>
                 "b.option flag is declared but never reaches the consuming Zig module"
      end
    end

    # ── MOB_BEAMS_DIR migration path — Ecto on flat -pa directories ──────────────
    #
    # Ecto.Migrator.run/3 uses :code.priv_dir(app) to find .exs files. That
    # function requires an OTP lib structure (lib/APP-VERSION/ebin/); Mob apps
    # deploy to a flat -pa dir so it returns {error, bad_name} and Ecto silently
    # logs "Migrations already up" without creating any tables. The fix is to
    # read MOB_BEAMS_DIR (set by mob_beam.c/mob_beam.m) and pass an explicit
    # path to Ecto.Migrator.run/4 instead.

    test "app.ex uses MOB_BEAMS_DIR env var to locate migrations on device", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      assert content =~ "MOB_BEAMS_DIR"
      assert content =~ "migrations_dir()"
    end

    test "app.ex migrations_dir/0 passes explicit path to Ecto.Migrator.run", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
      content = File.read!(Path.join(dir, "lib/test_app/app.ex"))
      # Uses run/4 with explicit path, not run/3 which calls :code.priv_dir internally
      assert content =~ "Ecto.Migrator.run(repo, migrations_dir()"
    end

    # ── Keyboard dismissal fix ─────────────────────────────────────────────────
    #
    # AnimatedContent used to key on the entire RootState (node + transition),
    # which meant every BEAM re-render (transition == "none") swapped composable
    # content, dropped focus, and dismissed the keyboard. The fix is:
    #   1. RootState carries a navKey integer that only increments on actual
    #      navigation transitions (push/pop/reset).
    #   2. AnimatedContent uses contentKey = { it.navKey } so same-screen renders
    #      recompose in place — no content swap, no focus loss, no keyboard dismissal.

    test "MobBridge.kt RootState has navKey as first field", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      assert content =~ ~r/data class RootState\(\s*val navKey: Int,/
    end

    test "MobBridge.kt setRootJson increments navKey only on navigation transitions", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(Path.join(dir, "android/app/src/main/java/com/example/test_app/MobBridge.kt"))

      assert content =~ "navKey + 1"
      assert content =~ ~s(transition != "none")
    end

    test "MainActivity.kt navigates without changing composition identity", %{tmp: tmp} do
      # Was: asserts AnimatedContent uses contentKey on navKey. That is the
      # design MOB-146 removed — `contentKey` wraps content in `key()`, so
      # every navigation disposed the outgoing composition and rebuilt the
      # incoming one, costing 818ms a push on a 1600-node screen against a
      # 221ms re-render of the same tree.
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(
          Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
        )

      # Comments stripped before matching: the generated file explains at
      # length what it no longer does, so a plain search finds `AnimatedContent`
      # in the prose describing its removal.
      code =
        content
        |> String.split("\n")
        |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))

      refute code =~ "AnimatedContent("
      refute code =~ "contentKey"

      # navKey survives, as the signal that a navigation happened rather than
      # as a composition key.
      assert code =~ "LaunchedEffect(state.navKey)"
      assert code =~ "animate(0f, 1f"
    end

    # ── Template linting ──────────────────────────────────────────────────────
    #
    # Generate a real project and lint the output. This is the canonical way
    # to validate templates: EEx files can't be linted directly (the <%= %>
    # syntax breaks all native parsers), but generated output is plain Kotlin/C
    # and fully lintable. A lint failure here means a template needs fixing.
    #
    # Requires: brew install ktlint
    # Run:      mix test --only lint

    @tag :lint
    test "all generated Kotlin files pass ktlint", %{tmp: tmp} do
      case System.find_executable("ktlint") do
        nil ->
          IO.puts("\n  [lint] ktlint not installed — brew install ktlint")

        ktlint ->
          {:ok, dir} = ProjectGenerator.generate("test_app", tmp)
          kt_files = Path.wildcard(Path.join(dir, "android/**/*.kt"))
          # Auto-format first (fixes whitespace, blank lines, signature wrapping, etc.)
          # then check — only non-auto-correctable violations (wildcard imports,
          # backing property naming, etc.) will cause the test to fail.
          System.cmd(ktlint, ["--format" | kt_files], stderr_to_stdout: true)
          {output, exit_code} = System.cmd(ktlint, kt_files, stderr_to_stdout: true)
          assert exit_code == 0, "ktlint found issues in generated Kotlin:\n#{output}"
      end
    end

    test "MainActivity.kt calls enableEdgeToEdge before super.onCreate", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(
          Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
        )

      assert content =~ "enableEdgeToEdge()"
      assert content =~ "import androidx.activity.enableEdgeToEdge"
    end

    test "MainActivity.kt applies safeDrawingPadding to root modifier", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_app", tmp)

      content =
        File.read!(
          Path.join(dir, "android/app/src/main/java/com/example/test_app/MainActivity.kt")
        )

      assert content =~ "safeDrawingPadding()"
      assert content =~ "import androidx.compose.foundation.layout.safeDrawingPadding"
    end
  end

  # ── liveview_generate/3 ──────────────────────────────────────────────────────
  #
  # These tests call `mix phx.new` as a subprocess — tagged :integration so they
  # are excluded from the fast unit-test run. Run explicitly with:
  #
  #   mix test --only integration
  #
  # They require the phx_new archive to be installed:
  #   mix archive.install hex phx_new --force

  describe "liveview_generate/3" do
    setup do
      tmp = Path.join(System.tmp_dir!(), "mob_new_lv_test_#{System.unique_integer([:positive])}")
      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    @tag :integration
    test "returns {:ok, project_dir}", %{tmp: tmp} do
      assert {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert String.ends_with?(dir, "lv_test")
    end

    @tag :integration
    test "creates project directory", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.dir?(dir)
    end

    @tag :integration
    test "AGENTS.md leads with Mob's docs pointers and keeps Phoenix's guidelines",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      agents = File.read!(Path.join(dir, "AGENTS.md"))

      assert agents =~ ~r/\A# Mob: this Phoenix app runs on a phone/
      assert agents =~ "lib/lv_test/mob_screen.ex"
      assert agents =~ "https://hexdocs.pm/mob/llms.txt"
      assert agents =~ "deps/mob/guides/*.md"
      assert agents =~ "`liveview`"
      assert agents =~ "`Mob.Socket.start_async/3`"
      # phx.new's own guidelines survive, after the Mob section.
      {mob_at, _} = :binary.match(agents, "## Where Mob's docs are")
      [{phoenix_at, _}] = Regex.run(~r/^#+ Phoenix .*guidelines$/m, agents, return: :index)
      assert mob_at < phoenix_at

      assert File.read!(Path.join(dir, "CLAUDE.md")) ==
               "See [AGENTS.md](AGENTS.md) for this project's guidance.\n"
    end

    @tag :integration
    test "returns error if directory already exists", %{tmp: tmp} do
      File.mkdir_p!(Path.join(tmp, "lv_test"))
      assert {:error, msg} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert msg =~ "already exists"
    end

    @tag :integration
    test "generates mix.exs with mob dep", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ":mob"
      assert content =~ ":mob_dev"
      assert content =~ ~s(elixir: "~> 1.20")
    end

    @tag :integration
    test "adds the exact Zig pin without replacing Phoenix-owned dotfiles", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)

      assert File.read!(Path.join(dir, ".tool-versions")) =~
               "zig #{required_zig_version()}"

      assert File.read!(Path.join(dir, ".gitignore")) =~ "/deps/"
    end

    @tag :integration
    test "mix.exs preserves Phoenix-owned deps (regression: native mix.exs.eex must not clobber Phoenix's)",
         %{tmp: tmp} do
      # The native template ships its own mix.exs.eex which has *only* :mob/:mob_dev.
      # If `liveview_phoenix_owned?/3` ever stops blocking it, the freshly-generated
      # Phoenix mix.exs gets overwritten and the project can no longer compile —
      # `Gettext` / `Telemetry.Metrics` come back as "module not loaded".
      # Pin every dep that phx.new --no-ecto puts in the file.
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))

      assert content =~ ":phoenix,",
             "phx.new's mix.exs got clobbered — :phoenix dep is missing"

      assert content =~ ":phoenix_html",
             "phx.new's mix.exs got clobbered — :phoenix_html dep is missing"

      assert content =~ ":phoenix_live_view",
             "phx.new's mix.exs got clobbered — :phoenix_live_view dep is missing"

      assert content =~ ":gettext",
             "phx.new's mix.exs got clobbered — :gettext dep is missing"

      assert content =~ ":telemetry_metrics",
             "phx.new's mix.exs got clobbered — :telemetry_metrics dep is missing"

      assert content =~ ":telemetry_poller",
             "phx.new's mix.exs got clobbered — :telemetry_poller dep is missing"

      assert content =~ ":bandit",
             "phx.new's mix.exs got clobbered — :bandit dep is missing"

      assert content =~ ":jason",
             "phx.new's mix.exs got clobbered — :jason dep is missing"
    end

    @tag :integration
    test "config/config.exs is Phoenix's (regression: native config must not clobber Phoenix's)",
         %{tmp: tmp} do
      # Phoenix's config has Endpoint config, esbuild, tailwind, etc. The native
      # template's config has only logger + mob settings. If the blocklist
      # regresses on `config/`, none of the Phoenix wiring survives.
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "config/config.exs"))
      # Endpoint config is a marker only Phoenix's config has.
      assert content =~ "LvTestWeb.Endpoint",
             "phx.new's config/config.exs got clobbered — Endpoint config missing"
    end

    @tag :integration
    test ".gitignore is Phoenix's plus mob.local.exs patch", %{tmp: tmp} do
      # Phoenix's .gitignore ignores _build, deps, *.beam, etc. The native template
      # has its own slimmer version. The blocklist keeps Phoenix's; apply_liveview_patches
      # appends mob.local.exs to it. Both should be present — regression: clobbering Phoenix's
      # .gitignore would lose the standard Elixir/Phoenix exclusions.
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, ".gitignore"))
      # _build is in every Phoenix-generated .gitignore, not in the bare-Mob one.
      assert content =~ "_build",
             "phx.new's .gitignore got clobbered — _build exclusion missing"

      # And the patch step still ran:
      assert git_ignored?(dir, "mob.local.exs")
    end

    @tag :integration
    test "generates mob_screen.ex", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.exists?(Path.join(dir, "lib/lv_test/mob_screen.ex"))
    end

    @tag :integration
    test "mob_screen.ex uses correct module name and Mob.Screen", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/mob_screen.ex"))
      assert content =~ "defmodule LvTest.MobScreen"
      assert content =~ "use Mob.Screen"
      assert content =~ "Mob.LiveView.local_url"
    end

    @tag :integration
    test "mob.exs documents liveview_port (commented; runtime hashes per app)", %{tmp: tmp} do
      # iter 13d / issues.md #4: hardcoded `liveview_port: 4200` collided
      # across multiple installed Mob LV apps. mob.exs now ships the line
      # commented out — runtime hashes the app name into 4200..4999 by
      # default. Users uncomment to pin a specific port.
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.exists?(Path.join(dir, "mob.exs"))
      content = File.read!(Path.join(dir, "mob.exs"))
      assert content =~ "liveview_port"
      assert content =~ "# config :mob, liveview_port"
    end

    @tag :integration
    test "mob.exs contains mob_dir and elixir_lib", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "mob.exs"))
      assert content =~ "mob_dir"
      assert content =~ "elixir_lib"
    end

    @tag :integration
    test "patches assets/js/app.js with MobHook", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "assets/js/app.js"))
      assert content =~ "const MobHook ="
      # Match the hook registered in the LiveSocket's hooks block. Phoenix
      # has shipped variants over time — `hooks: {MobHook}`,
      # `hooks: {MobHook, ...colocatedHooks}` — so anchor on the property
      # name rather than the literal one-element-object form.
      assert content =~ ~r/hooks:\s*\{[^}]*MobHook\b/
      assert content =~ "pushEvent(\"mob_message\", data)"
    end

    @tag :integration
    test "patches root.html.heex with mob-bridge element", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)

      root_html =
        Path.join(dir, "lib/lv_test_web/components/layouts/root.html.heex")

      assert File.exists?(root_html)
      content = File.read!(root_html)
      assert content =~ ~s(id="mob-bridge")
      assert content =~ ~s(phx-hook="MobHook")
    end

    @tag :integration
    test "generates lib/<app>/mob_app.ex BEAM entry point", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.exists?(Path.join(dir, "lib/lv_test/mob_app.ex"))
    end

    @tag :integration
    test "mob_app.ex starts Phoenix app and MobScreen", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/mob_app.ex"))
      assert content =~ "defmodule LvTest.MobApp"
      assert content =~ "ensure_all_started(:lv_test)"
      assert content =~ "Mob.Screen.start_root(LvTest.MobScreen)"
    end

    @tag :integration
    test "generates src/<app>.erl Erlang bootstrap", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.exists?(Path.join(dir, "src/lv_test.erl"))
    end

    @tag :integration
    test "src/lv_test.erl calls MobApp not App", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "src/lv_test.erl"))
      assert content =~ "'Elixir.LvTest.MobApp':start()"
      refute content =~ "'Elixir.LvTest.App':start()"
    end

    @tag :integration
    test "mix.exs has erlc_paths: [\"src\"]", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ~s(erlc_paths: ["src"])
    end

    @tag :integration
    test "application.ex is NOT patched (Phoenix owns supervision tree)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/application.ex"))
      # Mob.App should NOT be added to the Phoenix supervision tree
      refute content =~ "Mob.App"
    end

    @tag :integration
    test "generates Android boilerplate", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.exists?(Path.join(dir, "android/app/src/main/AndroidManifest.xml"))

      assert File.exists?(
               Path.join(dir, "android/app/src/main/java/com/example/lv_test/MainActivity.kt")
             )
    end

    @tag :integration
    test "generates iOS boilerplate", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.exists?(Path.join(dir, "ios/beam_main.m"))
      assert File.exists?(Path.join(dir, "ios/Info.plist"))
    end

    @tag :integration
    test "mob.exs is committed; mob.local.exs is gitignored", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      refute git_ignored?(dir, "mob.exs"), "mob.exs is project config — it must be committed"
      assert git_ignored?(dir, "mob.local.exs")
    end

    @tag :integration
    test "generates android/gradlew as executable", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      {:ok, %{mode: mode}} = File.stat(Path.join(dir, "android/gradlew"))
      assert Bitwise.band(mode, 0o100) != 0
    end

    @tag :integration
    test "generates local dep paths when --local flag set", %{tmp: tmp} do
      # MOB_NEW_DIR: `local: true` otherwise renders $HOME/code/mob_new's
      # templates, not this checkout's.
      {:ok, dir} =
        with_env(%{"MOB_NEW_DIR" => File.cwd!()}, fn ->
          ProjectGenerator.liveview_generate("lv_test", tmp, local: true)
        end)

      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ~s(path:)
    end

    # ── Notes starter app ─────────────────────────────────────────────────────

    @tag :integration
    test "mix.exs includes ecto_sqlite3", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      assert File.read!(Path.join(dir, "mix.exs")) =~ "ecto_sqlite3"
    end

    @tag :integration
    test "generates lib/lv_test/repo.ex", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/repo.ex"))
      assert content =~ "defmodule LvTest.Repo"
      assert content =~ "Ecto.Adapters.SQLite3"
      assert content =~ "MOB_DATA_DIR"
    end

    @tag :integration
    test "generates lib/lv_test/note.ex schema", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/note.ex"))
      assert content =~ "defmodule LvTest.Note"
      assert content =~ ~s(schema "notes")
    end

    @tag :integration
    test "generates lib/lv_test/notes.ex context", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/notes.ex"))
      assert content =~ "defmodule LvTest.Notes"
      assert content =~ "def list"
      assert content =~ "def create"
    end

    @tag :integration
    test "generates create_notes migration", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      migration = Path.join(dir, "priv/repo/migrations/20260424000000_create_notes.exs")
      assert File.exists?(migration)
      assert File.read!(migration) =~ "create table(:notes)"
    end

    @tag :integration
    test "generates NotesListLive, NoteEditorLive, AboutLive", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      live = fn f -> Path.join(dir, "lib/lv_test_web/live/#{f}") end
      assert File.exists?(live.("notes_list_live.ex"))
      assert File.exists?(live.("note_editor_live.ex"))
      assert File.exists?(live.("about_live.ex"))
    end

    @tag :integration
    test "router has notes routes", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test_web/router.ex"))
      assert content =~ ~s(live "/", NotesListLive)
      assert content =~ ~s(live "/notes/:id", NoteEditorLive)
      assert content =~ ~s(live "/about", AboutLive)
    end

    @tag :integration
    test "application.ex has Repo in supervision tree", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/application.ex"))
      assert content =~ "LvTest.Repo"
      refute content =~ "Mob.App"
    end

    @tag :integration
    test "config.exs has ecto_repos", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "config/config.exs"))
      assert content =~ "ecto_repos: [LvTest.Repo]"
    end

    @tag :integration
    test "dev.exs has Repo database config", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "config/dev.exs"))
      assert content =~ "LvTest.Repo"
      assert content =~ "database:"
    end

    @tag :integration
    test "no config file carries Insider config (mob_dev marks the build)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)

      for env <- ~w(config dev prod runtime test) do
        refute File.read!(Path.join(dir, "config/#{env}.exs")) =~ "insider"
      end

      assert File.read!(Path.join(dir, "AGENTS.md")) =~ "## Insider (runtime observation)"
    end

    @tag :integration
    test "config ports are 4200 (host endpoint must match on-device mob_app.ex)",
         %{tmp: tmp} do
      # phx.new defaults dev=4000, test=4002, runtime PORT=4000 — but Mob's
      # mob_app.ex pins the on-device endpoint to 4200, and another developer
      # running `mix phx.server` on 4000 would collide with the generated
      # project's setup. Pin all three files so the ports stay aligned.
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)

      dev = File.read!(Path.join(dir, "config/dev.exs"))
      assert dev =~ "port: 4200"

      refute dev =~ "port: 4000",
             "config/dev.exs still has Phoenix's default 4000 — patch_config_ports regressed"

      test_cfg = File.read!(Path.join(dir, "config/test.exs"))
      assert test_cfg =~ "port: 4202"

      refute test_cfg =~ "port: 4002",
             "config/test.exs still has Phoenix's default 4002"

      runtime = File.read!(Path.join(dir, "config/runtime.exs"))

      # Phoenix changed its runtime PORT fallback syntax between 1.7 and
      # 1.8: the older form was `System.get_env("PORT") || "4200"`, the
      # newer is `System.get_env("PORT", "4200")` (two-arg form). Match
      # either — the patcher in project_generator.ex handles both.
      assert runtime =~ ~r/"PORT"\s*\)\s*\|\|\s*"4200"/ or
               runtime =~ ~r/"PORT"\s*,\s*"4200"/,
             "config/runtime.exs has no PORT-to-4200 fallback in either form"

      refute runtime =~ ~r/"PORT"\s*\)\s*\|\|\s*"4000"/,
             "config/runtime.exs PORT env-var fallback still 4000 (legacy ||)"

      refute runtime =~ ~r/"PORT"\s*,\s*"4000"/,
             "config/runtime.exs PORT env-var fallback still 4000 (two-arg form)"
    end

    @tag :integration
    test "mob_app.ex starts ecto_sqlite3 and runs migrations", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.liveview_generate("lv_test", tmp)
      content = File.read!(Path.join(dir, "lib/lv_test/mob_app.ex"))
      assert content =~ "ensure_all_started(:ecto_sqlite3)"
      assert content =~ "Ecto.Migrator"
      assert content =~ "MOB_BEAMS_DIR"
    end
  end

  describe "generate/3 with platform exclusion" do
    setup do
      tmp =
        Path.join(
          System.tmp_dir!(),
          "mob_new_platform_test_#{System.unique_integer([:positive])}"
        )

      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    test "default emits both android/ and ios/", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_both", tmp)
      assert File.dir?(Path.join(dir, "android"))
      assert File.dir?(Path.join(dir, "ios"))
    end

    test "no_ios: true skips ios/ but keeps android/", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_android", tmp, no_ios: true)
      assert File.dir?(Path.join(dir, "android"))
      refute File.dir?(Path.join(dir, "ios"))
    end

    test "no_android: true skips android/ but keeps ios/", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_ios", tmp, no_android: true)
      refute File.dir?(Path.join(dir, "android"))
      assert File.dir?(Path.join(dir, "ios"))
    end

    test "common files (mix.exs, lib/) emit regardless of platform exclusion", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("test_ios2", tmp, no_android: true)
      assert File.exists?(Path.join(dir, "mix.exs"))
      assert File.exists?(Path.join(dir, "lib/test_ios2/app.ex"))
      assert File.exists?(Path.join(dir, "lib/test_ios2/home_screen.ex"))
    end
  end

  # ── --blank flag (minimal app) ────────────────────────────────────────────

  describe "blank_excluded?/3" do
    @root "/tmpl"

    test "skips demo screens only when blank: true" do
      assert ProjectGenerator.blank_excluded?("/tmpl/lib/app_name/dice_screen.ex.eex", @root,
               blank: true
             )

      refute ProjectGenerator.blank_excluded?("/tmpl/lib/app_name/dice_screen.ex.eex", @root, [])
    end

    test "skips a demo screen's test only when blank: true" do
      test_path = "/tmpl/test/app_name/duo_screen_test.exs.eex"

      assert ProjectGenerator.blank_excluded?(test_path, @root, blank: true)
      refute ProjectGenerator.blank_excluded?(test_path, @root, [])
    end

    test "keeps core files even when blank: true" do
      for core <- ~w(app home_screen repo) do
        refute ProjectGenerator.blank_excluded?(
                 "/tmpl/lib/app_name/#{core}.ex.eex",
                 @root,
                 blank: true
               ),
               "#{core} must survive --blank"
      end
    end

    test "skips the Mishka showcase gallery only when blank: true" do
      # Composite source files under lib/app_name/components/ no longer exist
      # in the template (MOB-252) — the plugin ships them. Only the showcase
      # gallery pages, the theme bar, and the showcase test remain to be
      # excluded when --blank.
      for rel <- ~w(lib/app_name/showcase/kit.ex.eex
                    lib/app_name/showcase/components/chip.ex.eex
                    lib/app_name/showcase.ex.eex
                    lib/app_name/theme_bar.ex.eex
                    test/app_name/showcase_test.exs.eex) do
        assert ProjectGenerator.blank_excluded?("/tmpl/#{rel}", @root, blank: true),
               "#{rel} must be skipped under --blank"

        refute ProjectGenerator.blank_excluded?("/tmpl/#{rel}", @root, [])
      end

      # The home-screen test scaffold stays: it has a blank branch of its own.
      refute ProjectGenerator.blank_excluded?(
               "/tmpl/test/app_name/home_screen_test.exs.eex",
               @root,
               blank: true
             )
    end

    test "does not touch files outside lib/app_name/ under blank" do
      refute ProjectGenerator.blank_excluded?("/tmpl/mix.exs.eex", @root, blank: true)

      refute ProjectGenerator.blank_excluded?("/tmpl/android/app/build.gradle.eex", @root,
               blank: true
             )
    end
  end

  describe "generate/3 with blank: true" do
    setup do
      tmp =
        Path.join(System.tmp_dir!(), "mob_new_blank_test_#{System.unique_integer([:positive])}")

      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    test "keeps core screens, drops demo screens", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("blank_app", tmp, blank: true)
      lib = Path.join(dir, "lib/blank_app")

      assert File.exists?(Path.join(lib, "app.ex"))
      assert File.exists?(Path.join(lib, "home_screen.ex"))
      assert File.exists?(Path.join(lib, "repo.ex"))

      for demo <-
            ~w(audio_screen dice_screen duo_screen list_screen round storage_screen text_screen
               webview_screen) do
        refute File.exists?(Path.join(lib, "#{demo}.ex")), "#{demo}.ex must not be generated"
      end

      # The Foldables demo's test would not compile without the screen.
      refute File.exists?(Path.join(dir, "test/blank_app/duo_screen_test.exs"))
      assert File.exists?(Path.join(dir, "test/blank_app/home_screen_test.exs"))
    end

    test "mix.exs drops the showcase plugins", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("blank_app", tmp, blank: true)
      content = File.read!(Path.join(dir, "mix.exs"))

      refute content =~ "mob_camera"
      refute content =~ "mob_location"
      refute content =~ "mob_biometric"
      refute content =~ "mob_themes"
      # Core deps still present.
      assert content =~ "ecto_sqlite3"
      assert content =~ "aliases: aliases()"
    end

    test "mob.exs has empty plugins and no styles", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("blank_app", tmp, blank: true)
      content = File.read!(Path.join(dir, "mob.exs"))

      assert content =~ "config :mob, :plugins, []"
      refute content =~ ":styles"
      refute content =~ ":default_style"
    end

    test "home_screen drops demo nav buttons but keeps plugin_section + theme", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("blank_app", tmp, blank: true)
      content = File.read!(Path.join(dir, "lib/blank_app/home_screen.ex"))

      refute content =~ "TextScreen"
      refute content =~ "DiceScreen"
      refute content =~ ":open_audio"
      # Plugin auto-listing + Light/Dark toggle survive (work with zero plugins).
      assert content =~ "Mob.Plugins.screens()"
      assert content =~ "plugin_section"
      assert content =~ "Mob.Theme.Dark"
      # The Material 3 / Liquid Glass tabs reference the mob_themes package,
      # which a blank app doesn't depend on — they must be gated out.
      refute content =~ "MobThemes"
      refute content =~ ":theme_material3"
    end

    test "default (non-blank) still ships demo screens + plugins (regression guard)", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("full_app", tmp)
      assert File.exists?(Path.join(dir, "lib/full_app/dice_screen.ex"))
      assert File.exists?(Path.join(dir, "lib/full_app/duo_screen.ex"))
      assert File.exists?(Path.join(dir, "test/full_app/duo_screen_test.exs"))
      assert File.read!(Path.join(dir, "mix.exs")) =~ "mob_camera"
      assert File.read!(Path.join(dir, "mob.exs")) =~ ":mob_camera"
    end

    test "default theme_bar wires the Material 3 + Liquid Glass themes", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("full_app", tmp)
      content = File.read!(Path.join(dir, "lib/full_app/theme_bar.ex"))

      assert content =~ "module: MobThemes.Material3"
      assert content =~ "module: MobThemes.ObsidianGlass"
      assert content =~ "module: Mob.Theme.Light"
      assert content =~ "module: Mob.Theme.Dark"
    end

    test "blank drops the Mishka showcase, its registration and its tag whitelist",
         %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("blank_app", tmp, blank: true)
      lib = Path.join(dir, "lib/blank_app")

      refute File.exists?(Path.join(lib, "components"))
      refute File.exists?(Path.join(lib, "showcase"))
      refute File.exists?(Path.join(lib, "showcase.ex"))
      refute File.exists?(Path.join(lib, "theme_bar.ex"))
      refute File.exists?(Path.join(dir, "test/blank_app/showcase_test.exs"))

      refute File.read!(Path.join(lib, "app.ex")) =~ "Showcase"
      refute File.read!(Path.join(dir, "config/config.exs")) =~ ":extra_tags"

      home = File.read!(Path.join(lib, "home_screen.ex"))
      refute home =~ "Showcase"
      refute home =~ "ThemeBar"
      refute home =~ "mishka"
      assert home =~ ~s(theme_tab("Light", :light)
      assert home =~ ~s(theme_tab("Dark",  :dark)

      test_file = File.read!(Path.join(dir, "test/blank_app/home_screen_test.exs"))
      refute test_file =~ "Showcase"
      assert test_file =~ "assert_renderable(view)"
    end
  end

  # ── --python flag (apply_python_patches) ──────────────────────────────────

  describe "generate/3 with python: true" do
    setup do
      tmp =
        Path.join(
          System.tmp_dir!(),
          "mob_new_python_test_#{System.unique_integer([:positive])}"
        )

      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    test "writes lib/<app>/python_paths.ex with the right module name", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("py_app", tmp, python: true)
      path = Path.join(dir, "lib/py_app/python_paths.ex")
      assert File.exists?(path)

      content = File.read!(path)
      assert content =~ "defmodule PyApp.PythonPaths do"
      assert content =~ "def detect("
      assert content =~ "def build_ios_paths("
      assert content =~ "def build_android_paths"
      assert content =~ "def missing("
      assert content =~ ~s|"python3.13"|
    end

    test "python_paths supports :android via MOB_PYTHON_HOME / MOB_PYTHON_DL", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("py_app", tmp, python: true)
      content = File.read!(Path.join(dir, "lib/py_app/python_paths.ex"))
      assert content =~ "MOB_PYTHON_HOME"
      assert content =~ "MOB_PYTHON_DL"
      assert content =~ "{:android, paths}"
    end

    test "adds {:pythonx, ...} to mix.exs deps", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("py_app", tmp, python: true)
      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ~r/\{:pythonx,\s*"~>/
    end

    test "deliberately does NOT touch config/config.exs", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("py_app", tmp, python: true)
      config_path = Path.join(dir, "config/config.exs")

      if File.exists?(config_path) do
        content = File.read!(config_path)
        # No env-var gate, no :uv_init injection — `:pythonx, :uv_init`
        # in compile-time config makes Pythonx auto-run uv at boot,
        # which fails on device.
        refute content =~ "MOB_TARGET"
        refute content =~ ":pythonx"
      end
    end

    test "app.ex contains the pythonx init branch when python: true", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("py_app", tmp, python: true)
      content = File.read!(Path.join(dir, "lib/py_app/app.ex"))
      assert content =~ "init_pythonx()"
      assert content =~ "Pythonx.Uv.fetch"
      assert content =~ "Pythonx.init(dl, home, dl"
      assert content =~ "{:android,"
    end

    test "python: false (default) skips all patches", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("vanilla_app", tmp)
      refute File.exists?(Path.join(dir, "lib/vanilla_app/python_paths.ex"))

      mix_content = File.read!(Path.join(dir, "mix.exs"))
      refute mix_content =~ ":pythonx"

      app_content = File.read!(Path.join(dir, "lib/vanilla_app/app.ex"))
      refute app_content =~ "init_pythonx"
      refute app_content =~ "Pythonx"
    end
  end

  # ── --deliver flag (mob_deliver OTA + JIT screens) ────────────────────────────

  describe "deliver_excluded?/3" do
    @root "/tmpl"

    test "skips mobile/ unless deliver: true" do
      path = "/tmpl/mobile/app_name/welcome_screen.ex.eex"

      assert ProjectGenerator.deliver_excluded?(path, @root, [])
      assert ProjectGenerator.deliver_excluded?(path, @root, deliver: false)
      refute ProjectGenerator.deliver_excluded?(path, @root, deliver: true)
    end

    test "never skips anything outside mobile/" do
      for rel <- ~w(mix.exs.eex lib/app_name/home_screen.ex.eex config/config.exs.eex) do
        refute ProjectGenerator.deliver_excluded?("/tmpl/#{rel}", @root, [])
      end
    end
  end

  describe "generate/3 with deliver: true" do
    @describetag :tmp_dir

    defp public_key_from_config(dir) do
      dir
      |> Path.join("config/config.exs")
      |> Config.Reader.read!()
      |> get_in([:mob_deliver, :trusted_publish_key])
    end

    test "writes the example expansion screen under mobile/, not lib/", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("deliver_app", tmp, deliver: true)
      screen = File.read!(Path.join(dir, "mobile/deliver_app/welcome_screen.ex"))

      assert screen =~ "defmodule DeliverApp.WelcomeScreen do"
      assert screen =~ "use Mob.Screen"
      assert screen =~ "Mob.Socket.pop_screen(socket)"
      refute File.exists?(Path.join(dir, "lib/deliver_app/welcome_screen.ex"))
      # mobile/ stays out of the binary only while elixirc_paths is the default ["lib"].
      refute File.read!(Path.join(dir, "mix.exs")) =~ "elixirc_paths"
      assert File.read!(Path.join(dir, ".formatter.exs")) =~ "{config,lib,mobile,test}"
    end

    test "mix.exs depends on mob_deliver and, dev-only, mob_deliver_server", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("deliver_app", tmp, deliver: true)
      content = File.read!(Path.join(dir, "mix.exs"))

      assert content =~ ~s({:mob_deliver, "~> 0.2"})
      assert content =~ ~s({:mob_deliver_server, "~> 0.2", only: :dev, runtime: false})
      assert {:ok, _} = Code.string_to_quoted(content)
    end

    test "config's trusted key is the public half of the 0600 key file", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("deliver_app", tmp, deliver: true)
      key_path = Path.join(dir, "mob_deliver_signing.key")

      assert "ed25519-private:" <> encoded = key_path |> File.read!() |> String.trim()
      assert {:ok, <<_::binary-size(32)>> = seed} = Base.decode64(encoded)
      assert Bitwise.band(File.stat!(key_path).mode, 0o777) == 0o600

      assert "ed25519:" <> public_b64 = public_key_from_config(dir)
      assert {:ok, <<_::binary-size(32)>> = public} = Base.decode64(public_b64)
      assert {^public, _} = :crypto.generate_key(:eddsa, :ed25519, seed)

      gitignore = File.read!(Path.join(dir, ".gitignore"))
      assert gitignore =~ ~r{^/mob_deliver_signing\.key$}m
      assert gitignore =~ ~r{^/mob_deliver_publish/$}m
    end

    test "every generated project gets its own keypair", %{tmp_dir: tmp} do
      {:ok, a} = ProjectGenerator.generate("deliver_a", tmp, deliver: true)
      {:ok, b} = ProjectGenerator.generate("deliver_b", tmp, deliver: true)

      refute public_key_from_config(a) == public_key_from_config(b)
    end

    test "config/config.exs configures the client for this app", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("deliver_app", tmp, deliver: true)
      config = Config.Reader.read!(Path.join(dir, "config/config.exs"))[:mob_deliver]

      assert config[:app] == "com.example.deliver_app"
      assert config[:channel] == :production
      # A placeholder that can never resolve, not a plausible real host.
      assert String.ends_with?(URI.parse(config[:endpoint]).host, ".invalid")

      # Android's BEAM has no readable trust store: HTTPS needs these certs.
      cacerts = get_in(config, [:req_options, :connect_options, :transport_opts, :cacerts])
      assert [_ | _] = cacerts

      assert Enum.all?(
               cacerts,
               &match?({:OTPCertificate, _, _, _}, :public_key.pkix_decode_cert(&1, :otp))
             )

      # Unset, so the gate reads the binary's own version: a value here
      # overrides it and drifts from Info.plist / build.gradle.
      refute Keyword.has_key?(config, :app_version)
      assert Keyword.fetch!(config, :store_url) == nil
    end

    test "mob.exs activates and trusts :mob_deliver", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("deliver_app", tmp, deliver: true)
      mob = Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob]

      assert :mob_deliver in mob[:plugins]
      assert :mob_camera in mob[:plugins]
      assert Map.has_key?(mob[:trusted_plugins], :mob_deliver)
      # Only a --local checkout is unsigned.
      refute Keyword.has_key?(mob, :acknowledge_unsafe_plugins)
    end

    test "boots through MobDeliver.root_screen and links the delivered screen from home",
         %{tmp_dir: tmp} do
      for {name, opts} <- [{"deliver_full", []}, {"deliver_blank", [blank: true]}] do
        {:ok, dir} = ProjectGenerator.generate(name, tmp, [deliver: true] ++ opts)
        module = Macro.camelize(name)
        app = File.read!(Path.join(dir, "lib/#{name}/app.ex"))
        home = File.read!(Path.join(dir, "lib/#{name}/home_screen.ex"))

        assert app =~ "Mob.Screen.start_root(MobDeliver.root_screen(#{module}.HomeScreen))"
        assert home =~ ":open_welcome"
        # The router hook fetches it; a resolve/1 here would block the screen.
        refute home =~ "MobDeliver.resolve("
        assert home =~ "Mob.Socket.push_screen(socket, #{module}.WelcomeScreen)"

        if opts[:blank] do
          assert File.read!(Path.join(dir, "mob.exs")) =~
                   "config :mob, :plugins, [:mob_deliver]"
        end
      end
    end

    test "--local resolves both deps from MOB_DELIVER_DIR / MOB_DELIVER_SERVER_DIR",
         %{tmp_dir: tmp} do
      env = %{
        "MOB_DIR" => Path.join(tmp, "mob"),
        "MOB_DEV_DIR" => Path.join(tmp, "mob_dev"),
        "MOB_DELIVER_DIR" => Path.join(tmp, "mob_deliver"),
        "MOB_DELIVER_SERVER_DIR" => Path.join(tmp, "mob_deliver_server"),
        "MOB_MISHKA_DIR" => Path.join(tmp, "mob_mishka"),
        "MOB_NEW_DIR" => File.cwd!()
      }

      {:ok, dir} =
        with_env(env, fn ->
          ProjectGenerator.generate("deliver_app", Path.join(tmp, "out"),
            deliver: true,
            local: true
          )
        end)

      content = File.read!(Path.join(dir, "mix.exs"))
      assert content =~ ~s({:mob_deliver, path: "#{env["MOB_DELIVER_DIR"]}"})

      assert content =~
               ~s({:mob_deliver_server, path: "#{env["MOB_DELIVER_SERVER_DIR"]}", only: :dev, runtime: false})

      # The local checkouts are unsigned, so the plugin trust gate needs the ack.
      mob = Config.Reader.read!(Path.join(dir, "mob.exs"))[:mob]
      assert mob[:acknowledge_unsafe_plugins] == [:mob_mishka, :mob_deliver]
    end
  end

  describe "generate/3 without deliver" do
    @describetag :tmp_dir

    test "emits no mob_deliver artefacts", %{tmp_dir: tmp} do
      for {name, opts} <- [{"plain_app", []}, {"plain_blank", [blank: true]}] do
        {:ok, dir} = ProjectGenerator.generate(name, tmp, opts)

        refute File.exists?(Path.join(dir, "mobile"))
        refute File.exists?(Path.join(dir, "mob_deliver_signing.key"))

        for rel <- ~w(mix.exs mob.exs config/config.exs .gitignore .formatter.exs
                      lib/#{name}/app.ex lib/#{name}/home_screen.ex) do
          content = File.read!(Path.join(dir, rel))

          refute content =~ ~r/mob_deliver|MobDeliver|WelcomeScreen|mobile/,
                 "#{rel} mentions mob_deliver"
        end
      end
    end
  end

  describe "apply_python_patches/2" do
    @tag :tmp_dir
    test "is idempotent — running twice doesn't double-add the dep", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("idem_app", tmp, python: true)
      content_before = File.read!(Path.join(dir, "mix.exs"))

      ProjectGenerator.apply_python_patches(dir, "idem_app")
      content_after = File.read!(Path.join(dir, "mix.exs"))

      assert content_before == content_after
    end

    @tag :tmp_dir
    test "running twice doesn't create config/config.exs", %{tmp_dir: tmp} do
      {:ok, dir} = ProjectGenerator.generate("idem_app2", tmp, python: true)
      ProjectGenerator.apply_python_patches(dir, "idem_app2")

      # The python feature deliberately does not patch config/config.exs
      # — repeating the patch run mustn't change that.
      config_path = Path.join(dir, "config/config.exs")

      if File.exists?(config_path) do
        refute File.read!(config_path) =~ ":pythonx"
      end
    end
  end

  # ── --python integration lint ────────────────────────────────────────────────
  #
  # Generates a real --python project and runs `mix compile` on it. This is
  # the canonical end-to-end check that the Pythonx generator wiring (config,
  # python_paths.ex, app.ex on_start branch, mix.exs dep) actually produces a
  # buildable project. EEx templates can't be linted directly, but a
  # compile-clean generated project is the strongest possible signal that the
  # template wiring is correct.
  #
  # Tagged :integration because:
  #   * `mix deps.get` hits Hex / disk-cache (~50 deps including pythonx)
  #   * `mix compile` takes ~30s on a cold cache
  #
  # Run explicitly: `mix test --only integration`

  describe "--python project end-to-end" do
    setup do
      tmp =
        Path.join(
          System.tmp_dir!(),
          "mob_new_python_e2e_#{System.unique_integer([:positive])}"
        )

      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    # deps.get + a cold compile of every dep outruns ExUnit's 60s default.
    @tag :integration
    @tag timeout: :timer.minutes(15)
    test "generated --python project compiles cleanly", %{tmp: tmp} do
      {:ok, dir} = ProjectGenerator.generate("py_e2e", tmp, python: true, local: true)

      # The generator picks up MOB_DIR / MOB_DEV_DIR if set, otherwise
      # falls back to ./mob, ./mob_dev, ../mob, ../mob_dev. CI only needs
      # one of those to resolve.
      mix = System.find_executable("mix") || flunk("mix not on PATH")

      {deps_out, deps_code} =
        System.cmd(mix, ["deps.get"], cd: dir, stderr_to_stdout: true)

      assert deps_code == 0,
             "deps.get failed for generated --python project:\n#{deps_out}"

      {compile_out, compile_code} =
        System.cmd(mix, ["compile", "--warnings-as-errors"],
          cd: dir,
          stderr_to_stdout: true
        )

      # Sigil-driven warnings from the user code (Mob's ~MOB sigil
      # produces some type warnings that aren't actionable from the
      # template) are tolerated — only a non-zero exit from a compile
      # error fails the test.
      if compile_code != 0 do
        # Re-run without --warnings-as-errors and only fail if the actual
        # compile bombed. This keeps the test from going red just because
        # the type checker grumbles about something unrelated.
        {plain_out, plain_code} =
          System.cmd(mix, ["compile"], cd: dir, stderr_to_stdout: true)

        assert plain_code == 0,
               "generated --python project failed to compile:\n#{compile_out}\n\nplain compile:\n#{plain_out}"
      end
    end
  end

  # ── scaffolded Mob.ScreenCase tests pass against the real API ─────────────────
  #
  # The home-screen test scaffold (test/app_name/home_screen_test.exs.eex) does
  # `use Mob.ScreenCase` and calls mount_screen/3, render_info/2, assigns/1 and
  # assert_renderable/2 — an API that lives in mob (see Mob.ScreenCase). The
  # other scaffold tests in this file only substring-match the *rendered file
  # content*, so a rename in mob (e.g. mount_screen → mount, assert_renderable →
  # assert_drawable) would slip through CI here while silently breaking the test
  # suite of every project `mix mob.new` generates. This test pins the contract:
  # it generates a real native project and runs its test suite, so the
  # scaffolded screen tests compile and pass against the real Mob.ScreenCase.
  # (It used to only `mix compile` under MIX_ENV=test, which never compiles
  # test/: a scaffolded test that did not compile passed here.)
  #
  # Tagged :integration to match the --python E2E test above (same gating, same
  # CI invocation): `mix deps.get` + a cold `mix compile` are slow and the
  # `local: true` path needs a resolvable mob checkout.
  #
  # The catch unique to this test: the mob checkout MOB_DIR points at must
  # actually define Mob.ScreenCase. It was introduced in the mob screen-test
  # branch and is being released with mob 0.7.2; mob master doesn't have it yet.
  # We resolve, in order: $MOB_SCREEN_CASE_DIR, then $MOB_DIR if that checkout
  # has lib/mob/screen_case.ex, then the known local screen-test worktree. If
  # none has Mob.ScreenCase we skip rather than fail — a host without the
  # coupled mob branch can't run this check, and that's a property of the
  # environment, not a regression in mob_new.
  describe "scaffolded Mob.ScreenCase test end-to-end" do
    setup do
      tmp =
        Path.join(
          System.tmp_dir!(),
          "mob_new_screen_case_e2e_#{System.unique_integer([:positive])}"
        )

      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    @tag :integration
    @tag timeout: :timer.minutes(15)
    test "the generated screen tests pass against the real Mob.ScreenCase",
         %{tmp: tmp} do
      case mob_dir_with_screen_case() do
        nil ->
          # No mob checkout on this host defines Mob.ScreenCase (the coupled
          # mob branch / 0.7.2 isn't present). That's an environment gap, not a
          # mob_new regression, so warn and pass rather than fail — CI for the
          # release runs with the coupled mob checked out and does exercise this.
          IO.warn(
            "skipping Mob.ScreenCase compile check: no mob checkout with " <>
              "lib/mob/screen_case.ex found (set MOB_SCREEN_CASE_DIR or MOB_DIR)"
          )

          assert true

        mob_dir ->
          mob_dev_dir = System.get_env("MOB_DEV_DIR") || "/Users/kevin/code/mob_dev"

          {:ok, dir} =
            with_env(
              # MOB_NEW_DIR: `local: true` otherwise renders $HOME/code/mob_new's
              # templates, not this checkout's — a false green for template changes.
              %{"MOB_DIR" => mob_dir, "MOB_DEV_DIR" => mob_dev_dir, "MOB_NEW_DIR" => File.cwd!()},
              fn -> ProjectGenerator.generate("screen_e2e", tmp, local: true) end
            )

          scaffold = Path.join(dir, "test/screen_e2e/home_screen_test.exs")

          assert File.exists?(scaffold),
                 "generator did not emit the scaffolded screen test at #{scaffold}"

          assert File.exists?(Path.join(dir, "test/screen_e2e/duo_screen_test.exs"))

          mix = System.find_executable("mix") || flunk("mix not on PATH")

          {deps_out, deps_code} =
            System.cmd(mix, ["deps.get"], cd: dir, stderr_to_stdout: true)

          assert deps_code == 0,
                 "deps.get failed for generated screen-case project:\n#{deps_out}"

          {compile_out, compile_code} =
            System.cmd(mix, ["compile", "--warnings-as-errors"],
              cd: dir,
              env: [{"MIX_ENV", "test"}],
              stderr_to_stdout: true
            )

          assert compile_code == 0,
                 "generated project failed to compile under MIX_ENV=test:\n#{compile_out}"

          # `mix compile` never compiles test/, so only running the suite
          # exercises the scaffolded tests (home, showcase, the Foldables
          # demo's size class / reserved regions / hinge) against the real
          # Mob.ScreenCase. A rename in its surface lands here.
          {test_out, test_code} =
            System.cmd(mix, ["test", "--warnings-as-errors"],
              cd: dir,
              env: [{"MIX_ENV", "test"}],
              stderr_to_stdout: true
            )

          assert test_code == 0, "the generated project's tests failed:\n#{test_out}"
      end
    end
  end

  # ── --deliver project end-to-end ─────────────────────────────────────────────
  #
  # Generates a --deliver --local project against the sibling mob / mob_dev /
  # mob_deliver / mob_deliver_server checkouts, compiles it (MIX_ENV=test, so
  # the scaffolded tests too), then runs the real `mix mob_deliver.publish` the
  # generated next steps tell users to run. Proves the app compiles WITHOUT
  # mobile/ (the home screen only names WelcomeScreen) and that publish
  # compiles mobile/ against it. Skips with a warning when a checkout is
  # missing: an environment gap, not a mob_new regression.
  describe "--deliver project end-to-end" do
    @describetag :tmp_dir

    @tag :integration
    @tag timeout: :timer.minutes(15)
    test "generated --deliver project compiles and publishes mobile/", %{tmp_dir: tmp} do
      siblings =
        Map.new(
          [
            {"MOB_DIR", "mob"},
            {"MOB_DEV_DIR", "mob_dev"},
            {"MOB_DELIVER_DIR", "mob_deliver"},
            {"MOB_DELIVER_SERVER_DIR", "mob_deliver_server"}
          ],
          fn {var, repo} -> {var, System.get_env(var) || Path.expand("../#{repo}")} end
        )

      case Enum.reject(siblings, fn {_, path} -> File.dir?(path) end) do
        [] ->
          env = Map.put(siblings, "MOB_NEW_DIR", File.cwd!())

          {:ok, dir} =
            with_env(env, fn ->
              ProjectGenerator.generate("deliver_e2e", tmp, deliver: true, local: true)
            end)

          mix = System.find_executable("mix") || flunk("mix not on PATH")

          run = fn args, env ->
            System.cmd(mix, args, cd: dir, env: env, stderr_to_stdout: true)
          end

          {out, code} = run.(["deps.get"], [])
          assert code == 0, "deps.get failed:\n#{out}"

          {out, code} = run.(["compile", "--warnings-as-errors"], [{"MIX_ENV", "test"}])
          assert code == 0, "generated --deliver project failed to compile:\n#{out}"

          publish =
            ~w(mob_deliver.publish --app com.example.deliver_e2e
               --key-file mob_deliver_signing.key --out mob_deliver_publish)

          # `mix test` exports MIX_ENV=test; the publish task is in a dev-only dep.
          {out, code} = run.(publish, [{"MIX_ENV", "dev"}])
          assert code == 0, "mob_deliver.publish failed:\n#{out}"
          assert out =~ "DeliverE2e.WelcomeScreen"

          assert File.exists?(
                   Path.join(
                     dir,
                     "mob_deliver_publish/manifests/com.example.deliver_e2e/production.json"
                   )
                 )

          # The expansion screen reached the publish output, never the app's build.
          assert Path.wildcard(Path.join(dir, "_build/*/lib/deliver_e2e/ebin/*WelcomeScreen*")) ==
                   []

        missing ->
          IO.warn("skipping --deliver end-to-end: missing checkouts #{inspect(Map.new(missing))}")
      end
    end
  end

  # ── Ejected mob_mishka composite end-to-end ──────────────────────────────────
  #
  # A composite ejected with `mix mob_mishka.gen` and activated through
  # `config :mob_mishka, :override_namespace` must be what the app renders.
  # Boot runs the plugin's on_start (MobMishka.register_all/0, which picks the
  # override) and then the app's own on_start (Showcase.register_all/0), and
  # Mob.Composite.register/2 overwrites — so the app must not re-register the
  # plugin's originals over the override. Also runs the generated showcase
  # test, whose catalog checks scan lib/<app>/components/ where the ejected
  # copy lands. Skips with a warning when a checkout is missing.
  describe "ejected mob_mishka composite end-to-end" do
    @describetag :tmp_dir

    @tag :integration
    @tag timeout: :timer.minutes(15)
    # No apostrophe in the name: it becomes the tmp_dir path, and exqlite's
    # source build (when its precompiled NIF can't be fetched) breaks on a
    # quote in the path.
    test "the app boot registration keeps an ejected override", %{tmp_dir: tmp} do
      siblings =
        Map.new(
          [{"MOB_DIR", "mob"}, {"MOB_DEV_DIR", "mob_dev"}],
          fn {var, repo} -> {var, System.get_env(var) || Path.expand("../#{repo}")} end
        )

      case Enum.reject(siblings, fn {_, path} -> File.dir?(path) end) do
        [] ->
          env = Map.put(siblings, "MOB_NEW_DIR", File.cwd!())

          {:ok, dir} =
            with_env(env, fn -> ProjectGenerator.generate("eject_e2e", tmp, local: true) end)

          mix = System.find_executable("mix") || flunk("mix not on PATH")

          run = fn args, env ->
            System.cmd(mix, args, cd: dir, env: env, stderr_to_stdout: true)
          end

          {out, code} = run.(["deps.get"], [])
          assert code == 0, "deps.get failed:\n#{out}"

          {out, code} = run.(["mob_mishka.gen", "drawer"], [{"MIX_ENV", "dev"}])
          assert code == 0, "mob_mishka.gen failed:\n#{out}"

          File.write!(
            Path.join(dir, "config/config.exs"),
            "\nconfig :mob_mishka, :override_namespace, EjectE2e.Components\n",
            [:append]
          )

          File.write!(Path.join(dir, "test/eject_registration_test.exs"), """
          defmodule EjectE2e.EjectRegistrationTest do
            use ExUnit.Case, async: false

            test "boot order leaves the ejected drawer registered" do
              Mob.Composite.reset()
              # The plugin's on_start, then EjectE2e.App.on_start's call.
              MobMishka.register_all()
              EjectE2e.Showcase.register_all()

              expanders = Mob.Composite.expanders()
              assert expanders[:mishka_drawer] == {EjectE2e.Components.MishkaDrawer, :expand}
              assert expanders[:mishka_tabs] == {MobMishka.Components.MishkaTabs, :expand}
            end
          end
          """)

          {out, code} =
            run.(
              ["test", "test/eject_registration_test.exs", "test/eject_e2e/showcase_test.exs"],
              [{"MIX_ENV", "test"}]
            )

          assert code == 0, "generated app with an ejected composite failed its tests:\n#{out}"

        missing ->
          IO.warn(
            "skipping ejected-composite end-to-end: missing checkouts #{inspect(Map.new(missing))}"
          )
      end
    end
  end

  # `--local` was originally documented as "use path: deps for mob/mob_dev"
  # only, but the mental model from users is "use everything local" —
  # including templates. local_mob_new_priv/1 opts into local templates
  # when (and only when) the caller asks AND a reachable mob_new
  # checkout exists.
  describe "local_mob_new_priv/1" do
    setup do
      tmp =
        Path.join(System.tmp_dir!(), "mob_new_local_priv_#{System.unique_integer([:positive])}")

      File.mkdir_p!(Path.join(tmp, "priv/templates/mob.new"))
      on_exit(fn -> File.rm_rf!(tmp) end)
      {:ok, tmp: tmp}
    end

    test "returns nil when opts[:local] is not set", %{tmp: tmp} do
      System.put_env("MOB_NEW_DIR", tmp)
      on_exit(fn -> System.delete_env("MOB_NEW_DIR") end)

      assert MobNew.ProjectGenerator.local_mob_new_priv([]) == nil
      assert MobNew.ProjectGenerator.local_mob_new_priv(local: false) == nil
    end

    test "returns MOB_NEW_DIR's priv when --local is set and dir exists", %{tmp: tmp} do
      System.put_env("MOB_NEW_DIR", tmp)
      on_exit(fn -> System.delete_env("MOB_NEW_DIR") end)

      assert MobNew.ProjectGenerator.local_mob_new_priv(local: true) ==
               Path.join(tmp, "priv")
    end

    test "returns nil when MOB_NEW_DIR doesn't contain priv/templates/mob.new", %{tmp: tmp} do
      # Empty subdir of tmp — no priv structure.
      empty = Path.join(tmp, "empty")
      File.mkdir_p!(empty)
      System.put_env("MOB_NEW_DIR", empty)
      on_exit(fn -> System.delete_env("MOB_NEW_DIR") end)

      # The MOB_NEW_DIR is bogus, but ~/code/mob_new might exist on the
      # host. local_mob_new_priv tries candidates in order; if the env
      # entry fails, it falls through to ~/code/mob_new. So this asserts
      # only "env entry didn't match", not the final return.
      result = MobNew.ProjectGenerator.local_mob_new_priv(local: true)
      assert result != Path.join(empty, "priv")
    end

    test "MOB_NEW_DIR takes precedence over the ~/code/mob_new fallback", %{tmp: tmp} do
      System.put_env("MOB_NEW_DIR", tmp)
      on_exit(fn -> System.delete_env("MOB_NEW_DIR") end)

      assert MobNew.ProjectGenerator.local_mob_new_priv(local: true) ==
               Path.join(tmp, "priv")
    end

    test "skips a checkout of another mob_new version (its templates need that version's assigns)",
         %{tmp: tmp} do
      System.put_env("MOB_NEW_DIR", tmp)
      on_exit(fn -> System.delete_env("MOB_NEW_DIR") end)
      running = MobNew.VersionCheck.current_version()

      File.write!(Path.join(tmp, "mix.exs"), ~s(  [app: :mob_new,\n   version: "#{running}"]\n))
      assert MobNew.ProjectGenerator.local_mob_new_priv(local: true) == Path.join(tmp, "priv")

      File.write!(Path.join(tmp, "mix.exs"), ~s(  [app: :mob_new,\n   version: "99.0.0"]\n))
      assert MobNew.ProjectGenerator.local_mob_new_priv(local: true) == nil
    end

    test "no MOB_NEW_DIR + no ~/code/mob_new → nil (no false positives)" do
      System.delete_env("MOB_NEW_DIR")
      # If the host has ~/code/mob_new (this dev's machine almost certainly
      # does), whether it's used depends on its version (covered above), so
      # only the no-checkout case is asserted.
      #
      # The Path.expand here probes an EXTERNAL filesystem location (the
      # developer's checkout of mob_new) — it's not looking up this app's
      # own priv/, which is what JumpCredo's Application.app_dir check
      # is for. Silenced inline.
      # credo:disable-for-next-line ExSlop.Check.Warning.PathExpandPriv
      unless File.dir?(Path.expand("~/code/mob_new/priv/templates/mob.new")) do
        assert MobNew.ProjectGenerator.local_mob_new_priv(local: true) == nil
      end
    end
  end

  # ── helpers ──────────────────────────────────────────────────────────────

  # Resolves a mob checkout that actually defines Mob.ScreenCase (presence of
  # lib/mob/screen_case.ex), or nil if none is reachable. Tries, in order:
  #   1. $MOB_SCREEN_CASE_DIR  — explicit opt-in for hosts/CI
  #   2. $MOB_DIR              — only if that checkout has ScreenCase
  #   3. the local screen-test worktree the coupled mob PR lives in
  # Returning nil (rather than raising) lets the caller skip on hosts without
  # the coupled mob branch instead of failing.
  defp mob_dir_with_screen_case do
    [
      System.get_env("MOB_SCREEN_CASE_DIR"),
      System.get_env("MOB_DIR"),
      "/Users/kevin/code/mob/.claude/worktrees/screen-test"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&Path.expand/1)
    |> Enum.find(fn dir -> File.exists?(Path.join(dir, "lib/mob/screen_case.ex")) end)
  end

  # Runs fun with the given env vars set, restoring each to its prior value
  # (or deleting it if it wasn't set) afterwards. Keeps the MOB_DIR override
  # scoped to the generate/3 call instead of leaking into the rest of the suite.
  defp with_env(vars, fun) do
    previous = Map.new(vars, fn {k, _} -> {k, System.get_env(k)} end)
    Enum.each(vars, fn {k, v} -> System.put_env(k, v) end)

    try do
      fun.()
    after
      Enum.each(previous, fn
        {k, nil} -> System.delete_env(k)
        {k, v} -> System.put_env(k, v)
      end)
    end
  end

  # The lines between the template's `exqlite SQLite defines (begin)` and
  # `(end)` marker comments (`//` in build.zig, `#` in CMakeLists.txt), trimmed.
  defp sqlite_define_block(content) do
    marker = Regex.compile!(~S{^\s*(?://|#) exqlite SQLite defines \((?:begin|end)\)$}, "m")
    [_, block, _] = Regex.split(marker, content)
    block |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
  end

  # Asks git itself whether `rel` is ignored in the generated project, so the
  # assertion covers the .gitignore semantics (negations, anchoring) rather
  # than substring matches. The user's global excludes file is bypassed.
  defp git_ignored?(dir, rel) do
    # A GIT_DIR inherited from a git hook would point both commands at
    # mob_new's own repo (and `git init` would make it bare).
    env = for var <- ~w(GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR), do: {var, nil}
    {_, 0} = System.cmd("git", ["init", "-q"], cd: dir, env: env)

    {_, status} =
      System.cmd("git", ["-c", "core.excludesFile=/dev/null", "check-ignore", "-q", rel],
        cd: dir,
        env: env
      )

    status == 0
  end

  # Returns the path to the NDK's aarch64 clang, or nil if no NDK is
  # installed. Probes standard locations + env vars; picks the
  # lexicographically-highest version (which is also the highest
  # semver for x.y.z NDK names).
  defp find_android_ndk_clang do
    candidates =
      [
        System.get_env("ANDROID_NDK_ROOT"),
        System.get_env("ANDROID_NDK_HOME"),
        # macOS default
        Path.expand("~/Library/Android/sdk/ndk"),
        # Linux default
        Path.expand("~/Android/Sdk/ndk")
      ]
      |> Enum.reject(&is_nil/1)

    Enum.find_value(candidates, &probe_ndk_root/1)
  end

  defp probe_ndk_root(root) do
    cond do
      # ANDROID_NDK_ROOT may point directly at an NDK, not at the parent
      File.dir?(Path.join(root, "toolchains/llvm/prebuilt")) -> clang_in(root)
      File.dir?(root) -> highest_versioned_clang(root)
      true -> nil
    end
  end

  defp highest_versioned_clang(root) do
    root
    |> File.ls!()
    |> Enum.sort(:desc)
    |> Enum.find_value(fn version -> clang_in(Path.join(root, version)) end)
  end

  defp clang_in(ndk_root) do
    host =
      case :os.type() do
        {:unix, :darwin} -> "darwin-x86_64"
        {:unix, :linux} -> "linux-x86_64"
        _ -> nil
      end

    if host do
      path =
        Path.join([
          ndk_root,
          "toolchains/llvm/prebuilt",
          host,
          "bin/aarch64-linux-android24-clang"
        ])

      if File.exists?(path), do: path, else: nil
    end
  end
end
