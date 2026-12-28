package com.loganscott.gigbook.ui

import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.loganscott.gigbook.data.Market
import com.loganscott.gigbook.data.Session
import com.loganscott.gigbook.data.friendly
import com.loganscott.gigbook.logic.*
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.launch

// MARK: Navigation: each tab keeps its own stack of screens, like the iPhone app's NavigationStack.
// "Sheets" (editors, forms) are pushed onto the same stack and close with nav.pop().

class Navigator(root: @Composable () -> Unit) {
    class Entry(val id: Long, val content: @Composable () -> Unit)

    private var next = 1L
    val stack = mutableStateListOf(Entry(0, root))
    fun push(screen: @Composable () -> Unit) { stack.add(Entry(next++, screen)) }
    fun pop() { if (stack.size > 1) stack.removeAt(stack.lastIndex) }
    fun popToRoot() { while (stack.size > 1) stack.removeAt(stack.lastIndex) }
}

val LocalNav = staticCompositionLocalOf<Navigator> { error("No navigator") }

@Composable
fun NavHost(nav: Navigator, active: Boolean = true) {
    CompositionLocalProvider(LocalNav provides nav) {
        BackHandler(enabled = active && nav.stack.size > 1) { nav.pop() }
        // Every screen in the stack stays composed (so going back finds it as it was); only the top
        // one is laid out and shown.
        nav.stack.forEachIndexed { i, entry ->
            key(entry.id) {
                val top = i == nav.stack.lastIndex
                Box(if (top) Modifier.fillMaxSize() else Modifier.size(0.dp).clipToBounds()) { entry.content() }
            }
        }
    }
}

// MARK: Look

// The "Neon Afterhours" theme, the same as the iPhone app's Brand.swift and the web app's app.css
// (branding/Neon Afterhours Theme Design Board.png): hot pink on black, always dark.

/** Primary pink (#FF2E93): buttons, links, the logo, toggles. */
val Pink = Color(0xFFFF2E93)
val PinkSoft = Color(0x29FF2E93)
/** Secondary pink (#FF6FB5). */
val PinkSecondary = Color(0xFFFF6FB5)
/** Magenta accent (#FF1FD2): the like heart, badges, the far end of the pink fade. */
val NeonMagenta = Color(0xFFFF1FD2)
val PinkDark = NeonMagenta
/** Laser cyan (#00E5FF): unread dots and the venue map's pins. */
val LaserCyan = Color(0xFF00E5FF)
/** Acid lime (#C6FF1A): venue map pins where you have an upcoming booked gig. */
val AcidLime = Color(0xFFC6FF1A)
/** Text on pink: black reads at 6.1:1 on the pink, white only 3.5:1. */
val OnPink = Color.Black
/** Rows (#0F0B0D), raised cards (#1A1317), dividers (#2E272B), secondary text (#F0BFD8). */
val RowSurface = Color(0xFF0F0B0D)
val Raised = Color(0xFF1A1317)
val BorderLine = Color(0xFF2E272B)
val TextSecondary = Color(0xFFF0BFD8)
/** The edge of a selected or featured card: primary pink at 45%. */
val GlowRing = Color(0x73FF2E93)

/** Unbounded (res/font, OFL licence): the wide, heavy headline face from the v2 design boards
 *  (branding/Artist Sphere v2 design boards.pdf). Kept under its old name so every heading switches. */
val ArchivoExpanded = androidx.compose.ui.text.font.FontFamily(
    androidx.compose.ui.text.font.Font(com.loganscott.gigbook.R.font.unbounded_bold, androidx.compose.ui.text.font.FontWeight.Bold),
    androidx.compose.ui.text.font.Font(com.loganscott.gigbook.R.font.unbounded_extrabold, androidx.compose.ui.text.font.FontWeight.ExtraBold),
    androidx.compose.ui.text.font.Font(com.loganscott.gigbook.R.font.unbounded_black, androidx.compose.ui.text.font.FontWeight.Black),
)

private val BaseType = androidx.compose.material3.Typography()

/** Headlines and screen titles in Archivo Expanded; everything else as Material's defaults. */
val ArtistSphereType = BaseType.copy(
    displayLarge = BaseType.displayLarge.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.Black),
    displayMedium = BaseType.displayMedium.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.Black),
    displaySmall = BaseType.displaySmall.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold),
    headlineLarge = BaseType.headlineLarge.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold),
    headlineMedium = BaseType.headlineMedium.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold),
    headlineSmall = BaseType.headlineSmall.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold),
    titleLarge = BaseType.titleLarge.copy(fontFamily = ArchivoExpanded, fontWeight = androidx.compose.ui.text.font.FontWeight.ExtraBold),
)

