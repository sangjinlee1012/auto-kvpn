"""Code selection from a synthetic Messages database."""
from contextlib import closing
from pathlib import Path
import sqlite3
import tempfile
import time
import unittest
from unittest.mock import patch

import support  # noqa: F401
from kvpn_sms import APPLE_EPOCH, SMSError, SMSReader, extract_code


class SMSTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name) / "chat.db"
        self.database = sqlite3.connect(self.path)
        self.addCleanup(self.database.close)
        self.database.executescript(
            'CREATE TABLE handle (id TEXT); '
            'CREATE TABLE message (guid TEXT, date INTEGER, text TEXT, attributedBody BLOB, '
            'handle_id INTEGER, is_from_me INTEGER); '
            'INSERT INTO handle VALUES ("KAIST-SENDER"), ("OTHER");')
        self.reader = SMSReader(self.path)

    def add(self, text="KAIST 인증번호 [123456]", sender=1, sent_at=None, outgoing=0, body=None):
        self.database.execute("INSERT INTO message VALUES (?,?,?,?,?,?)",
                              ("id", int(((sent_at or time.time()) - APPLE_EPOCH) * 1e9), text, body,
                               sender, outgoing))
        self.database.commit()

    def test_code_needs_kaist_context_and_one_six_digit_number(self):
        self.assertEqual(extract_code("KAIST 인증번호 [123456]"), "123456")
        for text in ("Google 인증번호 123456", "KAIST 전화 123456", "KAIST 인증 123456 654321",
                     "KAIST 인증번호 1234567"):
            with self.subTest(text=text):
                self.assertIsNone(extract_code(text))

    def test_only_fresh_incoming_code_from_the_sender_is_used(self):
        self.add(sent_at=time.time() - 10)
        mark = self.reader.mark()
        self.add("KAIST 인증 654321", sender=2)
        self.add("KAIST 인증 222222", outgoing=1)
        self.add("KAIST 인증 999999", sent_at=time.time() - 100)
        self.add()
        self.assertEqual(self.reader.wait_for_code("KAIST-SENDER", mark), "123456")

    def test_archived_message_body_is_read(self):
        mark = self.reader.mark()
        self.add(text=None, body=b"\xff" + "KAIST 인증번호 [123456]".encode() + b"\x00")
        self.assertEqual(self.reader.wait_for_code("KAIST-SENDER", mark), "123456")

    def test_old_code_is_never_reused(self):
        self.add()
        mark = self.reader.mark()
        with patch("kvpn_sms.time.sleep"), patch("kvpn_sms.time.monotonic", side_effect=[0, 0, 200]):
            with self.assertRaisesRegex(SMSError, "No fresh"):
                self.reader.wait_for_code("KAIST-SENDER", mark)

    def test_two_fresh_codes_are_refused(self):
        mark = self.reader.mark()
        self.add()
        self.add("KAIST 인증 654321")
        with self.assertRaisesRegex(SMSError, "More than one"):
            self.reader.wait_for_code("KAIST-SENDER", mark)

    def test_cancel_stops_waiting(self):
        with self.assertRaisesRegex(SMSError, "Stopped"):
            self.reader.wait_for_code("KAIST-SENDER", (0, time.time()), cancelled=lambda: True)

    def test_sender_is_found_only_when_unique(self):
        self.add("KVPN OTP number : [123456]")
        self.add("KAIST 인증번호는 654321 입니다.", sender=2)  # a general KAIST login, not KVPN
        self.assertEqual(self.reader.find_sender(), "KAIST-SENDER")
        self.add("KVPN OTP number : [654321]", sender=2)
        with self.assertRaisesRegex(SMSError, "one KAIST VPN code sender"):
            self.reader.find_sender()

    def test_database_is_read_only(self):
        with closing(self.reader._connect()) as database:
            with self.assertRaises(sqlite3.OperationalError):
                database.execute("DELETE FROM message")

    def test_missing_database_is_not_created(self):
        missing = self.path.with_name("missing.db")
        with self.assertRaises(SMSError):
            SMSReader(missing).mark()
        self.assertFalse(missing.exists())

    def test_permission_problem_names_the_terminal(self):
        with patch.dict("os.environ", {"TERM_PROGRAM": "ghostty"}), \
             patch("kvpn_sms.os.open", side_effect=PermissionError(1, "Operation not permitted")):
            with self.assertRaisesRegex(SMSError, "Full Disk Access for Ghostty"):
                self.reader.mark()

    def test_schema_problem_is_not_reported_as_permission(self):
        self.database.execute("DROP TABLE message")
        self.database.commit()
        with self.assertRaisesRegex(SMSError, "readable, but SQLite failed"):
            self.reader.mark()


if __name__ == "__main__":
    unittest.main()
