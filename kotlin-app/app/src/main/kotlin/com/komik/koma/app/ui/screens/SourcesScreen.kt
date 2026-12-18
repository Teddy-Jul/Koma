package com.komik.koma.app.ui.screens

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.komik.koma.app.ui.AppViewModel
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.RepoExtensionEntry
import java.util.Locale

private fun langDisplayName(code: String): String {
    val c = code.trim().lowercase()
    return when (c) {
        "multi" -> "Multi-Language"
        "all" -> "Multi-Language"
        "zh-hans", "zh_cn" -> "Chinese (Simplified)"
        "zh-hant", "zh_tw" -> "Chinese (Traditional)"
        "pt-br", "pt_br" -> "Portuguese (Brazil)"
        "es-419" -> "Spanish (Latin America)"
        else -> {
            val loc = Locale.forLanguageTag(c.replace('_', '-'))
            val name = loc.getDisplayName(Locale.ENGLISH)
            if (name.isNullOrBlank() || name.equals(c, ignoreCase = true)) {
                c.uppercase()
            } else {
                "$name (${c.uppercase()})"
            }
        }
    }
}

private fun langComparator(): Comparator<String> = Comparator { a, b ->
    fun rank(code: String): Int = when (code.trim().lowercase()) {
        "id" -> 0
        "en" -> 1
        else -> 2
    }
    val ra = rank(a)
    val rb = rank(b)
    if (ra != rb) ra.compareTo(rb)
    else langDisplayName(a).lowercase().compareTo(langDisplayName(b).lowercase())
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun SourcesScreen(
    vm: AppViewModel,
    onOpenRepos: () -> Unit,
    onOpenSource: (InstalledSource) -> Unit,
) {
    val installed by vm.installedSources.collectAsState()
    val extensions by vm.repoExtensions.collectAsState()
    val loading by vm.extLoading.collectAsState()
    val error by vm.extError.collectAsState()
    val selectedLangs by vm.selectedLangs.collectAsState()
    val hideNsfw by vm.hideNsfw.collectAsState()

    var tabIndex by remember { mutableIntStateOf(0) }
    var search by remember { mutableStateOf("") }
    var showLangDialog by remember { mutableStateOf(false) }
    var showAddUrlDialog by remember { mutableStateOf(false) }
    var addUrlInput by remember { mutableStateOf("") }
    var addNameInput by remember { mutableStateOf("") }
    var addUrlError by remember { mutableStateOf<String?>(null) }
    var pendingInstall by remember { mutableStateOf<RepoExtensionEntry?>(null) }
    var menuSource by remember { mutableStateOf<InstalledSource?>(null) }
    var editSource by remember { mutableStateOf<InstalledSource?>(null) }
    var editName by remember { mutableStateOf("") }
    var editUrl by remember { mutableStateOf("") }
    var busyIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var collapsedSections by remember { mutableStateOf<Set<String>>(emptySet()) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) {
        if (extensions.isEmpty()) vm.loadRepoExtensions()
    }

    val installedMap = remember(installed) { installed.associateBy { it.id } }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            windowInsets = WindowInsets(0),
            title = { Text("Sources") },
            actions = {
                if (tabIndex == 0) {
                    IconButton(onClick = { showAddUrlDialog = true }) {
                        Icon(Icons.Default.AddLink, contentDescription = "Add Website by URL")
                    }
                } else {
                    IconButton(onClick = { showLangDialog = true }) {
                        Icon(Icons.Default.Translate, contentDescription = "Language Filter")
                    }
                    IconButton(onClick = onOpenRepos) {
                        Icon(Icons.Default.Extension, contentDescription = "Extension Repositories")
                    }
                }
            },
        )
        TabRow(selectedTabIndex = tabIndex) {
            Tab(selected = tabIndex == 0, onClick = { tabIndex = 0 }, text = { Text("Installed (${installed.size})") })
            Tab(selected = tabIndex == 1, onClick = { tabIndex = 1 }, text = { Text("Extensions") })
        }

        statusMessage?.let { msg ->
            Snackbar(
                modifier = Modifier.padding(8.dp),
                action = { TextButton(onClick = { statusMessage = null }) { Text("OK") } },
            ) { Text(msg) }
        }

        if (tabIndex == 0) {
            if (installed.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("No sources installed yet.", style = MaterialTheme.typography.bodyLarge)
                        Spacer(Modifier.height(8.dp))
                        FilledTonalButton(onClick = { tabIndex = 1 }) { Text("Browse Extensions") }
                    }
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(installed, key = { it.id }) { src ->
                        ListItem(
                            modifier = Modifier.combinedClickable(
                                onClick = { onOpenSource(src) },
                                onLongClick = { menuSource = src },
                            ),
                            leadingContent = {
                                AsyncImage(
                                    model = src.iconUrl,
                                    contentDescription = src.name,
                                    modifier = Modifier.size(40.dp),
                                )
                            },
                            headlineContent = {
                                Text(
                                    src.name,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    color = if (src.enabled) MaterialTheme.colorScheme.onSurface
                                    else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.45f),
                                )
                            },
                            supportingContent = {
                                val flags = buildList {
                                    add(src.langs.joinToString(", ").uppercase())
                                    add("v${src.version}")
                                    if (src.incognito) add("Incognito")
                                    if (!src.enabled) add("Disabled")
                                }.joinToString(" • ")
                                Text(flags)
                            },
                            trailingContent = {
                                IconButton(onClick = { menuSource = src }) {
                                    Icon(Icons.Default.MoreVert, contentDescription = "Options")
                                }
                            },
                        )
                        HorizontalDivider()
                    }
                }
            }
        } else {
            OutlinedTextField(
                value = search,
                onValueChange = { search = it },
                placeholder = { Text("Search extensions...") },
                singleLine = true,
                leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(12.dp),
            )

            if (loading && extensions.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            } else if (error != null && extensions.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(error ?: "Failed to load", color = MaterialTheme.colorScheme.error)
                        Spacer(Modifier.height(8.dp))
                        Button(onClick = { vm.loadRepoExtensions() }) { Text("Retry") }
                    }
                }
            } else {
                val filtered = remember(extensions, search, selectedLangs, hideNsfw) {
                    val q = search.trim().lowercase()
                    extensions.filter { ext ->
                        if (hideNsfw && ext.nsfw) return@filter false
                        if (selectedLangs.isNotEmpty()) {
                            val isMulti = ext.langs.size > 1 || ext.langs.any { it.equals("all", ignoreCase = true) }
                            val matchesLang = ext.langs.any { selectedLangs.contains(it.lowercase()) } ||
                                (isMulti && selectedLangs.contains("multi"))
                            if (!matchesLang) return@filter false
                        }
                        if (q.isNotEmpty() && !ext.name.lowercase().contains(q) && !ext.baseUrl.lowercase().contains(q)) {
                            return@filter false
                        }
                        true
                    }
                }

                val installedGroup = remember(filtered, installedMap) {
                    filtered.filter { installedMap.containsKey(it.id) }.sortedBy { it.name.lowercase() }
                }
                val byLang = remember(filtered, installedMap) {
                    val map = sortedMapOf<String, MutableList<RepoExtensionEntry>>(langComparator())
                    for (ext in filtered) {
                        if (installedMap.containsKey(ext.id)) continue
                        val isMulti = ext.langs.size > 1 || ext.langs.any { it.equals("all", ignoreCase = true) }
                        val lang = if (isMulti) {
                            "MULTI"
                        } else {
                            ext.langs.firstOrNull()?.takeIf { it.isNotBlank() }?.uppercase() ?: "EN"
                        }
                        map.getOrPut(lang) { mutableListOf() }.add(ext)
                    }
                    map.values.forEach { list -> list.sortBy { it.name.lowercase() } }
                    map
                }

                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    if (installedGroup.isNotEmpty()) {
                        val key = "INSTALLED"
                        val collapsed = collapsedSections.contains(key)
                        item(key = "hdr_$key") {
                            SectionHeader("Installed (${installedGroup.size})", collapsed) {
                                collapsedSections = if (collapsed) collapsedSections - key else collapsedSections + key
                            }
                        }
                        if (!collapsed) {
                            items(installedGroup, key = { "inst_${it.id}" }) { ext ->
                                ExtensionRow(
                                    ext = ext,
                                    isInstalled = true,
                                    isBusy = busyIds.contains(ext.id),
                                    onAction = {
                                        installedMap[ext.id]?.let { vm.uninstallSource(it) }
                                    },
                                )
                            }
                        }
                    }

                    for ((lang, list) in byLang) {
                        val collapsed = collapsedSections.contains(lang)
                        item(key = "hdr_$lang") {
                            SectionHeader("${langDisplayName(lang)} (${list.size})", collapsed) {
                                collapsedSections = if (collapsed) collapsedSections - lang else collapsedSections + lang
                            }
                        }
                        if (!collapsed) {
                            items(list, key = { "ext_${lang}_${it.id}" }) { ext ->
                                ExtensionRow(
                                    ext = ext,
                                    isInstalled = false,
                                    isBusy = busyIds.contains(ext.id),
                                    onAction = { pendingInstall = ext },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    pendingInstall?.let { ext ->
        AlertDialog(
            onDismissRequest = { pendingInstall = null },
            title = { Text("Install ${ext.name}?") },
            text = {
                Text(
                    "This extension package will be downloaded into Koma's private storage (no separate app will be installed) and run inside Koma. Only install extensions from repositories you trust.",
                )
            },
            confirmButton = {
                FilledTonalButton(
                    onClick = {
                        pendingInstall = null
                        busyIds = busyIds + ext.id
                        vm.installExtension(ext) { err ->
                            busyIds = busyIds - ext.id
                            statusMessage = err ?: "Installed ${ext.name}"
                        }
                    },
                ) { Text("Install") }
            },
            dismissButton = {
                TextButton(onClick = { pendingInstall = null }) { Text("Cancel") }
            },
        )
    }

    if (showLangDialog) {
        val allLangs = remember(extensions) {
            val codes = extensions.flatMap { ext ->
                val isMulti = ext.langs.size > 1 || ext.langs.any { it.equals("all", ignoreCase = true) }
                if (isMulti) listOf("multi") + ext.langs else ext.langs
            }
                .map { it.lowercase() }
                .filter { it.isNotEmpty() && it != "all" }
                .distinct()
            codes.sortedWith(langComparator())
        }
        var temp by remember(selectedLangs) { mutableStateOf(selectedLangs) }
        AlertDialog(
            onDismissRequest = { showLangDialog = false },
            title = { Text("Filter Languages") },
            text = {
                LazyColumn(modifier = Modifier.heightIn(max = 360.dp)) {
                    items(allLangs) { lang ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    temp = if (temp.contains(lang)) temp - lang else temp + lang
                                }
                                .padding(vertical = 4.dp),
                        ) {
                            Checkbox(
                                checked = temp.contains(lang),
                                onCheckedChange = { checked ->
                                    temp = if (checked) temp + lang else temp - lang
                                },
                            )
                            Text(langDisplayName(lang))
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    vm.setSelectedLangs(temp)
                    showLangDialog = false
                }) { Text("Apply") }
            },
            dismissButton = {
                TextButton(onClick = {
                    vm.setSelectedLangs(emptySet())
                    showLangDialog = false
                }) { Text("Clear") }
            },
        )
    }

    if (showAddUrlDialog) {
        AlertDialog(
            onDismissRequest = { showAddUrlDialog = false },
            title = { Text("Add Website by URL") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = addUrlInput,
                        onValueChange = { addUrlInput = it; addUrlError = null },
                        label = { Text("Website URL (https://...)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = addNameInput,
                        onValueChange = { addNameInput = it },
                        label = { Text("Display Name (optional)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    addUrlError?.let {
                        Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                    }
                }
            },
            confirmButton = {
                FilledTonalButton(onClick = {
                    vm.addUrlSource(addUrlInput, addNameInput) { err ->
                        if (err != null) {
                            addUrlError = err
                        } else {
                            addUrlInput = ""
                            addNameInput = ""
                            showAddUrlDialog = false
                        }
                    }
                }) { Text("Add") }
            },
            dismissButton = {
                TextButton(onClick = { showAddUrlDialog = false }) { Text("Cancel") }
            },
        )
    }

    menuSource?.let { src ->
        AlertDialog(
            onDismissRequest = { menuSource = null },
            title = { Text(src.name) },
            text = {
                Column {
                    ListItem(
                        modifier = Modifier.clickable {
                            menuSource = null
                            onOpenSource(src)
                        },
                        leadingContent = { Icon(Icons.Default.OpenInNew, contentDescription = null) },
                        headlineContent = { Text("Open Source") },
                    )
                    ListItem(
                        modifier = Modifier.clickable {
                            menuSource = null
                            editName = src.name
                            editUrl = src.baseUrl
                            editSource = src
                        },
                        leadingContent = { Icon(Icons.Default.Edit, contentDescription = null) },
                        headlineContent = { Text("Edit") },
                    )
                    ListItem(
                        modifier = Modifier.clickable {
                            vm.updateSource(src.copy(incognito = !src.incognito))
                            menuSource = null
                        },
                        leadingContent = { Icon(Icons.Default.VisibilityOff, contentDescription = null) },
                        headlineContent = { Text(if (src.incognito) "Disable Incognito" else "Enable Incognito") },
                    )
                    ListItem(
                        modifier = Modifier.clickable {
                            vm.updateSource(src.copy(enabled = !src.enabled))
                            menuSource = null
                        },
                        leadingContent = { Icon(Icons.Default.PowerSettingsNew, contentDescription = null) },
                        headlineContent = { Text(if (src.enabled) "Disable Source" else "Enable Source") },
                    )
                    ListItem(
                        modifier = Modifier.clickable {
                            vm.uninstallSource(src)
                            menuSource = null
                        },
                        leadingContent = { Icon(Icons.Default.DeleteOutline, contentDescription = null) },
                        headlineContent = { Text("Delete / Uninstall") },
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { menuSource = null }) { Text("Close") }
            },
        )
    }

    editSource?.let { src ->
        AlertDialog(
            onDismissRequest = { editSource = null },
            title = { Text("Edit ${src.name}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = editName,
                        onValueChange = { editName = it },
                        label = { Text("Name") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = editUrl,
                        onValueChange = { editUrl = it },
                        label = { Text("Base URL") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                FilledTonalButton(onClick = {
                    val cleanName = editName.trim().ifEmpty { src.name }
                    val cleanUrl = editUrl.trim().trimEnd('/').ifEmpty { src.baseUrl }
                    vm.updateSource(src.copy(name = cleanName, baseUrl = cleanUrl))
                    editSource = null
                }) { Text("Save") }
            },
            dismissButton = {
                TextButton(onClick = { editSource = null }) { Text("Cancel") }
            },
        )
    }
}

@Composable
private fun SectionHeader(title: String, collapsed: Boolean, onToggle: () -> Unit) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onToggle),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(title, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Icon(
                if (collapsed) Icons.Default.ExpandMore else Icons.Default.ExpandLess,
                contentDescription = null,
            )
        }
    }
}

@Composable
private fun ExtensionRow(
    ext: RepoExtensionEntry,
    isInstalled: Boolean,
    isBusy: Boolean,
    onAction: () -> Unit,
) {
    ListItem(
        leadingContent = {
            AsyncImage(
                model = ext.iconUrl,
                contentDescription = ext.name,
                modifier = Modifier.size(36.dp),
            )
        },
        headlineContent = { Text(ext.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Text("${ext.langs.joinToString(", ").uppercase()} • v${ext.version}${if (ext.nsfw) " • 18+" else ""}")
        },
        trailingContent = {
            if (isBusy) {
                CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
            } else if (isInstalled) {
                OutlinedButton(onClick = onAction) { Text("Uninstall") }
            } else {
                FilledTonalButton(onClick = onAction) { Text("Install") }
            }
        },
    )
    HorizontalDivider()
}
