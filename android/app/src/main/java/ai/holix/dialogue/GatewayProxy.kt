package ai.holix.dialogue

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

class GatewayProxy(private val store: SettingsStore) {
    data class Reply(val status: Int, val type: String, val body: ByteArray)

    fun exchange(method: String, path: String, body: ByteArray?, contentType: String?, apiKey: String): Reply {
        val mapped = map(path) ?: return Reply(404, "application/json", """{"detail":"unknown"}""".toByteArray())
        val profile = URLEncoder.encode(store.profile, "UTF-8")
        val target = store.gateway.trimEnd('/') + mapped + "?profile=" + profile
        val connection = (URL(target).openConnection() as HttpURLConnection).apply {
            requestMethod = method.ifEmpty { "GET" }
            connectTimeout = 15000
            readTimeout = 30000
            doInput = true
            val key = apiKey.ifEmpty { store.apiKey }
            if (key.isNotEmpty()) setRequestProperty("X-API-Key", key)
            if (body != null) {
                doOutput = true
                setRequestProperty("Content-Type", contentType ?: "application/json")
                outputStream.use { it.write(body) }
            }
        }
        return try {
            val status = connection.responseCode
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val bytes = stream?.use { input ->
                val buffer = ByteArrayOutputStream()
                input.copyTo(buffer)
                buffer.toByteArray()
            } ?: ByteArray(0)
            val type = connection.contentType ?: "application/octet-stream"
            Reply(status, type.substringBefore(";").ifEmpty { "application/octet-stream" }, bytes)
        } catch (_: Exception) {
            Reply(502, "application/json", """{"detail":"gateway"}""".toByteArray())
        } finally {
            connection.disconnect()
        }
    }

    fun json(reply: Reply): String {
        val text = if (reply.type.startsWith("text") || reply.type.contains("json") || reply.type.isEmpty()) {
            reply.body.toString(Charsets.UTF_8)
        } else {
            ""
        }
        return JSONObject()
            .put("status", reply.status)
            .put("type", reply.type.ifEmpty { "application/json" })
            .put("body", text)
            .toString()
    }

    private fun map(path: String): String? {
        if (path == "/settings") return "/v1/voice/settings"
        if (path == "/print") return "/v1/voice/print"
        if (path == "/upload") return "/v1/voice/upload"
        if (path == "/messengers") return "/v1/voice/messengers"
        val prefix = "/media/"
        if (!path.startsWith(prefix)) return null
        val token = path.removePrefix(prefix)
        if (!token.matches(Regex("^[A-Za-z0-9_-]{8,128}$"))) return null
        return "/v1/voice/media/$token"
    }
}
