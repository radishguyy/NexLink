import CryptoKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Manages bidirectional encrypted file transfers over active `TLSSessionTransport` connections.
/// Streams 64 KiB chunks with incremental SHA-256 verification and atomic `.part` destination writes.
@Observable
@MainActor
public final class FileTransferManager {
    nonisolated public static let chunkSizeBytes = 65_536
    nonisolated public static let maxFileSizeBytes: Int64 = 2 * 1024 * 1024 * 1024 // 2 GiB

    public private(set) var transfers: [FileTransferItem] = []
    public let downloadsDirectory: URL

    private struct OutgoingWaiters {
        var acceptContinuation: CheckedContinuation<Bool, Error>?
        var ackContinuation: CheckedContinuation<Bool, Error>?
        var cancelled: Bool = false
    }

    private struct IncomingContext {
        let transferId: String
        let peerDeviceId: String
        let sanitizedName: String
        let expectedSize: Int64
        let offeredSha256: String
        let tempURL: URL
        let handle: FileHandle
        var hasher: SHA256
        var bytesWritten: Int64
        var lastProgressUpdate: Date
    }

    private var activeTransports: [String: (name: String, transport: TLSSessionTransport)] = [:]
    private var outgoingWaiters: [String: OutgoingWaiters] = [:]
    private var outgoingTasks: [String: Task<Void, Never>] = [:]
    private var incomingContexts: [String: IncomingContext] = [:]

