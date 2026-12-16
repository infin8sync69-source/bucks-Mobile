package com.bucks.app.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.bucks.app.R

/** Maps bike, auto and car/cab kinds to bundled transparent studio WebP drawables; null uses vector fallback. */
fun vehicleDrawableName(kind: String): String? = when (kind.trim().uppercase()) {
    "BIKE", "SCOOTER", "MOTO", "TWO_WHEELER" -> "vehicle_bike"
    "AUTO", "RICKSHAW", "TUK_TUK", "AUTORICKSHAW" -> "vehicle_auto"
    "CAB", "CAR", "SEDAN", "HATCHBACK", "TAXI" -> "vehicle_cab"
    else -> null
}

private fun vehicleDrawableRes(kind: String): Int? = when (vehicleDrawableName(kind)) {
    "vehicle_bike" -> R.drawable.vehicle_bike
    "vehicle_auto" -> R.drawable.vehicle_auto
    "vehicle_cab" -> R.drawable.vehicle_cab
    else -> null
}

/**
 * Studio artwork for every vehicle kind across Ride, Delivery, Online, Activity,
 * and Fleet flows. Uses realistic studio PNG/WebP renders for bike, auto, and cab,
 * and bespoke Canvas vector artwork for commercial Phase 2 vehicles.
 */
@Composable
fun VehicleArtwork(
    kind: String,
    modifier: Modifier = Modifier,
    width: Dp = 72.dp,
    height: Dp = 52.dp,
    framed: Boolean = true,
) {
    val norm = kind.trim().uppercase()
    val res = vehicleDrawableRes(norm)
    val shape = RoundedCornerShape(14.dp)
    val boxMod = if (framed) {
        val topColor = when (norm) {
            "AUTO" -> Color(0xFFF0FAF3)
            "AMBULANCE" -> Color(0xFFFDF0F0)
            "TRACTOR", "CRANE" -> Color(0xFFFDF7E8)
            "BUS" -> Color(0xFFEDF5FF)
            else -> Color(0xFFF2F5F9)
        }
        modifier
            .size(width = width, height = height)
            .clip(shape)
            .background(Brush.linearGradient(listOf(topColor, Color.White.copy(alpha = 0.92f))))
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            .padding(if (res != null) 3.dp else 6.dp)
    } else {
        modifier.size(width = width, height = height)
    }
    Box(boxMod, contentAlignment = Alignment.Center) {
        if (res != null) {
            Image(
                painter = painterResource(res),
                contentDescription = null,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Fit,
            )
        } else {
            Canvas(Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            drawOval(
                color = Color.Black.copy(alpha = 0.12f),
                topLeft = Offset(w * 0.12f, h * 0.80f),
                size = Size(w * 0.76f, h * 0.14f)
            )
            when (norm) {
                "BIKE", "SCOOTER", "MOTO", "TWO_WHEELER" -> drawBike(w, h)
                "AUTO", "RICKSHAW", "TUK_TUK" -> drawAuto(w, h)
                "CAB", "CAR", "SEDAN", "HATCHBACK" -> drawCab(w, h)
                "PICKUP", "MINI_TRUCK", "TRUCK", "LORRY" -> drawTruck(w, h, heavy = norm == "TRUCK" || norm == "LORRY")
                "VAN", "TEMPO", "AMBULANCE", "DELIVERY_VAN" -> drawVan(w, h, isAmbulance = norm == "AMBULANCE")
                "BUS" -> drawBus(w, h)
                "TRACTOR" -> drawTractor(w, h)
                "CRANE", "EXCAVATOR", "HEAVY_EQUIPMENT" -> drawCrane(w, h)
                else -> drawCab(w, h)
            }
            }
        }
    }
}

private fun DrawScope.wheel(cx: Float, cy: Float, r: Float) {
    drawCircle(Color(0xFF1C2129), radius = r, center = Offset(cx, cy))
    drawCircle(Color(0xFFD1D9E6), radius = r * 0.52f, center = Offset(cx, cy))
    drawCircle(Color(0xFF474F5C), radius = r * 0.20f, center = Offset(cx, cy))
}

