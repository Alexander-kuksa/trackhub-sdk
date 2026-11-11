# TrackHub iOS 3.1.5 integration reference

Install the `3.1.5` source tag from the
[TrackHub Swift package](https://github.com/Alexander-kuksa/trackhub-sdk).
Pin **Exact Version 3.1.5** and commit the host application's `Package.resolved`.
Do not change the resolved dependency set between QA and Release upload.
OpenAI delivery also requires the matching server migration and production rollout;
SDK installation alone does not confirm that server release gate is complete.

## Contract

SDK 3 is provider-neutral. `install_uid` is the private measurement identity for
one installation and is sent as `user_id`. It is regenerated after uninstall /
reinstall. TrackHub deliberately does not build an IDFV device graph.

Version 3.0.3 persists `install_uid` to an atomic, backup-excluded protected file
before it can enter a report; `UserDefaults` is only an upgrade-compatibility
mirror. A 3.0.0–3.0.3 value migrates even when the offline queue is empty, so an
ordinary SDK update cannot create a phantom installation. iCloud restore and a
same-device SDK update are not reliably distinguishable from that legacy mirror;
3.0.3 intentionally preserves the previous restore behavior rather than risking
a new identity on every update.

Version 3.0.6+ gives `firstOpenAt` the same crash-safe boundary. It migrates the
existing 3.0.0–3.0.5 `UserDefaults` value once, then uses an atomic,
backup-excluded protected file as the source of truth. A hard kill after the
first report can no longer regenerate Google's `fot`. If the timestamp cannot
be persisted, the process-local storage circuit stops measurement without
blocking or crashing the host application; the next launch retries.

## Google integrated conversion measurement

For iOS applications promoted by Google, select the `TrackHubGoogleODM` Swift
package product. It adds Google's official On-Device Measurement runtime as an
optional adapter while the provider-neutral `TrackHub` core stays independent:

```swift
import TrackHub
import TrackHubGoogleODM

var config = TrackHubConfig(sdkKey: "<DAIVELY_SDK_KEY>")
// The host's original cold-start URL, if already available; never reconstruct its query.
if let originalLaunchURL { TrackHub.handleDeepLink(originalLaunchURL) }
TrackHubGoogleODM.start(config)
```

The adapter uses TrackHub's durable `firstOpenAt`, calls Google's official
`ConversionManager`, and adds the returned opaque `odm_info` to the one-shot
first-open report. It waits at most five seconds. A timeout, nil result,
unsupported region, Google runtime error, or unavailable TrackHub server never
blocks application startup and never disables measurement: reports enter the
durable queue and delivery proceeds fail-silent. Version 3.1.1 also accepts and
caches a valid provider result that arrives after the five-second delivery
boundary. If ATT is still holding the first report, the install is built with
that value when the hold ends; otherwise the value remains available to
downstream conversions.

The package accepts Google ODM 2.x–3.x so SwiftPM can resolve a release compatible
with Firebase or another analytics SDK already owned by the host application.
The resolved version must still follow
[Google's Firebase compatibility matrix](https://github.com/googleads/google-ads-on-device-conversion-ios-sdk#version-mapping-with-ga4f-sdk).
ODM belongs to the Google path; it does not configure ChatGPT Ads or Apple postback copies.
An application that deliberately manages Google ODM itself can select
the core `TrackHub` product and provide the existing callback before `start`:

```swift
import GoogleAdsOnDeviceConversion
import TrackHub

var config = TrackHubConfig(sdkKey: "<DAIVELY_SDK_KEY>")
config.googleOnDeviceMeasurementInfoProvider = { firstOpenAt, completion in
    ConversionManager.sharedInstance.setFirstLaunchTime(firstOpenAt)
    ConversionManager.sharedInstance.fetchAggregateConversionInfo(for: .installation) {
        info, error in
        completion(error == nil ? info : nil)
    }
}
TrackHub.start(config)
```

The custom provider runs on the main actor and must return immediately; invoke
the completion asynchronously. It is called only before an unsent first open,
only when no explicit or cached ODM value exists, and never after a persisted
privacy stop. The default wait is five seconds and is capped at fifteen seconds
via `googleOnDeviceMeasurementTimeout`. Host callbacks are not wrapped.

Before shipping, inspect the final application dependency graph and archive:

1. Keep exactly one `GoogleAdsOnDeviceConversion` package identity and one
   linked binary. Remove deprecated `GoogleAppMeasurementOnDeviceConversion` /
   `FirebaseAnalyticsOnDeviceConversion` frameworks.
2. Do not mix the ODM runtime across SwiftPM, CocoaPods and a manually embedded
   XCFramework. When Firebase is present, pin the ODM release from Google's
   published GA4F compatibility matrix.
3. With Singular, do not add a second ODM package through the app target if
   Singular already resolves the same package identity. Use one resolved graph
   and keep only one Daively start call.
4. Run an actual-device cold-launch smoke test for Debug and Release/TestFlight.
   A Swift `do/catch` cannot safely recover an Objective-C initialization
   exception caused by duplicate incompatible ODM binaries.
5. The ODM bridge is intentionally inert on Mac Catalyst; select the provider-
   neutral `TrackHub` product for Catalyst targets.
6. Review the host application's privacy disclosures for Google's temporary,
   de-identified ODM signals.
7. Check effective Debug and Release linker flags in the host archive. Preserve
   `$(inherited) -ObjC` where required by the combined host/MMP integration;
   a successful package build does not verify the app's final linker settings.

SDK 3.0.5 also treats `wbraid` as durable one-shot re-engagement evidence on
existing installations. A `wbraid` captured by `setGoogleClickIds` or
`handleDeepLink` forces a normal numbered session and remains pending until the
session payload has entered the offline queue. This supports the server-side
web-to-app/Data Manager contour without replaying the one-shot install.

External billing identities are optional provider-scoped links:

```swift
import TrackHub
import TrackHubGoogleODM

var config = TrackHubConfig(sdkKey: "<DAIVELY_SDK_KEY>")
TrackHubGoogleODM.start(config)

// Present your own contextual explanation first, while the app is active.
TrackHub.requestAppTrackingTransparency()

TrackHub.trackPaywallShown(at: .onboarding)
TrackHub.trackPurchaseCtaTapped(at: .onboarding)
// placement is encoded as the canonical placement_name parameter.
```

`attConsentWaitingInterval` defaults to 120 seconds in 3.1.1 and later. It delays only
outbound first-open delivery while ATT remains `.notDetermined` and the app stays in
the foreground; it never blocks the UI or public SDK calls. Sessions and events are
written to the offline queue during the wait. The install report itself is built
only when the wait ends, so that it can carry the ATT result. Since 3.1.5 the wait
ends at the first of:

- an ATT result: immediately through `requestAppTrackingTransparency`, or within
  about a second when the host presented Apple's prompt through
  `ATTrackingManager` itself (the SDK checks the status once per second during
  the wait and on `didBecomeActive`);
- the app leaving the foreground: the install is queued at once and sent under a
  bounded iOS background task. If iOS suspends the app before the request
  completes, the report stays in the durable queue and is sent on the next launch;
- the deadline, anchored to the durable original `firstOpenAt`, so a hard kill
  cannot restart another full 120-second wait. A deadline that passed while the
  app was suspended is applied on the next `didBecomeActive`.

The wait never starts without a non-empty `NSUserTrackingUsageDescription` in the
host Info.plist, for an already-reported installation, in Test Lab, or again from a
repeated `start` while that background delivery is still running. If the host
never requests ATT, the deadline or leaving the app releases the report without
IDFA. A user who leaves before answering ATT is reported without IDFA in
first_open even if they authorize later. Set the interval to `0` only when the app
intentionally has no ATT flow. TrackHub intentionally never presents Apple's prompt
by itself; prefer `requestAppTrackingTransparency`, which releases the wait the
moment the user answers.

The host owns one start and one link-forwarding route. Pass any available cold-start URL
before start; forward later app/universal links once. Starting first and hoping a router or
another MMP supplies the URL later does not guarantee that the first install has click context.
Apple attribution-copy plist keys choose the postback destination, not tracking permission,
Google consent or Google conversion-action import.

### Apple attribution ownership: active or passive (3.1.3)

Choose once in the startup configuration, before calling either start helper:

```swift
var config = TrackHubConfig(sdkKey: "<DAIVELY_SDK_KEY>")
config.appleAttributionMode = .passive // AppsFlyer / Singular / Adjust owns Apple CVs
TrackHubGoogleODM.start(config)
```

The default is `.active`: Daively registers Apple attribution and applies its
SKAN/AdAttributionKit conversion-value schema. Keep that default when Daively
owns conversion values, and disable competing Apple writes in the other SDK.

In `.passive`, Daively does **not** register Apple attribution or write any
conversion value, even initial zero, a cached schema, a server instruction,
re-engagement, coarse value or lock-window update. It continues reporting
installs, sessions, events, external billing identities and purchase context;
the optional Google ODM bridge, consent and privacy APIs remain functional.
The existing privacy rules still apply. Revenue remains server-authoritative.

Start once. Once passive is selected, an accidental second start with default
active configuration cannot re-enable Apple writes in that process. Configure
the intended owner on the next launch; do not use repeated starts as a dynamic
handoff inside an Apple attribution window. A call already issued to Apple
cannot be undone by a later mode change.

This mode is independent of Google Ads Primary/Secondary. To use another MMP
as the primary measurement provider, configure its Ads actions separately and
avoid counting both equivalent actions as bidding conversions. Keep one
compatible Google ODM runtime in the combined host dependency graph.

Postback copies are delivered by Apple/server integrations, not read from
another SDK by passive mode. The plist copy endpoint keys each select one
destination. If that destination belongs to another MMP, delivery to Daively
requires a separately configured and verified supported forwarding path; it
is not provided automatically by this release. If Daively receives copies
encoded by an external owner, do not decode them with a different Daively schema.

Release gate: test an actual archived host app in passive with the external
writer enabled and confirm **zero Daively Apple calls**, while its normal
events/ODM reach Daively. In active verify fine/coarse/lock and re-engagement
still work. An empty server schema is not a substitute for passive mode.

### Coexisting with Singular while Daively owns conversion values

For Daively-managed SKAN/AdAttributionKit conversion values, stop Singular from
writing the same Apple state. Singular may still run independent analytics and
its own Google ODM rail:

```swift
let singularConfig = SingularConfig(apiKey: "<SINGULAR_KEY>", andSecret: "<SINGULAR_SECRET>")
singularConfig.manualSkanConversionManagement = true
singularConfig.enableOdmWithTimeoutInterval = 5
Singular.start(singularConfig)
```

Use one SwiftPM-resolved `GoogleAdsOnDeviceConversion` version compatible with
the application's Firebase/Singular dependency graph. The manual-SKAN flag only
chooses who writes Apple's conversion values; it does not disable Singular event
reporting or ODM. Another application may choose another conversion-value owner,
but exactly one SDK must write those values.

Keep `$(inherited) -ObjC` in both Debug and Release when using Singular ODM and
verify the effective host archive settings, not only the SDK package build.

```swift
TrackHub.setExternalIdentity(provider: "apphud", userId: Apphud.userID())
TrackHub.setExternalIdentity(provider: "revenuecat", userId: Purchases.shared.appUserID)
TrackHub.setExternalIdentity(provider: "custom:billing", userId: currentBillingID)
```

Call after provider initialization and again when its ID changes. `nil` logs out
only that provider. The call is non-blocking and durable. Before a production
install is acknowledged, the SDK persists the desired identity but defers its
network request; Test Lab remains independent. Version 3.0.1 also repairs a
persisted 3.0.0 queue by delivering a later install ahead of a blocked identity.
No Apphud or RevenueCat code is compiled into TrackHub.

## Server-owned measurement geography (3.0.3)

The SDK does not learn or cache the server's geography result. On every
official SDK request Daively resolves current geography from a trusted edge
country header or its local country-only GeoIP database. Only when those are
unavailable does the server use the optional host `countryCode`, followed by
the stored installation country for later reports. Manual S2S requests skip
request-IP GeoIP so a backend location cannot become the user's country.

No Locale, GPS or IP-based SDK geolocation is performed, and no IP is persisted
as geography or added to an SDK payload. Host EEA/consent signals remain normal
request inputs, but destination policy is enforced on the server. The install
response may contain the integer `geo_ack_version: 1` compatibility marker for
already-published 3.0.2 clients; it never contains `country` or `eea`, and 3.0.3
ignores it.

When upgrading from 3.0.2, the SDK deletes the retired install-scoped geography
cache and removes any queued `install_geo_refresh` report before delivery.

## Consent defaults (3.0.3)

`TrackHubGoogleAdsConsent()` defaults both signals to `.unknown`, and the public
consent API is optional for a basic integration. TrackHub never presents a
second Google consent UI. Daively fills missing signals with `GRANTED`
globally, including confirmed EEA and unknown geography. An explicit CMP value
always wins. Confirmed-EEA and unknown-geo grants are observable server-side
and have separate operator kill switches. ATT authorization only makes IDFA
technically available; it never changes either Google consent value. With
missing EEA consent, the independent server default supplies the effective
`ad_user_data` grant that can permit IDFA delivery.

Pass the complete saved Google/PIPL snapshot on each launch and update. Omitted native fields
become unknown rather than preserving a prior stored decision. Never substitute a grant for
unknown/denied to improve a test result. The server's current delivery-first mode preserves
truthful metadata but does not apply legal delivery suppression unless the operator enables
`LEGAL_DELIVERY_FILTERS_ENABLED`. Review actual wire diagnostics and obtain privacy approval;
this describes technical behavior, not compliance certification.

OpenAI Ads consent is separate in 3.1.4: `openAiAdsConsent` carries `measurement`, `userData`
and `personalization` tri-state signals; `updateOpenAiAdsConsent` updates the snapshot.
Only an explicit OpenAI measurement grant permits that destination. Unknown/omitted blocks
OpenAI, not Google. ATT authorization and Google consent do not substitute for this grant.

## React Native and marketer handoff

`@trackhub/react-native` 0.1.0 wraps this native SDK rather than creating a separate JS measurement
pipeline. Follow its installation guide, native rebuild and lockfile requirements; do not add
another TrackHub native start or a second ODM binary. Automatic RN startup owns initial/warm
Linking with a bounded initial-URL wait. A strict pre-JS cold-capture gate still requires native
host integration; manual routers must capture the original initial URL before starting in manual mode.

The marketer configures the iOS app/platform Link ID, not the advertiser Customer ID, and imports
the intended app actions in Google Ads. Keep native `first_open`; the optional `install_confirmed`
custom event is not a Download replacement. Do not synthesize another install or mislabel it as
Purchase/Add to cart. Billing value/currency comes from authenticated server revenue, never the SDK.
Refund ledger correction is not proof of a Google conversion retraction.

For acceptance, keep SDK receipt, Google HTTP acceptance, attribution claim/callback and counted Ads
conversion separate. Compare the exact imported action in **All conv. (by conv. time)** using the
advertiser timezone. Primary/Secondary controls goals and bidding, not matching. Setup ownership
and full Google/RN examples live in the
[Daively integration runbook](https://github.com/Alexander-kuksa/trackhub/blob/main/docs/INTEGRATION_GOOGLE_ADS.md).

## Public methods

| Method | Purpose |
|---|---|
| `start(_:)` | Start automatic install/session measurement |
| `setExternalIdentity(provider:userId:)` | Bind or clear an optional billing identity |
| `trackEvent` and typed sales helpers | Non-financial engagement events |
| `trackPurchaseObserved` | Transaction ID plus short-lived device context; no money |
| `handleDeepLink` / `setGoogleClickIds` | Capture bounded ad references |
| `setPushToken` | Forward a host-owned APNs token |
| `attribution` | Read the installation attribution snapshot |
| `requestAppTrackingTransparency` | Host-triggered ATT prompt |
| `updateGoogleAdsConsent` / `updatePIPLConsent` | Change consent after startup |
| `updateOpenAiAdsConsent` | Change the separate OpenAI Ads consent snapshot |
| `updateCountryCode` | Change a trusted country fallback |
| `gdprForgetMe` | Immediate stop plus durable installation erasure |

The SDK creates a new session after more than 30 minutes in background. A deep
link can force a re-engagement session immediately.

## Optional engagement-event deduplication

When application code can retry one logical event, pass a stable business key:

```swift
TrackHub.trackEvent("tutorial_done", deduplicationId: "tutorial-v1")
```

Blank values behave as absent; nonblank values over 256 UTF-8 bytes skip the
event. The SDK derives the wire ID as
`dedup1-` + lowercase SHA-256 of
`install_uid + NUL + event_name + NUL + trimmed_deduplication_id`. This makes
deduplication installation-scoped; the same key on another installation remains
a separate event. Calls without the parameter keep random IDs and are distinct.
The shared cross-platform fixture is:

```text
install_uid: 11111111-2222-4333-8444-555555555555
event_name: tutorial_done
deduplication_id: order-42
client_event_id: dedup1-9068017e11119b7a3c99163c1cb825e87ecda0542a4405cb526d506b941eb579
```

Deduplication lasts for the measurement-event retention window: 90 days by
default, configurable at account level, and indefinite when retention is `0`.

## Billing and attribution rules

- Apphud/S2S may be the economic source of truth without Apple credentials.
- Apple verification, ASSN and reconciliation are optional trust upgrades.
- Explicit `FAMILY_SHARED` access never books money, trials or paid conversions.
- Apphud payloads that omit ownership remain compatible and visible as
  `ownership unknown`, but do not create a permanent Apple family anchor.
- The acquisition transaction anchors all renewals in its transaction family.
  Current device activity never chooses the owner.
- A late purchase context repairs Daively attribution internally. A conversion
  already deduplicated by Google is not resent; Health reports this asymmetry.

Attribution back into a billing SDK is host-owned:

```swift
TrackHub.attribution { snapshot in
    // Optional: translate snapshot with the provider's documented API.
}
```

## Release checklist

1. Resolve TrackHub **3.1.5** and confirm the dependency graph contains no Apphud or RevenueCat through TrackHub.
2. For Google-promoted iOS apps, select `TrackHubGoogleODM`, verify the resolved Google ODM/Firebase versions, and start through `TrackHubGoogleODM.start`.
3. Add a truthful `NSUserTrackingUsageDescription` (without it there is no first-open ATT wait); present the host explanation and call `requestAppTrackingTransparency` while the app is active.
4. If Singular coexists and Daively owns conversion values, set `manualSkanConversionManagement = true`; keep Singular ODM enabled when its external reporting is required.
5. Forward cold-start and subsequent deep/universal links to `TrackHub.handleDeepLink` before `start` when the host already has the URL.
6. Start with one SDK Key and link the chosen billing provider with one explicit `setExternalIdentity` call.
7. Run a clean Test Lab installation; verify install precedes the first session and the first-open trace records whether IDFA and/or ODM was present.
8. Verify foreground at 29:59 stays in-session and 30:01 starts a new session.
9. Exercise provider anonymous ID, login ID, logout, and restore without changing `install_uid`.
10. Complete an Apphud/RevenueCat sandbox purchase and verify the authenticated server event plus `trackPurchaseObserved` context.
11. If Apple verification is enabled, verify reconciliation confirms; otherwise verify lower-trust money remains visible.
12. Test offline queue, process restart during ATT/ODM wait, leaving the app during the ATT wait without returning (the install must still arrive), and server-deduplicated drain; HTTP retries can occur.
13. Test `gdprForgetMe` offline and after relaunch.
14. Confirm SDK Key, install credential and raw external identity are absent from logs/crash metadata.
15. Use `TrackHubConfig(sdkKey: key, environment: .testLab(token: runToken))` for isolated QA;
    `integrationTestToken` is not a current public startup property. Production canary requires
    separate approval and a report-level check; Google App Conversion API has no sandbox.

## Upgrade from 2.x

This is an intentional clean break made before commercial integrations. Remove
any assumption that TrackHub starts after Apphud or reads it automatically. Add
the explicit `setExternalIdentity` line only when a provider link is wanted.
There is no dual 2.x/3.x server intake for native SDK reports.
