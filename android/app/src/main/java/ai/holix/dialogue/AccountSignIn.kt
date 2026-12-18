package ai.holix.dialogue

import android.content.Intent
import android.net.Uri
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.UUID

class AccountSignIn(private val activity: MainActivity) {
    private var nonce = ""
    private var profile = ""
    private var provider = ""
    private var mode = "session"
    private var apiKey = ""
    private var pending: Uri? = null

    fun start(provider: String, profile: String, mode: String = "session", apiKey: String = "") {
        this.provider = if (provider == "google") "google" else "apple"
        this.profile = profile
        this.mode = if (mode == "link") "link" else "session"
        this.apiKey = apiKey
        nonce = UUID.randomUUID().toString()
        val base = activity.store.gateway.trimEnd('/')
        Thread {
            val providers = getJson("$base/v1/auth/providers")
            activity.runOnUiThread {
                if (providers == null) {
                    activity.pageStatus("Шлюз не открыл вход")
                    return@runOnUiThread
                }
                val client = providers.optString("google_client_id")
                val apple = providers.optString("apple_audience").substringBefore(',').ifEmpty { "ai.holix.dialogue" }
                if (this.provider == "google" && client.isEmpty()) {
                    activity.pageStatus("Вход через Google не настроен на шлюзе")
                    return@runOnUiThread
                }
                val url = if (this.provider == "google") googleUrl(client) else appleUrl(apple)
                activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            }
        }.start()
    }

    fun take(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme != "holixdialogue") return
        pending = uri
        flush()
    }

    fun flush() {
        val uri = pending ?: return
        if (!activity.pageReady()) return
        pending = null
        val error = query(uri, "error")
        if (!error.isNullOrEmpty()) {
            activity.pageStatus(if (error == "access_denied") "Вход отменён" else "Вход не завершился")
            return
        }
        val token = query(uri, "id_token")
        if (token.isNullOrEmpty()) {
            activity.pageStatus("Вход отменён")
            return
        }
        val base = activity.store.gateway.trimEnd('/')
        val used = provider.ifEmpty { "google" }
        val name = profile
        val rawNonce = nonce
        val linking = mode == "link"
        val keyHeader = apiKey
        Thread {
            val response = postJson(
                if (linking) "$base/v1/auth/link" else "$base/v1/auth/session",
                JSONObject()
                    .put("provider", used)
                    .put("id_token", token)
                    .put("nonce", rawNonce)
                    .put("profile", name),
                if (linking) keyHeader else ""
            )
            activity.runOnUiThread {
                val code = response.first
                val payload = response.second
                if (linking) {
                    activity.pageStatus(
                        if (code == 200) {
                            if (used == "google") "Google привязан к профилю" else "Apple привязан к профилю"
                        } else {
                            payload?.optString("detail").orEmpty().ifEmpty { "Не удалось привязать" }
                        }
                    )
                    return@runOnUiThread
                }
                val key = payload?.optString("api_key").orEmpty()
                if (code != 200 || key.isEmpty()) {
                    activity.pageStatus(payload?.optString("detail").orEmpty().ifEmpty { "Не удалось создать ключ" })
                    return@runOnUiThread
                }
                val saved = payload?.optString("profile").orEmpty().ifEmpty { name }
                activity.store.save(base, saved, key, activity.store.headUnit)
                activity.pageAccount(key, saved)
            }
        }.start()
    }

    private fun googleUrl(client: String): String {
        return "https://accounts.google.com/o/oauth2/v2/auth" +
            "?client_id=" + Uri.encode(client) +
            "&redirect_uri=" + Uri.encode("holixdialogue:/oauth") +
            "&response_type=id_token" +
            "&scope=" + Uri.encode("openid email profile") +
            "&nonce=" + Uri.encode(sha256(nonce))
    }

    private fun appleUrl(client: String): String {
        return "https://appleid.apple.com/auth/authorize" +
            "?client_id=" + Uri.encode(client) +
            "&redirect_uri=" + Uri.encode("holixdialogue:/oauth") +
            "&response_type=id_token" +
            "&response_mode=fragment" +
            "&scope=" + Uri.encode("openid email") +
            "&nonce=" + Uri.encode(sha256(nonce))
    }

    private fun query(uri: Uri, name: String): String? {
        uri.getQueryParameter(name)?.let { return it }
        val fragment = uri.encodedFragment ?: return null
        return fragment.split("&").firstNotNullOfOrNull { part ->
            val bits = part.split("=", limit = 2)
            if (bits.size == 2 && Uri.decode(bits[0]) == name) Uri.decode(bits[1]) else null
        }
    }

    private fun sha256(text: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }
    }

    private fun getJson(raw: String): JSONObject? {
        return try {
            val connection = (URL(raw).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15000
                readTimeout = 20000
            }
            val stream = if (connection.responseCode >= 400) connection.errorStream else connection.inputStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (text.isEmpty()) null else JSONObject(text)
        } catch (_: Exception) {
            null
        }
    }

    private fun postJson(raw: String, body: JSONObject, apiKey: String = ""): Pair<Int, JSONObject?> {
        return try {
            val connection = (URL(raw).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 15000
                readTimeout = 20000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                if (apiKey.isNotEmpty()) setRequestProperty("X-API-Key", apiKey)
                outputStream.use { it.write(body.toString().toByteArray()) }
            }
            val code = connection.responseCode
            val stream = if (code >= 400) connection.errorStream else connection.inputStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            code to if (text.isEmpty()) null else JSONObject(text)
        } catch (_: Exception) {
            0 to null
        }
    }
}
