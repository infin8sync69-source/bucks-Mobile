package com.bucks.app.ui.social

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.MessageRow
import com.bucks.app.data.ScamShield
import com.bucks.app.ui.BucksViewModel

/**
 * Messages whose Scam Shield banner was dismissed, on this phone only: message ids, never the text. Kept to the latest 500.
 */
internal object ScamShieldDismissed {
    private const val FILE = "scam_shield"; private const val KEY = "dismissed"; private const val MAX = 500
    private var ids by mutableStateOf<List<String>?>(null)
    private fun load(ctx: Context): List<String> = ids ?: (ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).getString(KEY, "") ?: "")
        .split(',').filter { it.isNotBlank() }.also { ids = it }
    fun has(ctx: Context, id: String) = id in load(ctx)
    fun add(ctx: Context, id: String) {
        val next = (load(ctx) - id + id).takeLast(MAX); ids = next
        ctx.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putString(KEY, next.joinToString(",")).apply()
    }
}

/**
 * Social wave 1, Brief 4: a quiet warning under an incoming message that asks for an OTP, PIN or card number, or carries a payment
 * or look-alike link. Checked on the phone ([ScamShield]); nothing is sent anywhere. Block asks first; Report opens the usual sheet.
 * Shows nothing while the scam_shield_on switch is off, for my own messages, deleted ones, and ones dismissed here.
 */
@Composable
fun ScamShieldBanner(vm: BucksViewModel, m: MessageRow, indent: Boolean = false) {
    if (!ScamShield.on || m.deletedAt != null || m.senderId == vm.social.me?.id) return
    val reason = remember(m.id, m.body) { ScamShield.check(m.body) } ?: return
    val ctx = LocalContext.current
    if (ScamShieldDismissed.has(ctx, m.id)) return
    val report = LocalReporter.current
    val name = vm.social.nameOf(m.senderId)
    var confirmBlock by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(start = if (indent) 34.dp else 0.dp, top = 4.dp, bottom = 2.dp), horizontalArrangement = Arrangement.Start) {
        Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.errorContainer.copy(alpha = .55f), modifier = Modifier.widthIn(max = 300.dp)) {
            Column(Modifier.padding(start = 12.dp, end = 6.dp, top = 10.dp, bottom = 2.dp)) {
                Row(verticalAlignment = Alignment.Top) {
                    Icon(Icons.Rounded.Shield, null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 2.dp).size(18.dp))
                    Column(Modifier.padding(start = 8.dp, end = 6.dp)) {
                        Text(stringResource(R.string.ss_title), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onErrorContainer)
                        Text(stringResource(if (reason.isLink) R.string.ss_body_link else R.string.ss_body_code), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onErrorContainer)
                    }
                }
                Row(Modifier.align(Alignment.End)) {
                    TextButton({ confirmBlock = true }) { Text(stringResource(R.string.ss_block), color = MaterialTheme.colorScheme.error) }
                    if (report != null) TextButton({ report(ReportTarget("MESSAGE", m.id, m.senderId, name)) }) { Text(stringResource(R.string.ss_report)) }
                    TextButton({ ScamShieldDismissed.add(ctx, m.id) }) { Text(stringResource(R.string.ss_dismiss)) }
                }
            }
        }
    }
    if (confirmBlock) AlertDialog(onDismissRequest = { confirmBlock = false },
        title = { Text(stringResource(R.string.ss_block_title, name.ifBlank { stringResource(R.string.ss_this_person) })) },
        text = { Text(stringResource(R.string.ss_block_body)) },
        confirmButton = { TextButton({ confirmBlock = false; vm.social.block(m.senderId) }) { Text(stringResource(R.string.ss_block), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ confirmBlock = false }) { Text(stringResource(R.string.ss_cancel)) } })
}
