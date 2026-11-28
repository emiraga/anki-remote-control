//
//  Screens.swift
//  AnkiRemote Watch App
//
//  One screen per Anki view (see AnkiView), plus the controls they share.
//

import SwiftUI

struct QuestionScreen: View {
    let run: RunCommand

    var body: some View {
        VStack(spacing: 6) {
            PrimaryActionButton(title: "Reveal", color: .green) {
                await run(.reveal)
            }
            UndoReplayRow(run: run)
        }
    }
}

/// Grading is crown-only: no Double Tap action here, so a stray gesture can't
/// answer a card.
struct AnswerScreen: View {
    private let crownThreshold: Double = 3.0
    /// Ignores further rotation right after grading, so one turn grades once.
    private let crownCooldown: TimeInterval = 0.8

    let run: RunCommand

    @State private var crownValue: Double = 0.0
    @State private var lastCrownAction: Date = .distantPast
    @FocusState private var crownFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            CrownIndicator(value: crownValue, threshold: crownThreshold)
                .frame(maxHeight: .infinity)
            UndoReplayRow(run: run)
        }
        .focusable()
        .focused($crownFocused)
        .onAppear { crownFocused = true }
        .digitalCrownRotation(
            $crownValue,
            from: -crownThreshold,
            through: crownThreshold,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: false
        )
        .onChange(of: crownValue) { _, newValue in
            let now = Date()
            guard now.timeIntervalSince(lastCrownAction) > crownCooldown else {
                crownValue = 0
                return
            }
            if newValue >= crownThreshold {
                lastCrownAction = now
                crownValue = 0
                Task { await run(.answerGood) }
            } else if newValue <= -crownThreshold {
                lastCrownAction = now
                crownValue = 0
                Task { await run(.answerAgain) }
            }
        }
    }
}

struct DecksScreen: View {
    let deck: String?
    let server: ServerConnection
    let run: RunCommand

    var body: some View {
        VStack(spacing: 6) {
            Text(deck ?? "No deck selected")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            PrimaryActionButton(title: "Study", color: .blue) {
                await run(.study)
            }
            DeckPickerLink(server: server, run: run)
        }
    }
}

struct FinishedScreen: View {
    let server: ServerConnection
    let run: RunCommand

    var body: some View {
        VStack(spacing: 6) {
            Text("Done 🎉")
                .font(.title3.bold())
                .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                ActionButton(title: "Undo", subtitle: "↩", color: .orange) {
                    await run(.undo)
                }
                DeckPickerLink(server: server, run: run)
            }
        }
    }
}

struct MessageScreen: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.headline)
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

// MARK: - Shared controls

/// The screen's large main button, also triggered by Double Tap. It must be
/// visible: the system picks it as the primary action and highlights it when
/// the gesture fires.
struct PrimaryActionButton: View {
    let title: String
    let color: Color
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            Text(title)
                .font(.title3.bold())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
        .handGestureShortcut(.primaryAction)
    }
}

struct UndoReplayRow: View {
    let run: RunCommand

    var body: some View {
        HStack(spacing: 8) {
            ActionButton(title: "Undo", subtitle: "↩", color: .orange) {
                await run(.undo)
            }
            ActionButton(title: "Replay", subtitle: "🔊", color: .blue) {
                await run(.replay)
            }
        }
    }
}

struct DeckPickerLink: View {
    let server: ServerConnection
    let run: RunCommand

    var body: some View {
        NavigationLink {
            DeckPickerView(server: server, run: run)
        } label: {
            Text("Decks…")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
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

struct CrownIndicator: View {
    let value: Double
    let threshold: Double

    var body: some View {
        VStack(spacing: 8) {
            Text("Turn crown")
                .font(.caption2)
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                let center = geo.size.width / 2
                ZStack {
                    Capsule()
                        .fill(.gray.opacity(0.3))
                        .frame(height: 6)
                    Circle()
                        .fill(value > 0 ? .green : value < 0 ? .red : .white)
                        .frame(width: 14, height: 14)
                        .offset(x: (value / threshold) * center)
                }
                .position(x: center, y: geo.size.height / 2)
            }
            .frame(height: 14)
            HStack {
                Text("← Again")
                    .foregroundStyle(.red)
                Spacer()
                Text("Good →")
                    .foregroundStyle(.green)
            }
            .font(.headline)
        }
    }
}
