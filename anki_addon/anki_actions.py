"""Actions executed inside Anki in response to remote commands.

Built-in commands trigger Anki's own QShortcut/QAction for a key sequence, so
they behave exactly like a key press but need no window focus and no
Accessibility permission. Custom commands post a real system keystroke, since
their shortcuts may be handled outside Anki.
"""

from __future__ import annotations

import ctypes
from collections.abc import Callable
from concurrent.futures import Future
from typing import TypeVar

from aqt import mw
from aqt.addons import AddonManager
from aqt.qt import QAction, QKeySequence, QShortcut

# Anki writes "addon.<module>" loggers to logs/addons/<module>/<module>.log
logger = AddonManager.get_logger(__name__)

MAIN_THREAD_TIMEOUT_SECS = 5.0

T = TypeVar("T")


class NoActiveShortcut(RuntimeError):
    """No enabled Anki shortcut matches the key (e.g. not in the reviewer)."""


def run_on_main_and_wait(fn: Callable[[], T]) -> T:
    """Run fn on Qt's main thread and block until it returns (or raises)."""
    future: Future[T] = Future()

    def closure() -> None:
        # Exceptions are forwarded to the waiting HTTP thread, which re-raises
        # them via future.result() so Flask turns them into error responses.
        try:
            future.set_result(fn())
        except NoActiveShortcut as exc:
            future.set_exception(exc)
        except Exception as exc:
            logger.exception("Remote command failed on main thread")
            future.set_exception(exc)

    mw.taskman.run_on_main(closure)
    return future.result(timeout=MAIN_THREAD_TIMEOUT_SECS)


def trigger_shortcut(key: str) -> None:
    """Activate the enabled Anki shortcut bound to `key` (main thread only)."""
    seq = QKeySequence(key)
    for shortcut in mw.findChildren(QShortcut):
        if shortcut.isEnabled() and shortcut.key() == seq:
            logger.debug("Activating QShortcut %s", key)
            shortcut.activated.emit()
            return
    for action in mw.findChildren(QAction):
        if action.isEnabled() and seq in action.shortcuts():
            logger.debug("Triggering QAction %r for %s", action.text(), key)
            action.trigger()
            return
    raise NoActiveShortcut(f"No enabled Anki shortcut for {key!r} (state={mw.state})")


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
