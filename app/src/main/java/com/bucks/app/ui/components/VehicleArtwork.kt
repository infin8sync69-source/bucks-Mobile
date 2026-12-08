package com.bucks.app.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Bespoke multi-tone vector artwork for every vehicle kind across Ride, Parcel,
 * and Fleet flows — avoids >1 MB bundled images or expiring remote Stitch URLs.
 */
@Composable
fun VehicleArtwork(
    kind: String,
    modifier: Modifier = Modifier,
    width: Dp = 72.dp,
    height: Dp = 52.dp,
) {
    val norm = kind.trim().uppercase()
    val topColor = when (norm) {
        "AUTO" -> Color(0xFFF0FAF3)
        "AMBULANCE" -> Color(0xFFFDF0F0)
        "TRACTOR", "CRANE" -> Color(0xFFFDF7E8)
        "BUS" -> Color(0xFFEDF5FF)
        else -> Color(0xFFF2F5F9)
    }
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier
            .size(width = width, height = height)
            .clip(shape)
            .background(Brush.linearGradient(listOf(topColor, Color.White.copy(alpha = 0.92f))))
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            .padding(6.dp)
    ) {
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

private fun DrawScope.drawAuto(w: Float, h: Float) {
    val r = minOf(w, h) * 0.145f
    val wy = h * 0.74f
    wheel(w * 0.25f, wy, r)
    wheel(w * 0.75f, wy, r)

    val canopy = Path().apply {
        moveTo(w * 0.18f, h * 0.50f)
        quadraticBezierTo(w * 0.18f, h * 0.24f, w * 0.28f, h * 0.20f)
        lineTo(w * 0.67f, h * 0.20f)
        quadraticBezierTo(w * 0.76f, h * 0.24f, w * 0.78f, h * 0.48f)
        close()
    }
    drawPath(canopy, Brush.verticalGradient(listOf(Color(0xFF128F52), Color(0xFF0A6B3D)), h * 0.20f, h * 0.50f))
    drawRoundRect(Color(0xFFD1E6F2), Offset(w * 0.27f, h * 0.27f), Size(w * 0.34f, h * 0.22f), CornerRadius(h * 0.04f))

    val apron = Path().apply {
        moveTo(w * 0.16f, h * 0.50f)
        lineTo(w * 0.79f, h * 0.48f)
        quadraticBezierTo(w * 0.85f, h * 0.56f, w * 0.84f, h * 0.68f)
        lineTo(w * 0.17f, h * 0.68f)
        close()
    }
    drawPath(apron, Brush.verticalGradient(listOf(Color(0xFFFACC1F), Color(0xFFE6AB0F)), h * 0.48f, h * 0.68f))
    drawOval(Color(0xFFFFF2B2), Offset(w * 0.79f, h * 0.53f), Size(w * 0.06f, h * 0.08f))
}

private fun DrawScope.drawCab(w: Float, h: Float) {
    val roof = Path().apply {
        moveTo(w * 0.25f, h * 0.48f)
        lineTo(w * 0.36f, h * 0.25f)
        lineTo(w * 0.61f, h * 0.25f)
        lineTo(w * 0.73f, h * 0.48f)
        close()
    }
    drawPath(roof, Color(0xFF212633))

    val glass = Path().apply {
        moveTo(w * 0.29f, h * 0.46f)
        lineTo(w * 0.38f, h * 0.29f)
        lineTo(w * 0.59f, h * 0.29f)
        lineTo(w * 0.69f, h * 0.46f)
        close()
    }
    drawPath(glass, Brush.linearGradient(listOf(Color(0xFF9EC7EB), Color(0xFF52759E)), Offset(w * 0.3f, h * 0.28f), Offset(w * 0.7f, h * 0.46f)))

    val body = Path().apply {
        moveTo(w * 0.11f, h * 0.53f)
        quadraticBezierTo(w * 0.15f, h * 0.47f, w * 0.24f, h * 0.46f)
        lineTo(w * 0.74f, h * 0.46f)
        quadraticBezierTo(w * 0.85f, h * 0.48f, w * 0.89f, h * 0.56f)
        lineTo(w * 0.89f, h * 0.69f)
        lineTo(w * 0.11f, h * 0.69f)
        close()
    }
    drawPath(body, Brush.verticalGradient(listOf(Color(0xFFF5F7FC), Color(0xFFC7D1E0)), h * 0.45f, h * 0.70f))
    drawPath(body, Color(0xFF242938), style = Stroke(1.3f))
    drawRoundRect(Color(0xFFFAC21F), Offset(w * 0.43f, h * 0.19f), Size(w * 0.12f, h * 0.065f), CornerRadius(3f))
    drawRoundRect(Color(0xFFFFEB7A), Offset(w * 0.83f, h * 0.54f), Size(w * 0.06f, h * 0.07f), CornerRadius(2f))
    drawRoundRect(Color(0xFFE03838), Offset(w * 0.11f, h * 0.54f), Size(w * 0.045f, h * 0.06f), CornerRadius(2f))

    val r = minOf(w, h) * 0.145f
    wheel(w * 0.27f, h * 0.72f, r)
    wheel(w * 0.73f, h * 0.72f, r)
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
