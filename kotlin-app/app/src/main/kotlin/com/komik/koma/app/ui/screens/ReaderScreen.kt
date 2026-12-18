package com.komik.koma.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.ViewCarousel
import androidx.compose.material.icons.filled.ViewDay
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import coil3.network.NetworkHeaders
import coil3.network.httpHeaders
import coil3.request.ImageRequest
import com.komik.koma.app.ui.AppViewModel
import com.komik.koma.core.model.ChapterItem
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.MangaDetailModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReaderScreen(
    vm: AppViewModel,
    source: InstalledSource,
    detail: MangaDetailModel,
    chapter: ChapterItem,
    onSelectChapter: (ChapterItem) -> Unit,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    var pages by remember { mutableStateOf<List<String>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var verticalMode by remember { mutableStateOf(true) }
    var showOverlay by remember { mutableStateOf(true) }
    var showChapterPicker by remember { mutableStateOf(false) }

    val listState = rememberLazyListState()
    val pagerState = rememberPagerState(pageCount = { pages.size.coerceAtLeast(1) })

    val chapters = detail.chapters
    val currentIdx = remember(chapters, chapter.url) {
        chapters.indexOfFirst { it.url == chapter.url }
    }
    // Detail chapters are typically newest-first; prev = older (index + 1), next = newer (index - 1)
    val prevChapter = if (currentIdx >= 0 && currentIdx + 1 < chapters.size) chapters[currentIdx + 1] else null
    val nextChapter = if (currentIdx > 0) chapters[currentIdx - 1] else null

    val headers = remember(source.id) {
        val map = vm.extLoader.getImageHeaders(source)
        val b = NetworkHeaders.Builder()
        for ((k, v) in map) b[k] = v
        b.build()
    }

    LaunchedEffect(source.id, chapter.url) {
        loading = true
        error = null
        try {
            pages = vm.fetchPages(source, chapter.url)
            vm.recordChapterRead(source, detail, chapter.url, chapter.name)
        } catch (t: Throwable) {
            if (t is kotlin.coroutines.cancellation.CancellationException) throw t
            error = t.message ?: "Failed to load pages"
        } finally {
            loading = false
        }
    }

    val currentPageIndex by remember(verticalMode, pages.size) {
        derivedStateOf {
            if (pages.isEmpty()) 0
            else if (verticalMode) listState.firstVisibleItemIndex.coerceIn(0, pages.lastIndex)
            else pagerState.currentPage.coerceIn(0, pages.lastIndex)
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { showOverlay = !showOverlay },
    ) {
        when {
            loading -> CircularProgressIndicator(modifier = Modifier.align(Alignment.Center))
            error != null -> Column(
                modifier = Modifier.align(Alignment.Center).padding(16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(error ?: "Error", color = Color.White)
            }
            pages.isEmpty() -> Text("No pages returned.", color = Color.White, modifier = Modifier.align(Alignment.Center))
            verticalMode -> LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
                itemsIndexed(pages, key = { idx, u -> "$idx|$u" }) { _, url ->
                    AsyncImage(
                        model = ImageRequest.Builder(context)
                            .data(url)
                            .httpHeaders(headers)
                            .build(),
                        contentDescription = null,
                        contentScale = ContentScale.FillWidth,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            else -> {
                HorizontalPager(state = pagerState, modifier = Modifier.fillMaxSize()) { idx ->
                    AsyncImage(
                        model = ImageRequest.Builder(context)
                            .data(pages[idx])
                            .httpHeaders(headers)
                            .build(),
                        contentDescription = null,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
        }

        // Right-side vertical scroll/page progress indicator
        if (pages.size > 1 && !loading) {
            val fraction = ((currentPageIndex + 1).toFloat() / pages.size.toFloat()).coerceIn(0f, 1f)
            Box(
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .padding(end = 4.dp, top = 72.dp, bottom = 72.dp)
                    .width(4.dp)
                    .fillMaxHeight()
                    .background(Color.White.copy(alpha = 0.18f), RoundedCornerShape(2.dp)),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .fillMaxHeight(fraction)
                        .background(MaterialTheme.colorScheme.primary, RoundedCornerShape(2.dp)),
                )
            }
        }

        if (showOverlay) {
            TopAppBar(
                title = { Text("${detail.title} • ${chapter.name}", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = { verticalMode = !verticalMode }) {
                        Icon(
                            if (verticalMode) Icons.Default.ViewCarousel else Icons.Default.ViewDay,
                            contentDescription = "Toggle Mode",
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = Color.Black.copy(alpha = 0.78f),
                    titleContentColor = Color.White,
                    navigationIconContentColor = Color.White,
                    actionIconContentColor = Color.White,
                ),
                modifier = Modifier.align(Alignment.TopCenter),
            )

            Surface(
                color = Color.Black.copy(alpha = 0.78f),
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth(),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    TextButton(
                        enabled = prevChapter != null,
                        onClick = { prevChapter?.let(onSelectChapter) },
                    ) {
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, contentDescription = null)
                        Text("Prev")
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .weight(1f)
                            .clickable { showChapterPicker = true }
                            .padding(horizontal = 8.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.Center,
                    ) {
                        Text(
                            text = "${chapter.name} • ${currentPageIndex + 1}/${pages.size} pages",
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.bodyMedium,
                        )
                        Icon(
                            Icons.Default.ArrowDropDown,
                            contentDescription = "Select Chapter",
                            tint = Color.White,
                        )
                    }

                    TextButton(
                        enabled = nextChapter != null,
                        onClick = { nextChapter?.let(onSelectChapter) },
                    ) {
                        Text("Next")
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
                    }
                }
            }
        }
    }

    if (showChapterPicker) {
        AlertDialog(
            onDismissRequest = { showChapterPicker = false },
            title = { Text("Chapters (${chapters.size})") },
            text = {
                LazyColumn(modifier = Modifier.heightIn(max = 360.dp)) {
                    items(chapters, key = { it.url }) { ch ->
                        val active = ch.url == chapter.url
                        ListItem(
                            modifier = Modifier.clickable {
                                showChapterPicker = false
                                if (!active) onSelectChapter(ch)
                            },
                            headlineContent = {
                                Text(
                                    ch.name,
                                    color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                                )
                            },
                        )
                        HorizontalDivider()
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showChapterPicker = false }) { Text("Close") }
            },
        )
    }
}
