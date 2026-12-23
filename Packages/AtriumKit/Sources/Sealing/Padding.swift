/// Padmé padding with a 64-byte minimum, which hides a value's exact size (ADR 0017, "Hiding sizes").
///
/// Padmé (Nikitin et al., "Reducing Metadata Leakage from Encrypted Files and Communication with PURBs",
/// 2019) rounds a length up so it keeps only about log₂(log₂ n) + 1 significant bits. Above the minimum,
/// a padded size shows the real size only to within about 3–12%, and costs at most 12% more space.
enum Padding {
    /// Every padded value is at least this long, so short values all look alike.
    static let minimumLength = 64

    /// The length that `length` bytes are padded to. It's never less than `length`.
    static func paddedLength(_ length: Int) -> Int {
        guard length > minimumLength else { return minimumLength }
        let exponent = floorLog2(length)
        let keptBits = floorLog2(exponent) + 1
        let mask = (1 << (exponent - keptBits)) - 1
        return (length + mask) & ~mask
    }

    /// ⌊log₂ n⌋, for n > 0.
    private static func floorLog2(_ n: Int) -> Int {
        Int.bitWidth - 1 - n.leadingZeroBitCount
    }
}
