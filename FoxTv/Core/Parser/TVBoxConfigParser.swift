import Foundation

enum TVBoxConfigError: LocalizedError {
    case invalidData
    case htmlPageReturned
    case jsonParseFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidData:
            return "无法识别的配置数据格式"
        case .htmlPageReturned:
            return "返回了网页而非配置 JSON，请确认配置拉取 UA 为 okhttp/3.12.13"
        case .jsonParseFailed(let detail):
            return "配置 JSON 解析失败：\(detail)"
        }
    }
}

/// TVBox 配置解析器
/// 支持：
/// 1. 饭太硬图片伪装格式（JPEG/PNG 尾部携带 `[A-Za-z0-9]{8}**` + Base64）
/// 2. 直接 Base64 编码 JSON
/// 3. 带 `//` 单行注释、`/* */` 多行注释、尾逗号的宽松 JSON
enum TVBoxConfigParser {

    /// 从远程 URL 拉取并解析 TVBox 配置（自动使用配置拉取轨道 UA，默认 okhttp/3.12.13）
    static func fetchAndParse(urlString: String) async throws -> TVBoxConfig {
        let (data, http) = try await DualTrackNetwork.shared.fetchData(urlString: urlString, track: .configFetch)
        guard (200..<400).contains(http.statusCode) else {
            throw TVBoxConfigError.jsonParseFailed("HTTP \(http.statusCode)，大小 \(data.count) 字节")
        }
        return try parse(data: data, statusCode: http.statusCode)
    }

    /// 解析原始二进制配置数据
    static func parse(data: Data, statusCode: Int = 200) throws -> TVBoxConfig {
        guard !data.isEmpty else { throw TVBoxConfigError.invalidData }

        // 1. 遍历所有 `[A-Za-z0-9]{8}**` 标记，只有包含 sites/lives 且能成功解析为 TVBoxConfig 时才返回
        if let parsed = extractAndParseDisguisedBase64JSON(from: data) {
            return parsed
        }

        // 严禁在 Base64 解码失败时把 JPEG / PNG / GIF 图片二进制直接扔给 JSONSerialization
        let head = [UInt8](data.prefix(4))
        let isJPEG = head.count >= 2 && head[0] == 0xFF && head[1] == 0xD8
        let isPNG  = head.count >= 4 && head[0] == 0x89 && head[1] == 0x50 && head[2] == 0x4E && head[3] == 0x47
        let isGIF  = head.count >= 3 && head[0] == 0x47 && head[1] == 0x49 && head[2] == 0x46
        if isJPEG || isPNG || isGIF {
            throw TVBoxConfigError.jsonParseFailed("图片伪装配置解码失败（HTTP \(statusCode)，\(data.count) 字节，预览：\(previewText(from: data))）")
        }

        // 2. 转 UTF-8 文本尝试常规 / 宽松解析
        let rawText = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.lowercased().hasPrefix("<!doctype html") || trimmed.lowercased().hasPrefix("<html") {
            throw TVBoxConfigError.htmlPageReturned
        }

        // 3. 纯 Base64 字符串
        if !trimmed.hasPrefix("{"), let b64Data = Data(base64Encoded: trimmed, options: .ignoreUnknownCharacters) {
            let b64Text = String(decoding: b64Data, as: UTF8.self)
            if (b64Text.contains("\"sites\"") || b64Text.contains("\"lives\"")),
               let parsed = try? parseLooseJSON(extractOuterJSONObject(b64Text)) {
                return parsed
            }
        }

        do {
            return try parseLooseJSON(extractOuterJSONObject(trimmed))
        } catch {
            throw TVBoxConfigError.jsonParseFailed("\(error.localizedDescription)（HTTP \(statusCode)，\(data.count) 字节，预览：\(previewText(from: data))）")
        }
    }

