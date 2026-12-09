package com.adham.playlist_downloader_android

import android.Manifest
import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class ReleaseWorkflowInstrumentation : Instrumentation() {
    private val events = LinkedBlockingQueue<Map<String, Any?>>()
    private lateinit var activity: MainActivity
    private lateinit var channel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var mode: String? = null

    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        mode = arguments?.getString("mode")
    }

    override fun onStart() {
        super.onStart()
        try {
            val report = if (mode == "open_saved") {
                runOpenSavedProof()
            } else {
                runProof()
            }
            Log.i(TAG, "RELEASE_PROOF $report")
            finish(Activity.RESULT_OK, Bundle().apply { putString("proof", report) })
        } catch (error: Throwable) {
            val trace = Log.getStackTraceString(error)
            Log.e(TAG, "RELEASE_PROOF_FAILED $trace")
            finish(Activity.RESULT_CANCELED, Bundle().apply { putString("error", trace) })
        }
    }

    private fun runProof(): String {
        Log.i(TAG, "step launch")
        val launch = targetContext.packageManager.getLaunchIntentForPackage(targetContext.packageName)
            ?: error("The release app has no launcher activity.")
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        activity = startActivitySync(launch) as MainActivity

        Log.i(TAG, "step await engine")
        val engine = awaitFlutterEngine()
        val application = activity.application as DownloaderApplication
        runOnMainSync {
            channel = MethodChannel(
                engine.dartExecutor.binaryMessenger,
                METHOD_CHANNEL,
            )
            eventChannel = EventChannel(
                engine.dartExecutor.binaryMessenger,
                EVENT_CHANNEL,
            ).apply {
                setStreamHandler(object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        application.backend.setEventSink(eventSink())
                    }

                    override fun onCancel(arguments: Any?) {
                        application.backend.setEventSink(null)
                    }
                })
            }
            application.backend.setEventSink(eventSink())
        }
        Log.i(TAG, "step initialize")
        val versions = invokeWhenReady("initialize") as? Map<*, *> ?: error("Initialize returned no data.")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            runCatching {
                uiAutomation.grantRuntimePermission(
                    targetContext.packageName,
                    Manifest.permission.POST_NOTIFICATIONS,
                )
            }
        }

        val folder = invoke("savedFolder") as? Map<*, *> ?: error("Saved-folder lookup returned no data.")
        val folderUri = folder["uri"]?.toString() ?: error("The release test requires the already granted folder.")

        Log.i(TAG, "step preview user link")
        val userPlaylist = preview(USER_VIDEO_URL)
        val userVideos = userPlaylist["videos"] as? List<*> ?: error("The user preview has no video list.")
        check(userPlaylist["kind"] == "video")
        check(userVideos.size == 1)
        val userVideo = userVideos.single() as? Map<*, *> ?: error("The user preview has no video map.")
        check(userVideo["video_id"] == "IOSxN7e5FpA")

        Log.i(TAG, "step preview proof video")
        @Suppress("UNCHECKED_CAST")
        val proofPlaylist = preview(PROOF_VIDEO_URL) as Map<String, Any?>
        Log.i(TAG, "step download proof video")
        events.clear()
        val downloadEvents = mutableListOf<Map<String, Any?>>()
        invoke(
            "startDownload",
            mapOf(
                "playlist" to proofPlaylist,
                "format" to "mp4",
                "quality" to "360p",
                "skip_existing" to false,
            ),
            timeoutSeconds = 30,
        )
        val deadline = System.nanoTime() + TimeUnit.MINUTES.toNanos(6)
        while (true) {
            val remaining = deadline - System.nanoTime()
            check(remaining > 0) { "Timed out waiting for the release download to finish." }
            val event = nextEvent(remaining)
            downloadEvents.add(event)
            if (event["type"] == "engine_error") {
                error("Release backend error: ${event["message"]}")
            }
            if (event["type"] == "queue_done") break
        }

        val updates = downloadEvents.filter { it["type"] == "item_update" }
        Log.i(TAG, "step download finished with ${updates.size} item updates")
        val progressUpdates = updates.filter { it["phase"] == "Downloading" }
        check(progressUpdates.isNotEmpty()) { "The release progress callback never ran." }
        val finalItem = updates.lastOrNull() ?: error("The release download produced no item update.")
        check(finalItem["status"] == "completed") {
            "Release download ended as ${finalItem["status"]}: ${finalItem["message"]}"
        }
        val outputUri = Uri.parse(
            finalItem["output_uri"]?.toString() ?: error("The completed item has no output URI."),
        )
        check(outputUri.scheme == "content")
        check(outputUri.toString().startsWith(folderUri))

        val (bytes, sha256) = hashFile(outputUri)
        check(bytes > 10_000L)
        val media = inspectMedia(outputUri)
        val report = "versions=$versions userVideo=${userVideo["video_id"]} " +
            "progressEvents=${progressUpdates.size} bytes=$bytes sha256=$sha256 media=$media"
        check(targetContext.contentResolver.delete(outputUri, null, null) == 1)
        return report
    }

    private fun runOpenSavedProof(): String {
        Log.i(TAG, "step open saved launch")
        val launch = targetContext.packageManager.getLaunchIntentForPackage(targetContext.packageName)
            ?: error("The release app has no launcher activity.")
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        activity = startActivitySync(launch) as MainActivity

        val treeUri = Uri.parse("content://com.android.externalstorage.documents/tree/primary%3ADownload%2FG")
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri),
        )
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        var savedFile: Pair<Uri, String>? = null
        targetContext.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1) ?: continue
                if (name.contains("IOSxN7e5FpA") && name.endsWith(".mp4", ignoreCase = true)) {
                    val documentId = cursor.getString(0)
                    savedFile = DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId) to name
                    break
                }
            }
        }
        val (uri, name) = savedFile ?: error("The saved release video was not found.")
        val mime = targetContext.contentResolver.getType(uri) ?: "video/mp4"
        val probe = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val component = probe.resolveActivity(targetContext.packageManager)
            ?: error("No app on this phone can open the saved MP4.")
        val openFile = MainActivity::class.java
            .getDeclaredMethod("openFile", String::class.java)
            .apply { isAccessible = true }
        Log.i(TAG, "step open saved file")
        runOnMainSync { openFile.invoke(activity, uri.toString()) }
        Thread.sleep(750)
        return "opened=$component name=$name"
    }

    private fun awaitFlutterEngine(): FlutterEngine {
        val getter = FlutterActivity::class.java
            .getDeclaredMethod("getFlutterEngine")
            .apply { isAccessible = true }
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
        while (System.nanoTime() < deadline) {
            var engine: FlutterEngine? = null
            runOnMainSync { engine = getter.invoke(activity) as? FlutterEngine }
            if (engine != null) return engine!!
            Thread.sleep(100)
        }
        error("The release Flutter engine did not start.")
    }

    private fun invokeWhenReady(method: String): Any? {
        var lastFailure: AssertionError? = null
        repeat(80) {
            try {
                return invoke(method, timeoutSeconds = 10)
            } catch (error: AssertionError) {
                lastFailure = error
                check(error.message.orEmpty().contains("No implementation found")) {
                    throw error
                }
                Thread.sleep(250)
            }
        }
        throw lastFailure ?: error("The release method channel did not become ready.")
    }

    private fun invoke(
        method: String,
        arguments: Map<String, Any?>? = null,
        timeoutSeconds: Long = 60,
    ): Any? {
        val latch = java.util.concurrent.CountDownLatch(1)
        var value: Any? = null
        var failure: String? = null
        runOnMainSync {
            channel.invokeMethod(
                method,
                arguments,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        value = result
                        latch.countDown()
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        failure = "$code: $message"
                        latch.countDown()
                    }

                    override fun notImplemented() {
                        failure = "No implementation found for method $method"
                        latch.countDown()
                    }
                },
            )
        }
        check(latch.await(timeoutSeconds, TimeUnit.SECONDS)) { "Timed out calling $method." }
        failure?.let { throw AssertionError("$method failed: $it") }
        return value
    }

    private fun preview(value: String): Map<*, *> {
        invoke("preview", mapOf("value" to value), timeoutSeconds = 30)
        val deadline = System.nanoTime() + TimeUnit.MINUTES.toNanos(4)
        while (true) {
            val remaining = deadline - System.nanoTime()
            check(remaining > 0) { "Timed out waiting for the release preview." }
            val event = nextEvent(remaining)
            when (event["type"]) {
                "preview_error" -> error("Release preview failed: ${event["message"]}")
                "preview_done" -> {
                    val data = event["data"] as? Map<*, *> ?: error("Preview event has no data.")
                    return data["playlist"] as? Map<*, *> ?: error("Preview event has no playlist.")
                }
            }
        }
    }

    private fun nextEvent(timeoutNanos: Long): Map<String, Any?> =
        events.poll(timeoutNanos, TimeUnit.NANOSECONDS)
            ?: error("Timed out waiting for a release backend event.")

    private fun eventSink(): EventChannel.EventSink = object : EventChannel.EventSink {
        override fun success(event: Any?) {
            if (event is Map<*, *>) {
                events.offer(event.entries.associate { (key, value) -> key.toString() to value })
            }
        }

        override fun error(code: String, message: String?, details: Any?) {
            val text = message ?: code
            events.offer(mapOf("type" to "engine_error", "message" to text))
        }

        override fun endOfStream() = Unit
    }

    private fun hashFile(uri: Uri): Pair<Long, String> {
        val digest = MessageDigest.getInstance("SHA-256")
        val input = targetContext.contentResolver.openInputStream(uri)
            ?: error("Could not open the release output.")
        var total = 0L
        input.use { stream ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            while (true) {
                val count = stream.read(buffer)
                if (count < 0) break
                total += count
                digest.update(buffer, 0, count)
            }
        }
        return total to digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun inspectMedia(uri: Uri): String {
        val descriptor = targetContext.contentResolver.openFileDescriptor(uri, "r")
            ?: error("Could not open the release media for inspection.")
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(descriptor.fileDescriptor)
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
            val width = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 0
            val height = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 0
            check(duration > 0L && width > 0 && height > 0)
            val frame = retriever.getFrameAtTime(duration / 2 * 1_000)
            check(frame != null) { "The release MP4 did not produce a decoded video frame." }
            return "duration=$duration width=$width height=$height"
        } finally {
            retriever.release()
            descriptor.close()
        }
    }

    companion object {
        private const val TAG = "ReleaseWorkflow"
        private const val METHOD_CHANNEL = "com.adham.playlist_downloader/backend"
        private const val EVENT_CHANNEL = "com.adham.playlist_downloader/events"
        private const val USER_VIDEO_URL = "https://youtu.be/IOSxN7e5FpA?si=0QzD_xSJ-XUsBI8A"
        private const val PROOF_VIDEO_URL = "l5OZu-IrXpw"
    }
}
