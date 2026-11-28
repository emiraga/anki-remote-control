//
//  AnkiState.swift
//  AnkiRemote Watch App
//
//  JSON models for the Anki add-on's /state and /decks endpoints.
//

import Foundation

/// What Anki's main window is showing.
enum AnkiView: String, Decodable {
    case question
    case answer
    /// Deck list or a deck's overview: studying can be started.
    case decks
    /// The selected deck has nothing left due today.
    case finished
    /// Anything else (no profile open, startup, ...).
    case other
}

struct AnkiState: Decodable, Equatable {
    /// Changes when the add-on restarts, which resets `version`.
    let instance: String
    /// Increases with every change in Anki.
    let version: Int
    let view: AnkiView
    /// Name of the currently selected deck.
    let deck: String?
    /// Whether the shown card side has audio (sound or TTS) to replay.
    let replayable: Bool

    /// Whether `other` is a later state than this one.
    func isSuperseded(by other: AnkiState) -> Bool {
        other.instance != instance || other.version >= version
    }
}

/// Body of command responses, both 200 and 409.
struct CommandResponse: Decodable {
    let state: AnkiState
}

struct DeckInfo: Decodable, Identifiable {
    let id: Int
    let name: String
    /// Nesting level, 0 for top-level decks.
    let depth: Int
    /// Cards due today, including subdecks.
    let due: Int
}

struct DeckListResponse: Decodable {
    let decks: [DeckInfo]
}
