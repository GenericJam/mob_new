defmodule MobNew.Templates.AndroidSqliteOptionalTest do
  # MOB-609: build.zig required -Dexqlite_src and always built
  # libsqlite3_nif.so, so an app without exqlite couldn't build for Android.
  # mob_dev now passes -Dexqlite_src only when exqlite is in the dependency
  # tree. This runs the generated build.zig for real, with a stand-in NDK clang
  # that records its arguments, both ways.
  use ExUnit.Case, async: true

  alias MobNew.ProjectGenerator

  if System.find_executable("zig") == nil do
    @moduletag skip: "zig not on PATH"
  end

  # A cold zig cache (CI) compiles the target's libc and compiler_rt first.
  @moduletag timeout: :timer.minutes(5)

  @abi "arm64-v8a"

  setup do
    tmp = Path.join(System.tmp_dir!(), "android_sqlite_#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp)
    on_exit(fn -> File.rm_rf!(tmp) end)
    {:ok, project} = ProjectGenerator.generate("sq_app", tmp)
    File.mkdir_p!(Path.join(project, "android/app/src/main/jniLibs/#{@abi}"))
    %{tmp: tmp, project: project, stubs: write_stubs(tmp)}
  end

  test "without -Dexqlite_src: lib<app>.so builds and no SQLite NIF is compiled or linked",
       ctx do
    calls = clang_calls(ctx, [])

    assert Enum.any?(calls, &("-Wl,-soname,libsq_app.so" in &1))
    refute Enum.any?(calls, &("-Wl,-soname,libsqlite3_nif.so" in &1))
    refute File.exists?(jni_lib(ctx, "libsqlite3_nif.so"))
  end

  test "with -Dexqlite_src: libsqlite3_nif.so is built from that source and installed", ctx do
    calls = clang_calls(ctx, ["-Dexqlite_src=#{ctx.stubs.exqlite}"])

    assert Enum.any?(calls, &("-Wl,-soname,libsqlite3_nif.so" in &1))
    assert File.exists?(jni_lib(ctx, "libsqlite3_nif.so"))
  end

  test "CMake's fallback leaves SQLite alone when build.zig ran or exqlite's sources are absent",
       ctx do
    cmake = File.read!(Path.join(ctx.project, "android/app/src/main/jni/CMakeLists.txt"))

    assert cmake =~
             ~s|if(NOT EXISTS "${ZIG_LIB_SO}" AND EXISTS "${MOB_DEPS_DIR}/exqlite/c_src/sqlite3_nif.c")\n    add_library(sqlite3_nif SHARED|
  end

  defp jni_lib(ctx, name),
    do: Path.join(ctx.project, "android/app/src/main/jniLibs/#{@abi}/#{name}")

  # Runs `zig build native-lib` against the generated build.zig and returns
  # every NDK clang invocation's argument list.
  defp clang_calls(ctx, extra) do
    s = ctx.stubs
    jni = Path.join(ctx.project, "android/app/src/main/jni")
    log = Path.join(ctx.tmp, "clang.log")

    args =
      [
        "build",
        "native-lib",
        "-Dabi=#{@abi}",
        "-Dotp_dir=#{s.otp}",
        "-Derts_vsn=erts-0",
        "-Dmob_dir=#{s.mob}",
        "-Ddriver_tab=#{s.driver_tab}",
        "-Dproject_jni_dir=#{s.jni}",
        "-Dndk_sysroot=#{s.sysroot}",
        "-Dapp_name=sq_app",
        "-Dproject_root=#{ctx.project}",
        "--cache-dir",
        Path.join(ctx.tmp, "zig-cache")
      ] ++ extra

    {out, status} =
      System.cmd("zig", args, cd: jni, env: [{"CLANG_LOG", log}], stderr_to_stdout: true)

    assert status == 0, "zig build native-lib failed:\n#{out}"

    log
    |> File.read!()
    |> String.split("---\n", trim: true)
    |> Enum.map(&String.split(&1, "\n", trim: true))
  end

  # Minimal stand-ins: tiny sources the build compiles for real, an empty OTP
  # tree (the link is faked), and an NDK clang that logs each invocation's
  # arguments and touches its -o output.
  defp write_stubs(tmp) do
    root = Path.join(tmp, "stubs")
    mob = Path.join(root, "mob")
    jni = Path.join(root, "jni")
    otp = Path.join(root, "otp")
    exqlite = Path.join(root, "exqlite")
    sysroot = Path.join(root, "ndk/sysroot")
    clang = Path.join(root, "ndk/bin/clang")

    for dir <- [Path.join(mob, "android/jni"), jni, Path.join(otp, "erts-0/include"), exqlite] do
      File.mkdir_p!(dir)
    end

    File.mkdir_p!(sysroot)
    File.mkdir_p!(Path.dirname(clang))

    driver_tab = Path.join(jni, "driver_tab_android.zig")
    File.write!(driver_tab, "export fn driver_tab_stub() void {}\n")
    File.write!(Path.join(mob, "android/jni/mob_nif.zig"), "export fn mob_nif_stub() void {}\n")
    File.write!(Path.join(mob, "android/jni/mob_beam.zig"), "export fn mob_beam_stub() void {}\n")
    File.write!(Path.join(jni, "beam_jni.c"), "int beam_jni_stub(void) { return 0; }\n")
    File.write!(Path.join(exqlite, "sqlite3_nif.c"), "int sqlite3_nif_stub(void) { return 0; }\n")
    File.write!(Path.join(exqlite, "sqlite3.c"), "int sqlite3_stub(void) { return 0; }\n")

    File.write!(clang, """
    #!/bin/sh
    printf '%s\\n' "$@" >> "$CLANG_LOG"
    printf -- '---\\n' >> "$CLANG_LOG"
    prev=
    for a in "$@"; do
      if [ "$prev" = "-o" ]; then : > "$a"; fi
      prev=$a
    done
    """)

    File.chmod!(clang, 0o755)

    %{mob: mob, jni: jni, otp: otp, exqlite: exqlite, sysroot: sysroot, driver_tab: driver_tab}
  end
end
