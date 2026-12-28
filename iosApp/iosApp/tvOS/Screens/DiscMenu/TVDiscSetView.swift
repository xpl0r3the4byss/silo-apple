#if os(tvOS)
import SwiftUI

/// The box of a disc set: choose a disc and it goes in, leave the disc and the
/// box is back. The set can be a movie's or a season's.
struct TVDiscSetView: View {
    let contentID: String
    let discs: [CatalogDisc]
    let onClose: () -> Void

    @State private var inserted: CatalogDisc?
    @State private var lastChosen: Int?
    @FocusState private var focused: Int?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let disc = inserted {
                if disc.discMenu == true {
                    TVDiscMenuView(fileID: disc.fileId, onClose: takeOut)
                } else {
                    PlayerView(
                        contentId: contentID,
                        preferredFileId: disc.fileId,
                        pinsVersion: true,
                        onDismissRequested: takeOut
                    )
                }
            } else {
                box
            }
        }
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 40) {
            Text(DiscSetLabel.choose)
                .font(.system(size: 57, weight: .bold))
                .foregroundStyle(.white)
            ScrollView {
                VStack(spacing: 20) {
                    ForEach(discs) { disc in
                        Button {
                            lastChosen = disc.id
                            inserted = disc
                        } label: {
                            row(disc)
                        }
                        .buttonStyle(TVSettingsRailRowStyle())
                        .focused($focused, equals: disc.id)
                        .accessibilityIdentifier("discSet.\(disc.number)")
                    }
                }
                .padding(24)
            }
            .scrollClipDisabled()
        }
        .frame(maxWidth: 1100, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 90)
        .defaultFocus($focused, lastChosen ?? discs.first?.id)
        .onAppear { focused = lastChosen ?? discs.first?.id }
        .onExitCommand(perform: onClose)
    }

    private func row(_ disc: CatalogDisc) -> some View {
        HStack(spacing: 28) {
            Image(systemName: "opticaldisc")
                .font(.system(size: 52))
            VStack(alignment: .leading, spacing: 6) {
                Text(DiscSetLabel.title(disc))
                    .font(.system(size: 36, weight: .semibold))
                    .lineLimit(2)
                let detail = DiscSetLabel.detail(disc)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 26))
                        .opacity(0.7)
                }
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func takeOut() { inserted = nil }
}
#endif
