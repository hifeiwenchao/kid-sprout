package com.feiwenchao.kidsprout

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.PorterDuff
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayOutputStream
import java.io.DataInputStream

// Only read the URI granted by the system picker. Decode at a bounded resolution
// and re-encode pixels so filenames, GPS coordinates and EXIF never enter the form.
internal fun prepareScreenshot(resolver: ContentResolver, uri: Uri): FeedbackScreenshot {
    fun open() = requireNotNull(resolver.openInputStream(uri)).buffered()
    resolver.openAssetFileDescriptor(uri, "r")?.use { require(it.length <= 32 * 1024 * 1024) }
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    open().use { BitmapFactory.decodeStream(it, null, options) }
    require(options.outWidth > 0 && options.outHeight > 0)
    val transform = open().use { stream ->
        when (options.outMimeType) {
            "image/jpeg" -> {
                val exif = ExifInterface(stream)
                Matrix().apply {
                    if (exif.isFlipped) setScale(-1f, 1f)
                    postRotate(exif.rotationDegrees.toFloat())
                }.takeUnless { it.isIdentity }
            }
            "image/png" -> {
                // APNG has an animation control chunk before the first image data chunk.
                val png = DataInputStream(stream)
                png.readLong()
                while (true) {
                    val length = png.readInt()
                    val type = png.readInt()
                    require(type != 0x6163544c && length in 0..32 * 1024 * 1024) // acTL
                    if (type == 0x49444154) break // IDAT
                    require(png.skipBytes(length + 4) == length + 4)
                }
                null
            }
            "image/webp" -> {
                val webp = DataInputStream(stream)
                require(webp.skipBytes(12) == 12)
                if (webp.readInt() == 0x56503858) { // VP8X
                    webp.readInt()
                    require(webp.readUnsignedByte() and 2 == 0)
                }
                null
            }
            else -> throw IllegalArgumentException()
        }
    }
    val longest = maxOf(options.outWidth, options.outHeight)
    options.inJustDecodeBounds = false
    options.inMutable = true
    options.inSampleSize = 1
    while (longest / options.inSampleSize > 2560) options.inSampleSize *= 2
    val decoded = requireNotNull(open().use { BitmapFactory.decodeStream(it, null, options) })
    if (decoded.hasAlpha()) {
        Canvas(decoded).drawColor(Color.WHITE, PorterDuff.Mode.DST_OVER)
        decoded.setHasAlpha(false)
    }
    val image = if (transform == null) decoded else {
        Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, transform, true).also {
            if (it !== decoded) decoded.recycle()
        }
    }
    try {
        require(image.width <= 8192 && image.height <= 8192 && image.width.toLong() * image.height <= 20_000_000)
        val output = ByteArrayOutputStream()
        for (quality in listOf(90, 75, 55)) {
            output.reset()
            if (image.compress(Bitmap.CompressFormat.JPEG, quality, output) && output.size() in 1..5 * 1024 * 1024) {
                return FeedbackScreenshot(output.toByteArray())
            }
        }
        throw IllegalArgumentException()
    } finally {
        image.recycle()
    }
}
