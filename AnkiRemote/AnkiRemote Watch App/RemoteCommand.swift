//
//  RemoteCommand.swift
//  AnkiRemote Watch App
//

import WatchKit

/// A command the Anki add-on accepts as `POST <path>`.
struct RemoteCommand {
    let path: String
    /// Safe to resend when the first attempt's outcome is unknown (e.g. it timed
    /// out after reaching Anki): the add-on's state guards reject a duplicate
    /// reveal/answer/study with 409, and a duplicate replay is harmless. Undo and custom
    /// commands would run twice, so they are never retried.
    let isRetryable: Bool

    static let reveal = RemoteCommand(path: "/reveal", isRetryable: true)
    static let undo = RemoteCommand(path: "/undo", isRetryable: false)
    static let replay = RemoteCommand(path: "/replay", isRetryable: true)
    static let answerAgain = RemoteCommand(path: "/answer/again", isRetryable: true)
    static let answerGood = RemoteCommand(path: "/answer/good", isRetryable: true)

    static let study = RemoteCommand(path: "/study", isRetryable: true)

    static func study(deckID: Int) -> RemoteCommand {
        RemoteCommand(path: "/study/\(deckID)", isRetryable: true)
    }

    static func custom(_ n: Int) -> RemoteCommand {
        RemoteCommand(path: "/custom/\(n)", isRetryable: false)
    }
}

enum CommandResult: Equatable {
    case ok
    /// Anki rejected the command for its current state (HTTP 409), e.g. reveal
    /// while the answer is already shown.
    case notApplicable
    case failed(String)

    var label: String {
        switch self {
        case .ok: "OK"
        case .notApplicable: "N/A"
        case .failed(let message): message
        }
    }

    var haptic: WKHapticType {
        switch self {
        case .ok: .success
        case .notApplicable: .retry
        case .failed: .failure
        }
    }
}
