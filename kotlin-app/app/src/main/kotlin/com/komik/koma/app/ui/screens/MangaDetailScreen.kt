package com.komik.koma.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.komik.koma.app.ui.AppViewModel
import com.komik.koma.core.model.ChapterItem
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.MangaDetailModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MangaDetailScreen(
    vm: AppViewModel,
    source: InstalledSource,
    mangaUrl: String,
    onBack: () -> Unit,
    onOpenChapter: (MangaDetailModel, ChapterItem) -> Unit,
    onOpenWebView: (String, String) -> Unit,
) {
    var detail by remember { mutableStateOf<MangaDetailModel?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var bookmarked by remember { mutableStateOf(vm.db.isBookmarked(source.id, mangaUrl)) }
    var refreshTick by remember { mutableIntStateOf(0) }

    LaunchedEffect(source.id, mangaUrl, refreshTick) {
        loading = true
        error = null
        try {
            detail = vm.fetchDetails(source, mangaUrl)
        } catch (t: Throwable) {
            if (t is kotlin.coroutines.cancellation.CancellationException) throw t
            error = t.message ?: "Failed to load details"
        } finally {
            loading = false
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(detail?.title ?: "Details", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = { onOpenWebView(detail?.title ?: source.name, "${source.baseUrl}$mangaUrl") }) {
                        Icon(Icons.Default.Public, contentDescription = "Open in WebView")
                    }
                    IconButton(onClick = { refreshTick++ }) {
                        Icon(Icons.Default.Refresh, contentDescription = "Refresh")
                    }
                    detail?.let { d ->
                        IconButton(onClick = { bookmarked = vm.toggleBookmark(d) }) {
                            Icon(
                                if (bookmarked) Icons.Default.Bookmark else Icons.Default.BookmarkBorder,
                                contentDescription = "Bookmark",
                            )
                        }
                    }
                },
            )
        },
    ) { padding ->
        when {
            loading && detail == null -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            error != null && detail == null -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(error ?: "Error", color = MaterialTheme.colorScheme.error)
                    Spacer(Modifier.height(8.dp))
                    Button(onClick = { refreshTick++ }) { Text("Retry") }
                }
            }
            detail != null -> {
                val d = detail!!
                LazyColumn(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(padding),
                    contentPadding = PaddingValues(12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    item {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            AsyncImage(
                                model = d.coverUrl,
                                contentDescription = d.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier
                                    .width(110.dp)
                                    .aspectRatio(0.7f),
                            )
                            Column(modifier = Modifier.weight(1f)) {
                                Text(d.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.height(4.dp))
                                Text("Source: ${d.sourceName}", style = MaterialTheme.typography.bodySmall)
                                if (d.author.isNotBlank()) {
                                    Text("Author: ${d.author}", style = MaterialTheme.typography.bodySmall)
                                }
                                if (d.chapters.isNotEmpty()) {
                                    Spacer(Modifier.height(8.dp))
                                    FilledTonalButton(onClick = { onOpenChapter(d, d.chapters.last()) }) {
                                        Text("Start Reading")
                                    }
                                }
                            }
                        }
                    }
                    if (d.description.isNotBlank()) {
                        item { Text(d.description, style = MaterialTheme.typography.bodyMedium) }
                    }
                    item {
                        Text(
                            if (d.chapters.size == 1 && d.chapters.first().name == "Oneshot") {
                                "Oneshot"
                            } else {
                                "Chapters (${d.chapters.size})"
                            },
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    items(d.chapters, key = { it.url }) { ch ->
                        ListItem(
                            modifier = Modifier.clickable { onOpenChapter(d, ch) },
                            headlineContent = {
                                Text(
                                    ch.name,
                                    color = if (ch.isRead) MaterialTheme.colorScheme.onSurface.copy(alpha = 0.5f)
                                    else MaterialTheme.colorScheme.onSurface,
                                )
                            },
                            trailingContent = {
                                if (ch.isRead) {
                                    Icon(Icons.Default.CheckCircle, contentDescription = "Read", tint = MaterialTheme.colorScheme.primary)
                                }
                            },
                        )
                        HorizontalDivider()
                    }
                }
            }
        }
    }
}
