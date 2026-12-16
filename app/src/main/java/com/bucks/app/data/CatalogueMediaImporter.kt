package com.bucks.app.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL

/** Result of resolving one CSV image URL against listing-media bucket rules. */
sealed interface ImageIngestResult {
    data class Ready(val media: MediaPhoto) : ImageIngestResult
    data class Failed(val reason: String) : ImageIngestResult
}

/**
 * Downloads external HTTPS / Google Drive / Dropbox images, validates & compresses them to <=1600 px JPEG
 * (well under the 5 MB listing-media limit), and uploads into listing-media/<listingId>/.
 */
object CatalogueMediaImporter {
    private const val MAX_DOWNLOAD_BYTES = 15 * 1024 * 1024
    private const val MAX_BUCKET_BYTES = 5 * 1024 * 1024
    private const val MAX_PX = 1600
    private const val JPEG_QUALITY = 82

    private val DRIVE_FILE_RE = Regex("drive\\.google\\.com/(?:file/d/|thumbnail\\?id=|open\\?id=|uc\\?[^\\s]*id=)([A-Za-z0-9_-]+)", RegexOption.IGNORE_CASE)
    private val DRIVE_PATH_RE = Regex("drive\\.google\\.com/file/d/([A-Za-z0-9_-]+)", RegexOption.IGNORE_CASE)
    private val DROPBOX_DL0_RE = Regex("([?&])dl=0(&|$)")

    /** Produces ordered direct-download candidate URLs for Drive/Dropbox/regular HTTPS URLs. */
    fun candidateFetchUrls(rawUrl: String): List<String> {
        val u = rawUrl.trim()
        val driveId = DRIVE_PATH_RE.find(u)?.groupValues?.getOrNull(1)
            ?: DRIVE_FILE_RE.find(u)?.groupValues?.getOrNull(1)
            ?: if (u.contains("drive.google.com", ignoreCase = true)) {
                Regex("[?&]id=([A-Za-z0-9_-]+)").find(u)?.groupValues?.getOrNull(1)
            } else null

        if (driveId != null) {
            return listOf(
                "https://lh3.googleusercontent.com/d/$driveId=w$MAX_PX",
                "https://drive.google.com/uc?export=download&id=$driveId",
            )
        }
        if (u.contains("dropbox.com", ignoreCase = true)) {
            val fixed = when {
                DROPBOX_DL0_RE.containsMatchIn(u) -> u.replace(DROPBOX_DL0_RE, "$1raw=1$2")
                !u.contains("raw=1", ignoreCase = true) -> u + (if ('?' in u) "&" else "?") + "raw=1"
                else -> u
            }
            return listOf(fixed)
        }
        return listOf(u)
    }

    /** Downloads, compresses to JPEG, and uploads to listing-media/<listingId>/ if not already hosted there. */
    suspend fun resolveAndUpload(
        rawUrl: String,
        listingId: String,
        cache: MutableMap<String, MediaPhoto>,
    ): ImageIngestResult {
        val clean = rawUrl.trim()
        cache[clean]?.let { return ImageIngestResult.Ready(it) }
        if (CatalogueCsv.isAlreadyHostedUrl(clean, listingId)) {
            return MediaPhoto(clean).also { cache[clean] = it }.let { ImageIngestResult.Ready(it) }
        }

        val candidates = candidateFetchUrls(clean)
        var lastError = "Could not download image"
        for (target in candidates) {
            val downloaded = fetchAndOptimize(target)
            if (downloaded is FetchOutcome.Ok) {
                return runCatching {
                    val uploadedUrl = Backend.uploadListingMedia(listingId, downloaded.picked)
                    MediaPhoto(uploadedUrl).also { cache[clean] = it }.let { ImageIngestResult.Ready(it) }
                }.getOrElse { ImageIngestResult.Failed("Upload failed: ${it.message ?: "error"}") }
            } else if (downloaded is FetchOutcome.Err) {
                lastError = downloaded.message
            }
        }
        return ImageIngestResult.Failed(lastError)
    }

    private sealed interface FetchOutcome {
        data class Ok(val picked: Picked) : FetchOutcome
        data class Err(val message: String) : FetchOutcome
    }

    private suspend fun fetchAndOptimize(urlStr: String): FetchOutcome = withContext(Dispatchers.IO) {
        runCatching {
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 15_000
                instanceFollowRedirects = true
                setRequestProperty("User-Agent", "BucksApp/1.0")
            }
            try {
                val code = conn.responseCode
                if (code !in 200..299) {
                    return@runCatching FetchOutcome.Err("HTTP $code")
                }
                val contentType = (conn.contentType ?: "").lowercase()
                if (contentType.contains("text/html") || contentType.contains("application/json")) {
                    val hint = if (urlStr.contains("drive.google.com") || urlStr.contains("googleusercontent.com")) {
                        "Google Drive link is private or not a direct image (set 'Anyone with the link can view')"
                    } else {
                        "URL returned a webpage instead of an image"
                    }
                    return@runCatching FetchOutcome.Err(hint)
                }
                val rawBytes = conn.inputStream.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(16_384)
                    var total = 0
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        total += n
                        if (total > MAX_DOWNLOAD_BYTES) {
                            return@runCatching FetchOutcome.Err("Image exceeds 15 MB download limit")
                        }
                        out.write(buf, 0, n)
                    }
                    out.toByteArray()
                }
                val jpeg = reencodeJpeg(rawBytes)
                    ?: return@runCatching FetchOutcome.Err("File is not a readable image (JPG/PNG/WebP)")
                if (jpeg.size > MAX_BUCKET_BYTES) {
                    return@runCatching FetchOutcome.Err("Compressed image still exceeds 5 MB limit")
                }
                FetchOutcome.Ok(Picked(jpeg, "csv-item.jpg", "image/jpeg"))
            } finally {
                conn.disconnect()
            }
        }.getOrElse { FetchOutcome.Err(it.message ?: "Download failed") }
    }

    private fun reencodeJpeg(raw: ByteArray): ByteArray? = runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= MAX_PX) sample *= 2
        val decoded = BitmapFactory.decodeByteArray(raw, 0, raw.size, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: return null
        val scale = minOf(1f, MAX_PX.toFloat() / maxOf(decoded.width, decoded.height))
        val finalBmp = if (scale < 1f) {
            Bitmap.createScaledBitmap(decoded, (decoded.width * scale).toInt().coerceAtLeast(1), (decoded.height * scale).toInt().coerceAtLeast(1), true)
        } else {
            decoded
        }
        ByteArrayOutputStream().also { finalBmp.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, it) }.toByteArray()
    }.getOrNull()
}
