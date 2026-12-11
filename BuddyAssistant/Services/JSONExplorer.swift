import Foundation

/// 在任意嵌套 JSON 结构中按字段名查找值 (大小写/下划线不敏感)。
/// 用于容错解析平台返回 —— 接口字段可能调整, 不让解析崩溃。
enum JSONExplorer {
    static func parse(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data)
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "_", with: "")
    }

    /// 精确匹配优先, 其次子串匹配
    static func find(_ root: Any, names: [String]) -> Any? {
        var exact: Any?
        var partial: Any?
        walk(root) { key, value in
            guard let key else { return }
            let k = normalize(key)
            for n in names {
                let t = normalize(n)
                if k == t {
                    if exact == nil { exact = value }
                } else if k.contains(t) {
                    if partial == nil { partial = value }
                }
            }
        }
        return exact ?? partial
    }

    static func walk(_ node: Any, _ visit: (String?, Any) -> Void) {
        if let dict = node as? [String: Any] {
            for (k, v) in dict {
                visit(k, v)
                walk(v, visit)
            }
        } else if let array = node as? [Any] {
            for v in array { walk(v, visit) }
        }
    }

    static func asBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            switch s.lowercased() {
            case "true", "1", "yes", "y": return true
            case "false", "0", "no", "n": return false
            default: return nil
            }
        }
        return nil
    }

    static func asInt(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    static func asString(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    static func prettyJSON(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: pretty, encoding: .utf8) {
            return text
        }
        return String(data: data, encoding: .utf8) ?? "<非 UTF-8 数据>"
    }
}
