//
//  ContentView.swift
//  AnkiRemote Watch App
//
//  Created by Emir B on 4/2/26.
//

import SwiftUI

struct ContentView: View {
    private let crownThreshold: Double = 3.0

    @Environment(\.scenePhase) private var scenePhase
    @State private var server = ServerConnection()
    @State private var lastResult: CommandResult?
    @State private var isLoading = false
    @State private var crownValue: Double = 0.0
    @State private var lastCrownAction: Date = .distantPast

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                // Double Tap must target a visible button: the system picks it as
                // the screen's primary action and highlights it when it fires.
                Button {
                    Task { await sendCommand(.reveal) }
                } label: {
                    Text("Reveal")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .handGestureShortcut(.primaryAction)

                HStack(spacing: 8) {
                    ActionButton(title: "Undo", subtitle: "↩", color: .orange) {
                        await sendCommand(.undo)
                    }
                    ActionButton(title: "Replay", subtitle: "🔊", color: .blue) {
                        await sendCommand(.replay)
                    }
                }

                statusLine

                crownIndicator

                NavigationLink {
                    CustomCommandsView(server: server)
                } label: {
                    Text("Custom")
                }
                .font(.caption2)
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .toolbar(.hidden)
            .focusable()
            .digitalCrownRotation(
                $crownValue,
                from: -crownThreshold,
                through: crownThreshold,
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: false
            )
            .onChange(of: crownValue) { oldValue, newValue in
                let now = Date()
                guard now.timeIntervalSince(lastCrownAction) > 0.8 else {
                    crownValue = 0
                    return
                }
                if newValue >= crownThreshold {
                    lastCrownAction = now
                    crownValue = 0
                    Task { await sendCommand(.answerGood) }
                } else if newValue <= -crownThreshold {
                    lastCrownAction = now
                    crownValue = 0
                    Task { await sendCommand(.answerAgain) }
                }
            }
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
                Task { await server.warmUp() }
            case .inactive, .background:
                server.stop()
            @unknown default:
                break
            }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(server.baseURL != nil ? .green : .red)
                .frame(width: 6, height: 6)
            if isLoading {
                Text("…")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.yellow)
            } else if let lastResult {
                CommandResultText(result: lastResult)
            } else if server.baseURL == nil {
                Text("Searching…")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.yellow)
            }
        }
    }

    private var crownIndicator: some View {
        HStack(spacing: 4) {
            Text("Again")
                .font(.system(size: 9))
                .foregroundStyle(.red.opacity(0.7))
            GeometryReader { geo in
                let width = geo.size.width
                let center = width / 2
                let offset = (crownValue / crownThreshold) * center
                ZStack {
                    Capsule()
                        .fill(.gray.opacity(0.3))
                        .frame(height: 4)
                    Circle()
                        .fill(crownValue > 0 ? .green : crownValue < 0 ? .red : .white)
                        .frame(width: 8, height: 8)
                        .offset(x: offset)
                }
                .frame(height: 8)
                .position(x: center, y: geo.size.height / 2)
            }
            .frame(height: 8)
            Text("Good")
                .font(.system(size: 9))
                .foregroundStyle(.green.opacity(0.7))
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

struct ActionButton: View {
    let title: String
    let subtitle: String
    let color: Color
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }
}

#Preview {
    ContentView()
}
