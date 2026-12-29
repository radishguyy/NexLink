import XCTest
@testable import NexLinkCore

final class CameraProtocolTests: XCTestCase {
    func testBinaryFrameCodecHandlesFragmentedAndCoalescedFrames() throws {
        let f1 = CameraBinaryFrame(
            flags: CameraBinaryFrame.flagCodecConfig,
            ptsUs: 0,
            payload: Data([0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1E])
        )
        let f2 = CameraBinaryFrame(
            flags: CameraBinaryFrame.flagKeyFrame,
            ptsUs: 33_333,
            payload: Data([0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x01, 0x02])
        )

        var combined = Data()
        combined.append(try CameraFrameCodec.encode(f1))
        combined.append(try CameraFrameCodec.encode(f2))

        var codec = CameraFrameCodec()
        var out: [CameraBinaryFrame] = []

        var offset = combined.startIndex
        while offset < combined.endIndex {
            let end = combined.index(offset, offsetBy: 5, limitedBy: combined.endIndex) ?? combined.endIndex
            out.append(contentsOf: try codec.appendAndExtract(Data(combined[offset..<end])))
            offset = end
        }

        XCTAssertEqual(out, [f1, f2])
        XCTAssertTrue(out[0].isCodecConfig)
        XCTAssertTrue(out[1].isKeyFrame)
        XCTAssertEqual(out[1].ptsUs, 33_333)
    }

    func testBinaryFrameCodecRejectsEmptyAndOversizedFrames() {
        XCTAssertThrowsError(try CameraFrameCodec.encode(CameraBinaryFrame(flags: 0, ptsUs: 0, payload: Data())))
        let huge = Data(repeating: 0xAB, count: CameraFrameCodec.maxPayloadBytes + 1)
        XCTAssertThrowsError(try CameraFrameCodec.encode(CameraBinaryFrame(flags: 0, ptsUs: 0, payload: huge)))
    }

    func testAnnexBParserExtracts4ByteAnd3ByteStartCodeNALUnits() {
        let annexB = Data([
            0x00, 0x00, 0x00, 0x01, 0x67, 0x64, 0x00, 0x1F, // SPS (type 7)
            0x00, 0x00, 0x01, 0x68, 0xEE, 0x3C,             // PPS (type 8)
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x99        // IDR (type 5)
        ])

        let units = H264AnnexBParser.extractNALUnits(from: annexB)
        XCTAssertEqual(units.count, 3)
        XCTAssertEqual(H264AnnexBParser.nalUnitType(of: units[0]), 7)
        XCTAssertEqual(H264AnnexBParser.nalUnitType(of: units[1]), 8)
        XCTAssertEqual(H264AnnexBParser.nalUnitType(of: units[2]), 5)
    }

    func testCameraControlMessagesRoundTrip() throws {
        let start = SessionMessage(
            type: .cameraStart,
            cameraLens: "back",
            videoWidth: 1280,
            videoHeight: 720,
            videoFPS: 30,
            videoBitRateBps: 4_000_000,
            torchEnabled: true
        )
        let encoded = try SessionFrameCodec.encodeMessage(start)
        var codec = SessionFrameCodec()
        let frames = try codec.appendAndExtractFrames(encoded)
        let decoded = try SessionFrameCodec.decodeMessage(from: frames[0])
        XCTAssertEqual(decoded, start)
    }
}
