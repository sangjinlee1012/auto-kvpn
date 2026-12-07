"""Code selection from a synthetic Messages database."""
from contextlib import closing
import json
from pathlib import Path
import sqlite3
import tempfile
import time
import unittest
from unittest.mock import patch

import support  # noqa: F401
from kvpn_sms import APPLE_EPOCH, SMSError, SMSReader, extract_code, readiness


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
        """Checks PRG-2 and SGN-2."""
        self.add(sent_at=time.time() - 10)
        mark = self.reader.mark()
        self.add("KAIST 인증 654321", sender=2)
        self.add("KAIST 인증 222222", outgoing=1)
        self.add("KAIST 인증 999999", sent_at=time.time() - 100)
        self.add()
        self.assertEqual(self.reader.fresh_code("KAIST-SENDER", mark), "123456")

    def test_archived_message_body_is_read(self):
        mark = self.reader.mark()
        self.add(text=None, body=b"\xff" + "KAIST 인증번호 [123456]".encode() + b"\x00")
        self.assertEqual(self.reader.fresh_code("KAIST-SENDER", mark), "123456")

    def test_old_code_is_never_reused(self):
        self.add()
        mark = self.reader.mark()
        self.assertIsNone(self.reader.fresh_code("KAIST-SENDER", mark))

    def test_the_newest_of_several_fresh_codes_is_used(self):
        """Checks SGN-3."""
        # SGN-3: a text for an earlier, cancelled request can arrive late, and the newest belongs to
        # the current request.
        mark = self.reader.mark()
        self.add("KVPN OTP number : [111111]")
        self.add("KVPN OTP number : [222222]")
        self.add("KVPN OTP number : [333333]")
        self.assertEqual(self.reader.fresh_code("KAIST-SENDER", mark), "333333")

    def test_sender_is_found_only_when_unique(self):
        self.add("KVPN OTP number : [123456]")
        self.add("KAIST 인증번호는 654321 입니다.", sender=2)  # a general KAIST login, not KVPN
        self.assertEqual(self.reader.find_sender(), "KAIST-SENDER")
        self.add("KVPN OTP number : [654321]", sender=2)
        # Codes from two senders: the sender cannot be told apart, so none is guessed.
        with self.assertRaisesRegex(SMSError, "^no-sender$"):
            self.reader.find_sender()

    def test_unrelated_message_volume_cannot_hide_the_sender_or_a_fresh_code(self):
        self.add("KVPN OTP number : [111111]", sent_at=time.time() - 60)
        mark = self.reader.mark()
        self.add("KVPN OTP number : [123456]")
        for _ in range(250):
            self.add("An unrelated message", sender=2)
        self.assertEqual(self.reader.find_sender(), "KAIST-SENDER")
        self.assertEqual(self.reader.fresh_code("KAIST-SENDER", mark), "123456")

    def test_busy_sender_discovery_still_rejects_another_sender(self):
        """Checks SGN-2."""
        self.add("KVPN OTP number : [654321]", sender=2)
        for _ in range(250):
            self.add("KVPN OTP number : [123456]")
        with self.assertRaisesRegex(SMSError, "^no-sender$"):
            self.reader.find_sender()

    def test_missing_sender_asks_for_one_manual_code(self):
        with self.assertRaises(SMSError) as caught:
            self.reader.find_sender()
        self.assertEqual(caught.exception.reason, "no-sender")

    def test_readiness_names_the_cause_for_the_setup_checklist(self):
        self.assertEqual(readiness(self.reader)["reason"], "no-sender")
        self.add("KVPN OTP number : [123456]", sent_at=time.time() - 86400)
        # Codes only: the app owns the Setup sentence.
        report = readiness(self.reader)
        self.assertEqual((report["ready"], report["reason"]), (True, None))
        self.assertEqual(readiness(SMSReader(self.path.with_name("missing.db"))), {"ready": False, "reason": "no-messages"})

    def test_readiness_reports_when_the_newest_kvpn_text_arrived_and_nothing_of_it(self):
        """Checks RDY-2."""
        nine_hours_ago = time.time() - 9 * 3600
        self.add("KVPN OTP number : [111111]", sent_at=time.time() - 3 * 86400)
        self.add("KVPN OTP number : [222222]", sent_at=nine_hours_ago)
        self.add("An unrelated message", sender=2)
        report = readiness(self.reader)
        self.assertEqual(set(report), {"ready", "reason", "last_text_at"})
        self.assertAlmostEqual(report["last_text_at"], nine_hours_ago, delta=1)
        # A time only: the text and its code never leave the database.
        self.assertNotIn("222222", json.dumps(report))

    def test_database_is_read_only(self):
        """Checks PRG-5."""
        with closing(self.reader._connect()) as database:
            with self.assertRaises(sqlite3.OperationalError):
                database.execute("DELETE FROM message")

    def test_missing_database_is_not_created(self):
        missing = self.path.with_name("missing.db")
        with self.assertRaises(SMSError) as caught:
            SMSReader(missing).mark()
        self.assertEqual(caught.exception.reason, "no-messages")
        self.assertFalse(missing.exists())

    def test_permission_problem_names_the_app(self):
        with patch("kvpn_sms.os.open", side_effect=PermissionError(1, "Operation not permitted")):
            with self.assertRaises(SMSError) as caught:
                self.reader.mark()
        self.assertEqual(caught.exception.reason, "permission")

    def test_schema_problem_is_not_reported_as_permission(self):
        self.database.execute("DROP TABLE message")
        self.database.commit()
        with self.assertRaises(SMSError) as caught:
            self.reader.mark()
        self.assertEqual(caught.exception.reason, "database")


class ReasonCodeTests(unittest.TestCase):
    def test_every_raised_reason_is_in_the_shared_set(self):
        # The app reads REASONS through WorkerCodeTests, so a reason missing from it has no sentence.
        import kvpn_sms
        self.assertEqual(support.string_literals("kvpn_sms.py", call="SMSError"), set(kvpn_sms.REASONS))

if __name__ == "__main__":
    unittest.main()
