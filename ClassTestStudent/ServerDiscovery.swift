import Darwin
import Foundation

struct DiscoveredServer: Identifiable, Hashable {
    let id: String
    let ip: String
    let port: Int
    let code: String
    let baseURL: String
}

final class ServerDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published private(set) var servers: [DiscoveredServer] = []
    @Published private(set) var isScanning: Bool = false

    private var browser: NetServiceBrowser?
    private var resolving: [NetService] = []
    private let lock = NSLock()
    private var foundMap: [String: DiscoveredServer] = [:]

    func startScan() {
        stopScan()
        lock.lock()
        foundMap.removeAll()
        lock.unlock()
        DispatchQueue.main.async {
            self.servers = []
            self.isScanning = true
        }

        // 1. Bonjour (_classtest._tcp.)
        let b = NetServiceBrowser()
        b.includesPeerToPeer = true
        b.delegate = self
        b.searchForServices(ofType: "_classtest._tcp.", inDomain: "local.")
        self.browser = b

        // 2. UDP broadcast (48000) + Hotspot HTTP /api/ping probes
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runUdpDiscovery()
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.probeHotspotGateways()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.isScanning = false
        }
    }

    func stopScan() {
        browser?.stop()
        browser = nil
        resolving.forEach { $0.stop() }
        resolving.removeAll()
    }

    private func addFound(ip: String, port: Int) {
        guard !ip.isEmpty, !ip.hasPrefix("127.") else { return }
        let key = "\(ip):\(port)"
        let code = RoomCode.encode(ip: ip, port: port)
        let srv = DiscoveredServer(id: key, ip: ip, port: port, code: code, baseURL: "http://\(ip):\(port)")
        lock.lock()
        foundMap[key] = srv
        let list = Array(foundMap.values).sorted { $0.id < $1.id }
        lock.unlock()
        DispatchQueue.main.async {
            self.servers = list
        }
    }

    // MARK: - Bonjour
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        resolving.append(service)
        service.delegate = self
        service.resolve(withTimeout: 3.0)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let addrs = sender.addresses else { return }
        let port = sender.port > 0 ? sender.port : 8000
        for data in addrs {
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let ok = data.withUnsafeBytes { raw -> Bool in
                guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return false }
                if sa.pointee.sa_family != UInt8(AF_INET) { return false }
                return getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0
            }
            if ok {
                addFound(ip: String(cString: hostname), port: port)
            }
        }
    }

    // MARK: - UDP Discovery
    private func runUdpDiscovery() {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        var yes: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let req = Data("CLASSTEST_DISCOVER".utf8)
        var targets = ["255.255.255.255", "172.20.10.15"]
        for gw in localSubnetBroadcasts() {
            if !targets.contains(gw) { targets.append(gw) }
        }
        for ip in targets {
            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = in_port_t(UInt16(48000)).bigEndian
            if inet_pton(AF_INET, ip, &dest.sin_addr) == 1 {
                req.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    withUnsafePointer(to: &dest) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            _ = Darwin.sendto(fd, base, req.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }

        let deadline = Date().addingTimeInterval(1.2)
        var buf = [UInt8](repeating: 0, count: 512)
        while Date() < deadline {
            var from = sockaddr_in()
            var flen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(fd, &buf, buf.count, 0, $0, &flen)
                }
            }
            if n <= 0 { break }
            let msg = String(bytes: buf[0..<n], encoding: .utf8) ?? ""
            if msg.contains("classtest") {
                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = withUnsafePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getnameinfo($0, flen, &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST)
                    }
                }
                if res == 0 {
                    let ip = String(cString: hostBuf)
                    let port = parsePort(from: msg) ?? 8000
                    addFound(ip: ip, port: port)
                }
            }
        }
    }

    // MARK: - Direct Hotspot / Gateway Ping
    private func probeHotspotGateways() {
        var candidates = ["172.20.10.1"]
        for gw in localGatewayCandidates() {
            if !candidates.contains(gw) { candidates.append(gw) }
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.0
        cfg.timeoutIntervalForResource = 1.2
        let session = URLSession(configuration: cfg)

        for ip in candidates {
            guard let url = URL(string: "http://\(ip):8000/api/ping") else { continue }
            session.dataTask(with: url) { [weak self] data, resp, _ in
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                      let data, let text = String(data: data, encoding: .utf8),
                      text.contains("classtest") else { return }
                let port = self?.parsePort(from: text) ?? 8000
                self?.addFound(ip: ip, port: port)
            }.resume()
        }
    }

    private func parsePort(from json: String) -> Int? {
        guard let data = json.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return dict["port"] as? Int
    }

    private func localGatewayCandidates() -> [String] {
        var out: [String] = []
        for ip in localIPv4s() {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                let gw = "\(parts[0]).\(parts[1]).\(parts[2]).1"
                if gw != ip && !out.contains(gw) { out.append(gw) }
            }
        }
        return out
    }

    private func localSubnetBroadcasts() -> [String] {
        var out: [String] = []
        for ip in localIPv4s() {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                let bc = "\(parts[0]).\(parts[1]).\(parts[2]).255"
                if !out.contains(bc) { out.append(bc) }
            }
        }
        return out
    }

    private func localIPv4s() -> [String] {
        var ips: [String] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(ifaddrPtr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0,
               let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") && !ips.contains(ip) {
                        ips.append(ip)
                    }
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return ips
    }
}
