package io.nexadrive.app

import android.content.ContentResolver
import android.content.Context
import android.database.Cursor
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
 * Enumeration is paged. The walk lives here and hands back a few hundred
 * entries per call, so a backup folder with a hundred thousand files is never
 * built into one huge platform message, and the app never has to hold an open
 * cursor for the whole scan.
 *
 * The bridge never asks for a storage permission: the user grants access to
 * exactly one tree through the system picker, and that grant is what makes
 * the tree readable.
 */
internal class FolderPickerBridge(private val context: Context) {

    companion object {
        const val REQUEST_CODE = 10021

        /**
         * Explicit upper bound on one tree walk.
         *
         * A folder above this limit is reported as incomplete together with
         * the limit, so a partial scan is never mistaken for a full backup.
         */
        const val MAX_ENTRIES = 200_000

        /** A scan session that no page touched for this long is released. */
        const val SCAN_IDLE_MILLIS = 10 * 60 * 1000L

        private val PROJECTION = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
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

    /**
     * The state of one paged walk.
     *
     * All access is serialised on the caller's folder executor, so the cursor
     * and counters need no extra locking.
     */
    class ScanSession internal constructor(val uri: Uri) {
        internal val queue = ArrayDeque<Pair<String, String>>()
        internal var cursor: Cursor? = null
        internal var currentPath: String = ""
        internal var discovered = 0
        internal var directories = 0
        internal var files = 0
        internal var skipped = 0
        internal var duplicateIds = 0
        internal val issues = mutableListOf<Issue>()
        internal val seenIds = HashSet<String>()
        internal val visitedDirectories = HashSet<String>()
        internal var done = false
        internal var complete = true
        internal var error: String? = null
        internal var lastUsedAt = System.currentTimeMillis()
    }

    private val resolver: ContentResolver get() = context.contentResolver

    /** Creates a walk rooted at [treeUri]. The caller keeps the session. */
    fun startSession(treeUri: Uri): ScanSession {
        val documentId = try {
            DocumentsContract.getTreeDocumentId(treeUri)
        } catch (e: Exception) {
            throw IllegalArgumentException(
                "The selected folder URI is invalid or no longer accessible",
                e,
            )
        }
        val session = ScanSession(treeUri)
        session.queue.add(documentId to "")
        session.visitedDirectories.add(documentId)
        return session
    }

    /** Releases the cursor held by [session]. Safe to call more than once. */
    fun closeSession(session: ScanSession) {
        try {
            session.cursor?.close()
        } catch (_: Exception) {
            // A provider that already invalidated the cursor needs nothing.
        }
        session.cursor = null
        session.done = true
    }

    /**
     * Returns up to [batch] entries from [session].
     *
     * The reply always carries the running counts and the issues found so
     * far. [ScanSession.complete] stays true only while the walk has not hit
     * an error or the entry limit.
     */
    fun nextPage(session: ScanSession, batch: Int): List<Entry> {
        session.lastUsedAt = System.currentTimeMillis()
        val entries = mutableListOf<Entry>()
        val limit = if (batch <= 0) 200 else batch
        try {
            while (entries.size < limit && !session.done) {
                val cursor = session.cursor
                if (cursor == null) {
                    if (session.queue.isEmpty()) {
                        session.done = true
                        break
                    }
                    val (parentId, parentPath) = session.queue.removeFirst()
                    val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
                        session.uri,
                        parentId,
                    )
                    val opened = try {
                        resolver.query(childrenUri, PROJECTION, null, null, null)
                    } catch (e: Exception) {
                        null
                    } ?: throw IllegalStateException(
                        "Could not read folder ${parentPath.ifEmpty { "root" }}",
                    )
                    session.cursor = opened
                    session.currentPath = parentPath
                    continue
                }
                if (!cursor.moveToNext()) {
                    cursor.close()
                    session.cursor = null
                    continue
                }
                session.discovered++
                if (session.discovered > MAX_ENTRIES) {
                    throw EntryLimitException(
                        "The selected folder contains more than $MAX_ENTRIES entries. " +
                            "Only the first $MAX_ENTRIES were read, so the folder is not fully backed up.",
                    )
                }
                val entry = readEntry(session, cursor) ?: continue
                entries.add(entry)
            }
        } catch (e: EntryLimitException) {
            session.complete = false
            session.error = e.message
            session.done = true
            closeSession(session)
        } catch (e: Exception) {
            session.complete = false
            session.error = e.message ?: "The folder could not be read"
            session.done = true
            closeSession(session)
        }
        if (session.done) closeSession(session)
        return entries
    }

