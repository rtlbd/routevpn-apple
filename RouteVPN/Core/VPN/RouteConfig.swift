// SPDX-License-Identifier: MIT

import Foundation

/// Turns the configuration text of a Core connection into the one this phone runs.
///
/// The server never sends a private key: the phone adds its own as the first line of `[Interface]`,
/// and any `PrivateKey` line the server sends anyway is dropped. Per-app lines are dropped too:
/// they mean nothing on iOS and the engine's parser refuses them. The result holds the private key:
/// never log it.
enum RouteConfig {
    private static let dropped: Set<String> = ["privatekey", "excludedapplications", "includedapplications"]

    static func build(serverConfig: String, privateKey: String) -> String {
        var lines: [String] = []
        var inInterface = false
        var inserted = false
        serverConfig.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                inInterface = trimmed.lowercased() == "[interface]"
                lines.append(line)
                if inInterface && !inserted {
                    lines.append("PrivateKey = " + privateKey)
                    inserted = true
                }
                return
            }
            let name = trimmed.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces).lowercased()
            if inInterface && dropped.contains(name) { return }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The engine's counters, from the tunnel extension's runtime configuration text.
struct TunnelStats: Equatable {
    var received: UInt64 = 0
    var sent: UInt64 = 0
    /// Unix time of the latest handshake; 0 when the server has not answered yet.
    var lastHandshake: UInt64 = 0

    /// Reads only the counters and skips every other line (the text also holds keys).
    static func parse(_ runtimeConfig: String) -> TunnelStats {
        var stats = TunnelStats()
        runtimeConfig.enumerateLines { line, _ in
            guard let separator = line.firstIndex(of: "="), let value = UInt64(line[line.index(after: separator)...]) else { return }
            switch line[..<separator] {
            case "rx_bytes": stats.received += value
            case "tx_bytes": stats.sent += value
            case "last_handshake_time_sec": stats.lastHandshake = max(stats.lastHandshake, value)
            default: break
            }
        }
        return stats
    }
}

/// Totals and speed for the VPN screen.
struct Traffic: Equatable {
    var downloaded: UInt64 = 0
    var uploaded: UInt64 = 0
    var downloadPerSecond: UInt64 = 0
    var uploadPerSecond: UInt64 = 0
}

/// Turns counter readings into speeds. Smaller counters mean the tunnel restarted between two
/// readings: that reading has no speed.
struct TrafficMeter {
    private var last: (stats: TunnelStats, at: TimeInterval)?

    /// `time` is a monotonic clock in seconds.
    mutating func sample(_ stats: TunnelStats, at time: TimeInterval) -> Traffic {
        var traffic = Traffic(downloaded: stats.received, uploaded: stats.sent)
        if let before = last, time > before.at, stats.received >= before.stats.received, stats.sent >= before.stats.sent {
            let elapsed = time - before.at
            traffic.downloadPerSecond = UInt64(Double(stats.received - before.stats.received) / elapsed)
            traffic.uploadPerSecond = UInt64(Double(stats.sent - before.stats.sent) / elapsed)
        }
        last = (stats, time)
        return traffic
    }
}
