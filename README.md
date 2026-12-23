# iPhone apps

**Copyright (c) 2026 Logan Travis Scott. All rights reserved.** This code and everything in this
repository is owned by Logan Travis Scott and is shown for viewing only: no one may copy, use,
modify or distribute any of it without his written permission. See [LICENSE](LICENSE).

Three small paid iPhone apps meant to cover the Apple Developer fee ($99/year) and API bills.
They share one Xcode project and one set of GitHub secrets. Each one runs entirely on the
phone: no servers, no API keys, no costs that grow with users.

| App | What it does | Free | Pro (one-time purchase) | Product ID |
|---|---|---|---|---|
| **LUFS Meter** (`LufsMeter/`) | Checks a mix, master or podcast file against Spotify, YouTube, Apple Music, podcast and broadcast targets (integrated LUFS, true peak, loudness range). Also a live mic loudness meter. | Live meter + 3 file checks | Unlimited file checks · suggest **$4.99** | `com.loganscott.lufsmeter.pro` |
| **Noise Log** (`NoiseLog/`) | Logs A-weighted sound levels all night with the screen locked, finds every time noise stayed over your limit, and lets you add notes. | Logging, charts, stats | PDF reports for landlords, HOAs or the city · suggest **$4.99** | `com.loganscott.noiselog.pro` |
| **Artist Sphere** (`GigBook/`, bundle ID `com.loganscott.gigbook`) | A social network for artists and venues, plus a gig tracker. On first launch you pick **artist** or **venue** (separate accounts, Sign in with Apple or email). **Home** is a feed (Following / Everyone / Gigs) of posts with links, likes, comments, up to 10 swipeable photos and videos (a minute each, shrunk to 720p), a **location** picked on Apple Maps (shown under the poster's name, tap for a map; the app never reads the phone's GPS) and **tagged people** (artists or venues; they get a notice and can remove themselves). **Profiles look like Instagram's**: photo with post/follower/following counts, bio, Follow/Message (or Edit profile/New post on your own), the Work strip, then tabs for **About** (services, links, contact, map; first, on the far left), a **grid of posts**, **Reviews** and a **Tagged** grid (other people's posts you're in, with where they were). The Profile tab opens straight onto your own profile; account settings are behind the gear; venues post **gig openings** (artists tap *I'm interested*), artists post **open dates** (venues tap *Book*). People follow each other, and after a booked gig each side can leave a **star review** that shows on the other's profile. **Discover**: venues search artists; artists search venues and **pitch** them (*Ask to play here*). Artists list their services and prices and show their **work** (a portfolio of up to 12 photos and videos up to a minute long, shrunk to 720p on the phone, in a full-screen swipe viewer); venues list their room, gear and contact info, with the same kind of photo and video gallery of the room, stage and sound. Either side can start a booking; the other accepts, counters or declines, and they message each other. Accepted bookings land in the artist's gig tracker: gigs with venue (Apple Maps search), hold/confirmed/cancelled, load-in and set times, booker contact (call/text/email), pay, paid/owed and how, expenses, setlist, and driving miles from home. Reminders before load-in and the day after an unpaid gig; a shareable day sheet for bandmates. Yearly totals with the IRS mileage deduction. | Everything, for now | Off (`Pro.enabled = false`). Was: unlimited gigs + CSV export · $9.99 | `com.loganscott.gigbook.pro` |

<img src="branding/artistsphere-logo-1024.png" width="120" alt="Artist Sphere (Artist Sphere) logo">

Artist Sphere's logo (app icon, launch screen, welcome screen) comes from `node tools/artistsphere-logo.mjs`.

Venue search and driving distance use **Apple Maps (MapKit)**, which is free and needs no API
key. Google Places would cost money per search and need a Firebase proxy. The one Google piece on
iPhone is **Discover's venue map**: Google map tiles in a "venues" style (street names, towns and
parks, roads in hot "Miami Vice" pink, no red, none of Google's business icons) through the
`mapTiles` function (`?style=venues`). The only businesses on it are Artist Sphere venues (hot pink
pins) and the bars, clubs, live music venues and event spaces near where you're looking (white pins,
from the `placesNearby` function, one search per new area). Tap a pin for its name. The Google key
stays on the server.

