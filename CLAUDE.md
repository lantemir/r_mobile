# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Flutter client for RMT (Remote Mobile Trade) — a field-sales / merchandising app that talks to a Django REST
Framework backend (`rmt-web`). It is a course project, so code favors clarity and explicit Russian comments
explaining Flutter/Dart concepts over idiomatic terseness — match that style when editing existing files.

## Commands

```bash
flutter pub get                                          # install dependencies

# Run against a specific backend — baseUrl is injected via --dart-define, not hardcoded.
flutter run --dart-define-from-file=env/local.json        # local Docker backend (10.0.2.2 = Android emulator's localhost)
flutter run --dart-define-from-file=env/dev.json          # shared dev server (rmt20-dev.raimbek.com)
flutter run --dart-define-from-file=env/prod.json         # production

flutter test                                               # run all tests
flutter test test/features/auth/user_test.dart             # run a single test file
flutter analyze                                             # static analysis (flutter_lints)
```

VS Code launch configs for the three environments above are already defined in `.vscode/launch.json`.

There is no `flutter build` / CI script checked into the repo beyond the standard Flutter tooling.

Note: `test/widget_test.dart` is unmodified Flutter boilerplate that references a `MyApp`/counter widget that
no longer exists (the real root widget is `RmtApp` in `lib/main.dart`) — it currently fails and is not
representative of the app.

## Architecture

Clean Architecture, one folder per feature under `lib/src/features/<feature>/`, each split into three layers:

- `domain/` — plain Dart entities and abstract repository interfaces. No Flutter or Dio imports here.
- `data/` — `*Model` classes (`fromJson`/API mapping) and `*RepositoryImpl` classes implementing the domain
  interface, talking to `ApiClient` and/or Hive.
- `presentation/` — screens (`*_screen.dart`) and Riverpod state (`*_providers.dart`, typically a
  `StateNotifier<SomeState>` + a `StateNotifierProvider`).

The rule of thumb: if the backend changed, only `data/` should need edits; domain and presentation stay put.

Current features: `auth`, `home`, `tasks`, `orders`, `route`, `catalog`, `analytics`, `sync`.

`route` is the largest/most involved feature — it models a rep's route (`route_day`, `route_visit`,
`route_outlet`, `route_info`) and drives order creation from an outlet visit (`create_order_screen.dart`,
`create_order_providers.dart`, `order_form.dart`). `orders/domain/create_order_params.dart` is the params
object passed from that flow into `OrderRepository.createOrder`.

### Cross-cutting core (`lib/src/core/`)

- `network/api_client.dart` — single `Dio` instance. An interceptor reads the bearer token from
  `TokenStorage` and attaches `Authorization: Bearer <token>` to every request. `ApiClient.parseError`
  centralizes turning DRF error payloads (`non_field_errors`, `username`, `detail`) into user-facing strings —
  reuse it instead of re-parsing `DioException` in new repositories.
- `network/api_constants.dart` — all endpoint paths in one place; `baseUrl` comes from
  `String.fromEnvironment('BASE_URL', ...)`, i.e. from the `--dart-define-from-file` env json, not from code.
- `storage/token_storage.dart` — wraps `flutter_secure_storage` for the auth token.

### Routing

`lib/src/app/router/app_router.dart` uses GoRouter with a `redirect` callback that watches `authProvider`
(Riverpod) directly — login state changes cause automatic redirects with no manual `Navigator` calls. New
top-level screens are added as flat `GoRoute`s here (routing is not nested/shell-based yet).

### State management pattern (Riverpod 2, StateNotifier-based)

Every feature's `*_providers.dart` file follows the same shape:
1. A `Provider<XRepository>` that builds the `XRepositoryImpl` from `apiClientProvider`.
2. An immutable `XState` with a `copyWith` (note the `bool clearError = false` / `clearCursor = false`
   flag pattern used to explicitly null out a field, since `copyWith(error: null)` can't distinguish
   "leave as-is" from "clear").
3. A `StateNotifier<XState>` that calls the repository and exposes imperative methods (`loadX`, `loadMore`,
   `create`), catching `DioException` separately from generic `Exception` to produce different error messages.
4. A `StateNotifierProvider` wiring the two together.

No `AsyncNotifier`/`riverpod_generator` codegen is used anywhere — providers are hand-written, so follow the
existing manual style rather than introducing `@riverpod` annotations.

