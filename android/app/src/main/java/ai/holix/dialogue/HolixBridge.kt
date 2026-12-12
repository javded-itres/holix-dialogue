package ai.holix.dialogue

import android.webkit.JavascriptInterface
import org.json.JSONObject

class HolixJs(private val activity: MainActivity) {
    @JavascriptInterface
    fun postMessage(json: String) {
        activity.runOnUiThread { activity.onHolixMessage(json) }
    }

    @JavascriptInterface
    fun proxy(path: String, method: String, body: String, apiKey: String): String {
        val reply = activity.proxy.exchange(
            method,
            path,
            body.toByteArray(Charsets.UTF_8),
            "application/json",
            apiKey
        )
        return activity.proxy.json(reply)
    }
}

fun quote(value: String): String = JSONObject.quote(value)
