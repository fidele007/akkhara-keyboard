package com.forcefidele.akkhara

import android.content.ClipData
import android.content.ClipDescription
import android.content.Context
import android.net.Uri
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputContentInfo

/** Current clipboard contents are usable even when saving history is disabled. */
sealed class ClipboardContent {
    data class Text(val value: String) : ClipboardContent()
    data class Image(val uri: Uri, val mimeType: String) : ClipboardContent()

    companion object {
        fun read(context: Context, clip: ClipData?): List<ClipboardContent> {
            if (clip == null || clip.description.extras?.getBoolean("android.content.extra.IS_SENSITIVE") == true) return emptyList()
            return (0 until clip.itemCount).mapNotNull { index ->
                val item = clip.getItemAt(index)
                val uri = item.uri
                val mime = if (uri?.scheme == "content") runCatching { context.contentResolver.getType(uri) }.getOrNull() else null
                val imageMime = mime?.takeIf { it.startsWith("image/") }
                    ?: (0 until clip.description.mimeTypeCount).map { clip.description.getMimeType(it) }
                        .firstOrNull { it.startsWith("image/") }
                when {
                    uri?.scheme == "content" && imageMime != null -> Image(uri, imageMime)
                    item.text != null -> item.text.toString().takeIf { it.isNotBlank() }?.let(::Text)
                    uri?.scheme in listOf("http", "https") -> Text(uri.toString())
                    else -> null // Never paste an image's content:// address as text.
                }
            }.distinct()
        }

        fun pasteImage(image: Image, connection: InputConnection?, editor: EditorInfo?): Boolean {
            if (connection == null || editor?.contentMimeTypes?.any {
                    ClipDescription.compareMimeTypes(image.mimeType, it)
                } != true) return false
            return runCatching {
                connection.finishComposingText()
                connection.commitContent(
                    InputContentInfo(image.uri, ClipDescription("Image", arrayOf(image.mimeType)), null),
                    InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION, null,
                )
            }.getOrDefault(false)
        }
    }
}
