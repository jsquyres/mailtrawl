import Testing
@testable import MailTrawlCore

struct YearRangeTests {
    let archive = 2017...2026

    @Test func stepping() {
        #expect(YearRange.step(nil, .earlier, in: archive) == 2026...2026)
        #expect(YearRange.step(nil, .later, in: archive) == 2026...2026)
        #expect(YearRange.step(2024...2024, .earlier, in: archive) == 2023...2023)
        #expect(YearRange.step(2024...2024, .later, in: archive) == 2025...2025)
        // From a range, to the year just outside the end you move towards.
        #expect(YearRange.step(2020...2022, .earlier, in: archive) == 2019...2019)
        #expect(YearRange.step(2020...2022, .later, in: archive) == 2023...2023)
    }

    @Test func steppingStopsAtTheEnds() {
        #expect(YearRange.step(2017...2017, .earlier, in: archive) == 2017...2017)
        #expect(YearRange.step(2020...2026, .later, in: archive) == 2026...2026)
        // Dates typed by hand can lie outside the archive.
        #expect(YearRange.step(1999...1999, .earlier, in: archive) == 2017...2017)
    }

    @Test func widening() {
        #expect(YearRange.widen(nil, .earlier, in: archive) == 2026...2026)
        #expect(YearRange.widen(2024...2024, .earlier, in: archive) == 2023...2024)
        #expect(YearRange.widen(2024...2024, .later, in: archive) == 2024...2025)
        #expect(YearRange.widen(2017...2018, .earlier, in: archive) == 2017...2018)
        #expect(YearRange.widen(2025...2026, .later, in: archive) == 2025...2026)
        #expect(YearRange.widen(1999...1999, .earlier, in: archive) == 1999...1999)
        #expect(YearRange.widen(2030...2030, .later, in: archive) == 2030...2030)
    }
}
