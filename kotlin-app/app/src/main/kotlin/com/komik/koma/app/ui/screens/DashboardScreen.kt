package com.komik.koma.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FilterList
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
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DashboardScreen(
    vm: AppViewModel,
    onOpenManga: (InstalledSource, MangaCard) -> Unit,
    onGoSources: () -> Unit,
) {
    val sources by vm.installedSources.collectAsState()
    var selectedSourceIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showPicker by remember { mutableStateOf(false) }
    var items by remember { mutableStateOf<List<Pair<InstalledSource, MangaCard>>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }

    LaunchedEffect(selectedSourceIds, sources) {
        val active = sources.filter { selectedSourceIds.contains(it.id) }
        if (active.isEmpty()) {
            items = emptyList()
            return@LaunchedEffect
        }
        loading = true
        try {
            items = coroutineScope {
                active.map { src ->
                    async {
                        try {
                            vm.fetchFeed(src, 1, popular = false).map { src to it }
                        } catch (_: Throwable) {
                            emptyList()
                        }
                    }
                }.awaitAll().flatten()
            }
        } finally {
            loading = false
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                windowInsets = WindowInsets(0),
                title = { Text("Koma") },
                actions = {
                    IconButton(onClick = { showPicker = true }) {
                        Icon(Icons.Default.FilterList, contentDescription = "Select Sources")
                    }
                },
            )
        },
    ) { padding ->
        when {
            sources.isEmpty() -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("No sources installed yet.")
                    Spacer(Modifier.height(8.dp))
                    FilledTonalButton(onClick = onGoSources) { Text("Install Sources") }
                }
            }
            selectedSourceIds.isEmpty() -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("No sources selected for Dashboard.")
                    Spacer(Modifier.height(8.dp))
                    FilledTonalButton(onClick = { showPicker = true }) { Text("Select Sources") }
                }
            }
            loading -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            items.isEmpty() -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                Text("No items returned by selected sources.")
            }
            else -> LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 115.dp),
                modifier = Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(items, key = { (s, c) -> "${s.id}|${c.url}" }) { (src, card) ->
                    Card(modifier = Modifier.clickable { onOpenManga(src, card) }) {
                        Column {
                            AsyncImage(
                                model = card.coverUrl,
                                contentDescription = card.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxWidth().aspectRatio(0.7f),
                            )
                            Text(
                                card.title,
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

    if (showPicker) {
        var temp by remember(selectedSourceIds) { mutableStateOf(selectedSourceIds) }
        AlertDialog(
            onDismissRequest = { showPicker = false },
            title = { Text("Dashboard Sources") },
            text = {
                Column {
                    for (src in sources) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    temp = if (temp.contains(src.id)) temp - src.id else temp + src.id
                                },
                        ) {
                            Checkbox(
                                checked = temp.contains(src.id),
                                onCheckedChange = { c -> temp = if (c) temp + src.id else temp - src.id },
                            )
                            Text(src.name)
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { selectedSourceIds = temp; showPicker = false }) { Text("Apply") }
            },
            dismissButton = {
                TextButton(onClick = { selectedSourceIds = emptySet(); showPicker = false }) { Text("None") }
            },
        )
    }
}