@Composable
fun ArtistSphereTheme(content: @Composable () -> Unit) {
    // Always the black-and-pink dark look, whatever the phone's setting, like the iPhone app.
    val scheme = darkColorScheme(
        primary = Pink, onPrimary = OnPink, secondary = Pink, onSecondary = OnPink,
        tertiary = LaserCyan, onTertiary = Color.Black, error = Color(0xFFFF453A),
        background = Color.Black, onBackground = Color(0xFFF4F4F4),
        surface = Color.Black, onSurface = Color(0xFFF4F4F4),
        surfaceVariant = Raised, onSurfaceVariant = TextSecondary,
        surfaceContainerLowest = Color.Black, surfaceContainerLow = RowSurface, surfaceContainer = RowSurface,
        surfaceContainerHigh = Raised, surfaceContainerHighest = Raised,
        outline = BorderLine, outlineVariant = BorderLine,
        primaryContainer = PinkSoft, onPrimaryContainer = Pink,
        secondaryContainer = Raised, onSecondaryContainer = Color(0xFFF4F4F4),
    )
    MaterialTheme(colorScheme = scheme, typography = ArtistSphereType, content = content)
}

/**
 * A screen with a top bar; a back arrow when it isn't a tab's first screen. `header` sits just under
 * the bar (the artists' Pay | Gigs switch).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Screen(
    title: String,
    back: Boolean = LocalNav.current.stack.size > 1,
    onBack: (() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    navigation: @Composable (() -> Unit)? = null,
    bottomBar: @Composable () -> Unit = {},
    header: @Composable (() -> Unit)? = null,
    content: @Composable (PaddingValues) -> Unit,
) {
    val nav = LocalNav.current
    Scaffold(
        topBar = {
          Column {
            TopAppBar(
                title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    when {
                        navigation != null -> navigation()
                        back -> IconButton(onClick = { onBack?.invoke() ?: nav.pop() }) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back")
                        }
                    }
                },
                actions = actions,
            )
            header?.let { Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) { it() } }
          }
        },
        bottomBar = bottomBar,
        // The tab bar below already makes room for the phone's own navigation bar.
        contentWindowInsets = ScaffoldDefaults.contentWindowInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal),
        content = content,
    )
}

/** Cancel on the left, a confirm button (or a spinner while busy) on the right, like iOS sheets. */
@Composable
fun FormScreen(
    title: String, confirm: String?, busy: Boolean = false, confirmEnabled: Boolean = true,
    onCancel: (() -> Unit)? = null, onConfirm: () -> Unit = {}, content: @Composable ColumnScope.() -> Unit,
) {
    val nav = LocalNav.current
    Screen(
        title,
        navigation = { TextButton(onClick = { onCancel?.invoke() ?: nav.pop() }, enabled = !busy) { Text("Cancel") } },
        actions = {
            if (busy) CircularProgressIndicator(Modifier.size(24.dp).padding(end = 4.dp), strokeWidth = 2.dp)
            else if (confirm != null) TextButton(onClick = onConfirm, enabled = confirmEnabled) { Text(confirm, fontWeight = FontWeight.Bold) }
        },
    ) { pad -> FormColumn(pad, content) }
}

@Composable
fun FormColumn(pad: PaddingValues, content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.padding(pad).fillMaxSize().imePadding().verticalScrollable().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
        content = content,
    )
}

@Composable
fun Modifier.verticalScrollable() = this.verticalScroll(rememberScrollState())

// MARK: Pieces

/** A round profile photo, or an initial when there isn't one. */
@Composable
fun Avatar(url: String, name: String, size: Dp = 56.dp) {
    PhotoOrArt(url, name, size, Modifier.size(size).clip(CircleShape))
}

/** A rounded-square picture for list rows (venues, artists, labels). */
@Composable
fun Thumb(url: String, name: String, size: Dp = 58.dp) {
    PhotoOrArt(url, name, size, Modifier.size(size).clip(RoundedCornerShape(size * 0.28f)))
}

