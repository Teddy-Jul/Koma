package com.komik.koma.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.komik.koma.app.ui.AppViewModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LibraryScreen(
    vm: AppViewModel,
    onOpenBookmark: (String, String) -> Unit,
) {
    val bookmarks by vm.bookmarks.collectAsState()
    val history by vm.history.collectAsState()
    var tabIndex by remember { mutableIntStateOf(0) }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0),
            title = { Text("Library") },
            actions = {
                if (tabIndex == 1 && history.isNotEmpty()) {
                    IconButton(onClick = { vm.clearHistory() }) {
                        Icon(Icons.Default.DeleteSweep, contentDescription = "Clear History")
                    }
                }
            },
        )
        TabRow(selectedTabIndex = tabIndex) {
            Tab(selected = tabIndex == 0, onClick = { tabIndex = 0 }, text = { Text("Bookmarks (${bookmarks.size})") })
            Tab(selected = tabIndex == 1, onClick = { tabIndex = 1 }, text = { Text("History (${history.size})") })
        }

        if (tabIndex == 0) {
            if (bookmarks.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("No bookmarks yet.")
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 115.dp),
                    contentPadding = PaddingValues(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(bookmarks, key = { "${it.sourceId}|${it.mangaUrl}" }) { b ->
                        Card(modifier = Modifier.clickable { onOpenBookmark(b.sourceId, b.mangaUrl) }) {
                            Column {
                                AsyncImage(
                                    model = b.coverUrl,
                                    contentDescription = b.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxWidth().aspectRatio(0.7f),
                                )
                                Text(
                                    b.title,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                    style = MaterialTheme.typography.bodySmall,
                                    modifier = Modifier.padding(6.dp),
                                )
                            }
                        }
                    }
                }
            }
        } else {
            if (history.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("No reading history yet.")
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(history, key = { "${it.sourceId}|${it.mangaUrl}" }) { h ->
                        ListItem(
                            modifier = Modifier.clickable { onOpenBookmark(h.sourceId, h.mangaUrl) },
                            leadingContent = {
                                AsyncImage(
                                    model = h.coverUrl,
                                    contentDescription = h.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.width(44.dp).height(62.dp),
                                )
                            },
                            headlineContent = { Text(h.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                            supportingContent = { Text("${h.sourceName} • ${h.chapterName}", maxLines = 1) },
                            trailingContent = {
                                IconButton(onClick = { vm.removeHistory(h.sourceId, h.mangaUrl) }) {
                                    Icon(Icons.Default.DeleteOutline, contentDescription = "Delete History")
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