    /// 遍历所有 `[A-Za-z0-9]{8}**` 匹配位置：清洗 Base64、补齐 padding、截取首个 `{` 至末个 `}`，
    /// 必须包含 `"sites"` 或 `"lives"` 且 `try? parseLooseJSON` 校验通过才返回，否则继续尝试下一处 `**`。
    static func extractAndParseDisguisedBase64JSON(from data: Data) -> TVBoxConfig? {
        let bytes = [UInt8](data)
        guard bytes.count > 16 else { return nil }

        for idx in 8..<(bytes.count - 2) {
            if bytes[idx] == 0x2A && bytes[idx + 1] == 0x2A {
                var validPrefix = true
                for p in (idx - 8)..<idx {
                    let b = bytes[p]
                    let isAlphaNum = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
                    if !isAlphaNum {
                        validPrefix = false
                        break
                    }
                }
                guard validPrefix else { continue }

                var cleanBytes: [UInt8] = []
                cleanBytes.reserveCapacity(bytes.count - (idx + 2))
                for b in bytes[(idx + 2)...] {
                    let isB64 = (b >= 65 && b <= 90) ||
                                (b >= 97 && b <= 122) ||
                                (b >= 48 && b <= 57) ||
                                b == 43 || b == 47 || b == 61 // + / =
                    if isB64 {
                        cleanBytes.append(b)
                    }
                }
                guard cleanBytes.count >= 16 else { continue }

                let rem = cleanBytes.count % 4
                if rem != 0 {
                    cleanBytes.append(contentsOf: repeatElement(UInt8(61), count: 4 - rem))
                }

                let payloadStr = String(decoding: cleanBytes, as: UTF8.self)
                guard let decodedData = Data(base64Encoded: payloadStr, options: .ignoreUnknownCharacters) else {
                    continue
                }
                let decodedText = String(decoding: decodedData, as: UTF8.self)
                guard decodedText.contains("\"sites\"") || decodedText.contains("\"lives\"") else {
                    continue
                }
                let candidate = extractOuterJSONObject(decodedText)
                if let config = try? parseLooseJSON(candidate) {
                    return config
                }
            }
        }
        return nil
    }

    /// 截取第一个 `{` 到最后一个 `}` 之间的纯 JSON 片段，剔除首尾任何可能残留的不可见字符或乱码
    private static func extractOuterJSONObject(_ text: String) -> String {
        guard let first = text.firstIndex(of: "{"),
              let last = text.lastIndex(of: "}"),
              first < last else {
            return text
        }
        return String(text[first...last])
    }

    /// 生成前 80 字符可读诊断预览
    private static func previewText(from data: Data) -> String {
        let prefix = data.prefix(80)
        let text = String(decoding: prefix, as: UTF8.self)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return String(text.prefix(80))
    }

