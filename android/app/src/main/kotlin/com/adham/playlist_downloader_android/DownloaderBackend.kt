package com.adham.playlist_downloader_android

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.arthenica.ffmpegkit.FFmpegKit
import com.arthenica.ffmpegkit.ReturnCode
import com.chaquo.python.PyObject
import io.flutter.plugin.common.EventChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

private const val KEY_WIFI_ONLY = "wifi_only"
private const val AUTO_REMOVE_DELAY_MS = 2000L
private const val WIFI_WAIT_PHASE = "Waiting for Wi-Fi"
private const val WIFI_WAIT_MESSAGE = "Wi-Fi only is on. It continues by itself when Wi-Fi is back."
private const val WIFI_WAIT_POLL_MS = 2000L
private const val RETRY_SLICE_MS = 200L
private const val IDLE_POLL_MS = 500L


private fun retryDelayMs(attempts: Int): Long = when (attempts) {
    0, 1 -> 2_000L
    2 -> 4_000L
    3 -> 8_000L
    4 -> 15_000L
    else -> 30_000L
}

private fun retryPhase(delayMs: Long, failedAttempts: Int): String =
    "Retrying in ${delayMs / 1000}s (try ${failedAttempts + 1})"

interface ProgressEmitter {
    fun emit(stage: String, progress: Double, speed: Double, eta: Int, phase: String)
}

class DownloaderBackend(context: Context) {
    private val appContext = context.applicationContext
    private val storage = StorageAccess(appContext)
    private val executor = Executors.newSingleThreadExecutor()
    private val previewExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var pythonModule: PyObject
    private val qjsPath = "${appContext.applicationInfo.nativeLibraryDir}/libqjs.so"

    private val stateLock = Any()
    private val connectivity = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val settings = appContext.getSharedPreferences("downloader_settings", Context.MODE_PRIVATE)
    @Volatile private var wifiOnly = settings.getBoolean(KEY_WIFI_ONLY, false)
    private val removedItems: MutableSet<Int> = Collections.newSetFromMap(ConcurrentHashMap())
    private val running = AtomicBoolean(false)
    private val previewing = AtomicBoolean(false)
    private val cancelRequested = AtomicBoolean(false)
    private val ffmpegSessionId = AtomicLong(0)
    private val activeBatches = AtomicInteger(0)
    private var nextItemIndex = 1
    private var activeFormat = "mp4"
    private var activeQuality = "Best available"
    private var activeFolderUri: Uri? = null
    private var activeSkipExisting = true
    private var playlist: Playlist? = null
    private var items: List<Item> = emptyList()
    private var eventSink: EventChannel.EventSink? = null
    private var serviceListener: ((String, Map<String, Any?>) -> Unit)? = null

