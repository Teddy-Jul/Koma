package com.komik.koma.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ReceiptLong
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.komik.koma.app.ui.AppViewModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    vm: AppViewModel,
    onOpenRepos: () -> Unit,
) {
    val hideNsfw by vm.hideNsfw.collectAsState()
    val logs by vm.logs.collectAsState()
    var showLogs by remember { mutableStateOf(false) }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0),
            title = { Text("Settings") },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                SettingsGroupCard("Preferences") {
                    ListItem(
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        headlineContent = { Text("Hide 18+ Extensions") },
                        supportingContent = { Text("Filter NSFW entries in Extensions tab") },
                        trailingContent = {
                            Switch(checked = hideNsfw, onCheckedChange = { vm.setHideNsfw(it) })
                        },
                    )
                }
            }
            item {
                SettingsGroupCard("Sources & Extensions") {
                    ListItem(
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        modifier = Modifier.clickable(onClick = onOpenRepos),
                        leadingContent = { Icon(Icons.Default.Extension, contentDescription = null) },
                        headlineContent = { Text("Extension Repositories") },
                        supportingContent = { Text("Manage repository URLs (index.pb / index.min.json)") },
                    )
                }
            }
            item {
                SettingsGroupCard("Privacy & Storage") {
                    ListItem(
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        modifier = Modifier.clickable { vm.clearWebCookiesAndCache() },
                        leadingContent = { Icon(Icons.Default.CleaningServices, contentDescription = null) },
                        headlineContent = { Text("Clear Cookies & Cache") },
                        supportingContent = { Text("Remove WebView cookies, storage, and image cache") },
                    )
                }
            }
            item {
                SettingsGroupCard("Diagnostics") {
                    ListItem(
                        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                        modifier = Modifier.clickable {
                            vm.refreshAllLocal()
                            showLogs = true
                        },
                        leadingContent = { Icon(Icons.AutoMirrored.Filled.ReceiptLong, contentDescription = null) },
                        headlineContent = { Text("App Logs") },
                        supportingContent = { Text("${logs.size} recent entries") },
                    )
                }
            }
        }
    }

    if (showLogs) {
        AlertDialog(
            onDismissRequest = { showLogs = false },
            title = { Text("App Logs") },
            text = {
                LazyColumn(modifier = Modifier.heightIn(max = 380.dp)) {
                    items(logs, key = { it.id }) { entry ->
                        Text(
                            "[${entry.level}][${entry.tag}] ${entry.message}",
                            style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.padding(vertical = 3.dp),
                        )
                        HorizontalDivider()
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showLogs = false }) { Text("Close") }
            },
            dismissButton = {
                TextButton(onClick = { vm.clearLogs() }) { Text("Clear") }
            },
        )
    }
}

@Composable
private fun SettingsGroupCard(title: String, content: @Composable ColumnScope.() -> Unit) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer),
    ) {
        Column(modifier = Modifier.padding(vertical = 6.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
            )
            content()
        }
    }
}
