import Darwin
import Foundation

/// Pure Swift 6 Tailscale networking helpers for 2-way remote AI support.
/// Uses zero subprocess spawning (`getifaddrs` only) and enforces strict host/IP validation.
public enum TickerTailscaleNetwork: Sendable {
    // MARK: - Strict IPv4 & Tailscale Host Validation

    /// Strictly validates an IPv4 literal inside Tailscale's CGNAT range (`100.64.0.0/10`: `100.64.0.0` – `100.127.255.255`).
    /// Rejects IPv6, hostnames, ports, whitespace, leading zeros, and malformed strings.
    public static func isTailscaleCGNAT(_ ip: String) -> Bool {
        guard let octets = parseStrictIPv4Octets(ip) else { return false }
        return octets.0 == 100 && (64...127).contains(octets.1)
    }

    /// Strictly validates an RFC 1918 private LAN IPv4 literal (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`).
    public static func isRFC1918LANIPv4(_ ip: String) -> Bool {
        guard let octets = parseStrictIPv4Octets(ip) else { return false }
        if octets.0 == 10 { return true }
        if octets.0 == 172 && (16...31).contains(octets.1) { return true }
        if octets.0 == 192 && octets.1 == 168 { return true }
        return false
    }

    /// Strictly validates a Tailscale MagicDNS hostname (`*.ts.net`, at least 3 RFC-compliant labels).
    public static func isTailscaleDomain(_ host: String) -> Bool {
        let lowered = host.lowercased()
        guard lowered.count <= 253,
              lowered.hasSuffix(".ts.net"),
              lowered.count > ".ts.net".count else {
            return false
        }
        let labels = lowered.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 3 else { return false }
        for label in labels {
            guard !label.isEmpty,
                  label.count <= 63,
                  !label.hasPrefix("-"),
                  !label.hasSuffix("-"),
                  label.allSatisfy({ ch in
                      ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-")
                  }) else {
                return false
            }
        }
        return true
    }