private fun DrawScope.drawBike(w: Float, h: Float) {
    val r = minOf(w, h) * 0.175f
    val wy = h * 0.72f
    wheel(w * 0.26f, wy, r)
    wheel(w * 0.75f, wy, r)

    val frame = Path().apply {
        moveTo(w * 0.26f, wy)
        lineTo(w * 0.45f, h * 0.52f)
        lineTo(w * 0.65f, h * 0.42f)
        lineTo(w * 0.75f, wy)
        moveTo(w * 0.65f, h * 0.42f)
        lineTo(w * 0.61f, h * 0.27f)
        lineTo(w * 0.69f, h * 0.26f)
    }
    drawPath(frame, Color(0xFF262B38), style = Stroke(maxOf(2.2f, h * 0.065f), cap = StrokeCap.Round, join = StrokeJoin.Round))

    val body = Path().apply {
        moveTo(w * 0.25f, h * 0.48f)
        quadraticBezierTo(w * 0.36f, h * 0.49f, w * 0.48f, h * 0.47f)
        quadraticBezierTo(w * 0.57f, h * 0.31f, w * 0.66f, h * 0.38f)
        lineTo(w * 0.55f, h * 0.59f)
        lineTo(w * 0.36f, h * 0.58f)
        close()
    }
    drawPath(body, Brush.linearGradient(listOf(Color(0xFF14171F), Color(0xFF384257)), Offset(w * 0.3f, h * 0.35f), Offset(w * 0.65f, h * 0.60f)))
    drawRoundRect(Color(0xFF404552), Offset(w * 0.25f, h * 0.43f), Size(w * 0.23f, h * 0.075f), CornerRadius(h * 0.035f))
    drawOval(Color(0xFFFFD647), Offset(w * 0.69f, h * 0.35f), Size(w * 0.09f, h * 0.09f))
}

private fun DrawScope.drawTruck(w: Float, h: Float, heavy: Boolean) {
    val bedTop = if (heavy) h * 0.22f else h * 0.33f
    val bedH = if (heavy) h * 0.43f else h * 0.32f
    drawRoundRect(
        Brush.verticalGradient(listOf(Color(0xFF3D5270), Color(0xFF26334A)), bedTop, bedTop + bedH),
        Offset(w * 0.10f, bedTop), Size(w * 0.49f, bedH), CornerRadius(4f)
    )
    val cab = Path().apply {
        moveTo(w * 0.61f, h * 0.29f)
        lineTo(w * 0.77f, h * 0.29f)
        lineTo(w * 0.87f, h * 0.48f)
        lineTo(w * 0.87f, h * 0.67f)
        lineTo(w * 0.61f, h * 0.67f)
        close()
    }
    drawPath(cab, Brush.verticalGradient(listOf(Color(0xFFF0F5FC), Color(0xFFC2CCDB)), h * 0.29f, h * 0.67f))
    drawPath(cab, Color(0xFF262E3D), style = Stroke(1.2f))

    val glass = Path().apply {
        moveTo(w * 0.65f, h * 0.34f)
        lineTo(w * 0.75f, h * 0.34f)
        lineTo(w * 0.83f, h * 0.47f)
        lineTo(w * 0.65f, h * 0.47f)
        close()
    }
    drawPath(glass, Color(0xFF8FBDE6))
    drawRoundRect(Color(0xFF1F242E), Offset(w * 0.10f, h * 0.64f), Size(w * 0.78f, h * 0.06f), CornerRadius(2f))

    val r = minOf(w, h) * 0.14f
    wheel(w * 0.25f, h * 0.73f, r)
    if (heavy) wheel(w * 0.44f, h * 0.73f, r)
    wheel(w * 0.74f, h * 0.73f, r)
}

