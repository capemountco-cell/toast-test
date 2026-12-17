# Toast Test iOS — Handoff Notes

Branch: `feature/toast-test-ios`. The Lovable web app at the repo root is untouched; all native work lives in `ios/`.

## Done
- `ios/Packages/POSCore`: pure-Swift domain (Money in integer cents, Rate, menu/size templates with bump pricing, modifier engine with nested/required groups, OrderEngine, payments and simulator, cash drawer, EOD report, receipts and ESC/POS, training scenarios/evaluator/change drills, CSV/JSON import/export, Toast Menus v2 read-only importer, sync outbox/resolver, SHA-256 PIN hashing, demo menu). **52 tests pass** (`docker run --rm -v "$PWD":/pkg -w /pkg swift:6.0-jammy swift test` from the package dir; start `dockerd` first if needed).
- `ios/project.yml` (XcodeGen; the FillSign Supabase URL and publishable key are embedded and public).
- The app's SwiftUI layer is written but **has never been compiled**: App, DesignSystem, Persistence (SwiftData + POSStore), Networking (SupabaseClient, SyncService), Printing (AirPrint, TCP 9100, BLE, PDF), Features: Login, Shell, Order, Payment, Checks, Drawer, Reports, Training, Admin (AdminView.swift, MenuAdmin.swift).

## Progress since the first handoff
All six items are done. CI (`.github/workflows/ios.yml`) is green on macos-15: POSCore `swift test`, 12 app unit tests and 3 UI tests on iPhone 17 and iPad (A16) simulators, unsigned Release build, `ToastTest.ipa` artifact (arm64). Screenshots in `docs/screenshots/` come from the UI tests.

Fixes found by the first real compile/run:
- `Receipt` needed a public initializer.
- SwiftData `StoredDocument` properties `entity` / `deleted` clashed with Core Data and aborted at launch; renamed `entityName` / `isTombstone`.
- PIN hashing now uses CryptoKit on Apple platforms (fast in Debug); portable SHA-256 kept for Linux and cross-checked in tests.
- `SyncRecord.operationId` now uses rounded milliseconds, matching the wire format.
- iPad portrait command bar scrolls instead of wrapping labels.

Still open: Toast API secrets for the edge function; hardware printer testing; testing on a physical device.

## Original task list
1. Write the missing views referenced from AdminView/MainShell (the build fails until these exist): `ImportExportView` (JSON/CSV fileImporter and share export, Toast Menus JSON file import, plus the Toast cloud fetch via `SyncService.fetchToastMenu`, restore demo menu), `EmployeesAdminView` (CRUD, PIN, role, permissions, per-employee training stats and shift history), `TrainingAdminView` (scenario builder that reuses `ModifierSheet` → `ExpectedLine.from`, difficulty, timed, assignment, performance review, resets for training/sales/drawers with confirmation and manager approval), `CloudSyncView` (sign in/up, create/select business, add member, sync now/status), `PrintersView` (add AirPrint/network/BLE, Bonjour and BLE discovery, paper width, test connection, test print, default/auto-print/kick drawer, documented limits).
2. App icon: an ORIGINAL 1024 px PNG in `ToastTest/Resources/Assets.xcassets/AppIcon.appiconset` plus Contents.json, and an AccentColor colorset (#F26722). Don't use the attached Toast logo; it's Toast's trademark.
3. `ToastTestTests` (SwiftData persistence, offline round-trip, outbox dedupe, reset isolation, manager auth via POSStore) and `ToastTestUITests` (full flow: PIN 1111 → start.takeOut → category.Iced Coffee → tile.Iced Vanilla Latte → size.16 oz → opt.Oat Milk → opt.Extra Espresso Shot → qty.plus → modifier.done → [iPhone: viewCheck] → ticket.pay → cash.quick.2000 → cash.tender → assert change.due → receipt.preview → complete.newOrder → nav.checks → checks.tab Closed → check.row.1). Launch arg `-UITestReset` gives an in-memory store.
4. `.github/workflows/ios.yml` on macos-15: brew install xcodegen → `cd ios && xcodegen` → `swift test` in POSCore → unit and UI tests on an iPhone and an iPad simulator → Release `xcodebuild -sdk iphoneos CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO` → zip `Payload/ToastTest.app` into ToastTest.ipa → verify with `unzip -l` and `lipo -info` (arm64) → upload the IPA, xcresult bundles, and logs. Iterate until green.
5. Supabase (FillSign `qxicmbqqyedtggaowvrr`, ADDITIVE ONLY, never touch other schemas): create schema `toast_test` with tables businesses, business_members, records (business_id, entity, record_id, version, updated_at_ms bigint, deleted, device_id, payload jsonb, server_seq), applied_ops; RLS on all. SECURITY DEFINER public RPCs `toast_test_my_businesses`, `toast_test_create_business(p_name)`, `toast_test_add_member(p_business,p_email,p_role)`, `toast_test_push(p_business,p_records)` → `{acknowledged:[op_id]}` (higher version wins, tie: updated_at_ms, then device_id), `toast_test_pull(p_business,p_since,p_limit)` → `{records,cursor,has_more}`. Grant to authenticated only. Keep SQL in `ios/supabase/migrations/` (NOT root `supabase/`, which Lovable manages). Edge function `toast-test-toast-menu` reads Toast secrets server-side (TOAST_TEST_TOAST_CLIENT_ID/SECRET/API_HOST), checks membership, logs in at /authentication/v1/authentication/login, and GETs /menus/v2/menus with the Toast-Restaurant-External-ID header. Wire shapes match `Networking/SyncService.swift`.
6. README (architecture, sideloading, supported printers: AirPrint, raw TCP 9100 ESC/POS, generic BLE ESC/POS; vendor-SDK and USB printers are not supported and hardware needs verification), screenshots from the simulator in CI, then a draft PR, then the IPA artifact link.
