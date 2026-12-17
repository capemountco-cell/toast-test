# Toast Test — iOS POS training simulator

Toast Test is a native iPhone and iPad app for practising restaurant point-of-sale work: ringing in orders with sizes and modifiers, taking cash and simulated card payments, counting back change, voids, refunds, cash drawers and end-of-day reports. Guided scenarios score trainees on accuracy and speed.

It is an independent training tool. It is not affiliated with Toast, Inc. **It never connects to a payment processor, never reads a card, and never moves money.** Every receipt says it is a training receipt.

## Status

Verified by GitHub Actions on `macos-15` (Xcode 16 toolchain, iOS 26.2 simulators): see `.github/workflows/ios.yml`.

| Part | Result |
| --- | --- |
| `Packages/POSCore` | `swift test` passes |
| App unit tests (`ToastTestTests`, 12 tests) | Pass on iPhone 17 and iPad (A16) simulators |
| UI tests (`ToastTestUITests`, 3 tests incl. the full checkout flow) | Pass on iPhone 17 and iPad (A16) simulators |
| Unsigned Release build → `ToastTest.ipa` (arm64) | Builds; download it from the workflow run's `ToastTest-ipa` artifact |
| Supabase sync backend | Applied to the FillSign project and exercised with SQL (see `supabase/`) |
| Toast menu edge function | Deployed. Needs Toast API secrets before the cloud fetch works. |
| Physical devices and printers | Not tested |

## Screenshots

Captured by the UI tests in CI (`docs/screenshots/`).

| iPhone | | | |
| --- | --- | --- | --- |
| ![Login](docs/screenshots/iPhone-01-login.png) | ![Modifiers](docs/screenshots/iPhone-03-modifiers.png) | ![Cash payment](docs/screenshots/iPhone-05-cash.png) | ![Change due](docs/screenshots/iPhone-06-change-due.png) |

| iPad | |
| --- | --- |
| ![Ticket](docs/screenshots/iPad-04-ticket.png) | ![Closed check](docs/screenshots/iPad-08-closed-check.png) |

## Architecture

```
ios/
  project.yml                 XcodeGen spec (app, unit-test and UI-test targets)
  Packages/POSCore/           Pure Swift, no UI. Money in integer cents, menu, sizes and bump pricing,
                              modifier engine (nested and required groups), OrderEngine, simulated payments,
                              cash drawer, end-of-day report, receipts and ESC/POS, training scenarios and
                              scoring, CSV/JSON import/export, Toast Menus v2 importer, sync outbox and resolver
  ToastTest/
    App/                      Entry point; `-UITestReset` launch argument gives a fresh in-memory store
    Persistence/              SwiftData models (checks + versioned JSON documents) and POSStore (single source of truth)
    Networking/               Minimal Supabase client (auth, RPC, functions) and offline-first SyncService
    Printing/                 AirPrint (PDF), raw TCP 9100 ESC/POS, Bluetooth LE ESC/POS
    Features/                 Login, Shell, Order, Payment, Checks, Drawer, Reports, Training, Admin, Printers
    Resources/Assets.xcassets App icon (original artwork, `scripts/make_icon.py`) and AccentColor #F26722
  ToastTestTests/             POSStore tests: persistence, offline round-trip, outbox de-dupe, resets, manager auth
  ToastTestUITests/           PIN → order with modifiers → cash → change due → receipt → closed check
  supabase/                   SQL migration and edge function for the optional cloud sync (kept out of the
                              repo-root `supabase/` folder, which Lovable manages)
```

**Offline first.** Every write goes to SwiftData on the device and into an outbox. When signed in, `SyncService` pushes the outbox (idempotent by operation id, exponential back-off) and pulls changes by server sequence. Conflicts resolve the same way on every device: higher version wins, then later `updated_at`, then device id.