/** A photo, or the stage-light art with the name's first letter while there's none. */
@Composable
private fun PhotoOrArt(url: String, name: String, size: Dp, modifier: Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        StageArt(name, Modifier.fillMaxSize())
        if (url.isNotEmpty()) {
            AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        } else {
            Text(name.trim().take(1).uppercase(), color = Color.White.copy(alpha = 0.92f), fontFamily = ArchivoExpanded,
                fontWeight = FontWeight.ExtraBold, fontSize = (size.value * 0.4f).sp)
        }
    }
}

/** Soft stage lights on near-black, the same for the same name on every device (StageLights). */
@Composable
fun StageArt(seed: String, modifier: Modifier = Modifier) {
    val lights = remember(seed) { com.loganscott.gigbook.logic.StageLights.lights(seed) }
    androidx.compose.foundation.Canvas(modifier) {
        drawRect(Color(0xFF000000 or com.loganscott.gigbook.logic.StageLights.BACKGROUND))
        val side = maxOf(size.width, size.height)
        for (l in lights) {
            val c = Color(0xFF000000 or l.color)
            val center = androidx.compose.ui.geometry.Offset((l.x * size.width).toFloat(), (l.y * size.height).toFloat())
            val r = (l.radius * side).toFloat()
            drawCircle(
                androidx.compose.ui.graphics.Brush.radialGradient(listOf(c.copy(alpha = l.opacity.toFloat()), c.copy(alpha = 0f)), center, r),
                r, center, blendMode = androidx.compose.ui.graphics.BlendMode.Screen,
            )
        }
    }
}

@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) {
    Text(text.uppercase(), modifier.padding(top = 8.dp), style = MaterialTheme.typography.labelMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
fun Footnote(text: String, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = color)
}

/** A rounded card holding rows, like an iOS form section. */
@Composable
fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp), content = content,
    )
}

@Composable
fun LabeledRow(label: String, value: String, bold: Boolean = false, onClick: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), fontWeight = if (bold) FontWeight.Bold else null)
        Text(value, color = if (bold) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
            fontWeight = if (bold) FontWeight.Bold else null, textAlign = TextAlign.End)
    }
}

@Composable
fun Field(
    value: String, onChange: (String) -> Unit, label: String, modifier: Modifier = Modifier, singleLine: Boolean = true,
    minLines: Int = 1, keyboard: KeyboardType = KeyboardType.Text, max: Int? = null, password: Boolean = false,
) {
    OutlinedTextField(
        value, { onChange(if (max != null) it.take(max) else it) }, modifier.fillMaxWidth(), label = { Text(label) },
        singleLine = singleLine, minLines = minLines, keyboardOptions = KeyboardOptions(keyboardType = keyboard),
        visualTransformation = if (password) androidx.compose.ui.text.input.PasswordVisualTransformation()
        else androidx.compose.ui.text.input.VisualTransformation.None,
    )
}

/** A number field that keeps what's typed as text, so "12." doesn't jump. */
@Composable
fun NumberField(value: Double, onChange: (Double) -> Unit, label: String, prefix: String? = "$", decimals: Boolean = true) {
    var text by remember { mutableStateOf(if (value == 0.0) "" else if (decimals) trimNumber(value) else value.toLong().toString()) }
    LaunchedEffect(value) { if ((text.toDoubleOrNull() ?: 0.0) != value) text = if (value == 0.0) "" else trimNumber(value) }
    OutlinedTextField(
        text, { t -> val clean = t.filter { it.isDigit() || (decimals && it == '.') }; text = clean; onChange(clean.toDoubleOrNull() ?: 0.0) },
        Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true, prefix = prefix?.let { { Text(it) } },
        keyboardOptions = KeyboardOptions(keyboardType = if (decimals) KeyboardType.Decimal else KeyboardType.Number),
    )
}

private fun trimNumber(v: Double) = if (v == Math.floor(v)) v.toLong().toString() else v.toString()

@Composable
fun IntField(value: Int, onChange: (Int) -> Unit, label: String) =
    NumberField(value.toDouble(), { onChange(it.toInt()) }, label, prefix = null, decimals = false)

/** "Set length 1 h 30 min" with − and +, like an iOS Stepper. */
@Composable
fun Stepper(label: String, value: String, onMinus: () -> Unit, onPlus: () -> Unit, minusEnabled: Boolean = true, plusEnabled: Boolean = true) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant)
        IconButton(onClick = onMinus, enabled = minusEnabled) { Icon(Icons.Default.Remove, "Less") }
        IconButton(onClick = onPlus, enabled = plusEnabled) { Icon(Icons.Default.Add, "More") }
    }
}

