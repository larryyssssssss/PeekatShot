import XCTest
@testable import SnapPinCore

private final class MemoryVault: ProviderVault {
    var value: Data?
    var denied = false
    var badRead = false
    func read() throws -> Data? {
        if denied { throw CocoaError(.fileReadNoPermission) }
        return badRead ? Data() : value
    }
    func write(_ data: Data) throws {
        if denied { throw CocoaError(.fileWriteNoPermission) }
        value = data
    }
    func remove() throws { value = nil }
}

final class ProviderVaultTests: XCTestCase {
    private let prefix = "com.snappin.settings."
    private let suite = "com.snappin.tests." + UUID().uuidString
    private lazy var prefs = UserDefaults(suiteName: suite)!
    private let vault = MemoryVault()
    private let config = TranslationProviderConfig(baseURL: "https://example.org/v1", apiKey: UUID().uuidString, model: "demo")
    override func tearDown() { prefs.removePersistentDomain(forName: suite); super.tearDown() }

    func testLegacyProvidersMigrateAndClear() throws {
        prefs.set(try JSONEncoder().encode(["one": config, "two": config]), forKey: prefix + "providerConfigs")
        let settings = AppSettings(defaults: prefs, vault: vault)
        XCTAssertNil(settings.credentialWarning)
        XCTAssertNil(prefs.data(forKey: prefix + "providerConfigs"))
        XCTAssertEqual(AppSettings(defaults: prefs, vault: vault).providerConfigs["two"], config)
        settings.clearConfig(for: "one")
        XCTAssertNil(AppSettings(defaults: prefs, vault: vault).providerConfigs["one"])
        settings.clearConfig(for: "two")
        XCTAssertNil(vault.value)
        XCTAssertTrue(AppSettings(defaults: prefs, vault: vault).providerConfigs.isEmpty)
    }

    func testSingleKeyMigrationRequiresVerifiedReadback() {
        prefs.set(config.apiKey, forKey: prefix + "customTranslateAPIKey")
        prefs.set(config.baseURL, forKey: prefix + "customTranslateBaseURL")
        vault.badRead = true
        XCTAssertNotNil(AppSettings(defaults: prefs, vault: vault).credentialWarning)
        XCTAssertEqual(prefs.string(forKey: prefix + "customTranslateAPIKey"), config.apiKey)
        vault.badRead = false
        XCTAssertNil(AppSettings(defaults: prefs, vault: vault).credentialWarning)
        XCTAssertNil(prefs.string(forKey: prefix + "customTranslateAPIKey"))
        XCTAssertEqual(AppSettings(defaults: prefs, vault: vault).providerConfigs.values.first?.apiKey, config.apiKey)
    }

    func testDeniedAndLockedNeverOverwrite() {
        vault.denied = true
        let settings = AppSettings(defaults: prefs, vault: vault)
        settings.updateConfig(config, for: "a")
        XCTAssertNotNil(settings.credentialWarning)
        XCTAssertNil(prefs.data(forKey: prefix + "providerConfigs"))
        vault.denied = false
        settings.updateConfig(config, for: "b")
        let saved = vault.value
        vault.denied = true
        let locked = AppSettings(defaults: prefs, vault: vault)
        XCTAssertNotNil(locked.credentialWarning)
        locked.updateConfig(config, for: "other")
        XCTAssertEqual(vault.value, saved)
    }

    func testLocalHostRequiresExactMatch() {
        XCTAssertFalse(TranslationProviderConfig(baseURL: "https://localhost.example.org").isConfigured)
        XCTAssertTrue(TranslationProviderConfig(baseURL: "http://127.0.0.1:11434").isConfigured)
    }

    func testRealKeychainRoundTrip() throws {
        guard ProcessInfo.processInfo.environment["PEEKAT_TEST_KEYCHAIN"] == "1" else {
            throw XCTSkip("Requires an unlocked login keychain")
        }
        let store = KeychainProviderVault(account: "test-" + UUID().uuidString)
        defer { try? store.remove() }
        try store.write(Data("first".utf8))
        try store.write(Data("updated".utf8))
        XCTAssertEqual(try store.read(), Data("updated".utf8))
        try store.remove()
        XCTAssertNil(try store.read())
    }
}

extension ProviderVaultTests {
    func testAIRequiresSelectedProvider() {
        let settings = AppSettings(defaults: prefs, vault: vault)
        settings.updateConfig(config, for: "first")
        settings.updateConfig(config, for: "second")
        XCTAssertNil(settings.resolvedAIVisionConfig)
        settings.aiVisionProviderID = "first"
        XCTAssertEqual(settings.resolvedAIVisionConfig?.providerID, "first")
        settings.clearConfig(for: "first")
        XCTAssertNil(settings.resolvedAIVisionConfig)
    }
}
