package com.loganscott.gigbook

import android.Manifest
import android.app.Application
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import com.loganscott.gigbook.data.Backend
import com.loganscott.gigbook.data.GigStore
import com.loganscott.gigbook.data.Push
import com.loganscott.gigbook.data.Session
import com.loganscott.gigbook.data.StripeSheet
import com.loganscott.gigbook.logic.TicketLink
import com.loganscott.gigbook.ui.ArtistSphereTheme
import com.loganscott.gigbook.ui.Root

class ArtistSphereApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Backend.configure(this)
        Push.channels(this)
        GigStore.load()
        Session.start()
    }
}

class MainActivity : ComponentActivity() {
    companion object {
        /** Goes up when the app comes back from Stripe's payout sign-up (artistsphere://payouts/...). */
        val returns = mutableIntStateOf(0)

        /** An event link someone opened (TicketLink), waiting until they're signed in to show its tickets. */
        val ticketLink = mutableStateOf<String?>(null)
    }

    private val askNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Always dark, like the iPhone app: light icons on the black status and navigation bars.
        enableEdgeToEdge(androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT), androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        if (savedInstanceState == null) TicketLink.eventId(intent?.dataString)?.let { ticketLink.value = it }
        setContent {
            ArtistSphereTheme {
                StripeSheet.Install()
                Root()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // Event links (artistsphere.app/e/<event>) open the ticket screen in the app.
        val event = TicketLink.eventId(intent.dataString)
        if (event != null) ticketLink.value = event
        else if (intent.data?.scheme == "artistsphere") returns.intValue++
    }

    /** Pushes and gig reminders need permission on Android 13 and later. Asked once, after sign-in. */
    fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= 33) askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}
