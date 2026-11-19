# iPhone apps

Three small paid iPhone apps meant to cover the Apple Developer fee ($99/year) and API bills.
They share one Xcode project and one set of GitHub secrets. Each one runs entirely on the
phone: no servers, no API keys, no costs that grow with users.

| App | What it does | Free | Pro (one-time purchase) | Product ID |
|---|---|---|---|---|
| **LUFS Meter** (`LufsMeter/`) | Checks a mix, master or podcast file against Spotify, YouTube, Apple Music, podcast and broadcast targets (integrated LUFS, true peak, loudness range). Also a live mic loudness meter. | Live meter + 3 file checks | Unlimited file checks · suggest **$4.99** | `com.loganscott.lufsmeter.pro` |
| **Noise Log** (`NoiseLog/`) | Logs A-weighted sound levels all night with the screen locked, finds every time noise stayed over your limit, and lets you add notes. | Logging, charts, stats | PDF reports for landlords, HOAs or the city · suggest **$4.99** | `com.loganscott.noiselog.pro` |
| **Gig Book** (`GigBook/`) | Gigs with venue (Apple Maps search), pay, paid/owed, expenses, setlist, and driving miles from home. Yearly totals with the IRS mileage deduction. | Up to 10 gigs | Unlimited gigs + CSV export for taxes · suggest **$9.99** | `com.loganscott.gigbook.pro` |

Venue search and driving distance use **Apple Maps (MapKit)**, which is free and needs no API
key. Google Places would cost money per search and need a Firebase proxy.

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
- **Privacy**: "Data Not Collected" for all three apps. Nothing leaves the phone. Each app
  includes `Core/Store/PrivacyInfo.xcprivacy`.
- **Privacy policy URL**: required. A one-paragraph page saying no data is collected is enough
  (a GitHub Pages page works).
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
