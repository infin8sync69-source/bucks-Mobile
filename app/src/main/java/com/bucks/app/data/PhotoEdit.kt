package com.bucks.app.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import java.io.ByteArrayOutputStream

/** Quarter turns and a crop for a photo before it is sent or posted. Everything happens on the phone. */
object PhotoEdit {
    /** The kept part of the (already turned) photo, as fractions of its width and height. */
    data class Crop(val l: Float = 0f, val t: Float = 0f, val r: Float = 1f, val b: Float = 1f) {
        val full get() = l <= 0f && t <= 0f && r >= 1f && b >= 1f

        /** The same area after the photo turns a quarter clockwise. */
        fun turned() = Crop(1f - b, l, 1f - t, r)

        /** Left, top, width and height in pixels of a [w] by [h] photo; always inside it and at least one pixel. */
        fun pixels(w: Int, h: Int): IntArray {
            val x0 = (l.coerceIn(0f, 1f) * w).toInt().coerceIn(0, w - 1)
            val y0 = (t.coerceIn(0f, 1f) * h).toInt().coerceIn(0, h - 1)
            val x1 = (r.coerceIn(0f, 1f) * w).toInt().coerceIn(x0 + 1, w)
            val y1 = (b.coerceIn(0f, 1f) * h).toInt().coerceIn(y0 + 1, h)
            return intArrayOf(x0, y0, x1 - x0, y1 - y0)
        }

        companion object {
            /** Smallest side of a crop, as a fraction, so a handle can't fold the box away. */
            const val MIN = 0.1f
        }
    }

    fun turn(src: Bitmap, quarterTurns: Int): Bitmap {
        val q = ((quarterTurns % 4) + 4) % 4
        return if (q == 0) src else Bitmap.createBitmap(src, 0, 0, src.width, src.height, Matrix().apply { postRotate(90f * q) }, true)
    }

    fun crop(src: Bitmap, c: Crop): Bitmap {
        if (c.full) return src
        val (x, y, w, h) = c.pixels(src.width, src.height).let { listOf(it[0], it[1], it[2], it[3]) }
        return Bitmap.createBitmap(src, x, y, w, h)
    }

    /** The photo turned and cropped, as a new JPEG; the same [p] when nothing changed, null when it can't be decoded. */
    fun apply(p: Picked, quarterTurns: Int, c: Crop, quality: Int = 85): Picked? {
        if (((quarterTurns % 4) + 4) % 4 == 0 && c.full) return p
        val src = BitmapFactory.decodeByteArray(p.bytes, 0, p.bytes.size) ?: return null
        val out = crop(turn(src, quarterTurns), c)
        val bytes = ByteArrayOutputStream().also { out.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
        return Picked(bytes, p.name.substringBeforeLast('.') + ".jpg", "image/jpeg")
    }
}