    /**
     * Converts one cursor row into an [Entry].
     *
     * Returns null when the row must be skipped; the reason is recorded on the
     * session so an incomplete scan is never silently accepted.
     */
    private fun readEntry(session: ScanSession, cursor: Cursor): Entry? {
        val id = cursor.getString(0)
        val name = cursor.getString(1)
        val mime = if (cursor.isNull(2)) "" else cursor.getString(2) ?: ""
        if (id.isNullOrBlank() || name.isNullOrBlank()) {
            session.skipped++
            session.issues.add(
                Issue(
                    path = session.currentPath.ifEmpty { "(unknown)" },
                    reason = "The provider did not return a document id and display name",
                ),
            )
            return null
        }
        val relative =
            if (session.currentPath.isEmpty()) name else "${session.currentPath}/$name"
        if (!session.seenIds.add(id)) {
            session.duplicateIds++
            session.skipped++
            session.issues.add(
                Issue(
                    path = relative,
                    reason = "The provider returned the same document id twice",
                ),
            )
            return null
        }
        val childUri = DocumentsContract.buildDocumentUriUsingTree(session.uri, id)
        if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
            session.directories++
            // A provider that reports a directory as its own child would
            // otherwise make the walk loop forever.
            if (session.visitedDirectories.add(id)) {
                session.queue.add(id to relative)
            } else {
                session.issues.add(
                    Issue(
                        path = relative,
                        reason = "The provider reported a repeated directory",
                    ),
                )
            }
            return null
        }
        val reportedSize = if (cursor.isNull(3)) -1L else cursor.getLong(3)
        val size = if (reportedSize >= 0) {
            reportedSize
        } else {
            // Some providers leave COLUMN_SIZE null. Resolve it from the
            // openable descriptor instead of rejecting an otherwise valid
            // document.
            resolveSize(childUri)
        }
        val lastModified = if (cursor.isNull(4)) null else cursor.getLong(4)
        session.files++
        return Entry(relative, name, size, childUri.toString(), id, lastModified)
    }

    /** The running counters of [session], as a platform-channel map. */
    fun counts(session: ScanSession): Map<String, Any> = mapOf(
        "discovered" to session.discovered,
        "directories" to session.directories,
        "files" to session.files,
        "skipped" to session.skipped,
        "duplicateIds" to session.duplicateIds,
    )

    /**
     * Reads every document of the tree [treeUri] in one call.
     *
     * Kept for callers that do not page (and for compatibility with older
     * builds). It drains the same paged walk, so both paths behave the same.
     */
    fun readTree(treeUri: Uri, maxEntries: Int = MAX_ENTRIES): ScanResult {
        val session = startSession(treeUri)
        val entries = mutableListOf<Entry>()
        try {
            while (!session.done) {
                entries.addAll(nextPage(session, 1000))
                if (entries.size > maxEntries) {
                    throw EntryLimitException(
                        "The selected folder contains more than $maxEntries entries. " +
                            "Choose a smaller folder.",
                    )
                }
            }
        } finally {
            closeSession(session)
        }
        return ScanResult(
            entries = entries,
            discovered = session.discovered,
            directories = session.directories,
            files = session.files,
            skipped = session.skipped,
            duplicateIds = session.duplicateIds,
            issues = session.issues.toList(),
            complete = session.complete,
            error = session.error,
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

    /**
     * Reads the current metadata of [uri].
     *
     * Folder backup uses it to prove that a document did not change while it
     * was hashed or uploaded. A field the provider does not report is null,
     * and null is never treated as "unchanged".
     */
    fun documentMetadata(uri: Uri): Map<String, Any?> {
        var size: Long? = null
        var modified: Long? = null
        var id: String? = null
        try {
            resolver.query(
                uri,
                arrayOf(
                    OpenableColumns.SIZE,
                    DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                ),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    if (!c.isNull(0)) size = c.getLong(0)
                    if (!c.isNull(1)) modified = c.getLong(1)
                    if (!c.isNull(2)) id = c.getString(2)
                }
            }
        } catch (_: Exception) {
            // Fall back to the descriptor below.
        }
        if ((size ?: -1L) < 0) {
            val resolved = resolveSize(uri)
            size = if (resolved >= 0) resolved else null
        }
        return mapOf(
            "size" to size,
            "lastModified" to modified,
            "id" to id,
        )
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
