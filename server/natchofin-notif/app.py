"""Relais de notifications Natchofin.

HolyArrs envoie un webhook signé à chaque nouvelle demande ; le relais le
transforme en notification Web Push vers les navigateurs des personnes qui
peuvent approuver. Les boutons Approuver et Refuser de la notification
reviennent ici avec un jeton signé, et le relais agit sur HolyArrs avec la clé
API du serveur, qui ne quitte jamais cette machine.

Routes, toutes sous /api/v1/natchofin-notif (même origine que le site, donc
avec le cookie de session HolyArrs) :
  GET  /key          clé publique VAPID
  GET  /open         redirige vers la demande dans HolyArrs (?ask=<id>) ; sur
                     iPhone, une notification n'ouvre que des pages du site
  POST /subscribe    enregistre un abonnement (session qui peut approuver)
  POST /unsubscribe  retire un abonnement (même contrôle)
  POST /hook         webhook HolyArrs, signé
  POST /action       bouton d'une notification, jeton signé

Configuration par variables d'environnement, voir main().
"""

import base64
import hashlib
import hmac
import json
import logging
import os
import secrets
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from py_vapid import Vapid
from pywebpush import WebPushException, webpush

PREFIX = "/api/v1/natchofin-notif"
ACTION_TTL = 7 * 24 * 3600
HOOK_SKEW = 300

log = logging.getLogger("natchofin-notif")


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class Store:
    """État persistant : clés VAPID, secret des jetons, abonnements."""

    def __init__(self, path: str):
        self.path = path
        self.lock = threading.Lock()
        self.data = {}
        if os.path.exists(path):
            with open(path) as f:
                self.data = json.load(f)
        changed = False
        if "vapid_private" not in self.data:
            key = ec.generate_private_key(ec.SECP256R1())
            self.data["vapid_private"] = key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            ).decode()
            changed = True
        if "action_secret" not in self.data:
            self.data["action_secret"] = secrets.token_hex(32)
            changed = True
        self.data.setdefault("subscriptions", {})
        if changed:
            self.save()

    def save(self):
        tmp = self.path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(self.data, f)
        os.chmod(tmp, 0o600)
        os.replace(tmp, self.path)

    @property
    def public_key(self) -> str:
        key = serialization.load_pem_private_key(self.data["vapid_private"].encode(), None)
        raw = key.public_key().public_bytes(
            serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
        )
        return b64url(raw)

    def subscriptions(self):
        with self.lock:
            return dict(self.data["subscriptions"])

    def put(self, sub: dict, user: dict):
        with self.lock:
            self.data["subscriptions"][sub["endpoint"]] = {
                "sub": sub,
                "user_id": user.get("id"),
                "name": user.get("name"),
                "added": int(time.time()),
            }
            self.save()

    def drop(self, endpoint: str):
        with self.lock:
            if self.data["subscriptions"].pop(endpoint, None) is not None:
                self.save()


