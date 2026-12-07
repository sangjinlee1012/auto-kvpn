"""Read a fresh KAIST verification code from the Messages database on this Mac.

When the iPhone forwards SMS to this Mac, every text is stored in
~/Library/Messages/chat.db (an SQLite database). This module opens it
read-only and accepts a code only when all of these hold:
  - the message arrived after the code was requested (newer row and timestamp);
  - it came from the exact sender that sends KAIST VPN codes;
  - it mentions KAIST and verification, and contains exactly one six-digit number.
When several such codes arrived, the newest is used, because a text for an
earlier, cancelled request can arrive late. A sender that cannot be told
apart from another is refused rather than guessed. Message text is never
printed or saved.

macOS protects chat.db: the Auto KVPN app needs Full Disk
Access in System Settings > Privacy & Security.

Run as `kvpn_sms.py --check`, it prints whether codes can be read now, as
JSON {"ready", "reason", "message"}, for the app's Setup checklist.
"""
from contextlib import closing
import json
import os
from pathlib import Path
import re
import sqlite3
import time

# Messages stores dates as nanoseconds since 2001-01-01 (Apple's epoch).
APPLE_EPOCH = 978307200
SENDER_SEARCH_DAYS = 30


class SMSError(Exception):
    """Why codes cannot be read. `reason` names the cause for the app, which offers the matching
    action: permission, no-messages, no-sender or database. The message says what to do."""

    def __init__(self, reason, message):
        super().__init__(message)
        self.reason = reason


def extract_code(text):
    """Return the single six-digit code of a KAIST verification text, else None."""
    if not re.search(r"KAIST|카이스트|한국과학기술원|kvpn", text, re.I):
        return None
    if not re.search(r"인증|verification|authentication|one.time|OTP", text, re.I):
        return None
    codes = set(re.findall(r"(?<![\dA-Za-z])\d{6}(?![\dA-Za-z])", text))
    return next(iter(codes)) if len(codes) == 1 else None


def _message_text(text, attributed_body):
    # Newer macOS versions leave `text` empty and keep the words in an archived
    # attributed string. Its UTF-8 bytes still contain the text; the strict checks
    # in extract_code make stray bytes harmless.
    if text:
        return text
    return bytes(attributed_body or b"").decode("utf-8", errors="ignore")


class SMSReader:
    def __init__(self, path=None):
        self.path = Path(path or Path.home() / "Library/Messages/chat.db")

    def _connect(self):
        # Check file access separately so a permission problem is not reported
        # as a database problem (or the other way round).
        try:
            os.close(os.open(self.path, os.O_RDONLY))
        except FileNotFoundError:
            raise SMSError("no-messages", "Messages on this Mac has no texts, so the SMS code cannot be read "
                           "automatically. On your iPhone, turn on Settings > Apps > Messages > Text Message "
                           "Forwarding for this Mac, and the code is read when it arrives. Or enter the code by "
                           "hand.") from None
        except PermissionError:
            raise SMSError("permission", "macOS does not let Auto KVPN read Messages, so the SMS code cannot "
                           "be read automatically. Turn on Auto KVPN in Full Disk Access, and the code is read "
                           "as soon as macOS allows it. Or enter the code by hand.") from None
        database = None
        try:
            database = sqlite3.connect(self.path.as_uri() + "?mode=ro", uri=True, timeout=2)
            database.execute("PRAGMA query_only=ON")
            deadline = time.monotonic() + 2
            database.set_progress_handler(lambda: time.monotonic() >= deadline, 1000)
            database.execute("SELECT ROWID, date, text, attributedBody, handle_id, is_from_me "
                             "FROM message LIMIT 0")
            return database
        except sqlite3.Error as error:
            if database is not None:
                database.close()
            raise SMSError("database", "Messages could not be read (SQLite: %s), so enter the code by hand."
                           % error) from None

    def mark(self):
        """Record the newest message now, before a code is requested.

        Only messages after this mark can supply the code, so an old code is
        never reused.
        """
        try:
            with closing(self._connect()) as database:
                newest_row = database.execute("SELECT coalesce(max(ROWID), 0) FROM message").fetchone()[0]
        except sqlite3.Error:
            raise SMSError("database", "Messages is busy or could not be read. Enter this code by hand.") from None
        return newest_row, int(time.time())

    def _incoming(self, since, after_row=0, sender=None):
        """Stream the relevant window with bounded memory and a two-second query budget.

        Unrelated texts cannot consume a row limit before sender/code validation.
        A query that cannot finish reports uncertainty instead of selecting from a partial scan.
        """
        try:
            with closing(self._connect()) as database:
                query = """SELECT handle.id, message.text, message.attributedBody
                           FROM message JOIN handle ON handle.ROWID = message.handle_id
                           WHERE message.is_from_me = 0 AND message.ROWID > ? AND message.date >= ?"""
                parameters = [after_row, int((since - APPLE_EPOCH) * 1e9)]
                if sender is not None:
                    query += " AND handle.id = ?"
                    parameters.append(sender)

                # Arrival order on this Mac, so that the last row is the newest text.
                query += " ORDER BY message.ROWID"
                yield from database.execute(query, parameters)
        except sqlite3.Error:
            raise SMSError("database", "Messages is busy or the lookup could not finish. Enter this code by hand.") from None

    def find_sender(self):
        """Identify the KAIST VPN code sender from recent texts that mention KVPN."""
        senders = set()
        for sender, text, body in self._incoming(time.time() - SENDER_SEARCH_DAYS * 86400):
            message = _message_text(text, body)
            if re.search(r"\bKVPN\b", message, re.I) and extract_code(message):
                senders.add(sender)
                if len(senders) > 1:
                    raise SMSError("no-sender", "KVPN code texts in Messages come from more than one sender, so the "
                                   "right one cannot be chosen. Enter the code by hand.")
        if not senders:
            raise SMSError("no-sender", "No KVPN code text from the last %d days is in Messages. Type the next "
                           "code by hand once. Later codes are then read automatically." % SENDER_SEARCH_DAYS)
        return next(iter(senders))

    def fresh_code(self, sender, mark):
        """Return the newest code that arrived after `mark`, or None."""
        after_row, requested_at = mark
        newest = None
        for _, text, body in self._incoming(requested_at, after_row, sender):
            code = extract_code(_message_text(text, body))
            if code is not None:
                newest = code
        return newest


def readiness(reader=None):
    """Check Messages access and whether a KVPN sender can be identified."""
    try:
        (reader or SMSReader()).find_sender()
    except SMSError as error:
        return {"ready": False, "reason": error.reason, "message": str(error)}
    return {"ready": True, "reason": None, "message": "Messages access OK · KVPN sender recognized."}


if __name__ == "__main__":
    import sys
    if sys.argv[1:] != ["--check"]:
        sys.exit("Usage: kvpn_sms.py --check")
    print(json.dumps(readiness()))
