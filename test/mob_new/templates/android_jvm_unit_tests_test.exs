# MOB-632: the Android template ships JVM unit tests for its pure Kotlin rules
# (android/app/src/test/java/*Test.kt.eex: MobArrangement's mode table,
# MobJson, MobFold, MobPermissionQueue, ...). The template-assertion tests only
# read those files as text. This generates a project from this checkout's
# templates and runs them for real with `./gradlew testDebugUnitTest`.
#
# Excluded by default (test_helper.exs); CI's android_jvm job and
# `mix test --only android_jvm` run it. Needs a JDK 17+ and an Android SDK with
# the template's compileSdk platform and AGP's build-tools (ANDROID_HOME);
# neither the NDK nor the OTP runtime. Two things stand in for what
# `mix mob.deploy` would do first; see
# decisions/2026-12-30-android-jvm-unit-test-lane.md.
defmodule MobNew.Templates.AndroidJvmUnitTestsTest do
  use ExUnit.Case, async: false

  alias MobNew.ProjectGenerator

  @moduletag :android_jvm
  # Cold Gradle: the distribution, the Compose and AGP artifacts, then
  # MobBridge.kt and friends through the Kotlin compiler.
  @moduletag timeout: :timer.minutes(20)

  # Loaded from the mob_dev checkout at run time.
  @compile {:no_warn_undefined, MobDev.NativeBuild}

  @app "jvmapp"
  @template_tests Application.app_dir(
                    :mob_new,
                    "priv/templates/mob.new/android/app/src/test/java"
                  )

  # Tests that need Compose UI on the JVM (Robolectric). They live here, not in
  # the template, so a generated app doesn't carry Robolectric for them; the
  # init script adds it to this project only.
  @compose_tests Path.expand("../../android_jvm", __DIR__)

  # AGP looks for the pinned NDK while configuring any project that declares
  # externalNativeBuild, even when no task that needs it runs; none of the
  # unit-test tasks does. finalizeDsl is AGP's hook for changing the DSL
  # before variants are built, and an init script applies it without touching
  # the generated build.gradle.
  @skip_native_build """
  allprojects {
      plugins.withId('com.android.application') {
          androidComponents.finalizeDsl { android ->
              android.externalNativeBuild.cmake.path = null
              android.testOptions.unitTests.includeAndroidResources = true
          }
          dependencies.add('testImplementation', 'org.robolectric:robolectric:4.16')
          // Its version comes from the template's Compose BOM.
          dependencies.add('testImplementation', 'androidx.compose.ui:ui-test-junit4')
          // The project is deleted afterwards, its reports included.
          tasks.withType(Test).configureEach { testLogging.exceptionFormat = 'full' }
      }
  }
  """

  # The io.mob.plugin sources MainActivity and MobBridge reference, which
  # mob_dev writes on every native build (apply_plugin_android_kotlin!).
  @plugin_glue [
    {"MobRuntime.kt", :__runtime_kotlin__, [@app]},
    {"MobPluginBootstrap.kt", :__bootstrap_kotlin__, [[]]},
    {"MobActivityAware.kt", :__activity_aware_kotlin__, []},
    {"MobPermissionProvider.kt", :__permission_provider_kotlin__, []},
    {"MobNotifyHub.kt", :__notify_hub_kotlin__, []}
  ]

  setup do
    tmp = Path.join(System.tmp_dir!(), "android_jvm_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(tmp) end)
    {:ok, project} = ProjectGenerator.generate(@app, tmp, no_ios: true)
    # The tests' package honours MOB_BUNDLE_PREFIX, as the generator does.
    package = ProjectGenerator.assigns(@app, no_ios: true).java_package
    %{tmp: tmp, android: Path.join(project, "android"), package: package}
  end

  test "the generated app's JVM unit tests pass, every template test class among them",
       %{tmp: tmp, android: android, package: package} do
    unless System.get_env("ANDROID_HOME") || System.get_env("ANDROID_SDK_ROOT") do
      flunk("ANDROID_HOME is not set; this test needs an Android SDK")
    end

    write_plugin_glue!(android)
    copy_compose_tests!(android, package)
    init_script = Path.join(tmp, "skip_native_build.gradle")
    File.write!(init_script, @skip_native_build)

    # sdkDownload=false: a missing SDK package fails the build instead of AGP
    # quietly fetching it, so the lane cannot start pulling the NDK unnoticed.
    {_, status} =
      System.cmd(
        "bash",
        [
          Path.join(android, "gradlew"),
          "testDebugUnitTest",
          "--no-daemon",
          "--console=plain",
          "--init-script",
          init_script,
          "-Pandroid.builder.sdkDownload=false"
        ],
        cd: android,
        stderr_to_stdout: true,
        into: IO.stream(:stdio, :line)
      )

    results = Path.join(android, "app/build/test-results/testDebugUnitTest")

    assert status == 0,
           "./gradlew testDebugUnitTest failed (exit #{status}); the Gradle output above " <>
             "names the failing test, and the reports were under #{results}"

    # A test class that never ran passes as surely as one that passed: each
    # template test must have produced results with at least one test in them.
    for class <- template_test_classes() do
      xml = Path.join(results, "TEST-#{package}.#{class}.xml")
      assert File.regular?(xml), "#{class} ran no tests (no #{Path.basename(xml)})"

      suite = xml |> File.read!() |> suite_counts()
      assert suite["tests"] > 0, "#{class} ran no tests"
      assert suite["failures"] == 0 and suite["errors"] == 0, "#{class}: #{inspect(suite)}"
    end
  end

  defp template_test_classes do
    classes =
      for dir <- [@template_tests, @compose_tests],
          file <- File.ls!(dir),
          String.ends_with?(file, "Test.kt.eex"),
          do: String.replace_suffix(file, ".kt.eex", "")

    assert classes != [], "no *Test.kt.eex under #{@template_tests}"
    classes
  end

  defp suite_counts(xml) do
    [suite] = Regex.run(~r/<testsuite\b[^>]*>/, xml)

    Map.new(~w(tests failures errors), fn attr ->
      [_, n] = Regex.run(~r/\b#{attr}="(\d+)"/, suite)
      {attr, String.to_integer(n)}
    end)
  end

  defp copy_compose_tests!(android, package) do
    dir = Path.join([android, "app/src/test/java", String.replace(package, ".", "/")])

    for file <- File.ls!(@compose_tests) do
      source = EEx.eval_file(Path.join(@compose_tests, file), java_package: package)
      File.write!(Path.join(dir, String.replace_suffix(file, ".eex", "")), source)
    end
  end

  defp write_plugin_glue!(android) do
    mob_dev = System.get_env("MOB_DEV_DIR") || Path.expand("../mob_dev")
    lib = Path.join(mob_dev, "lib/mob_dev")

    unless File.regular?(Path.join(lib, "native_build.ex")) do
      flunk("no mob_dev checkout at #{mob_dev}; set MOB_DEV_DIR")
    end

    # NativeBuild calls across mob_dev; only its pure source generators run
    # here, so the rest of mob_dev stays unloaded and unwarned about. It
    # matches on %MobDev.Device{}, which has to be compiled first.
    previous = Code.get_compiler_option(:no_warn_undefined)
    Code.put_compiler_option(:no_warn_undefined, :all)

    try do
      for file <- ~w(device.ex native_build.ex), do: Code.compile_file(Path.join(lib, file))
    after
      Code.put_compiler_option(:no_warn_undefined, previous)
    end

    dir = Path.join(android, "app/src/main/java/io/mob/plugin")
    File.mkdir_p!(dir)

    for {file, fun, args} <- @plugin_glue do
      File.write!(Path.join(dir, file), apply(MobDev.NativeBuild, fun, args))
    end
  end
end
