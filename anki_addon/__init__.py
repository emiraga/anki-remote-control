# Anki Remote Control add-on: HTTP server + Bonjour so the watch app can drive
# the reviewer.
#
# The Tools menu "Anki Remote: Hello" item is added LAST on purpose: if any
# startup step raises, Anki shows the error and the menu item is missing,
# which is the easy signal that the add-on did not load correctly.

from aqt import mw
from aqt.qt import QAction
from aqt.utils import qconnect, showInfo

from . import bonjour, server
from .anki_state import tracker

PORT = 27701

tracker.install_hooks()
_http_server = server.start(PORT)
_bonjour = bonjour.Advertisement(PORT)


def _shutdown() -> None:
    _bonjour.stop()
    _http_server.shutdown()


qconnect(mw.app.aboutToQuit, _shutdown)


def hello() -> None:
    card_count = mw.col.card_count()
    showInfo(
        f"Anki Remote add-on loaded. Card count: {card_count}\n"
        f"Listening on port {PORT}."
    )


action = QAction("Anki Remote: Hello", mw)
qconnect(action.triggered, hello)
mw.form.menuTools.addAction(action)
