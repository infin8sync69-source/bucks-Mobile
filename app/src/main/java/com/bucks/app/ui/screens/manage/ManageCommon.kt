package com.bucks.app.ui.screens.manage

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import coil.compose.SubcomposeAsyncImage
import com.bucks.app.data.Backend
import com.bucks.app.data.ListingRow
import com.bucks.app.data.Picked
import com.bucks.app.data.Upload
import com.bucks.app.data.listingPhoto
import com.bucks.app.ui.MyListings
import com.bucks.app.ui.PageType
import com.bucks.app.ui.PageTypes
import com.bucks.app.ui.components.*
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import java.io.ByteArrayOutputStream
import com.bucks.app.R
import androidx.compose.ui.res.stringResource
import com.bucks.app.data.Str

/* Shared bits for the Manage screens: category lists, details helpers, small composables. */

/** Every category a business can pick, across its service (ui/Services.kt SERVICE_CATALOG). Pharmacy is left out on purpose: selling medicines online needs its own licensing. */
internal val BUSINESS_CATEGORIES = com.bucks.app.ui.BUSINESS_SERVICES.flatMap { com.bucks.app.ui.serviceDef(it)!!.categories }
internal val SKILL_CATEGORIES = listOf("Plumber", "Electrician", "Tutor", "Doctor", "Carpenter", "Painter", "Cleaner", "Driver", "Designer", "Software developer", "Other")
internal val LANGUAGES = listOf("Kannada", "English", "Hindi", "Tamil", "Telugu", "Malayalam", "Urdu")
internal val LEVELS = listOf("Amateur", "Intermediate", "Expert")
internal val UNITS = listOf("1 kg", "500 g", "1 piece", "1 plate", "1 litre", "per hour", "per visit", "per day")
internal val VEHICLE_KINDS: List<Pair<String, String>> get() = listOf("BIKE" to Str.get(R.string.g6_vk_bike_delivery), "AUTO" to Str.get(R.string.g6_vk_auto), "CAB" to Str.get(R.string.g6_vk_cab))
internal val NEEDED: Int get() = MyListings.NEEDED

internal fun JsonObject.str(k: String): String = (this[k] as? JsonPrimitive)?.contentOrNull ?: ""
internal fun JsonObject.bool(k: String): Boolean = (this[k] as? JsonPrimitive)?.booleanOrNull ?: false
internal fun JsonObject.int(k: String): Int? = (this[k] as? JsonPrimitive)?.intOrNull
internal fun JsonObject.strings(k: String): List<String> = (this[k] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull } ?: emptyList()

internal fun kindLabel(kind: String) = when (kind) { "BUSINESS" -> Str.get(R.string.g6_kind_business); "SKILL" -> Str.get(R.string.g6_kind_skill); "DRIVER" -> Str.get(R.string.g6_kind_driver); "ASSET" -> Str.get(R.string.g6_kind_asset); else -> Str.get(R.string.g6_kind_listing) }
internal fun vehicleKindLabel(k: String) = when (k) { "AUTO" -> Str.get(R.string.g6_vk_auto); "CAB" -> Str.get(R.string.g6_vk_cab); "BIKE" -> Str.get(R.string.g6_vk_bike)
    // Phase 2 kinds (vehicle_kinds(), fleet_phase2.sql)
    "CARGO_BIKE" -> Str.get(R.string.gl_vk_cargo_bike); "MINI_TRUCK" -> Str.get(R.string.gl_vk_mini_truck); "PICKUP" -> Str.get(R.string.gl_vk_pickup); "TRUCK" -> Str.get(R.string.gl_vk_truck)
    "TRAILER" -> Str.get(R.string.gl_vk_trailer); "TRACTOR" -> Str.get(R.string.gl_vk_tractor); "TOW_TRUCK" -> Str.get(R.string.gl_vk_tow_truck); "CRANE" -> Str.get(R.string.gl_vk_crane)
    "AMBULANCE" -> Str.get(R.string.gl_vk_ambulance); "BUS" -> Str.get(R.string.gl_vk_bus); "SUV_VAN" -> Str.get(R.string.gl_vk_suv_van); "OTHER" -> Str.get(R.string.gl_vk_other); else -> k }
