package com.bucks.app.data

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CachingTest {
    @Test fun aStoredFileHasOneKeyWhateverItsToken() {
        val a = MediaCache.stableKey("https://x.supabase.co/storage/v1/object/sign/chat/c1/abc.jpg?token=AAA")
        val b = MediaCache.stableKey("https://x.supabase.co/storage/v1/object/sign/chat/c1/abc.jpg?token=BBB")
        assertEquals("bucks-storage:chat/c1/abc.jpg", a); assertEquals(a, b)
        assertEquals("bucks-storage:avatars/u1/p.webp", MediaCache.stableKey("https://x.supabase.co/storage/v1/object/public/avatars/u1/p.webp"))
        assertNull(MediaCache.stableKey("https://example.com/photo.jpg"))
        assertNull(MediaCache.stableKey("https://x.supabase.co/storage/v1/object/sign/chat/"))
    }

    @Test fun aSignedLinkIsReusedUntilItIsNearlyOver() = runBlocking {
        var signs = 0
        suspend fun at(now: Long) = MediaCache.signedUrl("t-bucket", "p/reuse.jpg", now) { signs++; "url$signs" }
        assertEquals("url1", at(0)); assertEquals("url1", at(44 * 60_000L)); assertEquals(1, signs)
        assertEquals("url2", at(46 * 60_000L)); assertEquals(2, signs)
    }

    @Test fun mapAnswersAreKeptForAWhileAndFailuresAreNot() = runBlocking {
        var now = 0L; var asked = 0
        val memo = MapServices.Memo<String>(2, 1_000) { now }
        assertNull(memo.of("a") { asked++; null }); assertNull(memo.of("a") { asked++; null }); assertEquals(2, asked)
        assertEquals("x", memo.of("a") { asked++; "x" }); assertEquals("x", memo.of("a") { asked++; "y" }); assertEquals(3, asked)
        now = 1_001; assertEquals("y", memo.of("a") { asked++; "y" })
        memo.put("b", "b"); memo.put("c", "c"); assertNull(memo.get("a"))   // only the two newest are kept
        assertEquals("12.9716,77.5946", MapServices.cell(LatLng(12.97161, 77.59463)))
        assertEquals(MapServices.cell(LatLng(12.97161, 77.59463)), MapServices.cell(LatLng(12.97164, 77.59458)))
    }

    @Test fun listingPhotoNormalizesUrlsAndStoragePaths() {
        val base = "https://x.supabase.co"
        assertEquals(
            "https://x.supabase.co/storage/v1/object/public/listing-media/l1/img.jpg",
            normalizeListingPhotoUrl("l1/img.jpg", base),
        )
        assertEquals(
            "https://x.supabase.co/storage/v1/object/public/listing-media/l1/img.jpg",
            normalizeListingPhotoUrl("/listing-media/l1/img.jpg", base),
        )
        assertEquals(
            "https://x.supabase.co/storage/v1/object/public/listing-media/l1/img.jpg",
            normalizeListingPhotoUrl("/storage/v1/object/public/listing-media/l1/img.jpg", base),
        )
        assertEquals(
            "https://x.supabase.co/storage/v1/object/public/avatars/u1/p.jpg",
            normalizeListingPhotoUrl("avatars/u1/p.jpg", base),
        )
        assertEquals(
            "https://cdn.shopify.com/s/files/1/0635/7716/1771/files/vase%201.jpg",
            normalizeListingPhotoUrl("//cdn.shopify.com/s/files/1/0635/7716/1771/files/vase 1.jpg", base),
        )
        assertEquals(
            "https://cdn.shopify.com/s/files/1/0635/7716/1771/files/vase.jpg",
            normalizeListingPhotoUrl("http://cdn.shopify.com/s/files/1/0635/7716/1771/files/vase.jpg", base),
        )
        assertNull(normalizeListingPhotoUrl("  ", base))
        assertEquals("listing-media" to "l1/img.jpg", MediaCache.parseStoragePublicUrl("https://x.supabase.co/storage/v1/object/public/listing-media/l1/img.jpg?v=1", base))
        assertNull(MediaCache.parseStoragePublicUrl("https://cdn.shopify.com/s/files/a.jpg", base))
    }
}
