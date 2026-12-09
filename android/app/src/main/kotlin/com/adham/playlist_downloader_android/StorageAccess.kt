package com.adham.playlist_downloader_android

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import java.io.File
import java.io.FileInputStream
import java.io.OutputStream
import java.net.URLDecoder

class StorageAccess(context: Context) {
    private val appContext = context.applicationContext
    private val preferences = appContext.getSharedPreferences("downloader", Context.MODE_PRIVATE)

    data class ExistingFile(val uri: Uri, val size: Long)

    data class SaveResult(val uri: Uri, val skipped: Boolean)

    fun savedFolder(): Map<String, String> {
        val uri = preferences.getString(KEY_URI, null) ?: return emptyMap()
        if (!hasPermission(Uri.parse(uri))) return emptyMap()
        return mapOf(
            "uri" to uri,
            "label" to (preferences.getString(KEY_LABEL, null) ?: labelFromUri(Uri.parse(uri))),
        )
    }

    fun rememberFolder(uri: Uri) {
        val label = labelFromUri(uri)
        preferences.edit()
            .putString(KEY_URI, uri.toString())
            .putString(KEY_LABEL, label)
            .apply()
    }

    fun hasFolder(): Boolean = savedFolder().isNotEmpty()

    fun hasPermission(uri: Uri): Boolean {
        return appContext.contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isReadPermission && it.isWritePermission
        }
    }

    fun findFile(treeUri: Uri, displayName: String): ExistingFile? {
        val treeId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_SIZE,
        )
        appContext.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val sizeColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_SIZE)
            while (cursor.moveToNext()) {
                if (cursor.getString(nameColumn) == displayName) {
                    val documentId = cursor.getString(idColumn)
                    val documentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)
                    val size = if (cursor.isNull(sizeColumn)) 0 else cursor.getLong(sizeColumn)
                    return ExistingFile(documentUri, size)
                }
            }
        }
        return null
    }

    fun fileExists(treeUri: Uri, displayName: String): ExistingFile? = findFile(treeUri, displayName)

    fun saveFile(
        treeUri: Uri,
        source: File,
        displayName: String,
        mimeType: String,
        skipExisting: Boolean,
        isCancelled: () -> Boolean = { false },
    ): SaveResult {
        val existing = findFile(treeUri, displayName)
        if (skipExisting && existing != null && existing.size > 0) {
            return SaveResult(existing.uri, true)
        }
        val targetName = uniqueName(treeUri, displayName)
        val parentId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentId)
        val targetUri = DocumentsContract.createDocument(
            appContext.contentResolver,
            parentUri,
            mimeType,
            targetName,
        ) ?: throw IllegalStateException("The selected folder did not accept a new file.")

        try {
            val output = appContext.contentResolver.openOutputStream(targetUri, "w")
                ?: throw IllegalStateException("Could not open the selected folder for writing.")
            output.use { stream -> copyFile(source, stream, isCancelled) }
        } catch (error: Exception) {
            runCatching { DocumentsContract.deleteDocument(appContext.contentResolver, targetUri) }
            throw error
        }
        return SaveResult(targetUri, false)
    }

    fun openFolderIntent(treeUri: Uri): Intent {
        val treeId = DocumentsContract.getTreeDocumentId(treeUri)
        val documentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeId)
        return Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(documentUri, "vnd.android.document/root")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun openFileIntent(uri: Uri, mime: String): Intent {
        return Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun deleteFile(uri: Uri) {
        DocumentsContract.deleteDocument(appContext.contentResolver, uri)
    }

    private fun uniqueName(treeUri: Uri, original: String): String {
        if (findFile(treeUri, original) == null) return original
        val dot = original.lastIndexOf('.')
        val stem = if (dot > 0) original.substring(0, dot) else original
        val extension = if (dot > 0) original.substring(dot) else ""
        var counter = 1
        while (true) {
            val candidate = "$stem ($counter)$extension"
            if (findFile(treeUri, candidate) == null) return candidate
            counter += 1
        }
    }

    private fun copyFile(source: File, output: OutputStream, isCancelled: () -> Boolean) {
        FileInputStream(source).use { input ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE * 16)
            while (true) {
                if (isCancelled()) throw InterruptedException("Cancelled")
                val read = input.read(buffer)
                if (read < 0) break
                output.write(buffer, 0, read)
            }
            if (isCancelled()) throw InterruptedException("Cancelled")
            output.flush()
        }
    }

    private fun labelFromUri(uri: Uri): String {
        val id = runCatching { DocumentsContract.getTreeDocumentId(uri) }.getOrNull() ?: return "Selected folder"
        val decoded = runCatching { URLDecoder.decode(id, "UTF-8") }.getOrDefault(id)
        return decoded.replace("primary:", "Internal storage/", ignoreCase = false)
    }

    companion object {
        private const val KEY_URI = "folder_uri"
        private const val KEY_LABEL = "folder_label"
    }
}
