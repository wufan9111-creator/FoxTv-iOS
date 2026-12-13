import Foundation

/// 直播源解析器：支持标准 M3U (#EXTM3U / #EXTINF) 与国内 TVBox TXT 直播格式 (#genre#)
enum LiveM3UParser {

    static func fetchChannels(from source: TVBoxLiveSource) async throws -> [LiveChannel] {
        let text = try await DualTrackNetwork.shared.fetchText(
            urlString: source.url,
            track: .mediaOrSite,
            siteUA: source.ua,
            timeout: source.timeout.map(TimeInterval.init)
        )
        return parse(text: text, defaultUA: source.ua)
    }

    static func parse(text: String, defaultUA: String? = nil) -> [LiveChannel] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        if text.contains("#EXTINF") {
            return parseM3U(lines: lines, defaultUA: defaultUA)
        } else {
            return parseTXT(lines: lines, defaultUA: defaultUA)
        }
    }

    private static func parseM3U(lines: [String], defaultUA: String?) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var pendingName = ""
        var pendingGroup = "默认分组"
        var pendingLogo: String?
        var pendingUA: String?

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF:") {
                pendingGroup = extractAttribute("group-title", from: line) ?? "默认分组"
                pendingLogo = extractAttribute("tvg-logo", from: line)
                pendingUA = extractAttribute("http-user-agent", from: line)
                if let comma = line.lastIndex(of: ",") {
                    pendingName = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                } else {
                    pendingName = "频道"
                }
            } else if line.hasPrefix("#EXTVLCOPT:http-user-agent=") {
                pendingUA = String(line.dropFirst("#EXTVLCOPT:http-user-agent=".count))
            } else if !line.hasPrefix("#") && (line.hasPrefix("http://") || line.hasPrefix("https://") || line.hasPrefix("rtmp://")) {
                let name = pendingName.isEmpty ? "直播频道" : pendingName
                channels.append(LiveChannel(
                    name: name,
                    group: pendingGroup.isEmpty ? "默认分组" : pendingGroup,
                    url: line,
                    logo: pendingLogo,
                    ua: pendingUA ?? defaultUA
                ))
                pendingName = ""
                pendingUA = nil
            }
        }
        return channels
    }

    private static func parseTXT(lines: [String], defaultUA: String?) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var currentGroup = "默认分组"

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }

            if line.contains(",#genre#") {
                currentGroup = line.components(separatedBy: ",#genre#").first?.trimmingCharacters(in: .whitespaces) ?? "默认分组"
                continue
            }

            let parts = line.split(separator: ",", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let urls = String(parts[1]).components(separatedBy: "#")
            for u in urls {
                let url = u.trimmingCharacters(in: .whitespaces)
                if url.hasPrefix("http://") || url.hasPrefix("https://") {
                    channels.append(LiveChannel(
                        name: name,
                        group: currentGroup,
                        url: url,
                        logo: nil,
                        ua: defaultUA
                    ))
                }
            }
        }
        return channels
    }

    private static func extractAttribute(_ key: String, from line: String) -> String? {
        let pattern = #"\#(key)="([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let val = String(line[range]).trimmingCharacters(in: .whitespaces)
        return val.isEmpty ? nil : val
    }
}
