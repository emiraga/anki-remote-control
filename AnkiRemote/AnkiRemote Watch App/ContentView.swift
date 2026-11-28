//
//  ContentView.swift
//  AnkiRemote Watch App
//
//  Created by Emir B on 4/2/26.
//

import SwiftUI

/// Sends a command, updating the shared status line.
typealias RunCommand = (RemoteCommand) async -> Void

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var server = ServerConnection()
    @State private var lastResult: CommandResult?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                screen
                    .frame(maxHeight: .infinity)
                footer
            }
            .padding(.horizontal)
            .toolbar(.hidden)
        }
        .onAppear {
            server.start()
        }
        .onDisappear {
            server.stop()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                server.start()
            case .inactive, .background:
                server.stop()
            @unknown default:
                break
            }
        }
    }

    /// Mirrors what Anki shows. Each screen has at most one Double Tap
    /// (primary) action, and never one that grades a card.
    @ViewBuilder
    private var screen: some View {
        switch server.ankiState?.view {
        case .question:
            QuestionScreen(replayable: server.ankiState?.replayable ?? false, run: sendCommand)
        case .answer:
            AnswerScreen(replayable: server.ankiState?.replayable ?? false, run: sendCommand)
        case .decks:
            DecksScreen(deck: server.ankiState?.deck, server: server, run: sendCommand)
        case .finished:
            FinishedScreen(server: server, run: sendCommand)
        case .other:
            MessageScreen(title: "Anki is busy", detail: "Open a profile or close dialogs in Anki")
        case nil:
            MessageScreen(title: server.baseURL == nil ? "Searching…" : "Connecting…", detail: nil)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(server.ankiState != nil ? .green : server.baseURL != nil ? .yellow : .red)
                .frame(width: 6, height: 6)
            if isLoading {
                Text("…")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.yellow)
            } else if let lastResult {
                CommandResultText(result: lastResult)
            }
            Spacer()
            NavigationLink {
                CustomCommandsView(server: server)
            } label: {
                Text("Custom")
            }
            .font(.caption2)
            .buttonStyle(.plain)
        }
    }

    private func sendCommand(_ command: RemoteCommand) async {
        isLoading = true
        defer { isLoading = false }
        lastResult = await server.send(command)
    }
}

struct CustomCommandsView: View {
    let server: ServerConnection

    @State private var lastResult: CommandResult?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible()),
                        GridItem(.flexible()),
                        GridItem(.flexible()),
                    ], spacing: 8
                ) {
                    // 1-9 then 0, matching a keyboard's digit row.
                    ForEach([1, 2, 3, 4, 5, 6, 7, 8, 9, 0], id: \.self) { n in
                        Button {
                            Task { lastResult = await server.send(.custom(n)) }
                        } label: {
                            Text("\(n)")
                                .font(.body.monospacedDigit())
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                    }
                }

                if let lastResult {
                    CommandResultText(result: lastResult)
                }
            }
            .padding(.horizontal)
        }
        .navigationTitle("Custom")
    }
}

struct CommandResultText: View {
    let result: CommandResult

    var body: some View {
        Text(result.label)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
    }

    private var color: Color {
        switch result {
        case .ok: .green
        case .notApplicable: .yellow
        case .failed: .red
        }
    }
}

#Preview {
    ContentView()
}