class HolyArrs:
    def __init__(self, base: str, host: str, api_key: str):
        self.base = base.rstrip("/")
        self.host = host
        self.api_key = api_key

    def call(self, method, path, body=None, cookie=None, timeout=15):
        headers = {"Accept": "application/json"}
        if self.host:
            headers["Host"] = self.host
        if cookie is not None:
            headers["Cookie"] = cookie
        else:
            headers["X-Api-Key"] = self.api_key
        data = None
        if body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(self.base + path, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as res:
                raw = res.read()
                return res.status, (json.loads(raw) if raw else None)
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                return e.code, json.loads(raw)
            except ValueError:
                return e.code, None

    def approver(self, cookie: str):
        """La personne derrière ce cookie, si elle peut approuver."""
        if not cookie:
            return None
        status, me = self.call("GET", "/api/v1/auth/me", cookie=cookie)
        if status != 200 or not isinstance(me, dict):
            return None
        if "approve" not in (me.get("perms") or []):
            return None
        return me


def find_ask_id(value):
    """Le premier `ask_id` du webhook, où qu'il soit."""
    if isinstance(value, dict):
        for key in ("ask_id", "askId"):
            if isinstance(value.get(key), int):
                return value[key]
        ask = value.get("ask")
        if isinstance(ask, dict) and isinstance(ask.get("id"), int):
            return ask["id"]
        for child in value.values():
            found = find_ask_id(child)
            if found is not None:
                return found
    elif isinstance(value, list):
        for child in value:
            found = find_ask_id(child)
            if found is not None:
                return found
    return None


def ask_text(ask: dict) -> str:
    """« Popeye demande Dune (2021) en 4K » ; saisons précisées pour une série."""
    who = (ask.get("asked_by") or {}).get("name") or "Quelqu'un"
    others = max(len(ask.get("people") or []) - 1, 0)
    if others:
        who += f" et {others} autre{'s' if others > 1 else ''}"
    title = ask.get("name") or "un titre"
    if ask.get("year"):
        title += f" ({ask['year']})"
    kind = {"movie": "le film", "show": "la série", "artist": "l'artiste"}.get(ask.get("kind"), "")
    what = f"{kind} {title}".strip()
    if ask.get("kind") == "show":
        seasons = ask.get("seasons") or []
        if ask.get("future_only"):
            what += ", les prochains épisodes"
        elif len(seasons) == 1:
            what += f", saison {seasons[0]}"
        elif seasons:
            what += ", saisons " + ", ".join(str(s) for s in seasons[:-1]) + f" et {seasons[-1]}"
        elif ask.get("episodes"):
            what += ", quelques épisodes"
        else:
            what += ", en entier"
    quality = "4K" if ask.get("four_k") or ask.get("quality") == "4k" else "standard"
    verb = "demandent" if others else "demande"
    text = f"{who} {verb} {what}, en {quality}"
    note = (ask.get("note") or "").strip()
    if note:
        text += f"\n« {note[:120]} »"
    return text


class Relay:
    def __init__(self, store: Store, holyarrs: HolyArrs, hook_secret: str, public_url: str, vapid_subject: str):
        self.store = store
        self.holyarrs = holyarrs
        self.hook_secret = hook_secret.encode()
        self.public_url = public_url.rstrip("/")
        self.vapid_subject = vapid_subject
        self.seen_deliveries = {}
        self.vapid = Vapid.from_pem(store.data["vapid_private"].encode())

    # Jetons des boutons -------------------------------------------------

    def sign(self, ask_id: int, action: str, exp: int) -> str:
        msg = f"{ask_id}:{action}:{exp}".encode()
        return hmac.new(self.store.data["action_secret"].encode(), msg, hashlib.sha256).hexdigest()

    def verify(self, ask_id, action, exp, sig) -> bool:
        if not isinstance(ask_id, int) or action not in ("approve", "refuse") or not isinstance(exp, int):
            return False
        if exp < time.time() or not isinstance(sig, str):
            return False
        return hmac.compare_digest(self.sign(ask_id, action, exp), sig)

    # Webhook ------------------------------------------------------------

    def hook_ok(self, headers, body: bytes) -> bool:
        signature = headers.get("X-HolyArrs-Signature", "")
        stamp = headers.get("X-HolyArrs-Timestamp", "")
        delivery = headers.get("X-HolyArrs-Delivery", "")
        if not signature.startswith("sha256=") or not stamp or not delivery:
            return False
        try:
            if abs(time.time() - int(stamp)) > HOOK_SKEW:
                return False
        except ValueError:
            return False
        expected = hmac.new(self.hook_secret, f"{stamp}.{delivery}.".encode() + body, hashlib.sha256).hexdigest()
        if not hmac.compare_digest(expected, signature[len("sha256="):]):
            return False
        now = time.time()
        self.seen_deliveries = {k: v for k, v in self.seen_deliveries.items() if now - v < 2 * HOOK_SKEW}
        if delivery in self.seen_deliveries:
            return False
        self.seen_deliveries[delivery] = now
        return True

    def on_hook(self, payload):
        kinds = json.dumps(payload)[:2000]
        log.info("webhook reçu : %s", kinds)
        moment = payload.get("moment") if isinstance(payload, dict) else None
        if moment not in ("ask_waiting", "test"):
            return
        ask_id = None if moment == "test" else find_ask_id(payload)
        if ask_id is None and moment == "ask_waiting":
            # Sans numéro dans le message : la demande en attente la plus récente.
            status, listing = self.holyarrs.call("GET", "/api/v1/asks?state=asked&limit=1")
            asks = (listing or {}).get("asks") if isinstance(listing, dict) else None
            if status == 200 and asks:
                ask_id = asks[0].get("id")
        if ask_id is None:
            if moment == "ask_waiting":
                log.warning("demande en attente introuvable")
                return
            self.push_all({
                "title": "Natchofin",
                "body": "Les notifications des demandes fonctionnent.",
                "url": PREFIX + "/open",
                "tag": "natchofin-test",
            })
            return
        status, ask = self.holyarrs.call("GET", f"/api/v1/asks/{ask_id}")
        if status != 200 or not isinstance(ask, dict):
            log.warning("demande %s illisible (HTTP %s)", ask_id, status)
            return
        if ask.get("state") != "asked":
            return
        exp = int(time.time()) + ACTION_TTL
        self.push_all({
            "title": "Nouvelle demande",
            "body": ask_text(ask),
            "image": ask.get("poster") or None,
            "url": f"{PREFIX}/open?ask={ask_id}",
            "tag": f"natchofin-ask-{ask_id}",
            "ask": ask_id,
            "name": ask.get("name"),
            "exp": exp,
            "approve": self.sign(ask_id, "approve", exp),
            "refuse": self.sign(ask_id, "refuse", exp),
        })

    def push_all(self, message: dict):
        body = json.dumps({k: v for k, v in message.items() if v is not None})
        for endpoint, entry in self.store.subscriptions().items():
            try:
                webpush(
                    subscription_info=entry["sub"],
                    data=body,
                    vapid_private_key=self.vapid,
                    vapid_claims={"sub": self.vapid_subject},
                    ttl=24 * 3600,
                    headers={"Urgency": "high"},
                )
            except WebPushException as e:
                code = e.response.status_code if e.response is not None else None
                if code in (404, 410):
                    log.info("abonnement expiré retiré")
                    self.store.drop(endpoint)
                else:
                    detail = e.response.text[:200] if e.response is not None else ""
                    log.warning("envoi refusé (%s) %s", code, detail)
            except Exception as e:  # noqa: BLE001 - un abonnement cassé ne bloque pas les autres
                log.warning("envoi impossible : %s %s", type(e).__name__, str(e)[:200])

    # Boutons ------------------------------------------------------------

    def on_action(self, body: dict):
        ask_id, action = body.get("ask"), body.get("action")
        if not self.verify(ask_id, action, body.get("exp"), body.get("sig")):
            return 403, {"message": "Lien expiré, ouvrez la demande."}
        status, ask = self.holyarrs.call("GET", f"/api/v1/asks/{ask_id}")
        if status != 200 or not isinstance(ask, dict):
            return 404, {"message": "Demande introuvable."}
        name = ask.get("name") or "La demande"
        if ask.get("state") != "asked":
            return 409, {"message": f"{name} : déjà traitée ({ask.get('state_label') or ask.get('state')})."}
        if action == "approve":
            status, _ = self.holyarrs.call("POST", f"/api/v1/asks/{ask_id}/approve", {})
            done = f"{name} : demande approuvée."
        else:
            status, _ = self.holyarrs.call("POST", f"/api/v1/asks/{ask_id}/turn-down", {})
            done = f"{name} : demande refusée."
        if status >= 300:
            log.warning("action %s sur %s refusée (HTTP %s)", action, ask_id, status)
            return 502, {"message": f"{name} : HolyArrs a refusé, ouvrez la demande."}
        return 200, {"message": done}


def make_handler(relay: Relay):
    class Handler(BaseHTTPRequestHandler):
        server_version = "natchofin-notif"

        def log_message(self, fmt, *args):  # journal sans adresses ni cookies
            log.debug(fmt, *args)

        def reply(self, status, payload=None):
            data = b"" if payload is None else json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Cache-Control", "no-store")
            if payload is not None:
                self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def body(self, limit=64 * 1024):
            length = int(self.headers.get("Content-Length") or 0)
            if length > limit:
                raise ValueError("trop long")
            return self.rfile.read(length)

        def json_body(self):
            if not (self.headers.get("Content-Type") or "").startswith("application/json"):
                raise ValueError("pas du JSON")
            return json.loads(self.body() or b"{}")

        def do_GET(self):
            url = urllib.parse.urlsplit(self.path)
            if url.path == PREFIX + "/key":
                return self.reply(200, {"key": relay.store.public_key})
            if url.path == PREFIX + "/open":
                ask = urllib.parse.parse_qs(url.query).get("ask", [""])[0]
                target = relay.public_url + (f"/requests?ask={int(ask)}" if ask.isdigit() else "/requests")
                self.send_response(302)
                self.send_header("Location", target)
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            self.reply(404)

        def do_POST(self):
            route = self.path[len(PREFIX):] if self.path.startswith(PREFIX) else None
            try:
                if route == "/hook":
                    raw = self.body(1024 * 1024)
                    if not relay.hook_ok(self.headers, raw):
                        return self.reply(401)
                    self.reply(204)
                    threading.Thread(target=relay.on_hook, args=(json.loads(raw or b"{}"),), daemon=True).start()
                    return
                if route == "/action":
                    status, payload = relay.on_action(self.json_body())
                    return self.reply(status, payload)
                if route in ("/subscribe", "/unsubscribe"):
                    body = self.json_body()
                    user = relay.holyarrs.approver(self.headers.get("Cookie", ""))
                    if user is None:
                        return self.reply(403, {"message": "Réservé aux personnes qui approuvent les demandes."})
                    sub = body.get("subscription") or {}
                    endpoint = sub.get("endpoint") if route == "/subscribe" else body.get("endpoint")
                    if not isinstance(endpoint, str) or not endpoint.startswith("https://"):
                        return self.reply(400)
                    if route == "/subscribe":
                        keys = sub.get("keys") or {}
                        if not keys.get("p256dh") or not keys.get("auth"):
                            return self.reply(400)
                        relay.store.put({"endpoint": endpoint, "keys": keys}, user)
                        log.info("abonnement ajouté pour l'utilisateur %s", user.get("id"))
                    else:
                        relay.store.drop(endpoint)
                    return self.reply(204)
            except (ValueError, json.JSONDecodeError):
                return self.reply(400)
            self.reply(404)

    return Handler


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    data_dir = os.environ.get("DATA_DIR", "/data")
    store = Store(os.path.join(data_dir, "state.json"))
    relay = Relay(
        store,
        HolyArrs(
            os.environ.get("HOLYARRS_URL", "http://127.0.0.1:16262"),
            os.environ.get("HOLYARRS_HOST", ""),
            os.environ["HOLYARRS_API_KEY"],
        ),
        os.environ["WEBHOOK_SECRET"],
        os.environ["HOLYARRS_PUBLIC_URL"],
        os.environ["VAPID_SUBJECT"],
    )
    host, _, port = os.environ.get("LISTEN", "127.0.0.1:8790").rpartition(":")
    server = ThreadingHTTPServer((host, int(port)), make_handler(relay))
    log.info("relais prêt sur %s:%s", host, port)
    server.serve_forever()


if __name__ == "__main__":
    main()
