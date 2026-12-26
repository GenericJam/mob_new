defmodule MobNew.Templates.AndroidWebViewAllowTest do
  use ExUnit.Case, async: true

  alias MobNew.ProjectGenerator

  setup_all do
    tmp = Path.join(System.tmp_dir!(), "webview_allow_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(tmp) end)

    assert {:ok, dir} = ProjectGenerator.generate("webview_allow_app", tmp, no_ios: true)

    bridge =
      File.read!(
        Path.join(
          dir,
          "android/app/src/main/java/com/example/webview_allow_app/MobBridge.kt"
        )
      )

    lifecycle =
      File.read!(
        Path.join(
          dir,
          "android/app/src/main/java/com/example/webview_allow_app/MobWebViewLifecycle.kt"
        )
      )

    [_, webview_and_rest] = String.split(bridge, "private fun MobWebView", parts: 2)
    [webview | _] = String.split(webview_and_rest, "// ── Canvas", parts: 2)

    {:ok, bridge: bridge, lifecycle: lifecycle, webview: webview}
  end

  defp squish(source), do: source |> String.replace(~r/\s+/, " ") |> String.trim()
  defp has?(source, code), do: String.contains?(squish(code_only(source)), squish(code))

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
  end

  test "uses the request policy for every WebViewClient navigation", %{
    webview: webview
  } do
    [_, client_and_rest] = String.split(webview, "webViewClient =", parts: 2)
    [client | _] = String.split(client_and_rest, "webChromeClient =", parts: 2)

    assert has?(client, """
           if (lifecycle.request.allows(reqUrl)) return false
           MobBridge.nativeDeliverWebViewBlocked(0L, reqUrl)
           return true
           """)
  end

  test "gates the initial URL and later URL prop changes in the update path", %{
    webview: webview
  } do
    [_, factory_and_rest] = String.split(webview, ~r/\bfactory\s*=/, parts: 2)
    [factory, update] = String.split(factory_and_rest, ~r/\bupdate\s*=/, parts: 2)

    refute Regex.match?(~r/\bloadUrl\s*\(/, code_only(factory)),
           "factory loads the initial URL before the allow policy can check it"

    assert has?(webview, "val lifecycle = remember { MobWebViewLifecycle(request) }")
    assert has?(update, "lifecycle.apply { action ->")

    assert has?(update, "MobWebViewAction.IDLE -> Unit")
    assert has?(update, "MobWebViewAction.LOAD -> wv.loadUrl(lifecycle.request.requestedUrl)")
    assert has?(update, "MobWebViewAction.BLOCK -> {")
    assert has?(update, "MobBridge.nativeDeliverWebViewBlocked(")
  end

  test "request identity normalizes unrestricted defaults and otherwise uses prefixes", %{
    lifecycle: lifecycle
  } do
    assert has?(lifecycle, """
           fun allows(url: String): Boolean =
               allowedPrefixes?.any { url.startsWith(it) } ?: true
           """)

    assert has?(lifecycle, ~s|allowedPrefixes = allow?.takeUnless { it.isEmpty() }?.split(",")|)
  end

  test "the JS bridge delivers only messages the request accepts (MOB-634)", %{
    webview: webview
  } do
    # addJavascriptInterface reaches every frame and can't tell them apart.
    refute Regex.match?(~r/\baddJavascriptInterface\s*\(/, code_only(webview))

    assert has?(webview, """
           if (mobWebMessageListenerSupported) {
               WebViewCompat.addWebMessageListener(this, "MobNative", setOf("*")) {
           """)

    assert has?(webview, """
           !lifecycle.request.acceptsMessage(isMainFrame, origin, view.url) ->
           """)

    assert has?(webview, """
           if (drop == null && json != null) {
               MobBridge.nativeDeliverWebViewMessage(0L, json)
           """)
  end

  test "a message is accepted only from the main frame on an origin allow covers", %{
    lifecycle: lifecycle
  } do
    assert has?(lifecycle, """
           fun allowsOrigin(origin: String): Boolean {
               val prefixes = allowedPrefixes ?: return true
               val root = "$origin/"
               return prefixes.any { root.startsWith(it) || it.startsWith(root) }
           }
           """)

    assert has?(lifecycle, """
           fun acceptsMessage(isMainFrame: Boolean, sourceOrigin: String, mainFrameUrl: String?): Boolean =
               isMainFrame &&
                   if (sourceOrigin == "null") mainFrameUrl != null && allows(mainFrameUrl)
                   else allowsOrigin(sourceOrigin)
           """)
  end

  test "reads allow from the node and ignores an empty URL", %{webview: webview} do
    assert has?(webview, ~s|url = node.props["url"] as? String|)
    assert has?(webview, ~s|allow = node.props["allow"] as? String|)
    assert has?(webview, "if (request.isIdle) return")
  end

  test "URL and policy identity replaces the WebView independently of navigation animation", %{
    webview: webview
  } do
    assert has?(webview, """
           key(request) {
               MobWebViewSlot(request, title, modifier)
           }
           """)

    refute has?(webview, "LocalSlotEpoch")

    [_, slot] = String.split(webview, "private fun MobWebViewSlot", parts: 2)
    assert has?(slot, "val lifecycle = remember { MobWebViewLifecycle(request) }")
    assert has?(slot, "AndroidView(")

    assert has?(slot, "onRelease = { wv -> lifecycle.release {")

    for cleanup <- [
          "if (MobBridge.webView === wv) MobBridge.webView = null",
          "filePathCallback.value?.onReceiveValue(null)",
          "WebViewCompat.removeWebMessageListener(wv, \"MobNative\")",
          "wv.stopLoading()",
          "wv.webViewClient = android.webkit.WebViewClient()",
          "wv.webChromeClient = null",
          "wv.destroy()"
        ] do
      assert has?(slot, cleanup)
    end
  end

  test "generated project ships executable lifecycle coverage" do
    tmp = Path.join(System.tmp_dir!(), "webview_lifecycle_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(tmp) end)

    assert {:ok, dir} = ProjectGenerator.generate("webview_lifecycle_app", tmp, no_ios: true)

    test_file =
      Path.join(
        dir,
        "android/app/src/test/java/com/example/webview_lifecycle_app/MobWebViewLifecycleTest.kt"
      )

    assert File.exists?(test_file)
    assert File.read!(test_file) =~ "class MobWebViewLifecycleTest"

    assert File.exists?(
             Path.join(
               dir,
               "android/app/src/main/java/com/example/webview_lifecycle_app/MobWebViewLifecycle.kt"
             )
           )
  end
end
