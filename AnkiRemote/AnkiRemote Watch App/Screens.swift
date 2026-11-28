//
//  Screens.swift
//  AnkiRemote Watch App
//
//  One screen per Anki view (see AnkiView), plus the controls they share.
//

import SwiftUI
import WatchKit

/// Which gesture hints the user has already acted on. Kept in memory only,
/// so the hints come back whenever the app is relaunched (closed or redeployed).
@MainActor @Observable
final class GestureHints {
    static let shared = GestureHints()

    var revealSeen = false
    var gradeSeen = false
    var undoSeen = false

    private init() {}
}

/// Crown turn (in crown units) that grades a card on the answer screen.
private let gradeThreshold: Double = 3.0

/// Crown turn (in crown units) each leg of the reveal wiggle must cover.
private let wiggleLeg: Double = 0.4

/// Reveal is crown-only: a wiggle (a bit up, then a bit down). A wiggle ends
/// near where it started, so it can't carry over into a grading turn; the
/// answer screen also waits for the crown to settle.
struct QuestionScreen: View {
    let replayable: Bool
    let run: RunCommand

    /// Once the user has revealed with the crown, the hint shrinks to one
    /// small line and the replay button grows into the freed space.
    private var hints = GestureHints.shared
    @State private var crownValue: Double = 0.0
    @State private var wiggle = WiggleDetector(leg: wiggleLeg, window: 0.4)
    /// Keeps the indicator full while the reveal is in flight.
    @State private var revealing = false

    var body: some View {
        VStack(spacing: 6) {
            WiggleIndicator(progress: revealing ? (1, 1) : wiggle.progress(for: crownValue))
            if hints.revealSeen {
                Text("↕ Wiggle to reveal")
                    .font(.caption2)
                    .foregroundStyle(.green)
            } else {
                VStack(spacing: 2) {
                    Text("Wiggle crown")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("↕ Reveal")
                        .font(.headline)
                        .foregroundStyle(.green)
                }
                .frame(maxHeight: .infinity)
            }
            ReplayButton(run: run, replayable: replayable, expanded: hints.revealSeen)
        }
        .swipeToUndo { undo(run) }
        .animation(.default, value: hints.revealSeen)
        .crownControl(value: $crownValue, range: gradeThreshold) { value in
            switch wiggle.feed(value) {
            case .pending:
                return false
            case .timedOut:
                return true
            case .wiggle:
                hints.revealSeen = true
                revealing = true
                WKInterfaceDevice.current().play(.click)
                Task {
                    await run(.reveal)
                    revealing = false
                }
                return true
            }
        }
    }
}

/// Grading is crown-only: no Double Tap action here, so a stray gesture can't
/// answer a card.
struct AnswerScreen: View {
    let replayable: Bool
    let run: RunCommand

    /// Once the user has graded with the crown, the labels shrink and the
    /// replay button grows into the freed space.
    private var hints = GestureHints.shared
    @State private var crownValue: Double = 0.0

    var body: some View {
        VStack(spacing: 6) {
            CrownIndicator(value: crownValue, threshold: gradeThreshold, compact: hints.gradeSeen)
                .frame(maxHeight: hints.gradeSeen ? nil : .infinity)
            ReplayButton(run: run, replayable: replayable, expanded: hints.gradeSeen)
        }
        .swipeToUndo { undo(run) }
        .animation(.default, value: hints.gradeSeen)
        .crownControl(value: $crownValue, range: gradeThreshold) { value in
            guard abs(value) >= gradeThreshold else { return false }
            hints.gradeSeen = true
            if value > 0 {
                WKInterfaceDevice.current().play(.success)
                Task { await run(.answerGood) }
            } else {
                WKInterfaceDevice.current().play(.retry)
                Task { await run(.answerAgain) }
            }
            return true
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
        .swipeToUndo { undo(run) }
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

/// Undo triggered by swiping right; once used, the swipe hint is dropped.
@MainActor
private func undo(_ run: @escaping RunCommand) {
    GestureHints.shared.undoSeen = true
    Task { await run(.undo) }
}

/// Round play button that replays the card's audio, with the swipe-to-undo
/// hint under it until the user has swiped once. Dimmed (but still tappable)
/// when the card side has no audio to replay.
struct ReplayButton: View {
    let run: RunCommand
    let replayable: Bool
    /// Fill the available height instead of using a compact size.
    var expanded: Bool = false

    private var hints = GestureHints.shared

    init(run: @escaping RunCommand, replayable: Bool, expanded: Bool = false) {
        self.run = run
        self.replayable = replayable
        self.expanded = expanded
    }

    var body: some View {
        VStack(spacing: 2) {
            Button {
                Task { await run(.replay) }
            } label: {
                Image(systemName: "play.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(white: 0.25), .white)
                    .frame(maxHeight: expanded ? .infinity : 44)
                    .opacity(replayable ? 1 : 0.3)
            }
            .buttonStyle(.plain)
            .animation(.default, value: replayable)
            .accessibilityLabel("Replay audio")
            .accessibilityValue(replayable ? "" : "No audio on this card")
            if !hints.undoSeen {
                Text("Swipe → to undo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: expanded ? .infinity : nil)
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
    var expanded: Bool = false
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: expanded ? 4 : 0) {
                Text(title)
                    .font(expanded ? .title3.bold() : .headline)
                Text(subtitle)
                    .font(expanded ? .title3 : .caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: expanded ? .infinity : nil)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }
}

/// Two segments that fill as the crown turns out and then back; both full
/// means the wiggle counted.
struct WiggleIndicator: View {
    let progress: (out: Double, back: Double)

    var body: some View {
        HStack(spacing: 4) {
            segment(progress.out)
            segment(progress.back)
        }
        .frame(height: 6)
    }

    private func segment(_ fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.gray.opacity(0.3))
                Capsule()
                    .fill(.green)
                    .frame(width: geo.size.width * fraction)
            }
        }
    }
}

struct CrownIndicator: View {
    let value: Double
    let threshold: Double
    /// Drops "Turn crown" and shows the Again/Good labels in small type, so
    /// the screen stays recognizable without taking much space.
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 4 : 8) {
            if !compact {
                Text("Turn crown")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
            .font(compact ? .caption2 : .headline)
        }
    }
}
