package com.loganscott.gigbook.ui

import android.app.Activity
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Apartment
import androidx.compose.material.icons.filled.ConfirmationNumber
import androidx.compose.material.icons.filled.CheckCircleOutline
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.loganscott.gigbook.R
import com.loganscott.gigbook.data.Session
import com.loganscott.gigbook.logic.Role
import kotlinx.coroutines.launch

/** Artist Sphere's web pages (Firebase Hosting, firebase/site/). Play Console uses the same URLs. */
object Legal {
    const val PRIVACY = "https://artistsphere.app/privacy"
    const val TERMS = "https://artistsphere.app/terms"
    const val SUPPORT = "https://artistsphere.app/support"
}

/** First launch: artist or venue, then sign in. */
@Composable
fun Welcome() {
    val nav = remember { Navigator { WelcomeHome() } }
    NavHost(nav)
}

@Composable
private fun WelcomeHome() {
    val nav = LocalNav.current
    Scaffold { pad ->
        Column(Modifier.padding(pad).fillMaxSize().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Spacer(Modifier.weight(1f))
            Image(painterResource(R.drawable.logo), "Artist Sphere logo", Modifier.size(96.dp).clip(RoundedCornerShape(22.dp)))
            Text("Artist Sphere", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
            Text("The network for artists, venues, labels and the fans who go to their shows.",
                textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.weight(1f))
            Text("I'm...", style = MaterialTheme.typography.titleMedium)
            RoleCard(Role.ARTIST, "An artist",
                "DJ, band or solo act. Share your mixes, pitch venues, answer gig openings, and track every gig, payment and mile.") {
                nav.push { SignIn(Role.ARTIST) }
            }
            RoleCard(Role.VENUE, "A venue",
                "Bar, club, restaurant or event space. Post gig openings, follow artists you like, and book them.") {
                nav.push { SignIn(Role.VENUE) }
            }
            RoleCard(Role.LABEL, "A label",
                "Record label, imprint or collective. Show your roster, take demos, and book artists for your nights.") {
                nav.push { SignIn(Role.LABEL) }
            }
            RoleCard(Role.FAN, "A fan", "Find venues and artists near you, see what's on, and buy tickets to shows.") {
                nav.push { SignIn(Role.FAN) }
            }
            Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
private fun RoleCard(role: Role, title: String, detail: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(PinkSoft).clickable(onClick = onClick).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(when (role) { Role.ARTIST -> Icons.Default.Headphones; Role.VENUE -> Icons.Default.Apartment; Role.LABEL -> Icons.Default.Album; Role.FAN -> Icons.Default.ConfirmationNumber },
            null, Modifier.size(32.dp), tint = Pink)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontFamily = ArchivoExpanded, fontWeight = FontWeight.Bold)
            Text(detail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.outline)
    }
}

@Composable
private fun SignIn(role: Role) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var creating by remember { mutableStateOf(true) }
    val busy = rememberBusy()
    LaunchedEffect(Unit) { Session.chosenRole = role }
    Screen("${role.label} sign-in") { pad ->
        FormColumn(pad) {
            SectionTitle("${role.label} account")
            Button({ scope.launch { busy.run { Session.signInWithApple(context as Activity) } } }, Modifier.fillMaxWidth().height(48.dp),
                enabled = !busy.working, colors = ButtonDefaults.buttonColors(containerColor = Color.Black, contentColor = Color.White)) {
                Text("  Continue with Apple")
            }
            Footnote("Artist, venue, label and fan accounts are separate. To have more than one, use a different email or Apple ID for each.")
            SectionTitle(if (creating) "Or make an account with email" else "Or sign in with email")
            Field(email, { email = it }, "Email", keyboard = KeyboardType.Email)
            Field(password, { password = it }, "Password (8+ characters)", password = true, keyboard = KeyboardType.Password)
            PrimaryButton(if (creating) "Create account" else "Sign in", busy = busy.working,
                enabled = email.contains("@") && password.length >= (if (creating) 8 else 1)) {
                scope.launch { busy.run { Session.signIn(email, password, creating) } }
            }
            TextButton({ creating = !creating }) { Text(if (creating) "I already have an account" else "I'm new here") }
            if (!creating) TextButton({
                scope.launch {
                    busy.run {
                        Session.resetPassword(email)
                        busy.error = "Check ${email.trim()} for a link to reset your password."
                    }
                }
            }, enabled = email.contains("@")) { Text("Forgot password") }
            TextButton({ nav.push { Terms() } }) { Text("By continuing you agree to the Terms") }
        }
    }
    Notice(busy.error) { busy.error = null }
}

/** The rules Google Play and App Review expect for apps where people post profiles and message each other. */
@Composable
fun Terms() {
    val context = LocalContext.current
    Screen("Terms") { pad ->
        FormColumn(pad) {
            Text("Using Artist Sphere", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Text("Artist Sphere connects artists and venues. By making an account you agree that:")
            listOf(
                "You'll be honest about who you are, what you offer and what you pay.",
                "No hateful, harassing, sexual, violent, illegal or spam content, in profiles, posts, comments, reviews, photos or messages. There's no tolerance for it.",
                "Reviews are honest and about a gig that actually happened.",
                "Bookings are agreements between the artist and the venue; Artist Sphere isn't a party to them. Payments in the Pay tab are processed by Stripe, and Artist Sphere never sees card or bank details.",
                "You're at least 18.",
                "Anyone can report or block a profile, post, comment, review or conversation. Reports are reviewed within 24 hours, and content or accounts that break these rules are removed.",
                "Your profile, posts, comments, reviews and who you follow are public to other Artist Sphere users. Your gig tracker (gigs, money, miles) stays on your phone.",
                "You can delete your account at any time in the Profile tab. Your profile, posts, comments, likes, follows and reviews are deleted with it.",
            ).forEach {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Default.CheckCircleOutline, null, tint = Pink)
                    Text(it)
                }
            }
            HorizontalDivider()
            TextButton({ open(context, Legal.TERMS) }) { Text("Full terms of use") }
            TextButton({ open(context, Legal.PRIVACY) }) { Text("Privacy policy") }
            TextButton({ open(context, Legal.SUPPORT) }) { Text("Help and contact") }
        }
    }
}