private fun DrawScope.drawVan(w: Float, h: Float, isAmbulance: Boolean) {
    val shell = Path().apply {
        moveTo(w * 0.12f, h * 0.26f)
        lineTo(w * 0.71f, h * 0.26f)
        quadraticBezierTo(w * 0.84f, h * 0.32f, w * 0.88f, h * 0.52f)
        lineTo(w * 0.88f, h * 0.68f)
        lineTo(w * 0.12f, h * 0.68f)
        close()
    }
    drawPath(shell, Brush.verticalGradient(listOf(Color.White, Color(0xFFD4DEEB)), h * 0.26f, h * 0.68f))
    drawPath(shell, Color(0xFF262E3D), style = Stroke(1.3f))
    drawRect(if (isAmbulance) Color(0xFFDB292E) else Color(0xFF2973E0), Offset(w * 0.12f, h * 0.53f), Size(w * 0.76f, h * 0.055f))

    val wind = Path().apply {
        moveTo(w * 0.64f, h * 0.31f)
        lineTo(w * 0.74f, h * 0.31f)
        lineTo(w * 0.84f, h * 0.47f)
        lineTo(w * 0.64f, h * 0.47f)
        close()
    }
    drawPath(wind, Color(0xFF8CBDE6))

    if (isAmbulance) {
        drawRoundRect(Color(0xFFE62E2E), Offset(w * 0.57f, h * 0.19f), Size(w * 0.10f, h * 0.07f), CornerRadius(3f))
        drawRect(Color(0xFFDB292E), Offset(w * 0.33f, h * 0.33f), Size(w * 0.05f, h * 0.15f))
        drawRect(Color(0xFFDB292E), Offset(w * 0.28f, h * 0.38f), Size(w * 0.15f, h * 0.05f))
    } else {
        drawRoundRect(Color(0xFFADD1F0), Offset(w * 0.18f, h * 0.32f), Size(w * 0.41f, h * 0.15f), CornerRadius(3f))
    }

    val r = minOf(w, h) * 0.14f
    wheel(w * 0.27f, h * 0.72f, r)
    wheel(w * 0.73f, h * 0.72f, r)
}

private fun DrawScope.drawBus(w: Float, h: Float) {
    drawRoundRect(
        Brush.verticalGradient(listOf(Color(0xFF2970E0), Color(0xFF174AA6)), h * 0.22f, h * 0.69f),
        Offset(w * 0.09f, h * 0.22f), Size(w * 0.82f, h * 0.47f), CornerRadius(7f)
    )
    for (i in 0..3) {
        val wx = w * (0.14f + i * 0.18f)
        drawRoundRect(Color(0xFFC2E3FA), Offset(wx, h * 0.28f), Size(w * 0.14f, h * 0.18f), CornerRadius(3f))
    }
    drawRect(Color(0xFFFAC729), Offset(w * 0.09f, h * 0.52f), Size(w * 0.82f, h * 0.05f))
    val r = minOf(w, h) * 0.135f
    wheel(w * 0.25f, h * 0.72f, r)
    wheel(w * 0.75f, h * 0.72f, r)
}

private fun DrawScope.drawTractor(w: Float, h: Float) {
    drawRoundRect(Color(0xFFE68514), Offset(w * 0.45f, h * 0.39f), Size(w * 0.36f, h * 0.24f), CornerRadius(4f))
    drawRoundRect(Color(0xFFF5A31F), Offset(w * 0.20f, h * 0.21f), Size(w * 0.27f, h * 0.36f), CornerRadius(4f))
    drawRoundRect(Color(0xFF9ECCF0), Offset(w * 0.24f, h * 0.25f), Size(w * 0.19f, h * 0.18f), CornerRadius(2f))
    drawRoundRect(Color(0xFF333842), Offset(w * 0.68f, h * 0.24f), Size(w * 0.04f, h * 0.16f), CornerRadius(2f))
    wheel(w * 0.31f, h * 0.66f, minOf(w, h) * 0.20f)
    wheel(w * 0.74f, h * 0.73f, minOf(w, h) * 0.12f)
}

private fun DrawScope.drawCrane(w: Float, h: Float) {
    drawLine(Color(0xFFF0A814), Offset(w * 0.28f, h * 0.48f), Offset(w * 0.78f, h * 0.18f), strokeWidth = maxOf(3.5f, h * 0.09f), cap = StrokeCap.Round)
    drawLine(Color(0xFF38404D), Offset(w * 0.78f, h * 0.18f), Offset(w * 0.78f, h * 0.48f), strokeWidth = 1.5f)
    drawRoundRect(Color(0xFFF5AD1F), Offset(w * 0.16f, h * 0.46f), Size(w * 0.42f, h * 0.20f), CornerRadius(4f))
    drawRoundRect(Color(0xFF8FBFE6), Offset(w * 0.36f, h * 0.30f), Size(w * 0.20f, h * 0.18f), CornerRadius(3f))
    wheel(w * 0.26f, h * 0.72f, minOf(w, h) * 0.13f)
    wheel(w * 0.48f, h * 0.72f, minOf(w, h) * 0.13f)
}

