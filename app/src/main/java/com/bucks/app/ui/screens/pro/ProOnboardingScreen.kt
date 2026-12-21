package com.bucks.app.ui.screens.pro

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Handyman
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Storefront
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.BucksTopBar
import com.bucks.app.ui.components.ContentColumn
import com.bucks.app.ui.components.Gutter
import com.bucks.app.ui.components.Muted

/**
 * Simplified V1 Business onboarding, reached from the You hub (top-left profile icon on Home).
 * Focuses solely on creating a Business page for Products or Services with zero extra setup detours.
 * Never shows a price (Google Play payments policy); licence status lives in Bucks ID.
 */
@Composable
fun ProOnboardingScreen(
    @Suppress("UNUSED_PARAMETER") vm: BucksViewModel,
    onBack: () -> Unit,
    onProducts: () -> Unit,
    onServices: () -> Unit,
    onBucksId: () -> Unit,
) {
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.pro_onb_title), onBack = onBack)
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.padding(top = 4.dp, bottom = 6.dp)) {
                Text(
                    stringResource(R.string.pro_onb_head),
                    style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.SemiBold),
                    modifier = Modifier.semantics { heading() },
                )
                Muted(stringResource(R.string.pro_onb_sub), Modifier.padding(top = 6.dp))
            }

            Option(
                Icons.Rounded.Storefront,
                stringResource(R.string.pro_onb_business),
                stringResource(R.string.pro_onb_business_sub),
                onProducts,
            )
            Option(
                Icons.Rounded.Handyman,
                stringResource(R.string.pro_onb_skill),
                stringResource(R.string.pro_onb_skill_sub),
                onServices,
            )

            Muted(stringResource(R.string.pro_onb_s3_sub), Modifier.padding(top = 12.dp))
            Option(
                Icons.Rounded.QrCode2,
                stringResource(R.string.pro_onb_s3_cta),
                null,
                onBucksId,
            )
        }
    }
}

@Composable
private fun Option(icon: ImageVector, title: String, sub: String?, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .clickable(onClick = onClick)
            .padding(16.dp).heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
            if (sub != null) Muted(sub, Modifier.padding(top = 2.dp))
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