internal fun vehicleIcon(k: String): ImageVector = when (k) { "BIKE", "CARGO_BIKE" -> Icons.Rounded.TwoWheeler; "AUTO" -> Icons.Rounded.ElectricRickshaw
    "MINI_TRUCK", "PICKUP", "TRUCK", "TRAILER", "TOW_TRUCK" -> Icons.Rounded.LocalShipping; "TRACTOR" -> Icons.Rounded.Agriculture; "CRANE" -> Icons.Rounded.Construction
    "AMBULANCE" -> Icons.Rounded.LocalHospital; "BUS" -> Icons.Rounded.DirectionsBus; "SUV_VAN" -> Icons.Rounded.AirportShuttle; else -> Icons.Rounded.LocalTaxi }
internal fun listingIcon(kind: String, category: String): ImageVector = when (kind) {
    "DRIVER" -> Icons.Rounded.LocalTaxi
    "BUSINESS" -> categoryIcon(category).let { if (it == Icons.Rounded.Handyman) Icons.Rounded.Storefront else it }
    "ASSET" -> assetIcon(category)
    else -> categoryIcon(category)
}
/** What a listing's online switch means to its owner. [type] is the page type of a BUSINESS: shops take orders, every other page takes requests. */
internal fun onlineLabel(kind: String, on: Boolean, type: PageType? = null) = when (kind) {
    "BUSINESS" -> if (type != null && !type.isShop) (if (on) Str.get(R.string.g6_online_taking) else Str.get(R.string.g6_online_not_taking)) else (if (on) Str.get(R.string.g6_online_open) else Str.get(R.string.g6_online_closed))
    "SKILL" -> if (on) Str.get(R.string.g6_online_taking) else Str.get(R.string.g6_online_not_taking)
    "ASSET" -> if (on) Str.get(R.string.g6_online_available) else Str.get(R.string.g6_online_not_available)
    else -> if (on) Str.get(R.string.g6_online_available) else Str.get(R.string.g6_online_unavailable)
}
internal fun onlineLabel(l: ListingRow, on: Boolean) = onlineLabel(l.kind, on, PageTypes.of(l))
internal fun roleLabel(role: String, vehicle: Boolean) = when (role) {
    "OWNER" -> Str.get(R.string.g6_role_owner)
    "ADMIN" -> if (vehicle) Str.get(R.string.g6_kind_driver) else Str.get(R.string.g6_role_admin)
    "STORE_RIDER" -> Str.get(R.string.g6_role_store_rider)
    else -> role
}
internal fun roleExplain(role: String, vehicle: Boolean) = when (role) {
    "OWNER" -> Str.get(R.string.g6_role_owner_explain)
    "ADMIN" -> if (vehicle) Str.get(R.string.g6_role_driver_explain) else Str.get(R.string.g6_role_admin_explain)
    "STORE_RIDER" -> Str.get(R.string.g6_role_store_rider_explain)
    else -> ""
}

/** A photo from a public bucket, or an icon on a tinted square when missing or failed to load. */
@Composable
internal fun PhotoOrIcon(url: String?, icon: ImageVector, size: Int = 56, shape: Shape = MaterialTheme.shapes.medium) {
    val resolved = Backend.listingPhoto(url)
    @Composable
    fun iconBox() = Box(Modifier.size(size.dp).clip(shape).background(MaterialTheme.colorScheme.primaryContainer), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.size((size * 0.5).dp))
    }
    if (resolved == null) { iconBox(); return }
    SubcomposeAsyncImage(
        resolved,
        null,
        Modifier.size(size.dp).clip(shape),
        contentScale = ContentScale.Crop,
        loading = { Box(Modifier.fillMaxSize().shimmer()) },
        error = { iconBox() },
    )
}

/**
 * A listing or product photo as JPEG. Upload.read leaves GIFs untouched (chat wants them animated), but the listing-media
 * bucket only takes JPEG, PNG and WebP, so a GIF's first frame is re-encoded here; null when it cannot be decoded.
 */
internal fun Picked.asListingPhoto(): Picked? {
    if (mime != "image/gif") return this
    val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
    val out = ByteArrayOutputStream().also { bmp.compress(Bitmap.CompressFormat.JPEG, 82, it) }.toByteArray()
    return Picked(out, name.substringBeforeLast('.') + ".jpg", "image/jpeg")
}

