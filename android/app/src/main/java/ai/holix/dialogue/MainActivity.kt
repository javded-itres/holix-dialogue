package ai.holix.dialogue

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.net.Uri
import android.os.Bundle
import android.provider.ContactsContract
import android.util.Base64
import android.webkit.PermissionRequest
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.CheckBox
import android.widget.EditText
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.FileProvider
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
class MainActivity : AppCompatActivity() {
    private val REGISTER_PAGE = "https://messengers.holix-agent.ru/register"
    lateinit var store: SettingsStore
    lateinit var proxy: GatewayProxy
    private lateinit var web: WebView
    private lateinit var account: AccountSignIn
    private var pageLoaded = false
    private var busy = ""
    private var shot: File? = null

    private val micPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }
    private var cameraWait = ""
    private val cameraShot = registerForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        val file = shot
        val attachId = cameraWait
        if (attachId.isNotEmpty()) {
            cameraWait = ""
            if (!ok || file == null) {
                finishDevice(attachId, false, "Снимок отменён.")
                return@registerForActivityResult
            }
            val uri = shotUri
            Thread {
                val line = if (uri == null) null else uploadUri(uri)
                runOnUiThread { finishDevice(attachId, !line.isNullOrEmpty(), line ?: "Файлы не отправлены.") }
            }.start()
            return@registerForActivityResult
        }
        if (ok && file != null) finishDevice(busy, true, "Снимок готов.", dataUrl(file.readBytes()))
        else finishDevice(busy, false, "Снимок отменён.")
    }
    private val photoPick = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri == null) {
            finishDevice(busy, false, "Фото не выбрано.")
            return@registerForActivityResult
        }
        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
        if (bytes == null) finishDevice(busy, false, "Фото не прочиталось.")
        else finishDevice(busy, true, "Фото выбрано.", dataUrl(bytes))
    }
    private var filesWait = ""
    private val galleryPick = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        deliverPicked(result, "Фото не выбрано.")
    }
    private val filesPick = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        deliverPicked(result, "Файлы не выбраны.")
    }
    private var folderWait = ""
    private val folderPick = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        val id = folderWait
        folderWait = ""
        if (uri == null) {
            finishDevice(id, false, "Папка не выбрана.")
            return@registerForActivityResult
        }
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        contentResolver.takePersistableUriPermission(uri, flags)
        store.saveTree = uri.toString()
        finishDevice(id, true, uri.toString())
    }
    private val contactPick = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val uri = result.data?.data
        if (uri == null) {
            finishDevice(busy, false, "Контакт не выбран.")
            return@registerForActivityResult
        }
        finishDevice(busy, true, readContact(uri))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        store = SettingsStore(this)
        proxy = GatewayProxy(store)
        account = AccountSignIn(this)
        web = WebView(this)
        setContentView(web)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        prepareWeb()
        if (!store.seen) askLink() else showPage()
        micPermission.launch(Manifest.permission.RECORD_AUDIO)
        account.take(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        account.take(intent)
    }

    fun pageReady() = pageLoaded && ::web.isInitialized

    fun pageStatus(text: String) {
        val quoted = JSONObject.quote(text)
        runOnUiThread { if (::web.isInitialized) web.evaluateJavascript("window.setStatus&&window.setStatus($quoted)", null) }
    }

    fun pageAccount(key: String, profile: String) {
        val payload = JSONObject().put("api_key", key).put("profile", profile)
        runOnUiThread {
            if (::web.isInitialized) web.evaluateJavascript("window.holixAccount&&window.holixAccount($payload)", null)
        }
    }

    override fun onResume() {
        super.onResume()
        if (store.headUnit) {
            val audio = getSystemService(AudioManager::class.java)
            audio.mode = AudioManager.MODE_IN_COMMUNICATION
            audio.isSpeakerphoneOn = true
        }
    }

    private fun askLink() {
        val form = layoutInflater.inflate(R.layout.link_form, null)
        val gateway = form.findViewById<EditText>(R.id.gateway)
        val profile = form.findViewById<EditText>(R.id.profile)
        val key = form.findViewById<EditText>(R.id.apiKey)
        val head = form.findViewById<CheckBox>(R.id.headUnit)
        gateway.setText(store.gateway.ifEmpty { "https://messengers.holix-agent.ru" })
        profile.setText(store.profile.ifEmpty { "default" })
        key.setText(store.apiKey)
        head.isChecked = store.headUnit || SettingsStore.looksLikeHeadUnit(resources.configuration)
        AlertDialog.Builder(this)
            .setTitle(R.string.link_title)
            .setView(form)
            .setCancelable(false)
            .setPositiveButton(R.string.open_dialogue) { _, _ ->
                store.save(gateway.text.toString(), profile.text.toString(), key.text.toString(), head.isChecked)
                showPage()
            }
            .show()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun prepareWeb() {
        web.setBackgroundColor(0xFF03060C.toInt())
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.mediaPlaybackRequiresUserGesture = false
        web.settings.mixedContentMode = android.webkit.WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
        web.addJavascriptInterface(HolixJs(this), "HolixAndroid")
        web.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) {
                runOnUiThread { request.grant(request.resources) }
            }
        }
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView?, url: String?) {
                pageLoaded = true
                account.flush()
            }

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url ?: return false
                if (url.scheme == "http" || url.scheme == "https") {
                    if (url.host == "holix.local" && url.path != "/register") return false
                    val target = if (url.path == "/register" || url.host == "holix.local") {
                        Uri.parse(REGISTER_PAGE)
                    } else {
                        url
                    }
                    startActivity(Intent(Intent.ACTION_VIEW, target))
                    return true
                }
                return false
            }

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val host = request.url.host ?: return null
                if (host != "holix.local") return null
                val path = request.url.path ?: "/"
                if (path == "/" || path == "/page.html") return pageResponse()
                if (request.method != "GET") return null
                val key = request.requestHeaders["X-API-Key"] ?: request.requestHeaders["x-api-key"] ?: ""
                val reply = proxy.exchange("GET", path, null, null, key)
                return WebResourceResponse(reply.type, "utf-8", reply.status, "OK", mapOf("Content-Type" to reply.type), reply.body.inputStream())
            }
        }
    }

    private fun showPage() {
        web.loadUrl("http://holix.local/")
    }

    private fun pageResponse(): WebResourceResponse {
        val raw = assets.open("page.html").bufferedReader().use { it.readText() }
        val boot = buildString {
            append("<script>")
            append("try{window.__holixBoot={gateway:").append(quote(store.gateway))
            append(",profile:").append(quote(store.profile))
            append(",key:").append(quote(store.apiKey))
            append("};sessionStorage.setItem('holix_voice_key',").append(quote(store.apiKey)).append(");}catch(e){}")
            append("document.documentElement.dataset.app='native';")
            append("document.documentElement.dataset.platform='android';")
            if (store.headUnit) append("document.documentElement.dataset.hu='1';")
            append("window.fetch=(function(orig){return function(input,init){var url=typeof input==='string'?input:(input&&input.url)||'';var path=url;try{path=new URL(url,location.href).pathname;}catch(e){}var method=((init&&init.method)||'GET').toUpperCase();if(method!=='GET'&&(path==='/settings'||path==='/print'||path==='/upload'||path==='/messengers'||path.indexOf('/media/')===0)){var headers=(init&&init.headers)||{};var key=headers['X-API-Key']||headers['x-api-key']||'';var body=init&&init.body?String(init.body):'';var parsed=JSON.parse(window.HolixAndroid.proxy(path,method,body,String(key)));return Promise.resolve(new Response(parsed.body,{status:parsed.status,headers:{'Content-Type':parsed.type||'application/json'}}));}return orig(input,init);};})(window.fetch.bind(window));")
            append("</script>")
        }
        val html = raw
            .replace("<head>", "<head>$boot")
            .replace("__HOLIX_GATEWAY__", store.gateway)
            .replace("__HOLIX_PROFILE__", store.profile)
            .replace("__HOLIX_REGISTER__", REGISTER_PAGE)
        val bytes = html.toByteArray()
        return WebResourceResponse("text/html", "utf-8", 200, "OK", emptyMap(), bytes.inputStream())
    }

    fun onHolixMessage(json: String) {
        val body = JSONObject(json)
        val id = body.optString("id")
        val action = body.optString("action")
        if (action == "theme") {
            val light = body.optString("mode") == "light"
            web.setBackgroundColor(if (light) 0xFFF2F2F7.toInt() else 0xFF03060C.toInt())
            return
        }
        if (action == "checkkey") {
            val gateway = body.optString("gateway").ifEmpty { store.gateway }.trimEnd('/')
            val profile = body.optString("profile").ifEmpty { store.profile }
            val apiKey = body.optString("apiKey")
            Thread {
                val status = try {
                    val target = gateway + "/v1/voice/settings?profile=" + java.net.URLEncoder.encode(profile, "UTF-8")
                    val connection = (java.net.URL(target).openConnection() as java.net.HttpURLConnection).apply {
                        requestMethod = "GET"
                        connectTimeout = 15000
                        readTimeout = 15000
                        if (apiKey.isNotEmpty()) setRequestProperty("X-API-Key", apiKey)
                    }
                    val code = connection.responseCode
                    connection.disconnect()
                    code
                } catch (_: Exception) {
                    0
                }
                runOnUiThread {
                    when (status) {
                        200 -> finishDevice(id, true, "ok")
                        401, 403 -> finishDevice(id, false, "rejected")
                        else -> finishDevice(id, false, "gateway")
                    }
                }
            }.start()
            return
        }
        if (action == "clearcache") {
            web.clearCache(true)
            cacheDir.listFiles()?.forEach { it.deleteRecursively() }
            finishDevice(id, true, "Кэш очищен")
            return
        }
        if (action == "logout") {
            store.apiKey = ""
            store.save(store.gateway, store.profile, "", store.headUnit)
            showPage()
            return
        }
        if (action == "link") {
            store.save(body.optString("gateway"), body.optString("profile"), body.optString("apiKey"), store.headUnit)
            return
        }
        if (action == "auth") {
            account.start(
                body.optString("provider", "apple"),
                body.optString("profile"),
                body.optString("mode", "session"),
                body.optString("apiKey")
            )
            return
        }
        if (action == "save") {
            saveGenerated(body.optString("token"), body.optString("name"), body.optString("mime"), body.optString("folder"), id)
            return
        }
        if (action == "pickfiles") {
            filesWait = id
            when (body.optString("source", "files")) {
                "gallery" -> galleryPick.launch(Intent(Intent.ACTION_GET_CONTENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "image/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                })
                "camera" -> {
                    cameraWait = id
                    filesWait = ""
                    capture()
                }
                else -> filesPick.launch(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                })
            }
            return
        }
        if (action == "pickfolder") {
            folderWait = id
            folderPick.launch(null)
            return
        }
        if (action == "files") {
            files(body.optString("op", "roots"), body.optString("path"), body.optString("text"), id)
            return
        }
        if (busy.isNotEmpty()) {
            finishDevice(id, false, "Подождите, устройство занято.")
            return
        }
        busy = id
        when (action) {
            "call" -> dial(body.optString("number"), id)
            "sms" -> sms(body.optString("number"), body.optString("text"), id)
            "camera" -> capture()
            "photo" -> photoPick.launch("image/*")
            "contacts" -> pickContact()
            "notify" -> notify(body.optString("text"), id)
            "location" -> locate(id)
            "share" -> share(body.optString("text"), id)
            "open" -> openLink(body.optString("url"), id)
            else -> finishDevice(id, false, "Неизвестное действие.")
        }
    }

    private fun deliverPicked(result: androidx.activity.result.ActivityResult, empty: String) {
        val id = filesWait
        filesWait = ""
        val clip = result.data
        if (result.resultCode != RESULT_OK || clip == null) {
            finishDevice(id, false, empty)
            return
        }
        val uris = mutableListOf<android.net.Uri>()
        clip.clipData?.let { data ->
            for (index in 0 until data.itemCount) uris.add(data.getItemAt(index).uri)
        }
        if (uris.isEmpty()) clip.data?.let { uris.add(it) }
        Thread {
            val lines = uris.mapNotNull { uri -> uploadUri(uri) }
            val text = lines.joinToString("\n")
            runOnUiThread { finishDevice(id, text.isNotEmpty(), text.ifEmpty { "Файлы не отправлены." }) }
        }.start()
    }

    private fun imagePreview(name: String, bytes: ByteArray): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext !in setOf("jpg", "jpeg", "png", "webp", "gif", "heic")) return ""
        val bitmap = android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return ""
        val maxSide = 480f
        val scale = minOf(1f, maxSide / maxOf(bitmap.width, bitmap.height).toFloat())
        val scaled = if (scale < 1f) {
            android.graphics.Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt(), (bitmap.height * scale).toInt(), true)
        } else bitmap
        val out = java.io.ByteArrayOutputStream()
        scaled.compress(android.graphics.Bitmap.CompressFormat.JPEG, 50, out)
        if (out.size() > 120_000) return ""
        return "data:image/jpeg;base64," + android.util.Base64.encodeToString(out.toByteArray(), android.util.Base64.NO_WRAP)
    }

    private fun uploadUri(uri: android.net.Uri): String? {
        return try {
            uploadUriBody(uri)
        } catch (_: Exception) {
            null
        }
    }

    private fun uploadUriBody(uri: android.net.Uri): String? {
        val name = contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return@use ""
            cursor.getString(0) ?: ""
        }.orEmpty().ifBlank { "file" }
        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
        if (bytes.isEmpty() || bytes.size > 12_000_000) return null
        val base = store.gateway.trimEnd('/')
        val connection = java.net.URL("$base/v1/voice/upload?profile=" + java.net.URLEncoder.encode(store.profile, "UTF-8"))
            .openConnection() as java.net.HttpURLConnection
        connection.requestMethod = "POST"
        connection.doOutput = true
        connection.setRequestProperty("Content-Type", "application/json")
        if (store.apiKey.isNotEmpty()) connection.setRequestProperty("X-API-Key", store.apiKey)
        val payload = org.json.JSONObject().put("name", name).put("data", android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP))
        connection.outputStream.use { it.write(payload.toString().toByteArray()) }
        val body = (if (connection.responseCode in 200..299) connection.inputStream else connection.errorStream)
            ?.bufferedReader()?.use { it.readText() }.orEmpty()
        val path = org.json.JSONObject(body.ifBlank { "{}" }).optString("path")
        if (path.isEmpty()) return null
        val preview = imagePreview(name, bytes)
        return if (preview.isEmpty()) "$name\t$path" else "$name\t$path\t$preview"
    }

    private fun saveGenerated(token: String, name: String, mime: String, folder: String, id: String) {
        if (!token.matches(Regex("^[A-Za-z0-9_-]{8,128}$"))) {
            finishDevice(id, false, "Файл не сохранён.")
            return
        }
        Thread {
            try {
                val base = store.gateway.trimEnd('/')
                val connection = java.net.URL("$base/v1/voice/media/$token").openConnection() as java.net.HttpURLConnection
                if (store.apiKey.isNotEmpty()) connection.setRequestProperty("X-API-Key", store.apiKey)
                connection.connectTimeout = 20000
                connection.readTimeout = 60000
                val bytes = connection.inputStream.use { it.readBytes() }
                val text = if (connection.responseCode in 200..299 && bytes.isNotEmpty()) {
                    val tree = store.saveTree
                    if (tree.isNotEmpty()) DeviceFiles.saveIntoTree(this, android.net.Uri.parse(tree), name, mime, bytes)
                    else DeviceFiles.save(this, name, mime, bytes)
                } else {
                    ""
                }
                runOnUiThread { finishDevice(id, text.isNotEmpty(), text.ifEmpty { "Файл не сохранён." }) }
            } catch (_: Exception) {
                runOnUiThread { finishDevice(id, false, "Файл не сохранён.") }
            }
        }.start()
    }

    private fun files(op: String, path: String, text: String, id: String) {
        val answer = try {
            when (op) {
                "roots" -> DeviceFiles.roots(this).joinToString("\n") { it.absolutePath }
                "list" -> DeviceFiles.list(this, path)
                "read" -> DeviceFiles.read(this, path)
                "write" -> DeviceFiles.write(this, path, text)
                else -> ""
            }
        } catch (_: Exception) {
            ""
        }
        finishDevice(id, answer.isNotEmpty(), answer.ifEmpty { "Файловая операция не выполнена." })
    }

    private fun dial(number: String, id: String) {
        val phone = digits(number)
        if (phone.isEmpty()) {
            finishDevice(id, false, "Назовите номер.")
            return
        }
        launch(Intent(Intent.ACTION_DIAL, Uri.parse("tel:$phone")), id, "Открыл набор $phone.")
    }

    private fun sms(number: String, text: String, id: String) {
        val phone = digits(number)
        if (phone.isEmpty()) {
            finishDevice(id, false, "Назовите номер.")
            return
        }
        val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$phone")).putExtra("sms_body", text)
        launch(intent, id, "Открыл сообщение для $phone.")
    }

    private var shotUri: android.net.Uri? = null
    private fun capture() {
        val file = File(cacheDir, "shot.jpg")
        shot = file
        val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
        shotUri = uri
        cameraShot.launch(uri)
    }

    private fun pickContact() {
        val intent = Intent(Intent.ACTION_PICK, ContactsContract.CommonDataKinds.Phone.CONTENT_URI)
        contactPick.launch(intent)
    }

    private fun notify(text: String, id: String) {
        val manager = getSystemService(android.app.NotificationManager::class.java)
        val channel = "holix"
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                android.app.NotificationChannel(channel, "Holix", android.app.NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        val notice = androidx.core.app.NotificationCompat.Builder(this, channel)
            .setSmallIcon(R.drawable.ic_launcher_foreground)
            .setContentTitle("Holix")
            .setContentText(text.ifEmpty { "Сообщение" })
            .build()
        manager.notify(1, notice)
        finishDevice(id, true, "Уведомление показано.")
    }

    private fun locate(id: String) {
        val manager = getSystemService(android.location.LocationManager::class.java)
        val spot = listOf(android.location.LocationManager.GPS_PROVIDER, android.location.LocationManager.NETWORK_PROVIDER)
            .firstNotNullOfOrNull { provider ->
                runCatching { manager.getLastKnownLocation(provider) }.getOrNull()
            }
        if (spot == null) finishDevice(id, false, "Место ещё не известно.")
        else finishDevice(id, true, "Широта ${spot.latitude}, долгота ${spot.longitude}.")
    }

    private fun share(text: String, id: String) {
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        launch(Intent.createChooser(intent, "Holix"), id, "Открыл отправку.")
    }

    private fun openLink(raw: String, id: String) {
        val uri = Uri.parse(raw)
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") {
            finishDevice(id, false, "Нужна ссылка http или https.")
            return
        }
        launch(Intent(Intent.ACTION_VIEW, uri), id, "Открыл ссылку.")
    }

    private fun launch(intent: Intent, id: String, done: String) {
        try {
            startActivity(intent)
            finishDevice(id, true, done)
        } catch (_: Exception) {
            finishDevice(id, false, "Система не открыла действие.")
        }
    }

    private fun readContact(uri: Uri): String {
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )
        contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return "Контакт пуст."
            val name = cursor.getString(0) ?: ""
            val number = cursor.getString(1) ?: ""
            return listOf(name, number).filter { it.isNotBlank() }.joinToString(", ").ifEmpty { "Контакт пуст." }
        }
        return "Контакт не прочитался."
    }

    private fun finishDevice(id: String, ok: Boolean, text: String, image: String? = null) {
        if (busy == id) busy = ""
        val result = JSONObject().put("ok", ok).put("text", text)
        if (image != null) result.put("image", image)
        web.evaluateJavascript("window.holixDeviceResult(${quote(id)}, $result)", null)
    }

    private fun digits(raw: String) = raw.filter { "+0123456789".contains(it) }

    private fun dataUrl(bytes: ByteArray): String {
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return ""
        val scale = 1280f / maxOf(bitmap.width, bitmap.height).coerceAtLeast(1)
        val sized = if (scale < 1f) Bitmap.createScaledBitmap(bitmap, (bitmap.width * scale).toInt(), (bitmap.height * scale).toInt(), true) else bitmap
        val out = ByteArrayOutputStream()
        sized.compress(Bitmap.CompressFormat.JPEG, 70, out)
        return "data:image/jpeg;base64," + Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }
}
