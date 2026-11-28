"""Tracks what Anki is showing so the watch can mirror it.

Anki's GUI hooks bump a version counter on every relevant change (screen
switch, question/answer shown, any collection operation such as undo). HTTP
threads block on that counter for long-polling and for waiting until a command
has taken visible effect; the snapshot itself is read on the main thread.
"""

from __future__ import annotations

import threading
import time
import uuid
from typing import Any, Literal, TypedDict

from aqt import gui_hooks, mw

# Anki often emits a burst of hooks for one user-visible change (e.g. answering
# runs an operation, then shows the next question). Wait for the burst to go
# quiet so responses carry the final state rather than an intermediate one.
SETTLE_SECS = 0.15
MAX_SETTLE_SECS = 1.0

View = Literal["question", "answer", "decks", "finished", "other"]


class StateSnapshot(TypedDict):
    instance: str
    version: int
    view: View
    deck: str | None
    # Whether replay would play anything on the side being shown.
    replayable: bool


class StateTracker:
    def __init__(self) -> None:
        self._cond = threading.Condition()
        self._version = 0
        # Lets clients tell a restarted add-on (version back at 0) from an old one.
        self.instance = uuid.uuid4().hex

    @property
    def version(self) -> int:
        with self._cond:
            return self._version

    def bump(self, *_hook_args: Any) -> None:
        """Hook callback: record that Anki's visible state may have changed."""
        with self._cond:
            self._version += 1
            self._cond.notify_all()

    def wait_for_change(self, since: int, timeout: float) -> None:
        """Block until the version differs from `since` (or `timeout`), then
        until hooks stop firing for SETTLE_SECS (at most MAX_SETTLE_SECS).

        "Differs" rather than "greater": a client holding a version from a
        previous add-on instance gets an immediate answer.
        """
        with self._cond:
            if not self._wait_while_at(since, timeout):
                return
            deadline = time.monotonic() + MAX_SETTLE_SECS
            while (remaining := deadline - time.monotonic()) > 0:
                if not self._wait_while_at(self._version, min(SETTLE_SECS, remaining)):
                    return

    def _wait_while_at(self, version: int, timeout: float) -> bool:
        """Wait (lock held) until the version differs from `version`; False on timeout."""
        return self._cond.wait_for(lambda: self._version != version, timeout)

    def snapshot(self) -> StateSnapshot:
        """Current state (main thread only)."""
        return {
            "instance": self.instance,
            "version": self.version,
            "view": _current_view(),
            "deck": mw.col.decks.current()["name"] if mw.col else None,
            "replayable": _can_replay(),
        }

    def install_hooks(self) -> None:
        gui_hooks.state_did_change.append(self.bump)
        gui_hooks.reviewer_did_show_question.append(self.bump)
        gui_hooks.reviewer_did_show_answer.append(self.bump)
        gui_hooks.operation_did_execute.append(self.bump)


def _current_view() -> View:
    if mw.col is None:
        return "other"
    if mw.state == "review":
        if mw.reviewer.card is None:
            return "other"
        if mw.reviewer.state == "question":
            return "question"
        if mw.reviewer.state == "answer":
            return "answer"
        return "other"
    if mw.state == "overview" and mw.col.sched._is_finished():
        # Same check Anki uses to show its congrats screen.
        return "finished"
    if mw.state in ("deckBrowser", "overview"):
        return "decks"
    return "other"


def _can_replay() -> bool:
    """Whether Reviewer.replayAudio() has any sound/TTS tags to play.

    Mirrors aqt.reviewer.replay_audio. Audio a card plays from its own HTML/JS
    is not an AV tag, so Anki's replay can't play it either.
    """
    reviewer = mw.reviewer
    if mw.col is None or mw.state != "review" or reviewer.card is None:
        return False
    card = reviewer.card
    if reviewer.state == "question":
        return bool(card.question_av_tags())
    if reviewer.state == "answer":
        return bool(card.answer_av_tags()) or (
            card.replay_question_audio_on_answer_side() and bool(card.question_av_tags())
        )
    return False


tracker = StateTracker()
