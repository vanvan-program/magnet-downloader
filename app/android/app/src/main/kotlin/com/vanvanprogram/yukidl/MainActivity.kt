package com.vanvanprogram.yukidl

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StrictMode
import android.provider.DocumentsContract
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import mobile.Mobile
import org.json.JSONObject

/**
 * Bridges Flutter to the shared Go core (gomobile AAR) and hosts the Android
 * specific bits: magnet:// intents, text sharing and the foreground service.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "com.vanvanprogram.yukidl/core"
    private val executor = Executors.newSingleThreadExecutor()
    private var sharedText: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Only consume the launch intent on a fresh start. When Android
        // recreates the activity (process death / returning from recents) the
        // original ACTION_SEND / ACTION_VIEW intent is delivered again, which
        // used to re-open the "add magnet" dialog for a link already added.
        if (savedInstanceState == null) {
            handleIntent(intent)
        }
        // Neutralize the launch intent so it cannot be re-consumed later.
        intent?.let { i ->
            i.action = Intent.ACTION_MAIN
            i.data = null
            i.removeExtra(Intent.EXTRA_TEXT)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                val data = intent.dataString
                if (data != null && data.startsWith("magnet:", ignoreCase = true)) {
                    sharedText = data
                }
            }
            Intent.ACTION_SEND -> {
                if (intent.type?.startsWith("text/") == true) {
                    intent.getStringExtra(Intent.EXTRA_TEXT)?.let { sharedText = it }
                }
            }
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val perm = android.Manifest.permission.POST_NOTIFICATIONS
            if (checkSelfPermission(perm) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(perm), 1001)
            }
        }
    }

    /** Whether the app may write to the public Download folder. */
    private fun hasStorageAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun storageInfo(): Map<String, Any> {
        val publicDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "YukiDL")
        val appDir = getExternalFilesDir(null)?.absolutePath ?: filesDir.absolutePath
        return mapOf(
            "publicDir" to publicDir.absolutePath,
            "appDir" to appDir,
            "granted" to hasStorageAccess(),
        )
    }

    private fun requestStorageAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:$packageName"),
                    )
                )
            } catch (_: Throwable) {
                try {
                    startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                } catch (_: Throwable) {}
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val perm = android.Manifest.permission.WRITE_EXTERNAL_STORAGE
            if (checkSelfPermission(perm) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(perm), 1002)
            }
        }
    }

    /**
     * Opens the system file manager at [path] (a folder under shared storage).
     *
     * Different ROMs/file managers accept different intents for a folder, so
     * several strategies are tried in order: the DocumentsUI document/tree URI
     * with directory MIME type (no grant flags — granting a foreign provider's
     * URI can throw SecurityException), the system picker opened at the folder,
     * and finally legacy file:// URIs with the FileUriExposure check relaxed.
     */
    private fun openFolder(path: String): Boolean {
        if (path.isEmpty()) return false
        var target = path
        if (!File(target).exists()) {
            // The folder is created on the first download; open its parent instead.
            val parent = File(target).parent
            if (parent != null && File(parent).exists()) target = parent
        }
        val attempts = mutableListOf<Intent>()
        val authority = "com.android.externalstorage.documents"
        val storageRoot = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        val normalized = File(target).absolutePath
        if (normalized.startsWith(storageRoot)) {
            val rel = normalized.substring(storageRoot.length).trim('/')
            if (rel.isNotEmpty()) {
                val docId = "primary:$rel"
                val docUri = DocumentsContract.buildDocumentUri(authority, docId)
                val treeUri = DocumentsContract.buildTreeDocumentUri(authority, docId)
                // 1. DocumentsUI ACTION_VIEW of a directory document.
                attempts.add(
                    Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                // 2. Same document URI without an explicit MIME type.
                attempts.add(
                    Intent(Intent.ACTION_VIEW).apply {
                        data = docUri
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                // 3. Tree URI (some file managers only understand this form).
                attempts.add(
                    Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(treeUri, DocumentsContract.Document.MIME_TYPE_DIR)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
                // 4. System file picker opened at the folder (works on every ROM).
                attempts.add(
                    Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(DocumentsContract.EXTRA_INITIAL_URI, docUri)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                )
            }
        }
        for (intent in attempts) {
            try {
                startActivity(intent)
                return true
            } catch (_: Throwable) {}
        }
        // 5. Legacy file:// URIs, used by many third-party file managers. Only
        // relax StrictMode temporarily if all safe DocumentsContract intents failed.
        val prevPolicy = StrictMode.getVmPolicy()
        try {
            StrictMode.setVmPolicy(StrictMode.VmPolicy.Builder().build())
            val fileUri = Uri.fromFile(File(target))
            for (mime in listOf("resource/folder", DocumentsContract.Document.MIME_TYPE_DIR, "*/*")) {
                try {
                    startActivity(
                        Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(fileUri, mime)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                    )
                    return true
                } catch (_: Throwable) {}
            }
        } finally {
            try {
                StrictMode.setVmPolicy(prevPolicy)
            } catch (_: Throwable) {}
        }
        return false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "call" -> {
                        val method = call.argument<String>("method") ?: ""
                        val args = call.argument<List<Any?>>("args") ?: emptyList()
                        executor.execute {
                            val res = try {
                                dispatch(method, args)
                            } catch (t: Throwable) {
                                errorJson("NATIVE_ERROR", t.message ?: t.javaClass.simpleName)
                            }
                            runOnUiThread { result.success(res) }
                        }
                    }
                    "startForeground" -> {
                        requestNotificationPermissionIfNeeded()
                        CoreService.start(this)
                        result.success(null)
                    }
                    "stopForeground" -> {
                        CoreService.stop(this)
                        result.success(null)
                    }
                    "updateForegroundNotification" -> {
                        val title = call.argument<String>("title") ?: getString(R.string.notification_title)
                        val text = call.argument<String>("text") ?: getString(R.string.notification_text)
                        CoreService.updateNotification(this, title, text)
                        result.success(null)
                    }
                    "consumeSharedText" -> {
                        val t = sharedText
                        sharedText = null
                        result.success(t)
                    }
                    "storageInfo" -> result.success(storageInfo())
                    "requestStorageAccess" -> {
                        requestStorageAccess()
                        result.success(null)
                    }
                    "openFolder" -> result.success(openFolder(call.argument<String>("path") ?: ""))
                    else -> result.notImplemented()
                }
            }
    }

    private fun dispatch(method: String, args: List<Any?>): String {
        fun str(i: Int): String = args.getOrNull(i) as? String ?: ""
        fun lng(i: Int): Long = (args.getOrNull(i) as? Number)?.toLong() ?: 0L
        return when (method) {
            "version" -> Mobile.version()
            "init" -> Mobile.init(str(0))
            "shutdown" -> Mobile.shutdown()
            "parseMagnet" -> Mobile.parseMagnet(str(0))
            "extractMagnet" -> Mobile.extractMagnet(str(0))
            "addMagnet" -> Mobile.addMagnet(str(0), str(1))
            "addTorrentFile" -> Mobile.addTorrentFile(str(0), str(1))
            "addTorrentPath" -> Mobile.addTorrentPath(str(0), str(1))
            "confirmTask" -> Mobile.confirmTask(lng(0), str(1))
            "updateSelection" -> Mobile.updateSelection(lng(0), str(1))
            "pauseTask" -> Mobile.pauseTask(lng(0))
            "resumeTask" -> Mobile.resumeTask(lng(0))
            "retryTask" -> Mobile.retryTask(lng(0))
            "removeTask" -> Mobile.removeTask(lng(0), args.getOrNull(1) as? Boolean ?: false)
            "listTasks" -> Mobile.listTasks()
            "pollEvents" -> Mobile.pollEvents()
            "getConfig" -> Mobile.getConfig()
            "updateConfig" -> Mobile.updateConfig(str(0))
            "defaultDownloadDir" -> Mobile.defaultDownloadDir()
            else -> errorJson("UNKNOWN_METHOD", method)
        }
    }

    private fun errorJson(code: String, message: String): String {
        val err = JSONObject()
        err.put("code", code)
        err.put("message", message)
        val root = JSONObject()
        root.put("ok", false)
        root.put("error", err)
        return root.toString()
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