Artist Sphere is the exception to "runs entirely on the phone": its network (accounts, profiles, posts,
comments, likes, follows, reviews, bookings, messages, photos) runs on **Firebase**. The gig tracker
itself (gigs, money, miles) still stays on the phone.

Artist Sphere's tabs: artists get Home · Discover · Gigs · Pay · Profile (booking requests, Money and the
map are at the top of Gigs, because iPhone tab bars fit five); venues get Home · Discover ·
Requests · Pay · Profile.

**Pay** lets artists and venues pay each other from a **bank account** (the default: ACH, Stripe takes
0.8% up to $5, clears in about 4 business days, up to $50,000) or by **card or Apple Pay** (instant,
Stripe takes 2.9% + 30¢, up to $10,000), through **Stripe Connect**. To get paid, you tap *Set up payouts* once. Stripe's own form collects your
ID and bank details, and Artist Sphere never sees them. Anyone you've booked or messaged can then pay you
from the Pay tab, or from *Pay* on a booked gig. The payer covers a service fee (Stripe's card fee plus Artist Sphere's 2.9%, at most $75), so the recipient
gets the full amount. A booked gig paid in full through Artist Sphere is marked paid in the artist's
tracker. Apple doesn't allow in-app purchase for real-world services like gigs, so Stripe is
allowed here (App Review guideline 3.1.3(e)). The same goes for **tickets** to live events, which
people buy right in the app (see Tickets below).

## Artist Sphere: Firebase setup (one time)

1. **console.firebase.google.com → Add project**: a new project just for Artist Sphere (it's `giga-451c3`).
   Upgrade it to **Blaze** (needed for photo storage) and **set a budget alert** (Billing → Budgets,
   e.g. $5/month). At small scale the bill should be close to $0.
2. **Build → Authentication → Sign-in method**: turn on **Email/Password** and **Apple**.
3. **Build → Firestore Database → Create database** (production mode, a US region), and
   **Build → Storage → Get started**.
4. **Project settings → Your apps → iOS**: bundle ID `com.loganscott.gigbook`. Download
   `GoogleService-Info.plist` and put it in `GigBook/`. It isn't a secret (it's how the app finds
   the project; the security rules are what protect the data), so commit it so the GitHub build
   includes it. Without it the app builds, but sign-in says the online features aren't set up.
5. **Rules and indexes**: from `firebase/`, run `firebase use --add` (pick the new project), then
   `firebase deploy --only firestore,storage`. The rules in `firebase/firestore.rules` are what
   stop people editing each other's profiles, faking bookings, likes or reviews, or posting under
   someone else's name; they mirror `BookingRules` in `GigBook/Logic/Market.swift` and the post and
   review rules in `GigBook/Logic/Social.swift`, so change both together. **Deploy the rules and
   indexes before shipping a build with new features**: new indexes take a few minutes to build,
   and until then the feed shows an error.
6. **developer.apple.com → Identifiers → com.loganscott.gigbook**: tick **Sign in with Apple**.
7. **App Check** (recommended before launch): Firebase console → App Check → register the iOS app
   with App Attest, then enforce it for Firestore and Storage. The app side is in
   (`ArtistSphereAppCheckFactory` in `GigBook/Market/Backend.swift`). Watch the App Check metrics for a
   few days of TestFlight use before enforcing; enforcing too early locks out older builds.
8. **Push notifications**: developer.apple.com → Keys → **+**, tick **Apple Push Notifications
   service (APNs)**, download the `.p8` (it downloads once) and note its Key ID. Then Firebase
   console → Project settings → **Cloud Messaging** → Apple app configuration → **APNs
   Authentication Key** → Upload, with the Key ID and your Team ID. The functions in
   `firebase/functions/index.js` send the pushes; the app registers each phone under
   `users/{uid}/devices/` (`GigBook/Market/Push.swift`). Until the key is uploaded nothing arrives.