### Offline caching

Cursor-paginated list endpoints (tasks, orders) cache their **first page only** into a per-feature Hive box
(opened lazily, e.g. `orders_cache`) on successful fetch. On a `DioException` (no network), the repository
falls back to reading that cache and returns it as if it were a live response — callers don't need separate
offline-handling logic. The `sync` feature (`sync_screen.dart`) is a manual "receive/send" UI that just
re-triggers `loadTasks()`/`loadOrders()` in sequence; it has no real background sync or outbox for offline
writes yet — writes (e.g. `createOrder`) are online-only.

**Confirmed 2026-10-03, with no code changes yet — this is a real gap, not a misunderstanding**: writes
(`createOrder`, `startVisit`) are synchronous `Dio` calls fired at the moment the button is tapped, full
stop. There is no queueing of any kind. `CartNotifier` (`catalog_providers.dart`) is pure in-memory
Riverpod state — grepped for `Hive`/`SharedPreferences`/persistence there and found none. So: order
creation (or visit start) with no network at that instant just shows an error (`ApiClient.parseError`)
and nothing is saved anywhere. The cart survives if the agent stays on-screen and manually retaps the
button once a connection comes back (it's still sitting in memory) — but if the app process gets killed
first (Android backgrounding it under memory pressure, a forced close, a reboot — all routine on a field
agent's phone), the whole cart is gone and has to be re-entered from scratch. No auto-retry, no
persistence, no "comes back online and sends itself" behavior exists today.

Notably, `sync_screen.dart`'s "ОТПРАВИТЬ" (send) tab already has UI shaped exactly for an outbox — a
`_CounterTable` with "отправлено / ошибка" columns per document type (Визиты, Заказы, Фотоотчёты,
Накладные, Кассовые чеки, Замена, Возврат) — but every row is hardcoded to `'0'` and the send button
itself is `onPressed: null`, permanently disabled. Reads as a UI shell built ahead of an outbox that was
planned but never implemented, not as a finished dead feature. If asked to build real offline support,
this is probably the intended shape to fill in (Hive-backed pending-write queue, flushed on network
return and/or on tapping this tab), not a new design.

### Discounts & promotions (`activities`)

Backend models three independent discount mechanisms on `Activity` (`rmt-web/apps/activities/models.py`);
mobile currently implements two of them:

- **BUY price override** (`ActivityProduct.product_type == BUY`) — read in `catalog_repository_impl.dart`,
  shown as `CatalogItem.effectivePrice`.
- **N+M bonus item** (`ActivitySetting.setting_type == N_PLUS_M` + paired `ActivityProduct.product_type ==
  BONUS`) — implemented client-side, see below.
- **Cascade discount** (`ActivityCascadeDiscount`) — not implemented. Backend exposes
  `GET route/cascade-discount/?activity_setting=<id>`; nothing on mobile calls it yet.

**Price is never sent to the server.** `createOrder()` only sends `product_match` + `activity_match` +
`activity_setting` per line; the backend always recomputes the authoritative price in
`BaseOrderRouteInputMixin.get_final_price()` (`rmt-web/apps/orders/serializers.py`). `CatalogItem.effectivePrice`
is a preview for the UI, not a commitment — don't build logic that assumes it's final.

**N+M bonus items are synthesized in the cart, not the catalog.** `catalog_repository_impl.dart` builds
`CatalogItem.bonus` (a `BonusOffer`: bonus product's match id, `buyQuantity`/`bonusQuantity`/`oneTimePurchase`,
and the `N_PLUS_M` `ActivitySetting.id`) from the same `route/activity-match-products/` response already
fetched for BUY pricing — no extra request needed. `CartNotifier._syncBonus()` (`catalog_providers.dart`)
recomputes the bonus line every time the triggering item's quantity changes
(`earned = (quantity ~/ buyQuantity) * bonusQuantity`, capped to one trigger if `oneTimePurchase`), storing it
under its own cart key (`bonus:<triggerItemId>:<bonusProductMatchId>`) so it never collides with a normal cart
entry. Bonus `CartItem`s have `CatalogItem.isBonus == true`, price `0`, and are not user-removable in the cart
UI — they're derived state, not independent line items.

**Expired/future activities are filtered client-side.** `route/activity-matches/` already includes
`started`/`ended` and each `ActivitySetting.is_active`; `catalog_repository_impl.dart` drops any activity
match outside `[started, ended]` (1-day grace since `ended` is a date, not a timestamp) before building any
price/bonus maps, so an expired promo just doesn't appear instead of being computed and hidden in the UI.

**`activity_setting` is sent alongside `activity_match`** on order contents
(`CreateOrderItemParams.activitySettingId`), resolved per `activity_match` by preferring the `ActivitySetting`
with `is_active == true`, else the first one. This doesn't change pricing (the server only needs
`activity_match` for that) but records which specific mechanic produced the line — matters once an activity
has more than one setting.

### Order creation: warehouse selection

Found while testing the above: `createOrder()` used to always POST `warehouses[0]` from `route/warehouses/`,
regardless of where the cart's products actually have stock — this fails server-side inventory validation
whenever an org has more than one warehouse. `CatalogItem.warehouseId` (sourced from `route/inventories/`'s
`warehouse` field) is threaded through to `CreateOrderParams.warehouseId`; `catalog_screen.dart` resolves it
from the cart before submitting and blocks client-side — instead of surfacing the backend's opaque
`non_field_errors` message — if cart items span more than one warehouse.

### IDs

Backend uses UUIDs (not ints) for most domain records — model IDs are `String`, except `User.id` which is
still an `int` from a different endpoint (`accounts/users/me/`). Don't assume all IDs are the same type
across features.

### Multi-tenant login (`rmt-api-ce`)

Production (`RB`, `GP`, `KWS`, `raimbek`, `maximus`, ...) is meant to run as **one app binary for every
white-label brand**, not a separate build per brand — this is what makes a single App Store/Play Market
listing possible instead of one listing per brand. The mechanism: a login can be `<username>@<brand>`
(e.g. `451@raimbek.kz`) — before hitting `accounts/login/`, the app resolves `<brand>` against a shared,
pre-existing .NET microservice called `rmt-api-ce` (confirmed running on `rmt20-dev`, container name
`rmt-api-ce`, `dotnet` runtime, internal port `5008`, **not part of this repo or `rmt-web`** — found by
inspecting the running container directly, no source checked out anywhere we have access to).

- **API**: single endpoint, `GET /api/v1/tenant-settings?domain=<brand>` → `{ id, shortName, tenantName,
  isDisabled, loginEndpointURL, serviceEndpointURL }`. `loginEndpointURL` and `serviceEndpointURL` are
  identical in every row seen so far — client only needs `serviceEndpointURL`.
- **Public URL** (dev): `https://dev2-mgmt.rmt.kz/` (nginx container `nginx20` on the shared host proxies
  `dev2-mgmt.rmt.kz` → `rmt-api-ce:5008`). **Prod URL confirmed 2026-10-06: `https://ce.rmt.kz/`** —
  `GET /api/v1/tenant-settings?domain=raimbek` returns 200 JSON with no key/auth (the existing
  `rmt-mobile` app's TenantService also points there). No backup instance exists. Office network may
  block it via a Fortinet web filter — test from mobile data. `env/prod.json`'s `TENANT_API_URL` can now
  be set to it.
- **Backing DB**: Postgres container `postgresql20` (not the regular `rmt-web` postgres), database
  `rmtmgmt`, table `Tenant`. Queried directly on `rmt20-dev` and got back only 5 rows (`raimbek`,
  `maximus`, `asd`, `raimbek-dev`, `kws`) — `asd` looks like stray test data (`ShortName` doesn't match
  its `ServiceEndPointURL`, which points at the `mp` brand). This is very likely an incomplete/stale
  dev-only subset — `rb`/`gp` (both real production brands) were **not** present. Don't treat this dev
  list as the full/authoritative tenant set; re-check on prod before relying on it.
- **`raimbek` vs `raimbek-dev` are two different tenants** — `raimbek` → prod
  (`https://raimbek-rmt.velait.kz/`), `raimbek-dev` → `https://rmt20-dev.raimbek.com/` (matches
  `env/dev.json`'s `BASE_URL` exactly). Logging in with `451@raimbek.kz` on a dev build will silently
  resolve to the **production** `raimbek` backend, not dev — always use `451@raimbek-dev.kz` (or just
  `raimbek-dev`, no TLD needed) when testing multi-tenant login against dev.
- **Domain-parsing convention we implemented** (`AuthNotifier._resolveTenantIfNeeded` in
  `auth_providers.dart`): take everything after `@`, then split on `.` and use the first segment as the
  tenant key (`raimbek-dev.kz` → `raimbek-dev`; a hyphen doesn't get split, only a literal dot does).
  This matches the `TenantName` values seen in the DB, but **was inferred from the DB schema and nginx
  config, not verified against the actual legacy client's source** — nobody has seen that client's code.
  Confirm end-to-end against a real login before trusting it fully.
- **Implementation**: `ApiConstants.tenantApiBaseUrl` (env var `TENANT_API_URL`, empty by default — empty
  means multi-tenancy is off, e.g. `env/local.json` against a single docker backend) →
  `AuthRepository.resolveTenant(domain)` (data impl uses a throwaway `Dio` instance, since the main
  `ApiClient`'s baseUrl isn't known yet) → `ApiClient.setBaseUrl()` mutates `dio.options.baseUrl` in place
  on success. `env/dev.json` has `TENANT_API_URL` set to the confirmed dev CE URL; `env/prod.json` does
  not yet (unconfirmed prod hostname, see above) — prod builds currently just keep using the old
  fixed-`BASE_URL` behavior until that's filled in.

### Planned: driver/logistics feature (not started — design-only as of 2026-09-30)

A future `logistics`/`delivery` feature for carrier-side drivers (as opposed to the existing
`TRADE_AGENT` sales-rep flow) was scoped but no code written yet. Full backend-reality findings are
in `rmt-web/CLAUDE.md`'s `deliveries` section — short version: the backend's `Carrier`/`Crew`/
`CrewOrder`/`CrewInvoice` models are real and heavily used in production (checked directly against
the `rb`/raimbek prod DB, not just read from code), but `Crew.driver`/`Driver`/`Loader` are
essentially dead — real assignment happens at the `Carrier` level, which is loosely-typed free text
per delivery run, not a stable link to a person. Planned client-side approach given that: driver
logs in with a plain password (new `UserType.DRIVER`, reusing the existing generic password branch
of `LoginView` — no OTP, no new auth UI needed beyond what `LoginScreen` already has), then picks
their own run for the day from a short, org-scoped list of today's `Crew` entries (no automatic
person-matching — the backend has no reliable way to do that yet).

Refined 2026-10-01: rather than always showing the list, store a one-time "name hint" string per
driver account (e.g. `"Бериков Берик"` — set once when the account is created, NOT re-entered daily
by anyone) and have the app try `Carrier.objects.filter(organization=<driver's org>, delivery_date=
today, title__icontains=name_hint)` first. Exactly one match → open its stops directly, no list
shown. Zero or 2+ matches → fall back to the org-scoped list (never silently show nothing). This
still works despite a fresh `Carrier` row existing per run (the "N загруз" suffix changes daily, the
name substring doesn't), but deliberately does NOT try to be fully automatic — it fails safe to the
list rather than guessing wrong, because distribution "от Транспортного средства" (by `Vehicle`,
see `rmt-web/CLAUDE.md`) has no person name in the title at all, and two drivers could share a
similar name. The list stays as the permanent fallback path, not a temporary stepping stone to
remove later. Mockup of the 4 planned screens
(driver home, stops list, map, stop detail) exists as a Claude-Design canvas artifact from this
session — ask the user for the link if picking this back up, it wasn't saved to the repo.

Map approach decided: `flutter_map` + OpenStreetMap tiles for the in-app overview (pins over outlet
locations, no API key/billing needed) — NOT `google_maps_flutter` (Google Cloud billing friction)
and NOT embedding a 2GIS/Yandex SDK directly (2GIS has no confirmed mature Flutter plugin as of this
writing — verify before relying on it; Yandex's `yandex_mapkit` is a third-party package, and Yandex
being a Russian company may be a non-technical concern worth raising with the client given this is a
Kazakhstan-market app). Turn-by-turn navigation is explicitly NOT being built in-app — a "Проложить
маршрут" button hands off to whatever navigation app (2GIS most likely, given it's the dominant app
in Kazakhstan) is already installed on the driver's phone via a deep link/`url_launcher`, rather than
embedding real routing.
