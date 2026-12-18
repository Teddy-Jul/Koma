package com.komik.koma.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmarks
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.lifecycle.viewmodel.compose.viewModel
import com.komik.koma.app.ui.AppViewModel
import com.komik.koma.app.ui.screens.*
import com.komik.koma.app.ui.theme.KomaTheme
import com.komik.koma.core.model.ChapterItem
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.MangaDetailModel

private sealed interface Route {
    data object Tabs : Route
    data object Repos : Route
    data class Browse(val source: InstalledSource) : Route
    data class Detail(val source: InstalledSource, val mangaUrl: String) : Route
    data class Reader(val source: InstalledSource, val detail: MangaDetailModel, val chapter: ChapterItem) : Route
    data class Web(val title: String, val url: String) : Route
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            KomaTheme {
                val vm: AppViewModel = viewModel()
                val installedSources by vm.installedSources.collectAsState()
                var currentTab by remember { mutableIntStateOf(0) }
                val backStack = remember { mutableStateListOf<Route>(Route.Tabs) }
                val top = backStack.last()

                fun push(r: Route) { backStack.add(r) }
                fun pop() { if (backStack.size > 1) backStack.removeAt(backStack.lastIndex) }

                BackHandler(enabled = backStack.size > 1) { pop() }
                BackHandler(enabled = backStack.size == 1 && currentTab != 0) { currentTab = 0 }

                when (top) {
                    Route.Tabs -> Scaffold(
                        bottomBar = {
                            NavigationBar {
                                NavigationBarItem(
                                    selected = currentTab == 0,
                                    onClick = { currentTab = 0 },
                                    icon = { Icon(Icons.Default.Home, contentDescription = null) },
                                    label = { Text("Dashboard") },
                                )
                                NavigationBarItem(
                                    selected = currentTab == 1,
                                    onClick = { currentTab = 1 },
                                    icon = { Icon(Icons.Default.Bookmarks, contentDescription = null) },
                                    label = { Text("Library") },
                                )
                                NavigationBarItem(
                                    selected = currentTab == 2,
                                    onClick = { currentTab = 2 },
                                    icon = { Icon(Icons.Default.Explore, contentDescription = null) },
                                    label = { Text("Sources") },
                                )
                                NavigationBarItem(
                                    selected = currentTab == 3,
                                    onClick = { currentTab = 3 },
                                    icon = { Icon(Icons.Default.Settings, contentDescription = null) },
                                    label = { Text("Settings") },
                                )
                            }
                        },
                    ) { padding ->
                        Box(modifier = Modifier.padding(padding)) {
                            when (currentTab) {
                                0 -> DashboardScreen(
                                    vm = vm,
                                    onOpenManga = { src, card -> push(Route.Detail(src, card.url)) },
                                    onGoSources = { currentTab = 2 },
                                )
                                1 -> LibraryScreen(
                                    vm = vm,
                                    onOpenBookmark = { sid, url ->
                                        installedSources.firstOrNull { it.id == sid }?.let { src ->
                                            push(Route.Detail(src, url))
                                        }
                                    },
                                )
                                2 -> SourcesScreen(
                                    vm = vm,
                                    onOpenRepos = { push(Route.Repos) },
                                    onOpenSource = { src -> push(Route.Browse(src)) },
                                )
                                3 -> SettingsScreen(
                                    vm = vm,
                                    onOpenRepos = { push(Route.Repos) },
                                )
                            }
                        }
                    }
                    Route.Repos -> ExtensionReposScreen(vm = vm, onBack = ::pop)
                    is Route.Browse -> SourceBrowseScreen(
                        vm = vm,
                        source = top.source,
                        onBack = ::pop,
                        onOpenManga = { card -> push(Route.Detail(top.source, card.url)) },
                        onOpenWebView = { t, u -> push(Route.Web(t, u)) },
                    )
                    is Route.Detail -> MangaDetailScreen(
                        vm = vm,
                        source = top.source,
                        mangaUrl = top.mangaUrl,
                        onBack = ::pop,
                        onOpenChapter = { d, c -> push(Route.Reader(top.source, d, c)) },
                        onOpenWebView = { t, u -> push(Route.Web(t, u)) },
                    )
                    is Route.Reader -> ReaderScreen(
                        vm = vm,
                        source = top.source,
                        detail = top.detail,
                        chapter = top.chapter,
                        onSelectChapter = { nextCh ->
                            backStack[backStack.lastIndex] = Route.Reader(top.source, top.detail, nextCh)
                        },
                        onBack = ::pop,
                    )
                    is Route.Web -> WebViewScreen(
                        title = top.title,
                        initialUrl = top.url,
                        onBack = ::pop,
                    )
                }
            }
        }
    }
}
