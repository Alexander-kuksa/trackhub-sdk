import XCTest
@testable import TrackHub

final class OpenAiConsentTests: XCTestCase {
    private func withDefaults(_ test: (UserDefaults) throws -> Void) throws {
        let suite = "trackhub.openai-consent-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try test(defaults)
    }
    func testUnknownOpenAiDefaultsNeverInheritGoogleConsent() {
        var config = TrackHubConfig(sdkKey: "redacted-fixture")
        config.googleAdsConsent = TrackHubGoogleAdsConsent(adUserData: .granted, adPersonalization: .granted, isEea: false)
        XCTAssertEqual(config.openAiAdsConsent, TrackHubOpenAiAdsConsent())
        XCTAssertEqual(config.openAiAdsConsent.measurement, .unknown)
        XCTAssertEqual(config.openAiAdsConsent.userData, .unknown)
        XCTAssertEqual(config.openAiAdsConsent.personalization, .unknown)
    }

    func testOpenAiSnapshotPreservesAllThreeStatesAndDoesNotChangeGoogle() {
        var config = TrackHubConfig(sdkKey: "redacted-fixture")
        config.googleAdsConsent = TrackHubGoogleAdsConsent(adUserData: .denied, adPersonalization: .granted)
        config.openAiAdsConsent = TrackHubOpenAiAdsConsent(measurement: .granted, userData: .denied, personalization: .unknown)
        XCTAssertEqual(config.openAiAdsConsent.measurement, .granted)
        XCTAssertEqual(config.openAiAdsConsent.userData, .denied)
        XCTAssertEqual(config.openAiAdsConsent.personalization, .unknown)
        XCTAssertEqual(config.googleAdsConsent.adUserData, .denied)
        XCTAssertEqual(config.googleAdsConsent.adPersonalization, .granted)
        config.openAiAdsConsent = TrackHubOpenAiAdsConsent()
        XCTAssertEqual(config.openAiAdsConsent.measurement, .unknown)
    }

    func testWireSnapshotPreservesTrueFalseAndExplicitNullRevocation() throws {
        try withDefaults { defaults in
            defaults.set(true, forKey: "trackhub.consent.ad_user_data")
            TrackHub.persistOpenAiAdsConsent(TrackHubOpenAiAdsConsent(measurement: .granted, userData: .denied), defaults: defaults)
            let body = TrackHub.openAiAdsConsentPayload(defaults: defaults)
            XCTAssertEqual(body["openai_ads_measurement_consent"] as? Bool, true)
            XCTAssertEqual(body["openai_ads_user_data_consent"] as? Bool, false)
            XCTAssertTrue(body["openai_ads_personalization_consent"] is NSNull)
            XCTAssertEqual(body["openai_ads_consent_revision"] as? Int, 1)
            TrackHub.persistOpenAiAdsConsent(TrackHubOpenAiAdsConsent(), defaults: defaults)
            let revoked = TrackHub.openAiAdsConsentPayload(defaults: defaults)
            for field in ["measurement", "user_data", "personalization"] {
                XCTAssertTrue(revoked["openai_ads_\(field)_consent"] is NSNull)
            }
            XCTAssertEqual(revoked["openai_ads_consent_revision"] as? Int, 2)
            XCTAssertTrue(defaults.bool(forKey: "trackhub.consent.ad_user_data"))
        }
    }

    func testCachedStartupKeepsRevisionButChangedStartupAndExplicitUpdateAdvanceIt() throws {
        try withDefaults { defaults in
            let granted = TrackHubOpenAiAdsConsent(measurement: .granted)
            TrackHub.persistOpenAiAdsConsent(granted, defaults: defaults, forceRevision: false)
            XCTAssertEqual(TrackHub.openAiAdsConsentPayload(defaults: defaults)["openai_ads_consent_revision"] as? Int, 1)
            TrackHub.persistOpenAiAdsConsent(granted, defaults: defaults, forceRevision: false)
            XCTAssertEqual(TrackHub.openAiAdsConsentPayload(defaults: defaults)["openai_ads_consent_revision"] as? Int, 1)
            TrackHub.persistOpenAiAdsConsent(TrackHubOpenAiAdsConsent(), defaults: defaults, forceRevision: false)
            XCTAssertEqual(TrackHub.openAiAdsConsentPayload(defaults: defaults)["openai_ads_consent_revision"] as? Int, 2)
            TrackHub.persistOpenAiAdsConsent(TrackHubOpenAiAdsConsent(), defaults: defaults, forceRevision: true)
            XCTAssertEqual(TrackHub.openAiAdsConsentPayload(defaults: defaults)["openai_ads_consent_revision"] as? Int, 3)
        }
    }

    func testRevisionSaturatesWithoutOverflow() throws {
        try withDefaults { defaults in
            defaults.set(Int.max, forKey: "trackhub.consent.openai.revision")
            TrackHub.persistOpenAiAdsConsent(TrackHubOpenAiAdsConsent(measurement: .denied), defaults: defaults)
            XCTAssertEqual(TrackHub.openAiAdsConsentPayload(defaults: defaults)["openai_ads_consent_revision"] as? Int, 2_147_483_647)
        }
    }
}
