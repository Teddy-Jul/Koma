package com.komik.koma.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.komik.koma.app.ui.AppViewModel
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.MangaCard

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SourceBrowseScreen(
    vm: AppViewModel,
    source: InstalledSource,
    onBack: () -> Unit,
    onOpenManga: (MangaCard) -> Unit,
    onOpenWebView: (String, String) -> Unit,
) {
    var popular by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var submittedQuery by remember { mutableStateOf("") }
    var page by remember { mutableIntStateOf(1) }
    var items by remember { mutableStateOf<List<MangaCard>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(source.id, popular, submittedQuery, page) {
        loading = true
        error = null
        try {
            items = vm.fetchFeed(source, page, popular, submittedQuery.ifBlank { null })
        } catch (t: Throwable) {
            if (t is kotlin.coroutines.cancellation.CancellationException) throw t
            error = t.message ?: "Failed to load"
        } finally {
            loading = false
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(source.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = { onOpenWebView(source.name, source.baseUrl) }) {
                        Icon(Icons.Default.Public, contentDescription = "Open in WebView")
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                FilterChip(
                    selected = !popular,
                    onClick = {
                        popular = false
                        page = 1
                    },
                    label = { Text("Latest") },
                )
                FilterChip(
                    selected = popular,
                    onClick = {
                        popular = true
                        page = 1
                    },
                    label = { Text("Popular") },
                )
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("Search...") },
                    singleLine = true,
                    trailingIcon = {
                        IconButton(onClick = {
                            submittedQuery = query.trim()
                            page = 1
                        }) {
                            Icon(Icons.Default.Search, contentDescription = "Search")
                        }
                    },
                    modifier = Modifier.weight(1f),
                )
            }

            when {
                loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                error != null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(16.dp)) {
                        Text(error ?: "Error", color = MaterialTheme.colorScheme.error)
                        Spacer(Modifier.height(8.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Button(onClick = { page = 1; submittedQuery = query.trim() }) { Text("Retry") }
                            OutlinedButton(onClick = { onOpenWebView(source.name, source.baseUrl) }) {
                                Text("Open in WebView")
                            }
                        }
                    }
                }
                items.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text("No manga found. Try another search or filter.")
                }
                else -> LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 115.dp),
                    contentPadding = PaddingValues(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(items, key = { it.url }) { card ->
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onOpenManga(card) },
                        ) {
                            Column {
                                AsyncImage(
                                    model = card.coverUrl,
                                    contentDescription = card.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .aspectRatio(0.7f),
                                )
                                Text(
                                    text = card.title,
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
        }
    }
}
