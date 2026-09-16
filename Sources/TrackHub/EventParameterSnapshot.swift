import Foundation

/// Validates and detaches caller-owned JSON containers before background work.
/// In particular, JSONSerialization must never receive cyclic Foundation data.
enum EventParameterSnapshot {
    static func copy(_ input: [String: Any]) -> [String: Any]? {
        try? Copier().copy(input as NSDictionary, depth: 0) as? [String: Any]
    }

    private enum Invalid: Error { case payload }
    private final class Copier {
        var nodes = 2048
        var bytes = 64 * 1024
        var ancestors = Set<ObjectIdentifier>()
        func charge(_ count: Int) throws {
            guard count <= bytes else { throw Invalid.payload }
            bytes -= count
        }
        func string(_ value: NSString) throws -> String {
            guard value.length <= bytes else { throw Invalid.payload }
            let encoded = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
            try charge(encoded.count)
            return value as String
        }
        func copy(_ value: AnyObject, depth: Int) throws -> Any {
            guard depth <= 16, nodes > 0 else { throw Invalid.payload }
            nodes -= 1
            if value is NSNull { try charge(4); return NSNull() }
            if let text = value as? NSString { return try string(text) }
            if let number = value as? NSNumber {
                guard number.doubleValue.isFinite else { throw Invalid.payload }
                let encoded = try JSONSerialization.data(withJSONObject: number, options: .fragmentsAllowed)
                try charge(encoded.count)
                return number.copy() as Any
            }
            let identity = ObjectIdentifier(value)
            guard ancestors.insert(identity).inserted else { throw Invalid.payload }
            defer { ancestors.remove(identity) }
            try charge(2)
            if let dictionary = value as? NSDictionary {
                guard dictionary.count <= nodes else { throw Invalid.payload }
                var result: [String: Any] = [:]
                for key in dictionary.keyEnumerator() {
                    guard let key = key as? NSString,
                          let item = dictionary.object(forKey: key) else { throw Invalid.payload }
                    try charge(2)
                    result[try string(key)] = try copy(item as AnyObject, depth: depth + 1)
                }
                return result
            }
            if let array = value as? NSArray {
                guard array.count <= nodes else { throw Invalid.payload }
                var result: [Any] = []
                for index in 0..<array.count {
                    try charge(1)
                    result.append(try copy(array.object(at: index) as AnyObject, depth: depth + 1))
                }
                return result
            }
            throw Invalid.payload
        }
    }
}