    /// Reads active macOS network interfaces via `getifaddrs` and returns the local Tailscale CGNAT IPv4 (`100.64.0.0/10`)
    /// if present. Runs in microseconds with zero subprocess spawning.
    public static func localTailscaleIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return nil
        }
        defer { freeifaddrs(ifaddr) }

        var candidates: [(name: String, ip: String)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp, isRunning, !isLoopback,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var sinAddr = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard inet_ntop(AF_INET, &sinAddr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                continue
            }
            let nullTerminated = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let ip = String(decoding: nullTerminated, as: UTF8.self)
            guard isTailscaleCGNAT(ip) else { continue }
            let name = current.pointee.ifa_name.map { String(cString: $0) } ?? ""
            candidates.append((name: name, ip: ip))
        }

        if let utun = candidates.first(where: { $0.name.hasPrefix("utun") }) {
            return utun.ip
        }
        return candidates.first?.ip
    }

    // MARK: - Reachable Base URL Resolution

    /// Resolves the reachable base URL for HTTP instruction/capability responses without ever trusting
    /// arbitrary attacker-controlled `Host` / `X-Forwarded-Host` values.
    ///
    /// - Returns `"http://127.0.0.1:\(fallbackPort)"` for loopback or rejected/invalid hosts.
    /// - Returns `"https://<host>"` for verified `*.ts.net` hosts or when `forwardedProto == "https"`.
    /// - Returns `"http://<host>"` for verified Tailscale CGNAT (`100.64.0.0/10[:port]`) or RFC 1918 LAN IPv4[:port].
    public static func reachableBaseURL(
        requestHostHeader: String?,
        forwardedProto: String?,
        isLoopback: Bool,
        fallbackPort: Int
    ) -> String {
        let localFallback = "http://127.0.0.1:\(fallbackPort)"
        guard let rawHost = requestHostHeader, !rawHost.isEmpty else {
            return localFallback
        }

        // Reject whitespace, control characters, userinfo, paths, queries, fragments, or list delimiters.
        guard rawHost.unicodeScalars.allSatisfy({ scalar in
            scalar.isASCII
                && scalar.value >= 0x21
                && scalar.value <= 0x7E
                && scalar != "/"
                && scalar != "\\"
                && scalar != "@"
                && scalar != "?"
                && scalar != "#"
                && scalar != ","
                && scalar != ";"
        }) else {
            return localFallback
        }

        let lowered = rawHost.lowercased()
        if lowered.hasPrefix("[") {
            return localFallback
        }

        let colonCount = lowered.filter { $0 == ":" }.count
        guard colonCount <= 1 else {
            return localFallback
        }

        let hostPart: String
        let explicitPort: Int?
        if colonCount == 1, let colonIdx = lowered.firstIndex(of: ":") {
            hostPart = String(lowered[..<colonIdx])
            let portPart = String(lowered[lowered.index(after: colonIdx)...])
            guard !hostPart.isEmpty,
                  !portPart.isEmpty,
                  portPart.count <= 5,
                  !(portPart.count > 1 && portPart.hasPrefix("0")),
                  portPart.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let parsedPort = Int(portPart),
                  (1...65_535).contains(parsedPort) else {
                return localFallback
            }
            explicitPort = parsedPort
        } else {
            hostPart = lowered
            explicitPort = nil
        }

        if hostPart == "127.0.0.1" || hostPart == "localhost" || hostPart == "::1" {
            return localFallback
        }

        let isTSDomain = isTailscaleDomain(hostPart)
        let isTSIP = isTailscaleCGNAT(hostPart)
        let isLANIP = isRFC1918LANIPv4(hostPart)
        guard isTSDomain || isTSIP || isLANIP else {
            return localFallback
        }

        // Loopback requests with no non-loopback valid Tailscale/LAN host are already handled above.
        _ = isLoopback

        let normalizedProto = forwardedProto?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let useHTTPS = isTSDomain || normalizedProto == "https"
        let scheme = useHTTPS ? "https" : "http"

        if let port = explicitPort {
            let isDefaultPort = (useHTTPS && port == 443) || (!useHTTPS && port == 80)
            return isDefaultPort ? "\(scheme)://\(hostPart)" : "\(scheme)://\(hostPart):\(port)"
        }
        return "\(scheme)://\(hostPart)"
    }

    // MARK: - Remote Localhost URL Smart Rewrite

    /// Rewrites a remote Tailscale peer's `http://127.0.0.1:<port>/...` or `http://localhost:<port>/...`
    /// URL (`port` in `1024...65535`) to `http://<senderTailscaleIP>:<port>/...`, preserving path, query, and fragment.
    ///
    /// Returns `nil` for non-localhost URLs, non-HTTP schemes, privileged ports (`< 1024`), missing ports,
    /// URLs containing userinfo credentials, or non-Tailscale sender IPs.
    public static func rewriteRemoteLocalhostURL(_ rawURL: String, senderTailscaleIP: String) -> URL? {
        guard isTailscaleCGNAT(senderTailscaleIP) else { return nil }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http",
              components.user == nil,
              components.password == nil,
              let host = components.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost",
              let port = components.port,
              (1024...65_535).contains(port) else {
            return nil
        }

        components.scheme = "http"
        components.host = senderTailscaleIP
        return components.url
    }

    /// Scans freeform/Markdown text from a verified Tailscale peer and rewrites any `http://127.0.0.1:<port>`
    /// or `http://localhost:<port>` (`1024...65535`) URLs to `http://<senderTailscaleIP>:<port>`.
    public static func rewriteRemoteLocalhostLinksInMarkdown(
        _ text: String,
        senderTailscaleIP: String
    ) -> (rewritten: String, rewrittenCount: Int) {
        guard isTailscaleCGNAT(senderTailscaleIP), !text.isEmpty else {
            return (text, 0)
        }

        let pattern = #"(?i)http://(?:127\.0\.0\.1|localhost):\d{1,5}(?:[^\s<>()\[\]"`']*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return (text, 0)
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return (text, 0)
        }

        let mutable = NSMutableString(string: text)
        var rewrittenCount = 0

        for match in matches.reversed() {
            let rawMatch = nsText.substring(with: match.range)
            var candidate = rawMatch
            var trailingPunctuation = ""

            while let last = candidate.last, ".,;:!?".contains(last) {
                trailingPunctuation.insert(last, at: trailingPunctuation.startIndex)
                candidate.removeLast()
            }

            guard let rewrittenURL = rewriteRemoteLocalhostURL(candidate, senderTailscaleIP: senderTailscaleIP) else {
                continue
            }

            mutable.replaceCharacters(in: match.range, with: rewrittenURL.absoluteString + trailingPunctuation)
            rewrittenCount += 1
        }

        return (mutable as String, rewrittenCount)
    }

    // MARK: - Internal IPv4 Parser

    private static func parseStrictIPv4Octets(_ ip: String) -> (UInt8, UInt8, UInt8, UInt8)? {
        guard !ip.isEmpty, ip.count <= 15 else { return nil }
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }

        var octets: [UInt8] = []
        octets.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty,
                  part.count <= 3,
                  !(part.count > 1 && part.hasPrefix("0")),
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = UInt8(part) else {
                return nil
            }
            octets.append(value)
        }
        return (octets[0], octets[1], octets[2], octets[3])
    }
}
