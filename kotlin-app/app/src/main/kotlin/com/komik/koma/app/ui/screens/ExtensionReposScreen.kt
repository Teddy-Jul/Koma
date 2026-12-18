package com.komik.koma.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.komik.koma.app.ui.AppViewModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ExtensionReposScreen(
    vm: AppViewModel,
    onBack: () -> Unit,
) {
    val repos by vm.repos.collectAsState()
    var showAdd by remember { mutableStateOf(false) }
    var inputUrl by remember { mutableStateOf("") }
    var errorText by remember { mutableStateOf<String?>(null) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Extension Repositories") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = { showAdd = true }) {
                        Icon(Icons.Default.Add, contentDescription = "Add Repository")
                    }
                },
            )
        },
    ) { padding ->
        if (repos.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
                contentAlignment = androidx.compose.ui.Alignment.Center,
            ) {
                Text("No repositories added yet. Tap + to add one.")
            }
        } else {
            LazyColumn(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
            ) {
                items(repos, key = { it }) { repo ->
                    ListItem(
                        headlineContent = { Text(repo, maxLines = 2, overflow = TextOverflow.Ellipsis) },
                        trailingContent = {
                            IconButton(onClick = { vm.removeRepo(repo) }) {
                                Icon(Icons.Default.DeleteOutline, contentDescription = "Delete")
                            }
                        },
                    )
                    HorizontalDivider()
                }
            }
        }
    }

    if (showAdd) {
        AlertDialog(
            onDismissRequest = { showAdd = false },
            title = { Text("Add Extension Repository") },
            text = {
                Column {
                    OutlinedTextField(
                        value = inputUrl,
                        onValueChange = {
                            inputUrl = it
                            errorText = null
                        },
                        label = { Text("Repository URL (index.pb / index.min.json)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    errorText?.let {
                        Spacer(Modifier.height(6.dp))
                        Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                    }
                }
            },
            confirmButton = {
                FilledTonalButton(
                    onClick = {
                        vm.addRepo(inputUrl) { err ->
                            if (err != null) {
                                errorText = err
                            } else {
                                inputUrl = ""
                                showAdd = false
                            }
                        }
                    },
                ) { Text("Add") }
            },
            dismissButton = {
                TextButton(onClick = { showAdd = false }) { Text("Cancel") }
            },
        )
    }
}
