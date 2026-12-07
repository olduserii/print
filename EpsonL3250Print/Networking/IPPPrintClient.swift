import Foundation
import os

private final class UploadTaskBox: @unchecked Sendable {
    var task: URLSessionUploadTask?
}

/// Реализация клиента IPP/1.1 (RFC 8010/8011) поверх HTTP POST на порт 631 (`/ipp/print`)
actor IPPPrintClient {
    private var requestCounter: UInt32 = 1
    private nonisolated let activeTaskLock = OSAllocatedUnfairLock(initialState: UploadTaskBox())

    private func nextRequestID() -> UInt32 {
        defer { requestCounter &+= 1 }
        return requestCounter
    }

    func sendPrintJob(
        printerIP: String,
        port: UInt16 = 631,
        jobName: String,
        copies: Int,
        payload: Data,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        guard let url = URL(string: "http://\(printerIP):\(port)/ipp/print") else {
            throw PrinterNetworkError.invalidIPAddress
        }

        let requestID = nextRequestID()
        let printerURI = "ipp://\(printerIP):\(port)/ipp/print"
        let ippHeader = encodePrintJobHeader(
            requestID: requestID,
            printerURI: printerURI,
            jobName: jobName,
            copies: copies
        )

        var body = Data(capacity: ippHeader.count + payload.count)
        body.append(ippHeader)
        body.append(payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        request.setValue("EpsonL3250Print/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")

        let delegate = IPPUploadProgressDelegate(
            totalExpectedBytes: Int64(body.count),
            onProgress: onProgress
        )

        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer {
            session.finishTasksAndInvalidate()
        }

        let (responseData, httpResponse) = try await performUpload(
            session: session,
            request: request,
            bodyData: body,
            printerIP: printerIP
        )

        guard (200...299).contains(httpResponse.statusCode) else {
            throw PrinterNetworkError.ippProtocolError(
                code: UInt16(httpResponse.statusCode),
                message: "HTTP \(httpResponse.statusCode) от принтера \(printerIP)"
            )
        }

        if responseData.count >= 4 {
            let statusCode = (UInt16(responseData[2]) << 8) | UInt16(responseData[3])
            if statusCode > 0x00FF {
                throw PrinterNetworkError.ippProtocolError(
                    code: statusCode,
                    message: Self.describeIPPStatus(statusCode)
                )
            }
        }
    }

    func queryPrinterStatus(
        printerIP: String,
        port: UInt16 = 631
    ) async -> (status: PrinterStatusKind, model: String?)? {
        guard let url = URL(string: "http://\(printerIP):\(port)/ipp/print") else { return nil }

        let reqID = nextRequestID()
        let printerURI = "ipp://\(printerIP):\(port)/ipp/print"
        let body = encodeGetPrinterAttributesHeader(requestID: reqID, printerURI: printerURI)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 3.0
        request.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.0
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), data.count >= 8 else {
                return nil
            }
            return parsePrinterAttributesResponse(data)
        } catch {
            return nil
        }
    }

    nonisolated func cancelCurrentJob() {
        activeTaskLock.withLock { box in
            box.task?.cancel()
            box.task = nil
        }
    }

    // MARK: - Upload execution

    private func performUpload(
        session: URLSession,
        request: URLRequest,
        bodyData: Data,
        printerIP: String
    ) async throws -> (Data, HTTPURLResponse) {
        let taskLock = activeTaskLock
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let finished = OSAllocatedUnfairLock(initialState: false)
                let task = session.uploadTask(with: request, from: bodyData) { data, response, error in
                    taskLock.withLock { $0.task = nil }
                    let shouldResume = finished.withLock { done -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    guard shouldResume else { return }

                    if let error {
                        continuation.resume(throwing: Self.mapNetworkError(error, printerIP: printerIP))
                        return
                    }
                    guard let httpResponse = response as? HTTPURLResponse else {
                        continuation.resume(throwing: PrinterNetworkError.printerUnreachable(printerIP))
                        return
                    }
                    continuation.resume(returning: (data ?? Data(), httpResponse))
                }
                taskLock.withLock { $0.task = task }
                task.resume()
            }
        } onCancel: {
            taskLock.withLock { box in
                box.task?.cancel()
                box.task = nil
            }
        }
    }

    // MARK: - RFC 8010 IPP Binary Encoding

    private func encodePrintJobHeader(
        requestID: UInt32,
        printerURI: String,
        jobName: String,
        copies: Int
    ) -> Data {
        var data = Data()
        data.append(contentsOf: [0x01, 0x01])
        data.append(contentsOf: [0x00, 0x02])
        appendBE(requestID, to: &data)

        data.append(0x01)
        appendStringAttr(tag: 0x47, name: "attributes-charset", value: "utf-8", to: &data)
        appendStringAttr(tag: 0x48, name: "attributes-natural-language", value: "en-us", to: &data)
        appendStringAttr(tag: 0x45, name: "printer-uri", value: printerURI, to: &data)
        appendStringAttr(tag: 0x42, name: "requesting-user-name", value: "iPhone", to: &data)
        appendStringAttr(tag: 0x42, name: "job-name", value: String(jobName.prefix(64)), to: &data)
        appendStringAttr(tag: 0x49, name: "document-format", value: "application/octet-stream", to: &data)

        data.append(0x02)
        appendIntAttr(tag: 0x21, name: "copies", value: Int32(max(1, min(99, copies))), to: &data)

        data.append(0x03)
        return data
    }

    private func encodeGetPrinterAttributesHeader(requestID: UInt32, printerURI: String) -> Data {
        var data = Data()
        data.append(contentsOf: [0x01, 0x01])
        data.append(contentsOf: [0x00, 0x0B])
        appendBE(requestID, to: &data)

        data.append(0x01)
        appendStringAttr(tag: 0x47, name: "attributes-charset", value: "utf-8", to: &data)
        appendStringAttr(tag: 0x48, name: "attributes-natural-language", value: "en-us", to: &data)
        appendStringAttr(tag: 0x45, name: "printer-uri", value: printerURI, to: &data)
        appendStringAttr(tag: 0x44, name: "requested-attributes", value: "printer-state", to: &data)
        appendStringAttr(tag: 0x44, name: "", value: "printer-make-and-model", to: &data)
        appendStringAttr(tag: 0x44, name: "", value: "printer-name", to: &data)
        data.append(0x03)
        return data
    }

    private func appendStringAttr(tag: UInt8, name: String, value: String, to data: inout Data) {
        let nameBytes = Data(name.utf8)
        let valueBytes = Data(value.utf8)
        data.append(tag)
        appendBE(UInt16(nameBytes.count), to: &data)
        data.append(nameBytes)
        appendBE(UInt16(valueBytes.count), to: &data)
        data.append(valueBytes)
    }

    private func appendIntAttr(tag: UInt8, name: String, value: Int32, to data: inout Data) {
        let nameBytes = Data(name.utf8)
        data.append(tag)
        appendBE(UInt16(nameBytes.count), to: &data)
        data.append(nameBytes)
        appendBE(UInt16(4), to: &data)
        appendBE(value, to: &data)
    }

    private func appendBE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private func parsePrinterAttributesResponse(_ data: Data) -> (status: PrinterStatusKind, model: String?) {
        var index = 8
        var status: PrinterStatusKind = .ready
        var model: String?

        while index < data.count {
            let tag = data[index]
            index += 1
            if tag == 0x03 { break }
            if tag <= 0x0F { continue }

            guard index + 2 <= data.count else { break }
            let nameLen = Int((UInt16(data[index]) << 8) | UInt16(data[index + 1]))
            index += 2
            guard index + nameLen <= data.count else { break }
            let name = String(data: data[index..<(index + nameLen)], encoding: .utf8) ?? ""
            index += nameLen

            guard index + 2 <= data.count else { break }
            let valLen = Int((UInt16(data[index]) << 8) | UInt16(data[index + 1]))
            index += 2
            guard index + valLen <= data.count else { break }
            let valSlice = data[index..<(index + valLen)]
            index += valLen

            if name == "printer-state", valLen == 4 {
                let rawState = valSlice.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                switch rawState {
                case 3: status = .ready
                case 4: status = .printing
                case 5: status = .attention
                default: status = .unknown
                }
            } else if name == "printer-make-and-model" || name == "printer-name" {
                if let str = String(data: valSlice, encoding: .utf8), !str.isEmpty {
                    if model == nil || str.lowercased().contains("3250") {
                        model = str
                    }
                }
            }
        }
        return (status, model)
    }

    private static func describeIPPStatus(_ code: UInt16) -> String {
        switch code {
        case 0x0400: return "Некорректный IPP-запрос (bad-request)."
        case 0x040A: return "Формат документа не принят принтером. Попробуйте Raw TCP (порт 9100)."
        case 0x0500: return "Внутренняя ошибка контроллера принтера."
        case 0x0507: return "Принтер занят другим заданием (server-error-busy)."
        default: return "Принтер отклонил IPP-задание."
        }
    }

    private static func mapNetworkError(_ error: Error, printerIP: String) -> PrinterNetworkError {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCancelled:
                return .cancelled
            case NSURLErrorTimedOut:
                return .differentSubnetOrTimeout(printerIP)
            case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost:
                return .printerUnreachable(printerIP)
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return .localNetworkPermissionDenied
            default:
                break
            }
        }
        return .tcpTransmissionFailed(error.localizedDescription)
    }
}

private final class IPPUploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let totalExpectedBytes: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void

    init(totalExpectedBytes: Int64, onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.totalExpectedBytes = max(1, totalExpectedBytes)
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let total = totalBytesExpectedToSend > 0 ? totalBytesExpectedToSend : totalExpectedBytes
        onProgress(totalBytesSent, total)
    }
}
