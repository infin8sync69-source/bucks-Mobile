package com.bucks.app.data

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhotoEditTest {
    @Test fun fullCropIsTheWholePhoto() {
        val c = PhotoEdit.Crop()
        assertTrue(c.full)
        assertArrayEquals(intArrayOf(0, 0, 400, 300), c.pixels(400, 300))
    }

    @Test fun cropMapsFractionsToPixels() {
        val c = PhotoEdit.Crop(0.25f, 0.5f, 0.75f, 1f)
        assertFalse(c.full)
        assertArrayEquals(intArrayOf(100, 150, 200, 150), c.pixels(400, 300))
    }

    @Test fun cropStaysInsideAndKeepsAPixel() {
        assertArrayEquals(intArrayOf(399, 299, 1, 1), PhotoEdit.Crop(1.2f, 1.5f, 1.3f, 2f).pixels(400, 300))
        assertArrayEquals(intArrayOf(0, 0, 400, 300), PhotoEdit.Crop(-1f, -1f, 3f, 3f).pixels(400, 300))
    }

    @Test fun turningMovesTheCropWithThePhoto() {
        // The top-left quarter ends up top-right after a clockwise quarter turn.
        assertEquals(PhotoEdit.Crop(0.5f, 0f, 1f, 0.5f), PhotoEdit.Crop(0f, 0f, 0.5f, 0.5f).turned())
        // Four turns bring it back.
        val c = PhotoEdit.Crop(0.1f, 0.2f, 0.6f, 0.9f)
        val back = c.turned().turned().turned().turned()
        assertEquals(c.l, back.l, 1e-6f); assertEquals(c.t, back.t, 1e-6f); assertEquals(c.r, back.r, 1e-6f); assertEquals(c.b, back.b, 1e-6f)
    }
}

class DefaultGroupNameTest {
    @Test fun namesTheFirstMembers() {
        assertEquals("Asha", com.bucks.app.ui.screens.defaultGroupName(listOf("Asha K")))
        assertEquals("Asha and Ravi", com.bucks.app.ui.screens.defaultGroupName(listOf("Asha K", "Ravi")))
        assertEquals("Asha, Ravi and Meena", com.bucks.app.ui.screens.defaultGroupName(listOf("Asha", "Ravi", "Meena")))
        assertEquals("Asha, Ravi, Meena and 2 more", com.bucks.app.ui.screens.defaultGroupName(listOf("Asha", "Ravi", "Meena", "Joe", "Sam")))
        assertEquals("Group", com.bucks.app.ui.screens.defaultGroupName(listOf(" ")))
    }
}
