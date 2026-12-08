package com.bucks.app.ui.components

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bucks.app.R

/**
 * A load that failed (offline, server unreachable), said as such with Try again: never an empty state that reads as "there's nothing
 * here" (QA BUG-029). [kept] says that what was on screen before is still shown below.
 */
@Composable
fun LoadFailedBar(kept: Boolean, modifier: Modifier = Modifier, onRetry: () -> Unit) {
    Surface(color = MaterialTheme.colorScheme.errorContainer, shape = MaterialTheme.shapes.medium, modifier = modifier) {
        Row(Modifier.padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(if (kept) R.string.gl_load_failed_kept else R.string.gl_load_failed), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onErrorContainer, modifier = Modifier.weight(1f).padding(vertical = 10.dp))
            TextButton(onRetry) { Text(stringResource(R.string.g3_try_again)) }
        }
    }
}
