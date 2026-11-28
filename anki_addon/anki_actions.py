"""Actions executed inside Anki in response to remote commands.

Built-in commands call Anki's reviewer/undo APIs directly, guarded by the
reviewer's state, so they need no window focus or Accessibility permission and
can't be misinterpreted (e.g. Return on the answer side would rate the card).
Custom commands post a real system keystroke, since their shortcuts may be
handled outside Anki.
"""

from __future__ import annotations

import ctypes
from collections.abc import Callable
from concurrent.futures import Future
from typing import Literal, TypedDict, TypeVar

from anki.decks import DeckId, DeckTreeNode
from aqt import mw
from aqt.addons import AddonManager
from aqt.operations.collection import undo as collection_undo
from aqt.reviewer import Reviewer

# Anki writes "addon.<module>" loggers to logs/addons/<module>/<module>.log
logger = AddonManager.get_logger(__name__)

MAIN_THREAD_TIMEOUT_SECS = 5.0

T = TypeVar("T")


class NotApplicable(RuntimeError):
    """Command doesn't apply to Anki's current state (e.g. not reviewing)."""


def run_on_main_and_wait(fn: Callable[[], T]) -> T:
    """Run fn on Qt's main thread and block until it returns (or raises)."""
    future: Future[T] = Future()

    def closure() -> None:
        # Exceptions are forwarded to the waiting HTTP thread, which re-raises
        # them via future.result() so Flask turns them into error responses.
        try:
            future.set_result(fn())
        except NotApplicable as exc:
            future.set_exception(exc)
        except Exception as exc:
            logger.exception("Remote command failed on main thread")
            future.set_exception(exc)

    mw.taskman.run_on_main(closure)
    return future.result(timeout=MAIN_THREAD_TIMEOUT_SECS)


ReviewerSide = Literal["question", "answer"]
Ease = Literal[1, 2, 3, 4]


def _reviewer(side: ReviewerSide | None = None) -> Reviewer:
    """Return the active reviewer, optionally requiring it to show `side`."""
    reviewer = mw.reviewer
    if mw.state != "review" or reviewer.card is None:
        raise NotApplicable(f"Not reviewing (state={mw.state})")
    if side is not None and reviewer.state != side:
        raise NotApplicable(f"Reviewer is on the {reviewer.state} side, need {side}")
    return reviewer


def reveal_answer() -> None:
    """Show the answer side (main thread only); refuses if already shown."""
    # Same path as Return on the question side: captures any typed answer first.
    _reviewer("question")._getTypedAnswer()


def answer_card(ease: Ease) -> None:
    """Rate the current card (main thread only); requires the answer side."""
    _reviewer("answer")._answerCard(ease)


def replay_audio() -> None:
    """Replay the current side's audio (main thread only)."""
    _reviewer().replayAudio()


def undo() -> None:
    """Undo the last collection operation (main thread only)."""
    if mw.col is None:
        raise NotApplicable("No collection open")
    if not mw.col.undo_status().undo:
        raise NotApplicable("Nothing to undo")
    collection_undo(parent=mw)


class DeckInfo(TypedDict):
    id: int
    name: str
    # Nesting level, 0 for top-level decks.
    depth: int
    # Cards due today (new + learning + review) after deck limits, incl. subdecks.
    due: int


def deck_list() -> list[DeckInfo]:
    """All decks in deck-browser order, flattened (main thread only)."""
    if mw.col is None:
        raise NotApplicable("No collection open")
    decks: list[DeckInfo] = []

    def visit(node: DeckTreeNode, depth: int) -> None:
        decks.append({
            "id": node.deck_id,
            "name": node.name,
            "depth": depth,
            "due": node.new_count + node.learn_count + node.review_count,
        })
        for child in node.children:
            visit(child, depth + 1)

    for top in mw.col.sched.deck_due_tree().children:
        visit(top, 0)
    return decks


def study_current_deck() -> None:
    """Start reviewing the selected deck, like "Study Now" (main thread only)."""
    if mw.col is None or mw.state not in ("deckBrowser", "overview"):
        raise NotApplicable(f"Can only start studying from the deck screens (state={mw.state})")
    # Same as the overview screen's "Study Now" link.
    mw.col.startTimebox()
    mw.moveToState("review")
    if mw.state != "review":
        # The reviewer found nothing due and went back to the overview.
        raise NotApplicable("No cards due in this deck")


def study_deck(deck_id: int) -> None:
    """Select `deck_id` and start reviewing it (main thread only)."""
    if mw.col is None or mw.col.decks.name_if_exists(DeckId(deck_id)) is None:
        raise NotApplicable(f"No deck with id {deck_id}")
    if mw.state not in ("deckBrowser", "overview"):
        raise NotApplicable(f"Can only start studying from the deck screens (state={mw.state})")
    mw.col.decks.select(DeckId(deck_id))
    study_current_deck()


# --- System keystrokes via CoreGraphics (no pyobjc available inside Anki) ---

# macOS virtual keycodes for digits 0-9
DIGIT_KEYCODES: dict[int, int] = {
    0: 0x1D, 1: 0x12, 2: 0x13, 3: 0x14, 4: 0x15,
    5: 0x17, 6: 0x16, 7: 0x1A, 8: 0x1C, 9: 0x19,
}
CG_EVENT_FLAG_MASK_SHIFT = 0x00020000
CG_EVENT_FLAG_MASK_CONTROL = 0x00040000
CG_HID_EVENT_TAP = 0

_cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
_cg.CGEventCreateKeyboardEvent.restype = ctypes.c_void_p
_cg.CGEventCreateKeyboardEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint16, ctypes.c_bool]
_cg.CGEventSetFlags.restype = None
_cg.CGEventSetFlags.argtypes = [ctypes.c_void_p, ctypes.c_uint64]
_cg.CGEventPost.restype = None
_cg.CGEventPost.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
_cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
_cf.CFRelease.restype = None
_cf.CFRelease.argtypes = [ctypes.c_void_p]


def _post_key(keycode: int, flags: int, key_down: bool) -> None:
    event = _cg.CGEventCreateKeyboardEvent(None, keycode, key_down)
    if not event:
        raise RuntimeError(f"CGEventCreateKeyboardEvent failed for keycode 0x{keycode:02X}")
    try:
        _cg.CGEventSetFlags(event, flags)
        _cg.CGEventPost(CG_HID_EVENT_TAP, event)
    finally:
        _cf.CFRelease(event)


def press_ctrl_shift_digit(n: int) -> None:
    """Bring Anki to front and post a system-wide Ctrl+Shift+<n> keystroke."""
    if n not in DIGIT_KEYCODES:
        raise ValueError(f"Custom command must be 0-9, got {n}")
    mw.raise_()
    mw.activateWindow()
    flags = CG_EVENT_FLAG_MASK_CONTROL | CG_EVENT_FLAG_MASK_SHIFT
    keycode = DIGIT_KEYCODES[n]
    logger.debug("Posting Ctrl+Shift+%d (keycode=0x%02X)", n, keycode)
    _post_key(keycode, flags, key_down=True)
    _post_key(keycode, flags, key_down=False)
