package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import org.junit.Assert.assertTrue
import org.junit.Test

/** Exercise the real JPEG path with a synthetic screen. No projection consent or vehicle required. */
class NiuBleScreenCropTest {
    @Test fun selectedRegionIsFittedOnceWithoutExposingTheRestOfTheScreen() {
        val source = Bitmap.createBitmap(320, 640, Bitmap.Config.ARGB_8888)
        source.eraseColor(Color.RED)
        val player = Rect(32, 64, 288, 192)
        Canvas(source).drawRect(player, Paint().apply { color = Color.GREEN })
        fun render(region: Rect): Bitmap {
            val ready = niuBlePrepareNavigationImage(source, NiuBleSettings(), screenRect = region)
                as NiuBleImagePreparation.Ready
            val bytes = ready.image.jpeg
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        }
        val crop = render(player)
        val original = render(Rect(0, 0, source.width, source.height))
        try {
            // A 2:1 player on a 345x255 dashboard has black horizontal margins.
            assertTrue(Color.green(crop.getPixel(172, 127)) > 200)
            assertTrue(Color.green(crop.getPixel(12, 127)) > 200)
            assertTrue(Color.green(crop.getPixel(172, 10)) < 30)
            assertTrue(Color.red(crop.getPixel(172, 10)) < 30)
            // Full portrait capture retains both the player and the lower red area.
            assertTrue(Color.green(original.getPixel(172, 52)) > 200)
            assertTrue(Color.red(original.getPixel(172, 220)) > 200)
            assertTrue(Color.red(original.getPixel(12, 127)) < 30)
        } finally {
            crop.recycle()
            original.recycle()
            source.recycle()
        }
    }
}
