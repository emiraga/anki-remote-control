//
//  DeckPickerView.swift
//  AnkiRemote Watch App
//

import SwiftUI

/// Lists Anki's decks; tapping one selects it and starts studying.
struct DeckPickerView: View {
    let server: ServerConnection
    let run: RunCommand

    @Environment(\.dismiss) private var dismiss
    @State private var decks: [DeckInfo]?
    @State private var loadError: String?

    var body: some View {
        List {
            if let loadError {
                Text(loadError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
            ForEach(decks ?? []) { deck in
                Button {
                    Task { await run(.study(deckID: deck.id)) }
                } label: {
                    HStack {
                        Text(deck.name)
                            .lineLimit(1)
                        Spacer()
                        Text("\(deck.due)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, CGFloat(deck.depth) * 8)
                    // Nothing due: still tappable, but it will only say "N/A".
                    .opacity(deck.due > 0 ? 1 : 0.5)
                }
            }
        }
        .overlay {
            if decks == nil && loadError == nil {
                ProgressView()
            }
        }
        .navigationTitle("Decks")
        .task { await load() }
        // Back to the root screen once a review is running, whether it was
        // started here or on the Mac.
        .onChange(of: server.ankiState?.view) { _, view in
            if view == .question || view == .answer {
                dismiss()
            }
        }
    }

    private func load() async {
        do {
            decks = try await server.fetchDecks()
        } catch {
            loadError = error.localizedDescription
        }
    }
}
