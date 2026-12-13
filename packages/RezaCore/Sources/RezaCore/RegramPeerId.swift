import Foundation

public enum RegramPeerNamespace: UInt32, Sendable, Equatable {
    case cloudUser = 0
    case cloudGroup = 1
    case cloudChannel = 2
    case secretChat = 3
}

public enum RegramPeerIdInputKind: String, CaseIterable, Sendable {
    case auto
    case channel
    case user
    case group
    case postbox
}

public enum RegramParsedPeerId: Equatable, Sendable {
    case exact(Int64)
    case rawPositive(Int64)
}

public enum RegramPeerId {
    private static let maxCloudRawId: Int64 = 0x00ffffffffffffff

    public static func encode(namespace: RegramPeerNamespace, rawId: Int64) -> Int64? {
        guard rawId > 0, rawId <= maxCloudRawId else { return nil }
        let data = UInt64(bitPattern: rawId)
        let idLowBits = data & 0xffffffff
        let idHighBits = (data >> 32) & 0xffffffff
        let encoded = (idHighBits << 35) | (UInt64(namespace.rawValue & 0x7) << 32) | idLowBits
        return Int64(bitPattern: encoded)
    }

    public static func decode(_ peerId: Int64) -> (namespace: UInt32, rawId: Int64) {
        let data = UInt64(bitPattern: peerId)
        let namespaceBits = UInt32((data >> 32) & 0x7)
        let idLowBits = data & 0xffffffff
        let offsetIdHighBits = (data >> 35) & 0xffffffff
        let idHighBits = offsetIdHighBits << 32
        if idHighBits == 0 && namespaceBits == RegramPeerNamespace.secretChat.rawValue,
           let uint32Value = UInt32(exactly: idLowBits) {
            return (namespaceBits, Int64(Int32(bitPattern: uint32Value)))
        }
        return (namespaceBits, Int64(bitPattern: idHighBits | idLowBits))
    }

    public static func isValidPostboxPeerId(_ peerId: Int64) -> Bool {
        guard peerId != 0 else { return false }
        let data = UInt64(bitPattern: peerId)
        let legacyNamespaceBits = (data >> 32) & 0xffffffff
        let idLowBits = data & 0xffffffff
        if legacyNamespaceBits == 0x7fffffff && idLowBits == 0 {
            return false
        }
        let decoded = decode(peerId)
        guard let ns = RegramPeerNamespace(rawValue: decoded.namespace) else { return false }
        if ns == .secretChat {
            let offsetIdHighBits = (data >> 35) & 0xffffffff
            return offsetIdHighBits == 0 && Int32(exactly: decoded.rawId) != nil
        }
        guard let reencoded = encode(namespace: ns, rawId: decoded.rawId) else { return false }
        return reencoded == peerId
    }

    public static func parseStoredBlockedId(_ string: String) -> Int64? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("-100") {
            let suffix = trimmed.dropFirst(4)
            if suffix.count >= 5, suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
               let rawId = Int64(suffix), rawId > 0,
               let encoded = encode(namespace: .cloudChannel, rawId: rawId) {
                return encoded
            }
        }
        if trimmed.hasPrefix("-") {
            let suffix = trimmed.dropFirst(1)
            if !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
               let rawId = Int64(suffix), rawId > 0 {
                return encode(namespace: .cloudGroup, rawId: rawId)
            }
        }
        guard let value = Int64(trimmed), isValidPostboxPeerId(value) else { return nil }
        return value
    }

    public static func parseInput(_ string: String, kind: RegramPeerIdInputKind = .auto) -> RegramParsedPeerId? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if kind == .postbox {
            guard let value = Int64(trimmed), isValidPostboxPeerId(value) else { return nil }
            return .exact(value)
        }
        if trimmed.hasPrefix("-100") {
            let suffix = trimmed.dropFirst(4)
            if suffix.count >= 5, suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
               let rawId = Int64(suffix), rawId > 0,
               let encoded = encode(namespace: .cloudChannel, rawId: rawId) {
                return .exact(encoded)
            }
        }
        if trimmed.hasPrefix("-") {
            let suffix = trimmed.dropFirst(1)
            guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let rawId = Int64(suffix), rawId > 0,
                  let encoded = encode(namespace: .cloudGroup, rawId: rawId) else { return nil }
            return .exact(encoded)
        }
        guard trimmed.allSatisfy({ $0.isASCII && $0.isNumber }), let rawId = Int64(trimmed), rawId > 0 else { return nil }
        switch kind {
        case .channel:
            return encode(namespace: .cloudChannel, rawId: rawId).map(RegramParsedPeerId.exact)
        case .user:
            return encode(namespace: .cloudUser, rawId: rawId).map(RegramParsedPeerId.exact)
        case .group:
            return encode(namespace: .cloudGroup, rawId: rawId).map(RegramParsedPeerId.exact)
        case .auto:
            return .rawPositive(rawId)
        case .postbox:
            return isValidPostboxPeerId(rawId) ? .exact(rawId) : nil
        }
    }

    public static func formattedDisplayId(for peerId: Int64) -> String {
        let decoded = decode(peerId)
        switch decoded.namespace {
        case RegramPeerNamespace.cloudChannel.rawValue:
            return "-100\(decoded.rawId)"
        case RegramPeerNamespace.cloudGroup.rawValue:
            return "-\(decoded.rawId)"
        case RegramPeerNamespace.cloudUser.rawValue:
            return String(decoded.rawId)
        default:
            return String(peerId)
        }
    }
}
