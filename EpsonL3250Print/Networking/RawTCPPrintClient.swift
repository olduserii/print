import Foundation
import Network
import os

private final class RawTCPStateBox: @unchecked Sendable {
    var connection: NWConnection?
    var isCancelled: Bool = false
}

/// Резервный и прямой транспорт печати ESC/P-R поверх Raw TCP (порт 9100) через Network.framework
actor RawTCPPrintClient {
    private nonisolated let stateLock = OSAllocatedUnfairLock(initialState: RawTCPStateBox())

    func sendRawStream(
        printerIP: String,
        port: UInt16 = 9100,
        payload: Data,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw PrinterNetworkError.invalidIPAddress
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = 12
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let connBox = SendableNWConnection(raw: NWConnection(host: NWEndpoint.Host(printerIP), port: nwPort, using: params))

        stateLock.withLock { box in
            box.isCancelled = false
            box.connection = connBox.raw
        }

        defer {
            connBox.raw.cancel()
            stateLock.withLock { box in
                if box.connection === connBox.raw {
                    box.connection = nil
                }
            }
        }

        try await connect(connBox: connBox, printerIP: printerIP)

        let totalBytes = Int64(payload.count)
        let chunkSize = 32_768
        var offset = 0

        while offset < payload.count {
            let cancelled = stateLock.withLock { $0.isCancelled }
            if cancelled || Task.isCancelled {
                throw PrinterNetworkError.cancelled
            }

            let end = min(offset + chunkSize, payload.count)
            let chunk = payload.subdata(in: offset..<end)
            let isFinal = (end == payload.count)

            try await sendChunk(connBox: connBox, chunk: chunk, isComplete: isFinal)
            offset = end
            onProgress(Int64(offset), totalBytes)
        }
    }

    nonisolated func cancelCurrentJob() {
        stateLock.withLock { box in
            box.isCancelled = true
            box.connection?.cancel()
            box.connection = nil
        }
    }

    private func connect(connBox: SendableNWConnection, printerIP: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let finished = OSAllocatedUnfairLock(initialState: false)
            let queue = DispatchQueue(label: "com.epsonpanel.rawtcp.connect", qos: .userInitiated)

            let resolve: @Sendable (Result<Void, Error>) -> Void = { result in
                let shouldResume = finished.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    continuation.resume(with: result)
                }
            }

            connBox.raw.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    resolve(.success(()))
                case .waiting(let err):
                    if case .posix(let code) = err, code == .ENETDOWN || code == .EHOSTUNREACH {
                        resolve(.failure(PrinterNetworkError.differentSubnetOrTimeout(printerIP)))
                    } else if case .posix(let code) = err, code == .EACCES || code == .EPERM {
                        resolve(.failure(PrinterNetworkError.localNetworkPermissionDenied))
                    }
                case .failed(let err):
                    if case .posix(let code) = err, code == .EACCES || code == .EPERM {
                        resolve(.failure(PrinterNetworkError.localNetworkPermissionDenied))
                    } else {
                        resolve(.failure(PrinterNetworkError.printerUnreachable(printerIP)))
                    }
                case .cancelled:
                    resolve(.failure(PrinterNetworkError.cancelled))
                default:
                    break
                }
            }

            connBox.raw.start(queue: queue)

            queue.asyncAfter(deadline: .now() + 12) {
                resolve(.failure(PrinterNetworkError.differentSubnetOrTimeout(printerIP)))
            }
        }
    }

    private func sendChunk(connBox: SendableNWConnection, chunk: Data, isComplete: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connBox.raw.send(
                content: chunk,
                contentContext: isComplete ? .finalMessage : .defaultMessage,
                isComplete: true,
                completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: PrinterNetworkError.tcpTransmissionFailed(error.localizedDescription))
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            )
        }
    }
}
