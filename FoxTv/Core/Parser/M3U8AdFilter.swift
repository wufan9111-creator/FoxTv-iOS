import Foundation

/// 智能 M3U8 插播广告过滤引擎
/// 完整移植自 m3u8AdFilter.ts：
/// 1. 按 `#EXT-X-DISCONTINUITY` 将分片流划分为逻辑区块；
/// 2. 结合区块总时长、分片数、目录/路径前缀相似度、广告关键词特征，剔除插播广告区块；
/// 3. 保留完整的 `#EXT-X-KEY` 加密上下文，避免 AES-128 正片解密失败或花屏；
/// 4. 内置 50% 安全兜底，防止误伤正常正片。
enum M3U8AdFilter {

    private struct Segment {
        let metaLines: [String]
        let uri: String
        let duration: Double
        let keyLine: String?
    }

    private struct Block {
        let segments: [Segment]
        let totalDuration: Double
        let pathPrefix: String
    }

    private static let adPathPatterns: [NSRegularExpression] = {
        let patterns = [
            #"(?:^|[/_-])(ad|ads|adv|advert|advertisement|adjump|adts|promo|sponsor)(?:[/_.-]|$)"#,
            #"/guanggao/"#,
            #"/commercial/"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    static func filter(_ m3u8Content: String, baseURL: URL? = nil) -> String {
        guard !m3u8Content.isEmpty else { return "" }

        // Master Playlist 不包含具体分片，仅解析绝对化后原样返回
        if m3u8Content.contains("#EXT-X-STREAM-INF") {
            return resolveRelativeURIs(in: m3u8Content, baseURL: baseURL)
        }

        let rawLines = m3u8Content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var headerLines: [String] = []
        var footerLines: [String] = []
        var blocks: [Block] = []

        var currentSegments: [Segment] = []
        var pendingMeta: [String] = []
        var activeKeyLine: String?
        var inHeader = true

        func flushBlock() {
            guard !currentSegments.isEmpty else { return }
            let totalDuration = currentSegments.reduce(0.0) { $0 + $1.duration }
            var prefixCounts: [String: Int] = [:]
            for seg in currentSegments {
                let p = extractPathPrefix(seg.uri)
                prefixCounts[p, default: 0] += 1
            }
            let dominantPrefix = prefixCounts.max(by: { $0.value < $1.value })?.key ?? ""
            blocks.append(Block(segments: currentSegments, totalDuration: totalDuration, pathPrefix: dominantPrefix))
            currentSegments = []
        }

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXT-X-ENDLIST") {
                flushBlock()
                footerLines.append(line)
                continue
            }

            if line.hasPrefix("#EXT-X-DISCONTINUITY") {
                inHeader = false
                flushBlock()
                continue
            }

            if line.hasPrefix("#EXT-X-KEY") {
                let resolvedKey = resolveKeyURI(line, baseURL: baseURL)
                activeKeyLine = resolvedKey
                if inHeader {
                    headerLines.append(resolvedKey)
                } else {
                    pendingMeta.append(resolvedKey)
                }
                continue
            }

            if line.hasPrefix("#EXTINF:") ||
               line.hasPrefix("#EXT-X-BYTERANGE") ||
               line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME") {
                inHeader = false
                pendingMeta.append(line)
                continue
            }

            if line.hasPrefix("#") {
                if inHeader {
                    headerLines.append(line)
                } else {
                    pendingMeta.append(line)
                }
                continue
            }

            inHeader = false
            let extinfLine = pendingMeta.first { $0.hasPrefix("#EXTINF:") }
            let duration = extinfLine.map(parseExtinfDuration) ?? 0
            let resolvedURI = resolveURI(line, baseURL: baseURL)