### Artist Sphere: Payments setup (one time)

The Stripe secret key lives only in Firebase Secret Manager. The Cloud Functions in
`firebase/functions/payments.js` are the only code that talks to Stripe with it. Every function
requires sign-in and App Check, checks its input and is rate-limited per user and per IP. Payment
records (`payments/`) and payout status (`payouts/`) are written only by the functions; the rules
make them read-only to the app.

1. **dashboard.stripe.com**: make an account. Under **Connect → Get started**, choose
   *Platform/marketplace*, with Express accounts, US. Fill in the platform profile.
   Start in **test mode**, where test keys and card `4242 4242 4242 4242` move no real money.
2. **Secrets** (from `firebase/`):
   `firebase functions:secrets:set STRIPE_SECRET_KEY` (the `sk_test_…` key, `sk_live_…` later).
3. **Webhook**: Stripe → Developers → Webhooks → **Add endpoint**. Use *Your account* events,
   not Connect events. The URL is
   `https://us-central1-giga-451c3.cloudfunctions.net/stripeWebhook`. Add the events
   `payment_intent.succeeded`, `payment_intent.payment_failed`, `payment_intent.canceled`,
   `payment_intent.processing`, `charge.refunded` and `charge.dispute.created`. Copy its signing
   secret: `firebase functions:secrets:set STRIPE_WEBHOOK_SECRET`.
4. **Deploy**: `cd firebase/functions && npm install`, then from `firebase/` run
   `firebase deploy --only functions,firestore`. The first deploy asks for
   `STRIPE_PUBLISHABLE_KEY` (`pk_test_…`). That key isn't secret; the app gets it from the
   function, so nothing is built into the app. `npm test` in `functions/` checks the fee math.
5. **Going live**: swap in the live keys (`secrets:set` again, and edit
   `functions/.env.giga-451c3`), add the same webhook in live mode with its own secret, and
   redeploy.
6. **Apple Pay (optional)**: developer.apple.com → Identifiers → **Merchant IDs** → +
   (`merchant.com.loganscott.gigbook`). In Stripe → Settings → Payment methods → Apple Pay, add
   an iOS certificate for that ID. Tick Apple Pay on the app ID. Then add
   `com.apple.developer.in-app-payments: [merchant.com.loganscott.gigbook]` to GigBook's
   entitlements in `project.yml`, and set `Pay.applePayMerchantId` in
   `GigBook/Market/PayBackend.swift`.

**Fees.** The payer is charged the amount plus a service fee: Stripe's card fee (2.9% + 30¢) plus Artist Sphere's
cut, **2.9% of the amount, at most $75 a payment** (`platformPermille = 29`, `platformCapCents = 7500`); the cap keeps big bookings in the app.
Tickets have their own cut, **5% + 99¢ a ticket** (`ticketPermille`, `ticketFixedCents`; `ticketQuote()`). On a $200 payment the payer pays $212.26, the recipient gets
$200.00, Stripe takes about $6.46 and Artist Sphere keeps $5.80. The cut is saved as `platform` on each
`payments/` and `ticketOrders/` record, and lands in Artist Sphere's Stripe balance. The fee math is in `PayMath` (`GigBook/Logic/Payments.swift`) and in
`quote()` (`functions/payments.js`); change both together. Stripe also bills the platform (you)
for Express accounts: about **$2 a month for each account that gets paid that month, plus
0.25% + 25¢ per payout**. International and Amex cards cost a little more than 2.9%. That
difference comes out of Artist Sphere's Stripe balance. Your cut covers it; raise the numbers in `PayMath` and `common.js` together if you want more.
With destination charges, Artist Sphere's Stripe account is also on the hook for refunds and chargebacks a
recipient can't cover, so watch Stripe → Disputes. Refunds are done from the Stripe dashboard (or
by the recipient from theirs). The webhook marks the payment refunded in the app.