/** Opens the system photo picker; [onPicked] gets the compressed bytes and the preview URI, [onUnusable] runs when the file cannot be read. Returns the launch action. */
@Composable
internal fun rememberImagePicker(onUnusable: () -> Unit = {}, onPicked: (Picked, Uri) -> Unit): () -> Unit {
    val ctx = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let { u -> Upload.read(ctx, u)?.asListingPhoto()?.let { onPicked(it, u) } ?: onUnusable() } }
    return { launcher.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
}

/** The hub could not load (no network, expired session): say so and offer a retry, never an empty state that invites a duplicate listing. */
@Composable
internal fun LoadError(message: String, modifier: Modifier = Modifier, onRetry: () -> Unit) {
    BucksCard(modifier) {
        Text(stringResource(R.string.g6_manage_load_failed), style = MaterialTheme.typography.titleMedium)
        Muted(message, Modifier.padding(top = 4.dp))
        SmallButton(stringResource(R.string.g6_try_again), Modifier.padding(top = 12.dp), tonal = true, onClick = onRetry)
    }
}

/** Current photo (or the newly picked one) with Add / Change / Remove. */
@Composable
internal fun PhotoField(label: String, url: String?, preview: Uri?, icon: ImageVector, onPick: () -> Unit, onClear: (() -> Unit)? = null) {
    Column(Modifier.padding(bottom = 14.dp)) {
        Label(label)
        Row(verticalAlignment = Alignment.CenterVertically) {
            val model: Any? = preview ?: Backend.listingPhoto(url)
            if (model == null) Box(Modifier.size(72.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainerHigh).clickable(onClick = onPick), contentAlignment = Alignment.Center) { Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(30.dp)) }
            else AsyncImage(model, null, Modifier.size(72.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainer).clickable(onClick = onPick), contentScale = ContentScale.Crop)
            Column(Modifier.padding(start = 14.dp)) {
                SmallButton(if (model == null) stringResource(R.string.g6_add_photo) else stringResource(R.string.g6_change_photo), tonal = true, onClick = onPick)
                if (preview != null && onClear != null) TextButton(onClick = onClear, contentPadding = PaddingValues(0.dp)) { Text(stringResource(R.string.g6_remove)) }
            }
        }
    }
}

/** A labelled switch row used in the edit forms. */
@Composable
internal fun SwitchRow(title: String, detail: String?, on: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) { Text(title, style = MaterialTheme.typography.bodyLarge); if (detail != null) Muted(detail) }
        Switch(checked = on, onCheckedChange = onChange)
    }
}

/** Yes / no before anything is deleted. */
@Composable
internal fun ConfirmDialog(title: String, text: String, confirm: String, onConfirm: () -> Unit, onDismiss: () -> Unit) =
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = { Text(text) },
        confirmButton = { TextButton({ onDismiss(); onConfirm() }) { Text(confirm, color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.g6_cancel)) } })

/** A short explanation with a title and an icon, for empty states and rules. */
@Composable
internal fun InfoRow(icon: ImageVector, title: String, detail: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.Top) {
        Avatar(icon = icon, size = 40)
        Column(Modifier.weight(1f).padding(start = 12.dp)) { Text(title, style = MaterialTheme.typography.titleSmall); Muted(detail) }
    }
}

@Composable
internal fun CenteredLoading() = Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) { BucksLoader() }

/** The rules for who may recommend a listing, in plain words. Shown on both recommendation screens. */
@Composable
internal fun RecommendRules() {
    InfoRow(Icons.Rounded.Home, stringResource(R.string.g6_rec_near), stringResource(R.string.g6_rec_near_detail))
    InfoRow(Icons.Rounded.CalendarMonth, stringResource(R.string.g6_rec_age), stringResource(R.string.g6_rec_age_detail))
    InfoRow(Icons.Rounded.QrCodeScanner, stringResource(R.string.g6_rec_scan), stringResource(R.string.g6_rec_scan_detail))
    InfoRow(Icons.Rounded.Groups, stringResource(R.string.g6_rec_team), stringResource(R.string.g6_rec_team_detail))
}