@Composable
fun MinutesStepper(label: String, minutes: Int, max: Int = 720, onChange: (Int) -> Unit) =
    Stepper(label, if (minutes == 0) "Not set" else GigPlan.setLength(minutes),
        { onChange(maxOf(0, minutes - 15)) }, { onChange(minOf(max, minutes + 15)) }, minutes > 0, minutes < max)

@Composable
fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit, enabled: Boolean = true) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, onChange, enabled = enabled)
    }
}

/** A dropdown, like an iOS Picker. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T> Picker(label: String, options: List<T>, selected: T, text: (T) -> String, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    ExposedDropdownMenuBox(open, { open = it }) {
        OutlinedTextField(text(selected), {}, Modifier.fillMaxWidth().menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable),
            readOnly = true, label = { Text(label) }, trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(open) })
        ExposedDropdownMenu(open, { open = false }) {
            options.forEach { o -> DropdownMenuItem({ Text(text(o)) }, { onSelect(o); open = false }) }
        }
    }
}

@Composable
fun <T> Segmented(options: List<T>, selected: T, text: (T) -> String, onSelect: (T) -> Unit) {
    // White pills (the chosen one) on raised dark ones, like the iPhone app's PillPicker.
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        options.forEach { o ->
            val on = o == selected
            Text(text(o), Modifier.clip(CircleShape).background(if (on) Color.White else Raised)
                .clickable(role = androidx.compose.ui.semantics.Role.Tab) { onSelect(o) }
                .semantics { this.selected = on }
                .padding(horizontal = 16.dp, vertical = 9.dp),
                color = if (on) Color.Black else TextSecondary, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1)
        }
    }
}

/** Genres as small capsules. */
@Composable
fun GenreTags(genres: List<String>) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        genres.forEach {
            Text(it, Modifier.clip(CircleShape).background(PinkSoft).padding(horizontal = 8.dp, vertical = 4.dp),
                style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
        }
    }
}