/** A tyre with tread, a silver rim with five spokes and a hub, lit from above (Auto and Cab, QA BUG-051). */
private fun DrawScope.realWheel(cx: Float, cy: Float, r: Float) {
    val c = Offset(cx, cy)
    drawCircle(Color(0xFF15181D), radius = r, center = c)
    drawCircle(Color(0xFF3A3F47), radius = r * 0.86f, center = c, style = Stroke(maxOf(0.8f, r * 0.08f)))
    drawCircle(Brush.verticalGradient(listOf(Color(0xFFEEF2F6), Color(0xFF9AA4B1)), cy - r * 0.56f, cy + r * 0.56f), radius = r * 0.56f, center = c)
    for (i in 0 until 5) { val a = Math.toRadians(i * 72.0 - 90.0); drawLine(Color(0xFF6B7380), c, Offset(cx + (r * 0.5f * kotlin.math.cos(a)).toFloat(), cy + (r * 0.5f * kotlin.math.sin(a)).toFloat()), strokeWidth = maxOf(0.8f, r * 0.12f), cap = StrokeCap.Round) }
    drawCircle(Color(0xFF4A515C), radius = r * 0.18f, center = c)
}

private fun DrawScope.drawAuto(w: Float, h: Float) {
    realWheel(w * 0.3f, h * 0.79f, h * 0.11f)
    realWheel(w * 0.8f, h * 0.79f, h * 0.11f)
    drawPath(Path().apply { moveTo(w * 0.12f, h * 0.5f); lineTo(w * 0.7f, h * 0.48f); lineTo(w * 0.8f, h * 0.44f); quadraticBezierTo(w * 0.87f, h * 0.45f, w * 0.88f, h * 0.52f); lineTo(w * 0.88f, h * 0.66f); quadraticBezierTo(w * 0.87f, h * 0.7f, w * 0.83f, h * 0.7f); lineTo(w * 0.14f, h * 0.72f); quadraticBezierTo(w * 0.1f, h * 0.66f, w * 0.12f, h * 0.5f); close() }, Brush.verticalGradient(listOf(Color(0xFF1FA35C), Color(0xFF0D6B3A)), h * 0.44f, h * 0.72f))
    drawPath(Path().apply { moveTo(w * 0.71f, h * 0.73f); quadraticBezierTo(w * 0.8f, h * 0.62f, w * 0.89f, h * 0.71f); lineTo(w * 0.89f, h * 0.73f); close() }, Color(0xFF0B5A31))
    drawPath(Path().apply { moveTo(w * 0.15f, h * 0.55f); lineTo(w * 0.8f, h * 0.5f) }, Color(0x59FFFFFF), style = Stroke(maxOf(1f, h * 0.025f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.22f, h * 0.28f); quadraticBezierTo(w * 0.22f, h * 0.23f, w * 0.28f, h * 0.23f); lineTo(w * 0.62f, h * 0.23f); lineTo(w * 0.64f, h * 0.46f); lineTo(w * 0.22f, h * 0.49f); close() }, Color(0xFF1C2621))
    drawRoundRect(Color(0xFF6E1B1B), Offset(w * 0.24f, h * 0.3f), Size(w * 0.06f, h * 0.15f), CornerRadius(h * 0.02f))
    drawRoundRect(Color(0xFF8C2424), Offset(w * 0.26f, h * 0.41f), Size(w * 0.28f, h * 0.06f), CornerRadius(h * 0.02f))
    drawPath(Path().apply { moveTo(w * 0.63f, h * 0.34f); lineTo(w * 0.71f, h * 0.37f) }, Color(0xFF2A2F38), style = Stroke(maxOf(1f, h * 0.035f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.13f, h * 0.52f); quadraticBezierTo(w * 0.11f, h * 0.2f, w * 0.3f, h * 0.15f); lineTo(w * 0.7f, h * 0.15f); quadraticBezierTo(w * 0.8f, h * 0.17f, w * 0.81f, h * 0.28f); lineTo(w * 0.82f, h * 0.44f); lineTo(w * 0.78f, h * 0.45f); lineTo(w * 0.77f, h * 0.3f); quadraticBezierTo(w * 0.75f, h * 0.22f, w * 0.68f, h * 0.22f); lineTo(w * 0.3f, h * 0.22f); quadraticBezierTo(w * 0.2f, h * 0.25f, w * 0.2f, h * 0.51f); close() }, Brush.verticalGradient(listOf(Color(0xFFFFD53F), Color(0xFFE5A90E)), h * 0.15f, h * 0.52f))
    drawPath(Path().apply { moveTo(w * 0.3f, h * 0.15f); lineTo(w * 0.7f, h * 0.15f) }, Color(0xE6FFF2B0), style = Stroke(maxOf(1f, h * 0.03f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.66f, h * 0.23f); lineTo(w * 0.75f, h * 0.25f); lineTo(w * 0.77f, h * 0.43f); lineTo(w * 0.66f, h * 0.45f); close() }, Brush.verticalGradient(listOf(Color(0xFFCFE6F7), Color(0xFF6E93B8)), h * 0.23f, h * 0.45f))
    drawOval(Color(0xFFFFF4C2), Offset(w * 0.85f, h * 0.46f), Size(w * 0.05f, h * 0.075f))
    drawRoundRect(Color(0xFF23272E), Offset(w * 0.14f, h * 0.69f), Size(w * 0.72f, h * 0.025f), CornerRadius(h * 0.012f))
}

