import Foundation

/// 主封面固定，配图按会话种子稳定随机；不读取文件、不改封面偏好。
nonisolated enum FolderCoverSelection {
    static func rank(_ key: String, seed: UInt64) -> UInt64 {
        var value = seed ^ 14_695_981_039_346_656_037
        for byte in key.utf8 { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 }
        return value
    }
    static func urls(primary: URL?, candidates: [URL], seed: UInt64) -> [URL] {
        choose(primary: primary, candidates: candidates, seed: seed, key: { $0.absoluteString })
    }
    static func workIDs(primary: UUID?, candidates: [UUID], seed: UInt64) -> [UUID] {
        choose(primary: primary, candidates: candidates, seed: seed, key: { $0.uuidString })
    }
    private static func choose<Value: Hashable>(primary: Value?, candidates: [Value], seed: UInt64, key: (Value) -> String) -> [Value] {
        guard let main = primary ?? candidates.first else { return [] }
        var seen: Set<Value> = [main]
        let others = candidates.filter { seen.insert($0).inserted }.sorted {
            let left = rank(key($0), seed: seed), right = rank(key($1), seed: seed)
            return left == right ? key($0) < key($1) : left < right
        }
        return [main] + others.prefix(2)
    }
}
