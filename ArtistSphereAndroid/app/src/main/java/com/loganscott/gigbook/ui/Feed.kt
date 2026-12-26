package com.loganscott.gigbook.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import java.net.URI
import java.time.Instant
import kotlinx.coroutines.launch

// MARK: The feed (Home tab)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FeedScreen() {
    val nav = LocalNav.current
    val role = Session.role ?: Role.ARTIST
    val scope = rememberCoroutineScope()
    var feedScope by rememberSaveable { mutableStateOf(FeedScope.EVERYONE) }
    var posts by remember { mutableStateOf(emptyList<Post>()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var pickedDefault by remember { mutableStateOf(false) }

    suspend fun load() {
        loading = true
        try {
            var list = Feed.visible(Social.feed(feedScope, role, SocialModel.following.toList()), Session.blocked)
            if (feedScope == FeedScope.GIGS) list = Feed.gigsFirst(list, SocialModel.me?.city ?: "")
            posts = list
            error = null
            SocialModel.loadLikes(list)
        } catch (e: Exception) {
            error = e.friendly
        }
        loading = false
    }

    LaunchedEffect(feedScope) { load() }
    // Open on Following once there's someone followed; reload it when that changes.
    LaunchedEffect(SocialModel.following) {
        if (!pickedDefault && SocialModel.following.isNotEmpty()) {
            pickedDefault = true
            feedScope = FeedScope.FOLLOWING
        } else if (feedScope == FeedScope.FOLLOWING) load()
    }

    // Fans read and like posts; they don't post, follow or message (no public profile), and gig
    // openings are for artists and venues, so they see everyone's posts.
    val fan = role == Role.FAN
    Screen("Artist Sphere", navigation = if (fan) null else ({
        Row {
            IconButton({ nav.push { ActivityScreen() } }) {
                BadgedIcon(Icons.Outlined.Notifications, ConnectModel.newActivity(Session.blocked), "Activity")
            }
        }
    }), actions = {
        // Artists and fans have a Discover tab; venues find artists from here. Posting is on your
        // own profile; messages are their own tab.
        if (role == Role.VENUE) IconButton({ nav.push { FindArtistsScreen() } }) {
            Icon(Icons.Default.Search, "Find artists")
        }
    }) { pad ->
        PullToRefreshBox(loading && posts.isNotEmpty(), { scope.launch { load() } }, Modifier.padding(pad)) {
            LazyColumn(Modifier.fillMaxSize()) {
                if (!fan) item {
                    Box(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                        Segmented(FeedScope.entries, feedScope, { it.label(role) }) { feedScope = it }
                    }
                }
                if (SocialModel.me == null && !loading && !fan) item {
                    Text(if (role == Role.ARTIST) "Set up your artist profile in the Profile tab to post, comment and follow."
                        else if (role == Role.LABEL) "Set up your label's page in the Profile tab to post, follow artists and book them."
                        else "Set up your venue profile in the Profile tab to post gig openings and follow artists.",
                        Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(PinkSoft).padding(16.dp),
                        style = MaterialTheme.typography.bodyMedium)
                }
                if (posts.isEmpty()) item {
                    if (loading) Loading() else when (feedScope) {
                        FeedScope.FOLLOWING -> Empty("Nobody followed yet", Icons.Outlined.Group,
                            if (role == Role.ARTIST) "Follow venues you'd like to play, labels you'd like to sign with and artists you rate. Their posts and gig openings show up here."
                            else "Follow artists you like. Their new clips and open dates show up here.") {
                            TextButton({ feedScope = FeedScope.EVERYONE }) { Text("See everyone") }
                        }
                        FeedScope.EVERYONE -> Empty("No posts yet", Icons.Outlined.ChatBubbleOutline, error
                            ?: if (fan) "Artists and venues post their shows and clips here. Tap the magnifying glass to find some." else "Be the first: tap New post on your profile.")
                        FeedScope.GIGS -> Empty(if (role == Role.ARTIST) "No gig openings right now" else "No open dates right now", Icons.Outlined.Campaign,
                            if (role == Role.ARTIST) "Venues post here when they need an act. You can also pitch any venue from Discover."
                            else if (role == Role.LABEL) "Artists post the dates they're free. Tap one to book them for your night."
                            else "Artists post the dates they're free. Post a gig opening and artists can tell you they're interested.")
                    }
                }
                items(posts, key = { it.id }) { p ->
                    PostCard(p) { posts = posts.filter { it.id != p.id } }
                    HorizontalDivider()
                }
            }
        }
    }
    Notice(error.takeIf { posts.isNotEmpty() || SocialModel.me == null && it == Social.needsProfile.message }) { error = null }
}

// MARK: One post

enum class PostStyle { FEED, DETAIL }

@Composable
fun PostCard(post: Post, style: PostStyle = PostStyle.FEED, onGone: () -> Unit = {}) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val mine = post.authorId == Session.me
    val liked = post.id in SocialModel.liked
    var delta by remember(post.likeCount) { mutableIntStateOf(0) }
    var menu by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var reporting by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf<String?>(null) }
    var opening by remember { mutableStateOf(false) }

    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.clickable { nav.push { ProfileScreen(post.authorId, post.authorRole) } }) { Avatar(post.authorPhotoURL, post.authorName, 40.dp) }
            Column(Modifier.weight(1f)) {
                Column(Modifier.clickable { nav.push { ProfileScreen(post.authorId, post.authorRole) } }) {
                    Text(post.authorName, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
                    Footnote(listOfNotNull(post.authorRole.label, post.authorCity.ifEmpty { null }, post.createdAt.relative()).joinToString(" · "))
                }
                post.place?.let { PlaceLine(it) }
            }
            Box {
                IconButton({ menu = true }) { Icon(Icons.Default.MoreHoriz, "More") }
                DropdownMenu(menu, { menu = false }) {
                    if (mine) DropdownMenuItem({ Text("Delete post", color = MaterialTheme.colorScheme.error) }, { menu = false; confirmDelete = true })
                    else {
                        if (post.isTagged(Session.me)) DropdownMenuItem({ Text("Remove me from this post") }, {
                            menu = false
                            scope.launch {
                                notice = try {
                                    Social.untag(post.id, Session.me)
                                    "You're no longer tagged in this post. It won't show on your profile."
                                } catch (e: Exception) { "Couldn't remove the tag: ${e.friendly}" }
                            }
                        })
                        DropdownMenuItem({ Text("Report post") }, { menu = false; reporting = true })
                        DropdownMenuItem({ Text("Block ${post.authorName}", color = MaterialTheme.colorScheme.error) }, {
                            menu = false
                            scope.launch { runCatching { Session.block(post.authorId) }; onGone() }
                        })
                    }
                }
            }
        }
        if (post.isDated) GigBox(post)
        val media = post.mediaItems
        if (media.isNotEmpty()) PostMediaView(media, 340.dp)
        if (post.text.isNotEmpty()) Text(post.text)
        if (post.tagList.isNotEmpty()) TagLine(post.tagList)
        Links.url(post.link)?.let { LinkCard(it) }
        if (style == PostStyle.DETAIL) post.place?.let { PlaceCard(it) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            TextButton({
                scope.launch {
                    try {
                        val now = SocialModel.toggleLike(post)
                        if (now != liked) delta += if (now) 1 else -1
                    } catch (e: Exception) { notice = "Couldn't save the like: ${e.friendly}" }
                }
            }) {
                Icon(if (liked) Icons.Default.Favorite else Icons.Default.FavoriteBorder, "Like", tint = if (liked) NeonMagenta else MaterialTheme.colorScheme.onSurfaceVariant)
                Text(" ${maxOf(0, post.likeCount + delta)}", color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            TextButton({ if (style == PostStyle.FEED) nav.push { PostDetail(post, onGone) } }) {
                Icon(Icons.Outlined.ChatBubbleOutline, "Comments", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(" ${post.commentCount}", color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            IconButton({ share(context, shareText(post)) }) { Icon(Icons.Default.Share, "Share", tint = MaterialTheme.colorScheme.onSurfaceVariant) }
            Spacer(Modifier.weight(1f))
            // The next step for a gig post: an artist answers an opening, a venue books an open date.
            if (!mine && post.isCurrent()) {
                val act = (post.kind == PostKind.OPENING && Session.role == Role.ARTIST) || (post.kind == PostKind.AVAILABLE && Session.role?.books == true)
                if (act) Button({
                    scope.launch {
                        opening = true
                        if (post.kind == PostKind.OPENING) {
                            val v = runCatching { Market.venue(post.authorId) }.getOrNull()
                            if (v == null) notice = "This venue isn't on Artist Sphere anymore." else nav.push { PitchForm(v, post) }
                        } else {
                            val a = runCatching { Market.artist(post.authorId) }.getOrNull()
                            if (a == null) notice = "This artist's profile is hidden right now."
                            else nav.push { BookingRequestForm(a, a.services.firstOrNull(), post.gigDate) }
                        }
                        opening = false
                    }
                }, enabled = !opening, contentPadding = PaddingValues(horizontal = 12.dp)) {
                    Text(if (post.kind == PostKind.OPENING) "I'm interested" else "Book")
                }
            }
        }
    }
    if (confirmDelete) Confirm("Delete this post?", null, "Delete post", onConfirm = {
        scope.launch { try { Social.delete(post); onGone() } catch (e: Exception) { notice = e.friendly } }
    }, onDismiss = { confirmDelete = false })
    if (reporting) Prompt("Report this post", "What's wrong?", "Send report", onConfirm = { reason ->
        scope.launch {
            runCatching { Market.report(post.authorId, "post:${post.id}", reason, Session.me) }
            notice = "Thanks. The report is reviewed within 24 hours."
        }
    }, onDismiss = { reporting = false })
    Notice(notice) { notice = null }
}

@Composable
private fun GigBox(post: Post) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(PinkSoft).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(post.kind.label.uppercase(), color = Pink, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
        post.gigDate?.let { Text(if (post.kind == PostKind.OPENING) it.fullDateTime() else it.fullDate(), fontWeight = FontWeight.Bold) }
        val details = listOf(
            if (post.pay > 0) (if (post.kind == PostKind.OPENING) "Pays ${money(post.pay)}" else "Asks ${money(post.pay)}") else "",
            if (post.setMinutes > 0) GigPlan.setLength(post.setMinutes) else "",
        ).filter { it.isNotEmpty() }
        if (details.isNotEmpty()) Text(details.joinToString(" · "), style = MaterialTheme.typography.bodyMedium)
        if (post.genres.isNotEmpty()) GenreTags(post.genres)
    }
}

private fun shareText(post: Post): String {
    var s = "${post.authorName} on Artist Sphere"
    post.gigDate?.let { s += " · ${post.kind.label}: ${it.date()}" }
    post.place?.let { s += "\n📍 ${it.label}" }
    if (post.text.isNotEmpty()) s += "\n\n${post.text}"
    if (post.tagList.isNotEmpty()) s += "\nWith " + post.tagList.joinToString(", ") { it.name }
    if (post.link.isNotEmpty()) s += "\n${post.link}"
    post.place?.let { s += "\n${it.mapsURL}" }
    return s
}

/** A tappable preview of a link: the site's icon and address. */
@Composable
fun LinkCard(url: String) {
    val context = LocalContext.current
    val host = runCatching { URI(url).host }.getOrNull()?.lowercase() ?: ""
    val (name, icon) = when {
        "soundcloud" in host -> "SoundCloud" to Icons.Outlined.GraphicEq
        "youtube" in host || "youtu.be" in host -> "YouTube" to Icons.Outlined.PlayCircle
        "spotify" in host -> "Spotify" to Icons.Outlined.MusicNote
        "instagram" in host -> "Instagram" to Icons.Outlined.CameraAlt
        "tiktok" in host -> "TikTok" to Icons.Outlined.PlayCircle
        "mixcloud" in host -> "Mixcloud" to Icons.Outlined.GraphicEq
        "bandcamp" in host -> "Bandcamp" to Icons.Outlined.LibraryMusic
        else -> host.removePrefix("www.") to Icons.Outlined.Link
    }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant).clickable { open(context, url) }.padding(10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(40.dp).clip(RoundedCornerShape(8.dp)).background(PinkSoft), contentAlignment = Alignment.Center) { Icon(icon, null, tint = Pink) }
        Column(Modifier.weight(1f)) {
            Text(name, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
            Text(url, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Icon(Icons.Default.ArrowOutward, null, Modifier.size(16.dp))
    }
}

// MARK: A post and its comments

@Composable
fun PostDetail(post: Post, onGone: () -> Unit = {}) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var comments by remember { mutableStateOf(emptyList<Comment>()) }
    var draft by remember { mutableStateOf("") }
    val busy = rememberBusy()
    DisposableEffect(post.id) {
        val l = Social.listenComments(post.id) { comments = it }
        onDispose { l.remove() }
    }
    val shown = comments.filter { it.from !in Session.blocked }
    Screen("Post", bottomBar = {
        // Fans read comments; commenting needs a profile, so people know who's talking.
        if (Session.role?.hasProfile == true) Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).imePadding().padding(12.dp), verticalAlignment = Alignment.Bottom) {
            OutlinedTextField(draft, { draft = it.take(Comment.MAX_LENGTH) }, Modifier.weight(1f), placeholder = { Text("Add a comment") }, maxLines = 4)
            IconButton({
                val text = draft
                scope.launch { busy.run { Social.comment(text, post, Session.me, Session.role ?: Role.ARTIST); draft = "" } }
            }, enabled = draft.isNotBlank() && !busy.working) { Icon(Icons.Default.ArrowCircleUp, "Send", Modifier.size(32.dp), tint = Pink) }
        }
    }) { pad ->
        LazyColumn(Modifier.padding(pad).fillMaxSize()) {
            item { PostCard(post, PostStyle.DETAIL) { onGone(); nav.pop() }; HorizontalDivider() }
            if (shown.isEmpty()) item { Box(Modifier.padding(16.dp)) { Footnote("No comments yet.") } }
            items(shown, key = { it.id }) { c ->
                CommentRow(c, c.from == Session.me || post.authorId == Session.me) {
                    scope.launch { busy.run { Social.deleteComment(c, post.id) } }
                }
            }
        }
    }
    Notice(busy.error) { busy.error = null }
}

