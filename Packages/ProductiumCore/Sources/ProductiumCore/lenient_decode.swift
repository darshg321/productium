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
