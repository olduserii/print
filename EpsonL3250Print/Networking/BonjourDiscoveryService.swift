import Foundation
import Network
import os

/// Потокобезопасная обёртка над `NWConnection` для строгого Swift 6 Concurrency
struct SendableNWConnection: @unchecked Sendable {
    let raw: NWConnection
}

/// Обнаружение сетевых принтеров по Bonjour / mDNS через Network.framework
actor BonjourDiscoveryService {
    private static let serviceTypes: [String] = [
        "_ipp._tcp",
        "_pdl-datastream._tcp",
        "_printer._tcp"
    ]

    struct RawServiceEntry: Sendable, Hashable {
        let name: String
        let type: String
        let domain: String
    }

    func discoverPrinters(timeout: TimeInterval = 2.6) async -> [DiscoveredPrinter] {
        let collected = OSAllocatedUnfairLock(initialState: Set<RawServiceEntry>())
        let queue = DispatchQueue(label: "com.epsonpanel.bonjour", qos: .userInitiated)
        var browsers: [NWBrowser] = []

        for serviceType in Self.serviceTypes {
            let descriptor = NWBrowser.Descriptor.bonjour(type: serviceType, domain: "local.")
            let params = NWParameters()
            params.includePeerToPeer = false
            let browser = NWBrowser(for: descriptor, using: params)

            browser.browseResultsChangedHandler = { results, _ in
                collected.withLock { set in
                    for result in results {
                        if case let .service(name, type, domain, _) = result.endpoint {
                            set.insert(RawServiceEntry(name: name, type: type, domain: domain))
                        }
                    }
                }
            }
            browser.start(queue: queue)
            browsers.append(browser)
        }

        try? await Task.sleep(for: .seconds(timeout))

        for browser in browsers {
            browser.cancel()
        }

        let entries = collected.withLock { Array($0) }
        guard !entries.isEmpty else { return [] }

        var printersByIP: [String: DiscoveredPrinter] = [:]

        await withTaskGroup(of: (RawServiceEntry, String?, UInt16?, Int)?.self) { group in
            for entry in entries {
                group.addTask {
                    let resolved = await Self.resolveServiceEndpoint(entry: entry, timeout: 1.5)
                    return resolved.map { (entry, $0.ip, $0.port, $0.latencyMs) }
                }
            }

            for await item in group {
                guard let (entry, ipOpt, portOpt, latency) = item, let ip = ipOpt else { continue }
                let isIPP = entry.type.contains("_ipp")
                let isRaw = entry.type.contains("_pdl-datastream")

                if var existing = printersByIP[ip] {
                    existing.sources.insert(.bonjour)
                    if isIPP, let p = portOpt {
                        existing.ippPort = p
                        existing.ippSupported = true
                    }
                    if isRaw, let p = portOpt {
                        existing.rawPort = p
                        existing.rawTCPSupported = true
                    }
                    if entry.name.lowercased().contains("l3250") {
                        existing.name = entry.name
                        existing.model = entry.name
                    }
                    printersByIP[ip] = existing
                } else {
                    printersByIP[ip] = DiscoveredPrinter(
                        name: entry.name,
                        model: entry.name,
                        ipAddress: ip,
                        ippPort: isIPP ? (portOpt ?? 631) : 631,
                        rawPort: isRaw ? (portOpt ?? 9100) : 9100,
                        status: .ready,
                        latencyMs: latency,
                        sources: [.bonjour],
                        ippSupported: true,
                        rawTCPSupported: true,
                        lastSeen: Date()
                    )
                }
            }
        }

        return Array(printersByIP.values)
    }

    private static func resolveServiceEndpoint(
        entry: RawServiceEntry,
        timeout: TimeInterval
    ) async -> (ip: String, port: UInt16, latencyMs: Int)? {
        let start = Date()
        let endpoint = NWEndpoint.service(name: entry.name, type: entry.type, domain: entry.domain, interface: nil)
        let params = NWParameters.tcp
        params.requiredInterfaceType = .wifi
        let connBox = SendableNWConnection(raw: NWConnection(to: endpoint, using: params))

        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let queue = DispatchQueue(label: "com.epsonpanel.bonjour.resolve")

            let finish: @Sendable ((ip: String, port: UInt16, latencyMs: Int)?) -> Void = { result in
                let shouldResume = resumed.withLock { already -> Bool in
                    if already { return false }
                    already = true
                    return true
                }
                if shouldResume {
                    connBox.raw.cancel()
                    continuation.resume(returning: result)
                }
            }

            connBox.raw.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let remote = connBox.raw.currentPath?.remoteEndpoint,
                       case let .hostPort(host, port) = remote,
                       let ipv4 = Self.extractIPv4(from: host) {
                        let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                        finish((ipv4, port.rawValue, ms))
                    } else {
                        finish(nil)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }

            connBox.raw.start(queue: queue)

            queue.asyncAfter(deadline: .now() + timeout) {
                finish(nil)
            }
        }
    }

    private static func extractIPv4(from host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let addr):
            let raw = addr.rawValue
            guard raw.count == 4 else { return nil }
            return "\(raw[0]).\(raw[1]).\(raw[2]).\(raw[3])"
        case .name(let name, _):
            let cleaned = name.components(separatedBy: "%").first ?? name
            return Self.isValidIPv4(cleaned) ? cleaned : nil
        case .ipv6:
            return nil
        @unknown default:
            return nil
        }
    }

    static func isValidIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let num = Int(part), num >= 0, num <= 255 else { return false }
            return true
        }
    }
}
