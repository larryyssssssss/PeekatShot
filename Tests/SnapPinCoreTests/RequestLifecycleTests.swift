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
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("未配置翻译服务地址"))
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
