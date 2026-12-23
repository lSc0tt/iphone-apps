# Artist Sphere: App Store Connect listing

Copy these into App Store Connect → Artist Sphere. Character limits are Apple's.

## App information

| Field | Value |
|---|---|
| Name (30) | `Artist Sphere` (no App Store app uses it as of Nov 29, 2026). Backup if Apple says it's reserved: `Artist Sphere: Book Gigs` |
| Subtitle (30) | `Where artists and venues meet` |
| Bundle ID | `com.loganscott.gigbook` |
| Primary category | Music |
| Secondary category | Business |
| Privacy policy URL | https://artistsphere.app/privacy |
| Support URL | https://artistsphere.app/support |
| Marketing URL (optional) | https://artistsphere.app |
| Copyright | `2026 Logan Travis Scott` |
| Price | Free |

## Promotional text (170)

Artists keep 100% of every gig. DJs, bands and the venues that book them: get booked, sign the gig agreement, get paid in the app, and track every gig and mile.

## Description

Artist Sphere connects artists and venues, and artists keep 100% of what they're paid. The venue covers a small, published service fee; artists never pay a commission or a subscription.

FOR ARTISTS
• A profile that shows your work: photos, videos, genres, services and prices, links and reviews.
• Find venues near you and pitch them with "Ask to play here".
• Answer gig openings that venues post.
• Keep 100% of your pay. Venues pay you through Stripe, from a bank account or by card or Apple Pay, and cover the service fee themselves.
• A gig agreement for every booking: pay, load-in and set times, the venue's stage and sound, and how changes and cancelling work. Share it with your band.
• A show-day screen with the countdown to load-in, directions, a one-tap call to the venue and whether you've been paid.
• A built-in gig tracker: venue, load-in and set times, booker contact, pay, paid or owed, expenses, setlists and driving miles. Your tracker stays on your iPhone.
• Reminders before load-in and the day after an unpaid gig.
• Yearly totals with the IRS mileage deduction.

FOR VENUES
• Show off your room, stage and sound with photos and videos.
• Search artists by genre, city and price.
• Post gig openings and see who's interested.
• Send booking requests, counter offers and messages.
• See each artist's track record: gigs played through Artist Sphere and how many venues booked them again.
• Pay artists right in the app, with the exact cost shown before you send a request.

FOR EVERYONE
• A feed of posts from the artists and venues you follow.
• Tag people and places in your posts.
• Star reviews after every booked gig.
• Report and block tools on every profile, post, comment, review and conversation.

Payments are processed by Stripe. Artist Sphere never sees your card or bank details.

## Keywords (100)

`dj,band,booking,venue,gigs,musician,live music,bar,club,setlist,performer,talent,mileage,invoice`

## What's new (first version)

First release.

## Age rating answers

- User-generated content: **Yes** (profiles, posts, comments, reviews, messages), with reporting and blocking.
- Messaging and chat: **Yes**.
- Everything else (violence, sexual content, gambling, alcohol references, etc.): **None**, except
  *Alcohol, Tobacco, or Drug Use or References*: **Infrequent/Mild** (venues are bars and clubs).
- Mature or Suggestive Themes: **None**. Sexual Content or Nudity: **None**. These cover the app's
  own content; user posts are covered by the user-generated content answer, and the terms ban
  sexual content (removed via reports).
- Age Assurance: **No** (the app doesn't verify age; the terms just say 18+).
- Parental Controls: **No**.
- Unrestricted Web Access: **No** (links open in Safari, outside the app).
- Social Media: **Yes** (feed, posts, follows, comments, messages). Sets a 13+ minimum.
- Social Media Disabled for Users Under 13: **No** (that needs the Declared Age Range API, which the
  app doesn't use; the 18+ rating keeps kids out instead).
- Rating: choose **18+** (override to a higher rating if Apple calculates lower), matching the terms.

## App Privacy ("nutrition label")

Tracking: **No** (no data is used to track people across other apps or websites).

Data collected, all **linked to the user**, used **only for App Functionality**, not for tracking:

| Category | Type |
|---|---|
| Contact Info | Name, Email Address, Phone Number, Physical Address (venue addresses) |
| User Content | Emails or Text Messages (in-app messages), Photos or Videos, Other User Content |
| Financial Info | Payment Info (card typed into Stripe's payment sheet inside the app) |
| Purchases | Purchase History |
| Identifiers | User ID, Device ID (push notification token) |
| Usage Data | Product Interaction (Stripe SDK): purposes App Functionality **and** Analytics |

Everything else: App Functionality only. Third-party SDKs count as your collection: Stripe's list is
at support.stripe.com/questions/stripe-mobile-sdk-privacy-details. Bank and ID details for payouts are
entered on Stripe's site in Safari, outside the app, so they aren't disclosed. The gig tracker
stays on the phone. Locations are picked on Apple Maps, not read from GPS, so no Location data.
`GigBook/PrivacyInfo.xcprivacy` should list the same types.

## Export compliance

`ITSAppUsesNonExemptEncryption` is `false` in `project.yml` (only standard HTTPS), so no
documentation is needed.

## App Review information

Sign-in required: **Yes**. Use the artist account in the "Sign-in information" fields and paste
the venue account into Notes. The accounts and password are in
`C:\Users\Logan Scott\artistsphere-review-accounts.txt` (not in the repo). Refresh them any time with
`tools/make-demo-accounts.mjs`.

Notes (paste, then fill in the venue login):

```
Artist Sphere connects musicians/DJs ("artists") with bars and clubs ("venues"). Each side has its own account.

Demo artist: in the sign-in fields above (choose "An artist", then sign in with email).
Demo venue: <venue email> / same password (choose "A venue", then sign in with email).

Things to try:
- As the venue: Discover -> open "Neon Avenue (Demo)" -> Request a booking.
- As the artist: Gigs -> Booking requests -> accept or counter; then message the venue.
- Report/Block: the menu on any profile, post, comment or review. Account deletion: Profile -> gear -> Delete account.

Payments (Pay tab): artists and venues pay each other for real-world performance services (gigs),
processed by Stripe Connect, under guideline 3.1.3(e). No digital content or app features are sold,
so In-App Purchase doesn't apply. Artist Sphere never sees card or bank details.

The app doesn't read the phone's location; places are picked on Apple Maps.
```
