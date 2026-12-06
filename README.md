# iPhone apps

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
key. Google Places would cost money per search and need a Firebase proxy.

Artist Sphere is the exception to "runs entirely on the phone": its network (accounts, profiles, posts,
comments, likes, follows, reviews, bookings, messages, photos) runs on **Firebase**. The gig tracker
itself (gigs, money, miles) still stays on the phone.

Artist Sphere's tabs: artists get Home · Discover · Gigs · Pay · Profile (booking requests, Money and the
map are at the top of Gigs, because iPhone tab bars fit five); venues get Home · Discover ·
Requests · Pay · Profile.

**Pay** lets artists and venues pay each other by card (Apple Pay once it's set up), through
**Stripe Connect**. To get paid, you tap *Set up payouts* once. Stripe's own form collects your
ID and bank details, and Artist Sphere never sees them. Anyone you've booked or messaged can then pay you
from the Pay tab, or from *Pay* on a booked gig. The payer covers the card fee, so the recipient
gets the full amount. A booked gig paid in full through Artist Sphere is marked paid in the artist's
tracker. Apple doesn't allow in-app purchase for real-world services like gigs, so Stripe is
allowed here (App Review guideline 3.1.3(e)).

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

**Fees.** The payer is charged the amount plus Stripe's card fee (2.9% + 30¢). Artist Sphere takes nothing
(`platformPercent = 0`). The fee math is in `PayMath` (`GigBook/Logic/Payments.swift`) and in
`quote()` (`functions/payments.js`); change both together. Stripe also bills the platform (you)
for Express accounts: about **$2 a month for each account that gets paid that month, plus
0.25% + 25¢ per payout**. International and Amex cards cost a little more than 2.9%. That
difference comes out of Artist Sphere's Stripe balance. If it adds up, raise `platformPercent` to cover it.
With destination charges, Artist Sphere's Stripe account is also on the hook for refunds and chargebacks a
recipient can't cover, so watch Stripe → Disputes. Refunds are done from the Stripe dashboard (or
by the recipient from theirs). The webhook marks the payment refunded in the app.

**Rate limits** are stored in `limits/`. A TTL policy on `limits` → `expiresAt` (in
`firebase/firestore.indexes.json`, deployed with the indexes) deletes old counters automatically.

**Moderation.** Apple requires report and block for apps where people post profiles and message
each other, and expects reports to be handled within 24 hours. Reports land in Firestore under
`reports`; `kind` says what was reported (`artist`, `venue`, `booking:<id>`, `post:<id>`,
`comment:<id>`, `review:<id>`, `chat:<uidA>_<uidB>`). Direct messages are in `chats/<id>/messages`. To remove a post, delete `posts/<id>`; a comment is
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
