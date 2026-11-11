# Changelog

## 3.1.5 — Unreleased (draft)

A first-open ATT hold that cannot lose an installation. Before 3.1.5 the install
report was not built while the hold was active, and only Daively's ATT callback
or an in-process timer ended it. The timer cannot run in a suspended app, so a
user who left during the wait and never returned was never reported.

- Leaving the foreground ends the hold. The install is queued at once and sent
  under a bounded iOS background task, requested synchronously in
  `didEnterBackground` and only while the first open is unacknowledged. The task
  ends when the install is accepted or rejected, on privacy erasure, or when iOS
  reclaims the time; an unsent report stays in the durable queue for the next
  launch. A repeated `start` cannot restart the hold while that delivery runs.
- An ATT decision made outside Daively, through the host's own
  `ATTrackingManager` prompt, ends the hold within about a second: the SDK
  checks the status once per second while the hold lasts and again on
  `didBecomeActive`. `didBecomeActive` also ends a hold whose original deadline
  passed while the app was suspended.
- No hold starts without a non-empty `NSUserTrackingUsageDescription`, because
  no ATT result could end it.
- Privacy erasure (`gdprForgetMe` or a server privacy stop) now also ends an
  active hold and its timers without building the install. In 3.1.1–3.1.4 a
  later hold timeout could write a new installation identity to disk after the
  erasure; nothing was sent.
- Unchanged 3.1.2 guarantees: reports buffered during the hold receive permitted
  IDFA/IDFV and ODM before their first dispatch, the install is delivered first,
  and the first dispatched body is persisted before HTTP and never rewritten. An
  ODM wait still running when the app leaves (five seconds by default) keeps
  applying. The 120-second default, 360-second cap and ten-minute enrichment
  window are unchanged.
- Includes the post-3.1.4 crash containment: bounded, detached event parameters,
  size-bounded storage reads and conversion-value arithmetic that cannot trap on
  invalid schema data.

Trade-off: a user who leaves before answering ATT is reported without IDFA in
first_open. A later answer through `requestAppTrackingTransparency` still sends
the existing consent update for the accepted install.

A host-app update is required; already-reported installations are unaffected.
Before release, verify an archived Release build on a real iPhone: leave during
the hold without returning and confirm the install arrives; answer a
host-presented ATT prompt; build without the usage description; and let the
background time expire while offline, then relaunch.

## 3.1.4 — 2026-09-14

- Add independent OpenAI measurement, user-data and personalization consent
  through `TrackHubConfig.openAiAdsConsent` and `updateOpenAiAdsConsent`.
- Send full tri-state snapshots with an installation-scoped increasing revision;
  explicit unknown clears prior grants and stale queued snapshots cannot restore
  newer server-recorded revocations. Privacy erasure clears the local snapshot.
- Google consent, ATT/ODM and active/passive Apple attribution ownership remain
  unchanged. OpenAI does not use IDFA or Google ODM.

Requires platform migration `0089_openai_destination_consent` and its delivery
policy release before enabling ChatGPT Ads. This SDK does not create consent or
guarantee preservation of a click reference through a fresh iOS App Store install.
The host must pass actual CMP decisions and update them after changes.

## 3.1.3 — 2026-09-08

Explicit Apple attribution ownership, without disabling Daively measurement.

- `TrackHubConfig.appleAttributionMode` defaults to `.active`, preserving
  registration and conversion-value management for existing integrations.
- Set `.passive` **before start** when AppsFlyer, Singular, Adjust or another
  implementation owns SKAdNetwork/AdAttributionKit. Daively then makes no
  Apple registration or conversion-value calls, including initial zero,
  cached/local schema, server responses, re-engagement and lock-window updates.
- Install, session, event, billing identity, purchase context, consent/privacy
  and optional Google ODM delivery remain enabled, subject to their existing
  privacy and reliability rules. No accepted first open is replayed.
- A main-actor permission boundary invalidates queued Apple work after a new
  configuration and checks before each native call. SKAN delivery does not
  wait for asynchronous AAK completion. Selecting
  passive is fail-closed for the process: a repeated default start cannot
  silently turn writes back on. This is not a live owner-switching protocol.
- Regression coverage includes native API spies, a suspended AAK/mode race,
  ODM bridge configuration and active/passive delivery against a local receiver.

Postback-copy routing and Google Ads Primary/Secondary actions are separate
settings. Passive does not automatically forward or import another MMP's
postbacks/claims. A host-app update is required to select this new mode;
keep exactly one Apple writer and validate the combined Release archive.

## 3.1.2 — 2026-09-08

Initial delivery signal consistency and ODM diagnostics. These changes require
a host-app update with SDK 3.1.2; existing 3.1.1 installations are unchanged.

- Events buffered during the initial ATT/ODM hold can receive the current
  permitted IDFA/IDFV and cached ODM immediately before their first dispatch.
  This applies to install, session, custom events and purchase context. It is
  installation-scoped and expires ten minutes after the original first open.
- Event timestamps, IDs, click references and economic fields remain unchanged.
  Explicit ATT denial at creation prevents later IDFA promotion. Consent
  withdrawal strips measurement signals; revoked ATT cannot retain old IDFA.
- Persist the final first-dispatch body before HTTP. Retries and restarts keep
  those exact bytes; late install refreshes cannot overwrite attempted reports.
  Legacy queues do not gain enrichment eligibility. Queue capacity remains
  bounded, with a privacy-safe fallback and no enrichment-driven eviction.
- The optional Google ODM bridge distinguishes available, empty, network error,
  provider error and unsupported results. The timeout remains five seconds by
  default, does not block the UI and does not discard a later valid callback.
- Bounded signed operational diagnostics contain only a random report UUID,
  SDK source/version, category and time. No ODM blob, advertising ID, install ID,
  user ID, error text or URL. They do not create Google conversions. The existing
  String? provider API remains compatible; typed providers take precedence.

Deployment order: server diagnostic allowlist/Health first, then a separately
versioned SDK release and host-app update. Verify on a real iPhone with ATT
allowed/denied, offline restart, late ODM, consent withdrawal and the host's
other SDKs before releasing the application. Package Release compilation alone
does not validate Google attribution or the host app's linker configuration.
