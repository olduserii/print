import Darwin
import Foundation

/// Поиск и опрос принтеров Epson по фирменному UDP-протоколу ENPC (порт 3289)
actor ENPCDiscoveryService {
    private static let enpcPort: UInt16 = 3289

    private static let discoveryQueryPacket: [UInt8] = [
        0x45, 0x50, 0x53, 0x4F, 0x4E, // "EPSON"
        0x51,                         // 'Q' (Query)
        0x03, 0x00, 0x00, 0x01,
        0x00, 0x00, 0x00, 0x00
    ]

    private static let statusQueryPacket: [UInt8] = [
        0x45, 0x50, 0x53, 0x4F, 0x4E, // "EPSON"
        0x51,                         // 'Q'
        0x03, 0x00, 0x00, 0x01,
        0x00, 0x00, 0x00, 0x10
    ]

    func discoverPrinters(timeout: TimeInterval = 2.0) async -> [DiscoveredPrinter] {
        await Task.detached(priority: .userInitiated) {
            Self.performBroadcastDiscoverySync(timeout: timeout)
        }.value
    }

    func queryPrinter(ipAddress: String, timeout: TimeInterval = 1.2) async -> (model: String?, status: PrinterStatusKind, latencyMs: Int)? {
        await Task.detached(priority: .userInitiated) {
            Self.performUnicastQuerySync(ipAddress: ipAddress, timeout: timeout)
        }.value
    }

    // MARK: - Low-level POSIX UDP implementation

    private static func performBroadcastDiscoverySync(timeout: TimeInterval) -> [DiscoveredPrinter] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var broadcastFlag: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcastFlag, socklen_t(MemoryLayout<Int32>.size))

        var reuseFlag: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuseFlag, socklen_t(MemoryLayout<Int32>.size))

        var localAddr = sockaddr_in()
        localAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        localAddr.sin_family = sa_family_t(AF_INET)
        localAddr.sin_port = 0
        localAddr.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindResult = withUnsafePointer(to: &localAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return [] }

        var broadcastTargets = activeWiFiBroadcastAddresses()
        if !broadcastTargets.contains("255.255.255.255") {
            broadcastTargets.append("255.255.255.255")
        }

        let startTime = Date()
        for targetIP in broadcastTargets {
            sendPacket(discoveryQueryPacket, to: targetIP, port: enpcPort, socketFD: fd)
            sendPacket(statusQueryPacket, to: targetIP, port: enpcPort, socketFD: fd)
        }

        var foundByIP: [String: DiscoveredPrinter] = [:]
        var buffer = [UInt8](repeating: 0, count: 2048)

        while Date().timeIntervalSince(startTime) < timeout {
            let remainingMs = max(10, Int32((timeout - Date().timeIntervalSince(startTime)) * 1000))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollStatus = poll(&pfd, 1, min(remainingMs, 150))
            if pollStatus <= 0 { continue }

            var senderAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(fd, &buffer, buffer.count, 0, saPtr, &addrLen)
                }
            }
            guard bytesRead >= 6 else { continue }

            let payload = Data(buffer.prefix(bytesRead))
            guard isENPCResponse(payload) else { continue }

            let ip = ipString(from: senderAddr.sin_addr)
            guard !ip.isEmpty else { continue }

            let elapsedMs = max(1, Int(Date().timeIntervalSince(startTime) * 1000))
            let parsed = parseENPCPayload(payload)
            let modelName = parsed.model ?? "Epson EcoTank L3250"

            if var existing = foundByIP[ip] {
                if let betterModel = parsed.model, !betterModel.isEmpty {
                    existing.model = betterModel
                    existing.name = betterModel
                }
                if parsed.status != .unknown {
                    existing.status = parsed.status
                }
                existing.latencyMs = min(existing.latencyMs ?? elapsedMs, elapsedMs)
                foundByIP[ip] = existing
            } else {
                foundByIP[ip] = DiscoveredPrinter(
                    name: modelName,
                    model: modelName,
                    ipAddress: ip,
                    ippPort: 631,
                    rawPort: 9100,
                    status: parsed.status == .unknown ? .ready : parsed.status,
                    latencyMs: elapsedMs,
                    sources: [.enpc],
                    ippSupported: true,
                    rawTCPSupported: true,
                    lastSeen: Date()
                )
            }
        }

        return Array(foundByIP.values)
    }

    private static func performUnicastQuerySync(ipAddress: String, timeout: TimeInterval) -> (model: String?, status: PrinterStatusKind, latencyMs: Int)? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        let start = Date()
        sendPacket(discoveryQueryPacket, to: ipAddress, port: enpcPort, socketFD: fd)
        sendPacket(statusQueryPacket, to: ipAddress, port: enpcPort, socketFD: fd)

        var buffer = [UInt8](repeating: 0, count: 2048)
        var detectedModel: String?
        var detectedStatus: PrinterStatusKind = .unknown
        var gotResponse = false

        while Date().timeIntervalSince(start) < timeout {
            let remainingMs = max(10, Int32((timeout - Date().timeIntervalSince(start)) * 1000))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollStatus = poll(&pfd, 1, min(remainingMs, 150))
            if pollStatus <= 0 {
                if gotResponse { break }
                continue
            }

            var senderAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(fd, &buffer, buffer.count, 0, saPtr, &addrLen)
                }
            }
            guard bytesRead >= 6 else { continue }
            let payload = Data(buffer.prefix(bytesRead))
            guard isENPCResponse(payload) else { continue }

            gotResponse = true
            let parsed = parseENPCPayload(payload)
            if let m = parsed.model { detectedModel = m }
            if parsed.status != .unknown { detectedStatus = parsed.status }
            if detectedModel != nil { break }
        }

        guard gotResponse else { return nil }
        let latency = max(1, Int(Date().timeIntervalSince(start) * 1000))
        return (detectedModel, detectedStatus == .unknown ? .ready : detectedStatus, latency)
    }

    private static func sendPacket(_ bytes: [UInt8], to ipAddress: String, port: UInt16, socketFD: Int32) {
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ipAddress, &dest.sin_addr) == 1 else { return }

        _ = bytes.withUnsafeBytes { rawBuf in
            withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    sendto(socketFD, rawBuf.baseAddress, bytes.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private static func isENPCResponse(_ data: Data) -> Bool {
        guard data.count >= 6 else { return false }
        return data[0] == 0x45 && data[1] == 0x50 && data[2] == 0x53 &&
               data[3] == 0x4F && data[4] == 0x4E && data[5] == 0x71
    }

    private static func parseENPCPayload(_ data: Data) -> (model: String?, status: PrinterStatusKind) {
        let asciiTokens = extractPrintableASCIIFragments(from: data)
        var modelName: String?
        var status: PrinterStatusKind = .ready

        for token in asciiTokens {
            let upper = token.uppercased()
            if upper.contains("L3250") {
                modelName = "Epson EcoTank L3250"
                break
            }
            if upper.contains("EPSON") && token.count > 6 && !upper.hasPrefix("EPSONQ") {
                modelName = token.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if upper.contains("SERIES") && modelName == nil {
                modelName = token.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let joinedUpper = asciiTokens.joined(separator: " ").uppercased()
        if joinedUpper.contains("PRINTING") || joinedUpper.contains("BUSY") {
            status = .printing
        } else if joinedUpper.contains("SLEEP") {
            status = .sleeping
        } else if joinedUpper.contains("PAPER OUT") || joinedUpper.contains("JAM") || joinedUpper.contains("ERROR") {
            status = .attention
        }

        return (modelName, status)
    }

    private static func extractPrintableASCIIFragments(from data: Data) -> [String] {
        var results: [String] = []
        var current: [UInt8] = []
        for byte in data {
            if byte >= 0x20 && byte <= 0x7E {
                current.append(byte)
            } else {
                if current.count >= 4, let str = String(bytes: current, encoding: .ascii) {
                    results.append(str.trimmingCharacters(in: .whitespaces))
                }
                current.removeAll(keepingCapacity: true)
            }
        }
        if current.count >= 4, let str = String(bytes: current, encoding: .ascii) {
            results.append(str.trimmingCharacters(in: .whitespaces))
        }
        return results
    }

    private static func ipString(from addr: in_addr) -> String {
        var mutableAddr = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &mutableAddr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return ""
        }
        return String(cString: buf)
    }

    private static func activeWiFiBroadcastAddresses() -> [String] {
        var addresses: [String] = []
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return addresses
        }
        defer { freeifaddrs(ifaddrPointer) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr?.pointee {
            let flags = Int32(current.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            let hasBroadcast = (flags & IFF_BROADCAST) != 0

            if isUp && isRunning && !isLoopback && hasBroadcast,
               let sa = current.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
               let dst = current.ifa_dstaddr, dst.pointee.sa_family == sa_family_t(AF_INET) {
                let bcastAddr = dst.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                let bcastString = ipString(from: bcastAddr)
                if !bcastString.isEmpty && !addresses.contains(bcastString) {
                    addresses.append(bcastString)
                }
            }
            ptr = current.ifa_next
        }
        return addresses
    }
}