            currentSegments.append(Segment(
                metaLines: pendingMeta,
                uri: resolvedURI,
                duration: duration,
                keyLine: activeKeyLine
            ))
            pendingMeta = []
        }

        flushBlock()

        guard !blocks.isEmpty else {
            return resolveRelativeURIs(in: m3u8Content, baseURL: baseURL)
        }

        let totalMediaDuration = blocks.reduce(0.0) { $0 + $1.totalDuration }
        var globalPrefixDuration: [String: Double] = [:]
        for b in blocks {
            globalPrefixDuration[b.pathPrefix, default: 0] += b.totalDuration
        }
        let mainPrefixEntry = globalPrefixDuration.max(by: { $0.value < $1.value })
        let mainPrefix = mainPrefixEntry?.key ?? ""
        let mainPrefixDur = mainPrefixEntry?.value ?? 0

        var keptBlocks: [Block] = []
        let hasMultipleBlocks = blocks.count > 1

        for (idx, block) in blocks.enumerated() {
            let isShortInsert =
                block.totalDuration > 0 &&
                block.totalDuration <= 75 &&
                block.segments.count <= 25 &&
                totalMediaDuration > block.totalDuration * 4

            let allSuspiciousUri =
                !block.segments.isEmpty &&
                block.segments.allSatisfy { isSuspiciousAdUri($0.uri) }

            let prefixMismatch =
                !mainPrefix.isEmpty &&
                block.pathPrefix != mainPrefix &&
                mainPrefixDur > totalMediaDuration * 0.65

            // 规则 1：明确命中广告路径特征的区块
            if allSuspiciousUri && totalMediaDuration > block.totalDuration * 2 {
                continue
            }

            // 规则 2：多区块短插播且路径前缀与主正片不同
            if hasMultipleBlocks && isShortInsert && prefixMismatch {
                continue
            }

            // 规则 3：正片中间极短插播（<= 45s 且 <= 15 片）
            let isMiddleBlock = idx > 0 && idx < blocks.count - 1
            if hasMultipleBlocks && isMiddleBlock &&
               block.totalDuration <= 45 && block.segments.count <= 15 &&
               totalMediaDuration > 300 {
                continue
            }

            let cleanSegments = block.segments.filter { seg in
                if isSuspiciousAdUri(seg.uri) { return false }
                if seg.duration > 0 && seg.duration < 0.25 && hasMultipleBlocks { return false }
                return true
            }

            if !cleanSegments.isEmpty {
                keptBlocks.append(Block(
                    segments: cleanSegments,
                    totalDuration: cleanSegments.reduce(0.0) { $0 + $1.duration },
                    pathPrefix: block.pathPrefix
                ))
            }
        }

        // 安全兜底：误删过多则回退原样
        let originalSegCount = blocks.reduce(0) { $0 + $1.segments.count }
        let keptSegCount = keptBlocks.reduce(0) { $0 + $1.segments.count }
        if keptSegCount == 0 || Double(keptSegCount) < Double(originalSegCount) * 0.5 {
            return resolveRelativeURIs(in: m3u8Content, baseURL: baseURL)
        }

        var output = headerLines
        var lastEmittedKey = headerLines.last { $0.hasPrefix("#EXT-X-KEY") }

        for (bIdx, block) in keptBlocks.enumerated() {
            if bIdx > 0 {
                output.append("#EXT-X-DISCONTINUITY")
            }
            for seg in block.segments {
                let hasInlineKey = seg.metaLines.contains { $0.hasPrefix("#EXT-X-KEY") }
                if let keyLine = seg.keyLine, keyLine != lastEmittedKey, !hasInlineKey {
                    output.append(keyLine)
                    lastEmittedKey = keyLine
                }
                for meta in seg.metaLines {
                    if meta.hasPrefix("#EXT-X-KEY") {
                        if meta == lastEmittedKey { continue }
                        lastEmittedKey = meta
                    }
                    output.append(meta)
                }
                output.append(seg.uri)
            }
        }

        output.append(contentsOf: footerLines)
        return output.joined(separator: "\n")
    }

    private static func extractPathPrefix(_ uri: String) -> String {
        let clean = uri.components(separatedBy: "?").first?.components(separatedBy: "#").first ?? uri
        if let lastSlash = clean.lastIndex(of: "/") {
            return String(clean[...lastSlash])
        }
        return clean.replacingOccurrences(of: #"\d+\.[a-zA-Z0-9]+$"#, with: "", options: .regularExpression)
    }

    private static func isSuspiciousAdUri(_ uri: String) -> Bool {
        let range = NSRange(uri.startIndex..., in: uri)
        return adPathPatterns.contains { $0.firstMatch(in: uri, options: [], range: range) != nil }
    }

    private static func parseExtinfDuration(_ line: String) -> Double {
        let body = line.dropFirst("#EXTINF:".count)
        let numStr = body.split(separator: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        return Double(numStr) ?? 0
    }

    private static func resolveURI(_ uri: String, baseURL: URL?) -> String {
        guard let baseURL else { return uri }
        if uri.hasPrefix("http://") || uri.hasPrefix("https://") {
            return uri
        }
        return URL(string: uri, relativeTo: baseURL)?.absoluteURL.absoluteString ?? uri
    }

    private static func resolveKeyURI(_ line: String, baseURL: URL?) -> String {
        guard let baseURL,
              let range = line.range(of: #"URI="([^"]+)""#, options: .regularExpression) else {
            return line
        }
        let match = String(line[range])
        let inner = String(match.dropFirst(5).dropLast(1))
        let abs = resolveURI(inner, baseURL: baseURL)
        return line.replacingCharacters(in: range, with: "URI=\"\(abs)\"")
    }

    private static func resolveRelativeURIs(in content: String, baseURL: URL?) -> String {
        guard let baseURL else { return content }
        return content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return line }
                if trimmed.hasPrefix("#EXT-X-KEY") {
                    return resolveKeyURI(trimmed, baseURL: baseURL)
                }
                if trimmed.hasPrefix("#") { return trimmed }
                return resolveURI(trimmed, baseURL: baseURL)
            }
            .joined(separator: "\n")
    }
}
