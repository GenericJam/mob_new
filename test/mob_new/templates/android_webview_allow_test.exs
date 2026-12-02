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

    [_, webview_and_rest] = String.split(bridge, "private fun MobWebView", parts: 2)
    [webview | _] = String.split(webview_and_rest, "// ── Canvas", parts: 2)

    {:ok, bridge: bridge, webview: webview}
  end

  defp squish(source), do: source |> String.replace(~r/\s+/, " ") |> String.trim()
  defp has?(source, code), do: String.contains?(squish(code_only(source)), squish(code))

  defp code_only(source) do
    source
    |> String.replace(~r|/\*.*?\*/|s, "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Regex.replace(~r|^\s*//.*$|, &1, ""))
  end

  test "uses the current allow list for every WebViewClient navigation", %{
    webview: webview
  } do
    assert has?(webview, "val liveAllowList by rememberUpdatedState(allowList)")

    [_, client_and_rest] = String.split(webview, "webViewClient =", parts: 2)
    [client | _] = String.split(client_and_rest, "webChromeClient =", parts: 2)

    assert has?(client, """
           if (webViewAllowsUrl(reqUrl, liveAllowList)) return false
           MobBridge.nativeDeliverWebViewBlocked(0L, reqUrl)
           return true
           """)

    refute has?(client, "webViewAllowsUrl(reqUrl, allowList)")
  end

  test "gates the initial URL and later URL prop changes in the update path", %{
    bridge: bridge,
    webview: webview
  } do
    [_, factory_and_rest] = String.split(webview, ~r/\bfactory\s*=/, parts: 2)
    [factory, update] = String.split(factory_and_rest, ~r/\bupdate\s*=/, parts: 2)

    refute Regex.match?(~r/\bloadUrl\s*\(/, code_only(factory)),
           "factory loads the initial URL before the allow policy can check it"

    assert has?(bridge, """
           private class MobWebViewRequestState {
               var requestedUrl: String? = null
           }
           """)

    assert has?(webview, "val requestState = remember { MobWebViewRequestState() }")
    assert has?(update, "if (requestState.requestedUrl != url)")

    assert has?(update, """
           requestState.requestedUrl = url
           if (webViewAllowsUrl(url, liveAllowList)) {
               wv.loadUrl(url)
           } else {
               MobBridge.nativeDeliverWebViewBlocked(0L, url)
           }
           """)
  end

  test "allows all for an empty list and otherwise uses prefix matching", %{bridge: bridge} do
    assert has?(bridge, """
           private fun webViewAllowsUrl(url: String, allowList: List<String>): Boolean =
               allowList.isEmpty() || allowList.any { url.startsWith(it) }
           """)

    assert has?(bridge, ~s|allowStr.split(",").filter { it.isNotEmpty() }|)
  end

  test "reads allow from the node and ignores an empty URL", %{webview: webview} do
    assert has?(webview, ~s|val url = node.props["url"] as? String ?: return|)
    assert has?(webview, "if (url.isEmpty()) return")
    assert has?(webview, ~s|val allowStr = node.props["allow"] as? String ?: ""|)
  end

  test "navigation replaces the WebView while same-screen renders retain it", %{
    webview: webview
  } do
    assert has?(webview, """
           key(MobBridge.LocalSlotEpoch.current) {
               MobWebViewSlot(url, allowList, title, modifier)
           }
           """)

    [_, slot] = String.split(webview, "private fun MobWebViewSlot", parts: 2)
    assert has?(slot, "val requestState = remember { MobWebViewRequestState() }")
    assert has?(slot, "AndroidView(")

    assert has?(slot, """
           onRelease = { wv ->
               if (MobBridge.webView === wv) MobBridge.webView = null
               filePathCallback.value?.onReceiveValue(null)
               filePathCallback.value = null
               wv.removeJavascriptInterface("MobNative")
               wv.stopLoading()
               wv.destroy()
           }
           """)
  end
end
