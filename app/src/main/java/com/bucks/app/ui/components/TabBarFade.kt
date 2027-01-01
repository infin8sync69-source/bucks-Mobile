package com.bucks.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush

/**
 * The floating tab bar with a soft fade behind it (social wave 1, Brief 5): lists scroll on under the glass bar, so the screen's own
 * background rises behind it and text never meets the bar's edge sharply. [fade] false (Home, where the map runs under the bar)
 * leaves the bar exactly as before. iOS: TabBarFade in App/Shell.swift.
 */
@Composable
fun FadedBottomBar(current: BottomTab, fade: Boolean, onSelect: (BottomTab) -> Unit) {
    val bg = MaterialTheme.colorScheme.background
    Box(if (fade) Modifier.background(Brush.verticalGradient(0f to bg.copy(alpha = 0f), 0.4f to bg.copy(alpha = 0.7f), 1f to bg.copy(alpha = 0.92f))) else Modifier) {
        BucksBottomBar(current, onSelect = onSelect)
    }
}
