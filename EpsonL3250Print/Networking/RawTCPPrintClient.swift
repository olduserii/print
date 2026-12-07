import Foundation
import Network
import os

/// Резервный и прямой транспорт печати ESC/P-R поверх Raw TCP (порт 9100) через Network.framework
actor RawTCPPrintClient {
    private var activeConnection: NWConnection?
    private var isCancelled = false

    func sendRawStream(
        printerIP: String,
        port: UInt16 = 9100,
        payload: Data,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw PrinterNetworkError.invalidIPAddress
        }
        isCancelled = false

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = 12
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let connection = NWConnection(host: NWEndpoint.Host(printerIP), port: nwPort, using: params)
        activeConnection = connection

        defer {
            connection.cancel()
            if activeConnection === connection {
                activeConnection = nil
            }
        }

        try await connect(connection: connection, printerIP: printerIP)

        let totalBytes = Int64(payload.count)
        let chunkSize = 32_768
        var offset = 0

        while offset < payload.count {
            if isCancelled || Task.isCancelled {
                throw PrinterNetworkError.cancelled
            }

            let end = min(offset + chunkSize, payload.count)
            let chunk = payload.subdata(in: offset..<end)
            let isFinal = (end == payload.count)

            try await sendChunk(connection: connection, chunk: chunk, isComplete: isFinal)
            offset = end
            onProgress(Int64(offset), totalBytes)
        }
    }

    func cancelCurrentJob() {
        isCancelled = true
        activeConnection?.cancel()
        activeConnection = nil
    }

    private func connect(connection: NWConnection, printerIP: String) async throws {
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

            connection.stateUpdateHandler = { state in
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

            connection.start(queue: queue)

            queue.asyncAfter(deadline: .now() + 12) {
                resolve(.failure(PrinterNetworkError.differentSubnetOrTimeout(printerIP)))
            }
        }
    }

    private func sendChunk(connection: NWConnection, chunk: Data, isComplete: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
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
