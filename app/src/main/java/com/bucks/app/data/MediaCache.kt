package com.bucks.app.data

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import coil.ImageLoader
import coil.disk.DiskCache
import coil.intercept.Interceptor
import coil.memory.MemoryCache
import coil.request.ImageResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * What the app keeps of the photos and videos it has already fetched, so a feed, a chat or a Moment opened again shows at once and costs
 * no data:
 *  - signed links to private files (chat, posts, moments, docs) are reused for 45 minutes of their hour, not asked for on every view;
 *  - pictures are kept on disk under the file's own path, not its signed link (the link's token changes each time it is signed, which
 *    made every view a fresh download);
 *  - videos are kept the same way, so a clip that loops or is opened again plays from the phone.
 * Every stored file has a random name and is never rewritten, so a kept copy cannot go out of date. Signing out clears all of it.
 */
object MediaCache {
    private const val IMAGE_BYTES = 256L shl 20
    private const val VIDEO_BYTES = 200L shl 20
    private const val SIGNED_FOR_MS = 45 * 60_000L
    private var app: Context? = null
    fun init(ctx: Context) { app = ctx.applicationContext }

    // ---------- signed links ----------
    private val signed = ConcurrentHashMap<String, Pair<String, Long>>()
    /** The signed link for [path] in [bucket]: the one made earlier while it has at least 15 minutes left, else a new one from [sign]. */
    suspend fun signedUrl(bucket: String, path: String, now: Long = System.currentTimeMillis(), sign: suspend () -> String): String {
        val key = "$bucket/$path"
        signed[key]?.let { (url, until) -> if (now < until) return url }
        val url = sign()
        if (signed.size > 2_000) signed.entries.removeIf { it.value.second <= now }
        if (signed.size > 2_000) signed.clear()
        signed[key] = url to now + SIGNED_FOR_MS
        return url
    }

    /**
     * "bucket/path" for a link to a file in Bucks' storage, signed or public, whatever its token; null for any other address.
     * (…/storage/v1/object/sign/<bucket>/<path>?token=…, …/storage/v1/object/public/<bucket>/<path>)
     */
    fun stableKey(url: String): String? {
        val at = url.indexOf("/storage/v1/object/"); if (at < 0) return null
        val rest = url.substring(at + "/storage/v1/object/".length).substringBefore('?').substringBefore('#')
        val path = when { rest.startsWith("sign/") -> rest.removePrefix("sign/"); rest.startsWith("public/") -> rest.removePrefix("public/"); else -> return null }
        return path.takeIf { it.contains('/') && !it.endsWith('/') }?.let { "bucks-storage:$it" }
    }

    // ---------- pictures ----------
    /** The app's one image loader (BucksApp hands it to Coil). */
    fun imageLoader(ctx: Context): ImageLoader = ImageLoader.Builder(ctx)
        .memoryCache { MemoryCache.Builder(ctx).maxSizePercent(0.2).build() }
        .diskCache { DiskCache.Builder().directory(File(ctx.cacheDir, "image_cache")).maxSizeBytes(IMAGE_BYTES).build() }
        // Stored files never change under one name, so a copy on disk is used without asking the server again.
        .respectCacheHeaders(false)
        .components { add(StableDiskKey) }
        .build()

    private object StableDiskKey : Interceptor {
        override suspend fun intercept(chain: Interceptor.Chain): ImageResult {
            val r = chain.request
            val key = if (r.diskCacheKey == null) (r.data as? String ?: (r.data as? Uri)?.toString())?.let(::stableKey) else null
            return chain.proceed(if (key == null) r else r.newBuilder().diskCacheKey(key).build())
        }
    }

    // ---------- videos ----------
    @Volatile private var videos: SimpleCache? = null
    @OptIn(UnstableApi::class)
    private fun videoCache(ctx: Context): SimpleCache = videos ?: synchronized(this) {
        videos ?: SimpleCache(File(ctx.cacheDir, "video_cache"), LeastRecentlyUsedCacheEvictor(VIDEO_BYTES), StandaloneDatabaseProvider(ctx.applicationContext)).also { videos = it }
    }
    /** Where a player gets [url] from: through the video cache for a web address, straight from the phone for a file picked on it. */
    @OptIn(UnstableApi::class)
    fun videoSources(ctx: Context, url: String): MediaSource.Factory {
        val plain = DefaultDataSource.Factory(ctx)
        if (!url.startsWith("http")) return DefaultMediaSourceFactory(ctx).setDataSourceFactory(plain)
        val cached = runCatching {
            CacheDataSource.Factory().setCache(videoCache(ctx)).setUpstreamDataSourceFactory(plain)
                .setCacheKeyFactory { spec -> spec.key ?: stableKey(spec.uri.toString()) ?: spec.uri.toString() }
                .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        }.getOrNull()
        return DefaultMediaSourceFactory(ctx).setDataSourceFactory(cached ?: plain)
    }

    // ---------- signing out ----------
    /** Forgets every signed link and deletes the kept pictures and videos: the next person on this phone starts with nothing of the last. */
    @OptIn(UnstableApi::class, coil.annotation.ExperimentalCoilApi::class)
    suspend fun clear() {
        signed.clear()
        val ctx = app ?: return
        withContext(Dispatchers.IO) {
            runCatching { val l = coil.Coil.imageLoader(ctx); l.memoryCache?.clear(); l.diskCache?.clear() }
            runCatching { videos?.let { c -> c.keys.toList().forEach { c.removeResource(it) } } ?: File(ctx.cacheDir, "video_cache").deleteRecursively() }
        }
    }
}
