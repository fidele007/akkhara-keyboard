import CryptoKit
import XCTest
@testable import AkkharaKeyboard

final class EncoderPackTests: XCTestCase {
    private func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    /// The format tools/khmer_asr/pack_encoder.py writes.
    private func pack(_ files: [(String, Data)]) -> Data {
        var body = Data("AKENC001".utf8) + le(UInt32(files.count))
        for (path, bytes) in files {
            let name = Data(path.utf8)
            body += le(UInt16(name.count)) + name + le(UInt64(bytes.count)) + bytes
        }
        return body + Data(SHA256.hash(data: body))
    }

    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    func testUnpacksTheFolderBesideTheModel() throws {
        let dir = temp(); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("pack.bin")
        let weights = Data((0..<20_000).map { UInt8($0 % 251) })
        try pack([("coremldata.bin", Data("a".utf8)), ("weights/weight.bin", weights)]).write(to: file)
        let target = dir.appendingPathComponent("m-encoder.mlmodelc")
        try EncoderPack.unpack(file, to: target)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("weights/weight.bin")), weights)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("coremldata.bin")), Data("a".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathExtension("partial").path))
    }

    func testACorruptPackLeavesNothingBehind() throws {
        let dir = temp(); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var bytes = pack([("weights/weight.bin", Data(repeating: 7, count: 5_000))])
        bytes[100] ^= 0xFF
        let file = dir.appendingPathComponent("pack.bin"); try bytes.write(to: file)
        let target = dir.appendingPathComponent("m-encoder.mlmodelc")
        XCTAssertThrowsError(try EncoderPack.unpack(file, to: target))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathExtension("partial").path))
    }

    func testAPathThatEscapesTheFolderIsRefused() throws {
        let dir = temp(); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("pack.bin")
        try pack([("../evil", Data("x".utf8))]).write(to: file)
        XCTAssertThrowsError(try EncoderPack.unpack(file, to: dir.appendingPathComponent("m-encoder.mlmodelc")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("evil").path))
    }

    /// whisper.cpp drops a -q5_0 style suffix from the model name, and only that.
    func testEncoderFolderNameFollowsWhisperCpp() {
        let docs = URL(fileURLWithPath: "/d")
        XCTAssertEqual(EncoderPack.directory(for: docs.appendingPathComponent("ggml-khmer-turbo-q5_0.bin")).lastPathComponent, "ggml-khmer-turbo-encoder.mlmodelc")
        XCTAssertEqual(EncoderPack.directory(for: docs.appendingPathComponent("ggml-khmer-turbo-q5_0-v1.bin")).lastPathComponent, "ggml-khmer-turbo-q5_0-v1-encoder.mlmodelc")
        XCTAssertEqual(EncoderPack.packName(forModel: "ggml-khmer-turbo-q5_0-v1.bin"), "ggml-khmer-turbo-q5_0-v1-encoder.pack.bin")
    }
}
