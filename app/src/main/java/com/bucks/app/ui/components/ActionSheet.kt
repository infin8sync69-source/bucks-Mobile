package com.bucks.app.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp

/** One row inside [BucksActionSheet], matching iOS `BucksSheetAction`. */
data class BucksSheetAction(
    val title: String,
    val icon: ImageVector,
    val subtitle: String? = null,
    val destructive: Boolean = false,
    val onClick: () -> Unit,
)

/** Reusable overflow bottom sheet replacing ad-hoc inline menus across Orders, Driver Trip, Listings, and Chat. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BucksActionSheet(
    title: String,
    actions: List<BucksSheetAction>,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(bottom = 24.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(horizontal = Gutter, vertical = 8.dp),
            )
            actions.forEach { item ->
                val fg = if (item.destructive) MaterialTheme.colorScheme.error else Color.Unspecified
                val iconTint = if (item.destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                ListItem(
                    headlineContent = { Text(item.title, color = fg) },
                    supportingContent = item.subtitle?.takeIf { it.isNotBlank() }?.let { sub -> { Muted(sub, maxLines = 2) } },
                    leadingContent = { Icon(item.icon, null, tint = iconTint) },
                    modifier = Modifier.heightIn(min = 52.dp).clickable {
                        onDismiss()
                        item.onClick()
                    },
                )
            }
        }
    }
}
