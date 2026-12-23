import Foundation
import CryptoKit
import os

/// A URLSession async download has the same lifetime as the requesting task.
/// Progress never owns the model manager and the content stays on disk.
enum WhisperModelDownload {

    /// Both files are fixed to the benchmark revision. We verify a complete
    /// archive before extracting it, and publish the .bin only at the end.
    struct Manifest: Decodable, Sendable {
        let revision: String
        let files: [String: String]

        static let bundled: Manifest? = {
            guard let url = Bundle.main.url(forResource: "WhisperDownloads", withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Manifest.self, from: data)
        }()

        func url(for name: String) throws -> URL {
            guard revision.count == 40, revision.allSatisfy(\.isHexDigit),
                  let hash = files[name], hash.count == 64, hash.allSatisfy(\.isHexDigit),
                  !name.contains("/"), name.hasPrefix("ggml-"),
                  let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(revision)/\(name)") else {
                throw URLError(.badURL)
            }
            return url
        }
    }

    static func check(_ file: URL, checksum: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            sha.update(data: chunk)
        }
        let actual = sha.finalize().map { String(format: "%02x", $0) }.joined()
        guard checksum == actual else { throw URLError(.cannotDecodeContentData) }
    }

    static func install(name: String, directory: URL, withEncoder: Bool,
                        download: @Sendable (String, URL) async throws -> Void,
                        unpack: @Sendable (URL, URL) throws -> Void) async throws -> URL? {
        let fm = FileManager.default
        let mainName = name + ".bin"
        let destination = directory.appendingPathComponent(mainName)
        // Download is for a new model only. Preserve prior or imported files.
        guard !fm.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        let staging = directory.appendingPathComponent(".whisper-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let weights = staging.appendingPathComponent(mainName)
        try await download(mainName, weights)
        try Task.checkCancellation()
        var installedEncoder: URL?
        if withEncoder {
            let encoderName = name + "-encoder.mlmodelc"
            let archive = staging.appendingPathComponent(encoderName + ".zip")
            try await download(archive.lastPathComponent, archive)
            try Task.checkCancellation()
            try unpack(archive, staging)
            try Task.checkCancellation()
            let extracted = staging.appendingPathComponent(encoderName)
            let properties = try extracted.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard properties.isDirectory == true, properties.isSymbolicLink != true,
                  !(try fm.contentsOfDirectory(atPath: extracted.path)).isEmpty else {
                throw URLError(.cannotDecodeContentData)
            }
            let encoder = directory.appendingPathComponent(encoderName)
            if fm.fileExists(atPath: encoder.path) {
                _ = try fm.replaceItemAt(encoder, withItemAt: extracted)
            } else {
                try fm.moveItem(at: extracted, to: encoder)
            }
            installedEncoder = encoder
        }
        try fm.moveItem(at: weights, to: destination)
        return installedEncoder
    }

    private final class Observer: NSObject, URLSessionTaskDelegate {
        let update: @Sendable (Double) -> Void
        let lastPercent = OSAllocatedUnfairLock(initialState: 0)

        init(update: @escaping @Sendable (Double) -> Void) {
            self.update = update
        }

        private let observation = OSAllocatedUnfairLock(initialState: NSKeyValueObservation?.none)

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let token = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                guard let self else { return }
                let value = progress.fractionCompleted
                guard value.isFinite, value > 0 else { return }
                let percent = min(99, Int(min(1, value) * 100))
                let advanced = lastPercent.withLock { previous in
                    guard percent > previous else { return false }
                    previous = percent
                    return true
                }
                if advanced { update(Double(percent) / 100) }
            }
            observation.withLock { $0 = token }
        }

        func finish() {
            observation.withLock {
                $0?.invalidate()
                $0 = nil
            }
        }
    }

    static func fetch(_ source: URL, to destination: URL, checksum: String,
                      report: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let observer = Observer(update: report)
        let session = URLSession(configuration: .ephemeral, delegate: observer, delegateQueue: nil)
        defer {
            observer.finish()
            session.finishTasksAndInvalidate()
        }
        let (file, response) = try await session.download(from: source)
        let files = FileManager.default
        defer { try? files.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.lowercased() != "text/html",
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw URLError(.badServerResponse)
        }
        try check(file, checksum: checksum)
        // The staging file is on the destination volume. Only a complete
        // transfer replaces an existing model, even when a retry is cancelled.
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".download-" + UUID().uuidString)
        try files.moveItem(at: file, to: staged)
        defer { try? files.removeItem(at: staged) }
        try Task.checkCancellation()
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staged)
        } else {
            try files.moveItem(at: staged, to: destination)
        }
        report(1)
    }
}