private fun DrawScope.drawCab(w: Float, h: Float) {
    drawPath(Path().apply { moveTo(w * 0.06f, h * 0.58f); quadraticBezierTo(w * 0.07f, h * 0.5f, w * 0.16f, h * 0.48f); lineTo(w * 0.3f, h * 0.46f); lineTo(w * 0.7f, h * 0.46f); quadraticBezierTo(w * 0.86f, h * 0.47f, w * 0.93f, h * 0.55f); quadraticBezierTo(w * 0.95f, h * 0.6f, w * 0.94f, h * 0.68f); lineTo(w * 0.06f, h * 0.68f); close() }, Brush.verticalGradient(listOf(Color(0xFFFFFFFF), Color(0xFFCDD5E0)), h * 0.46f, h * 0.68f))
    drawPath(Path().apply { moveTo(w * 0.06f, h * 0.58f); quadraticBezierTo(w * 0.07f, h * 0.5f, w * 0.16f, h * 0.48f); lineTo(w * 0.3f, h * 0.46f); lineTo(w * 0.7f, h * 0.46f); quadraticBezierTo(w * 0.86f, h * 0.47f, w * 0.93f, h * 0.55f); quadraticBezierTo(w * 0.95f, h * 0.6f, w * 0.94f, h * 0.68f); lineTo(w * 0.06f, h * 0.68f); close() }, Color(0xFF3A4252), style = Stroke(maxOf(1f, h * 0.03f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.27f, h * 0.47f); lineTo(w * 0.37f, h * 0.27f); quadraticBezierTo(w * 0.39f, h * 0.25f, w * 0.43f, h * 0.25f); lineTo(w * 0.6f, h * 0.25f); quadraticBezierTo(w * 0.64f, h * 0.25f, w * 0.67f, h * 0.28f); lineTo(w * 0.78f, h * 0.47f); close() }, Brush.verticalGradient(listOf(Color(0xFFF7F9FC), Color(0xFFDDE3EC)), h * 0.25f, h * 0.47f))
    drawPath(Path().apply { moveTo(w * 0.27f, h * 0.47f); lineTo(w * 0.37f, h * 0.27f); quadraticBezierTo(w * 0.39f, h * 0.25f, w * 0.43f, h * 0.25f); lineTo(w * 0.6f, h * 0.25f); quadraticBezierTo(w * 0.64f, h * 0.25f, w * 0.67f, h * 0.28f); lineTo(w * 0.78f, h * 0.47f) }, Color(0xFF3A4252), style = Stroke(maxOf(1f, h * 0.03f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.31f, h * 0.46f); lineTo(w * 0.39f, h * 0.3f); lineTo(w * 0.51f, h * 0.3f); lineTo(w * 0.51f, h * 0.46f); close() }, Brush.verticalGradient(listOf(Color(0xFFB3D3EE), Color(0xFF4C6C93)), h * 0.3f, h * 0.46f))
    drawPath(Path().apply { moveTo(w * 0.54f, h * 0.3f); lineTo(w * 0.62f, h * 0.3f); quadraticBezierTo(w * 0.64f, h * 0.3f, w * 0.66f, h * 0.33f); lineTo(w * 0.74f, h * 0.46f); lineTo(w * 0.54f, h * 0.46f); close() }, Brush.verticalGradient(listOf(Color(0xFFB3D3EE), Color(0xFF4C6C93)), h * 0.3f, h * 0.46f))
    drawPath(Path().apply { moveTo(w * 0.4f, h * 0.32f); lineTo(w * 0.35f, h * 0.42f) }, Color(0x8CFFFFFF), style = Stroke(maxOf(1f, h * 0.03f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.1f, h * 0.55f); lineTo(w * 0.9f, h * 0.55f) }, Color(0xB2FFFFFF), style = Stroke(maxOf(1f, h * 0.025f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawPath(Path().apply { moveTo(w * 0.525f, h * 0.48f); lineTo(w * 0.525f, h * 0.66f) }, Color(0xFF9AA4B3), style = Stroke(maxOf(1f, h * 0.025f), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawRoundRect(Color(0xFF8C96A6), Offset(w * 0.42f, h * 0.51f), Size(w * 0.05f, h * 0.02f), CornerRadius(h * 0.01f))
    drawRoundRect(Color(0xFF8C96A6), Offset(w * 0.62f, h * 0.51f), Size(w * 0.05f, h * 0.02f), CornerRadius(h * 0.01f))
    drawOval(Color(0xFF3A4252), Offset(w * 0.73f, h * 0.42f), Size(w * 0.045f, h * 0.035f))
    drawCircle(Color(0xFF1E232B), radius = h * 0.17f, center = Offset(w * 0.25f, h * 0.68f))
    drawCircle(Color(0xFF1E232B), radius = h * 0.17f, center = Offset(w * 0.76f, h * 0.68f))
    realWheel(w * 0.25f, h * 0.7f, h * 0.14f)
    realWheel(w * 0.76f, h * 0.7f, h * 0.14f)
    drawPath(Path().apply { moveTo(w * 0.87f, h * 0.52f); lineTo(w * 0.93f, h * 0.55f); lineTo(w * 0.935f, h * 0.585f); lineTo(w * 0.86f, h * 0.575f); close() }, Color(0xFFFFF1A8))
    drawRoundRect(Color(0xFFD93636), Offset(w * 0.055f, h * 0.53f), Size(w * 0.03f, h * 0.05f), CornerRadius(h * 0.01f))
    drawRoundRect(Color(0xFFB8C0CC), Offset(w * 0.05f, h * 0.63f), Size(w * 0.1f, h * 0.04f), CornerRadius(h * 0.015f))
    drawRoundRect(Color(0xFFB8C0CC), Offset(w * 0.85f, h * 0.62f), Size(w * 0.1f, h * 0.04f), CornerRadius(h * 0.015f))
    drawRoundRect(Color(0xFFFFD000), Offset(w * 0.895f, h * 0.595f), Size(w * 0.045f, h * 0.03f), CornerRadius(h * 0.005f))
    drawRoundRect(Color(0xFFFFC21F), Offset(w * 0.44f, h * 0.18f), Size(w * 0.14f, h * 0.07f), CornerRadius(h * 0.02f))
    drawPath(Path().apply { moveTo(w * 0.44f, h * 0.25f); lineTo(w * 0.58f, h * 0.25f) }, Color(0xFF7A5A00), style = Stroke(maxOf(1f, h * 0.02f), cap = StrokeCap.Round, join = StrokeJoin.Round))
}
