package com.podcasty.youtubeextractor

import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.weight
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.podcasty.youtubeextractor.core.TranscriptFormatters
import com.podcasty.youtubeextractor.core.VideoDetails
import com.podcasty.youtubeextractor.core.YouTubeCaptionExtractor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    CaptionExtractorScreen()
                }
            }
        }
    }
}

@Composable
private fun CaptionExtractorScreen() {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    val extractor = remember { YouTubeCaptionExtractor() }

    var videoUrl by remember { mutableStateOf("") }
    var language by remember { mutableStateOf("en") }
    var loading by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<VideoDetails?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var infoMessage by remember { mutableStateOf<String?>(null) }

    val srtLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/x-subrip")
    ) { uri ->
        val current = result
        if (uri != null && current != null) {
            saveText(context, uri, TranscriptFormatters.toSrt(current.subtitles), scope)
        }
    }
    val vttLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("text/vtt")
    ) { uri ->
        val current = result
        if (uri != null && current != null) {
            saveText(context, uri, TranscriptFormatters.toVtt(current.subtitles), scope)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 18.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = "YouTube Caption Extractor",
            style = MaterialTheme.typography.headlineSmall,
            fontWeight = FontWeight.Bold
        )
        Text(
            text = "Extract timestamped captions and video metadata",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )

        OutlinedTextField(
            value = videoUrl,
            onValueChange = { videoUrl = it },
            modifier = Modifier.fillMaxWidth(),
            label = { Text("YouTube URL or video ID") },
            placeholder = { Text("https://www.youtube.com/watch?v=...") },
            singleLine = true
        )

        Text("Caption language", fontWeight = FontWeight.SemiBold)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("en" to "English", "ta" to "Tamil", "hi" to "Hindi", "es" to "Spanish").forEach { (code, label) ->
                FilterChip(
                    selected = language == code,
                    onClick = { language = code },
                    label = { Text(label) }
                )
            }
        }
        OutlinedTextField(
            value = language,
            onValueChange = { language = it.trim() },
            modifier = Modifier.fillMaxWidth(),
            label = { Text("Language code") },
            supportingText = { Text("Examples: en, ta, en-GB, hi, es") },
            singleLine = true
        )

        Button(
            onClick = {
                loading = true
                result = null
                errorMessage = null
                infoMessage = null
                scope.launch {
                    try {
                        val extracted = extractor.getVideoDetails(videoUrl, language.ifBlank { "en" })
                        result = extracted
                        infoMessage = if (extracted.subtitles.isEmpty()) {
                            extracted.warning ?: "No captions were returned for this video."
                        } else {
                            "Extracted ${extracted.subtitles.size} caption segments."
                        }
                    } catch (error: Exception) {
                        errorMessage = error.message ?: "Caption extraction failed."
                    } finally {
                        loading = false
                    }
                }
            },
            enabled = !loading && videoUrl.isNotBlank(),
            modifier = Modifier.fillMaxWidth()
        ) {
            if (loading) {
                CircularProgressIndicator(
                    modifier = Modifier.height(18.dp),
                    strokeWidth = 2.dp,
                    color = MaterialTheme.colorScheme.onPrimary
                )
                Spacer(Modifier.padding(start = 8.dp))
                Text("Extracting…")
            } else {
                Text("Extract captions")
            }
        }

        errorMessage?.let {
            Card(modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = it,
                    modifier = Modifier.padding(12.dp),
                    color = MaterialTheme.colorScheme.error
                )
            }
        }
        infoMessage?.let {
            Text(it, color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodyMedium)
        }

        result?.let { details ->
            Card(modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(details.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    Text("Video ID: ${details.videoId}", style = MaterialTheme.typography.labelMedium)
                    Text(
                        text = "Requested: ${details.requestedLanguage}  •  Track: ${details.selectedLanguage ?: "not found"}  •  ${if (details.isAutoGenerated) "Auto-generated" else "Manual / unknown"}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    if (details.description.isNotBlank() && details.description != "No description found") {
                        SelectionContainer {
                            Text(
                                details.description,
                                maxLines = 5,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                    if (details.warning != null) {
                        Text(details.warning, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                    }
                    Text("${details.subtitles.size} caption segments", fontWeight = FontWeight.SemiBold)
                    if (details.subtitles.isNotEmpty()) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            TextButton(onClick = {
                                val transcript = details.subtitles.joinToString("\n") { "[${TranscriptFormatters.formatClock(it.startSeconds)}] ${it.text}" }
                                clipboard.setText(AnnotatedString(transcript))
                                Toast.makeText(context, "Transcript copied", Toast.LENGTH_SHORT).show()
                            }) { Text("Copy transcript") }
                            TextButton(onClick = { srtLauncher.launch("youtube_captions.srt") }) { Text("Export SRT") }
                            TextButton(onClick = { vttLauncher.launch("youtube_captions.vtt") }) { Text("Export VTT") }
                        }
                    }
                }
            }
        }

        if (result?.subtitles?.isNotEmpty() == true) {
            HorizontalDivider()
            Text("Transcript", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                itemsIndexed(result!!.subtitles) { index, subtitle ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        Text(
                            TranscriptFormatters.formatClock(subtitle.startSeconds),
                            color = MaterialTheme.colorScheme.primary,
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold
                        )
                        Text(subtitle.text, modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                    }
                    if (index != result!!.subtitles.lastIndex) HorizontalDivider(color = MaterialTheme.colorScheme.surfaceVariant)
                }
            }
        } else {
            Spacer(Modifier.weight(1f))
            Text(
                "Paste a public YouTube video URL, choose a caption language and extract its available transcript.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

private fun saveText(context: Context, uri: Uri, text: String, scope: kotlinx.coroutines.CoroutineScope) {
    scope.launch {
        try {
            withContext(Dispatchers.IO) {
                context.contentResolver.openOutputStream(uri)?.bufferedWriter(Charsets.UTF_8)?.use { writer ->
                    writer.write(text)
                } ?: throw IllegalStateException("Could not open the selected destination.")
            }
            Toast.makeText(context, "Transcript exported", Toast.LENGTH_SHORT).show()
        } catch (error: Exception) {
            Toast.makeText(context, "Export failed: ${error.message}", Toast.LENGTH_LONG).show()
        }
    }
}
