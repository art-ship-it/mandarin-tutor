import CommonCrypto
import Foundation

enum PINHasher {
    private static let saltLength = 16
    private static let digestLength = 32
    private static let rounds: UInt32 = 120_000

    static func makeSalt() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<saltLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    static func digest(pin: String, salt: Data) throws -> Data {
        let password = Array(pin.utf8)
        guard !password.isEmpty, !salt.isEmpty else {
            throw PINError.derivationFailed
        }

        var output = [UInt8](repeating: 0, count: digestLength)
        let status = password.withUnsafeBufferPointer { passwordBuffer in
            salt.withUnsafeBytes { saltBuffer in
                output.withUnsafeMutableBufferPointer { outputBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: passwordBuffer.count) { $0 },
                        passwordBuffer.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress!,
                        saltBuffer.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        rounds,
                        outputBuffer.baseAddress!,
                        outputBuffer.count
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw PINError.derivationFailed
        }
        return Data(output)
    }

    static func matches(_ candidate: Data, digest: Data) -> Bool {
        guard candidate.count == digest.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(candidate, digest) {
            difference |= left ^ right
        }
        return difference == 0
    }
}

enum PINError: LocalizedError {
    case derivationFailed

    var errorDescription: String? {
        "The PIN could not be secured. Please try again."
    }
}