/** Up to eight genres. */
@Composable
fun GenrePicker(genres: List<String>, onChange: (List<String>) -> Unit) {
    val nav = LocalNav.current
    LabeledRow("Genres", if (genres.isEmpty()) "None" else genres.joinToString(", ")) {
        nav.push {
            var picked by remember { mutableStateOf(genres) }
            Screen("Genres (up to 8)") { pad ->
                Column(Modifier.padding(pad).verticalScrollable()) {
                    Genres.families.forEach { f ->
                        Text(f.name.uppercase(), Modifier.padding(start = 16.dp, top = 20.dp, bottom = 4.dp),
                            color = Pink, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
                        f.genres.forEach { g ->
                            Row(Modifier.fillMaxWidth().clickable {
                                picked = if (g in picked) picked - g else if (picked.size < 8) picked + g else picked
                                onChange(picked)
                            }.padding(16.dp)) {
                                Text(g, Modifier.weight(1f))
                                if (g in picked) Icon(Icons.Default.Check, null, tint = Pink)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun Stars(value: Int, size: Dp = 14.dp) {
    Row(Modifier.clearAndSetSemantics { contentDescription = "$value out of 5 stars" }) {
        (1..5).forEach { Icon(if (it <= value) Icons.Default.Star else Icons.Outlined.StarOutline, null, Modifier.size(size), tint = Color(0xFFFFC107)) }
    }
}

/** A centred message for empty lists, like iOS's ContentUnavailableView. */
@Composable
fun Empty(title: String, icon: ImageVector, detail: String? = null, action: (@Composable () -> Unit)? = null) {
    Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(icon, null, Modifier.size(44.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (detail != null) Text(detail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        action?.invoke()
    }
}

@Composable
fun Loading() {
    Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
}

/** An OK alert for an error or a notice. */
@Composable
fun Notice(message: String?, title: String = "Artist Sphere", onDismiss: () -> Unit) {
    if (message != null) {
        AlertDialog(onDismiss, confirmButton = { TextButton(onDismiss) { Text("OK") } }, title = { Text(title) }, text = { Text(message) })
    }
}

@Composable
fun Confirm(title: String, message: String?, confirm: String, destructive: Boolean = true, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(onDismiss, title = { Text(title) }, text = message?.let { { Text(it) } },
        confirmButton = {
            TextButton({ onDismiss(); onConfirm() }) {
                Text(confirm, color = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
            }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } })
}

/** Asks for a line of text (a report reason, a password). */
@Composable
fun Prompt(title: String, label: String, confirm: String, password: Boolean = false, onConfirm: (String) -> Unit, onDismiss: () -> Unit) {
    var text by remember { mutableStateOf("") }
    AlertDialog(onDismiss, title = { Text(title) }, text = { Field(text, { text = it }, label, password = password) },
        confirmButton = { TextButton({ onDismiss(); onConfirm(text) }) { Text(confirm) } },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } })
}

/** Report and block, wherever people see each other's content. */
@Composable
fun ReportBlockMenu(target: String, kind: String, name: String, onBlocked: () -> Unit = {}) {
    var open by remember { mutableStateOf(false) }
    var reporting by remember { mutableStateOf(false) }
    var done by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    Box {
        IconButton({ open = true }) { Icon(Icons.Default.MoreVert, "More") }
        DropdownMenu(open, { open = false }) {
            DropdownMenuItem({ Text("Report $name") }, { open = false; reporting = true }, leadingIcon = { Icon(Icons.Default.Flag, null) })
            DropdownMenuItem({ Text("Block $name", color = MaterialTheme.colorScheme.error) }, {
                open = false
                scope.launch {
                    runCatching { Session.block(target) }
                    done = "$name is blocked. You won't see each other's profiles or requests. Unblock in Profile → Blocked."
                    onBlocked()
                }
            }, leadingIcon = { Icon(Icons.Default.Block, null) })
        }
    }
    if (reporting) Prompt("Report $name", "What's wrong?", "Send report", onConfirm = { reason ->
        scope.launch {
            Session.uid?.let { runCatching { Market.report(target, kind, reason, it) } }
            done = "Thanks. The report is reviewed within 24 hours."
        }
    }, onDismiss = { reporting = false })
    Notice(done) { done = null }
}

/** An icon with a small red count, for the top bar. */
@Composable
fun BadgedIcon(icon: ImageVector, count: Int, label: String) {
    BadgedBox(badge = { if (count > 0) Badge(containerColor = NeonMagenta, contentColor = OnPink) { Text(if (count > 99) "99+" else "$count") } }) { Icon(icon, label) }
}

@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, busy: Boolean = false, icon: ImageVector? = null, onClick: () -> Unit) {
    Button(onClick, modifier.fillMaxWidth().heightIn(min = 50.dp), enabled = enabled && !busy, shape = RoundedCornerShape(16.dp)) {
        if (busy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
        else {
            if (icon != null) { Icon(icon, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)) }
            Text(text, fontFamily = ArchivoExpanded, fontWeight = FontWeight.Bold, fontSize = 15.sp)
        }
    }
}

@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, icon: ImageVector? = null, onClick: () -> Unit) {
    OutlinedButton(onClick, modifier.fillMaxWidth().heightIn(min = 50.dp), enabled = enabled, shape = RoundedCornerShape(16.dp),
        border = androidx.compose.foundation.BorderStroke(1.5.dp, if (enabled) Pink else BorderLine),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = Pink)) {
        if (icon != null) { Icon(icon, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)) }
        Text(text, maxLines = 1, overflow = TextOverflow.Ellipsis, fontFamily = ArchivoExpanded, fontWeight = FontWeight.Bold, fontSize = 15.sp)
    }
}

@Composable
fun LinkRow(title: String, icon: ImageVector, url: String?) {
    if (url == null) return
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth().clickable { open(context, url) }.padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Pink)
        Spacer(Modifier.width(10.dp))
        Text(title, color = Pink)
    }
}

/** A titled card on the About tab. */
@Composable
fun AboutSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Card(content = content)
    }
}

// MARK: Opening things

/** Web pages open in a Chrome tab inside the app; tel:, sms:, mailto: and maps open their own apps. */
fun open(context: Context, url: String) {
    try {
        if (url.startsWith("http")) CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url))
        else context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    } catch (_: ActivityNotFoundException) {
    }
}

fun share(context: Context, text: String) {
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null))
}

// MARK: Dates

private val zone get() = ZoneId.systemDefault()
fun Instant.dateTime(): String = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT).withZone(zone).format(this)
fun Instant.date(): String = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(zone).format(this)
fun Instant.fullDate(): String = DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL).withZone(zone).format(this)
fun Instant.fullDateTime(): String = "${fullDate()}, ${time()}"
fun Instant.time(): String = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withZone(zone).format(this)
fun Instant.monthDay(): String = DateTimeFormatter.ofPattern("MMM d").withZone(zone).format(this)

