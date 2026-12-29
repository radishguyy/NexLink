package com.nexlink.app

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

// Notion-inspired strict black & white light palette
private val LightColors = lightColorScheme(
    primary = Color(0xFF191919),
    onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFF1F1EF),
    onPrimaryContainer = Color(0xFF191919),
    secondary = Color(0xFF191919),
    onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFFF1F1EF),
    onSecondaryContainer = Color(0xFF191919),
    background = Color(0xFFFFFFFF),
    onBackground = Color(0xFF191919),
    surface = Color(0xFFF7F7F5),
    onSurface = Color(0xFF191919),
    surfaceVariant = Color(0xFFF1F1EF),
    onSurfaceVariant = Color(0xFF787774),
    surfaceContainerLowest = Color(0xFFFFFFFF),
    surfaceContainerLow = Color(0xFFFBFBFA),
    surfaceContainer = Color(0xFFF7F7F5),
    surfaceContainerHigh = Color(0xFFFFFFFF),
    surfaceContainerHighest = Color(0xFFF1F1EF),
    outline = Color(0xFFE9E9E7),
    outlineVariant = Color(0xFFE9E9E7)
)

// Notion-inspired strict black & white dark palette
private val DarkColors = darkColorScheme(
    primary = Color(0xFFFFFFFF),
    onPrimary = Color(0xFF191919),
    primaryContainer = Color(0xFF2A2A2A),
    onPrimaryContainer = Color(0xFFFFFFFF),
    secondary = Color(0xFFFFFFFF),
    onSecondary = Color(0xFF191919),
    secondaryContainer = Color(0xFF2A2A2A),
    onSecondaryContainer = Color(0xFFFFFFFF),
    background = Color(0xFF191919),
    onBackground = Color(0xFFFFFFFF),
    surface = Color(0xFF202020),
    onSurface = Color(0xFFFFFFFF),
    surfaceVariant = Color(0xFF2A2A2A),
    onSurfaceVariant = Color(0xFF9B9A97),
    surfaceContainerLowest = Color(0xFF191919),
    surfaceContainerLow = Color(0xFF202020),
    surfaceContainer = Color(0xFF222222),
    surfaceContainerHigh = Color(0xFF202020),
    surfaceContainerHighest = Color(0xFF2A2A2A),
    outline = Color(0xFF2F2F2F),
    outlineVariant = Color(0xFF2F2F2F)
)

@Composable
fun NexLinkTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit
) {
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColors else LightColors,
        content = content
    )
}
