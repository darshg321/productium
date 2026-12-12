import Foundation

extension KeyedDecodingContainer {
    /// The value at `key`, or `fallback` when it's missing or unreadable (a new or damaged field never wipes a save).
    public func lenient<T: Decodable>(_ key: Key, _ fallback: T, unread: ((Key) -> Void)? = nil) -> T {
        do { return try decodeIfPresent(T.self, forKey: key) ?? fallback } catch {
            unread?(key)
            return fallback
        }
    }

    /// The value at `key`, or nil when it's missing or unreadable.
    public func lenient<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
}

extension KeyedDecodingContainer {
    /// The array at `key` read element by element: an unreadable element is dropped (reported as "key (n of m dropped)"),
    /// the rest kept. Missing is `fallback`; not an array is `fallback`, reported as `key`.
    public func lossy<T: Decodable>(_ key: Key, _ fallback: [T], unread: ((String) -> Void)? = nil) -> [T] {
        do {
            guard let list = try decodeIfPresent(LossyArray<T>.self, forKey: key) else { return fallback }
            if list.dropped > 0 {
                unread?("\(key.stringValue) (\(list.dropped) of \(list.dropped + list.elements.count) dropped)")
            }
            return list.elements
        } catch {
            unread?(key.stringValue)
            return fallback
        }
    }
}

/// An array decoded one element at a time, keeping the readable ones.
public struct LossyArray<Element: Decodable>: Decodable {
    public var elements: [Element] = []
    public var dropped = 0

    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        while !c.isAtEnd {
            if let e = try? c.decode(Element.self) {
                elements.append(e)
                continue
            }
            dropped += 1
            if (try? c.decode(Skip.self)) == nil, (try? c.decodeNil()) != true { break }
        }
    }
}
