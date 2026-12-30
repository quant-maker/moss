"""Local, network-free integration tests for send_trial_apk.py."""

import contextlib
from email import policy
from email.parser import BytesParser
from email.utils import parseaddr
import hashlib
import io
import json
from pathlib import Path
import smtplib
import ssl
import tempfile
import unittest
from unittest import mock
import zipfile

from tools import send_trial_apk as mailer


SOURCE_SHA = "0123456789abcdef0123456789abcdef01234567"
RUN_ID = "1234567890"
SMTP_USER = "test@example.test"
MAIL_TO = "owner@example.test"
SMTP_PASS = "AUTH_ONLY_TEST_SECRET"


class SendTrialApkTest(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp_dir.cleanup)
        root = Path(self.temp_dir.name)
        self.out = root / "out"
        self.out.mkdir()
        self.apk = self.out / "moss-main-arm64-v8a.apk"
        with zipfile.ZipFile(str(self.apk), "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("AndroidManifest.xml", b"<manifest package='app.moss.moss' />")
            archive.writestr("classes.dex", b"dummy-dex\n")
            archive.writestr("lib/arm64-v8a/libapp.so", b"dummy-app-library\n")
            archive.writestr("payload.bin", b"verified-trial-padding-" * 100)
        self.apk_data = self.apk.read_bytes()
        self.report_path = self.out / "trial-audit.json"
        self.write_report()

    def env(self):
        return {
            "SMTP_USER": SMTP_USER,
            "SMTP_PASS": SMTP_PASS,
            "MAIL_TO": MAIL_TO,
            "GITHUB_SHA": SOURCE_SHA,
            "GITHUB_RUN_ID": RUN_ID,
            "GITHUB_REPOSITORY": "quant-maker/moss",
        }

    def report(self):
        return {
            "schema": "moss.android_trial.audit.v1",
            "ok": True,
            "signature_verified": True,
            "version_verified": True,
            "apk_sha256": hashlib.sha256(self.apk_data).hexdigest(),
            "apk_bytes": len(self.apk_data),
            "expected_version_name": "0.82.0",
            "expected_version_code": 820,
            "github_sha": SOURCE_SHA,
            "run_id": RUN_ID,
            "source_revision": SOURCE_SHA,
        }

    def write_report(self, **changes):
        report = self.report()
        for name, value in changes.items():
            if value is mock.DEFAULT:
                report.pop(name, None)
            else:
                report[name] = value
        self.report_path.write_text(json.dumps(report), encoding="utf-8")

    def args(self):
        return ["--out-dir", str(self.out), "--report", str(self.report_path)]

    def fake_factory(self, fail_on=None, exception=None, refused=False, quit_error=False):
        instances = []

        class FakeSMTP(object):
            def __init__(self, host, port, timeout):
                self.host = host
                self.port = port
                self.timeout = timeout
                self.events = ["connect"]
                self.message = None
                self.context = None
                self.login_user = None
                self.login_password = None
                instances.append(self)

            def _fail(self, event):
                self.events.append(event)
                if fail_on == event:
                    raise exception

            def ehlo(self):
                self._fail("ehlo")

            def starttls(self, context):
                self.context = context
                self._fail("starttls")

            def login(self, user, password):
                self.login_user = user
                self.login_password = password
                self.events.append("login")
                if fail_on == "login":
                    raise exception

            def send_message(self, message):
                self.events.append("send_message")
                self.message = message
                if fail_on == "send_message":
                    raise exception
                return {MAIL_TO: (550, b"synthetic refusal")} if refused else {}

            def quit(self):
                self.events.append("quit")
                if quit_error:
                    raise smtplib.SMTPException("synthetic " + SMTP_PASS)

            def close(self):
                self.events.append("close")

        def factory(host, port, timeout):
            return FakeSMTP(host, port, timeout)

        return factory, instances

    def run_main(self, environ=None, factory=None, extra_args=None):
        if factory is None:
            factory, instances = self.fake_factory()
        else:
            instances = factory.instances if hasattr(factory, "instances") else []
        stdout = io.StringIO()
        stderr = io.StringIO()
        argv = self.args() + (extra_args or [])
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = mailer.main(
                argv,
                environ=self.env() if environ is None else environ,
                smtp_factory=factory,
            )
        return code, stdout.getvalue(), stderr.getvalue(), instances

    def assert_no_credentials_in_output(self, output):
        self.assertNotIn(SMTP_PASS, output)
        self.assertNotIn(SMTP_USER, output)
        self.assertNotIn(MAIL_TO, output)

    def assert_blocked_without_smtp(self, code, stdout, stderr, instances, required=None):
        self.assertEqual(1, code)
        self.assertEqual("", stdout)
        self.assertIn("mail not sent", stderr)
        if required is not None:
            self.assertIn(required, stderr)
        self.assertEqual([], instances)
        self.assert_no_credentials_in_output(stdout + stderr)

    def test_verified_apk_message_and_tls_sequence(self):
        factory, instances = self.fake_factory()
        code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assertEqual(0, code, stderr)
        self.assertEqual("", stderr)
        self.assertEqual(1, len(instances))
        smtp = instances[0]
        self.assertEqual("smtp.163.com", smtp.host)
        self.assertEqual(587, smtp.port)
        self.assertEqual(30, smtp.timeout)
        self.assertEqual(
            ["connect", "ehlo", "starttls", "ehlo", "login", "send_message", "quit"],
            smtp.events,
        )
        self.assertIsInstance(smtp.context, ssl.SSLContext)
        self.assertEqual(ssl.CERT_REQUIRED, smtp.context.verify_mode)
        self.assertTrue(smtp.context.check_hostname)
        self.assertEqual(SMTP_USER, smtp.login_user)
        self.assertEqual(SMTP_PASS, smtp.login_password)

        # Parse the serialized MIME exactly as a receiver would, rather than
        # trusting the in-memory metadata or an uninspected attachment object.
        message = BytesParser(policy=policy.default).parsebytes(smtp.message.as_bytes())
        self.assertEqual("Moss 0.82.0+820 verified trial APK", message["Subject"])
        self.assertEqual(("Moss Trial Builder", SMTP_USER), parseaddr(message["From"]))
        self.assertEqual("", parseaddr(message["From"])[0].replace("Moss Trial Builder", ""))
        self.assertEqual(MAIL_TO, message["To"])
        attachments = [part for part in message.walk()
                       if part.get_content_disposition() == "attachment"]
        self.assertEqual(1, len(attachments))
        attachment = attachments[0]
        self.assertEqual("application/vnd.android.package-archive", attachment.get_content_type())
        self.assertEqual(self.apk.name, attachment.get_filename())
        self.assertEqual(self.apk_data, attachment.get_payload(decode=True))
        body_parts = [part for part in message.walk()
                      if part.get_content_type() == "text/plain"
                      and part.get_content_disposition() is None]
        self.assertEqual(1, len(body_parts))
        body = body_parts[0].get_payload(decode=True).decode("utf-8")
        self.assertIn("Version: 0.82.0+820", body)
        self.assertIn("Commit: " + SOURCE_SHA, body)
        self.assertIn(
            "CI run: https://github.com/quant-maker/moss/actions/runs/" + RUN_ID, body)
        self.assertIn("APK bytes: %d" % len(self.apk_data), body)
        expected_sha = hashlib.sha256(self.apk_data).hexdigest()
        self.assertIn("APK SHA-256: " + expected_sha, body)
        self.assert_no_credentials_in_output(body)
        self.assertNotIn(SMTP_PASS, smtp.message.as_string())
        self.assertIn("Verified APK email submitted for configured MAIL_TO recipient", stdout)
        self.assertIn("version=0.82.0+820", stdout)
        self.assertIn("sha256=" + expected_sha, stdout)
        self.assert_no_credentials_in_output(stdout + stderr)

    def test_source_sha_argument_uses_only_nonsecret_metadata(self):
        factory, instances = self.fake_factory()
        environ = self.env()
        del environ["GITHUB_SHA"]
        code, _, stderr, _ = self.run_main(
            environ=environ, factory=factory, extra_args=["--source-sha", SOURCE_SHA])
        self.assertEqual(0, code, stderr)
        self.assertEqual("send_message", instances[0].events[-2])

    def test_missing_or_empty_secret_never_constructs_smtp(self):
        for name in mailer.SECRET_NAMES:
            for empty in (False, True):
                with self.subTest(name=name, empty=empty):
                    factory, instances = self.fake_factory()
                    environ = self.env()
                    if empty:
                        environ[name] = "  "
                    else:
                        del environ[name]
                    code, stdout, stderr, _ = self.run_main(environ=environ, factory=factory)
                    self.assert_blocked_without_smtp(
                        code, stdout, stderr, instances, required=name)
                    self.assertIn("quant-maker/moss", stderr)

    def test_audit_gates_block_delivery(self):
        cases = (
            ("audit failed", {"ok": False}),
            ("bad signature", {"signature_verified": False}),
            ("unknown signature", {"signature_verified": mock.DEFAULT}),
            ("bad version", {"version_verified": False}),
            ("SHA mismatch", {"apk_sha256": "f" * 64}),
            ("byte mismatch", {"apk_bytes": len(self.apk_data) + 1}),
            ("source mismatch", {"source_revision": "f" * 40}),
            ("run mismatch", {"run_id": "999"}),
            ("wrong schema", {"schema": "untrusted.custom.audit"}),
        )
        for label, changes in cases:
            with self.subTest(label=label):
                self.write_report(**changes)
                factory, instances = self.fake_factory()
                code, stdout, stderr, _ = self.run_main(factory=factory)
                self.assert_blocked_without_smtp(code, stdout, stderr, instances)
                self.write_report()

    def test_missing_report_blocks_delivery(self):
        self.report_path.unlink()
        factory, instances = self.fake_factory()
        code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assert_blocked_without_smtp(code, stdout, stderr, instances, required="audit report")

    def test_actual_zip_crc_is_checked_even_with_matching_report_hash(self):
        marker = b"<manifest package='app.moss.moss' />"
        # Stored payload makes this a real CRC mismatch in the ZIP bytes, not
        # a mocked verifier result or a search through deflated content.
        with zipfile.ZipFile(str(self.apk), "w", zipfile.ZIP_STORED) as archive:
            archive.writestr("AndroidManifest.xml", marker)
        corrupted = bytearray(self.apk.read_bytes())
        offset = corrupted.find(marker)
        self.assertGreaterEqual(offset, 0)
        corrupted[offset] = ord("X")
        self.apk.write_bytes(corrupted)
        self.apk_data = bytes(corrupted)
        self.write_report()
        factory, instances = self.fake_factory()
        code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assert_blocked_without_smtp(code, stdout, stderr, instances, required="ZIP/CRC")

    def test_duplicate_apk_and_wrong_repository_block_delivery(self):
        other = self.out / "moss-other-arm64-v8a.apk"
        other.write_bytes(self.apk_data)
        factory, instances = self.fake_factory()
        code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assert_blocked_without_smtp(code, stdout, stderr, instances, required="exactly one")
        other.unlink()
        environ = self.env()
        environ["GITHUB_REPOSITORY"] = "quant-maker/qingyu-ime"
        factory, instances = self.fake_factory()
        code, stdout, stderr, _ = self.run_main(environ=environ, factory=factory)
        self.assert_blocked_without_smtp(code, stdout, stderr, instances, required="quant-maker/moss")

    def test_size_cap_fails_before_authentication(self):
        factory, instances = self.fake_factory()
        with mock.patch.object(mailer, "MAX_APK_BYTES", len(self.apk_data) - 1):
            code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assert_blocked_without_smtp(code, stdout, stderr, instances, required=str(len(self.apk_data)))
        self.assertIn("email limit", stderr)

    def test_malformed_recipients_never_leak_or_connect(self):
        malformed = (
            "owner@example.test, other@example.test",
            "Owner <owner@example.test>",
            "owner@example.test\r\nBcc: other@example.test",
            "owner@example.test\x00",
            "not-an-address",
        )
        for value in malformed:
            with self.subTest(value=repr(value)):
                factory, instances = self.fake_factory()
                environ = self.env()
                environ["MAIL_TO"] = value
                code, stdout, stderr, _ = self.run_main(environ=environ, factory=factory)
                self.assert_blocked_without_smtp(
                    code, stdout, stderr, instances, required="MAIL_TO")
                self.assertNotIn("other@example.test", stdout + stderr)
                self.assertNotIn("Bcc", stdout + stderr)

    def test_malformed_sender_never_leaks_or_connects(self):
        factory, instances = self.fake_factory()
        environ = self.env()
        environ["SMTP_USER"] = "Builder <test@example.test>"
        code, stdout, stderr, _ = self.run_main(environ=environ, factory=factory)
        self.assert_blocked_without_smtp(code, stdout, stderr, instances, required="SMTP_USER")

    def test_tls_and_auth_failures_are_visible_and_sanitized(self):
        failures = (
            ("starttls", ssl.SSLError(1, "synthetic " + SMTP_PASS), "TLS", False),
            ("login", smtplib.SMTPAuthenticationError(535, b"synthetic " + SMTP_PASS.encode("ascii")),
             "authentication failed", False),
            ("send_message", smtplib.SMTPDataError(552, b"synthetic size failure"),
             "SMTPDataError", True),
        )
        for event, exception, text, entered_send in failures:
            with self.subTest(event=event):
                factory, instances = self.fake_factory(fail_on=event, exception=exception)
                code, stdout, stderr, _ = self.run_main(factory=factory)
                self.assertEqual(1, code)
                self.assertEqual("", stdout)
                self.assertIn(text, stderr)
                self.assertIn("mail not sent", stderr)
                self.assertEqual(1, len(instances))
                smtp = instances[0]
                self.assertEqual("quit", smtp.events[-1])
                self.assertEqual(entered_send, "send_message" in smtp.events)
                self.assert_no_credentials_in_output(stdout + stderr)

    def test_partial_refusal_is_not_success(self):
        factory, instances = self.fake_factory(refused=True)
        code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assertEqual(1, code)
        self.assertEqual("", stdout)
        self.assertIn("configured recipient", stderr)
        self.assert_no_credentials_in_output(stdout + stderr)

    def test_quit_failure_cannot_rewrite_submission_result(self):
        factory, instances = self.fake_factory(quit_error=True)
        code, stdout, stderr, _ = self.run_main(factory=factory)
        self.assertEqual(0, code, stderr)
        self.assertIn("email submitted", stdout)
        self.assertEqual(["quit", "close"], instances[0].events[-2:])
        self.assert_no_credentials_in_output(stdout + stderr)

    def test_workflow_guard_order_secret_bindings_and_always_upload(self):
        workflow_path = Path(__file__).resolve().parents[1] / ".github" / "workflows" / "build.yml"
        workflow = workflow_path.read_text(encoding="utf-8")
        verify = workflow.index("- name: Verify the actual trial APK")
        email = workflow.index("- name: Email verified trial APK")
        upload = workflow.index("- uses: actions/upload-artifact@v4", email)
        self.assertLess(verify, email)
        self.assertLess(email, upload)
        block = workflow[email:upload]
        self.assertIn("if: github.event_name == 'workflow_dispatch'", block)
        for name in mailer.SECRET_NAMES:
            self.assertIn("%s: ${{ secrets.%s }}" % (name, name), block)
        # The repository constraint lives in comments immediately above the step.
        comment_block = workflow[verify:email]
        self.assertIn("quant-maker/moss", comment_block)
        self.assertIn("quant-maker/qingyu-ime", comment_block)
        self.assertNotIn("continue-on-error", block)
        upload_block = workflow[upload:workflow.index("  macos:", upload)]
        self.assertIn("if: always()", upload_block)


if __name__ == "__main__":
    unittest.main()
