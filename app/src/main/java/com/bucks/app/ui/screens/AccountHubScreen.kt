package com.bucks.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes

/**
 * The account hub (board "You", owner feedback on 1.1.0): opened from the avatar at the top left of the You tab, which itself stays the
 * public profile. A dark Bucks Pro ID card (name, "Bucks Pro · Verified", the Pro ID, Show QR), tiles for My listings, Orders and
 * Payment QR, then the Pro rows (Add a vehicle, Add your skills, Create a business profile, Jobs and applications, Invites with the
 * count, Recommend a local) and Trip safety and Help. Every row opens a screen that already exists.
 */
@Composable
fun AccountHubScreen(vm: BucksViewModel, onBack: () -> Unit, onOpen: (String) -> Unit) {
    val me = vm.social.me; val m = vm.myListings
    LaunchedEffect(me?.id) { if (me != null) { m.refresh(); m.refreshInvites() } }
    val name = me?.name?.ifBlank { null } ?: vm.state.value.user?.name.orEmpty()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().padding(horizontal = Gutter).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            GlassBackButton(onBack)
            Text(stringResource(R.string.g4_tab_profile), style = MaterialTheme.typography.displaySmall, modifier = Modifier.weight(1f).padding(start = 12.dp).semantics { heading() })
            GlassIconButton(Icons.Outlined.Settings, stringResource(R.string.gl_cd_settings)) { onOpen(Routes.SETTINGS) }
        }
        // The Bucks Pro ID card: dark on purpose (it reads as a card), white text on #1E1A26 is above 14:1.
        val card = Color(0xFF1E1A26)
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(card).clickable(role = Role.Button, onClickLabel = stringResource(R.string.g3_cd_open_pro_id)) { onOpen(Routes.BUCKS_ID) }.padding(12.dp)) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Color.White.copy(alpha = 0.10f)).border(1.dp, Color.White.copy(alpha = 0.25f), RoundedCornerShape(20.dp)).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(18.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(52.dp).clip(CircleShape).background(Color.White), contentAlignment = Alignment.Center) { Text(initials(name.ifBlank { "?" }), style = MaterialTheme.typography.titleLarge, color = card) }
                    Column(Modifier.padding(start = 12.dp)) {
                        Text(name, style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold), color = Color.White)
                        Text(stringResource(R.string.gl_hub_pro_verified), style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.9f))
                    }
                }
                Row(verticalAlignment = Alignment.Bottom) {
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(R.string.gl_hub_pro_id).uppercase(), style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.85f))
                        Text(me?.shortCode?.let { pretty(it) } ?: "—", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold), color = Color.White)
                    }
                    Box(Modifier.heightIn(min = 36.dp).clip(CircleShape).background(Color.White).clickable(role = Role.Button) { onOpen(Routes.BUCKS_ID) }.padding(horizontal = 14.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                        Text(stringResource(R.string.gl_hub_show_qr), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold), color = card) }
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            HubTile(Icons.Outlined.GridView, stringResource(R.string.gl_hub_listings), Modifier.weight(1f)) { onOpen(Routes.MY_LISTINGS) }
            HubTile(Icons.Outlined.ShoppingBag, stringResource(R.string.gl_hub_orders), Modifier.weight(1f)) { onOpen(Routes.MY_ORDERS) }
            HubTile(Icons.Outlined.QrCode2, stringResource(R.string.g2_set_payment_qr), Modifier.weight(1f)) { onOpen(Routes.PAYMENT_QR) }
        }
        HubGroup(listOf(
            Triple(stringResource(R.string.gl_hub_add_vehicle), null, Routes.MY_VEHICLES),
            Triple(stringResource(R.string.gl_hub_add_skills), null, Routes.listingEdit(null, "SKILL")),
            Triple(stringResource(R.string.gl_hub_create_business), null, Routes.listingEdit(null, "BUSINESS")),
            Triple(stringResource(R.string.gl_hub_jobs), null, Routes.MY_APPLICATIONS),
            Triple(stringResource(R.string.gl_hub_invites), m.pendingCount.takeIf { it > 0 }, Routes.INVITES),
            Triple(stringResource(R.string.gl_hub_recommend), null, Routes.RECOMMEND_SCAN)), onOpen)
        HubGroup(listOf(Triple(stringResource(R.string.gl_hub_safety), null, Routes.SAFETY_CENTER), Triple(stringResource(R.string.gl_hub_help), null, Routes.HELP)), onOpen)
    }
}

@Composable
private fun HubTile(icon: ImageVector, label: String, modifier: Modifier, onClick: () -> Unit) =
    Column(modifier.heightIn(min = 76.dp).clip(RoundedCornerShape(20.dp)).background(MaterialTheme.colorScheme.surface).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 12.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(icon, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.onSurface)
        Text(label, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold), maxLines = 2)
    }

@Composable
private fun HubGroup(rows: List<Triple<String, Int?, String>>, onOpen: (String) -> Unit) =
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.surface)) {
        rows.forEachIndexed { i, (label, badge, route) ->
            if (i > 0) HorizontalDivider(Modifier.padding(start = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(role = Role.Button) { onOpen(route) }.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(label, style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.SemiBold), modifier = Modifier.weight(1f))
                if (badge != null) Box(Modifier.clip(RoundedCornerShape(10.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(horizontal = 8.dp, vertical = 2.dp)) { Text("$badge", style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold)) }
                else Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
