//
//  CrownControl.swift
//  AnkiRemote Watch App
//
//  Digital Crown input shared by the review screens: Reveal is a short
//  back-and-forth wiggle, grading is a long turn in one direction.
//

import SwiftUI

extension View {
    /// Routes Digital Crown rotation to `onRotate`, which returns true when it
    /// fired an action. The crown is ignored until it has rested for
    /// `CrownControl.settleDelay`, both when the screen appears and after each
    /// action, so a turn that is still going when the screen changes can't
    /// trigger anything on the new one.
    func crownControl(
        value: Binding<Double>,
        range: Double,
        onRotate: @escaping (Double) -> Bool
    ) -> some View {
        modifier(CrownControl(value: value, range: range, onRotate: onRotate))
    }
}

struct CrownControl: ViewModifier {
    static let settleDelay: Duration = .milliseconds(400)

    @Binding var value: Double
    let range: Double
    let onRotate: (Double) -> Bool

    @State private var armed = false
    @State private var armTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .onAppear {
                focused = true
                disarm()
            }
            .onDisappear { armTask?.cancel() }
            .digitalCrownRotation(
                $value,
                from: -range,
                through: range,
                sensitivity: .medium,
                isContinuous: false,
                isHapticFeedbackEnabled: false
            )
            .onChange(of: value) { _, newValue in
                guard newValue != 0 else { return }
                if !armed || onRotate(newValue) {
                    value = 0
                    disarm()
                }
            }
    }

    /// Ignores the crown until it has been still for `settleDelay`; any
    /// rotation in the meantime restarts the wait.
    private func disarm() {
        armed = false
        armTask?.cancel()
        armTask = Task {
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            armed = true
        }
    }
}

/// Recognizes a quick turn one way followed by a turn back. Each leg must
/// cover `leg` crown units, and the turn back must complete within `window`
/// of the first leg, so slow drift or a single nudge does nothing.
struct WiggleDetector {
    enum Outcome {
        case pending
        /// The wiggle completed: trigger the action.
        case wiggle
        /// The turn back came too late: start over.
        case timedOut
    }

    let leg: Double
    let window: TimeInterval

    private var direction: Double?
    private var peak: Double = 0
    private var legStart: Date = .distantPast

    init(leg: Double, window: TimeInterval) {
        self.leg = leg
        self.window = window
    }

    /// Feeds a crown value measured from 0. On any outcome other than
    /// `.pending` the caller should reset the crown to 0, which this detector
    /// assumes as its next starting point.
    mutating func feed(_ value: Double, now: Date = Date()) -> Outcome {
        guard let direction else {
            if abs(value) >= leg {
                direction = value > 0 ? 1 : -1
                peak = value
                legStart = now
            }
            return .pending
        }
        if now.timeIntervalSince(legStart) > window {
            self.direction = nil
            return .timedOut
        }
        if (value - peak) * direction > 0 {
            peak = value
        }
        if (peak - value) * direction >= leg {
            self.direction = nil
            return .wiggle
        }
        return .pending
    }

    /// How far `value` has progressed through each leg, from 0 to 1.
    func progress(for value: Double) -> (out: Double, back: Double) {
        guard let direction else {
            return (min(abs(value) / leg, 1), 0)
        }
        return (1, min(max((peak - value) * direction / leg, 0), 1))
    }
}