    public init(downloadsDirectory: URL? = nil) {
        if let downloadsDirectory {
            self.downloadsDirectory = downloadsDirectory
        } else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.downloadsDirectory = downloads.appendingPathComponent("NexLink", isDirectory: true)
        }
    }

    public func registerSession(peerDeviceId: String, peerDeviceName: String, transport: TLSSessionTransport) {
        activeTransports[peerDeviceId] = (peerDeviceName, transport)
        transport.onMessageReceived = { [weak self] message in
            Task { @MainActor [weak self] in
                self?.handleIncomingMessage(message, fromPeerId: peerDeviceId, peerName: peerDeviceName)
            }
        }
    }

    public func unregisterSession(peerDeviceId: String) {
        activeTransports.removeValue(forKey: peerDeviceId)

        // Fail any active outgoing transfers for this peer.
        for item in transfers where item.peerDeviceId == peerDeviceId && item.state.isActive {
            if item.direction == .outgoing {
                failOutgoingWaiters(transferId: item.id, error: FileTransferError.noActiveSession)
                outgoingTasks[item.id]?.cancel()
                outgoingTasks.removeValue(forKey: item.id)
                updateTransfer(id: item.id) { $0.state = .failed("Session disconnected.") }
            } else {
                cleanupIncoming(transferId: item.id, newState: .failed("Session disconnected."))
            }
        }
    }

    /// Streams a local file to a connected peer over TLS 1.3 and waits for SHA-256 verification ack.
    public func sendFile(at fileURL: URL, toPeerId peerDeviceId: String) {
        guard let session = activeTransports[peerDeviceId] else { return }

        let transferId = UUID().uuidString.lowercased()
        let rawName = fileURL.lastPathComponent
        let sanitizedName = FileNameSanitizer.sanitize(rawName)

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performSend(
                transferId: transferId,
                fileURL: fileURL,
                sanitizedName: sanitizedName,
                peerDeviceId: peerDeviceId,
                peerDeviceName: session.name,
                transport: session.transport
            )
        }
        outgoingTasks[transferId] = task
    }

    /// One-shot CLI helper that sends a file over an already-authenticated `TLSSessionTransport` and throws on failure.
    public func sendFileSync(
        at fileURL: URL,
        peerDeviceId: String,
        peerDeviceName: String,
        transport: TLSSessionTransport,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async throws -> FileTransferItem {
        registerSession(peerDeviceId: peerDeviceId, peerDeviceName: peerDeviceName, transport: transport)
        let transferId = UUID().uuidString.lowercased()
        let sanitizedName = FileNameSanitizer.sanitize(fileURL.lastPathComponent)

        await performSend(
            transferId: transferId,
            fileURL: fileURL,
            sanitizedName: sanitizedName,
            peerDeviceId: peerDeviceId,
            peerDeviceName: peerDeviceName,
            transport: transport,
            onProgress: onProgress
        )

        guard let item = transfers.first(where: { $0.id == transferId }) else {
            throw FileTransferError.ioFailure("Transfer record missing.")
        }
        switch item.state {
        case .completed:
            return item
        case .cancelled:
            throw FileTransferError.cancelled
        case .failed(let reason):
            throw FileTransferError.ioFailure(reason)
        default:
            throw FileTransferError.ioFailure("Unexpected transfer end state.")
        }
    }

    public func cancel(transferId: String) {
        guard let item = transfers.first(where: { $0.id == transferId }), item.state.isActive else { return }

        if let session = activeTransports[item.peerDeviceId] {
            Task {
                try? await session.transport.sendMessage(
                    SessionMessage(
                        type: .fileCancel,
                        errorMessage: "Cancelled by user on Mac.",
                        transferId: transferId
                    )
                )
            }
        }

        if item.direction == .outgoing {
            outgoingWaiters[transferId]?.cancelled = true
            failOutgoingWaiters(transferId: transferId, error: FileTransferError.cancelled)
            outgoingTasks[transferId]?.cancel()
            outgoingTasks.removeValue(forKey: transferId)
            updateTransfer(id: transferId) { $0.state = .cancelled }
        } else {
            cleanupIncoming(transferId: transferId, newState: .cancelled)
        }
    }

    public func clearCompleted() {
        transfers.removeAll { !$0.state.isActive }
    }

    // MARK: - Outgoing Streaming

    private func performSend(
        transferId: String,
        fileURL: URL,
        sanitizedName: String,
        peerDeviceId: String,
        peerDeviceName: String,
        transport: TLSSessionTransport,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async {
        defer {
            outgoingTasks.removeValue(forKey: transferId)
            outgoingWaiters.removeValue(forKey: transferId)
        }

        let accessing = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessing { fileURL.stopAccessingSecurityScopedResource() }
        }

        // Validate file metadata.
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir) else {
            insertFailedItem(id: transferId, peerId: peerDeviceId, peerName: peerDeviceName, fileName: sanitizedName, direction: .outgoing, error: FileTransferError.fileNotFound(fileURL.path).localizedDescription)
            return
        }
        guard !isDir.boolValue else {
            insertFailedItem(id: transferId, peerId: peerDeviceId, peerName: peerDeviceName, fileName: sanitizedName, direction: .outgoing, error: FileTransferError.directoryNotSupported.localizedDescription)
            return
        }

        let sizeBytes: Int64
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            sizeBytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        } catch {
            insertFailedItem(id: transferId, peerId: peerDeviceId, peerName: peerDeviceName, fileName: sanitizedName, direction: .outgoing, error: error.localizedDescription)
            return
        }

        guard sizeBytes <= Self.maxFileSizeBytes else {
            insertFailedItem(id: transferId, peerId: peerDeviceId, peerName: peerDeviceName, fileName: sanitizedName, direction: .outgoing, error: FileTransferError.fileTooLarge(sizeBytes).localizedDescription)
            return
        }

        let item = FileTransferItem(
            id: transferId,
            peerDeviceId: peerDeviceId,
            peerDeviceName: peerDeviceName,
            fileName: sanitizedName,
            sizeBytes: sizeBytes,
            direction: .outgoing,
            state: .offering,
            localURL: fileURL
        )
        transfers.insert(item, at: 0)
        outgoingWaiters[transferId] = OutgoingWaiters()

        do {
            // Stream-compute SHA-256 on background task so UI never blocks.
            let sha256Hex = try await Self.computeFileSHA256(url: fileURL)
            try Task.checkCancellation()
            updateTransfer(id: transferId) { $0.sha256Hex = sha256Hex }

            let mime = Self.mimeType(for: fileURL)
            try await transport.sendMessage(
                SessionMessage(
                    type: .fileOffer,
                    transferId: transferId,
                    fileName: sanitizedName,
                    mimeType: mime,
                    sizeBytes: sizeBytes,
                    sha256Hex: sha256Hex
                )
            )

            // Wait for peer file.accept.
            let accepted = try await waitForAccept(transferId: transferId, timeoutSeconds: 30)
            guard accepted else {
                throw FileTransferError.rejected("Peer declined transfer.")
            }

            updateTransfer(id: transferId) { $0.state = .transferring }

            // Stream file chunks in 64 KiB slices.
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }

            var offset: Int64 = 0
            let transferStart = Date()
            var lastUIUpdate = Date.distantPast

            while true {
                try Task.checkCancellation()
                if outgoingWaiters[transferId]?.cancelled == true {
                    throw FileTransferError.cancelled
                }

                let chunk = try handle.read(upToCount: Self.chunkSizeBytes) ?? Data()
                if chunk.isEmpty { break }

                try await transport.sendMessage(
                    SessionMessage(
                        type: .fileChunk,
                        transferId: transferId,
                        offset: offset,
                        chunkBase64: chunk.base64EncodedString()
                    )
                )

                offset += Int64(chunk.count)
                onProgress?(offset, sizeBytes)

                let now = Date()
                if now.timeIntervalSince(lastUIUpdate) >= 0.1 || offset >= sizeBytes {
                    lastUIUpdate = now
                    let elapsed = max(0.05, now.timeIntervalSince(transferStart))
                    let speed = Double(offset) / elapsed
                    updateTransfer(id: transferId) {
                        $0.bytesTransferred = offset
                        $0.bytesPerSecond = speed
                    }
                }
            }

            updateTransfer(id: transferId) {
                $0.bytesTransferred = sizeBytes
                $0.state = .verifying
            }

            try await transport.sendMessage(
                SessionMessage(
                    type: .fileComplete,
                    transferId: transferId,
                    sha256Hex: sha256Hex
                )
            )

            let verified = try await waitForAck(transferId: transferId, timeoutSeconds: 30)
            guard verified else {
                throw FileTransferError.integrityMismatch
            }

            updateTransfer(id: transferId) {
                $0.state = .completed
                $0.completedAt = Date()
            }
        } catch is CancellationError {
            updateTransfer(id: transferId) { $0.state = .cancelled }
        } catch let error as FileTransferError where error == .cancelled {
            updateTransfer(id: transferId) { $0.state = .cancelled }
        } catch {
            updateTransfer(id: transferId) { $0.state = .failed(error.localizedDescription) }
        }
    }

    // MARK: - Incoming Message Dispatch

    public func handleSessionMessage(_ message: SessionMessage, fromPeerId peerId: String, peerName: String) {
        handleIncomingMessage(message, fromPeerId: peerId, peerName: peerName)
    }

    private func handleIncomingMessage(_ message: SessionMessage, fromPeerId peerId: String, peerName: String) {
        guard let transferId = message.transferId, !transferId.isEmpty else { return }

        switch message.type {
        case .fileAccept:
            if let cont = outgoingWaiters[transferId]?.acceptContinuation {
                outgoingWaiters[transferId]?.acceptContinuation = nil
                cont.resume(returning: true)
            }

        case .fileReject:
            let reason = message.errorMessage ?? "Rejected by peer."
            if let cont = outgoingWaiters[transferId]?.acceptContinuation {
                outgoingWaiters[transferId]?.acceptContinuation = nil
                cont.resume(throwing: FileTransferError.rejected(reason))
            }

        case .fileAck:
            let verified = message.verified ?? false
            if let cont = outgoingWaiters[transferId]?.ackContinuation {
                outgoingWaiters[transferId]?.ackContinuation = nil
                if verified {
                    cont.resume(returning: true)
                } else {
                    cont.resume(throwing: FileTransferError.ioFailure(message.errorMessage ?? "Peer SHA-256 verification failed."))
                }
            }

        case .fileCancel:
            if outgoingWaiters[transferId] != nil {
                outgoingWaiters[transferId]?.cancelled = true
                failOutgoingWaiters(transferId: transferId, error: FileTransferError.cancelled)
                outgoingTasks[transferId]?.cancel()
                updateTransfer(id: transferId) { $0.state = .cancelled }
            } else if incomingContexts[transferId] != nil {
                cleanupIncoming(transferId: transferId, newState: .cancelled)
            }

        case .fileOffer:
            handleIncomingOffer(message, transferId: transferId, peerId: peerId, peerName: peerName)

        case .fileChunk:
            handleIncomingChunk(message, transferId: transferId)

        case .fileComplete:
            handleIncomingComplete(message, transferId: transferId)

        default:
            break
        }
    }

    private func handleIncomingOffer(_ message: SessionMessage, transferId: String, peerId: String, peerName: String) {
        guard let session = activeTransports[peerId] else { return }

        let sanitizedName = FileNameSanitizer.sanitize(message.fileName ?? "nexlink-file")
        let sizeBytes = message.sizeBytes ?? 0
        let offeredSha256 = (message.sha256Hex ?? "").lowercased()

        guard sizeBytes >= 0, sizeBytes <= Self.maxFileSizeBytes else {
            Task {
                try? await session.transport.sendMessage(
                    SessionMessage(
                        type: .fileReject,
                        errorMessage: FileTransferError.fileTooLarge(sizeBytes).localizedDescription,
                        transferId: transferId
                    )
                )
            }
            return
        }

        do {
            try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
            let tempURL = downloadsDirectory.appendingPathComponent(".\(sanitizedName).\(transferId.prefix(8)).nexlink.part")
            FileManager.default.createFile(atPath: tempURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tempURL)

            incomingContexts[transferId] = IncomingContext(
                transferId: transferId,
                peerDeviceId: peerId,
                sanitizedName: sanitizedName,
                expectedSize: sizeBytes,
                offeredSha256: offeredSha256,
                tempURL: tempURL,
                handle: handle,
                hasher: SHA256(),
                bytesWritten: 0,
                lastProgressUpdate: .distantPast
            )

            let item = FileTransferItem(
                id: transferId,
                peerDeviceId: peerId,
                peerDeviceName: peerName,
                fileName: sanitizedName,
                sizeBytes: sizeBytes,
                direction: .incoming,
                state: .transferring,
                sha256Hex: offeredSha256.isEmpty ? nil : offeredSha256
            )
            transfers.insert(item, at: 0)

            Task {
                try? await session.transport.sendMessage(
                    SessionMessage(type: .fileAccept, transferId: transferId)
                )
            }
        } catch {
            insertFailedItem(id: transferId, peerId: peerId, peerName: peerName, fileName: sanitizedName, direction: .incoming, error: error.localizedDescription)
            Task {
                try? await session.transport.sendMessage(
                    SessionMessage(type: .fileReject, errorMessage: error.localizedDescription, transferId: transferId)
                )
            }
        }
    }

    private func handleIncomingChunk(_ message: SessionMessage, transferId: String) {
        guard var ctx = incomingContexts[transferId] else { return }
        guard let base64 = message.chunkBase64, let data = Data(base64Encoded: base64) else {
            cleanupIncoming(transferId: transferId, newState: .failed("Malformed base64 chunk."))
            return
        }

        let offset = message.offset ?? ctx.bytesWritten
        guard offset == ctx.bytesWritten else {
            cleanupIncoming(transferId: transferId, newState: .failed(FileTransferError.offsetMismatch(expected: ctx.bytesWritten, actual: offset).localizedDescription))
            return
        }

        do {
            try ctx.handle.write(contentsOf: data)
            ctx.hasher.update(data: data)
            ctx.bytesWritten += Int64(data.count)

            let now = Date()
            if now.timeIntervalSince(ctx.lastProgressUpdate) >= 0.1 || ctx.bytesWritten >= ctx.expectedSize {
                ctx.lastProgressUpdate = now
                if let item = transfers.first(where: { $0.id == transferId }) {
                    let elapsed = max(0.05, now.timeIntervalSince(item.startedAt))
                    let speed = Double(ctx.bytesWritten) / elapsed
                    updateTransfer(id: transferId) {
                        $0.bytesTransferred = ctx.bytesWritten
                        $0.bytesPerSecond = speed
                    }
                }
            }
            incomingContexts[transferId] = ctx
        } catch {
            cleanupIncoming(transferId: transferId, newState: .failed(error.localizedDescription))
        }
    }

    private func handleIncomingComplete(_ message: SessionMessage, transferId: String) {
        guard let ctx = incomingContexts.removeValue(forKey: transferId) else { return }
        let peerId = ctx.peerDeviceId

        try? ctx.handle.close()

        let digestHex = ctx.hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let expectedHex = (message.sha256Hex ?? ctx.offeredSha256).lowercased()

        let hashMatches = expectedHex.isEmpty || (digestHex == expectedHex)
        let sizeMatches = ctx.expectedSize == 0 || (ctx.bytesWritten == ctx.expectedSize)

        guard hashMatches && sizeMatches else {
            try? FileManager.default.removeItem(at: ctx.tempURL)
            updateTransfer(id: transferId) { $0.state = .failed(FileTransferError.integrityMismatch.localizedDescription) }
            if let session = activeTransports[peerId] {
                Task {
                    try? await session.transport.sendMessage(
                        SessionMessage(
                            type: .fileAck,
                            errorMessage: FileTransferError.integrityMismatch.localizedDescription,
                            transferId: transferId,
                            verified: false
                        )
                    )
                }
            }
            return
        }

        do {
            let finalURL = Self.uniqueDestinationURL(in: downloadsDirectory, preferredFileName: ctx.sanitizedName)
            try FileManager.default.moveItem(at: ctx.tempURL, to: finalURL)
            updateTransfer(id: transferId) {
                $0.bytesTransferred = ctx.bytesWritten
                $0.localURL = finalURL
                $0.sha256Hex = digestHex
                $0.state = .completed
                $0.completedAt = Date()
            }
            if let session = activeTransports[peerId] {
                Task {
                    try? await session.transport.sendMessage(
                        SessionMessage(
                            type: .fileAck,
                            transferId: transferId,
                            sha256Hex: digestHex,
                            verified: true
                        )
                    )
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: ctx.tempURL)
            updateTransfer(id: transferId) { $0.state = .failed(error.localizedDescription) }
            if let session = activeTransports[peerId] {
                Task {
                    try? await session.transport.sendMessage(
                        SessionMessage(
                            type: .fileAck,
                            errorMessage: error.localizedDescription,
                            transferId: transferId,
                            verified: false
                        )
                    )
                }
            }
        }
    }

    private func cleanupIncoming(transferId: String, newState: TransferState) {
        if let ctx = incomingContexts.removeValue(forKey: transferId) {
            try? ctx.handle.close()
            try? FileManager.default.removeItem(at: ctx.tempURL)
        }
        updateTransfer(id: transferId) { $0.state = newState }
    }

    // MARK: - Helpers

    private func waitForAccept(transferId: String, timeoutSeconds: TimeInterval) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            outgoingWaiters[transferId]?.acceptContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard let self, let cont = self.outgoingWaiters[transferId]?.acceptContinuation else { return }
                self.outgoingWaiters[transferId]?.acceptContinuation = nil
                cont.resume(throwing: FileTransferError.timeout)
            }
        }
    }

    private func waitForAck(transferId: String, timeoutSeconds: TimeInterval) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            outgoingWaiters[transferId]?.ackContinuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard let self, let cont = self.outgoingWaiters[transferId]?.ackContinuation else { return }
                self.outgoingWaiters[transferId]?.ackContinuation = nil
                cont.resume(throwing: FileTransferError.timeout)
            }
        }
    }

    private func failOutgoingWaiters(transferId: String, error: Error) {
        if let cont = outgoingWaiters[transferId]?.acceptContinuation {
            outgoingWaiters[transferId]?.acceptContinuation = nil
            cont.resume(throwing: error)
        }
        if let cont = outgoingWaiters[transferId]?.ackContinuation {
            outgoingWaiters[transferId]?.ackContinuation = nil
            cont.resume(throwing: error)
        }
    }

    private func updateTransfer(id: String, mutate: (inout FileTransferItem) -> Void) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        var copy = transfers[index]
        mutate(&copy)
        transfers[index] = copy
    }

    private func insertFailedItem(id: String, peerId: String, peerName: String, fileName: String, direction: TransferDirection, error: String) {
        transfers.insert(
            FileTransferItem(
                id: id,
                peerDeviceId: peerId,
                peerDeviceName: peerName,
                fileName: fileName,
                sizeBytes: 0,
                direction: direction,
                state: .failed(error)
            ),
            at: 0
        )
    }

    nonisolated public static func uniqueDestinationURL(in directory: URL, preferredFileName: String) -> URL {
        let base = directory.appendingPathComponent(preferredFileName)
        guard FileManager.default.fileExists(atPath: base.path) else {
            return base
        }
        let stem = (preferredFileName as NSString).deletingPathExtension
        let ext = (preferredFileName as NSString).pathExtension
        for counter in 2...9999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName)
            if !FileManager.default.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
        }
        let fallbackName = ext.isEmpty ? "\(stem)-\(UUID().uuidString.prefix(6))" : "\(stem)-\(UUID().uuidString.prefix(6)).\(ext)"
        return directory.appendingPathComponent(fallbackName)
    }

    nonisolated public static func computeFileSHA256(url: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            while true {
                let chunk = try handle.read(upToCount: chunkSizeBytes) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    private static func mimeType(for url: URL) -> String {
        if let utType = UTType(filenameExtension: url.pathExtension),
           let mime = utType.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }
}
