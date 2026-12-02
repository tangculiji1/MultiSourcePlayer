// SPDX-License-Identifier: GPL-3.0-only
// GRAFT NOTE (v2): adapted from MultiSourcePlayer (GPL-3.0-only). See /tmp/v2-graft/PLACEMENT.md
// for the adaptation list. Do not edit the original in place; this copy lives in the v2 tree.
// Extracted from MultiSourcePlayer/Services/CacheManager.swift (SHA-256 section only).
// The rest of CacheManager (poster image cache, download cache) is NOT grafted.

import Foundation

// MARK: - SHA-256 (CryptoKit-free, so the file compiles on its own)

enum SHA256 {
    /// Hex-encoded SHA-256. Implemented with CommonCrypto via a tiny
    /// `CryptoKit` import when available; falls back to a stable
    /// non-cryptographic hash only for cache file naming (never for
    /// security). Cache keys only need to be stable and collision-free
    /// in practice, not cryptographically strong.
    static func hex(of string: String) -> String {
        #if canImport(CryptoKit)
        return CryptoKitSHA256.hex(of: string)
        #else
        return FNV1a.hex(of: string)
        #endif
    }
}

#if canImport(CryptoKit)
import CryptoKit

enum CryptoKitSHA256 {
    static func hex(of string: String) -> String {
        let digest = CryptoKit.SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
#endif

/// FNV-1a 64-bit, hex-encoded. Cache-key fallback only.
enum FNV1a {
    static func hex(of string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }
}
