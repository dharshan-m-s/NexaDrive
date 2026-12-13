package io.nexadrive.app

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns

/**
 * Host-side bridge for the Storage Access Framework folder picker.
 *
 * Android has no "give me a folder path" API: the system picker hands back a
 * tree URI, and the bytes behind it are only reachable through the content
 * resolver. This bridge lists the tree (names, sizes and document URIs) and
 * later serves byte ranges straight from the provider. It never copies the
 * tree into app storage.
 *
 * The bridge never asks for a storage permission: the user grants access to
 * exactly one tree through the system picker, and that grant is what makes
 * the tree readable.
 */
internal class FolderPickerBridge(private val context: Context) {

    companion object {
        const val REQUEST_CODE = 10021
        const val MAX_ENTRIES = 20_000
    }

    /** One file found inside a picked tree. */
    data class Entry(
        val relativePath: String,
        val name: String,
        val size: Long,
        val uri: String,
        val id: String? = null,
        val lastModified: Long? = null,
    )

    /** One document or directory that could not be used, with the reason. */
    data class Issue(val path: String, val reason: String)

    /**
     * The complete outcome of one tree walk.
     *
     * [complete] is true only when every directory was listed, every entry was
     * classified, and the walk ended before the safety limit. A partial walk
     * must never be reported as a successful scan.
     */
    data class ScanResult(
        val entries: List<Entry>,
        val discovered: Int,
        val directories: Int,
        val files: Int,
        val skipped: Int,
        val duplicateIds: Int,
        val issues: List<Issue>,
        val complete: Boolean = true,
        val error: String? = null,
    )

    /** Thrown when the tree holds more entries than the safety limit. */
    class EntryLimitException(message: String) : IllegalStateException(message)

    private val resolver: ContentResolver get() = context.contentResolver

    /**
     * Reads every document of the tree [treeUri].
     *
     * The walk is breadth-first and bounded: a provider that reports a huge
     * tree must not be able to stall the picker. A query failure anywhere
     * aborts the whole scan with an exception, so Flutter can distinguish an
     * incomplete scan from a genuinely empty folder.
     */
    fun readTree(treeUri: Uri, maxEntries: Int = MAX_ENTRIES): ScanResult {
        val entries = mutableListOf<Entry>()
        val issues = mutableListOf<Issue>()
        val seenIds = HashSet<String>()
        val visitedDirectories = HashSet<String>()
        var discovered = 0
        var directories = 0
        var files = 0
        var skipped = 0
        var duplicateIds = 0

        val documentId = try {
            DocumentsContract.getTreeDocumentId(treeUri)
        } catch (e: Exception) {
            throw IllegalArgumentException(
                "The selected folder URI is invalid or no longer accessible",
                e,
            )
        }
        val queue = ArrayDeque<Pair<String, String>>()
        queue.add(documentId to "")
        visitedDirectories.add(documentId)
        while (queue.isNotEmpty()) {
            val (parentId, parentPath) = queue.removeFirst()
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                treeUri,
                parentId,
            )
            val cursor = try {
                resolver.query(
                    childrenUri,
                    arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                        DocumentsContract.Document.COLUMN_SIZE,
                        DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                    ),
                    null,
                    null,
                    null,
                )
            } catch (e: Exception) {
                null
            } ?: throw IllegalStateException(
                "Could not read folder ${if (parentPath.isEmpty()) "root" else parentPath}",
            )
            cursor.use { c ->
                while (c.moveToNext()) {
                    discovered++
                    if (discovered > maxEntries) {
                        throw EntryLimitException(
                            "The selected folder contains more than $maxEntries entries. Choose a smaller folder.",
                        )
                    }
                    val id = c.getString(0)
                    val name = c.getString(1)
                    val mime = if (c.isNull(2)) "" else c.getString(2) ?: ""
                    val relative =
                        if (parentPath.isEmpty()) name else "$parentPath/$name"
                    if (id.isNullOrBlank() || name.isNullOrBlank()) {
                        skipped++
                        issues.add(
                            Issue(
                                path = relative ?: parentPath,
                                reason = "The provider did not return a document id and display name",
                            ),
                        )
                        continue
                    }
                    if (!seenIds.add(id)) {
                        duplicateIds++
                        skipped++
                        issues.add(
                            Issue(
                                path = relative,
                                reason = "The provider returned the same document id twice",
                            ),
                        )
                        continue
                    }
                    val childUri = DocumentsContract.buildDocumentUriUsingTree(
                        treeUri,
                        id,
                    )
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        directories++
                        // A provider that reports a directory as its own child
                        // would otherwise make the walk loop forever.
                        if (visitedDirectories.add(id)) {
                            queue.add(id to relative)
                        } else {
                            issues.add(
                                Issue(
                                    path = relative,
                                    reason = "The provider reported a repeated directory",
                                ),
                            )
                        }
                        continue
                    }
                    val reportedSize = if (c.isNull(3)) -1L else c.getLong(3)
                    val size = if (reportedSize >= 0) {
                        reportedSize
                    } else {
                        // Some providers leave COLUMN_SIZE null. Resolve it
                        // from the openable descriptor instead of rejecting
                        // an otherwise valid document.
                        resolveSize(childUri)
                    }
                    val lastModified = if (c.isNull(4)) null else c.getLong(4)
                    files++
                    entries.add(
                        Entry(relative, name, size, childUri.toString(), id, lastModified),
                    )
                }
            }
        }
        return ScanResult(
            entries = entries,
            discovered = discovered,
            directories = directories,
            files = files,
            skipped = skipped,
            duplicateIds = duplicateIds,
            issues = issues,
            complete = true,
        )
    }

    /**
     * Returns the byte size of [uri], or -1 when the provider cannot report
     * one. A missing size must never be guessed: -1 is passed to Flutter,
     * which then reports the file explicitly rather than uploading wrong
     * bytes.
     */
    fun resolveSize(uri: Uri): Long {
        try {
            resolver.query(
                uri,
                arrayOf(OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) {
                    val size = c.getLong(0)
                    if (size >= 0) return size
                }
            }
        } catch (_: Exception) {
            // Fall through to the descriptor.
        }
        try {
            val descriptor = resolver.openAssetFileDescriptor(uri, "r")
            descriptor?.use { afd ->
                if (afd.length >= 0) return afd.length
            }
        } catch (_: Exception) {
            // Unknown size; reported as -1.
        }
        return -1L
    }

    /** The display name of the picked tree, used as the top-level folder. */
    fun displayName(treeUri: Uri): String {
        return try {
            val id = DocumentsContract.getTreeDocumentId(treeUri)
            val cursor = resolver.query(
                DocumentsContract.buildDocumentUriUsingTree(treeUri, id),
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )
            cursor?.use { c ->
                if (c.moveToFirst()) return c.getString(0) ?: "folder"
            }
            "folder"
        } catch (e: Exception) {
            "folder"
        }
    }
}
