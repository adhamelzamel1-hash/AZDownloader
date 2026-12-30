package com.adham.playlist_downloader_android

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var storage: StorageAccess
    private var pendingFolderResult: MethodChannel.Result? = null
    private var channel: MethodChannel? = null
    private var pendingShare: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        storage = StorageAccess(applicationContext)
        if (savedInstanceState == null) captureShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureShare(intent)
    }

    private fun captureShare(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND) return
        val text = intent?.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        if (text.isEmpty()) return
        pendingShare = text
        runOnUiThread { channel?.invokeMethod("sharedLink", null) }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != FOLDER_REQUEST) return
        val callback = pendingFolderResult
        pendingFolderResult = null
        if (resultCode == Activity.RESULT_OK && data?.data != null) {
            val uri = data.data!!
            val flags = data.flags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            runCatching {
                contentResolver.takePersistableUriPermission(uri, flags)
                storage.rememberFolder(uri)
            }.onSuccess {
                callback?.success(mapOf("uri" to uri.toString(), "label" to storage.savedFolder()["label"]))
            }.onFailure { error ->
                callback?.error("folder_error", error.message ?: "Could not keep access to that folder.", null)
            }
        } else {
            callback?.error("cancelled", "Folder selection was cancelled.", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val backend = (application as DownloaderApplication).backend
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    backend.setEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    backend.setEventSink(null)
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .also { channel = it }
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "initialize" -> result.success(backend.initialize())
                        "consumeSharedLink" -> {
                            val text = pendingShare
                            pendingShare = null
                            result.success(text)
                        }
                        "snapshot" -> result.success(backend.snapshot())
                        "debugDownloadProof" -> {
                            if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) {
                                result.error("unavailable", "Backend proof is only available in debug builds.", null)
                            } else {
                                val url = call.argument<String>("url").orEmpty()
                                backend.debugDownloadProof(url) { data, error ->
                                    runOnUiThread {
                                        if (error != null) {
                                            result.error("proof_error", error.message ?: "Backend proof failed.", null)
                                        } else {
                                            result.success(data)
                                        }
                                    }
                                }
                            }
                        }
                        "preview" -> {
                            backend.preview(call.argument<String>("value").orEmpty())
                            result.success(null)
                        }
                        "startDownload" -> {
                            requestNotificationPermissionIfNeeded()
                            @Suppress("UNCHECKED_CAST")
                            val arguments = call.arguments as? Map<String, Any?> ?: emptyMap()
                            backend.startDownload(arguments)
                            result.success(null)
                        }
                        "startDownloadUrl" -> {
                            requestNotificationPermissionIfNeeded()
                            @Suppress("UNCHECKED_CAST")
                            val arguments = call.arguments as? Map<String, Any?> ?: emptyMap()
                            backend.startDownloadFromUrl(arguments)
                            result.success(null)
                        }
                        "cancel" -> {
                            backend.cancel()
                            result.success(null)
                        }
                        "removeItem" -> {
                            val index = call.argument<Int>("index") ?: -1
                            result.success(backend.removeItem(index))
                        }
                        "setWifiOnly" -> {
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            result.success(backend.setWifiOnly(enabled))
                        }
                        "retryFailed" -> {
                            backend.retryFailed()
                            result.success(null)
                        }
                        "chooseFolder" -> chooseFolder(result)
                        "savedFolder" -> result.success(storage.savedFolder())
                        "openFolder" -> {
                            openFolder()
                            result.success(null)
                        }
                        "openFile" -> {
                            openFile(call.argument<String>("uri").orEmpty())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("backend_error", error.message ?: "The download backend could not complete that action.", null)
                }
            }
    }

    private fun chooseFolder(result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("busy", "A folder picker is already open.", null)
            return
        }
        pendingFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        val saved = storage.savedFolder()["uri"]
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && saved != null) {
            intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(saved))
        }
        runCatching { startActivityForResult(intent, FOLDER_REQUEST) }.onFailure { error ->
            pendingFolderResult = null
            result.error("folder_error", error.message ?: "Could not open the folder picker.", null)
        }
    }

    private fun openFolder() {
        val folder = storage.savedFolder()["uri"] ?: throw IllegalStateException("Choose a download folder first.")
        val uri = Uri.parse(folder)
        val direct = storage.openFolderIntent(uri)
        val fallback = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, uri)
            }
        }
        try {
            startActivity(direct)
        } catch (error: Exception) {
            runCatching { startActivity(fallback) }.onFailure {
                throw IllegalStateException("No app on this phone can open that folder.")
            }
        }
    }

    private fun openFile(value: String) {
        if (value.isBlank()) throw IllegalStateException("This download has no file to open.")
        val uri = Uri.parse(value)
        val mime = contentResolver.getType(uri)
            ?: if (uri.toString().endsWith(".mp3", ignoreCase = true)) "audio/mpeg" else "video/mp4"
        try {
            startActivity(storage.openFileIntent(uri, mime))
        } catch (error: Exception) {
            throw IllegalStateException("No app on this phone can open this file.", error)
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4100)
        }
    }

    companion object {
        private const val METHOD_CHANNEL = "com.adham.playlist_downloader/backend"
        private const val EVENT_CHANNEL = "com.adham.playlist_downloader/events"
        private const val FOLDER_REQUEST = 4201
    }
}