### Artist Sphere: Bank payments (ACH)

Pay defaults to paying **from a bank account**. The payer logs in to their bank in Stripe's sheet
(Financial Connections), and Stripe debits it. Stripe charges 0.8%, at most $5, against 2.9% + 30¢
for a card, so a $10,000 booking costs the payer $80 in fees by bank (your $75 cut plus Stripe's $5)
instead of about $376 by card. The payment shows as **On its way** for both people until it clears,
up to 4 business days later (`payment_intent.processing`, then `succeeded`). If the payer's bank
returns it, it shows as failed and the recipient isn't paid. Bank payments go up to $50,000 (cards
up to $10,000). Over $15,000 your cut becomes 0.5% instead of the $75 cap, so the cut always
covers Stripe's payout fee. Each payer gets a Stripe customer (`customers/{uid}`, server only),
which Stripe requires for bank payments. Tickets stay card-only, because a ticket has to be paid
before the door opens.

One-time setup:

1. **Stripe → Settings → Payment methods → ACH Direct Debit → Turn on** (test mode and live mode).
   Stripe may ask a few questions about your business first.
2. The webhook already has `payment_intent.processing`, `payment_intent.succeeded` and
   `payment_intent.payment_failed`, which is all bank payments need.
3. **Test** with Stripe's test bank: in the sheet pick *Test Institution* and the *Success* account
   (or *Insufficient funds* to see a failure). Test bank payments clear within minutes.
4. ACH limits: Stripe sets how much a new platform can take by bank per payment and per week, and
   raises it with history. If a big payment is refused, ask Stripe support to raise the ACH limit.

ACH returns (the bank says no after "On its way") and ACH disputes can arrive up to 60 days later
for personal accounts. With destination charges you're on the hook, as with cards, so watch
Stripe → Disputes.

### Artist Sphere: Tickets

Artists and venues sell tickets to their own events: **Pay → Sell tickets**, or the **Events** tab
(the ticket icon) on their own profile. An event has a date, a place picked on Apple Maps, details,
and up to 8 kinds of ticket (GA, VIP, Early bird...), each with a price ($1 to $1,000) and a
number for sale. Up to 10 tickets fit in one order. The buyer pays a service fee on top (Stripe's card fee plus Artist Sphere's 5% + 99¢ a ticket), so the
host gets the full ticket price. A $20 ticket shows as $22.96 incl. fees and you keep $1.99. Prices are
shown all-in, as the FTC's fee rule requires for live-event tickets.

- **In the app** (nothing opens a website): other people's profiles show upcoming events with a
  **Tickets** button. It opens a checkout sheet (pick ticket types and how many, a name for the
  guest list), then **Stripe's payment sheet** over the app, with a card or Apple Pay. The
  tickets show straight away with a QR code each, and stay in **Pay → Your tickets**.
- **On the web**, for fans without the app: `artistsphere.app/e/<event>` with **Stripe Checkout**
  (card, Apple Pay or Google Pay, no account), and the tickets on `artistsphere.app/t/<order>`.
  Hosts share this link from the event's dashboard.

The host taps **Scan tickets at the door**, and the server marks each ticket used, so a screenshot
can't get in twice. Tickets from the app and the web scan the same way. The host gets a push for
each sale and has a live guest list.

The code: `firebase/functions/tickets.js` (server), `firebase/site/event.*` and `tickets.*` (the
two web pages), `GigBook/Logic/Tickets.swift` (logic, tested in `CoreTests/TicketsTests.swift`)
and `GigBook/Market/TicketsBackend.swift` and `TicketViews.swift` (app). Only the functions write
`events/`, `events/{id}/tickets/` and `ticketOrders/`; the rules make them read-only to the app.
Starting checkout **holds** the tickets for 30 minutes so two people can't buy the last one.
In the app that's `ticketsBuy` (holds the tickets and makes a PaymentIntent), then
`ticketsConfirm` when the sheet closes (makes the tickets, or cancels the payment and gives them
back), and `ticketsMine` for Your tickets. App orders carry `buyerId`; you can't buy tickets to
your own event, or from a host who has blocked you.

