import Foundation
import Network
import os

/// Объединённый координатор обнаружения (Bonjour + Epson ENPC) и TCP/IPP-диагностики
actor PrinterConnectivityService {
    private let bonjourService = BonjourDiscoveryService()
    private let enpcService = ENPCDiscoveryService()
    private let ippClient = IPPPrintClient()

    func discoverAllPrinters() async -> [DiscoveredPrinter] {
        async let bonjourFound = bonjourService.discoverPrinters(timeout: 2.5)
        async let enpcFound = enpcService.discoverPrinters(timeout: 2.2)

        let (bList, eList) = await (bonjourFound, enpcFound)
        var mergedByIP: [String: DiscoveredPrinter] = [:]

        for printer in bList + eList {
            if var existing = mergedByIP[printer.ipAddress] {
                existing.sources.formUnion(printer.sources)
                if printer.model.lowercased().contains("3250") || existing.name.isEmpty {
                    existing.name = printer.name
                    existing.model = printer.model
                }
                existing.ippSupported = existing.ippSupported || printer.ippSupported
                existing.rawTCPSupported = existing.rawTCPSupported || printer.rawTCPSupported
                if let newLat = printer.latencyMs {
                    existing.latencyMs = min(existing.latencyMs ?? newLat, newLat)
                }
                if existing.status == .unknown || existing.status == .offline {
                    existing.status = printer.status
                }
                existing.lastSeen = Date()
                mergedByIP[printer.ipAddress] = existing
            } else {
                mergedByIP[printer.ipAddress] = printer
            }
        }

        return mergedByIP.values.sorted { lhs, rhs in
            if lhs.isEpsonL3250 != rhs.isEpsonL3250 {
                return lhs.isEpsonL3250
            }
            return (lhs.latencyMs ?? 9999) < (rhs.latencyMs ?? 9999)
        }
    }

    func probePrinter(
        ipAddress: String,
        ippPort: UInt16 = 631,
        rawPort: UInt16 = 9100
    ) async -> PrinterReachabilityResult {
        async let ippPing = tcpPing(host: ipAddress, port: ippPort, timeout: 1.5)
        async let rawPing = tcpPing(host: ipAddress, port: rawPort, timeout: 1.5)
        async let enpcInfo = enpcService.queryPrinter(ipAddress: ipAddress, timeout: 1.0)

        let (ippMs, rawMs, enpc) = await (ippPing, rawPing, enpcInfo)
        let ippOK = ippMs != nil
        let rawOK = rawMs != nil

        var finalStatus: PrinterStatusKind = (ippOK || rawOK || enpc != nil) ? .ready : .offline
        var detectedModel = enpc?.model

        if let enpcStatus = enpc?.status, enpcStatus != .unknown {
            finalStatus = enpcStatus
        }

        if ippOK {
            if let ippAttrs = await ippClient.queryPrinterStatus(printerIP: ipAddress, port: ippPort) {
                if ippAttrs.status != .unknown {
                    finalStatus = ippAttrs.status
                }
                if let ippModel = ippAttrs.model, !ippModel.isEmpty {
                    detectedModel = ippModel
                }
            }
        }

        let latencies = [ippMs, rawMs, enpc?.latencyMs].compactMap { $0 }
        let minLatency = latencies.min()

        return PrinterReachabilityResult(
            isReachable: ippOK || rawOK || enpc != nil,
            ippAvailable: ippOK,
            rawTCPAvailable: rawOK,
            enpcModelName: detectedModel,
            status: finalStatus,
            latencyMs: minLatency
        )
    }

    func tcpPing(host: String, port: UInt16, timeout: TimeInterval = 1.5) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let start = Date()
        let connBox = SendableNWConnection(raw: NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp))

        return await withCheckedContinuation { continuation in
            let finished = OSAllocatedUnfairLock(initialState: false)
            let queue = DispatchQueue(label: "com.epsonpanel.tcpping.\(port)")

            let complete: @Sendable (Int?) -> Void = { ms in
                let shouldResume = finished.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    connBox.raw.cancel()
                    continuation.resume(returning: ms)
                }
            }

            connBox.raw.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    complete(ms)
                case .failed, .cancelled:
                    complete(nil)
                default:
                    break
                }
            }

            connBox.raw.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                complete(nil)
            }
        }
    }
}
