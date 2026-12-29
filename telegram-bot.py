"""Telegram bot for the local AI: carries messages between your Telegram account and Strata.

    telegram-bot setup    connect it to a bot and to your account (once)
    telegram-bot          run it (the telegram-bot service in ai-home.nix does this)

It asks Telegram for new messages, so no port is opened on this PC. It answers one Telegram
account and ignores everybody else. It can only chat: it runs no commands and reads no files
here. The conversation is kept in memory, until /new or until the bot stops.

The bot's token is in ~/.config/telegram-bot/config.json, never in the (public) NixOS config.
"""
import base64
import getpass
import http.client
import json
import os
import queue
import re
import socket
import subprocess
import sys
import threading
import time
import traceback
import urllib.error
import urllib.request
from datetime import date
from pathlib import Path

TELEGRAM = "https://api.telegram.org"
STRATA = ("127.0.0.1", 8080)
CONFIG = Path.home() / ".config/telegram-bot/config.json"

SYSTEM = (
    "You are a helpful assistant, talking with your user through Telegram, usually on a phone. "
    "Answer in the language the user writes in. Be brief unless asked for detail. "
    "Markdown is displayed. Today is {today}."
)
LEVELS = {"off": "none", "low": "low", "medium": "medium", "high": "high"}
HELP = """Send me a message or a picture.

/new - start a new conversation
/stop - stop the current answer
/think off, low, medium or high - how long I think before answering"""


# ---------------------------------------------------------------- Telegram

class TelegramError(Exception):
    def __init__(self, code, text, retry_after=0):
        super().__init__(f"{text} ({code})" if code else text)
        self.code = code  # 0: no connection
        self.retry_after = retry_after


