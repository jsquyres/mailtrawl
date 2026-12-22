import SwiftUI
import MailTrawlCore

/// The signature: the archive's years as stations on one line. A station's
/// size and the figure above it show how many messages match in that year;
/// the red stretch is the range being searched. Click a station to search
/// that year, drag across stations for a range, click the only selected
/// station again (or "All years") to clear. With keyboard focus, ← and →
/// step through the years, Shift widens the range and Escape clears it;
/// VoiceOver sees one adjustable control that does the same.
struct YearRoute: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var drag = RouteDrag.shared

    private let height: CGFloat = 66
    private let margin: CGFloat = 34

    var years: [Int] {
        guard let r = model.archiveYears else { return [] }
        return Array(r)
    }

    var body: some View {
        HStack(spacing: 0) {
            Text("YEARS")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.slate)
                .frame(width: 58, alignment: .leading)
                .padding(.leading, 16)
            GeometryReader { geo in
                route(in: geo.size)
            }
            Group {
                if model.selectedYears != nil {
                    Button { model.selectYears(nil) } label: {
                        Text("All years").underline()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink)
                    .help("Search every year again")
                } else {
                    Text("All years").foregroundStyle(Theme.slate)
                }
            }
            .font(.system(size: 11.5))
            .frame(width: 76, alignment: .trailing)
            .padding(.trailing, 16)
        }
        .frame(height: height)
        .background(Theme.ground)
        .disabled(model.formBlockedReason != nil)
        .help(model.formBlockedReason != nil
              ? "This search sets its own dates; edit them in the search above."
              : "Click a year to search it; drag across years for a range. With the keyboard: ← → to step, Shift to widen, Esc for all years.")
    }

    // MARK: Drawing

    private func x(_ i: Int, _ n: Int, _ w: CGFloat) -> CGFloat {
        n <= 1 ? w / 2 : margin + CGFloat(i) * (w - 2 * margin) / CGFloat(n - 1)
    }

    private func route(in size: CGSize) -> some View {
        let ys = years
        let n = ys.count
        let w = size.width
        let lineY: CGFloat = 34
        let maxCount = max(1, ys.map { model.yearCounts[$0] ?? 0 }.max() ?? 1)
        let shown = drag.range ?? model.selectedYears
        let active: ClosedRange<Int>? = shown ?? (ys.first.map { $0...ys.last! })
        let spacing = n > 1 ? (w - 2 * margin) / CGFloat(n - 1) : w
        let labelEvery = spacing < 30 ? 3 : spacing < 44 ? 2 : 1
        let blocked = model.formBlockedReason != nil

        return ZStack(alignment: .topLeading) {
            if n > 0 {
                // Track
                Path { p in
                    p.move(to: CGPoint(x: x(0, n, w), y: lineY))
                    p.addLine(to: CGPoint(x: x(n - 1, n, w), y: lineY))
                }
                .stroke(Theme.track, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                // Searched stretch
                if let a = active, let i0 = ys.firstIndex(of: max(a.lowerBound, ys.first!)),
                   let i1 = ys.firstIndex(of: min(a.upperBound, ys.last!)) {
                    Path { p in
                        p.move(to: CGPoint(x: x(i0, n, w), y: lineY))
                        p.addLine(to: CGPoint(x: x(i1, n, w), y: lineY))
                    }
                    .stroke(blocked ? Theme.track : Theme.signal,
                            style: StrokeStyle(lineWidth: shown == nil ? 3 : 5, lineCap: .round))
                }
                ForEach(Array(ys.enumerated()), id: \.element) { i, year in
                    let count = model.yearCounts[year] ?? 0
                    let inRange = active?.contains(year) ?? true
                    let d: CGFloat = count == 0 ? 6 : 8 + 11 * sqrt(CGFloat(count) / CGFloat(maxCount))
                    let cx = x(i, n, w)
                    Text(count == 0 ? "" : count.formatted(.number.notation(.compactName)))
                        .font(.tabular(10.5, inRange ? .semibold : .regular))
                        .foregroundStyle(inRange ? Theme.ink : Theme.slate)
                        .opacity(model.yearCountsStale ? 0.4 : 1)
                        .fixedSize()
                        .position(x: cx, y: 12)
                    Circle()
                        .fill(Theme.ground)
                        .overlay(Circle().strokeBorder(inRange && count > 0 && !blocked && !model.yearCountsStale ? Theme.signal : Theme.track,
                                                       lineWidth: 2))
                        .frame(width: d, height: d)
                        .position(x: cx, y: lineY)
                    if i % labelEvery == 0 || i == n - 1 {
                        Text(String(year))
                            .font(.tabular(10.5))
                            .foregroundStyle(Theme.slate)
                            .fixedSize()
                            .position(x: cx, y: 56)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard n > 0 else { return }
                    let a = year(at: g.startLocation.x, ys, w), b = year(at: g.location.x, ys, w)
                    drag.range = min(a, b)...max(a, b)
                }
                .onEnded { g in
                    defer { drag.range = nil }
                    guard n > 0 else { return }
                    let a = year(at: g.startLocation.x, ys, w), b = year(at: g.location.x, ys, w)
                    let r = min(a, b)...max(a, b)
                    if a == b, model.selectedYears == r {
                        model.selectYears(nil)
                    } else {
                        model.selectYears(r)
                    }
                }
        )
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 5).inset(by: 4))
        .focusable(interactions: .edit)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            move(press.key == .leftArrow ? .earlier : .later, widen: press.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.escape) {
            guard model.selectedYears != nil else { return .ignored }
            model.selectYears(nil)
            return .handled
        }
        .accessibilityRepresentation { spokenControl }
    }

    /// What VoiceOver sees in place of the drawing: a slider, the standard
    /// role for a control stepped along a line.
    private var spokenControl: some View {
        let archive = model.archiveYears ?? 0...1
        let bounds = Double(archive.lowerBound)...Double(max(archive.upperBound, archive.lowerBound + 1))
        let position = Double(model.selectedYears?.upperBound ?? archive.upperBound).clamped(to: bounds)
        return Slider(value: .constant(position), in: bounds) { Text("Years searched") }
            .accessibilityLabel("Years searched")
            .accessibilityValue(spokenSelection)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(.later)
                case .decrement: move(.earlier)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "All years") {
                if model.formBlockedReason == nil { model.selectYears(nil) }
            }
            .accessibilityAction(named: "Widen to the previous year") { move(.earlier, widen: true) }
            .accessibilityAction(named: "Widen to the next year") { move(.later, widen: true) }
    }

    /// Moves or widens the selection by a year. Does nothing at the ends of
    /// the archive, or while the query sets its own dates.
    private func move(_ direction: YearRange.Direction, widen: Bool = false) {
        guard model.formBlockedReason == nil, let archive = model.archiveYears else { return }
        let current = model.selectedYears
        let next = widen ? YearRange.widen(current, direction, in: archive)
                         : YearRange.step(current, direction, in: archive)
        if next != current { model.selectYears(next) }
    }

    /// Only the selection, not every year's count: VoiceOver repeats the
    /// value after each step.
    private var spokenSelection: String {
        if model.formBlockedReason != nil { return "Set by the search text" }
        let selected = model.selectedYears
        let count = model.yearCounts.reduce(0) { $0 + (selected?.contains($1.key) ?? true ? $1.value : 0) }
        let matches = model.yearCountsStale ? "counting" : count == 1 ? "1 match" : "\(count.formatted()) matches"
        guard let r = selected else { return "All years, \(matches)" }
        return r.count == 1 ? "\(r.lowerBound), \(matches)" : "\(r.lowerBound) to \(r.upperBound), \(matches)"
    }

    private func year(at px: CGFloat, _ ys: [Int], _ w: CGFloat) -> Int {
        let n = ys.count
        guard n > 1 else { return ys.first ?? 0 }
        let t = (px - margin) / (w - 2 * margin) * CGFloat(n - 1)
        let i = Int((t).rounded()).clamped(to: 0...(n - 1))
        return ys[i]
    }
}

/// Live drag state (kept outside the view: SwiftUI's @State needs a macro
/// this toolchain lacks).
@MainActor
final class RouteDrag: ObservableObject {
    static let shared = RouteDrag()
    @Published var range: ClosedRange<Int>?
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}