@Composable
private fun CommentRow(comment: Comment, canDelete: Boolean, onDelete: () -> Unit) {
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    var reporting by remember { mutableStateOf(false) }
    Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.clickable { nav.push { ProfileScreen(comment.from, comment.fromRole) } }) { Avatar(comment.fromPhotoURL, comment.fromName, 32.dp) }
        Column(Modifier.weight(1f)) {
            Row {
                Text(comment.fromName, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium)
                Text("  ${comment.at.relative()}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(comment.text)
        }
        Box {
            IconButton({ menu = true }, Modifier.size(32.dp)) { Icon(Icons.Default.MoreHoriz, "More") }
            DropdownMenu(menu, { menu = false }) {
                if (canDelete) DropdownMenuItem({ Text("Delete comment", color = MaterialTheme.colorScheme.error) }, { menu = false; onDelete() })
                if (comment.from != Session.me) {
                    DropdownMenuItem({ Text("Report comment") }, { menu = false; reporting = true })
                    DropdownMenuItem({ Text("Block ${comment.fromName}", color = MaterialTheme.colorScheme.error) }, {
                        menu = false
                        scope.launch { runCatching { Session.block(comment.from) } }
                    })
                }
            }
        }
    }
    if (reporting) Prompt("Report this comment", "What's wrong?", "Send report", onConfirm = { reason ->
        scope.launch { runCatching { Market.report(comment.from, "comment:${comment.id}", reason, Session.me) } }
    }, onDismiss = { reporting = false })
}

