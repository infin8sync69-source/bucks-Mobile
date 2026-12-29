package com.bucks.app.ui.components

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.PersonAddAlt
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.ui.Invite
import com.bucks.app.ui.InviteLang
import com.bucks.app.ui.SearchGap
import com.bucks.app.ui.SearchGapClassifier
import com.bucks.app.ui.shareText
import kotlinx.coroutines.launch

/**
 * Reusable empty-state / gap card offering optional "Notify me" (existing `want_notify` RPC)
 * paired with a contextual Invite CTA that opens [ContextualInviteSheet].
 */
@Composable
fun SearchGapInviteCard(
    gap: SearchGap,
    modifier: Modifier = Modifier,
    showHeadline: Boolean = true,
    onNotify: (() -> Unit)? = null,
    notifying: Boolean = false,
    notified: Boolean = false,
    onInvite: () -> Unit,
) {
    BucksCard(modifier = modifier.fillMaxWidth(), tint = true) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalAlignment = if (showHeadline) Alignment.CenterHorizontally else Alignment.Start,
        ) {
            if (showHeadline) {
                Text(
                    gap.headline,
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold),
                    textAlign = TextAlign.Center,
                )
            }
            Muted(
                gap.subtitle,
                align = if (showHeadline) TextAlign.Center else TextAlign.Start,
            )
            Row(
                modifier = Modifier.padding(top = 2.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (onNotify != null && gap.canNotify) {
                    SmallButton(
                        text = when {
                            notified -> "We'll notify you"
                            notifying -> "Saving…"
                            else -> "Notify me"
                        },
                        tonal = true,
                        enabled = !notifying && !notified,
                        onClick = onNotify,
                    )
                }
                SmallButton(
                    text = gap.ctaLabel,
                    tonal = onNotify != null && gap.canNotify && !notified,
                    onClick = onInvite,
                )
            }
        }
    }
}

/**
 * Editable contextual invite composer sheet.
 * Pre-fills role- and area-specific copy, attaches an attribution-only referral link
 * (`?ref=<shortCode_or_uuid>&role=<ROLE>&area=<area>`), keeps full UUID off by default,
 * and lets the user tweak the message before sharing via WhatsApp, system share, or Copy.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ContextualInviteSheet(
    gap: SearchGap,
    shortCode: String = "",
    uuid: String = "",
    onDismiss: () -> Unit,
    onToast: (String) -> Unit,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var fallbackUrl by remember { mutableStateOf(Invite.PLAY_URL) }
    var includeUuid by remember { mutableStateOf(false) }
    var lang by remember { mutableStateOf(InviteLang.EN) }

    LaunchedEffect(Unit) {
        if (shortCode.isBlank() && uuid.isBlank()) {
            fallbackUrl = Invite.link()
        }
    }

    var draft by remember(gap, shortCode, uuid, includeUuid, fallbackUrl, lang) {
        mutableStateOf(
            SearchGapClassifier.buildDraft(
                gap = gap,
                shortCode = shortCode,
                uuid = uuid,
                includeUuid = includeUuid,
                fallbackUrl = fallbackUrl,
                lang = lang,
            )
        )
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        dragHandle = { SheetCloseHandle(onDismiss) },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = Gutter)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(Icons.Rounded.PersonAddAlt, null, tint = MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f)) {
                    Text(gap.ctaLabel, style = MaterialTheme.typography.titleLarge)
                    Muted(gap.headline, maxLines = 2)
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                InviteLang.entries.forEach { option ->
                    Chip(option.label, selected = lang == option) { lang = option }
                }
            }
            OutlinedTextField(
                value = draft,
                onValueChange = { draft = it.take(600) },
                modifier = Modifier.fillMaxWidth(),
                label = { Text("Edit message before sharing") },
                minLines = 5,
                maxLines = 9,
                shape = RoundedCornerShape(14.dp),
            )
            if (uuid.isNotBlank()) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text("Include full UUID in message", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    Switch(checked = includeUuid, onCheckedChange = { includeUuid = it })
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                PrimaryButton("WhatsApp", modifier = Modifier.weight(1f)) {
                    val wa = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, draft)
                        setPackage("com.whatsapp")
                    }
                    if (runCatching { ctx.startActivity(wa) }.isFailure) shareText(ctx, draft)
                }
                SmallButton("Share", tonal = true) {
                    scope.launch { shareText(ctx, draft) }
                }
                SmallButton("Copy", tonal = true) {
                    (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                        .setPrimaryClip(ClipData.newPlainText("Bucks invite", draft))
                    onToast("Invite message copied.")
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(Icons.Rounded.CheckCircle, null, Modifier.size(15.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Muted("Only your first name and coarse area appear if they join.")
            }
        }
    }
}