**Security.** The app embeds only the Supabase URL and the *publishable* key. All data access goes through `SECURITY DEFINER` RPCs that check the signed-in user's membership of the business; the `toast_test` schema is not exposed to the Data API and has RLS on every table. The session token is stored in the Keychain. Employee PINs are salted and hashed (iterated SHA-256). Toast API credentials live only in edge-function secrets.

## Demo logins

| PIN | Employee | Role |
| --- | --- | --- |
| 1234 | Alex Manager | Manager (Admin, approvals, resets) |
| 1111 | Jordan Cashier | Cashier |
| 0000 | Sam Trainee | Trainee |

Change or delete these in Admin → Employees before real training use.

## Building

Requirements: a Mac with Xcode 16 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd ios
xcodegen generate
open ToastTest.xcodeproj          # run on a simulator or your own device
(cd Packages/POSCore && swift test)
```

CI does the same on `macos-15`: POSCore tests, unit and UI tests on an iPhone and an iPad simulator, an unsigned Release build, and a `ToastTest.ipa` artifact (with screenshots exported from the UI tests). The repository is private, so macOS runner minutes count against the account's GitHub Actions quota and spending limit.

## Sideloading the IPA

The CI IPA is **unsigned**, so iOS will not install it as-is. Sign it with your own Apple ID first, for example:

- **Xcode (simplest):** open the project, choose your team under Signing & Capabilities, connect the device, Run.
- **AltStore / SideStore** or **Sideloadly:** open `ToastTest.ipa`; the tool re-signs it with your Apple ID. A free Apple ID gives a 7-day signature.
- **Apple Developer account:** re-sign with `codesign` or a tool such as `fastlane resign` using your provisioning profile.

Enable Developer Mode on the device (Settings → Privacy & Security) when iOS asks.

## Printers

| Connection | Supported | Notes |
| --- | --- | --- |
| AirPrint | Yes | Any AirPrint printer. Receipts print as a PDF sized for 58 mm, 80 mm, Letter or A4. |
| Network, raw TCP port 9100 | Yes | Thermal printers that accept ESC/POS on port 9100 (JetDirect). Many Epson TM and Star models offer this mode. Bonjour discovery finds printers that advertise `_pdl-datastream._tcp` or `_printer._tcp`; otherwise enter the IP. Can kick a cash drawer wired to the printer. |
| Bluetooth LE | Generic only | BLE thermal printers that expose a writable characteristic and accept ESC/POS. |
| Classic Bluetooth (MFi), USB/Lightning, vendor-SDK-only printers | **No** | |

Printer support has not been verified on physical hardware. Compatibility depends on the exact model and its settings, so test with your printer before relying on it.

## Cloud sync (optional)

Admin → Cloud Sync lets a manager create an account, create a business, add members by email, and sync. Without signing in, everything stays on the device.

Backend objects (all in the FillSign Supabase project, additive only):

- Schema `toast_test`: `businesses`, `business_members`, `records`, `applied_ops`, all with RLS
- RPCs (granted to `authenticated` only): `toast_test_my_businesses`, `toast_test_create_business`, `toast_test_add_member`, `toast_test_push`, `toast_test_pull`
- Edge function `toast-test-toast-menu`: read-only Toast menu fetch for owners and managers

SQL lives in `ios/supabase/migrations/` and the function in `ios/supabase/functions/`.

### Toast menu import

Admin → Import / Export can import a Toast Menus v2 JSON file directly, with no credentials. To fetch a menu straight from Toast instead, a Toast API client with menu read access is needed. Set these as edge-function secrets in the Supabase dashboard (Edge Functions → Secrets), never in the app or the repo:

- `TOAST_TEST_TOAST_CLIENT_ID`
- `TOAST_TEST_TOAST_CLIENT_SECRET`
- `TOAST_TEST_TOAST_API_HOST` (for example your Toast API hostname, as an `https://` origin)

The function only logs in and calls `GET /menus/v2/menus`. It never writes to Toast.
