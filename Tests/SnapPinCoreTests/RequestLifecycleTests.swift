import XCTest
import AppKit
import SnapPinCore
@testable import SnapPin

final class RequestLifecycleTests: XCTestCase {
    @MainActor func testRemovingAttachmentClearsOCRAndPreventsLateUpdates() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AIChatSessionStore(directory: dir)
        let model = AIChatViewModel(store: store)
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let name = try XCTUnwrap(store.saveAttachment(cgImage: image))
        XCTAssertNotNil(store.loadAttachmentBase64(fileName: name))
        XCTAssertNil(store.loadAttachmentBase64(fileName: "../ai_attachments/" + name))
        model.prepareWithNewCapture(cgImage: image)
        model.extractedPureText = "private"
        model.sendAsTextOnly = true
        model.draftPrompt = "question"
        model.removeAttachment()
        await Task.yield()
        XCTAssertNil(model.pendingAttachmentCGImage)
        XCTAssertNil(model.pendingAttachmentImage)
        XCTAssertEqual(model.extractedPureText, "")
        XCTAssertFalse(model.sendAsTextOnly)
        XCTAssertFalse(model.isAnalyzingContent)
        XCTAssertEqual(model.draftPrompt, "question")
    }

    @MainActor func testLookupIsExplicitAndDismissCancelsWork() async {
        let model = TranslateResultViewModel()
        model.startFromText("first")
        model.startFromText("second")
        model.handleSelectionChanged("word")
        XCTAssertEqual(model.lookupQuery, "word")
        XCTAssertFalse(model.isLookingUp)
        model.cancelRequests()
        await Task.yield()
        XCTAssertEqual(model.sourceText, "second")
        XCTAssertEqual(model.lookupQuery, "")
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.errorMessage)
    }

    func testEmptyProviderFailsWithoutFallback() async {
        do {
            _ = try await TranslationService.translate(text: "test", overrideConfig: TranslationProviderConfig())
            XCTFail("An empty model configuration must not use another provider")
        } catch TranslationService.TranslationError.missingEndpoint {
            return
        } catch {
            XCTFail("Expected a missing endpoint error, got \(error)")
        }
    }

    func testNoSharedCaches() {
        let config = PrivateRequestSession.shared.configuration
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
    }
}

extension RequestLifecycleTests {
    func testPrivateEndpoints() throws {
        for address in ["https://example.org/api", "http://localhost:11434", "http://127.0.0.1/v1", "http://[::1]/v1"] {
            XCTAssertTrue(PrivateRequestSession.allows(try XCTUnwrap(URL(string: address))))
        }
        for address in ["http://localhost.example.org", "http://example.org/127.0.0.1", "https://user@example.org", "file:///tmp"] {
            XCTAssertFalse(PrivateRequestSession.allows(try XCTUnwrap(URL(string: address))))
        }
    }
}