One-time setup, after the Payments setup above:

1. **Webhook events**: in Stripe → Developers → Webhooks → your endpoint → *Select events*, also add
   `checkout.session.completed`, `checkout.session.expired`,
   `checkout.session.async_payment_succeeded` and `checkout.session.async_payment_failed`.
   Do it in test mode and in live mode.
2. **Deploy** from `firebase/`: `cd functions && npm install && npm test && cd ..`, then
   `firebase deploy --only functions,firestore,hosting`. Hosting sends
   `artistsphere.app/api/tickets/...` to the `ticketsApi` function. Hosting can't deploy that until
   the function exists, so deploy functions first if it complains. The new indexes take a few
   minutes to build.
3. **Ticket emails (recommended)**: install the **Trigger Email from Firestore** extension
   (Firebase console → Extensions, or `firebase ext:install firebase/firestore-send-email`). Use the
   collection `mail` and any SMTP sender (SendGrid, Mailgun, or a Gmail app password). The extension
   keeps the SMTP password in Secret Manager. Without it, buyers still get their tickets on the page
   Stripe sends them back to, plus Stripe's receipt if receipts are on (Stripe → Settings → Emails →
   *Successful payments*), but they get no link to come back to.
   App purchases use the `payment_intent.succeeded` and `payment_intent.canceled` events the
   webhook already has from the Payments setup.
4. **Test**: in test mode, make an event in the app (payouts must be set up). From a second
   account, open the host's profile → Events → **Tickets**, buy with `4242 4242 4242 4242`, and
   check Pay → Your tickets. Then scan that QR code from the host's phone. Try the web link too.

**Refunds and cancelled events.** Ticket sales are destination charges, so refunds are issued from
**your** Stripe dashboard: Payments → the charge → Refund, and tick **Reverse the transfer** so the
money comes back out of the host's account. A full refund voids that order's tickets and puts them
back on sale (the webhook does it). Cancelling an event in the app stops sales and marks the page
cancelled, but **doesn't refund anyone**. The app tells the host to contact you. Filter Stripe
Payments by the description `Artist Sphere tickets: <event name>` to find them all.

**Abuse limits.** The website API can't use App Check unless reCAPTCHA is added to the site, so it
relies on same-origin requests, input checks, Stripe Radar and rate limits: 10 checkouts an hour per
IP, 600 an hour per event, and a 30-minute hold that expires by itself.

**Rate limits** are stored in `limits/`. A TTL policy on `limits` → `expiresAt` (in
`firebase/firestore.indexes.json`, deployed with the indexes) deletes old counters automatically.

