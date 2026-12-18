package com.komik.koma.app.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val KomaDarkColors = darkColorScheme(
    primary = Color(0xFF80CBC4),
    onPrimary = Color(0xFF003731),
    secondary = Color(0xFF4DB6AC),
    background = Color(0xFF101316),
    surface = Color(0xFF181C20),
    surfaceVariant = Color(0xFF23282E),
    surfaceContainerLow = Color(0xFF1A1F24),
    surfaceContainer = Color(0xFF1E2329),
    surfaceContainerHigh = Color(0xFF23282E),
    onBackground = Color(0xFFECEFF1),
    onSurface = Color(0xFFECEFF1),
    error = Color(0xFFEF5350),
)

@Composable
fun KomaTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = KomaDarkColors,
        content = content,
    )
}