class Telegram:
    def __init__(self, token):
        self.token = token

    def open(self, path, data=None, wait=20):
        request = urllib.request.Request(TELEGRAM + path, data, {"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=wait) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            try:
                reply = json.load(error)
            except ValueError:
                reply = {}
            retry_after = reply.get("parameters", {}).get("retry_after", 0)
            raise TelegramError(error.code, reply.get("description", "Telegram error"), retry_after) from None
        except (OSError, http.client.HTTPException) as error:
            raise TelegramError(0, f"no connection to Telegram: {type(error).__name__}") from None

    def call(self, method, wait=20, **params):
        reply = self.open(f"/bot{self.token}/{method}", json.dumps(params).encode(), wait)
        return json.loads(reply)["result"]

    def deliver(self, method, **params):
        """A call that has to get through: waits out network trouble and rate limits."""
        for pause in (2, 5, 15, 30, 60, None):
            try:
                return self.call(method, **params)
            except TelegramError as error:
                temporary = error.code in (0, 429) or error.code >= 500
                if pause is None or not temporary:
                    raise
                time.sleep(max(pause, error.retry_after))

    def send(self, chat, markdown):
        for part in split(markdown, 20000):
            try:
                self.deliver("sendRichMessage", chat_id=chat, rich_message={"markdown": tidy(part)})
            except TelegramError as error:
                if error.code != 400:
                    raise
                print(f"Sent as plain text, Telegram refused the formatting: {error}")
                for piece in split(part, 3500):
                    self.deliver("sendMessage", chat_id=chat, text=piece)

    def download(self, file_id):
        path = self.call("getFile", file_id=file_id)["file_path"]
        return self.open(f"/file/bot{self.token}/{path}", wait=60)


def split(text, size):
    """Cut a long text into parts, at line ends where possible."""
    while len(text) > size:
        cut = text.rfind("\n", size // 2, size) + 1 or size
        yield text[:cut]
        text = text[cut:]
    if text.strip():
        yield text


def tidy(markdown):
    """Outside code, show HTML tags as text and picture links as links.

    Telegram would otherwise turn them into buttons and pictures, and fetch the pictures' addresses.
    """
    pieces = re.split(r"(```.*?(?:```|\Z)|`[^`\n]*`)", markdown, flags=re.DOTALL)
    for i in range(0, len(pieces), 2):
        pieces[i] = re.sub(r"<(?=[a-zA-Z/!])", r"\\<", pieces[i]).replace("![", "[")
    return "".join(pieces)


# ---------------------------------------------------------------- Strata

class StrataError(Exception):
    pass


class Answer:
    """One answer while it is being written."""

    def __init__(self):
        self.text = ""
        self.stopped = False
        self.done = threading.Event()
        self.socket = None

    def stop(self):
        """Hang up: Strata stops generating when its client goes away."""
        self.stopped = True
        if self.socket:
            try:
                self.socket.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def fetch(self, messages, effort):
        request = {"model": "local", "stream": True, "messages": messages, "reasoning_effort": effort}
        try:
            finished = self.read_stream(json.dumps(request))
        except ConnectionRefusedError:
            raise StrataError("Strata isn't running. Start it on the PC with `strata launch`.") from None
        except (OSError, ValueError, http.client.HTTPException) as error:
            finished = self.stopped
            if not finished:
                print(f"Lost Strata: {error!r}")
        if not (finished or self.stopped):
            raise StrataError("Strata stopped in the middle of the answer. See its window on the PC.")

    def read_stream(self, request):
        """Collect the answer. True when it arrived whole."""
        connection = http.client.HTTPConnection(*STRATA, timeout=900)
        connection.connect()
        self.socket = connection.sock
        try:
            if self.stopped:
                return False
            connection.request("POST", "/v1/chat/completions", request, {"Content-Type": "application/json"})
            response = connection.getresponse()
            if response.status != 200:
                raise StrataError(problem(json.loads(response.read())))
            for line in response:
                if not line.startswith(b"data:"):
                    continue  # empty line or keep-alive
                data = line[5:].strip()
                if data == b"[DONE]":
                    return True
                event = json.loads(data)
                if event.get("error"):
                    raise StrataError(problem(event))
                for choice in event.get("choices", []):
                    self.text += choice.get("delta", {}).get("content") or ""
            return False
        finally:
            connection.close()


def problem(reply):
    error = reply.get("error")
    text = error.get("message") if isinstance(error, dict) else error
    if "context" in str(text):
        return "This conversation is too long for the model. Send /new to start over."
    return f"Strata says: {text or 'unknown error'}"


# ---------------------------------------------------------------- the bot

class Bot:
    def __init__(self, token, owner):
        self.telegram = Telegram(token)
        self.owner = owner
        self.inbox = queue.Queue()
        self.answer = Answer()
        self.history = []
        self.level = "low"

    def run(self):
        """Receive messages. They are answered one by one in a second thread, so /stop always works."""
        threading.Thread(target=self.work, daemon=True).start()
        print("Waiting for messages")
        offset = 0
        while True:
            try:
                updates = self.telegram.call(
                    "getUpdates", wait=70, timeout=50, offset=offset,
                    allowed_updates=["message", "stopped_message_generation"])
            except TelegramError as error:
                print(error)
                if error.code in (401, 404):
                    print("The bot's token no longer works. Run: telegram-bot setup")
                    sys.exit(78)
                time.sleep(max(5, error.retry_after))
                continue
            for update in updates:
                offset = update["update_id"] + 1
                self.receive(update)

    def receive(self, update):
        event = update.get("message") or update.get("stopped_message_generation")
        if not event:
            return
        # In a private chat the chat's number is the other person's account number
        if event["chat"]["id"] != self.owner:
            print(f"Ignored chat {event['chat']['id']}")
            return
        command = event.get("text", "").strip().lower()
        if "stopped_message_generation" in update or command in ("/stop", "/new"):
            self.answer.stop()
        if "message" in update and command != "/stop":
            self.inbox.put(event)

    def work(self):
        while True:
            message = self.inbox.get()
            try:
                self.handle(message)
            except TelegramError as error:
                print(f"Could not reply: {error}")
            except Exception:
                traceback.print_exc()

    def handle(self, message):
        words = message.get("text", "").lower().split()
        if words and words[0] in ("/start", "/help"):
            self.telegram.send(self.owner, HELP)
        elif words and words[0] == "/new":
            self.history = []
            self.telegram.send(self.owner, "New conversation.")
        elif words and words[0] == "/think":
            if words[-1] in LEVELS:
                self.level = words[-1]
            self.telegram.send(self.owner, f"Thinking: {self.level}. Choices: {', '.join(LEVELS)}.")
        else:
            self.reply(message)

    def reply(self, message):
        self.answer = answer = Answer()
        drafts = threading.Thread(target=self.show_drafts, args=(answer, message["message_id"]), daemon=True)
        drafts.start()
        note = ""
        today = date.today().strftime("%A %d %B %Y")
        messages = self.history or [{"role": "system", "content": SYSTEM.format(today=today)}]
        try:
            messages = messages + [{"role": "user", "content": self.read(message)}]
            answer.fetch(messages, LEVELS[self.level])
        except (StrataError, TelegramError) as error:
            note = str(error)
        finally:
            answer.done.set()
            drafts.join()
        if answer.text.strip():
            self.history = messages + [{"role": "assistant", "content": answer.text}]
        if answer.stopped:
            note = "Stopped."
        elif not answer.text.strip() and not note:
            note = "The model gave no answer. Try again, or change /think."
        self.telegram.send(self.owner, f"{answer.text}\n\n{note}".strip())

    def read(self, message):
        """The message in the form Strata takes: text, or text and a picture."""
        text = message.get("text") or message.get("caption") or ""
        file = (message.get("photo") or [None])[-1] or message.get("document")  # the last photo size is the largest
        if not file:
            if not text:
                raise StrataError("I can only read text and pictures.")
            return text
        kind = file.get("mime_type", "image/jpeg")
        if not kind.startswith("image/"):
            raise StrataError("I can only read text and pictures.")
        picture = base64.b64encode(self.telegram.download(file["file_id"])).decode()
        return [
            {"type": "text", "text": text or "What is in this picture?"},
            {"type": "image_url", "image_url": {"url": f"data:{kind};base64,{picture}"}},
        ]

    def show_drafts(self, answer, draft_id):
        """Show the answer growing, with a Stop button. Telegram drops a draft after 30 s, so repeat it."""
        shown, when, pause = None, 0, 0
        while not answer.done.wait(pause):
            pause = 1
            text = answer.text[-20000:]
            if text == shown and time.monotonic() - when < 15:
                continue
            draft = {"markdown": tidy(text)} if text.strip() else {"html": "<tg-thinking>Thinking...</tg-thinking>"}
            try:
                self.telegram.call("sendRichMessageDraft", wait=10, chat_id=self.owner, draft_id=draft_id,
                                   rich_message=draft, can_stop=True, keep_on_stop=True)
            except TelegramError as error:
                # Only the preview is missing. The finished answer is sent separately.
                answer.done.wait(error.retry_after)
            shown, when = text, time.monotonic()


# ---------------------------------------------------------------- setup

def service(action):
    subprocess.run(["systemctl", "--user", action, "telegram-bot"], check=False)


def setup():
    print("In Telegram, open @BotFather, send /newbot and follow it. It gives you a token.\n")
    telegram = Telegram(getpass.getpass("Paste the token (it stays hidden): ").strip())
    try:
        name = telegram.call("getMe")["username"]
        service("stop")  # only one program at a time may read the bot's messages
        print(f"\nNow open https://t.me/{name} and send it a message. Waiting...")
        owner = find_owner(telegram)
        telegram.call("setMyCommands", commands=[
            {"command": "new", "description": "Start a new conversation"},
            {"command": "stop", "description": "Stop the current answer"},
            {"command": "think", "description": "off, low, medium or high"},
        ])
    except (TelegramError, http.client.InvalidURL) as error:
        sys.exit(f"That didn't work: {error if isinstance(error, TelegramError) else 'not a token'}")

    CONFIG.parent.mkdir(parents=True, exist_ok=True)
    CONFIG.unlink(missing_ok=True)
    with open(os.open(CONFIG, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as file:
        json.dump({"token": telegram.token, "owner": owner}, file)
    service("restart")
    telegram.send(owner, f"Connected.\n\n{HELP}")
    print(f"\nDone. Only your account ({owner}) gets answers.")


def find_owner(telegram):
    offset = 0
    while True:
        for update in telegram.call("getUpdates", wait=70, timeout=50, offset=offset, allowed_updates=["message"]):
            offset = update["update_id"] + 1
            chat = update.get("message", {}).get("chat", {})
            if chat.get("type") != "private":
                continue
            name = " ".join(chat.get(key, "") for key in ("first_name", "last_name", "username"))
            name = "".join(c for c in name if c.isprintable())
            if input(f"Message from {name} (account {chat['id']}). Is that you? [y/N] ").strip().lower() == "y":
                telegram.call("getUpdates", offset=offset, timeout=0)  # mark it as read
                return chat["id"]


def main():
    if sys.argv[1:] == ["setup"]:
        setup()
    elif sys.argv[1:]:
        sys.exit(__doc__)
    elif not CONFIG.exists():
        sys.exit("Not set up yet. Run: telegram-bot setup")
    else:
        Bot(**json.loads(CONFIG.read_text())).run()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("\nStopped.")
