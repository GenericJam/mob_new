defmodule MobNew.Templates.IosHeaderDepsTest do
  # MOB-407: the iOS build files compile ObjC and Swift through `xcrun` Run
  # steps, and addFileArg tracked only the .m (and the .swift files). After mob
  # added a property to ios/MobNode.h, an incremental build reused the old
  # MobNode.o, the app linked, and it crashed on the first text field with
  # `-[MobNode setOnFinalizeText:]: unrecognized selector`. The ObjC steps now
  # hand zig clang's dependency file and the Swift step tracks mob's headers.
  # This runs each generated build file for real, with the real compilers and
  # a faked link, edits a mob header between builds and checks which steps
  # zig reran.
  #
  # The same harness checks the iOS floor of every object (MOB-201): Zig
  # stamped its own default minimum (18.0 with Zig 0.17) on the objects it
  # compiles itself, so the link of a 17.0 app warned that they were "built
  # for newer 'iOS-simulator' version (18.0) than being linked (17.0)".
  #
  # And the iOS SDK gates (MOB-201): mob_dev passes -Dios_sdk_defines with one
  # MOB_IOS_SDK_<MAJOR>_<MINOR> per gate the build's SDK meets, and the build
  # files put -D<name> on every Swift and ObjC compile, so mob's code for API
  # an older SDK lacks compiles only against an SDK that has it.
  use ExUnit.Case, async: true

  alias MobNew.ProjectGenerator

  cond do
    System.find_executable("zig") == nil -> @moduletag skip: "zig not on PATH"
    System.find_executable("xcrun") == nil -> @moduletag skip: "xcrun not on PATH (needs Xcode)"
    true -> :ok
  end

  # A cold zig cache (CI) compiles compiler_rt for each target first.
  @moduletag timeout: :timer.minutes(5)

  # mob_dev computes the SDK defines (MobDev.Toolchain, a self-contained
  # module); the effect test loads it from the mob_dev checkout the other
  # local-path tests use.
  @mob_dev_toolchain Path.join(
                       System.get_env("MOB_DEV_DIR") || Path.expand("../mob_dev"),
                       "lib/mob_dev/toolchain.ex"
                     )

  @node_h """
  #import <Foundation/Foundation.h>
  @interface MobNode : NSObject
  @property (nonatomic, copy) NSString *text;
  @end
  """

  setup do
    tmp = Path.join(System.tmp_dir!(), "ios_header_deps_#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp)
    on_exit(fn -> File.rm_rf!(tmp) end)
    {:ok, project} = ProjectGenerator.generate("deps_app", tmp)
    %{tmp: tmp, project: project, stubs: write_stubs(tmp, project)}
  end

  for {template, sdk} <- [{"build.zig", "iphonesimulator"}, {"build_device.zig", "iphoneos"}] do
    test "#{template}: a mob header edit recompiles the ObjC and Swift that read it", ctx do
      first = build(ctx, unquote(template), unquote(sdk), "first")
      assert compiled?(first, "MobNode.m") and compiled?(first, "mob_beam.m")
      assert swift_compiled?(first)

      # Nothing changed: the dependency files must not make every build dirty.
      unchanged = build(ctx, unquote(template), unquote(sdk), "unchanged")
      assert compile_calls(unchanged) == []

      File.write!(
        Path.join(ctx.stubs.mob, "ios/MobNode.h"),
        String.replace(@node_h, "@end", "@property (nonatomic, copy) id onFinalizeText;\n@end")
      )

      edited = build(ctx, unquote(template), unquote(sdk), "edited")
      assert compiled?(edited, "MobNode.m"), "MobNode.o was reused after MobNode.h changed"
      assert swift_compiled?(edited), "swiftc didn't rerun after a bridged header changed"
      refute compiled?(edited, "mob_beam.m"), "mob_beam.m doesn't include MobNode.h"
    end
  end

  for {template, sdk} <- [{"build.zig", "iphonesimulator"}, {"build_device.zig", "iphoneos"}] do
    test "#{template}: every object carries the app's iOS floor", ctx do
      calls = build(ctx, unquote(template), unquote(sdk), "floor", "objects")
      floor = swift_target_floor(calls)
      out = Path.join(ctx.tmp, "zig-out-#{unquote(template)}")
      objects = Path.wildcard(Path.join(out, "**/*.o"))
      assert "driver_tab_ios.o" in Enum.map(objects, &Path.basename/1)

      for object <- objects do
        assert object_minos(object) == floor,
               "#{Path.basename(object)} is built for iOS #{object_minos(object)}, the app's floor is #{floor}"
      end
    end
  end

  # mob's three ObjC files, AppDelegate, beam_main and a plugin's ObjC NIF.
  @objc_sources ~w(AppDelegate.m MobNode.m beam_main.m mob_beam.m mob_nif.m probe_nif.m)

  for {template, sdk} <- [{"build.zig", "iphonesimulator"}, {"build_device.zig", "iphoneos"}] do
    test "#{template}: ios_sdk_defines reaches swiftc and every ObjC compile", ctx do
      plugin_nif = Path.join(ctx.tmp, "stubs/src/probe_nif.m")
      File.write!(plugin_nif, "int probe_nif_stub(void) { return 0; }\n")
      plugin = ["-Dplugin_c_nifs=#{plugin_nif}"]

      defines = ["-Dios_sdk_defines=MOB_IOS_SDK_27_1, MOB_IOS_SDK_99_0 ,," | plugin]
      calls = build(ctx, unquote(template), unquote(sdk), "defines", "objects", defines)
      {swift, objc} = swift_and_objc_compiles(calls)
      assert objc_sources(objc) == @objc_sources

      for call <- [swift | objc] do
        assert "-DMOB_IOS_SDK_27_1" in call and "-DMOB_IOS_SDK_99_0" in call,
               "missing an SDK define: #{Enum.join(call, " ")}"
      end

      calls = build(ctx, unquote(template), unquote(sdk), "no-defines", "objects", plugin)
      {swift, objc} = swift_and_objc_compiles(calls)
      assert objc_sources(objc) == @objc_sources

      for call <- [swift | objc] do
        refute Enum.any?(call, &String.starts_with?(&1, "-DMOB_IOS_SDK_")), Enum.join(call, " ")
      end
    end
  end

  # The probes reference UIHingeInteraction, which the iOS 27.1 SDK adds:
  # without the define they compile on any SDK, with it only on 27.1+.
  @swift_probe """
  import UIKit
  #if MOB_IOS_SDK_27_1
  @available(iOS 27.1, *)
  public func mobSdkProbeHinge() -> AnyClass { UIHingeInteraction.self }
  @_cdecl("mob_swift_probe_27_1") public func mobSwiftProbeIn() -> Int32 { 1 }
  #else
  @_cdecl("mob_swift_probe_fallback") public func mobSwiftProbeOut() -> Int32 { 0 }
  #endif
  """

  @objc_probe """
  #import <UIKit/UIKit.h>
  #ifdef MOB_IOS_SDK_27_1
  API_AVAILABLE(ios(27.1)) Class mob_objc_probe_27_1(void) { return [UIHingeInteraction class]; }
  #else
  int mob_objc_probe_fallback(void) { return 0; }
  #endif
  """

  # Whether the selected Xcode's `sdk` is iOS 27.1 or later, read at compile
  # time for the skip below (nil without xcrun: the module is skipped then).
  sdk_has_27_1? = fn sdk ->
    with xcrun when xcrun != nil <- System.find_executable("xcrun"),
         {out, 0} <- System.cmd(xcrun, ["--sdk", sdk, "--show-sdk-version"]) do
      [major, minor | _] = out |> String.trim() |> String.split(".") |> Kernel.++(["0"])
      {String.to_integer(major), String.to_integer(minor)} >= {27, 1}
    end
  end

  for {template, sdk} <- [{"build.zig", "iphonesimulator"}, {"build_device.zig", "iphoneos"}] do
    # Only when missing: a test tag, even `skip: nil`, overrides the module's
    # skip (no zig / no Xcode).
    unless File.exists?(@mob_dev_toolchain) do
      @tag skip: "no mob_dev checkout at #{@mob_dev_toolchain} (set MOB_DEV_DIR)"
    end

    test "#{template}: a faked 26.5 SDK's defines compile the gated Swift and ObjC out", ctx do
      toolchain = load_mob_dev_toolchain()
      {:ok, faked} = toolchain.parse_sdk_version("26.5\n")
      defines = toolchain.ios_sdk_defines(faked)
      assert defines == []
      assert_probes(ctx, unquote(template), unquote(sdk), "faked", defines, false)
    end

    cond do
      not File.exists?(@mob_dev_toolchain) ->
        @tag skip: "no mob_dev checkout at #{@mob_dev_toolchain} (set MOB_DEV_DIR)"

      sdk_has_27_1?.(sdk) == false ->
        @tag skip: "the selected Xcode's #{sdk} SDK is older than iOS 27.1, which the probes need"

      true ->
        :ok
    end

    test "#{template}: the real 27.1+ SDK's defines compile the gated Swift and ObjC in", ctx do
      toolchain = load_mob_dev_toolchain()
      {sdkroot, 0} = System.cmd("xcrun", ["--sdk", unquote(sdk), "--show-sdk-path"])
      # What mob_dev's NativeBuild reads for the -Dsdkroot it passes.
      {:ok, real} = toolchain.ios_sdk_version(String.trim(sdkroot))
      defines = toolchain.ios_sdk_defines(real)
      assert "MOB_IOS_SDK_27_1" in defines, "SDK #{toolchain.format_version(real)}"
      assert_probes(ctx, unquote(template), unquote(sdk), "real", defines, true)
    end
  end

  # Builds the probes with `defines` and checks which branch each object holds.
  defp assert_probes(ctx, template, sdk, run, defines, gated?) do
    File.write!(Path.join(ctx.stubs.mob, "ios/MobSdkProbe.swift"), @swift_probe)
    File.write!(Path.join(ctx.stubs.mob, "ios/mob_nif.m"), @objc_probe)
    build(ctx, template, sdk, run, "objects", ["-Dios_sdk_defines=#{Enum.join(defines, ",")}"])
    out = Path.join(ctx.tmp, "zig-out-#{template}")

    for {object, prefix} <- [{"swift_mob.o", "mob_swift_probe"}, {"mob_nif.o", "mob_objc_probe"}] do
      symbols = defined_and_undefined_symbols(Path.join(out, object))

      assert "_#{prefix}_27_1" in symbols == gated?,
             "#{object} (#{run}): gated branch compiled #{if gated?, do: "out", else: "in"}"

      assert "_OBJC_CLASS_$_UIHingeInteraction" in symbols == gated?
      assert "_#{prefix}_fallback" in symbols != gated?
    end
  end

  # Not a module literal: mob_new doesn't depend on mob_dev, so the compiler
  # can't see the module this loads.
  defp load_mob_dev_toolchain do
    toolchain = Module.concat(MobDev, Toolchain)
    unless Code.ensure_loaded?(toolchain), do: Code.require_file(@mob_dev_toolchain)

    assert function_exported?(toolchain, :ios_sdk_defines, 1),
           "#{@mob_dev_toolchain} predates MOB-201 (no ios_sdk_defines/1)"

    toolchain
  end

  defp defined_and_undefined_symbols(object) do
    {out, 0} = System.cmd("nm", ["-j", object])
    String.split(out, "\n", trim: true)
  end

  defp objc_sources(objc) do
    objc
    |> Enum.map(
      &(&1
        |> Enum.drop_while(fn arg -> arg != "-c" end)
        |> Enum.at(1)
        |> Path.basename())
    )
    |> Enum.sort()
  end

  # The swiftc compile and the `xcrun cc` (ObjC) compiles among the xcrun calls.
  defp swift_and_objc_compiles(calls) do
    [swift] = Enum.filter(compile_calls(calls), &("swiftc" in &1))
    {swift, Enum.filter(calls, &("cc" in &1))}
  end

  # The version in swiftc's `-target arm64-apple-ios<version>[-simulator]`.
  defp swift_target_floor(calls) do
    [swiftc] = Enum.filter(calls, &("swiftc" in &1))
    target = swiftc |> Enum.drop_while(&(&1 != "-target")) |> Enum.at(1)
    [_, version] = Regex.run(Regex.compile!("^arm64-apple-ios([0-9.]+)"), target)
    version
  end

  # LC_BUILD_VERSION's `minos` of a Mach-O object.
  defp object_minos(object) do
    {out, 0} = System.cmd("otool", ["-l", object])
    [_, version] = Regex.run(Regex.compile!("cmd LC_BUILD_VERSION.*?minos ([0-9.]+)", "s"), out)
    version
  end

  defp compiled?(calls, source) do
    Enum.any?(compile_calls(calls), fn call -> Enum.any?(call, &(Path.basename(&1) == source)) end)
  end

  defp swift_compiled?(calls), do: Enum.any?(compile_calls(calls), &("swiftc" in &1))

  # Every xcrun call except the (faked) link.
  defp compile_calls(calls), do: Enum.reject(calls, &("-dead_strip" in &1))

  # Runs `zig build <step>` (one zig cache per template, shared by the test's
  # builds) and returns each xcrun call's arguments.
  defp build(ctx, template, sdk, run, step \\ "binary", extra \\ []) do
    s = ctx.stubs
    ios = Path.join(ctx.project, "ios")
    # One file per xcrun call: zig runs them in parallel.
    log = Path.join(ctx.tmp, "xcrun-#{template}-#{run}")
    File.mkdir_p!(log)

    {sdkroot, 0} = System.cmd("xcrun", ["--sdk", sdk, "--show-sdk-path"])

    device_args =
      if template == "build_device.zig",
        do: ["-Dotp_release=0", "-Depmd_build_src=#{s.epmd}", "-Derrno_compat=#{s.errno_compat}"],
        else: []

    args =
      [
        "build",
        "--build-file",
        Path.join(ios, template),
        step,
        "-Dmob_dir=#{s.mob}",
        "-Dotp_root=#{s.otp}",
        "-Derts_vsn=erts-0",
        "-Dsdkroot=#{String.trim(sdkroot)}",
        "-Ddriver_tab=#{s.driver_tab}",
        "-Denif_keepalive=#{s.enif_keepalive}",
        "-Dproject_ios_dir=#{ios}",
        "-Dmodule_name=DepsApp",
        "--cache-dir",
        Path.join(ctx.tmp, "zig-cache-#{template}"),
        "--prefix",
        Path.join(ctx.tmp, "zig-out-#{template}")
      ] ++ device_args ++ extra

    {out, status} =
      System.cmd("zig", args,
        cd: ios,
        env: [{"XCRUN_LOG", log}, {"PATH", "#{s.bin}:#{System.get_env("PATH")}"}],
        stderr_to_stdout: true
      )

    assert status == 0, "zig build (#{template}, #{run}) failed:\n#{out}"

    log
    |> Path.join("call.*")
    |> Path.wildcard()
    |> Enum.map(&(&1 |> File.read!() |> String.split("\n", trim: true)))
  end

  # A mob/ios tree the real compilers build: MobNode.m and the bridging header
  # (so the Swift) include MobNode.h, mob_beam.m includes nothing of mob's.
  # Several Swift files, as in mob: swiftc's driver takes another path from
  # three inputs on. The project's AppDelegate.m / beam_main.m are replaced
  # with self-contained ones, the OTP tree is empty, and `xcrun` logs each
  # call, runs the compiles for real and fakes the link (no OTP libraries to
  # link against).
  defp write_stubs(tmp, project) do
    root = Path.join(tmp, "stubs")
    mob = Path.join(root, "mob")
    otp = Path.join(root, "otp")
    bin = Path.join(root, "bin")
    src = Path.join(root, "src")

    for dir <- [Path.join(mob, "ios"), Path.join(otp, "erts-0/include"), bin, src] do
      File.mkdir_p!(dir)
    end

    ios = Path.join(mob, "ios")
    File.write!(Path.join(ios, "MobNode.h"), @node_h)

    File.write!(
      Path.join(ios, "MobNode.m"),
      ~s(#import "MobNode.h"\n@implementation MobNode\n@end\n)
    )

    File.write!(Path.join(ios, "mob_nif.m"), "int mob_nif_stub(void) { return 0; }\n")
    File.write!(Path.join(ios, "mob_beam.m"), "int mob_beam_stub(void) { return 0; }\n")
    File.write!(Path.join(ios, "MobDemo-Bridging-Header.h"), ~s(#import "MobNode.h"\n))

    File.write!(
      Path.join(ios, "MobText.swift"),
      "import Foundation\npublic func mobNodeText(_ node: MobNode) -> String? { node.text }\n"
    )

    for n <- 1..3 do
      File.write!(
        Path.join(ios, "MobView#{n}.swift"),
        "public func mobView#{n}() -> Int { #{n} }\n"
      )
    end

    for name <- ~w(AppDelegate beam_main) do
      File.write!(Path.join(project, "ios/#{name}.m"), "int #{name}_stub(void) { return 0; }\n")
    end

    driver_tab = Path.join(src, "driver_tab_ios.zig")
    File.write!(driver_tab, "export fn driver_tab_stub() void {}\n")
    enif_keepalive = Path.join(src, "enif_keepalive.c")
    File.write!(enif_keepalive, "int enif_keepalive_stub(void) { return 0; }\n")
    epmd = Path.join(src, "epmd")
    epmd_src = Path.join(epmd, "erts/epmd/src")
    File.mkdir_p!(epmd_src)

    for name <- ~w(epmd epmd_srv epmd_cli) do
      File.write!(Path.join(epmd_src, "#{name}.c"), "int #{name}_stub(void) { return 0; }\n")
    end

    errno_compat = Path.join(src, "errno_compat.c")
    File.write!(errno_compat, "int errno_compat_stub(void) { return 0; }\n")

    xcrun = Path.join(bin, "xcrun")

    File.write!(xcrun, """
    #!/bin/sh
    case " $* " in
      *" --show-sdk-path "*|*" --show-sdk-version "*) exec #{System.find_executable("xcrun")} "$@" ;;
    esac
    printf '%s\\n' "$@" > "$(mktemp "$XCRUN_LOG/call.XXXXXX")"
    case " $* " in
      *" -dead_strip "*)
        prev=
        for a in "$@"; do
          if [ "$prev" = "-o" ]; then : > "$a"; fi
          prev=$a
        done
        exit 0 ;;
    esac
    exec #{System.find_executable("xcrun")} "$@"
    """)

    File.chmod!(xcrun, 0o755)

    %{
      mob: mob,
      otp: otp,
      bin: bin,
      driver_tab: driver_tab,
      enif_keepalive: enif_keepalive,
      epmd: epmd,
      errno_compat: errno_compat
    }
  end
end
