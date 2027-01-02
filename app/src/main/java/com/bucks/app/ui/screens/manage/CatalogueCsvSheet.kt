package com.bucks.app.ui.screens.manage

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.bucks.app.R
import com.bucks.app.data.CatalogueCsv
import com.bucks.app.data.CsvDetectedFormat
import com.bucks.app.data.CsvImportPlan
import com.bucks.app.data.ListingRow
import com.bucks.app.ui.CsvImportProgress
import com.bucks.app.ui.CsvImportSummary
import com.bucks.app.ui.MyListings
import com.bucks.app.ui.components.BucksCard
import com.bucks.app.ui.components.Gutter
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.components.Notice
import com.bucks.app.ui.components.PrimaryButton
import com.bucks.app.ui.components.SecondaryButton
import com.bucks.app.ui.components.SheetCloseHandle
import com.bucks.app.ui.components.SmallButton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

private const val MAX_CSV_BYTES = 10 * 1024 * 1024

/**
 * Studio modal sheet for bulk catalogue CSV operations:
 * 1) Download clean template CSV or export the live catalogue CSV for round-trip edits.
 * 2) Pick a Bucks Native or Shopify Product CSV file for dry-run validation.
 * 3) Auto-upload Google Drive / Dropbox / https:// image links and upsert items in bulk.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CatalogueCsvSheet(
    m: MyListings,
    listing: ListingRow,
    onDismiss: () -> Unit,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val items = m.items[listing.id]
    val itemCount = items?.size ?: 0

    LaunchedEffect(listing.id) {
        if (m.items[listing.id] == null) m.ensureItemsLoaded(listing.id)
    }

    var pendingExport by remember { mutableStateOf<Pair<String, String>?>(null) }
    var lastSavedMessage by remember { mutableStateOf<String?>(null) }
    var shareFile by remember { mutableStateOf<File?>(null) }
    var previewPlan by remember { mutableStateOf<CsvImportPlan?>(null) }
    var summary by remember { mutableStateOf<CsvImportSummary?>(null) }
    var preparing by remember { mutableStateOf(false) }

    val createDoc = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        val payload = pendingExport ?: return@rememberLauncherForActivityResult
        pendingExport = null
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                runCatching {
                    ctx.contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(payload.second.toByteArray(Charsets.UTF_8))
                    } != null
                }.getOrDefault(false)
            }
            if (saved) {
                lastSavedMessage = ctx.getString(
                    if (payload.first.contains("template")) R.string.g8_csv_template_saved
                    else R.string.g8_csv_export_saved
                )
            } else {
                m.notifyToast(ctx.getString(R.string.g8_csv_read_failed))
            }
        }
    }

    val openDoc = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            preparing = true
            val text = withContext(Dispatchers.IO) {
                runCatching {
                    ctx.contentResolver.openInputStream(uri)?.use { input ->
                        val bytes = input.readBytes()
                        if (bytes.size > MAX_CSV_BYTES) null else bytes.toString(Charsets.UTF_8)
                    }
                }.getOrNull()
            }
            if (text == null) {
                preparing = false
                m.notifyToast(ctx.getString(R.string.g8_csv_read_failed))
                return@launch
            }
            val current = runCatching { m.ensureItemsLoaded(listing.id) }.getOrDefault(items.orEmpty())
            previewPlan = withContext(Dispatchers.Default) {
                CatalogueCsv.parse(text, listing, current)
            }
            summary = null
            preparing = false
        }
    }

    fun startExport(isTemplate: Boolean) {
        scope.launch {
            preparing = true
            val current = if (isTemplate) emptyList() else runCatching { m.ensureItemsLoaded(listing.id) }.getOrDefault(items.orEmpty())
            val csvText = withContext(Dispatchers.Default) {
                if (isTemplate) CatalogueCsv.exportTemplate(listing)
                else CatalogueCsv.exportCatalogue(listing, current)
            }
            val safeTitle = listing.title.lowercase().replace(Regex("[^a-z0-9]+"), "-").trim('-').ifBlank { "store" }
            val fileName = if (isTemplate) "bucks-catalogue-template.csv" else "$safeTitle-catalogue.csv"
            shareFile = withContext(Dispatchers.IO) { writeShareCsv(ctx, fileName, csvText) }
            pendingExport = fileName to csvText
            preparing = false
            createDoc.launch(fileName)
        }
    }

    ModalBottomSheet(
        onDismissRequest = { if (!m.busy && !preparing) onDismiss() },
        dragHandle = { SheetCloseHandle { if (!m.busy && !preparing) onDismiss() } },
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = Gutter)
                .padding(bottom = 28.dp),
        ) {
            Text(stringResource(R.string.g8_csv_title), style = MaterialTheme.typography.titleLarge)
            Muted(stringResource(R.string.g8_csv_subtitle), Modifier.padding(top = 6.dp, bottom = 14.dp))

            val idle = !m.busy && !preparing
            SecondaryButton(stringResource(R.string.g8_csv_download_template), enabled = idle) {
                startExport(isTemplate = true)
            }
            Spacer(Modifier.height(8.dp))
            SecondaryButton(
                if (itemCount > 0) stringResource(R.string.g8_csv_export_current, itemCount)
                else stringResource(R.string.g8_csv_export_empty),
                enabled = idle,
            ) {
                startExport(isTemplate = false)
            }
            Spacer(Modifier.height(10.dp))
            Muted("Quick local starter packs:")
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(top = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                CatalogueCsv.STARTER_PACKS.forEach { (key, label) ->
                    com.bucks.app.ui.components.Chip(label, selected = false) {
                        if (!idle) return@Chip
                        val csvText = CatalogueCsv.exportStarterPack(key)
                        val fileName = "bucks-${key.lowercase()}-starter.csv"
                        scope.launch {
                            preparing = true
                            shareFile = withContext(Dispatchers.IO) { writeShareCsv(ctx, fileName, csvText) }
                            pendingExport = fileName to csvText
                            preparing = false
                            createDoc.launch(fileName)
                        }
                    }
                }
            }

            val savedMsg = lastSavedMessage
            val cachedFile = shareFile
            if (savedMsg != null || cachedFile != null) {
                BucksCard(Modifier.padding(top = 10.dp), tint = true, padding = 12) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Muted(savedMsg ?: (cachedFile?.name.orEmpty()), Modifier.weight(1f))
                        if (cachedFile != null) {
                            SmallButton(stringResource(R.string.g8_csv_share), tonal = true) {
                                shareCsvFile(ctx, cachedFile) { m.notifyToast(ctx.getString(R.string.g8_csv_read_failed)) }
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.height(12.dp))
            val pickLabel = stringResource(
                if (previewPlan == null && summary == null) R.string.g8_csv_pick_file
                else R.string.g8_csv_pick_another
            )
            if (previewPlan == null) {
                PrimaryButton(pickLabel, enabled = idle) { openDoc.launch(CSV_MIME_TYPES) }
            } else {
                SecondaryButton(pickLabel, enabled = idle) { openDoc.launch(CSV_MIME_TYPES) }
            }

            val progress = m.csvProgress
            if (progress != null) {
                Spacer(Modifier.height(14.dp))
                val fraction = (progress.done.toFloat() / progress.total.coerceAtLeast(1)).coerceIn(0f, 1f)
                LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth(), gapSize = 0.dp, drawStopIndicator = {})
                val statusText = when (progress.phase) {
                    CsvImportProgress.Phase.UPLOADING_MEDIA ->
                        stringResource(R.string.g8_csv_import_progress_img, progress.done, progress.total)
                    CsvImportProgress.Phase.SAVING_BATCH ->
                        stringResource(R.string.g8_csv_import_progress_db, progress.done, progress.total)
                }
                Muted(statusText, Modifier.padding(top = 6.dp))
            }

            val plan = previewPlan
            if (plan != null) {
                Spacer(Modifier.height(14.dp))
                BucksCard(padding = 14) {
                    Muted(
                        stringResource(
                            if (plan.format == CsvDetectedFormat.SHOPIFY) R.string.g8_csv_format_shopify
                            else R.string.g8_csv_format_native
                        ),
                    )
                    Text(
                        stringResource(R.string.g8_csv_ready_counts, plan.insertCount, plan.updateCount, plan.imagesToFetchCount),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(top = 4.dp),
                    )

                    if (plan.errors.isNotEmpty()) {
                        Spacer(Modifier.height(10.dp))
                        Notice(stringResource(R.string.g8_csv_errors_title, plan.errors.size))
                        Spacer(Modifier.height(6.dp))
                        plan.errors.take(5).forEach { err ->
                            Muted("Row ${err.rowNumber} · ${err.itemName}: ${err.message}", Modifier.padding(top = 2.dp))
                        }
                        if (plan.errors.size > 5) {
                            Muted(stringResource(R.string.g8_csv_more_count, plan.errors.size - 5), Modifier.padding(top = 2.dp))
                        }
                    }

                    if (plan.warnings.isNotEmpty()) {
                        Spacer(Modifier.height(10.dp))
                        Text(stringResource(R.string.g8_csv_warnings_title, plan.warnings.size), style = MaterialTheme.typography.titleSmall)
                        plan.warnings.take(5).forEach { w ->
                            Muted("Row ${w.rowNumber} · ${w.itemName}: ${w.message}", Modifier.padding(top = 2.dp))
                        }
                        if (plan.warnings.size > 5) {
                            Muted(stringResource(R.string.g8_csv_more_count, plan.warnings.size - 5), Modifier.padding(top = 2.dp))
                        }
                    }

                    if (plan.errors.isNotEmpty() || plan.warnings.isNotEmpty()) {
                        Spacer(Modifier.height(8.dp))
                        SmallButton(stringResource(R.string.g8_csv_copy_report), tonal = true) {
                            val lines = buildList {
                                plan.errors.forEach { add("ERROR Row ${it.rowNumber} (${it.itemName}): ${it.message}") }
                                plan.warnings.forEach { add("NOTE Row ${it.rowNumber} (${it.itemName}): ${it.message}") }
                            }.joinToString("\n")
                            copyToClipboard(ctx, "CSV Report", lines)
                            m.notifyToast(ctx.getString(R.string.g8_csv_report_copied))
                        }
                    }

                    Spacer(Modifier.height(12.dp))
                    if (plan.rows.isNotEmpty()) {
                        PrimaryButton(
                            stringResource(R.string.g8_csv_import_valid, plan.rows.size),
                            enabled = !m.busy,
                        ) {
                            m.importCatalogueCsv(listing.id, plan) { result ->
                                summary = result
                                previewPlan = null
                            }
                        }
                    } else if (plan.errors.isEmpty()) {
                        Muted(stringResource(R.string.g8_csv_empty_valid))
                    }
                }
            }

            val done = summary
            if (done != null) {
                Spacer(Modifier.height(14.dp))
                BucksCard(tint = done.errorMessage == null, padding = 14) {
                    if (done.errorMessage != null) {
                        Notice(stringResource(R.string.g8_csv_error_summary, done.errorMessage))
                        Muted(stringResource(R.string.g8_csv_partial_saved, done.inserted, done.updated), Modifier.padding(top = 6.dp))
                    } else {
                        Text(
                            stringResource(R.string.g8_csv_done_summary, done.inserted, done.updated),
                            style = MaterialTheme.typography.titleMedium,
                        )
                    }
                    if (done.imageWarnings.isNotEmpty()) {
                        Spacer(Modifier.height(10.dp))
                        Notice(stringResource(R.string.g8_csv_image_warnings, done.imageWarnings.size))
                        done.imageWarnings.take(5).forEach { msg ->
                            Muted(msg, Modifier.padding(top = 3.dp))
                        }
                        if (done.imageWarnings.size > 5) {
                            Muted(stringResource(R.string.g8_csv_more_count, done.imageWarnings.size - 5), Modifier.padding(top = 2.dp))
                        }
                        Spacer(Modifier.height(8.dp))
                        SmallButton(stringResource(R.string.g8_csv_copy_report), tonal = true) {
                            copyToClipboard(ctx, "CSV Image Warnings", done.imageWarnings.joinToString("\n"))
                            m.notifyToast(ctx.getString(R.string.g8_csv_report_copied))
                        }
                    }
                }
            }

            Spacer(Modifier.height(14.dp))
            SmallButton(stringResource(R.string.g8_csv_close), tonal = true, enabled = !m.busy) {
                onDismiss()
            }
        }
    }
}

private val CSV_MIME_TYPES = arrayOf("text/csv", "text/comma-separated-values", "application/csv", "text/plain")

private fun writeShareCsv(ctx: Context, fileName: String, content: String): File? = runCatching {
    val dir = File(ctx.cacheDir, "opened").apply { mkdirs() }
    File(dir, fileName).apply { writeText(content, Charsets.UTF_8) }
}.getOrNull()

private fun shareCsvFile(ctx: Context, file: File, onError: () -> Unit) {
    runCatching {
        val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", file)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/csv"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        ctx.startActivity(Intent.createChooser(intent, file.name))
    }.onFailure { onError() }
}

private fun copyToClipboard(ctx: Context, label: String, text: String) {
    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    cm.setPrimaryClip(ClipData.newPlainText(label, text))
}
