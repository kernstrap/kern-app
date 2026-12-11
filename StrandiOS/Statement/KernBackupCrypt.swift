import Foundation
import CryptoKit

//
//   "KERNENC1" | per chunk: UInt32 big-endian length, then the sealed box (12-byte nonce, ciphertext, 16-byte tag)
//
// Each chunk is sealed with its index and whether it is the last as additional data, so chunks cannot be
// reordered, dropped or the file cut short without decryption failing.
//
// Kern 1.1.12: "KERNENC2" adds a random 16-byte file id after the magic, and every chunk's additional data carries
// it, so chunks of two backups cannot be put together into one that still opens. A decrypter should read both.
//
//   "KERNENC2" | file id (16 random bytes) | per chunk: UInt32 big-endian length, then the sealed box
enum KernBackupCrypt {
    static let magic = Data("KERNENC2".utf8)
    static let chunk = 4 << 20

    static var key: SymmetricKey? {
        guard let text = Bundle.main.infoDictionary?["KernBackupKey"] as? String, !text.hasPrefix("$("),
              let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), raw.count == 32
        else { return nil }
        return SymmetricKey(data: raw)
    }

    static func additionalData(fileId: Data, index: UInt64, last: Bool) -> Data {
        var data = magic
        data.append(fileId)
        withUnsafeBytes(of: index.bigEndian) { data.append(contentsOf: $0) }
        data.append(last ? 1 : 0)
        return data
    }

    /// Writes `source` encrypted to `destination`.
    static func encrypt(_ source: URL, to destination: URL, key: SymmetricKey) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.intValue ?? 0
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.write(contentsOf: magic)
        let fileId = SymmetricKey(size: .init(bitCount: 128)).withUnsafeBytes { Data($0) }   // 16 random bytes
        try output.write(contentsOf: fileId)
        var index: UInt64 = 0
        var done = 0
        repeat {
            let plain = try input.read(upToCount: chunk) ?? Data()
            done += plain.count
            let last = done >= size
            let sealed = try AES.GCM.seal(plain, using: key,
                                          authenticating: additionalData(fileId: fileId, index: index, last: last)).combined!
            var length = UInt32(sealed.count).bigEndian
            try output.write(contentsOf: Data(bytes: &length, count: 4))
            try output.write(contentsOf: sealed)
            index += 1
            if last { break }
        } while true
    }
}
