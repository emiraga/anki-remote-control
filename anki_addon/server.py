"""HTTP server (Flask, bundled with Anki) receiving commands from the watch.

Endpoints:
    GET  /state[?after=V]    - Anki's current view; with `after`, long-polls until
                               the state version differs from V (or ~25 s)
    GET  /decks              - all decks with due counts, in deck-browser order
    POST /study              - start reviewing the selected deck (deck screens only)
    POST /study/<deck_id>    - select a deck and start reviewing it
    POST /reveal             - show answer (question side only)
    POST /undo               - undo last operation
    POST /replay             - replay audio
    POST /answer/again       - rate Again (answer side only)
    POST /answer/good        - rate Good (answer side only)
    POST /custom/<n>         - Ctrl+Shift+<n> where n is 0-9 (system keystroke)
    GET  /health             - health check

Command responses (including 409s) carry the resulting `state`, so the watch can
update without waiting for its next long-poll.
"""

from __future__ import annotations

import threading
from collections.abc import Callable

from aqt.addons import AddonManager
from flask import Flask, jsonify, request
from werkzeug.exceptions import HTTPException
from werkzeug.serving import BaseWSGIServer, make_server

from .anki_actions import (
    NotApplicable,
    answer_card,
    deck_list,
    press_ctrl_shift_digit,
    replay_audio,
    reveal_answer,
    run_on_main_and_wait,
    study_current_deck,
    study_deck,
    undo,
)
from .anki_state import StateSnapshot, tracker

# Anki writes "addon.<module>" loggers to logs/addons/<module>/<module>.log
logger = AddonManager.get_logger(__name__)
app = Flask(__name__)

# Below the watch's long-poll request timeout, so the server always answers first.
LONG_POLL_SECS = 25.0
# How long a command waits for its visible effect (e.g. the answer side showing).
COMMAND_EFFECT_TIMEOUT_SECS = 1.0


def _snapshot() -> StateSnapshot:
    return run_on_main_and_wait(tracker.snapshot)


@app.errorhandler(NotApplicable)
def _handle_not_applicable(exc: NotApplicable):
    """Command not applicable in Anki's current state (e.g. not reviewing)."""
    logger.warning("%s", exc)
    body = {"status": "error", "error": "not_applicable", "detail": str(exc), "state": _snapshot()}
    return jsonify(body), 409


@app.errorhandler(Exception)
def _handle_unexpected(exc: Exception):
    """Log unexpected errors to the add-on log (Flask would only log to stdout)."""
    if isinstance(exc, HTTPException):  # 404, 405, ...: not a server bug
        return exc
    logger.exception("Unhandled error in %s %s", request.method, request.path)
    return jsonify({"status": "error", "error": "internal", "detail": str(exc)}), 500


def _command(action: str, fn: Callable[[], None], changes_state: bool = True):
    """Run fn on the main thread; if it changes what Anki shows, wait for that
    to happen so the returned state is the new one."""
    logger.info("POST %s from %s", request.path, request.remote_addr)
    before = tracker.version
    run_on_main_and_wait(fn)
    if changes_state:
        tracker.wait_for_change(before, COMMAND_EFFECT_TIMEOUT_SECS)
    return jsonify({"status": "ok", "action": action, "state": _snapshot()})


@app.get("/state")
def state():
    after = request.args.get("after", type=int)
    logger.debug("GET /state?after=%s from %s", after, request.remote_addr)
    if after is not None:
        tracker.wait_for_change(after, LONG_POLL_SECS)
    return jsonify(_snapshot())


@app.get("/decks")
def decks():
    logger.debug("GET /decks from %s", request.remote_addr)
    return jsonify({"decks": run_on_main_and_wait(deck_list)})


@app.post("/study")
def study():
    return _command("study", study_current_deck)


@app.post("/study/<int:deck_id>")
def study_given_deck(deck_id: int):
    return _command("study", lambda: study_deck(deck_id))


@app.post("/reveal")
def reveal():
    return _command("reveal", reveal_answer)


@app.post("/undo")
def undo_last():
    return _command("undo", undo)


@app.post("/replay")
def replay():
    return _command("replay", replay_audio, changes_state=False)


@app.post("/answer/again")
def answer_again():
    return _command("again", lambda: answer_card(1))


@app.post("/answer/good")
def answer_good():
    return _command("good", lambda: answer_card(3))


@app.post("/custom/<int:n>")
def custom_command(n: int):
    logger.info("POST /custom/%d from %s", n, request.remote_addr)
    run_on_main_and_wait(lambda: press_ctrl_shift_digit(n))
    # The keystroke is handled asynchronously by whoever owns the shortcut;
    # any state change it causes reaches the watch via the long-poll.
    return jsonify({"status": "ok", "action": f"custom_{n}", "state": _snapshot()})


@app.get("/health")
def health():
    logger.debug("GET /health from %s", request.remote_addr)
    return jsonify({"status": "ok"})


def start(port: int) -> BaseWSGIServer:
    """Bind the port (raises if taken) and serve on a daemon thread."""
    server = make_server("0.0.0.0", port, app, threaded=True)
    threading.Thread(target=server.serve_forever, name="anki-remote-http", daemon=True).start()
    logger.info("Anki Remote Control listening on http://0.0.0.0:%d", port)
    return server