/** "5 min ago", "yesterday", "Mar 3". */
fun Instant.relative(now: Instant = Instant.now()): String {
    val s = Duration.between(this, now).seconds
    return when {
        s < 60 -> "now"
        s < 3600 -> "${s / 60} min ago"
        s < 86400 -> "${s / 3600} h ago"
        s < 2 * 86400 -> "yesterday"
        s < 7 * 86400 -> "${s / 86400} days ago"
        else -> date()
    }
}

/** A row that opens Material's date then time pickers. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DateTimeRow(label: String, value: Instant, onChange: (Instant) -> Unit, withTime: Boolean = true, notBefore: Instant? = null) {
    var pickingDate by remember { mutableStateOf(false) }
    var pickingTime by remember { mutableStateOf(false) }
    val local = LocalDateTime.ofInstant(value, zone)
    LabeledRow(label, if (withTime) value.dateTime() else value.date()) { pickingDate = true }
    if (pickingDate) {
        val utcMidnight = local.toLocalDate().atStartOfDay(ZoneId.of("UTC")).toInstant().toEpochMilli()
        val min = notBefore?.let { LocalDateTime.ofInstant(it, zone).toLocalDate().atStartOfDay(ZoneId.of("UTC")).toInstant().toEpochMilli() }
        val state = rememberDatePickerState(utcMidnight, selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = min == null || utcTimeMillis >= min
        })
        DatePickerDialog({ pickingDate = false }, confirmButton = {
            TextButton({
                pickingDate = false
                state.selectedDateMillis?.let { ms ->
                    val d = Instant.ofEpochMilli(ms).atZone(ZoneId.of("UTC")).toLocalDate()
                    onChange(d.atTime(local.toLocalTime()).atZone(zone).toInstant())
                    if (withTime) pickingTime = true
                }
            }) { Text("OK") }
        }, dismissButton = { TextButton({ pickingDate = false }) { Text("Cancel") } }) { DatePicker(state) }
    }
    if (pickingTime) {
        val state = rememberTimePickerState(local.hour, local.minute)
        AlertDialog({ pickingTime = false }, confirmButton = {
            TextButton({
                pickingTime = false
                val day = LocalDateTime.ofInstant(value, zone).toLocalDate()
                onChange(day.atTime(state.hour, state.minute).atZone(zone).toInstant())
            }) { Text("OK") }
        }, dismissButton = { TextButton({ pickingTime = false }) { Text("Cancel") } }, text = { TimePicker(state) })
    }
}

/** Runs a suspend action with a busy flag and an error message for people. */
class Busy {
    var working by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)

    suspend fun run(block: suspend () -> Unit) {
        working = true
        try { block() } catch (e: Exception) { error = e.friendly } finally { working = false }
    }
}

@Composable
fun rememberBusy() = remember { Busy() }

/**
 * A big picture card with the name over it (Discover's first result, an event's poster): their
 * photo, or their stage-light art, darkening toward the bottom so the words stay readable.
 */
@Composable
fun FeatureCard(
    title: String,
    subtitle: String = "",
    url: String = "",
    tag: String? = null,
    tagColor: Color = Color(0xFF00E5FF),
    height: Dp = 260.dp,
    titleSize: androidx.compose.ui.unit.TextUnit = 26.sp,
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
) {
    val shape = RoundedCornerShape(26.dp)
    Box(modifier.fillMaxWidth().height(height).clip(shape).let { if (onClick != null) it.clickable(onClick = onClick) else it },
        contentAlignment = Alignment.BottomStart) {
        StageArt(title, Modifier.fillMaxSize())
        if (url.isNotEmpty()) AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Brush.verticalGradient(
            0.45f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.85f))))
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (tag != null) Text(tag, color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 12.sp,
                modifier = Modifier.clip(RoundedCornerShape(7.dp)).background(tagColor).padding(horizontal = 8.dp, vertical = 4.dp))
            Text(title, color = Color.White, fontFamily = ArchivoExpanded, fontWeight = FontWeight.Black, fontSize = titleSize,
                lineHeight = titleSize * 1.1f, maxLines = 3)
            if (subtitle.isNotEmpty()) Text(subtitle, color = TextSecondary, style = MaterialTheme.typography.bodyMedium, maxLines = 2)
        }
    }
}
