//
//  EncoderPack.swift
//  AkkharaKeyboard
//
//  Also how a Core ML model folder (OmniContext) is shipped: KhmerDictation unpacks "omni-khm-*.pack.bin" downloads.
//
//  The Core ML encoder (a .mlmodelc folder next to the model) runs dictation's heaviest
//  step on the Neural Engine, which iOS lets an app use in the background where it
//  refuses the GPU. The worker serves single .bin files, so the folder travels as one
//  pack: "AKENC001", a UInt32 file count, then per file a UInt16 path length, the path,
//  a UInt64 size and the bytes (all little-endian), and the SHA-256 of all of it.
//  tools/khmer_asr/pack_encoder.py in akkhara-asr writes it.
//

import CryptoKit
import Foundation

enum EncoderPack {
    /// whisper.cpp looks for "<model name minus a -q5_0 style suffix>-encoder.mlmodelc" next to the model.
    static func directory(for model: URL) -> URL {
        var name = model.deletingPathExtension().lastPathComponent
        if let dash = name.lastIndex(of: "-") {
            let tail = name[dash...]
            if tail.count == 5, tail.dropFirst().first == "q", tail[tail.index(dash, offsetBy: 3)] == "_" {
                name = String(name[..<dash])
            }
        }
        return model.deletingLastPathComponent().appendingPathComponent(name + "-encoder.mlmodelc")
    }

    static func isInstalled(for model: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory(for: model).appendingPathComponent("weights/weight.bin").path)
    }

    /// The pack's file name on the worker: "ggml-khmer-turbo-q5_0-v1.bin" → "ggml-khmer-turbo-q5_0-v1-encoder.pack.bin".
    static func packName(forModel name: String) -> String {
        (name.hasSuffix(".bin") ? String(name.dropLast(4)) : name) + "-encoder.pack.bin"
    }

    struct Corrupt: LocalizedError { var errorDescription: String? { SharedStore.localized("The download was corrupted; try again.") } }

    /// Unpacks `pack` into the folder `destination`, replacing it, only if the checksum matches.
    static func unpack(_ pack: URL, to destination: URL) throws {
        let fm = FileManager.default
        let handle = try FileHandle(forReadingFrom: pack)
        defer { try? handle.close() }
        let total = try handle.seekToEnd()
        guard total > 44 else { throw Corrupt() }
        try handle.seek(toOffset: 0)
        let bodyEnd = total - 32
        var position: UInt64 = 0
        var hasher = SHA256()

        func read(_ n: Int) throws -> Data {
            guard n >= 0, position + UInt64(n) <= bodyEnd, let data = try handle.read(upToCount: n), data.count == n else { throw Corrupt() }
            position += UInt64(n)
            hasher.update(data: data)
            return data
        }
        func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            try read(MemoryLayout<T>.size).withUnsafeBytes { $0.loadUnaligned(as: T.self) }.littleEndian
        }

        guard try read(8) == Data("AKENC001".utf8) else { throw Corrupt() }
        let count = try number(UInt32.self)
        let staging = destination.appendingPathExtension("partial")
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for _ in 0..<count {
                let pathLength = Int(try number(UInt16.self))
                guard let path = String(data: try read(pathLength), encoding: .utf8),
                      !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { throw Corrupt() }
                var remaining = try number(UInt64.self)
                let file = staging.appendingPathComponent(path)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                fm.createFile(atPath: file.path, contents: nil)
                let out = try FileHandle(forWritingTo: file)
                defer { try? out.close() }
                while remaining > 0 {
                    let chunk = try read(Int(min(remaining, 8 << 20)))
                    try out.write(contentsOf: chunk)
                    remaining -= UInt64(chunk.count)
                }
            }
            guard position == bodyEnd, let trailer = try handle.read(upToCount: 32), trailer.count == 32,
                  Data(hasher.finalize()) == trailer else { throw Corrupt() }
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: staging, to: destination)
        var url = destination; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