**Moderation.** Apple requires report and block for apps where people post profiles and message
each other, and expects reports to be handled within 24 hours. Reports land in Firestore under
`reports`; `kind` says what was reported (`artist`, `venue`, `booking:<id>`, `post:<id>`,
`comment:<id>`, `review:<id>`, `chat:<uidA>_<uidB>`). To take down a scam event, set its
`status` to `cancelled` in `events/<id>` (or delete it if `ticketOrders` has none for it). Direct messages are in `chats/<id>/messages`. To remove a post, delete `posts/<id>`; a comment is
`posts/<postId>/comments/<id>`; a review is `reviews/<id>`. A portfolio photo or video is an
entry in the `portfolio` list on `artists/<uid>` or `venues/<uid>`, plus its files in Storage under
`portfolio/<uid>/`; remove both. A post's photos and videos are in Storage under `posts/<uid>/`
(the file names are the `id`s in the post's `media` list). Tagged people are in the post's `tags`
and `tagged` lists; the rules let a tagged person remove only themselves.

**Storage costs.** Videos (portfolio and posts) are the one thing here that can grow the bill: each is up to
~40 MB, and every play downloads it. The free tier covers 5 GB stored and 100 GB of downloads a
month (about 3,000 full plays); past that it's roughly $0.02/GB stored and $0.12/GB downloaded.
Keep the budget alert on. To remove someone, delete their
`artists/` or `venues/` document and disable the user in Authentication.

## Artist Sphere for Android

`ArtistSphereAndroid/` is the same app for Android phones (Kotlin, Jetpack Compose), with the same
application ID (`com.loganscott.gigbook`), the same Firebase project, rules, functions and Stripe
setup, the same screens, tabs, wording and fee math. The shared logic is in `app/src/main/java/.../logic/`
(ports of `GigBook/Logic/`); `./gradlew :app:testDebugUnitTest` checks it against the same numbers as
`CoreTests` and `functions/test`. Change both apps together.

Where Android differs, it's because the iPhone feature is Apple-only:

| iPhone | Android |
|---|---|
| Apple Maps search and driving miles (free, on the phone) | Google Maps through the `placesSearch` and `drivingMiles` functions (`firebase/functions/places.js`); the key stays on the server |
| Apple Pay | Google Pay (in the same Stripe sheet) |
| Sign in with Apple (native) | Sign in with Apple in a browser tab (Firebase's Apple provider), plus email |
| App Attest | Play Integrity (debug builds use App Check debug tokens) |
| SwiftData gig tracker | The gig tracker in the app's own storage; still never leaves the phone |
| Local notifications for reminders | WorkManager reminders, same times (`GigPlan.reminders`) |

### Android: one-time setup

1. **Google Maps key** (venue search and miles don't work until this is done):
   console.cloud.google.com → project **giga-451c3** → APIs & Services → **Enable APIs**: turn on
   **Places API (New)** and **Routes API**. Then Credentials → **Create credentials → API key**, and
   restrict it to those two APIs (no application restriction; only the server uses it). From
   `firebase/`: `firebase functions:secrets:set GOOGLE_MAPS_KEY` (paste the key), then
   `firebase deploy --only functions:placesSearch,functions:drivingMiles`. Each search costs about
   3¢ after Google's free monthly allowance; the functions are rate-limited per user and IP.
2. **App Check**: Firebase console → App Check → *Artist Sphere Android* → register with **Play
   Integrity**. The SHA-256 fingerprints of the upload key and this PC's debug key are already on
   the Firebase Android app. For an emulator or a debug build, run the app once, copy the debug
   token from Logcat (`DebugAppCheckProvider`) and run
   `firebase appcheck:debugtokens:create <token> --app 1:435207390327:android:8f9b915a75a687abe0b272`.
3. **Sign in with Apple on Android**: developer.apple.com → Identifiers → **Services IDs → +**
   (e.g. `com.loganscott.gigbook.signin`), tick Sign in with Apple, and set the domain
   `giga-451c3.firebaseapp.com` and return URL `https://giga-451c3.firebaseapp.com/__/auth/handler`.
   Make a **Key** with Sign in with Apple. Then Firebase console → Authentication → Apple → fill in
   the Services ID, Team ID, Key ID and private key. iPhone sign-in keeps working as before.
4. **Push notifications** need nothing more: Android uses Firebase Cloud Messaging directly (the
   rules accept `platform: 'android'` device entries).
5. **Google Pay** in Stripe: Stripe → Settings → Payment methods → **Google Pay → On** (test and live).

### Android: building and Google Play

The upload key is `KEYS AND CERTIFICATES/Artistsphere/Android/artistsphere-upload.jks`; copy its
`keystore.properties` into `ArtistSphereAndroid/` (both are git-ignored). Use the Java that comes
with Android Studio: `$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'`.

- Debug build for a phone or emulator: `.\gradlew :app:installDebug`.
- Release bundle: `.\gradlew :app:bundleRelease -PversionCode=<n>` (a higher number every upload).
- **Play Console**: create the app (Artist Sphere, free), fill in the store listing, content rating,
  data safety (the same answers as the App Store privacy section) and the privacy policy URL
  `https://artistsphere.app/privacy`. Upload the first bundle by hand to **Internal testing**.
- After that, uploads can come from here: Play Console → Setup → API access → a service account with
  release permission; save its JSON as `ArtistSphereAndroid/play-service-account.json` and run
  `.\gradlew :app:publishReleaseBundle -PversionCode=<n>` (goes to internal testing as a draft).

## Artist Sphere on the web

`ArtistSphereWeb/` is the same app for computers (Preact + TypeScript + Vite), served at
**artistsphere.app/app** and installable as a desktop app: Chrome or Edge (Windows and Mac) show
**Install on this computer**, and Safari on a Mac uses File → Add to Dock. It then opens in its own
window with a Start menu or Dock icon and updates itself on every deploy. The home page links to
it ("Or use it on your computer", and the *On your computer* section). It has the same tabs, screens,
wording and fee math as the phones; `src/logic/` is a port of the Android `logic/` package, and
`npm test` checks it against the same numbers.

Where the web differs:

| Phones | Web |
|---|---|
| Apple Pay / Google Pay sheet | Stripe's Payment Element in a window (card, bank, and Apple Pay / Google Pay where the browser has them) |
| Stripe payout form in an in-app browser | Opens in a new tab, then `stripeReturn?from=web` brings people back to `/app/pay` |
| App Attest / Play Integrity | App Check with **reCAPTCHA Enterprise** |
| Push through APNs / FCM | Web push (FCM with a VAPID key), via `public/sw.js` |
| Door scanner with the phone camera | The computer's or phone's webcam (jsQR) |
| Gig tracker on the phone | Gig tracker in this browser's storage; still never sent anywhere |
| Reminders as notifications any time | Reminders only while the app is open; missed ones show when it next opens |

**Build and deploy:** `cd ArtistSphereWeb; npm install; npm run build` (writes `firebase/site/app/`),
then from `firebase/`: `firebase deploy --only hosting,firestore:rules,functions`. The functions
changed for the web (CORS for artistsphere.app, the web return from Stripe, web push links), so deploy
them with it. `npm run dev` runs it at `http://localhost:5173/app/`.

### Web: one-time setup

Until 1 and 2 are done the web app still works for the feed, profiles, bookings, messages and the
gig tracker; payments, tickets, map search and pushes say they aren't switched on yet.

1. **App Check (reCAPTCHA Enterprise)**: Firebase console → App Check → *Artist Sphere Web* →
   **reCAPTCHA Enterprise** → create a key for the domains `artistsphere.app`, `artistsphere.web.app`
   and `giga-451c3.web.app`. Paste the site key into `recaptchaEnterpriseKey` in
   `ArtistSphereWeb/src/config.ts`. For `npm run dev`, copy the debug token the browser console
   prints and run `firebase appcheck:debugtokens:create <token> --app 1:435207390327:web:34c9de7d016b7eefe0b272`.
2. **Web push**: Firebase console → Project settings → Cloud Messaging → **Web Push certificates →
   Generate key pair**. Paste the public key into `vapidKey` in `src/config.ts`.
3. **Sign-in domain**: Firebase console → Authentication → Settings → **Authorized domains** → add
   `artistsphere.app` (if it isn't there already).
4. **Sign in with Apple on the web**: on the Services ID from the Android setup, also add the domain
   `artistsphere.app` and the return URL `https://artistsphere.app/__/auth/handler`.
5. Rebuild and deploy (above).

## Building (no Mac needed)

GitHub builds on a Mac. It's **manual only**: private repos bill macOS minutes at 10×.
**Actions → Build → Run workflow**:

- **app**: `all` or one app.
- **upload** off: runs the unit tests and an unsigned build. Use this to check everything
  compiles. No Apple setup is needed for this.
- **upload** on: archives, signs and sends the build to TestFlight.

The `test` job runs `CoreTests` on macOS. It checks the loudness meter against the EBU R128
compliance signals (Tech 3341/3342), the A-weighting curve, the sound level meter, the
noise-report logic and the gig/mileage/CSV math.

### One-time Apple setup, per app

Do this for each of the three bundle IDs: `com.loganscott.lufsmeter`,
`com.loganscott.noiselog` and `com.loganscott.gigbook`.

1. **developer.apple.com → Identifiers → +**: make an App ID with that bundle ID. No
   capabilities are needed (In-App Purchase is on by default).
2. **App Store Connect → Apps → +**: create a new iOS app with that bundle ID. App Store names
   must be unique, so if "LUFS Meter" is taken try "LUFS Meter: Loudness Check" and so on.
   The name on the home screen is `CFBundleDisplayName` in `project.yml`.
3. **The app → Monetization → In-App Purchases → +**: make a **Non-Consumable** with the product
   ID from the table above. Give it a price, a display name ("Pro"), a description and a
   review screenshot (a screenshot of the Pro sheet works).
4. **Agreements, Tax and Banking**: the **Paid Apps** agreement must be active, with bank and tax
   details filled in. Without it, purchases don't work and you can't get paid.

The repo secrets are the same as Spectrogram Phone's, so you can reuse that API key:
`APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.

### Testing purchases

TestFlight builds use Apple's sandbox, so purchases there are free. In TestFlight, buy Pro,
delete and reinstall the app, then tap **Restore purchase**.

### Before submitting for review

- **Screenshots**: 6.9" iPhone (1320×2868). Take them from TestFlight on your phone.
- **Privacy**: "Data Not Collected" for LUFS Meter and Noise Log; nothing leaves the phone
  (`Core/Store/PrivacyInfo.xcprivacy`). **Artist Sphere** collects, linked to the account and only for
  app functionality: email, name, phone number, photos, other user content (profiles, messages)
  and user ID. See `GigBook/PrivacyInfo.xcprivacy`, and answer the same in App Store Connect.
- **Artist Sphere listing**: the name, description, keywords, age rating, privacy answers and review notes
  are ready to paste from `GigBook/APP_STORE.md`.
- **Artist Sphere review notes**: give the reviewer a demo artist login and a demo venue login, each with
  a filled-in profile. `tools/make-demo-accounts.mjs` makes or refreshes them (see its header).
- **Privacy policy URL**: required. Artist Sphere's privacy policy, terms and support pages are in
  `firebase/site/` and live at https://artistsphere.app (`firebase deploy --only hosting`;
  artistsphere.web.app still works too).
  For LUFS Meter and Noise Log a one-paragraph page saying no data is collected is enough.
- **Noise Log review notes**: say it keeps the microphone on in the background on purpose, to
  log noise levels overnight; levels only, no audio is recorded. This explains the `audio`
  background mode to the reviewer.
- **Noise Log calibration**: the default is +120 dB, a rough figure for iPhone mics. Check it
  against a real sound level meter if you can borrow one, and update
  `LogSettings.defaultCalibration` in `NoiseLog/Recorder.swift`.

## Layout

| Path | What |
|---|---|
| `Core/DSP/` | Biquads, K- and A-weighting, `LoudnessMeter` (EBU R128, ported from the MiniMeters helper's `dsp.cpp`), true peak, `SoundLevelMeter` |
| `Core/Audio/MicInput.swift` | Mic in measurement mode, handles interruptions (calls, Siri) |
| `Core/Store/ProStore.swift` | StoreKit 2 one-time Pro unlock and the upgrade sheet |
| `Core/UI/ShareSheet.swift` | iOS share sheet |
| `*/Logic/` | Plain logic shared with the tests |
| `CoreTests/` | Unit tests (run on macOS) |
| `tools/make-icons.mjs` | Draws the three 1024 px app icons: `node tools/make-icons.mjs` |
| `project.yml` | XcodeGen project for all three apps |

## Yearly upkeep

- Each new year's **IRS mileage rate** goes in `MileageRate.irsTable` in
  `GigBook/Logic/GigMath.swift` (irs.gov → "standard mileage rates").
- Bump `MARKETING_VERSION` in `project.yml` for each App Store release. The build number comes
  from the workflow run number.
