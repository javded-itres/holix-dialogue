package ai.holix.dialogue

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.documentfile.provider.DocumentFile
import java.io.File

object DeviceFiles {
    fun generations(context: Context): File {
        val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "Holix")
        dir.mkdirs()
        return dir
    }

    fun roots(context: Context): List<File> {
        val found = linkedSetOf<File>()
        generations(context).let { found.add(it) }
        listOf(
            Environment.DIRECTORY_DOWNLOADS,
            Environment.DIRECTORY_DOCUMENTS,
            Environment.DIRECTORY_PICTURES,
            Environment.DIRECTORY_MOVIES,
            Environment.DIRECTORY_DCIM
        ).forEach { kind ->
            Environment.getExternalStoragePublicDirectory(kind)?.let { if (it.exists()) found.add(it) }
        }
        if (Environment.isExternalStorageManager()) {
            Environment.getExternalStorageDirectory()?.let { if (it.exists()) found.add(it) }
        }
        return found.toList()
    }

    fun resolve(context: Context, raw: String): File? {
        if (raw.isBlank()) return roots(context).firstOrNull()
        val file = File(raw).canonicalFile
        val allowed = roots(context).map { it.canonicalFile }
        val ok = allowed.any { root -> file.path == root.path || file.path.startsWith(root.path + "/") }
        return if (ok) file else null
    }

    fun saveIntoTree(context: Context, tree: Uri, name: String, mime: String, bytes: ByteArray): String {
        val safe = name.ifBlank { if (mime.startsWith("video/")) "holix.mp4" else "holix.png" }
            .replace("/", "-").replace(":", "-")
        val root = DocumentFile.fromTreeUri(context, tree) ?: return save(context, safe, mime, bytes)
        val file = root.createFile(mime.ifBlank { "application/octet-stream" }, safe) ?: return save(context, safe, mime, bytes)
        context.contentResolver.openOutputStream(file.uri)?.use { it.write(bytes) }
        return "Сохранено: ${file.uri}"
    }

    fun save(context: Context, name: String, mime: String, bytes: ByteArray): String {
        val safe = name.ifBlank { if (mime.startsWith("video/")) "holix.mp4" else "holix.png" }
            .replace("/", "-").replace(":", "-")
        if (Build.VERSION.SDK_INT < 29) return copyLocal(context, safe, bytes)
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, safe)
            put(MediaStore.Downloads.MIME_TYPE, mime.ifBlank { "application/octet-stream" })
            put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Holix")
        }
        val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: return copyLocal(context, safe, bytes)
        context.contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
        return "Сохранено: Download/Holix/$safe"
    }

    private fun copyLocal(context: Context, name: String, bytes: ByteArray): String {
        val file = File(generations(context), name)
        file.writeBytes(bytes)
        return "Сохранено: ${file.absolutePath}"
    }

    fun list(context: Context, path: String): String {
        val folder = resolve(context, path) ?: return ""
        val items = folder.listFiles()?.take(200).orEmpty()
        return items.joinToString("\n") { item ->
            if (item.isDirectory) "dir ${item.name}" else "file ${item.name} ${item.length()}"
        }
    }

    fun read(context: Context, path: String): String {
        val file = resolve(context, path) ?: return ""
        if (file.length() > 2_000_000) return "Файл ${file.length()} байт: ${file.absolutePath}"
        val bytes = file.readBytes()
        return bytes.toString(Charsets.UTF_8).take(12000).ifBlank { "Двоичный файл ${bytes.size} байт: ${file.absolutePath}" }
    }

    fun write(context: Context, path: String, text: String): String {
        val file = resolve(context, path) ?: return ""
        file.parentFile?.mkdirs()
        file.writeText(text)
        return "Записано: ${file.absolutePath}"
    }
}
