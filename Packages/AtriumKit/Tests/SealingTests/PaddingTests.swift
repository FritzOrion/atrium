import Testing

@testable import Sealing

@Suite("Padding")
struct PaddingTests {
    @Test("Short values all pad to 64 bytes", arguments: [0, 1, 2, 5, 63, 64])
    func minimum(length: Int) {
        #expect(Padding.paddedLength(length) == 64)
    }

    /// From the reference implementation (see `KeyringTests.knownAnswers`).
    @Test(
        "Longer values pad with Padmé",
        arguments: [
            (65, 72), (72, 72), (73, 80), (100, 104), (127, 128), (128, 128), (129, 144), (255, 256),
            (256, 256), (300, 304), (1_200, 1_216), (5_000, 5_120), (65_535, 65_536), (65_536, 65_536),
            (65_537, 67_584), (524_287, 524_288), (524_288, 524_288),
        ]
    )
    func padme(length: Int, padded: Int) {
        #expect(Padding.paddedLength(length) == padded)
    }

    @Test("Padding never shrinks a value, is stable, keeps the order and costs at most 12%")
    func properties() {
        let lengths =
            Array(0...70_000) + Array(stride(from: 70_001, through: SealedFormat.maximumPlaintextLength, by: 97))
        var previous = 0
        let failures = lengths.filter { length in
            let padded = Padding.paddedLength(length)
            defer { previous = padded }
            return padded < length
                || Padding.paddedLength(padded) != padded
                || padded < previous
                || (length > Padding.minimumLength && (padded - length) * 100 > length * 12)
        }
        #expect(failures.isEmpty)
    }
}
