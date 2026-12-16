package com.bucks.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Verifies Google Drive/Dropbox URL normalization and Supabase hosted media detection. */
class CatalogueMediaImporterTest {

    @Test fun rewritesGoogleDriveLinksToLh3AndDirectUcFallbacks() {
        val shareView = CatalogueMediaImporter.candidateFetchUrls(
            "https://drive.google.com/file/d/1AbCdEfG_12345/view?usp=drive_link",
        )
        assertEquals(
            listOf(
                "https://lh3.googleusercontent.com/d/1AbCdEfG_12345=w1600",
                "https://drive.google.com/uc?export=download&id=1AbCdEfG_12345",
            ),
            shareView,
        )

        val openId = CatalogueMediaImporter.candidateFetchUrls(
            "https://drive.google.com/open?id=XYZ_987",
        )
        assertEquals("https://lh3.googleusercontent.com/d/XYZ_987=w1600", openId.first())

        val ucParam = CatalogueMediaImporter.candidateFetchUrls(
            "https://drive.google.com/uc?export=view&id=QWE-456",
        )
        assertEquals("https://lh3.googleusercontent.com/d/QWE-456=w1600", ucParam.first())
    }

    @Test fun rewritesDropboxDlZeroToRawOne() {
        assertEquals(
            listOf("https://www.dropbox.com/s/abc/photo.jpg?raw=1"),
            CatalogueMediaImporter.candidateFetchUrls("https://www.dropbox.com/s/abc/photo.jpg?dl=0"),
        )
        assertEquals(
            listOf("https://www.dropbox.com/scl/fi/id/a.png?rlkey=xyz&raw=1"),
            CatalogueMediaImporter.candidateFetchUrls("https://www.dropbox.com/scl/fi/id/a.png?rlkey=xyz"),
        )
    }

    @Test fun recognizesListingHostedUrlsAndRejectsCrossListingMediaUrls() {
        val own = "https://proj.supabase.co/storage/v1/object/public/listing-media/L1/photo-1.jpg"
        val other = "https://proj.supabase.co/storage/v1/object/public/listing-media/L2/photo-1.jpg"
        assertTrue(CatalogueCsv.isAlreadyHostedUrl(own, "L1"))
        assertFalse(CatalogueCsv.isAlreadyHostedUrl(other, "L1"))
        assertFalse(CatalogueCsv.isAlreadyHostedUrl("https://lh3.googleusercontent.com/d/abc=w1600", "L1"))
    }
}
