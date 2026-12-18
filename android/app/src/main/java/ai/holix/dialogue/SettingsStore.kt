package ai.holix.dialogue

import android.content.Context
import android.content.res.Configuration

class SettingsStore(context: Context) {
    private val prefs = context.getSharedPreferences("holix.dialogue", Context.MODE_PRIVATE)

    var gateway: String
        get() = normalize(prefs.getString("gateway", "") ?: "")
        set(value) = prefs.edit().putString("gateway", normalize(value)).apply()

    var profile: String
        get() = prefs.getString("profile", "default") ?: "default"
        set(value) = prefs.edit().putString("profile", cleanProfile(value)).apply()

    var apiKey: String
        get() = prefs.getString("apiKey", "") ?: ""
        set(value) = prefs.edit().putString("apiKey", value.trim()).apply()

    var seen: Boolean
        get() = prefs.getBoolean("seen", false)
        set(value) = prefs.edit().putBoolean("seen", value).apply()

    var headUnit: Boolean
        get() = prefs.getBoolean("headUnit", false)
        set(value) = prefs.edit().putBoolean("headUnit", value).apply()

    var saveTree: String
        get() = prefs.getString("saveTree", "") ?: ""
        set(value) = prefs.edit().putString("saveTree", value).apply()

    fun save(gateway: String, profile: String, apiKey: String, headUnit: Boolean) {
        this.gateway = gateway
        this.profile = profile
        this.apiKey = apiKey
        this.headUnit = headUnit
        seen = true
    }

    companion object {
        fun normalize(raw: String): String {
            val trimmed = raw.trim().trimEnd('/')
            if (trimmed.isEmpty() || retired(trimmed)) return "https://messengers.holix-agent.ru"
            return if (trimmed.matches(Regex("^[a-zA-Z][a-zA-Z0-9+.-]*://.*"))) trimmed else "http://$trimmed"
        }

        private fun retired(raw: String): Boolean {
            val address = raw.trim().trimEnd('/')
            return address == "http://localhost:8001" ||
                address == "http://127.0.0.1:8001" ||
                address == "http://127.0.0.1:8000" ||
                address == "http://localhost:8000"
        }

        fun cleanProfile(raw: String): String {
            val name = raw.trim()
            if (name.contains("..") || name.contains("/") || name.contains("\\")) return "default"
            return if (name.matches(Regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$"))) name else "default"
        }

        fun looksLikeHeadUnit(configuration: Configuration): Boolean {
            val mode = configuration.uiMode and Configuration.UI_MODE_TYPE_MASK
            if (mode == Configuration.UI_MODE_TYPE_CAR) return true
            return configuration.smallestScreenWidthDp >= 600 &&
                configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        }
    }
}
