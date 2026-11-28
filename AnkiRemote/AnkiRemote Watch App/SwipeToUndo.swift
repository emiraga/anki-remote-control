//
//  SwipeToUndo.swift
//  AnkiRemote Watch App
//
//  A left-to-right swipe across the screen undoes the last Anki action, like
//  "go back" on iOS. The review screens sit at the root of the navigation
//  stack, so there is no system back-swipe to compete with.
//

import SwiftUI
import WatchKit

extension View {
    /// Runs `onUndo` when the user swipes right across this view. While
    /// dragging, the content follows the finger and an undo arrow fades in.
    func swipeToUndo(onUndo: @escaping () -> Void) -> some View {
        modifier(SwipeToUndo(onUndo: onUndo))
    }
}

struct SwipeToUndo: ViewModifier {
    /// Horizontal travel (points) needed to undo.
    static let threshold: CGFloat = 50

    let onUndo: () -> Void

    @State private var dragX: CGFloat = 0

    private var progress: CGFloat { min(dragX / Self.threshold, 1) }

    func body(content: Content) -> some View {
        content
            .offset(x: dragX / 2)
            .overlay(alignment: .leading) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .opacity(progress)
                    .scaleEffect(0.6 + 0.4 * progress)
                    .allowsHitTesting(false)
            }
            // Empty space between controls must catch the drag too.
            .contentShape(Rectangle())
            // Simultaneous, so a swipe that starts on a button still counts.
            .simultaneousGesture(
                DragGesture(minimumDistance: 15)
                    .onChanged { drag in
                        let t = drag.translation
                        dragX = abs(t.width) > abs(t.height) ? max(t.width, 0) : 0
                    }
                    .onEnded { drag in
                        let t = drag.translation
                        if t.width >= Self.threshold, abs(t.width) > abs(t.height) {
                            WKInterfaceDevice.current().play(.directionDown)
                            onUndo()
                        }
                        withAnimation(.spring(duration: 0.25)) { dragX = 0 }
                    }
            )
    }
}
