package org.mewx.wenku8_flutter

import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.util.UUID

/** Opaque local references: document URIs/paths never enter a sync bundle or log. */
internal class BookTextLinks(private val context: Context) {
    private val preferences = context.getSharedPreferences("linked_book_documents", 0)
    private val opened = mutableMapOf<String, java.io.Closeable>()
    private var closed = false
    private fun records() = JSONObject(preferences.getString("references", "{}")!!)
    private fun save(value: JSONObject) {
        check(preferences.edit().putString("references", value.toString()).commit()) { "原文件授权记录保存失败" }
    }
    fun remember(uri: Uri, grant: Uri? = null): String {
        val values = records()
        for (key in values.keys()) if (values.getJSONObject(key).getString("uri") == uri.toString()) {
            if (grant != null && values.getJSONObject(key).optString("grant") != grant.toString()) {
                values.getJSONObject(key).put("grant", grant.toString()); save(values)
            }
            return key
        }
        val key = UUID.randomUUID().toString()
        values.put(key, JSONObject().put("uri", uri.toString()).put("grant", grant?.toString() ?: ""))
        save(values)
        return key
    }
    fun usesGrant(uri: Uri): Boolean {
        val values = records()
        return values.keys().asSequence().any { values.getJSONObject(it).optString("grant") == uri.toString() }
    }
    fun release(reference: String) {
        val values = records()
        val old = values.optJSONObject(reference) ?: return
        values.remove(reference); save(values)
        val grant = old.optString("grant").takeIf { it.isNotEmpty() }?.let(Uri::parse) ?: return
        val scan = context.getSharedPreferences("book_scan_folders", 0).getString("tree", null)
        if (grant.toString() != scan && !usesGrant(grant)) try {
            context.contentResolver.releasePersistableUriPermission(grant, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) { /* Already revoked by the user. */ }
    }
    fun displayPath(reference: String): String? {
        val raw = records().optJSONObject(reference)?.optString("uri")?.takeIf { it.isNotEmpty() }
            ?: return null
        val uri = Uri.parse(raw)
        if (uri.scheme == "file") return uri.path?.takeIf { it.isNotEmpty() } ?: raw
        if (uri.scheme == "content") return formatContentUriPath(uri, raw)
        return raw
    }
    private fun formatContentUriPath(uri: Uri, raw: String): String {
        val authority = uri.authority.orEmpty()
        if (authority == "com.android.externalstorage.documents") {
            val docId = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull()
                ?: Uri.decode(uri.lastPathSegment ?: "")
            val colon = docId.indexOf(':')
            if (colon > 0) {
                val volume = docId.substring(0, colon)
                val rel = docId.substring(colon + 1).trimStart('/')
                return when {
                    volume.equals("primary", ignoreCase = true) ->
                        if (rel.isEmpty()) "/storage/emulated/0" else "/storage/emulated/0/$rel"
                    volume.equals("home", ignoreCase = true) ->
                        if (rel.isEmpty()) "/storage/emulated/0/Documents" else "/storage/emulated/0/Documents/$rel"
                    else ->
                        if (rel.isEmpty()) "/storage/$volume" else "/storage/$volume/$rel"
                }
            }
        }
        if (authority == "com.android.providers.downloads.documents") {
            val docId = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull()
                ?: Uri.decode(uri.lastPathSegment ?: "")
            if (docId.startsWith("raw:")) {
                val rawPath = docId.removePrefix("raw:")
                if (rawPath.isNotEmpty()) return rawPath
            }
            val fdPath = resolveViaDescriptor(uri)
            if (!fdPath.isNullOrEmpty()) return fdPath
            val displayName = queryDisplayName(uri)
            if (!displayName.isNullOrEmpty()) return "/storage/emulated/0/Download/$displayName"
        }
        if (authority == "com.android.providers.media.documents") {
            val mediaPath = resolveMediaDocumentPath(uri)
            if (!mediaPath.isNullOrEmpty()) return mediaPath
        }
        val fdPath = resolveViaDescriptor(uri)
        if (!fdPath.isNullOrEmpty()) return fdPath
        val decodedPath = Uri.decode(uri.path ?: "")
        val storageIndex = decodedPath.indexOf("/storage/")
        if (storageIndex >= 0) return decodedPath.substring(storageIndex)
        val displayName = queryDisplayName(uri)
        if (!displayName.isNullOrEmpty()) return displayName
        return Uri.decode(raw)
    }
    private fun resolveMediaDocumentPath(uri: Uri): String? {
        val mediaUris = mutableListOf<Uri>()
        if (Build.VERSION.SDK_INT >= 29) {
            runCatching { MediaStore.getMediaUri(context, uri) }.getOrNull()?.let { mediaUris.add(it) }
        }
        val docId = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull()
            ?: Uri.decode(uri.lastPathSegment ?: "")
        val parts = docId.split(':')
        val numericId = parts.lastOrNull()?.toLongOrNull()
        if (numericId != null) {
            val contentUri = when (parts.firstOrNull()?.lowercase()) {
                "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                "audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                else -> MediaStore.Files.getContentUri("external")
            }
            mediaUris.add(ContentUris.withAppendedId(contentUri, numericId))
        }
        for (target in mediaUris) {
            val found = runCatching {
                val projection = if (Build.VERSION.SDK_INT >= 29) {
                    arrayOf(
                        MediaStore.MediaColumns.DATA,
                        MediaStore.MediaColumns.RELATIVE_PATH,
                        MediaStore.MediaColumns.DISPLAY_NAME,
                    )
                } else {
                    arrayOf(MediaStore.MediaColumns.DATA)
                }
                context.contentResolver.query(target, projection, null, null, null)?.use { cursor ->
                    if (!cursor.moveToFirst()) return@use null
                    val data = if (cursor.isNull(0)) null else cursor.getString(0)
                    if (!data.isNullOrEmpty()) return@use normalizeAndroidPath(data)
                    if (projection.size >= 3) {
                        val rel = if (cursor.isNull(1)) null else cursor.getString(1)
                        val name = if (cursor.isNull(2)) null else cursor.getString(2)
                        if (!rel.isNullOrEmpty() && !name.isNullOrEmpty()) {
                            return@use "/storage/emulated/0/${rel.trim('/')}/$name"
                        }
                    }
                    null
                }
            }.getOrNull()
            if (!found.isNullOrEmpty()) return found
        }
        return resolveViaDescriptor(uri)
    }
    private fun resolveViaDescriptor(uri: Uri): String? = runCatching {
        context.contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
            val link = android.system.Os.readlink("/proc/self/fd/${pfd.fd}")
            normalizeAndroidPath(link)
        }
    }.getOrNull()
    private fun normalizeAndroidPath(raw: String): String? {
        val path = raw.trim()
        if (!path.startsWith("/") ||
            path.startsWith("/proc/") ||
            path.startsWith("/dev/") ||
            path.startsWith("/sys/") ||
            path.endsWith(" (deleted)")
        ) {
            return null
        }
        val patterns = listOf(
            Regex("^/mnt/(?:pass_through|user)/\\d+/emulated/(\\d+)/(.*)$") to { m: MatchResult ->
                "/storage/emulated/${m.groupValues[1]}/${m.groupValues[2]}"
            },
            Regex("^/data/media/(\\d+)/(.*)$") to { m: MatchResult ->
                "/storage/emulated/${m.groupValues[1]}/${m.groupValues[2]}"
            },
            Regex("^/mnt/media_rw/([^/]+)/(.*)$") to { m: MatchResult ->
                "/storage/${m.groupValues[1]}/${m.groupValues[2]}"
            },
        )
        for ((regex, transform) in patterns) {
            val match = regex.matchEntire(path)
            if (match != null) return transform(match)
        }
        return path
    }
    private fun queryDisplayName(uri: Uri): String? = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) it.getString(0) else null
        }
    }.getOrNull()
    private fun source(reference: String): Uri = records().optJSONObject(reference)?.getString("uri")?.let(Uri::parse)
        ?: error("原文件授权已失效，请重新定位原文件")

    /** A live, read-only descriptor lease, not a second file or saved path.
     * Dart and native parsers share this process; the URI grant remains private.
     * Only text-index leases include a logical start offset for bounded positional reads.
     * Non-seekable providers need an explicit managed copy instead. */
    fun openDocument(reference: String, expectedSize: Long? = null, expectedModified: Long? = null,
        purpose: String? = null, computeDigest: Boolean = false): Map<String, Any> {
        val uri = source(reference)
        val before = modified(uri)
        val isEpub = purpose == null && isEpubDocument(uri)
        var owner: java.io.Closeable? = null
        try {
            val fd: Int
            val range: LinkedDocumentRange
            if (uri.scheme == "file") {
                val file = File(uri.path!!)
                val descriptor = android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY)
                owner = descriptor
                val size = android.system.Os.fstat(descriptor.fileDescriptor).st_size
                range = linkedDocumentRange(0, size, size, purpose, isEpub)
                fd = descriptor.fd
            } else {
                require(uri.scheme == "content") { "原文件位置有误，请重新定位" }
                val descriptor = context.contentResolver.openAssetFileDescriptor(uri, "r")
                    ?: error("无法读取原文件，请重新定位原文件")
                owner = descriptor
                range = linkedDocumentRange(descriptor.startOffset, descriptor.declaredLength,
                    if (descriptor.declaredLength >= 0) 0L else android.system.Os.fstat(descriptor.fileDescriptor).st_size,
                    purpose, isEpub)
                android.system.Os.lseek(descriptor.fileDescriptor, range.offset, android.system.OsConstants.SEEK_SET)
                fd = descriptor.parcelFileDescriptor.fd
            }
            val size = range.size
            require(!computeDigest || range.offset == 0L) { "原文件位置有误，请重新定位" }
            val digest = if (computeDigest) BookDocumentInput(fd, size).sha256() else null
            check((expectedSize == null || size == expectedSize) &&
                (expectedModified == null || before == expectedModified) && modified(uri) == before) {
                "原文件已变化，请重新定位原文件"
            }
            val key = UUID.randomUUID().toString()
            synchronized(opened) {
                check(!closed) { "文件页面已关闭，请重新打开书库" }
                opened[key] = owner!!; owner = null
            }
            val response = mutableMapOf<String, Any>("lease" to key, "size" to size, "modified" to before, "descriptor" to fd)
            if (purpose == "text-index") response["offset"] = range.offset
            if (digest != null) response["digest"] = digest
            return response
        } catch (failure: android.system.ErrnoException) {
            if (failure.errno == android.system.OsConstants.ESPIPE)
                error("这个文件提供方不支持原位读取，请选择「复制到应用」")
            throw java.io.IOException("无法读取原文件，请重新定位原文件", failure)
        } catch (failure: java.io.IOException) {
            if (failure.message.orEmpty().contains("ESPIPE") || failure.message.orEmpty().contains("Illegal seek", true))
                error("这个文件提供方不支持原位读取，请选择「复制到应用」")
            throw failure
        } finally { owner?.close() }
    }
    fun closeDocument(key: String) { synchronized(opened) { opened.remove(key) }?.close() }
    fun close() {
        val leases = synchronized(opened) { closed = true; opened.values.toList().also { opened.clear() } }
        leases.forEach { runCatching { it.close() } }
    }

    private fun isEpubDocument(uri: Uri): Boolean {
        if (uri.scheme == "file") return uri.path.orEmpty().endsWith(".epub", ignoreCase = true)
        if (uri.scheme != "content") return false
        val resolver = context.contentResolver
        val type = runCatching { resolver.getType(uri) }.getOrNull()
        if (type?.substringBefore(';')?.trim().equals("application/epub+zip", ignoreCase = true)) return true
        val name = runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull()
        return name.orEmpty().endsWith(".epub", ignoreCase = true)
    }

    private fun modified(uri: Uri): Long = if (uri.scheme == "file") File(uri.path!!).lastModified()
        else if (!DocumentsContract.isDocumentUri(context, uri)) 0L else
        context.contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_LAST_MODIFIED), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else 0L
        } ?: 0L

    private fun <T> read(reference: String, expectedSize: Long? = null, expectedModified: Long? = null,
        action: (LinkedTextFile, Long) -> T): T {
        val uri = source(reference)
        val before = modified(uri)
        fun run(file: LinkedTextFile): T {
            check((expectedSize == null || file.size == expectedSize) &&
                (expectedModified == null || expectedModified == before)) { "原文件已变化，请重新定位原文件" }
            val result = action(file, before)
            check(modified(uri) == before) { "原文件已变化，请重新定位原文件" }
            return result
        }
        if (uri.scheme == "file") return FileInputStream(File(uri.path!!)).use {
            run(LinkedTextFile(it.channel, 0, it.channel.size()))
        }
        require(uri.scheme == "content") { "原文件位置有误，请重新定位" }
        try {
            return (context.contentResolver.openAssetFileDescriptor(uri, "r")
                ?: error("无法读取原文件，请重新定位原文件")).use { descriptor ->
                descriptor.createInputStream().use { input ->
                    val size = if (descriptor.declaredLength >= 0) descriptor.declaredLength
                        else input.channel.size() - descriptor.startOffset
                    run(LinkedTextFile(input.channel, descriptor.startOffset, size))
                }
            }
        } catch (failure: java.io.IOException) {
            if (failure.message.orEmpty().contains("ESPIPE") || failure.message.orEmpty().contains("Illegal seek", true))
                error("这个文件提供方不支持关联读取，请选择「复制到应用」")
            throw failure
        }
    }
    fun inspect(reference: String, encoding: String): Map<String, Any> = read(reference) { file, modified ->
        val result = file.inspect(encoding)
        mapOf("reference" to reference, "encoding" to result.encoding, "digest" to result.digest,
            "size" to file.size, "modified" to modified)
    }
    fun block(reference: String, encoding: String, offset: Long, size: Long, modified: Long): Map<String, Any> =
        read(reference, size, modified) { file, _ ->
            val result = file.block(offset, encoding)
            // Binary UTF-8 avoids StringCodec stripping a block-leading BOM.
            mapOf("textBytes" to result.text.toByteArray(Charsets.UTF_8), "next" to result.next)
        }
    fun bytes(reference: String, offset: Long, size: Long, modified: Long): ByteArray =
        read(reference, size, modified) { file, _ -> file.bytes(offset) }
}

internal data class LinkedDocumentRange(val offset: Long, val size: Long)

/** Text indexing uses bounded positional reads; archive callers still require a whole-file descriptor. */
internal fun linkedDocumentRange(startOffset: Long, declaredLength: Long, descriptorSize: Long,
    purpose: String? = null, isEpub: Boolean = false): LinkedDocumentRange {
    require(purpose == null || purpose == "text-index") { "原文件读取用途无效" }
    require(purpose == "text-index" || startOffset == 0L) { "这个文件提供方不支持原位读取，请选择「复制到应用」" }
    require(startOffset >= 0) { "原文件位置有误，请重新定位" }
    val size = if (declaredLength >= 0) declaredLength else {
        require(descriptorSize >= startOffset) { "原文件位置有误，请重新定位" }
        descriptorSize - startOffset
    }
    require(size > 0) { "原文件为空，请重新下载原书" }
    require(isEpub || size <= BookArchiveImport.MAX_ARCHIVE) { "原文件超过 512 MiB" }
    require(startOffset <= Long.MAX_VALUE - size) { "原文件位置有误，请重新定位" }
    return LinkedDocumentRange(startOffset, size)
}
