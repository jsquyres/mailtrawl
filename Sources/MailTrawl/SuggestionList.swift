import SwiftUI
import MailTrawlCore

/// What can be put for the value being typed: names and addresses, most-used
/// first, or the answers a field such as is: or folder: takes.
struct SuggestionList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { i, s in
                SuggestionRow(suggestion: s, selected: i == model.suggestionIndex)
                    .contentShape(Rectangle())
                    .onTapGesture { model.acceptSuggestion(s) }
                    .onContinuousHover { if case .active = $0 { model.suggestionHovered(i) } }
                    .accessibilityAddTraits(i == model.suggestionIndex ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { model.acceptSuggestion(s) }
            }
            Text("↑↓ choose · Return insert · Esc close")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.slate)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rule() }
                .accessibilityHidden(true)
        }
        .frame(width: 440)
        .background(Theme.ground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.rule))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }
}

struct SuggestionRow: View {
    let suggestion: Suggestion
    let selected: Bool

    var body: some View {
        switch suggestion {
        case .address(let a): AddressRow(suggestion: a, selected: selected)
        case .choice(let c): ChoiceRow(choice: c, selected: selected)
        }
    }
}

/// One line: the answer, and at the right what it means or how many
/// messages it stands for.
private struct ChoiceRow: View {
    let choice: KeywordChoice
    let selected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(choice.value)
                .font(.tabular(13, .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(choice.count.map { $0.formatted() } ?? choice.detail)
                .font(.tabular(11.5))
                .foregroundStyle(selected ? Theme.onInk.opacity(0.72) : Theme.slate)
                .help(choice.count.map { "\($0.formatted()) messages" } ?? "")
        }
        .foregroundStyle(selected ? Theme.onInk : Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.ink : Color.clear)
        .accessibilityElement(children: .combine)
    }
}

/// A person row searches by name (every address that carries it); an address
/// row searches that one address.
private struct AddressRow: View {
    let suggestion: AddressSuggestion
    let selected: Bool

    private var primary: Color { selected ? Theme.onInk : Theme.ink }
    private var secondary: Color { selected ? Theme.onInk.opacity(0.72) : Theme.slate }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                switch suggestion.kind {
                case .person(let n):
                    Text(suggestion.name)
                        .font(.system(size: 13, weight: .semibold))
                    Text("Any of \(n) addresses with this name")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondary)
                case .contact(let n):
                    Text(suggestion.name)
                        .font(.system(size: 13, weight: .semibold))
                    Text(n == 1 ? suggestion.address : "Any of \(n) addresses on their contact card")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondary)
                case .address:
                    Text(suggestion.name.isEmpty ? suggestion.address : suggestion.name)
                        .font(.system(size: 13, weight: suggestion.name.isEmpty ? .regular : .medium))
                    if !suggestion.name.isEmpty {
                        Text(suggestion.address)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondary)
                    }
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(suggestion.count == 0 ? "no mail" : suggestion.count.formatted())
                .font(.tabular(11.5))
                .foregroundStyle(secondary)
                .help(suggestion.count == 0 ? "On a contact card; no messages yet" : "\(suggestion.count.formatted()) messages")
        }
        .foregroundStyle(primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.ink : Color.clear)
        .accessibilityElement(children: .combine)
    }
}
