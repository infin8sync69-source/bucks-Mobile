package com.bucks.app.ui.components

import android.content.Context
import android.graphics.Bitmap
import com.bucks.app.R
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter

/** QR codes Bucks shows and reads. The prefix says what a scanned code is for. */
object BucksQr {
    private const val ID = "bucks:id:"; private const val REC = "bucks:rec:"; private const val REF = "bucks:ref:"
    private val UUID_RE = Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
    const val PLAY_STORE_URL = "https://play.google.com/store/apps/details?id=com.bucks.app&pcampaignid=web_share"
    private val REF_QUERY_RE = Regex("""(?:^|[?&])ref=([A-Za-z0-9-]+)""", RegexOption.IGNORE_CASE)
    private val REFERRER_PARAM_RE = Regex("""[?&]referrer=([^&#]+)""", RegexOption.IGNORE_CASE)
    private fun extractRef(raw: String): String? {
        REF_QUERY_RE.find(raw)?.groupValues?.getOrNull(1)?.let { return it }
        val encoded = REFERRER_PARAM_RE.find(raw)?.groupValues?.getOrNull(1) ?: return null
        val decoded = runCatching { java.net.URLDecoder.decode(encoded, "UTF-8") }.getOrNull() ?: return null
        return REF_QUERY_RE.find(decoded)?.groupValues?.getOrNull(1)
    }
    fun forBucksId(code: String) = ID + code.uppercase()
    fun forRecommendation(token: String) = REC + token
    fun forReferral(uuid: String) = REF + uuid.trim().lowercase()
    fun referralUrl(uuid: String): String {
        val clean = uuid.trim().lowercase()
        if (clean.isBlank()) return PLAY_STORE_URL
        val refParam = java.net.URLEncoder.encode("ref=$clean", "UTF-8")
        return "$PLAY_STORE_URL&referrer=$refParam"
    }
    sealed interface Scanned {
        data class BucksId(val code: String) : Scanned
        data class Recommendation(val token: String) : Scanned
        data class Referral(val ref: String) : Scanned
        data class Upi(val uri: String) : Scanned
        data class Other(val raw: String) : Scanned
    }
    fun parse(raw: String): Scanned {
        val t = raw.trim()
        extractRef(t)?.let { return Scanned.Referral(it) }
        return when {
            t.startsWith(REF, ignoreCase = true) -> Scanned.Referral(t.substring(REF.length).trim())
            t.startsWith(ID, ignoreCase = true) -> Scanned.BucksId(t.substring(ID.length).trim().uppercase())
            t.startsWith(REC, ignoreCase = true) -> Scanned.Recommendation(t.substring(REC.length).trim())
            t.startsWith("upi://pay", ignoreCase = true) -> Scanned.Upi(t)
            UUID_RE.matches(t) -> Scanned.Referral(t.lowercase())
            else -> Scanned.Other(t)
        }
    }
    /** A typed Bucks ID: 8 characters, no I/L/O/U, case-insensitive. */
    fun looksLikeBucksId(s: String) = Regex("^[0-9A-HJKMNP-TV-Z]{8}$").matches(s.trim().uppercase())
    /** True when [s] looks like a UUID, Bucks ID, campaign code, referral QR, or join URL. */
    fun looksLikeReferral(s: String): Boolean {
        val t = s.trim()
        if (t.isEmpty()) return false
        if (extractRef(t) != null) return true
        val body = when {
            t.startsWith(REF, true) -> t.substring(REF.length).trim()
            t.startsWith(ID, true) -> t.substring(ID.length).trim()
            else -> t
        }
        return UUID_RE.matches(body) || Regex("^[0-9A-Za-z]{6,12}$").matches(body.replace(" ", "").replace("-", ""))
    }
}

fun qrBitmap(text: String, size: Int = 640): Bitmap {
    val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size, mapOf(EncodeHintType.MARGIN to 1))
    val px = IntArray(size * size) { i -> if (m[i % size, i / size]) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
    return Bitmap.createBitmap(px, size, size, Bitmap.Config.RGB_565)
}

/** A Code 128 barcode of [text] (the Bucks ID card's strip), black on white, [w] x [h] pixels. */
fun barcodeBitmap(text: String, w: Int = 900, h: Int = 180): Bitmap {
    val m = com.google.zxing.oned.Code128Writer().encode(text, BarcodeFormat.CODE_128, w, h, mapOf(EncodeHintType.MARGIN to 0))
    val px = IntArray(m.width * m.height) { i -> if (m[i % m.width, i / m.width]) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
    return Bitmap.createBitmap(px, m.width, m.height, Bitmap.Config.RGB_565)
}

/** Opens Google's built-in code scanner (no camera permission or extra screen of our own). */
fun scanQr(ctx: Context, onResult: (String) -> Unit, onError: (String) -> Unit) {
    val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE, Barcode.FORMAT_CODE_128).enableAutoZoom().build()
    val scanner = GmsBarcodeScanning.getClient(ctx, options)
    // The scanner module downloads on first use; ask for it up front so the first scan doesn't fail silently.
    ModuleInstall.getClient(ctx).installModules(ModuleInstallRequest.newBuilder().addApi(scanner).build())
    scanner.startScan().addOnSuccessListener { b -> b.rawValue?.let(onResult) ?: onError(com.bucks.app.data.Str.get(R.string.g3_qr_unreadable)) }
        .addOnCanceledListener { }
        .addOnFailureListener { onError(com.bucks.app.data.Str.get(R.string.g3_qr_no_scanner)) }
}
