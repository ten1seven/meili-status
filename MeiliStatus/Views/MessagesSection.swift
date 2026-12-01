import SwiftUI

struct MessagesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardLabel("Messages")
                Spacer()
                if !model.messages.isEmpty {
                    Text("\(model.messages.count)").font(.system(size: 11)).foregroundStyle(CardTheme.tertiary)
                }
            }
            if model.messages.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("No incidents, usage warnings, or failed tasks.")
                        .font(.system(size: 12))
                        .foregroundStyle(CardTheme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardPanel(cornerRadius: 12, padding: 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, message in
                        if index > 0 { CardHairline().padding(.vertical, 10) }
                        MessageRow(message: message)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardPanel(cornerRadius: 16, padding: 14)
            }
        }
    }
}

struct MessageRow: View {
    @Environment(\.openURL) private var openURL
    let message: StatusMessage

    private var tint: Color {
        switch message.kind {
        case .incident: return .orange
        case .maintenance: return .blue
        case .project: return .red
        case .usage: return CardTheme.warning
        case .tasks: return CardTheme.danger
        case .error: return CardTheme.secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: message.kind.symbol)
                .foregroundStyle(tint)
                .frame(width: 16)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                    Spacer()
                    if let date = message.date {
                        Text(Formatting.relativeString(date)).font(.system(size: 10)).foregroundStyle(CardTheme.tertiary)
                    }
                }
                if let detail = message.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(CardTheme.secondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let url = message.url { openURL(url) } }
        .help(message.url?.absoluteString ?? "")
    }
}