/** Loads a post by ID, for links from the activity list. */
@Composable
fun PostLoader(id: String) {
    var post by remember { mutableStateOf<Post?>(null) }
    var loaded by remember { mutableStateOf(false) }
    LaunchedEffect(id) { post = runCatching { Social.post(id) }.getOrNull(); loaded = true }
    post?.let { PostDetail(it) } ?: Screen("Post") { pad ->
        Box(Modifier.padding(pad)) { if (loaded) Empty("Post not available", Icons.Outlined.ChatBubbleOutline, "It may have been deleted.") else Loading() }
    }
}

// MARK: Writing a post

@Composable
fun ComposeScreen(onPosted: (Post) -> Unit) {
    val nav = LocalNav.current
    val role = Session.role ?: Role.ARTIST
    val scope = rememberCoroutineScope()
    var draft by remember { mutableStateOf(Post(authorRole = role)) }
    var date by remember { mutableStateOf(Gig.nextShowTime()) }
    var media by remember { mutableStateOf(emptyList<DraftMedia>()) }
    var loadingMedia by remember { mutableStateOf(false) }
    var suggested by remember { mutableStateOf(emptyList<PostPlace>()) }
    var posting by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf<String?>(null) }
    var progress by remember { mutableStateOf<Float?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    // A venue can put its own address on a post in one tap.
    LaunchedEffect(Unit) {
        if (role == Role.VENUE) runCatching { Market.venue(Session.me) }.getOrNull()?.let { PostPlace.of(it) }?.let { suggested = listOf(it) }
    }

    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(Post.MAX_MEDIA)) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            loadingMedia = true
            val problems = mutableListOf<String>()
            for (uri in uris) {
                if (media.size >= Post.MAX_MEDIA) break
                val isVideo = Backend.context.contentResolver.getType(uri)?.startsWith("video") == true
                try {
                    if (isVideo) {
                        // Videos over a minute are turned away here, before anything uploads.
                        val seconds = Uploads.videoSeconds(uri)
                        val problem = Portfolio.videoProblem(seconds)
                        if (problem != null) { problems += problem; continue }
                        media = media + DraftMedia(uri, true, Uploads.videoStill(uri, 240), Math.round(seconds).toInt())
                    } else {
                        val thumb = runCatching {
                            val bytes = Market.shrink(uri, 240)
                            android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        }.getOrNull() ?: run { problems += "One of those isn't a photo Artist Sphere can read."; null }
                        if (thumb != null) media = media + DraftMedia(uri, false, thumb)
                    }
                } catch (e: Exception) { problems += e.friendly }
            }
            loadingMedia = false
            if (problems.isNotEmpty()) error = problems.joinToString("\n\n")
        }
    }

    val prompt = when (draft.kind) {
        PostKind.UPDATE -> if (role == Role.ARTIST) "New mix, a clip, how last night went..." else if (role == Role.LABEL) "A new release, a signing, your next label night..." else "What's on, what the room's like, who killed it last weekend..."
        PostKind.OPENING -> "What you're looking for: the night, the crowd, the sound."
        PostKind.AVAILABLE -> "Where you'll be, what kind of set, anything a venue should know."
    }
    val help = when (draft.kind) {
        PostKind.UPDATE -> "Shows on your profile and in your followers' feeds."
        PostKind.OPENING -> "Artists see this under Gig openings and can tap I'm interested to send you a request."
        PostKind.AVAILABLE -> "Venues see this under Open dates and can tap Book to send you a request."
    }

    FormScreen("New post", "Post", posting, !loadingMedia, onConfirm = {
        val p = draft.copy(authorRole = role, gigDate = if (draft.isDated) date else null)
        val problems = p.problems(hasPhoto = media.isNotEmpty())
        if (problems.isNotEmpty()) { error = problems.joinToString("\n"); return@FormScreen }
        scope.launch {
            posting = true
            try {
                val posted = Social.publish(p, media, Session.me, role) { line, f -> status = line; progress = f }
                onPosted(posted)
                nav.pop()
            } catch (e: Exception) {
                error = e.friendly
            }
            posting = false
            status = null
            progress = null
        }
    }) {
        status?.let {
            Text(it, style = MaterialTheme.typography.bodyMedium)
            progress?.let { f -> LinearProgressIndicator({ f }, Modifier.fillMaxWidth()) } ?: LinearProgressIndicator(Modifier.fillMaxWidth())
        }
        // Labels only post updates, so they get no choice to make.
        if (PostKind.allowed(role).size > 1) Segmented(PostKind.allowed(role), draft.kind, { it.label }) { draft = draft.copy(kind = it) }
        Field(draft.text, { draft = draft.copy(text = it) }, prompt, singleLine = false, minLines = 4, max = Post.MAX_TEXT)
        Footnote(help)

        if (media.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            media.forEach { m ->
                Box(Modifier.size(84.dp).clip(RoundedCornerShape(10.dp)).background(PinkSoft)) {
                    m.thumb?.let { androidx.compose.foundation.Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
                    if (m.isVideo) Text("▶ ${Portfolio.durationLabel(m.seconds)}", Modifier.align(Alignment.BottomStart).padding(4.dp)
                        .clip(RoundedCornerShape(8.dp)).background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 5.dp),
                        color = Color.White, style = MaterialTheme.typography.labelSmall)
                    IconButton({ media = media.filter { it.id != m.id } }, Modifier.align(Alignment.TopEnd).size(28.dp)) {
                        Icon(Icons.Default.Cancel, if (m.isVideo) "Remove video" else "Remove photo", tint = Color.White)
                    }
                }
            }
        }
        if (loadingMedia) Row(verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp); Text("  Adding…")
        } else if (media.size < Post.MAX_MEDIA) TextButton({ pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }) {
            Icon(Icons.Outlined.AddPhotoAlternate, null); Text(if (media.isEmpty()) " Add photos or videos" else " Add more")
        }
        Footnote("Up to ${Post.MAX_MEDIA}. Swipe through them on the post. Videos can be up to ${Portfolio.MAX_VIDEO_SECONDS} seconds and are shrunk to 720p.")

        LabeledRow("Tag people", draft.tagList.joinToString(", ") { it.name }) {
            nav.push {
                TagPicker(draft.tagList, { draft = draft.copy(tags = it.ifEmpty { null }) }) { v ->
                    PostPlace.of(v)?.let { p -> if (p !in suggested) suggested = suggested + p }
                }
            }
        }
        val place = draft.place
        if (place != null) Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Place, null, tint = Pink)
            Column(Modifier.weight(1f).padding(start = 8.dp)) {
                Text(place.name)
                if (place.address.isNotEmpty()) Footnote(place.address)
            }
            IconButton({ draft = draft.copy(place = null) }) { Icon(Icons.Default.Cancel, "Remove location") }
        } else {
            TextButton({ nav.push { PlacePicker("Add a location") { p -> draft = draft.copy(place = PostPlace(p.name, p.address, p.city, p.latitude, p.longitude)) } } }) {
                Icon(Icons.Outlined.Place, null); Text(" Add location")
            }
            suggested.forEach { p -> TextButton({ draft = draft.copy(place = p) }) { Text("At ${p.name}") } }
        }
        Footnote("Tagged artists and venues are told, and the post shows on their profile under Tagged. You pick the location on the map; Artist Sphere never reads your phone's location.")

        if (draft.isDated) {
            SectionTitle(if (draft.kind == PostKind.OPENING) "The gig" else "The date")
            if (draft.kind == PostKind.OPENING) {
                DateTimeRow("Set starts", date, { date = it }, notBefore = Instant.now())
                MinutesStepper("Set length", draft.setMinutes) { draft = draft.copy(setMinutes = it) }
            } else DateTimeRow("Free on", date, { date = it }, withTime = false, notBefore = Instant.now())
            NumberField(draft.pay, { draft = draft.copy(pay = it) }, if (draft.kind == PostKind.OPENING) "Pays" else "Asking")
            GenrePicker(draft.genres) { draft = draft.copy(genres = it) }
        }
        Field(draft.link, { draft = draft.copy(link = it) }, "Link to a mix, clip or event (optional)")
    }
    Notice(error, "Almost there") { error = null }
}
