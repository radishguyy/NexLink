import XCTest
@testable import NexLinkCore

final class FileTransferTests: XCTestCase {
    func testFileNameSanitizerBlocksPathTraversalAndControlChars() {
        XCTAssertEqual(FileNameSanitizer.sanitize("../../etc/passwd"), "passwd")
        XCTAssertEqual(FileNameSanitizer.sanitize("C:\\Users\\Alice\\..\\secret.pdf"), "secret.pdf")
        XCTAssertEqual(FileNameSanitizer.sanitize("...hidden.txt"), "hidden.txt")
        XCTAssertEqual(FileNameSanitizer.sanitize("report:2026*final?.pdf"), "report2026final.pdf")
        XCTAssertEqual(FileNameSanitizer.sanitize("hello\u{0000}world\n.png"), "helloworld.png")
        XCTAssertEqual(FileNameSanitizer.sanitize("   /..   "), "nexlink-file")

        let longName = String(repeating: "a", count: 220) + ".jpg"
        let sanitizedLong = FileNameSanitizer.sanitize(longName)
        XCTAssertLessThanOrEqual(sanitizedLong.count, FileNameSanitizer.maxLength)
        XCTAssertTrue(sanitizedLong.hasSuffix(".jpg"))
    }

    func testUniqueDestinationURLAvoidsOverwritingExistingFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = FileTransferManager.uniqueDestinationURL(in: dir, preferredFileName: "photo.jpg")
        XCTAssertEqual(first.lastPathComponent, "photo.jpg")
        FileManager.default.createFile(atPath: first.path, contents: Data("1".utf8))

        let second = FileTransferManager.uniqueDestinationURL(in: dir, preferredFileName: "photo.jpg")
        XCTAssertEqual(second.lastPathComponent, "photo (2).jpg")
        FileManager.default.createFile(atPath: second.path, contents: Data("2".utf8))

        let third = FileTransferManager.uniqueDestinationURL(in: dir, preferredFileName: "photo.jpg")
        XCTAssertEqual(third.lastPathComponent, "photo (3).jpg")
    }

    func testStreamingFileSHA256MatchesMemoryDigest() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 200 KiB payload (> 3 chunks of 64 KiB)
        var payload = Data(capacity: 200_000)
        for i in 0..<200_000 {
            payload.append(UInt8(i % 251))
        }
        let fileURL = dir.appendingPathComponent("sample.bin")
        try payload.write(to: fileURL)

        let streamedHash = try await FileTransferManager.computeFileSHA256(url: fileURL)
        let directHash = PairingSAS.sha256Hex(payload)
        XCTAssertEqual(streamedHash, directHash)
    }

    func testFileMessageRoundTripThroughSessionFrameCodec() throws {
        let offer = SessionMessage(
            type: .fileOffer,
            transferId: "tx-001",
            fileName: "photo.jpg",
            mimeType: "image/jpeg",
            sizeBytes: 123_456,
            sha256Hex: "deadbeef"
        )
        let encoded = try SessionFrameCodec.encodeMessage(offer)
        var codec = SessionFrameCodec()
        let frames = try codec.appendAndExtractFrames(encoded)
        XCTAssertEqual(frames.count, 1)
        let decoded = try SessionFrameCodec.decodeMessage(from: frames[0])
        XCTAssertEqual(decoded, offer)
    }
}