    /// 宽松 JSON 解析（剥离 BOM、// 注释、/* */ 注释及非法尾逗号）
    static func parseLooseJSON(_ raw: String) throws -> TVBoxConfig {
        let withoutBOM = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        let cleaned = stripJSONCommentsAndTrailingCommas(withoutBOM)
        guard let jsonData = cleaned.data(using: .utf8) else {
            throw TVBoxConfigError.invalidData
        }

        guard let root = try JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed]) as? [String: Any] else {
            throw TVBoxConfigError.jsonParseFailed("根节点不是 JSON 对象")
        }

        let spider = root["spider"] as? String
        let wallpaper = root["wallpaper"] as? String
        let logo = root["logo"] as? String

        // 解析 hosts（支持 ["a=b", "c=d"] 或 {"a": "b"}）
        var hostsMap: [String: String] = [:]
        if let hostsArr = root["hosts"] as? [String] {
            for entry in hostsArr {
                let parts = entry.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    hostsMap[String(parts[0]).trimmingCharacters(in: .whitespaces).lowercased()] =
                        String(parts[1]).trimmingCharacters(in: .whitespaces)
                }
            }
        } else if let hostsDict = root["hosts"] as? [String: String] {
            for (k, v) in hostsDict {
                hostsMap[k.lowercased()] = v
            }
        }

        // 解析 sites
        var sites: [TVBoxSite] = []
        if let rawSites = root["sites"] as? [[String: Any]] {
            for item in rawSites {
                guard let key = item["key"] as? String, !key.isEmpty else { continue }
                let name = (item["name"] as? String) ?? key
                let type = parseInt(item["type"]) ?? 3
                let api = (item["api"] as? String) ?? ""
                let searchable = (parseInt(item["searchable"]) ?? 1) != 0
                let quickSearch = (parseInt(item["quickSearch"]) ?? 0) != 0
                let changeable = (parseInt(item["changeable"]) ?? 1) != 0
                let playerType = parseInt(item["playerType"])
                let timeout = parseInt(item["timeout"])
                let ua = item["ua"] as? String

                var extString: String?
                var extDict: [String: String]?
                if let s = item["ext"] as? String {
                    extString = s
                } else if let dict = item["ext"] as? [String: Any] {
                    var strDict: [String: String] = [:]
                    for (dk, dv) in dict {
                        strDict[dk] = "\(dv)"
                    }
                    extDict = strDict
                    if let d = try? JSONSerialization.data(withJSONObject: dict),
                       let s = String(data: d, encoding: .utf8) {
                        extString = s
                    }
                }

                var headers: [String: String]?
                if let h = item["header"] as? [String: Any] {
                    var mapped: [String: String] = [:]
                    for (hk, hv) in h { mapped[hk] = "\(hv)" }
                    headers = mapped
                } else if let h = item["headers"] as? [String: Any] {
                    var mapped: [String: String] = [:]
                    for (hk, hv) in h { mapped[hk] = "\(hv)" }
                    headers = mapped
                }

                sites.append(TVBoxSite(
                    key: key,
                    name: name,
                    type: type,
                    api: api,
                    ext: extString,
                    extDict: extDict,
                    searchable: searchable,
                    quickSearch: quickSearch,
                    changeable: changeable,
                    playerType: playerType,
                    timeout: timeout,
                    ua: ua,
                    headers: headers
                ))
            }
        }

        // 解析 lives
        var lives: [TVBoxLiveSource] = []
        if let rawLives = root["lives"] as? [[String: Any]] {
            for item in rawLives {
                guard let url = item["url"] as? String, !url.isEmpty else { continue }
                let name = (item["name"] as? String) ?? "直播源"
                let type = parseInt(item["type"]) ?? 0
                let ua = item["ua"] as? String
                let playerType = parseInt(item["playerType"])
                let timeout = parseInt(item["timeout"])
                let epg = item["epg"] as? String
                lives.append(TVBoxLiveSource(
                    name: name,
                    type: type,
                    url: url,
                    ua: ua,
                    playerType: playerType,
                    timeout: timeout,
                    epg: epg
                ))
            }
        }

        // 解析 parses
        var parses: [TVBoxParse] = []
        if let rawParses = root["parses"] as? [[String: Any]] {
            for item in rawParses {
                guard let url = item["url"] as? String, !url.isEmpty else { continue }
                let name = (item["name"] as? String) ?? "解析"
                let type = parseInt(item["type"]) ?? 0
                parses.append(TVBoxParse(name: name, type: type, url: url))
            }
        }

        return TVBoxConfig(
            spider: spider,
            wallpaper: wallpaper,
            logo: logo,
            sites: sites,
            lives: lives,
            hosts: hostsMap,
            parses: parses
        )
    }

    private static func parseInt(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    /// 状态机剥离 JSON 中的 // 与 /* */ 注释，避免误删 URL 中的 http://
    static func stripJSONCommentsAndTrailingCommas(_ input: String) -> String {
        let chars = Array(input)
        var out = ""
        out.reserveCapacity(chars.count)

        var i = 0
        var inString = false
        var escaped = false

        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
                i += 1
                continue
            }

            if c == "\"" {
                inString = true
                out.append(c)
                i += 1
                continue
            }

            // 单行注释 //
            if c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                i += 2
                while i < chars.count && chars[i] != "\n" && chars[i] != "\r" {
                    i += 1
                }
                continue
            }

            // 多行注释 /* ... */
            if c == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                    i += 1
                }
                i += 2
                continue
            }

            out.append(c)
            i += 1
        }

        // 移除对象或数组末尾的多余逗号 `,}` / `,]`
        let regex = try? NSRegularExpression(pattern: #",\s*([}\]])"#)
        let range = NSRange(out.startIndex..., in: out)
        if let regex {
            return regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "$1")
        }
        return out
    }
}
