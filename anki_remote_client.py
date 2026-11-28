#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = [
#     "zeroconf>=0.140",
# ]
# ///
"""
Test client for the Anki Remote Control server (the Anki add-on).

Examples:
    ./anki_remote_client.py health
    ./anki_remote_client.py reveal
    ./anki_remote_client.py good
    ./anki_remote_client.py custom 3
    ./anki_remote_client.py state --after 12      # long-poll until the state changes
    ./anki_remote_client.py decks
    ./anki_remote_client.py study-deck 1712345678901
    ./anki_remote_client.py --discover health   # find server via Bonjour, like the watch
    ./anki_remote_client.py discover            # only show what Bonjour advertises
"""

import argparse
import json
import socket
import urllib.error
import urllib.request

SERVICE_TYPE = "_ankiremote._tcp.local."
DISCOVERY_TIMEOUT_SECS = 5.0
# Above the server's 25 s long-poll window.
REQUEST_TIMEOUT_SECS = 30.0

# command name -> (HTTP method, path)
COMMANDS: dict[str, tuple[str, str]] = {
    "health": ("GET", "/health"),
    "decks": ("GET", "/decks"),
    "study": ("POST", "/study"),
    "reveal": ("POST", "/reveal"),
    "undo": ("POST", "/undo"),
    "replay": ("POST", "/replay"),
    "again": ("POST", "/answer/again"),
    "good": ("POST", "/answer/good"),
}


class ServerError(RuntimeError):
    """The server answered with a non-2xx status."""


class DiscoveryError(RuntimeError):
    """No server was found via Bonjour."""


def discover() -> tuple[str, int, dict[str, str]]:
    """Resolve the advertised service; returns (ip, port, TXT record)."""
    from zeroconf import Zeroconf

    zc = Zeroconf()
    try:
        name = "AnkiRemote." + SERVICE_TYPE
        info = zc.get_service_info(SERVICE_TYPE, name, timeout=int(DISCOVERY_TIMEOUT_SECS * 1000))
        if info is None:
            raise DiscoveryError(f"No {name} found within {DISCOVERY_TIMEOUT_SECS}s")
        txt = {k.decode(): (v or b"").decode() for k, v in info.properties.items()}
        # Like the watch app, prefer the ip/port from the TXT record.
        ip = txt.get("ip") or socket.inet_ntoa(info.addresses[0])
        port = int(txt.get("port") or info.port)
        return ip, port, txt
    finally:
        zc.close()


def send(host: str, port: int, method: str, path: str) -> dict:
    url = f"http://{host}:{port}{path}"
    print(f"{method} {url}")
    req = urllib.request.Request(url, method=method)
    try:
        with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT_SECS) as resp:
            body = json.loads(resp.read())
            print(f"{resp.status} {json.dumps(body)}")
            return body
    except urllib.error.HTTPError as exc:
        raise ServerError(f"{exc.code} {exc.read().decode(errors='replace')}") from exc


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Test client for the Anki Remote Control server.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    parser.add_argument("--host", default="127.0.0.1", help="server host (default: 127.0.0.1)")
    parser.add_argument("-p", "--port", type=int, default=27701, help="server port (default: 27701)")
    parser.add_argument(
        "--discover", action="store_true", help="find host/port via Bonjour instead of --host/--port"
    )
    sub = parser.add_subparsers(dest="command", required=True)
    for name, (method, path) in COMMANDS.items():
        sub.add_parser(name, help=f"{method} {path}")
    custom = sub.add_parser("custom", help="POST /custom/<n> (Ctrl+Shift+<n>)")
    custom.add_argument("n", type=int, choices=range(10), metavar="N", help="0-9")
    state = sub.add_parser("state", help="GET /state[?after=V] (long-polls with --after)")
    state.add_argument("--after", type=int, help="wait until the state version differs from this")
    study_deck = sub.add_parser("study-deck", help="POST /study/<deck_id>")
    study_deck.add_argument("deck_id", type=int)
    sub.add_parser("discover", help="show the Bonjour advertisement and exit")
    args = parser.parse_args()

    if args.command == "discover" or args.discover:
        host, port, txt = discover()
        print(f"Bonjour: {host}:{port} TXT={txt}")
        if args.command == "discover":
            return
    else:
        host, port = args.host, args.port

    if args.command == "custom":
        send(host, port, "POST", f"/custom/{args.n}")
    elif args.command == "state":
        query = "" if args.after is None else f"?after={args.after}"
        send(host, port, "GET", f"/state{query}")
    elif args.command == "study-deck":
        send(host, port, "POST", f"/study/{args.deck_id}")
    else:
        send(host, port, *COMMANDS[args.command])


if __name__ == "__main__":
    main()
