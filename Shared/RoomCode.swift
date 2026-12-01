import Foundation

enum RoomCode {
    private static let alpha = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    private static func toB32(_ val: UInt64, len: Int) -> String {
        var chars = [Character]()
        chars.reserveCapacity(len)
        for i in 0..<len {
            let shift = UInt64(5 * (len - 1 - i))
            let idx = Int((val >> shift) & 0x1F)
            chars.append(alpha[idx])
        }
        return String(chars)
    }

    static func encode(ip: String, port: Int = 8000) -> String {
        let parts = ip.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count == 4 else { return "" }
        var o = [UInt64]()
        for p in parts {
            guard let v = UInt64(p), v <= 255 else { return "" }
            o.append(v)
        }
        let a = o[0], b = o[1], c = o[2], d = o[3]
        let pOff = port - 8000
        if a == 172 && b == 20 && c == 10 && pOff >= 0 && pOff <= 15 {
            let p = UInt64(pOff)
            let chk = (d ^ (p * 17) ^ 0x5A) & 0xFF
            return toB32((d << 12) | (p << 8) | chk, len: 4)
        }
        if a == 192 && b == 168 && pOff >= 0 && pOff <= 15 {
            let p = UInt64(pOff)
            let chk = (c ^ d ^ p ^ 0x13) & 0x1F
            return toB32((c << 17) | (d << 9) | (p << 5) | chk, len: 5)
        }
        if a == 10 && pOff >= 0 && pOff <= 15 {
            let p = UInt64(pOff)
            let chk = (b ^ c ^ d ^ p ^ 0x2) & 0x3
            return toB32((b << 22) | (c << 14) | (d << 6) | (p << 2) | chk, len: 6)
        }
        if pOff >= 0 && pOff <= 15 {
            let p = UInt64(pOff)
            let chk = (a ^ b ^ c ^ d ^ p ^ 0x9) & 0xF
            return toB32((a << 32) | (b << 24) | (c << 16) | (d << 8) | (p << 4) | chk, len: 8)
        }
        if port >= 1 && port <= 65535 {
            let prt = UInt64(port)
            let chk = (a ^ b ^ c ^ d ^ (prt & 0xFF) ^ ((prt >> 8) & 0xFF) ^ 0x1) & 0x3
            return toB32((a << 42) | (b << 34) | (c << 26) | (d << 18) | (prt << 2) | chk, len: 10)
        }
        return ""
    }

    static func decodeToBaseURL(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        let n = s.count
        guard n == 4 || n == 5 || n == 6 || n == 8 || n == 10 else { return nil }
        var val: UInt64 = 0
        for ch in s {
            guard let idx = alpha.firstIndex(of: ch) else { return nil }
            val = (val << 5) | UInt64(idx)
        }
        if n == 4 {
            let d = (val >> 12) & 0xFF
            let p = (val >> 8) & 0xF
            let chk = val & 0xFF
            guard chk == ((d ^ (p * 17) ^ 0x5A) & 0xFF) else { return nil }
            return "http://172.20.10.\(d):\(8000 + Int(p))"
        }
        if n == 5 {
            let c = (val >> 17) & 0xFF
            let d = (val >> 9) & 0xFF
            let p = (val >> 5) & 0xF
            let chk = val & 0x1F
            guard chk == ((c ^ d ^ p ^ 0x13) & 0x1F) else { return nil }
            return "http://192.168.\(c).\(d):\(8000 + Int(p))"
        }
        if n == 6 {
            let b = (val >> 22) & 0xFF
            let c = (val >> 14) & 0xFF
            let d = (val >> 6) & 0xFF
            let p = (val >> 2) & 0xF
            let chk = val & 0x3
            guard chk == ((b ^ c ^ d ^ p ^ 0x2) & 0x3) else { return nil }
            return "http://10.\(b).\(c).\(d):\(8000 + Int(p))"
        }
        if n == 8 {
            let a = (val >> 32) & 0xFF
            let b = (val >> 24) & 0xFF
            let c = (val >> 16) & 0xFF
            let d = (val >> 8) & 0xFF
            let p = (val >> 4) & 0xF
            let chk = val & 0xF
            guard chk == ((a ^ b ^ c ^ d ^ p ^ 0x9) & 0xF) else { return nil }
            return "http://\(a).\(b).\(c).\(d):\(8000 + Int(p))"
        }
        let a = (val >> 42) & 0xFF
        let b = (val >> 34) & 0xFF
        let c = (val >> 26) & 0xFF
        let d = (val >> 18) & 0xFF
        let prt = (val >> 2) & 0xFFFF
        let chk = val & 0x3
        guard prt > 0, chk == ((a ^ b ^ c ^ d ^ (prt & 0xFF) ^ ((prt >> 8) & 0xFF) ^ 0x1) & 0x3) else { return nil }
        return "http://\(a).\(b).\(c).\(d):\(Int(prt))"
    }

    static func resolveInput(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return "" }
        let low = s.lowercased()
        if !low.hasPrefix("http://") && !low.hasPrefix("https://") {
            if let slash = s.firstIndex(of: "/") {
                let head = String(s[..<slash])
                let tail = String(s[slash...])
                if let base = decodeToBaseURL(head) {
                    return base + tail
                }
            } else if let base = decodeToBaseURL(s) {
                return base
            }
            s = "http://" + s
        }
        return s
    }

    static func friendlyLabel(for urlString: String) -> String {
        var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        if let comps = URLComponents(string: s), let host = comps.host {
            let port = comps.port ?? 8000
            let code = encode(ip: host, port: port)
            if !code.isEmpty { return "Код: \(code)" }
            return host
        }
        return "КлассТест"
    }

    static func friendlyCode(for urlString: String) -> String {
        var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        if let comps = URLComponents(string: s), let host = comps.host {
            let port = comps.port ?? 8000
            return encode(ip: host, port: port)
        }
        return ""
    }
}
