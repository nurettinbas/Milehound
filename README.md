# Milehound

[![iOS Tests](https://github.com/nurettinbas/Milehound/actions/workflows/ios-tests.yml/badge.svg)](https://github.com/nurettinbas/Milehound/actions/workflows/ios-tests.yml)

**Privacy-first trip recorder for iOS** — track drives with GPS, estimate fuel cost, and keep every mile on your device. No account, no cloud, no third-party SDKs.

Milehound is a native SwiftUI app built with SwiftData. It records routes locally, works offline, and can start/stop automatically via **Shortcuts Personal Automations** (Bluetooth, CarPlay, or Wi‑Fi) — or manually from the app, widget, Live Activity, and Siri.

---

## Features

- **Cold-launch intro**: a short icon animation on a fresh launch. Tap to skip. Reduce Motion shows a still mark. See [Appearance (wiki)](https://github.com/nurettinbas/Milehound/wiki/Appearance)

### Recording
- Manual start/stop, pause/resume. **Start** sits on every tab and returns to the Trips recording card
- **Eyes on the road**: the first manual Start shows a one-time reminder not to use the phone while driving. Shortcut and automation starts never show it
- **Shortcuts auto-start / auto-stop**: a named Shortcut per vehicle, then a Personal Automation that runs it on Bluetooth / CarPlay / Wi‑Fi. The Pairing wizard walks through setup. See [Shortcuts auto-record](docs/SHORTCUTS_AUTORECORD.md)
- Vehicle profiles with fuel/EV cost per trip, plus optional avatar photos
- **Avg fuel** and **Estimated fuel**: catalog cost vs a GPS-adjusted estimate. Both are estimates, not a pump reading. See [Fuel estimation](docs/FUEL_ESTIMATION.md)
- Siri: *Start trip*, *Pause trip*, *Resume trip*, *End trip*
- **Ask Siri and Shortcuts about your data**: distance, expenses, next service, fuel range, last trip. Answers need the device unlocked and stay hidden behind App Lock
- **Apple Intelligence (optional, on device)**: Ask panel, category and note suggestions, Stats explanation, year recap line. Numbers must match app data. Nothing applies until you tap it. It never runs while recording
- **Trip search understands dates**: *dün*, *last week*, *bu ay*, *March*
- Widget + Live Activity controls, plus goal ring, last trip, and monthly cost forecast widgets
- **CarPlay Live Activity** (iOS 18+): vehicle icon, duration, distance, and speed on the dashboard tile
- Optional confirmation before widget/shortcut/deep-link recording start
- **Live follow map** (optional): Maps-style follow, speed-based camera, traveled path, route overview. See [Live follow map](https://github.com/nurettinbas/Milehound/wiki/Live-Follow)
- **Planned route on the live map**: pick a destination, Apple Maps directions ahead of the car, next-turn card, missed-turn reroute. The destination is never saved

### Privacy & data
- All trips stored locally with **SwiftData** (file protection on store)
- Offline-first recording; geocoding retries when online
- Home/work saved places with privacy radius (route clipping)
- Optional Face ID app lock (device passcode required)
- Optional blur of coordinates on export
- Configurable auto-delete (Never, or 30/90/365 days)
- Export: JSON, CSV, GPX, KML
- **Report a problem** from Settings → About (optional sanitized diagnostic mail). See [Privacy](docs/PRIVACY.md) and [Support](docs/SUPPORT.md)
- In-app **Privacy Policy** under Settings → About. Turkish UI opens the KVKK notice ([docs/PRIVACY_TR.md](docs/PRIVACY_TR.md))
- **Acknowledgements** under Settings → About for the CC BY-SA 3.0 trip sounds. See [docs/ACKNOWLEDGEMENTS.md](docs/ACKNOWLEDGEMENTS.md)
- **Support the developer**: Settings → About → three optional Apple In-App Purchase tips. A tip unlocks nothing. Apple handles the payment
- Settings → About ends with **Developed by Nurettin Baş**

### Appearance
- **Personalization**: Light / Dark (or Match iPhone), 20-color shell palette, text size, English / Türkçe / system language. See [Appearance (wiki)](https://github.com/nurettinbas/Milehound/wiki/Appearance)
- **Liquid Glass** chrome (iOS 26 native, Material fallback on iOS 17/18). See [Design system](docs/DESIGN_SYSTEM.md)
- **Home Screen icon** follows the selected color
- **Empty pages** show a welcome showcase until the first trip or expense
- **Confirmation toasts** rise from the bottom with a matching haptic. Reduce Motion keeps the fade

### Maps & analytics
- MapKit route polylines with speed-colored segments
- Trip detail: full-screen map with a details card
- Trip summary: travel time, cruise speed, most common / median speeds, stop time
- Trip stops, route thumbnails, Light/Dark share cards
- Swift Charts stats, trends, monthly distance goals
- **Stats comparison**: glass cards, filters, period comparison. See [Stats tab](docs/STATS_TAB.md)
- **Recap tab**: year overview, badges, frequent routes, month forecast, and the year recap story every January. See [Recap tab](docs/YEAR_TAB.md)
- Category filters, trip merge (no split)
- **Share card** from trip detail (9:16 JPEG, privacy-clipped route)
- **Favorite place filter** on Trips and Stats

### Vehicle care & costs
- **Reminders** for inspection, insurance, comprehensive cover, and service — by date, kilometres, or whichever comes first
- **Odometer**: optional reading on the vehicle; later trips add to it
- **Expenses**: fuel, insurance, service, parking, tolls, tax, and more, with optional monthly installments
- **Receipt photo**, on-device **Read Amount**, fuel fill-ups and tank estimate, camera **odometer** reading. See [Vehicle care](docs/VEHICLE_CARE_PLAN.md)
- One vehicle detail screen under **Pairing**: profile, reminders, expenses
- Overdue care banner; push fires once when overdue

### Organization
- Personal / business categories (+ custom)
- **Smart category** (optional): suggests Personal or Business; nothing applies until you swipe to accept
- **Travel journal**: group completed drives under a Seyahat. See [Travel journal](docs/TRAVEL_JOURNAL_PLAN.md)
- Vehicle management (petrol, diesel, LPG, hybrid, EV)
- In-app notifications inbox from the bell on every tab. See [Notifications (wiki)](https://github.com/nurettinbas/Milehound/wiki/Notifications)
- Turkish & English UI. Premium surfaces also ship Arabic, German, and Italian copy

---

## Platform support

| Platform | Minimum version | Status |
|----------|-----------------|--------|
| **iPhone (iOS)** | **17.0** | ✅ Portrait and landscape. Wide landscape uses the open-book panes. See [Device support](https://github.com/nurettinbas/Milehound/wiki/Device-Support) |
| **iPhone Duo** | 17.0 | ✅ Closed and open, portrait and landscape |
| **iPadOS** | 17.0 | ✅ Split panes in portrait and landscape; Split View stays the phone layout |
| **Widget (Home / Lock)** | iOS 17.0+ | ✅ Home Screen & Lock Screen widgets |
| **Live Activity + CarPlay tile** | iOS 18.0+ | ✅ Lock Screen, Dynamic Island, CarPlay Dashboard |
| **Siri / Shortcuts** | iOS 17.0+ | ✅ App Intents + Personal Automations |
| **macOS / visionOS / tvOS** | — | ❌ Not supported |

### Why iOS 17?

Milehound uses **SwiftData**, **App Intents**, **Live Activities**, and modern **WidgetKit** APIs that require iOS 17. The **CarPlay Dashboard Live Activity** layout needs **iOS 18**.

### Device & permissions

| Requirement | Used for |
|-------------|----------|
| GPS (Always / When In Use) | Route recording and background trips |
| Notifications | Trip started/ended alerts; vehicle care due reminders; badge unlocks; January year recap |
| Face ID (optional) | App lock |
| Shortcuts (system) | Auto-start/stop Personal Automations |

**Physical iPhone recommended** for real-world testing (GPS, background recording, Shortcuts automations). Simulator is fine for UI and basic location simulation.

---

## Requirements (development)

| | |
|---|---|
| **Xcode** | 15.0+ (iOS 17 SDK); CI uses **Xcode 26.5** on `macos-26` |
| **Swift** | 5.0 (strict concurrency enabled) |
| **iOS deployment target** | 17.0 |
| **Dependencies** | None (Apple frameworks only) |
| **Bundle IDs** | `com.milehound.app` · `com.milehound.app.widget` |
| **App Group** | `group.com.milehound.app` |

---

## Getting started

```bash
git clone https://github.com/nurettinbas/Milehound.git
cd Milehound
open Milehound.xcodeproj
```

1. Select an **iPhone** simulator or device
2. Update **Signing & Capabilities** with your Team (bundle ID: `com.milehound.app`)
3. Ensure App Group `group.com.milehound.app` is enabled for app + widget targets
4. Press **⌘R** to run

### Simulator quick test

1. Tap **Start** in the app
2. **Features → Location → Freeway Drive**
3. Stop after 1–2 minutes

### Automated tests

```bash
chmod +x scripts/run_tests.sh scripts/ci_pick_simulator.sh
DESTINATION="$(./scripts/ci_pick_simulator.sh)" ./scripts/run_tests.sh
```

Unit tests only: `INCLUDE_UI_TESTS=0 ./scripts/run_tests.sh`  
UI tests only: `ONLY_UI_TESTS=1 ./scripts/run_tests.sh`

Focused runs with live progress and resume:

```bash
python3 scripts/test_focus.py
python3 scripts/test_focus.py --suite all
python3 scripts/test_focus.py --resume
python3 scripts/test_focus.py --failed
```

DEBUG builds can record a drive with a destination to `Documents/route-traces/*.jsonl` and turn it into a regression test with `scripts/trace_to_fixture.py`. See comments in that script.

CI runs the same suite via GitHub Actions (`.github/workflows/ios-tests.yml`).

### Siri Shortcuts & auto-recording

Requires **iOS 17+** and **Siri / Shortcuts**. After first launch:

1. Open **Pairing** in Milehound → follow **Auto-start with Shortcuts**
2. Or open **Shortcuts** → search **Milehound** and add: **Start trip**, **Pause trip**, **Resume trip**, **End trip**
3. For hands-free start/stop: create a named Shortcut with **Start trip** + **Vehicle**, then a Personal Automation that uses **Run Shortcut** on Bluetooth / CarPlay / Wi‑Fi connect (and **End trip** on disconnect)

**Siri examples:** *“Start trip in Milehound”*, *“Pause trip in Milehound”* (Turkish phrases are also registered for TR Siri language)

> Auto-record relies on Shortcuts Personal Automations. In-app Bluetooth audio-route auto-start was removed.

---

## Project structure

```
Milehound/
├── App/              # App entry, runtime bootstrap, scene lifecycle
├── Models/           # SwiftData models (Trip, VehicleProfile, …)
├── Services/         # Location, recording, geocoding, export, pairing
├── Views/            # SwiftUI screens (incl. Pairing Shortcuts guide)
├── Intents/          # App Intents & Siri Shortcuts
├── Utilities/        # L10n, migrations
MilehoundShared/        # App Group bridge (widget, Live Activity, deep links)
MilehoundWidget/        # WidgetKit + Live Activity extension
MilehoundTests/         # Unit + integration tests
MilehoundUITests/       # UI smoke tests (XCUITest)
scripts/              # CI simulator pick + xcodebuild test runner
docs/                 # Battery, design system, Stats, TestFlight, privacy, support
```

**Stack:** SwiftUI · SwiftData · MapKit · CoreLocation · App Intents · WidgetKit · ActivityKit

---

## Documentation

- [Battery optimization](docs/BATTERY_OPTIMIZATION.md)
- [Design system](docs/DESIGN_SYSTEM.md) — Liquid Glass, 20-color shell palette, engine rules, tokens
- [Appearance (wiki)](https://github.com/nurettinbas/Milehound/wiki/Appearance) — Settings theme, palette, Home Screen icon, share cards
- [UI performance notes](docs/PERFORMANCE.md) — live follow map camera, route drawing, trip-list scroll, Stats cards, glass budget
- [Fuel estimation](docs/FUEL_ESTIMATION.md) — Avg vs estimated fuel, additive GPS litres, backfill
- [Fuel estimation (wiki)](https://github.com/nurettinbas/Milehound/wiki/Fuel-Estimation)
- [Stats tab](docs/STATS_TAB.md) — filter card, card spans, nested tiles, deferred charts
- [Recap tab](docs/YEAR_TAB.md) — year overview, badges, frequent routes, month forecast, year recap
- [Stats (wiki)](https://github.com/nurettinbas/Milehound/wiki/Stats)
- [Recap (wiki)](https://github.com/nurettinbas/Milehound/wiki/Recap)
- [Architecture (wiki)](https://github.com/nurettinbas/Milehound/wiki/Architecture) — schema **V27**, models, derived caches
- [Device support (wiki)](https://github.com/nurettinbas/Milehound/wiki/Device-Support)
- [Notifications (wiki)](https://github.com/nurettinbas/Milehound/wiki/Notifications)
- [Live follow map](https://github.com/nurettinbas/Milehound/wiki/Live-Follow)
- [Shortcuts auto-record](docs/SHORTCUTS_AUTORECORD.md)
- [Shortcuts (wiki)](https://github.com/nurettinbas/Milehound/wiki/Shortcuts)
- [TestFlight release checklist](docs/TESTFLIGHT_RELEASE.md)
- [Vehicle care & expenses](docs/VEHICLE_CARE_PLAN.md)
- [Travel journal](docs/TRAVEL_JOURNAL_PLAN.md)
- [Privacy policy](docs/PRIVACY.md)
- [Gizlilik Politikası ve KVKK Aydınlatma Metni](docs/PRIVACY_TR.md)
- [Privacy policy for the next App Store version](docs/PRIVACY_NEXT.md) — copy over the live policy before submitting Ask, fill-ups, and Apple Intelligence
- [Sonraki sürüm gizlilik metni](docs/PRIVACY_TR_NEXT.md)
- [Acknowledgements](docs/ACKNOWLEDGEMENTS.md)
- [Support](docs/SUPPORT.md) — contact and Report a problem

---

## Contributing

Issues and pull requests are welcome. Please open an issue before large changes.

---

## License

[MIT](LICENSE) — see [LICENSE](LICENSE) for details.

---

## Support the developer

Milehound is free. There are no ads and no account. Support is optional and does not unlock any feature.

Settings → About → Support the developer offers three tips through Apple In-App Purchase. Apple handles the payment and refunds.

---

<p align="center">
  <sub>Built with Swift · No analytics · No tracking · Your roads, your data.</sub>
</p>
