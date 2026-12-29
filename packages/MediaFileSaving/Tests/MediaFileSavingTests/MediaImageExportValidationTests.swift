import XCTest
import Foundation
import MediaFileSaving
import TelegramCore
import Postbox

final class MediaImageExportValidationTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MediaImageExportValidationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testDetectsImageMagicHeaders() {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: jpeg), .jpeg)

        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: png), .png)

        let gif = Data("GIF89a\u{01}\u{00}".utf8)
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: gif), .gif)

        let webp = Data([0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: webp), .webp)

        let heic = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63, 0x00, 0x00, 0x00, 0x00, 0x6D, 0x69, 0x66, 0x31])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: heic), .heic)

        let avif = Data([0x00, 0x00, 0x00, 0x1C, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x69, 0x66, 0x31, 0x00, 0x00, 0x00, 0x00, 0x61, 0x76, 0x69, 0x66])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: avif), .avif)

        let bmp = Data([0x42, 0x4D, 0x36, 0x00])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: bmp), .bmp)

        let tiff = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00])
        XCTAssertEqual(MediaImageExportValidation.detectImageFormat(from: tiff), .tiff)
    }

    func testRejectsEncryptedAndInvalidHeaders() {
        let encrypted = Data("TGMBENC1encryptedpayload".utf8)
        XCTAssertTrue(MediaImageExportValidation.isEncryptedHeader(encrypted))
        XCTAssertNil(MediaImageExportValidation.detectImageFormat(from: encrypted))

        let html = Data("<html>error</html>".utf8)
        XCTAssertFalse(MediaImageExportValidation.isEncryptedHeader(html))
        XCTAssertNil(MediaImageExportValidation.detectImageFormat(from: html))
        XCTAssertNil(MediaImageExportValidation.detectImageFormat(from: Data()))
    }

    func testAtomicCopyResolvesSymlinkAndNormalizesExtension() throws {
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
        let realSource = temporaryDirectory.appendingPathComponent("raw-resource")
        try pngData.write(to: realSource)

        let symlinkSource = temporaryDirectory.appendingPathComponent("link.jpg")
        try FileManager.default.createSymbolicLink(at: symlinkSource, withDestinationURL: realSource)

        let requestedDestination = temporaryDirectory.appendingPathComponent("exported.jpg")
        let savedURL = try MediaImageExportValidation.atomicCopyResolvedItem(
            from: symlinkSource.path,
            to: requestedDestination,
            requireImageHeader: true,
            normalizeImageExtension: true
        )

        XCTAssertEqual(savedURL.pathExtension, "png")
        XCTAssertEqual(try Data(contentsOf: savedURL), pngData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: requestedDestination.path))
    }

    func testAtomicCopyRejectsEncryptedOrEmptyOrCorruptImageWithoutWritingDestination() throws {
        let encryptedSource = temporaryDirectory.appendingPathComponent("enc")
        try Data("TGMBENC10123456789".utf8).write(to: encryptedSource)
        XCTAssertThrowsError(try MediaImageExportValidation.validateExportedFile(at: encryptedSource, requireImageHeader: true)) { error in
            XCTAssertEqual(error as? MediaExportValidationError, .encryptedOutput)
        }
        let encryptedDest = temporaryDirectory.appendingPathComponent("enc.jpg")
        XCTAssertThrowsError(try MediaImageExportValidation.atomicCopyResolvedItem(from: encryptedSource.path, to: encryptedDest, requireImageHeader: true, normalizeImageExtension: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: encryptedDest.path))

        let emptySource = temporaryDirectory.appendingPathComponent("empty")
        try Data().write(to: emptySource)
        let emptyDest = temporaryDirectory.appendingPathComponent("empty.jpg")
        XCTAssertThrowsError(try MediaImageExportValidation.atomicCopyResolvedItem(from: emptySource.path, to: emptyDest, requireImageHeader: true, normalizeImageExtension: true)) { error in
            XCTAssertEqual(error as? MediaExportValidationError, .emptyOutput)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyDest.path))

        let textSource = temporaryDirectory.appendingPathComponent("plain.txt")
        try Data("not an image".utf8).write(to: textSource)
        let imageDest = temporaryDirectory.appendingPathComponent("bad.jpg")
        XCTAssertThrowsError(try MediaImageExportValidation.atomicCopyResolvedItem(from: textSource.path, to: imageDest, requireImageHeader: true, normalizeImageExtension: true)) { error in
            XCTAssertEqual(error as? MediaExportValidationError, .invalidImageHeader)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: imageDest.path))
    }

    func testSaveMediaDestinationReplacesExistingFile() throws {
        let original = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01])
        let replacement = Data([0xFF, 0xD8, 0xFF, 0xE1, 0x02, 0x03])
        let destinationURL = temporaryDirectory.appendingPathComponent("photo.jpg")
        try original.write(to: destinationURL)
        let destination = try SaveMediaDestination(url: destinationURL)

        let sourceURL = temporaryDirectory.appendingPathComponent("source")
        try replacement.write(to: sourceURL)

        let savedURL = try destination.copy(from: sourceURL.path, requireImageHeader: true, normalizeImageExtension: true)
        XCTAssertEqual(savedURL.standardizedFileURL, destinationURL.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: savedURL), replacement)
    }

    func testPreferredImageRepresentationSelectsLargestArea() {
        let small = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 320, height: 180),
            resource: LocalFileMediaResource(fileId: 1),
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        let tall = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 900, height: 1200),
            resource: LocalFileMediaResource(fileId: 2),
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        let wideLowArea = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 1000, height: 400),
            resource: LocalFileMediaResource(fileId: 3),
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        let image = TelegramMediaImage(
            imageId: MediaId(namespace: 0, id: 1),
            representations: [small, wideLowArea, tall],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let selected = MediaImageExportValidation.preferredImageRepresentation(for: image)
        XCTAssertEqual(selected?.resource.id, tall.resource.id)
    }
}
