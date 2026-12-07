package app.xynix.lynk

import android.app.Activity
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.system.Os
import android.view.WindowManager
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream

/**
 * Lets the user choose a download folder and writes finished files into it.
 *
 * Android's scoped storage does not let the app write into a public folder by
 * path, so the folder is picked once through the storage access framework and
 * the grant is kept. Every later download is copied into that tree.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "lynk/storage"
    private val lanChannelName = "lynk/lan"
    private val pickRequestCode = 0x5949
    private val localNetworkRequestCode = 0x594a
    private val filePickRequestCode = 0x594b
    private var pendingPick: MethodChannel.Result? = null
    private var pendingFilePick: MethodChannel.Result? = null
    private var pendingLocalNetworkPermission: MethodChannel.Result? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var multicastRefCount = 0

    private companion object {
        /** The longest name most filesystems accept, in UTF-8 bytes. */
        const val MAX_NAME_BYTES = 255

        /** Android 17's local-network runtime permission. */
        const val LOCAL_NETWORK_PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
        const val LOCAL_NETWORK_API = 37
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> pickFolder(result)
                    "publish" -> publish(
                        treeUri = call.argument<String>("treeUri"),
                        sourcePath = call.argument<String>("sourcePath"),
                        fileName = call.argument<String>("fileName"),
                        mimeType = call.argument<String>("mimeType"),
                        result = result,
                    )
                    "publishNamed" -> publishNamed(
                        treeUri = call.argument<String>("treeUri"),
                        sourcePath = call.argument<String>("sourcePath"),
                        fileName = call.argument<String>("fileName"),
                        mimeType = call.argument<String>("mimeType"),
                        result = result,
                    )
                    "publishToMediaStore" -> publishToMediaStore(
                        sourcePath = call.argument<String>("sourcePath"),
                        fileName = call.argument<String>("fileName"),
                        mimeType = call.argument<String>("mimeType"),
                        result = result,
                    )
                    "saveDocumentToMediaStore" -> saveDocumentToMediaStore(
                        uri = call.argument<String>("uri"),
                        fileName = call.argument<String>("fileName"),
                        mimeType = call.argument<String>("mimeType"),
                        result = result,
                    )
                    "open" -> openDocument(call.argument<String>("uri"), result)
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, lanChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "ensureLocalNetworkPermission" -> ensureLocalNetworkPermission(result)
                    "acquireMulticastLock" -> acquireMulticastLock(result)
                    "releaseMulticastLock" -> releaseMulticastLock(result)
                    "setKeepScreenOn" ->
                        setKeepScreenOn(call.argument<Boolean>("on") ?: false, result)
                    "deviceName" -> deviceName(result)
                    "pickFiles" -> pickFiles(result)
                    "readAt" -> readAt(
                        uri = call.argument<String>("uri"),
                        offset = call.argument<Int>("offset") ?: -1,
                        length = call.argument<Int>("length") ?: -1,
                        result = result,
                    )
                    "availableBytes" -> availableBytes(
                        call.argument<String>("path"),
                        result,
                    )
                    "startTransferService" -> startTransferService(call, result)
                    "updateTransferService" -> updateTransferService(call, result)
                    "stopTransferService" -> stopTransferService(result)
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("NewApi")
    private fun ensureLocalNetworkPermission(result: MethodChannel.Result) {
        // Android 17 only enforces this permission for apps targeting API 37.
        if (Build.VERSION.SDK_INT < LOCAL_NETWORK_API ||
            applicationInfo.targetSdkVersion < LOCAL_NETWORK_API
        ) {
            result.success(true)
            return
        }
        val granted =
            checkSelfPermission(LOCAL_NETWORK_PERMISSION) ==
                PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        if (pendingLocalNetworkPermission != null) {
            result.error("busy", "A local-network permission request is already open", null)
            return
        }
        pendingLocalNetworkPermission = result
        requestPermissions(arrayOf(LOCAL_NETWORK_PERMISSION), localNetworkRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == localNetworkRequestCode) {
            val result = pendingLocalNetworkPermission
            pendingLocalNetworkPermission = null
            val granted =
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
            result?.success(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun acquireMulticastLock(result: MethodChannel.Result) {
        try {
            val wifi =
                applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val lock =
                multicastLock
                    ?: wifi.createMulticastLock("lynkshare-lan").apply {
                        setReferenceCounted(true)
                    }
            multicastLock = lock
            lock.acquire()
            multicastRefCount++
            result.success(null)
        } catch (e: Exception) {
            result.error("multicast_lock_failed", e.message, null)
        }
    }

    private fun releaseMulticastLock(result: MethodChannel.Result) {
        try {
            if (multicastRefCount > 0) {
                multicastLock?.release()
                multicastRefCount--
            }
            result.success(null)
        } catch (e: Exception) {
            result.error("multicast_unlock_failed", e.message, null)
        }
    }

    private fun setKeepScreenOn(on: Boolean, result: MethodChannel.Result) {
        runOnUiThread {
            if (on) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            result.success(null)
        }
    }

    private fun deviceName(result: MethodChannel.Result) {
        val configured =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
            } else {
                null
            }
        result.success(configured?.takeIf { it.isNotBlank() } ?: Build.MODEL)
    }

    private fun pickFiles(result: MethodChannel.Result) {
        if (pendingFilePick != null) {
            result.error("busy", "A file picker is already open", null)
            return
        }
        pendingFilePick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, filePickRequestCode)
        } catch (e: Exception) {
            pendingFilePick = null
            result.error("unavailable", e.message, null)
        }
    }

    private fun handleFilePick(resultCode: Int, data: Intent?) {
        val result = pendingFilePick ?: return
        pendingFilePick = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(emptyList<Map<String, Any?>>())
            return
        }

        val uris = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                uris.add(clip.getItemAt(index).uri)
            }
        } else {
            data.data?.let { uris.add(it) }
        }
        result.success(uris.mapNotNull { describeUri(it) })
    }

    private fun describeUri(uri: Uri): Map<String, Any?>? {
        return try {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            } catch (_: SecurityException) {
                // Some providers do not offer a persistable grant.
            }
            val name =
                queryOpenableColumn(uri, OpenableColumns.DISPLAY_NAME)
                    ?: uri.lastPathSegment
                    ?: "file"
            val queriedSize = queryOpenableColumn(uri, OpenableColumns.SIZE)?.toLongOrNull()
            val size =
                queriedSize
                    ?: contentResolver.openFileDescriptor(uri, "r")?.use {
                        it.statSize
                    }
            // A file whose size cannot be established cannot be offered: the
            // manifest and resumable hashes need the exact byte count.
            if (size == null || size < 0) return null
            mapOf(
                "uri" to uri.toString(),
                "name" to name,
                "size" to size,
                "mime" to (contentResolver.getType(uri) ?: "application/octet-stream"),
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun queryOpenableColumn(uri: Uri, column: String): String? {
        return try {
            contentResolver.query(uri, arrayOf(column), null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(column)
                if (index < 0 || !cursor.moveToFirst()) return null
                cursor.getString(index)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun readAt(
        uri: String?,
        offset: Int,
        length: Int,
        result: MethodChannel.Result,
    ) {
        if (uri == null || offset < 0 || length < 0 || length > 4 * 1024 * 1024) {
            result.error("bad_args", "uri, offset and length are required", null)
            return
        }
        try {
            val descriptor =
                contentResolver.openFileDescriptor(Uri.parse(uri), "r")
                    ?: throw IllegalStateException("The file could not be opened")
            descriptor.use {
                val bytes = ByteArray(length)
                var read = 0
                while (read < length) {
                    val count =
                        Os.pread(
                            it.fileDescriptor,
                            bytes,
                            read,
                            length - read,
                            offset.toLong() + read,
                        )
                    if (count <= 0) break
                    read += count
                }
                result.success(if (read == length) bytes else bytes.copyOf(read))
            }
        } catch (e: Exception) {
            result.error("read_failed", e.message, null)
        }
    }

    private fun availableBytes(path: String?, result: MethodChannel.Result) {
        if (path == null) {
            result.error("bad_args", "path is required", null)
            return
        }
        try {
            result.success(StatFs(path).availableBytes)
        } catch (e: Exception) {
            result.error("stat_failed", e.message, null)
        }
    }

    private fun startTransferService(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        try {
            startLanService(LanTransferService.ACTION_START, call)
            result.success(null)
        } catch (e: Exception) {
            result.error("foreground_start_failed", e.message, null)
        }
    }

    private fun updateTransferService(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        try {
            startLanService(LanTransferService.ACTION_UPDATE, call)
            result.success(null)
        } catch (e: Exception) {
            result.error("foreground_update_failed", e.message, null)
        }
    }

    private fun stopTransferService(result: MethodChannel.Result) {
        try {
            stopService(Intent(this, LanTransferService::class.java))
            result.success(null)
        } catch (e: Exception) {
            result.error("foreground_stop_failed", e.message, null)
        }
    }

    private fun startLanService(action: String, call: MethodCall) {
        val intent =
            Intent(this, LanTransferService::class.java).apply {
                this.action = action
                call.argument<String>("title")?.let {
                    putExtra(LanTransferService.EXTRA_TITLE, it)
                }
                call.argument<String>("text")?.let {
                    putExtra(LanTransferService.EXTRA_TEXT, it)
                }
                call.argument<Int>("progress")?.let {
                    putExtra(LanTransferService.EXTRA_PROGRESS, it)
                }
                call.argument<Int>("max")?.let {
                    putExtra(LanTransferService.EXTRA_MAX, it)
                }
                call.argument<Boolean>("indeterminate")?.let {
                    putExtra(LanTransferService.EXTRA_INDETERMINATE, it)
                }
            }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "A folder picker is already open", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, pickRequestCode)
        } catch (e: Exception) {
            pendingPick = null
            result.error("unavailable", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == filePickRequestCode) {
            handleFilePick(resultCode, data)
            return
        }
        if (requestCode != pickRequestCode) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingPick ?: return
        pendingPick = null

        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            result.success(null)
            return
        }
        // The grant only survives a restart when it is persisted.
        try {
            contentResolver.takePersistableUriPermission(
                tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } catch (_: SecurityException) {
            // Some providers do not offer a persistable grant; the folder
            // still works for this session.
        }
        result.success(tree.toString())
    }

    private fun publish(
        treeUri: String?,
        sourcePath: String?,
        fileName: String?,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (treeUri == null || sourcePath == null || fileName == null) {
            result.error("bad_args", "treeUri, sourcePath and fileName are required", null)
            return
        }
        try {
            val published = copyToTree(treeUri, sourcePath, fileName, mimeType)
            result.success(published.first.toString())
        } catch (e: Exception) {
            result.error("publish_failed", e.message, null)
        }
    }

    private fun publishNamed(
        treeUri: String?,
        sourcePath: String?,
        fileName: String?,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (treeUri == null || sourcePath == null || fileName == null) {
            result.error("bad_args", "treeUri, sourcePath and fileName are required", null)
            return
        }
        try {
            val published = copyToTree(treeUri, sourcePath, fileName, mimeType)
            result.success(
                mapOf(
                    "uri" to published.first.toString(),
                    "name" to published.second,
                ),
            )
        } catch (e: Exception) {
            result.error("publish_failed", e.message, null)
        }
    }

    /**
     * Publishes into the public media collections when no download folder was
     * chosen, so received files are visible to Files/gallery and other apps.
     * Android 10+ needs no storage permission for app-created media.
     */
    private fun publishToMediaStore(
        sourcePath: String?,
        fileName: String?,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (sourcePath == null || fileName == null) {
            result.error("bad_args", "sourcePath and fileName are required", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // MediaStore.Downloads does not exist before Android 10. The Dart
            // side falls back to app storage and the FileProvider opener.
            result.success(null)
            return
        }
        try {
            File(sourcePath).inputStream().use { input ->
                copyIntoMediaStore(input, fileName, mimeType, result)
            }
        } catch (e: Exception) {
            result.error("publish_failed", e.message, null)
        }
    }

    /**
     * Copies a document the app can already read (for example one saved in a
     * cloud download folder) into local MediaStore, so Files/gallery can see
     * it.
     */
    private fun saveDocumentToMediaStore(
        uri: String?,
        fileName: String?,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        if (uri == null || fileName == null) {
            result.error("bad_args", "uri and fileName are required", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(null)
            return
        }
        try {
            contentResolver.openInputStream(Uri.parse(uri)).use { input ->
                if (input == null) throw IllegalStateException("The document cannot be read")
                copyIntoMediaStore(input, fileName, mimeType, result)
            }
        } catch (e: Exception) {
            result.error("publish_failed", e.message, null)
        }
    }

    private fun copyIntoMediaStore(
        input: InputStream,
        fileName: String,
        mimeType: String?,
        result: MethodChannel.Result,
    ) {
        val mime =
            mimeTypeForName(fileName)
                ?: mimeType?.takeIf { it.isNotBlank() }
                ?: "application/octet-stream"
        val (collection, relativePath) = mediaDestination(mime)
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri =
            contentResolver.insert(collection, values)
                ?: throw IllegalStateException("MediaStore refused the file")
        try {
            contentResolver.openOutputStream(uri, "w").use { output ->
                if (output == null) throw IllegalStateException("MediaStore is not writable")
                input.copyTo(output)
            }
            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            contentResolver.update(uri, done, null, null)
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
        result.success(
            mapOf(
                "uri" to uri.toString(),
                "name" to (displayName(uri) ?: fileName),
            ),
        )
    }

    private fun mediaDestination(mime: String): Pair<Uri, String> {
        return when {
            mime.startsWith("video/") ->
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to
                    "${Environment.DIRECTORY_MOVIES}/LynkShare"
            mime.startsWith("image/") ->
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to
                    "${Environment.DIRECTORY_PICTURES}/LynkShare"
            mime.startsWith("audio/") ->
                MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to
                    "${Environment.DIRECTORY_MUSIC}/LynkShare"
            else ->
                MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY) to
                    "${Environment.DIRECTORY_DOWNLOADS}/LynkShare"
        }
    }

    private fun displayName(uri: Uri): String? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun mimeTypeForName(name: String): String? {
        val dot = name.lastIndexOf('.')
        if (dot < 0 || dot == name.length - 1) return null
        return MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substring(dot + 1).lowercase())
    }

    private fun copyToTree(
        treeUri: String,
        sourcePath: String,
        fileName: String,
        mimeType: String?,
    ): Pair<Uri, String> {
        val tree = Uri.parse(treeUri)
        val parentId = DocumentsContract.getTreeDocumentId(tree)
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, parentId)
        // A second file with the same name would replace the first one in
        // folders whose provider does not rename it, so the name is made
        // unique against the children the folder already has.
        val uniqueName = uniqueChildName(tree, parentId, fileName)
        val document = DocumentsContract.createDocument(
            contentResolver,
            parent,
            mimeType ?: "application/octet-stream",
            uniqueName,
        ) ?: throw IllegalStateException("The folder refused the file")

        contentResolver.openOutputStream(document, "w").use { output ->
            if (output == null) throw IllegalStateException("The folder is not writable")
            File(sourcePath).inputStream().use { input -> input.copyTo(output) }
        }
        return document to uniqueName
    }

    /**
     * A name no child of [parentId] already uses.
     *
     * [desired] is returned unchanged when the folder has no such child and
     * also when its children cannot be listed: a failed lookup must not cost
     * the user the file. The counter goes before the extension, so
     * `report.pdf` becomes `report (1).pdf`, and the stem is shortened to keep
     * the 255-byte name limit.
     */
    private fun uniqueChildName(tree: Uri, parentId: String, desired: String): String {
        val taken = existingChildNames(tree, parentId) ?: return desired
        if (taken.none { it.equals(desired, ignoreCase = true) }) return desired

        val dot = desired.lastIndexOf('.')
        val hasExtension = dot > 0 && dot < desired.length - 1
        val stem = if (hasExtension) desired.substring(0, dot) else desired
        val extension = if (hasExtension) desired.substring(dot) else ""

        var index = 1
        while (true) {
            val tail = " ($index)$extension"
            val budget = MAX_NAME_BYTES - tail.toByteArray(Charsets.UTF_8).size
            val candidate = fitUtf8(stem, budget.coerceAtLeast(0)) + tail
            if (taken.none { it.equals(candidate, ignoreCase = true) }) return candidate
            index++
        }
    }

    /**
     * The display names of the children of [parentId], or null when the
     * provider cannot answer. Callers treat null as "do not rename".
     */
    private fun existingChildNames(tree: Uri, parentId: String): Set<String>? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parentId)
        return try {
            contentResolver.query(
                children,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                val column = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                if (column < 0) return null
                val names = mutableSetOf<String>()
                while (cursor.moveToNext()) {
                    val name = cursor.getString(column)
                    if (!name.isNullOrEmpty()) names.add(name)
                }
                names
            }
        } catch (_: Exception) {
            null
        }
    }

    /** The longest prefix of [value] that fits in [maxBytes] UTF-8 bytes. */
    private fun fitUtf8(value: String, maxBytes: Int): String {
        val result = StringBuilder()
        var used = 0
        var index = 0
        while (index < value.length) {
            val codePoint = value.codePointAt(index)
            val piece = String(Character.toChars(codePoint))
            val size = piece.toByteArray(Charsets.UTF_8).size
            if (used + size > maxBytes) break
            result.append(piece)
            used += size
            index += Character.charCount(codePoint)
        }
        return result.toString()
    }

    private fun openDocument(uri: String?, result: MethodChannel.Result) {
        if (uri == null) {
            result.error("bad_args", "uri is required", null)
            return
        }
        try {
            val parsed = Uri.parse(uri)
            val viewUri: Uri
            val mime: String
            if (parsed.scheme == "file") {
                val path = parsed.path ?: throw IllegalArgumentException("Bad file URI")
                val file = File(path)
                viewUri = FileProvider.getUriForFile(
                    this,
                    "$packageName.fileprovider",
                    file,
                )
                mime = mimeTypeForName(file.name) ?: "*/*"
            } else {
                viewUri = parsed
                mime =
                    contentResolver.getType(parsed)
                        ?: mimeTypeForName(parsed.lastPathSegment ?: "")
                        ?: "*/*"
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(viewUri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                clipData = ClipData.newRawUri(null, viewUri)
            }
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("open_failed", e.message, null)
        }
    }
}