    fun setEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
    }

    fun setServiceListener(listener: ((String, Map<String, Any?>) -> Unit)?) {
        serviceListener = listener
    }

    fun initialize(): Map<String, Any?> {
        pythonModule = com.chaquo.python.Python.getInstance().getModule("downloader_backend")
        val version = JSONObject(pythonModule.callAttr("runtime_version").toString())
        return mapOf(
            "ready" to true,
            "python" to version.optString("python"),
            "yt_dlp" to version.optString("yt_dlp"),
            "ffmpeg" to "8.1.9",
            "quickjs" to true,
        )
    }

    fun snapshot(): Map<String, Any?> = synchronized(stateLock) {
        mapOf(
            "running" to running.get(),
            "previewing" to previewing.get(),
            "playlist" to playlist?.toMap(),
            "items" to items.map { it.toMap() },
            "wifi_only" to wifiOnly,
        )
    }

    fun setWifiOnly(enabled: Boolean): Map<String, Any?> {
        wifiOnly = enabled
        settings.edit().putBoolean(KEY_WIFI_ONLY, enabled).apply()
        return mapOf("wifi_only" to enabled)
    }

    private fun isUnmetered(): Boolean {
        val network = connectivity.activeNetwork ?: return false
        val capabilities = connectivity.getNetworkCapabilities(network) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    private fun wifiBlocked(): Boolean = wifiOnly && !isUnmetered()

    fun preview(value: String) {
        if (previewing.get()) throw IllegalStateException("Please wait for the current preview to finish.")
        if (!::pythonModule.isInitialized) initialize()
        previewing.set(true)
        emit("preview_started", emptyMap())
        previewExecutor.execute {
            try {
                val json = pythonModule.callAttr("preview", value, qjsPath).toString()
                val parsed = JSONObject(json)
                val result = playlistFromJson(parsed)
                synchronized(stateLock) { playlist = result }
                emit("preview_done", mapOf("playlist" to result.toMap()))
            } catch (error: Exception) {
                emit("preview_error", mapOf("message" to friendlyError(error)))
            } finally {
                previewing.set(false)
            }
        }
    }

    fun startDownload(arguments: Map<String, Any?>) {
        val rawPlaylist = arguments["playlist"] as? Map<*, *>
            ?: throw IllegalArgumentException("Preview a video or playlist before downloading.")
        val selected = playlistFromMap(rawPlaylist)
        if (selected.videos.isEmpty()) throw IllegalArgumentException("This preview contains no videos.")
        val requestedFormat = arguments["format"]?.toString() ?: "mp4"
        val requestedQuality = arguments["quality"]?.toString() ?: "Best available"
        val requestedSkipExisting = arguments["skip_existing"] as? Boolean ?: true
        if (requestedFormat !in setOf("mp4", "mp3")) {
            throw IllegalArgumentException("Choose MP4 video or MP3 audio.")
        }
        if (!::pythonModule.isInitialized) initialize()

        val batch: List<QueuedItem>
        val displayItems: List<Map<String, Any?>>
        val addedToRunningQueue: Boolean
        synchronized(stateLock) {
            addedToRunningQueue = running.get()
            if (addedToRunningQueue) {
                val folderUri = activeFolderUri
                    ?: throw IllegalStateException("Choose a folder for your downloads.")
                if (!storage.hasPermission(folderUri)) {
                    throw IllegalStateException("Folder access expired. Choose the folder again.")
                }
                selected.skipExisting = activeSkipExisting
                val startIndex = nextItemIndex
                nextItemIndex += selected.videos.size
                val newItems = selected.videos.mapIndexed { index, video ->
                    Item(startIndex + index, video)
                }
                items = items + newItems
                activeBatches.incrementAndGet()
                batch = newItems.mapIndexed { index, item ->
                    QueuedItem(
                        item,
                        selected,
                        index + 1,
                        activeFormat,
                        activeQuality,
                        folderUri,
                    )
                }
            } else {
                val folder = storage.savedFolder()
                val folderUriString = folder["uri"]
                    ?: throw IllegalStateException("Choose a folder for your downloads.")
                val folderUri = Uri.parse(folderUriString)
                if (!storage.hasPermission(folderUri)) {
                    throw IllegalStateException("Folder access expired. Choose the folder again.")
                }
                selected.skipExisting = requestedSkipExisting
                selected.lastFormat = requestedFormat
                selected.lastQuality = requestedQuality
                playlist = selected
                removedItems.clear()
                items = selected.videos.mapIndexed { index, video -> Item(index + 1, video) }
                nextItemIndex = items.size + 1
                cancelRequested.set(false)
                activeFormat = requestedFormat
                activeQuality = requestedQuality
                activeFolderUri = folderUri
                activeSkipExisting = requestedSkipExisting
                activeBatches.set(1)
                running.set(true)
                batch = items.mapIndexed { index, item ->
                    QueuedItem(
                        item,
                        selected,
                        index + 1,
                        requestedFormat,
                        requestedQuality,
                        folderUri,
                    )
                }
            }
            displayItems = items.map { it.toMap() }
        }

        if (addedToRunningQueue) {
            emit(
                "items_added",
                mapOf("items" to displayItems, "total" to displayItems.size),
            )
        } else {
            DownloadService.start(appContext)
            emit("queue_started", mapOf("items" to displayItems))
        }
        executor.execute { runBatch(batch) }
    }

    fun startDownloadFromUrl(arguments: Map<String, Any?>) {
        val requestedFormat = arguments["format"]?.toString() ?: "mp4"
        val requestedQuality = arguments["quality"]?.toString() ?: "Best available"
        val requestedSkipExisting = arguments["skip_existing"] as? Boolean ?: true
        if (requestedFormat !in setOf("mp4", "mp3")) {
            throw IllegalArgumentException("Choose MP4 video or MP3 audio.")
        }
        val rawUrl = arguments["url"]?.toString().orEmpty()
        if (!::pythonModule.isInitialized) initialize()
        val normalized = try {
            JSONObject(pythonModule.callAttr("normalize", rawUrl).toString())
        } catch (error: Exception) {
            throw IllegalArgumentException(friendlyError(error).removePrefix("ValueError: "))
        }
        val url = normalized.optString("url")
        if (url.isBlank()) throw IllegalArgumentException("Paste a YouTube or TikTok link.")

        val folderUri: Uri
        val source: Playlist
        val placeholder: Item
        val displayItems: List<Map<String, Any?>>
        val addedToRunningQueue: Boolean
        synchronized(stateLock) {
            addedToRunningQueue = running.get()
            if (addedToRunningQueue) {
                folderUri = activeFolderUri
                    ?: throw IllegalStateException("Choose a folder for your downloads.")
                if (!storage.hasPermission(folderUri)) {
                    throw IllegalStateException("Folder access expired. Choose the folder again.")
                }
            } else {
                val folder = storage.savedFolder()
                val folderUriString = folder["uri"]
                    ?: throw IllegalStateException("Choose a folder for your downloads.")
                folderUri = Uri.parse(folderUriString)
                if (!storage.hasPermission(folderUri)) {
                    throw IllegalStateException("Folder access expired. Choose the folder again.")
                }
                removedItems.clear()
                cancelRequested.set(false)
                playlist = null
                items = emptyList()
                nextItemIndex = 1
                activeFormat = requestedFormat
                activeQuality = requestedQuality
                activeFolderUri = folderUri
                activeSkipExisting = requestedSkipExisting
                activeBatches.set(1)
                running.set(true)
            }
            val format = if (addedToRunningQueue) activeFormat else requestedFormat
            val quality = if (addedToRunningQueue) activeQuality else requestedQuality
            val skipExisting = if (addedToRunningQueue) activeSkipExisting else requestedSkipExisting
            source = Playlist("", "YouTube", "", emptyList(), "video", 0).apply {
                this.skipExisting = skipExisting
                lastFormat = format
                lastQuality = quality
            }
            placeholder = Item(
                nextItemIndex,
                Video("", "Reading link…", url, 0),
                status = Item.Status.ACTIVE,
                phase = "Reading link…",
            )
            nextItemIndex += 1
            items = items + placeholder
            displayItems = items.map { it.toMap() }
        }

        if (addedToRunningQueue) {
            emit(
                "items_added",
                mapOf("items" to displayItems, "total" to displayItems.size),
            )
        } else {
            DownloadService.start(appContext)
            emit("queue_started", mapOf("items" to displayItems))
        }
        executor.execute { runUrlBatch(placeholder, url, source, folderUri) }
    }

    fun cancel() {
        if (!running.get()) return
        cancelRequested.set(true)
        val sessionId = ffmpegSessionId.get()
        if (sessionId != 0L) FFmpegKit.cancel(sessionId)
        emit("cancel_requested", emptyMap())
    }

    fun removeItem(index: Int): Map<String, Any?> {
        val remaining: List<Map<String, Any?>>
        val wasActive: Boolean
        synchronized(stateLock) {
            val item = items.firstOrNull { it.index == index } ?: return emptyMap()
            wasActive = item.status == Item.Status.ACTIVE
            items = items.filter { it.index != index }
            removedItems.add(index)
            remaining = items.map { it.toMap() }
        }
        if (wasActive) {
            val sessionId = ffmpegSessionId.get()
            if (sessionId != 0L) FFmpegKit.cancel(sessionId)
        }
        emit("item_removed", mapOf("index" to index, "items" to remaining))
        return mapOf("removed" to true)
    }

    fun retryFailed() {
        val batch: List<QueuedItem>
        synchronized(stateLock) {
            if (running.get()) throw IllegalStateException("A download is already running.")
            val failed = items.filter { it.status == Item.Status.FAILED }
            if (failed.isEmpty()) throw IllegalStateException("There are no failed videos to retry.")
            val current = playlist ?: throw IllegalStateException("Preview a video or playlist first.")
            val folder = storage.savedFolder()
            val folderUriString = folder["uri"]
                ?: throw IllegalStateException("Choose a folder for your downloads.")
            val folderUri = Uri.parse(folderUriString)
            if (!storage.hasPermission(folderUri)) {
                throw IllegalStateException("Folder access expired. Choose the folder again.")
            }
            val retryItems = failed.map { item ->
                item.copy(
                    status = Item.Status.PENDING,
                    progress = 0.0,
                    speed = 0.0,
                    eta = 0,
                    phase = "Waiting",
                    message = "",
                    outputUri = "",
                )
            }
            items = items.map { old ->
                retryItems.firstOrNull { it.index == old.index } ?: old
            }
            activeFormat = current.lastFormat
            activeQuality = current.lastQuality
            activeFolderUri = folderUri
            activeSkipExisting = current.skipExisting
            cancelRequested.set(false)
            activeBatches.set(1)
            running.set(true)
            batch = retryItems.map {
                QueuedItem(it, current, it.index, activeFormat, activeQuality, folderUri)
            }
            DownloadService.start(appContext)
            emit("retry_started", mapOf("items" to retryItems.map { it.toMap() }))
        }
        executor.execute { runBatch(batch) }
    }

    fun debugDownloadProof(
        url: String,
        callback: (Map<String, Any?>?, Exception?) -> Unit,
    ) {
        executor.execute {
            try {
                if (!::pythonModule.isInitialized) initialize()
                val root = File(appContext.cacheDir, "backend_proof").apply {
                    deleteRecursively()
                    mkdirs()
                }
                val mp4Dir = File(root, "mp4_source").apply { mkdirs() }
                val mp3Dir = File(root, "mp3_source").apply { mkdirs() }
                val item = Item(0, Video(url, "Backend proof", url, 0))
                val emitter = object : ProgressEmitter {
                    override fun emit(
                        stage: String,
                        progress: Double,
                        speed: Double,
                        eta: Int,
                        phase: String,
                    ) = Unit
                }
                val mp4Files = downloadFiles(url, mp4Dir, "mp4", "360p", emitter)
                val mp4Output = File(root, "proof.mp4")
                processMedia(mp4Files, mp4Output, "mp4", "360p", item)
                val proofVideo = mp4Files.first()
                val proofAudio = mp4Files.firstOrNull {
                    it != proofVideo && it.extension.lowercase() in setOf("m4a", "mp3", "ogg", "opus", "webm")
                }
                val transcodeArgs = mutableListOf("-hide_banner", "-y", "-i", proofVideo.absolutePath)
                if (proofAudio != null) {
                    transcodeArgs.addAll(listOf("-i", proofAudio.absolutePath, "-map", "0:v:0", "-map", "1:a:0"))
                } else {
                    transcodeArgs.addAll(listOf("-map", "0:v:0", "-map", "0:a?"))
                }
                val transcodedOutput = File(root, "proof_transcoded.mp4")
                transcodeArgs.addAll(
                    listOf(
                        "-c:v", "libopenh264", "-b:v", "1200k",
                        "-c:a", "aac", "-b:a", "128k",
                        "-movflags", "+faststart", transcodedOutput.absolutePath,
                    ),
                )
                executeFfmpeg(transcodeArgs.toTypedArray(), item, "Encoding proof")
                if (!transcodedOutput.isFile || transcodedOutput.length() == 0L) {
                    throw IllegalStateException("The backend proof did not create a transcoded MP4.")
                }
                val mp3Files = downloadFiles(url, mp3Dir, "mp3", "128 kbps", emitter)
                val mp3Output = File(root, "proof.mp3")
                processMedia(mp3Files, mp3Output, "mp3", "128 kbps", item)
                if (!mp4Output.isFile || !mp3Output.isFile) {
                    throw IllegalStateException("The backend proof did not create both output files.")
                }
                ffmpegSessionId.set(0)
                callback(
                    mapOf(
                        "ready" to true,
                        "mp4_path" to mp4Output.absolutePath,
                        "mp3_path" to mp3Output.absolutePath,
                        "mp4_bytes" to mp4Output.length(),
                        "transcoded_mp4_path" to transcodedOutput.absolutePath,
                        "transcoded_mp4_bytes" to transcodedOutput.length(),
                        "mp3_bytes" to mp3Output.length(),
                    ),
                    null,
                )
            } catch (error: Exception) {
                callback(null, error)
            }
        }
    }

    private inner class ItemCancel(private val itemIndex: Int) {
        fun get(): Boolean =
            cancelRequested.get() || removedItems.contains(itemIndex) || wifiBlocked()
    }

    private fun downloadFiles(
        url: String,
        directory: File,
        format: String,
        quality: String,
        emitter: ProgressEmitter,
        cancel: Any = cancelRequested,
    ): List<File> {
        val result = pythonModule.callAttr(
            "download",
            url,
            directory.absolutePath,
            format,
            quality,
            qjsPath,
            cancel,
            emitter,
        ).toString()
        val filesJson = JSONObject(result).getJSONArray("files")
        return (0 until filesJson.length()).map { File(filesJson.getString(it)) }
    }

    private fun runBatch(batch: List<QueuedItem>) {
        val workRoot = File(
            appContext.cacheDir,
            "download_work/batch_${System.currentTimeMillis()}_${Thread.currentThread().id}",
        ).apply {
            deleteRecursively()
            mkdirs()
        }
        try {
            processEntries(batch, workRoot)
        } catch (error: Exception) {
            cancelRequested.set(true)
            emit("engine_error", mapOf("message" to friendlyError(error)))
        } finally {
            workRoot.deleteRecursively()
            finishBatch()
        }
    }

    private fun runUrlBatch(placeholder: Item, url: String, source: Playlist, folderUri: Uri) {
        val workRoot = File(
            appContext.cacheDir,
            "download_work/batch_${System.currentTimeMillis()}_${Thread.currentThread().id}",
        ).apply {
            deleteRecursively()
            mkdirs()
        }
        try {
            val resolved = resolveUrl(placeholder, url, source) ?: return
            val entries: List<QueuedItem>
            synchronized(stateLock) {
                if (cancelRequested.get() || removedItems.contains(placeholder.index)) return
                val startIndex = placeholder.index
                val fresh = resolved.videos.mapIndexed { offset, video ->
                    Item(startIndex + offset, video)
                }
                items = items.flatMap { item ->
                    if (item.index == startIndex) fresh else listOf(item)
                }
                nextItemIndex = maxOf(nextItemIndex, startIndex + fresh.size)
                playlist = resolved
                entries = fresh.mapIndexed { offset, item ->
                    QueuedItem(item, resolved, offset + 1, source.lastFormat, source.lastQuality, folderUri)
                }
            }
            val snapshot = synchronized(stateLock) { items.map { it.toMap() } }
            emit("items_added", mapOf("items" to snapshot, "total" to snapshot.size))
            processEntries(entries, workRoot)
        } catch (error: Exception) {
            if (!cancelRequested.get() && !removedItems.contains(placeholder.index)) {
                cancelRequested.set(true)
                emit("engine_error", mapOf("message" to friendlyError(error)))
            }
        } finally {
            workRoot.deleteRecursively()
            finishBatch()
        }
    }

    private fun resolveUrl(placeholder: Item, url: String, source: Playlist): Playlist? {
        var attempts = 0
        while (true) {
            if (cancelRequested.get()) {
                markCancelled(placeholder)
                return null
            }
            if (removedItems.contains(placeholder.index)) return null
            if (wifiBlocked()) {
                markWaitingForWifi(placeholder)
                sleepInterruptible(WIFI_WAIT_POLL_MS)
                continue
            }
            try {
                val json = pythonModule.callAttr("preview", url, qjsPath).toString()
                val parsed = playlistFromJson(JSONObject(json))
                parsed.skipExisting = source.skipExisting
                parsed.lastFormat = source.lastFormat
                parsed.lastQuality = source.lastQuality
                return parsed
            } catch (error: Exception) {
                if (removedItems.contains(placeholder.index)) return null
                if (cancelRequested.get()) {
                    markCancelled(placeholder)
                    return null
                }
                if (wifiBlocked()) {
                    markWaitingForWifi(placeholder)
                    sleepInterruptible(WIFI_WAIT_POLL_MS)
                    continue
                }
                attempts += 1
                val delay = retryDelayMs(attempts)
                placeholder.status = Item.Status.ACTIVE
                placeholder.progress = 0.0
                placeholder.speed = 0.0
                placeholder.eta = 0
                placeholder.phase = retryPhase(delay, attempts)
                placeholder.message = friendlyError(error)
                replaceItem(placeholder)
                emit("item_update", placeholder.toMap())
                sleepInterruptible(delay) {
                    cancelRequested.get() || removedItems.contains(placeholder.index)
                }
            }
        }
    }

    private class Worker(val entry: QueuedItem) {
        var attempts = 0
        var nextAttemptAt = 0L
        var done = false
        var waitingForWifi = false
    }

    private fun processEntries(entries: List<QueuedItem>, workRoot: File) {
        val workers = entries.map { Worker(it) }.toMutableList()
        while (true) {
            if (cancelRequested.get()) {
                for (worker in workers) {
                    if (!worker.done && !removedItems.contains(worker.entry.item.index)) {
                        worker.done = true
                        markCancelled(worker.entry.item)
                    }
                }
                return
            }
            workers.removeAll { it.done || removedItems.contains(it.entry.item.index) }
            if (workers.isEmpty()) return
            val now = System.currentTimeMillis()
            val ready = workers.firstOrNull { it.nextAttemptAt <= now }
            if (ready == null) {
                val earliest = workers.minOf { it.nextAttemptAt }
                sleepInterruptible((earliest - now).coerceIn(1L, IDLE_POLL_MS))
                continue
            }
            attemptItem(ready, workRoot)
        }
    }

    private fun sleepInterruptible(
        millis: Long,
        stop: () -> Boolean = { cancelRequested.get() },
    ): Boolean {
        val deadline = System.currentTimeMillis() + millis
        while (true) {
            if (stop()) return true
            val left = deadline - System.currentTimeMillis()
            if (left <= 0) return false
            try {
                Thread.sleep(minOf(left, RETRY_SLICE_MS))
            } catch (error: InterruptedException) {
                Thread.currentThread().interrupt()
                return true
            }
        }
    }

    private fun markWaitingForWifi(item: Item) {
        val changed = item.status != Item.Status.ACTIVE ||
            item.phase != WIFI_WAIT_PHASE ||
            item.message != WIFI_WAIT_MESSAGE
        item.status = Item.Status.ACTIVE
        item.progress = 0.0
        item.speed = 0.0
        item.eta = 0
        item.phase = WIFI_WAIT_PHASE
        item.message = WIFI_WAIT_MESSAGE
        if (changed) {
            replaceItem(item)
            emit("item_update", item.toMap())
        }
    }

    private fun finishBatch() {
        synchronized(stateLock) {
            if (activeBatches.decrementAndGet() > 0) return
            ffmpegSessionId.set(0)
            cancelRequested.set(false)
            running.set(false)
            emit("queue_done", countStatuses())
        }
    }

    private fun markCancelled(item: Item) {
        if (removedItems.contains(item.index)) return
        item.status = Item.Status.CANCELLED
        item.phase = "Cancelled"
        replaceItem(item)
        emit("item_update", item.toMap())
    }

    private fun scheduleAutoRemove(item: Item) {
        if (removedItems.contains(item.index)) return
        if (item.status != Item.Status.COMPLETED && item.status != Item.Status.SKIPPED) return
        mainHandler.postDelayed({ removeFinished(item.index) }, AUTO_REMOVE_DELAY_MS)
    }

    private fun removeFinished(index: Int) {
        val remaining: List<Map<String, Any?>>
        synchronized(stateLock) {
            val item = items.firstOrNull { it.index == index } ?: return
            if (item.status != Item.Status.COMPLETED && item.status != Item.Status.SKIPPED) return
            items = items.filter { it.index != index }
            remaining = items.map { it.toMap() }
        }
        emit("item_removed", mapOf("index" to index, "items" to remaining))
    }

    private fun replaceItem(item: Item) {
        synchronized(stateLock) {
            items = items.map { if (it.index == item.index) item else it }
        }
    }

    private fun attemptItem(worker: Worker, workRoot: File) {
        val entry = worker.entry
        val item = entry.item
        val selected = entry.source
        val format = entry.format
        val quality = entry.quality
        val folderUri = entry.folderUri
        val filename = outputFilename(selected, item, entry.fileIndex, format)
        if (worker.done || removedItems.contains(item.index)) {
            worker.done = true
            return
        }
        if (wifiBlocked()) {
            worker.waitingForWifi = true
            worker.nextAttemptAt = System.currentTimeMillis() + WIFI_WAIT_POLL_MS
            markWaitingForWifi(item)
            return
        }
        if (worker.waitingForWifi) {
            worker.waitingForWifi = false
            worker.attempts = 0
        }
        var itemDir: File? = null
        try {
            val existing = storage.fileExists(folderUri, filename)
            if (existing != null && existing.size > 0 && selected.skipExisting) {
                item.status = Item.Status.SKIPPED
                item.progress = 100.0
                item.speed = 0.0
                item.eta = 0
                item.phase = "Already exists"
                item.message = ""
                item.outputUri = existing.uri.toString()
                finishItem(worker, item)
                return
            }

            val directory = File(workRoot, "item_${item.index}_${System.currentTimeMillis()}").apply { mkdirs() }
            itemDir = directory
            item.status = Item.Status.ACTIVE
            item.progress = 0.0
            item.speed = 0.0
            item.eta = 0
            item.phase = "Preparing"
            item.message = ""
            emit("item_update", item.toMap())

            val emitter = object : ProgressEmitter {
                override fun emit(
                    stage: String,
                    progress: Double,
                    speed: Double,
                    eta: Int,
                    phase: String,
                ) {
                    if (cancelRequested.get() || removedItems.contains(item.index) || wifiBlocked()) return
                    item.progress = progress
                    item.speed = speed
                    item.eta = eta
                    item.phase = phase
                    emit("item_update", item.toMap())
                }
            }

            val files = downloadFiles(item.video.url, directory, format, quality, emitter, ItemCancel(item.index))
            if (cancelRequested.get()) throw InterruptedException("Cancelled")
            item.phase = if (format == "mp3") "Converting to MP3" else "Merging MP4"
            item.progress = 80.0
            emit("item_update", item.toMap())
            val localOutput = File(directory, filename)
            processMedia(files, localOutput, format, quality, item)
            if (cancelRequested.get()) throw InterruptedException("Cancelled")
            if (!localOutput.isFile || localOutput.length() == 0L) {
                throw IllegalStateException("Media processing did not create an output file.")
            }
            item.phase = "Saving to folder"
            item.progress = 98.0
            emit("item_update", item.toMap())
            val mime = if (format == "mp3") "audio/mpeg" else "video/mp4"
            val saved = storage.saveFile(folderUri, localOutput, filename, mime, selected.skipExisting) {
                cancelRequested.get() || removedItems.contains(item.index)
            }
            if (cancelRequested.get() || removedItems.contains(item.index)) {
                if (!saved.skipped) runCatching { storage.deleteFile(saved.uri) }
                throw InterruptedException("Cancelled")
            }
            item.outputUri = saved.uri.toString()
            item.status = if (saved.skipped) Item.Status.SKIPPED else Item.Status.COMPLETED
            item.progress = 100.0
            item.speed = 0.0
            item.eta = 0
            item.phase = if (saved.skipped) "Already exists" else "Completed"
            finishItem(worker, item)
        } catch (error: InterruptedException) {
            worker.done = true
            if (!removedItems.contains(item.index)) {
                item.status = Item.Status.CANCELLED
                item.phase = "Cancelled"
                replaceItem(item)
                emit("item_update", item.toMap())
            }
        } catch (error: Exception) {
            if (removedItems.contains(item.index) || cancelRequested.get()) {
                worker.done = true
                if (!removedItems.contains(item.index)) {
                    item.status = Item.Status.CANCELLED
                    item.phase = "Cancelled"
                    replaceItem(item)
                    emit("item_update", item.toMap())
                }
            } else if (wifiBlocked()) {
                worker.waitingForWifi = true
                worker.nextAttemptAt = System.currentTimeMillis() + WIFI_WAIT_POLL_MS
                markWaitingForWifi(item)
            } else {
                worker.attempts += 1
                val delay = retryDelayMs(worker.attempts)
                item.status = Item.Status.ACTIVE
                item.progress = 0.0
                item.speed = 0.0
                item.eta = 0
                item.phase = retryPhase(delay, worker.attempts)
                item.message = friendlyError(error)
                worker.nextAttemptAt = System.currentTimeMillis() + delay
                replaceItem(item)
                emit("item_update", item.toMap())
            }
        } finally {
            ffmpegSessionId.set(0)
            itemDir?.deleteRecursively()
        }
    }

    private fun finishItem(worker: Worker, item: Item) {
        worker.done = true
        if (!removedItems.contains(item.index)) {
            replaceItem(item)
            emit("item_update", item.toMap())
            scheduleAutoRemove(item)
        }
    }

    private fun processMedia(files: List<File>, output: File, format: String, quality: String, item: Item) {
        if (files.isEmpty()) throw IllegalStateException("No media stream was downloaded.")
        if (format == "mp3") {
            val bitrate = if (quality == "Best available") listOf("-q:a", "0") else listOf("-b:a", quality.split(" ")[0] + "k")
            val args = arrayOf("-hide_banner", "-y", "-i", files.first().absolutePath, "-vn", "-map", "0:a:0") +
                bitrate + arrayOf(output.absolutePath)
            executeFfmpeg(args, item, "Converting to MP3")
            return
        }

        val video = files.firstOrNull { it.extension.lowercase() in setOf("mp4", "webm", "mkv") } ?: files.first()
        val audio = files.firstOrNull { it != video && it.extension.lowercase() in setOf("m4a", "mp3", "ogg", "opus", "webm") }
        val canCopy = if (audio == null) {
            video.extension.lowercase() in setOf("mp4", "m4v")
        } else {
            video.extension.lowercase() == "mp4" && audio.extension.lowercase() in setOf("m4a", "mp3")
        }
        val args = if (audio == null) {
            if (canCopy) {
                arrayOf("-hide_banner", "-y", "-i", video.absolutePath, "-map", "0", "-c", "copy", "-movflags", "+faststart", output.absolutePath)
            } else {
                arrayOf("-hide_banner", "-y", "-i", video.absolutePath, "-map", "0:v:0", "-map", "0:a?", "-c:v", "libopenh264", "-b:v", "3000k", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", output.absolutePath)
            }
        } else if (canCopy) {
            arrayOf("-hide_banner", "-y", "-i", video.absolutePath, "-i", audio.absolutePath, "-map", "0:v:0", "-map", "1:a:0", "-c", "copy", "-movflags", "+faststart", output.absolutePath)
        } else {
            arrayOf("-hide_banner", "-y", "-i", video.absolutePath, "-i", audio.absolutePath, "-map", "0:v:0", "-map", "1:a:0", "-c:v", "libopenh264", "-b:v", "3000k", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", output.absolutePath)
        }
        executeFfmpeg(args, item, if (audio == null) "Remuxing MP4" else "Merging MP4")
    }

    private fun executeFfmpeg(args: Array<String>, item: Item, phase: String) {
        item.phase = phase
        item.progress = 90.0
        emit("item_update", item.toMap())
        val latch = CountDownLatch(1)
        var returnCode: ReturnCode? = null
        val session = FFmpegKit.executeWithArgumentsAsync(
            args,
            { completed -> returnCode = completed.returnCode; latch.countDown() },
        )
        ffmpegSessionId.set(session.sessionId)
        if (cancelRequested.get() || removedItems.contains(item.index)) FFmpegKit.cancel(session.sessionId)
        if (!latch.await(2, TimeUnit.HOURS)) {
            FFmpegKit.cancel(session.sessionId)
            throw IllegalStateException("Media processing took too long and was stopped.")
        }
        val result = returnCode ?: throw IllegalStateException("FFmpeg did not report a result.")
        if (!ReturnCode.isSuccess(result)) {
            if (cancelRequested.get() || removedItems.contains(item.index)) throw InterruptedException("Cancelled")
            throw IllegalStateException("FFmpeg could not process this video.")
        }
    }

    private fun emit(type: String, data: Map<String, Any?>) {
        mainHandler.post {
            val envelope = mapOf("type" to type, "data" to data)
            runCatching { eventSink?.success(envelope) }
            serviceListener?.invoke(type, data)
        }
    }

    private fun countStatuses(): Map<String, Int> = items.groupingBy { it.status.value }.eachCount()

    private fun outputFilename(
        selected: Playlist,
        item: Item,
        fileIndex: Int,
        format: String,
    ): String {
        val safe = safeTitle(item.video.title, item.video.videoId)
        val prefix = if (selected.kind == "video") "" else "${fileIndex.toString().padStart(3, '0')} - "
        val extension = if (format == "mp3") ".mp3" else ".mp4"
        return "$prefix$safe [${item.video.videoId}]$extension"
    }

    private fun safeTitle(value: String, videoId: String): String {
        var title = value.replace(Regex("[<>:/\\\\|?*\\p{Cntrl}]"), "_")
        title = title.replace(Regex("\\s+"), " ").trim().trim('.', ' ').take(100).trimEnd('.', ' ')
        if (title.isBlank()) title = videoId
        return title.ifBlank { videoId }
    }

    private fun friendlyError(error: Exception): String {
        val raw = error.message ?: error.javaClass.simpleName
        val firstLine = raw.replace(Regex("\\u001B\\[[0-?]*[ -/]*[@-~]"), "").lineSequence()
            .firstOrNull { it.isNotBlank() }?.trim().orEmpty()
        return firstLine.ifBlank { error.javaClass.simpleName }.take(700)
    }

    private fun playlistFromJson(json: JSONObject): Playlist {
        val videosJson = json.optJSONArray("videos") ?: JSONArray()
        val videos = (0 until videosJson.length()).map { index ->
            val entry = videosJson.getJSONObject(index)
            Video(
                entry.optString("video_id"),
                entry.optString("title", "YouTube video"),
                entry.optString("url"),
                entry.optInt("duration"),
            )
        }
        return Playlist(
            json.optString("playlist_id"),
            json.optString("title", "YouTube playlist"),
            json.optString("uploader"),
            videos,
            json.optString("kind", "playlist"),
            json.optInt("unavailable_count"),
        )
    }

    private fun playlistFromMap(map: Map<*, *>): Playlist {
        val rawVideos = map["videos"] as? List<*> ?: emptyList<Any?>()
        val videos = rawVideos.filterIsInstance<Map<*, *>>().map { raw ->
            Video(
                raw["video_id"]?.toString().orEmpty(),
                raw["title"]?.toString() ?: "YouTube video",
                raw["url"]?.toString().orEmpty(),
                (raw["duration"] as? Number)?.toInt() ?: 0,
            )
        }
        return Playlist(
            map["playlist_id"]?.toString().orEmpty(),
            map["title"]?.toString() ?: "YouTube playlist",
            map["uploader"]?.toString().orEmpty(),
            videos,
            map["kind"]?.toString() ?: "playlist",
            (map["unavailable_count"] as? Number)?.toInt() ?: 0,
        ).also {
            it.skipExisting = map["skip_existing"] as? Boolean ?: true
        }
    }

    private data class Video(
        val videoId: String,
        val title: String,
        val url: String,
        val duration: Int,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "video_id" to videoId,
            "title" to title,
            "url" to url,
            "duration" to duration,
        )
    }

    private data class Playlist(
        val playlistId: String,
        val title: String,
        val uploader: String,
        val videos: List<Video>,
        val kind: String,
        val unavailableCount: Int,
        var skipExisting: Boolean = true,
        var lastFormat: String = "mp4",
        var lastQuality: String = "Best available",
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "playlist_id" to playlistId,
            "title" to title,
            "uploader" to uploader,
            "kind" to kind,
            "unavailable_count" to unavailableCount,
            "videos" to videos.map { it.toMap() },
        )
    }

    private data class QueuedItem(
        val item: Item,
        val source: Playlist,
        val fileIndex: Int,
        val format: String,
        val quality: String,
        val folderUri: Uri,
    )

    private data class Item(
        val index: Int,
        val video: Video,
        var status: Status = Status.PENDING,
        var progress: Double = 0.0,
        var speed: Double = 0.0,
        var eta: Int = 0,
        var phase: String = "Waiting",
        var message: String = "",
        var outputUri: String = "",
    ) {
        enum class Status(val value: String) {
            PENDING("pending"),
            ACTIVE("active"),
            COMPLETED("completed"),
            FAILED("failed"),
            SKIPPED("skipped"),
            CANCELLED("cancelled"),
        }

        fun toMap(): Map<String, Any?> = mapOf(
            "index" to index,
            "video" to video.toMap(),
            "status" to status.value,
            "progress" to progress,
            "speed" to speed,
            "eta" to eta,
            "phase" to phase,
            "message" to message,
            "output_uri" to outputUri,
        )
    }
}
