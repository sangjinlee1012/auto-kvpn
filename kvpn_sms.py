"""Read a fresh KAIST verification code from the Messages database on this Mac.

When the iPhone forwards SMS to this Mac, every text is stored in
~/Library/Messages/chat.db (an SQLite database). This module opens it
read-only and accepts a code only when all of these hold:
  - the message arrived after the code was requested (newer row and timestamp);
  - it came from the exact sender that sends KAIST VPN codes;
  - it mentions KAIST and verification, and contains exactly one six-digit number.
Anything ambiguous is refused rather than guessed. Message text is never
printed or saved.

macOS protects chat.db: the Auto KVPN app needs Full Disk
Access in System Settings > Privacy & Security.
"""
from contextlib import closing
import os
from pathlib import Path
import re
import sqlite3
import time

# Messages stores dates as nanoseconds since 2001-01-01 (Apple's epoch).
APPLE_EPOCH = 978307200
SENDER_SEARCH_DAYS = 30


class SMSError(Exception):
    pass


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
            raise SMSError("The Messages database does not exist. Open Messages on this Mac and "
                           "check that SMS forwarding from the iPhone works.") from None
        except PermissionError:
            raise SMSError("macOS blocked access to Messages. Turn on Full Disk Access for Auto KVPN in "
                           "System Settings > Privacy & Security > Full Disk Access, then quit and "
                           "reopen it.") from None
        database = None
        try:
            database = sqlite3.connect(self.path.as_uri() + "?mode=ro", uri=True, timeout=2)
            database.execute("PRAGMA query_only=ON")
            database.execute("SELECT ROWID, date, text, attributedBody, handle_id, is_from_me "
                             "FROM message LIMIT 0")
            return database
        except sqlite3.Error as error:
            if database is not None:
                database.close()
            raise SMSError("The Messages file is readable, but SQLite failed: %s." % error) from None

    def mark(self):
        """Record the newest message now, before a code is requested.

        Only messages after this mark can supply the code, so an old code is
        never reused.
        """
        with closing(self._connect()) as database:
            newest_row = database.execute("SELECT coalesce(max(ROWID), 0) FROM message").fetchone()[0]
        return newest_row, int(time.time())

    def _incoming(self, since, after_row=0):
        with closing(self._connect()) as database:
            return database.execute(
                """SELECT handle.id, message.text, message.attributedBody
                   FROM message JOIN handle ON handle.ROWID = message.handle_id
                   WHERE message.is_from_me = 0 AND message.ROWID > ? AND message.date >= ?
                   ORDER BY message.ROWID DESC LIMIT 200""",
                (after_row, int((since - APPLE_EPOCH) * 1e9))).fetchall()

    def find_sender(self):
        """Identify the KAIST VPN code sender from recent texts that mention KVPN."""
        senders = {sender for sender, text, body in self._incoming(time.time() - SENDER_SEARCH_DAYS * 86400)
                   if re.search(r"\bKVPN\b", _message_text(text, body), re.I)
                   and extract_code(_message_text(text, body))}
        if len(senders) != 1:
            raise SMSError("Could not identify one KAIST VPN code sender in the last %d days of "
                           "Messages. Sign in once and enter the code manually so a KVPN text is available for sender recognition." % SENDER_SEARCH_DAYS)
        return next(iter(senders))

    def fresh_code(self, sender, mark):
        """Return one fresh incoming code, or None. Refuse ambiguous messages."""
        after_row, requested_at = mark
        codes = {extract_code(_message_text(text, body))
                 for source, text, body in self._incoming(requested_at, after_row) if source == sender}
        codes.discard(None)
        if len(codes) > 1:
            raise SMSError("More than one fresh KAIST code arrived; refusing to pick one.")
        return next(iter(codes)) if codes else None
