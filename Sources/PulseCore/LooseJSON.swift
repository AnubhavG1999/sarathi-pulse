import Foundation

public typealias JSONDict = [String: Any]

extension Dictionary where Key == String, Value == Any {
    public func str(for keys: [String]) -> String? {
        for k in keys { if let s = self[k] as? String { return s } }
        return nil
    }
    public func num(for keys: [String]) -> Double? {
        for k in keys {
            if let n = self[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
            if let s = self[k] as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)) { return d }
        }
        return nil
    }
    public func bool(for keys: [String]) -> Bool? {
        for k in keys {
            if let n = self[k] as? NSNumber { return n.boolValue }
            if let s = (self[k] as? String)?.lowercased() {
                if ["true", "yes", "1"].contains(s) { return true }
                if ["false", "no", "0"].contains(s) { return false }
            }
        }
        return nil
    }
    public func date(for keys: [String]) -> Date? {
        for k in keys { if let d = parseFlexibleDate(self[k]) { return d } }
        return nil
    }
}

/// Reads and parses a JSON file. Missing file -> `.noData`, unreadable/garbled -> `.error`.
public enum JSONLoad { case ok(Any), noData, error(String) }

public func loadJSONFile(_ url: URL) -> JSONLoad {
    guard FileManager.default.fileExists(atPath: url.path) else { return .noData }
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return .error("unreadable") }
    guard let obj = try? JSONSerialization.jsonObject(with: data) else { return .error("invalid JSON") }
    return .ok(obj)
}
