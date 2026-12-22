/// How the year line's selection moves from the keyboard or VoiceOver.
/// `nil` means every year.
public enum YearRange {
    public enum Direction: Sendable { case earlier, later }

    /// The single year next to the selection, stopping at the archive's
    /// ends. With no selection, starts at the newest year.
    public static func step(_ current: ClosedRange<Int>?, _ direction: Direction,
                            in archive: ClosedRange<Int>) -> ClosedRange<Int> {
        guard let current else { return archive.upperBound...archive.upperBound }
        let year = direction == .earlier ? current.lowerBound - 1 : current.upperBound + 1
        let y = min(max(year, archive.lowerBound), archive.upperBound)
        return y...y
    }

    /// The selection with one more year at one end, stopping at the
    /// archive's ends. With no selection, starts at the newest year.
    public static func widen(_ current: ClosedRange<Int>?, _ direction: Direction,
                             in archive: ClosedRange<Int>) -> ClosedRange<Int> {
        guard let current else { return archive.upperBound...archive.upperBound }
        switch direction {
        case .earlier:
            return min(current.lowerBound, max(current.lowerBound - 1, archive.lowerBound))...current.upperBound
        case .later:
            return current.lowerBound...max(current.upperBound, min(current.upperBound + 1, archive.upperBound))
        }
    }
}
