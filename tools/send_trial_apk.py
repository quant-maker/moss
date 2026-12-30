"""Email the exact CI-audited trial APK over authenticated, encrypted SMTP.

Only SMTP_USER, SMTP_PASS and MAIL_TO provide delivery configuration. The
remaining environment inputs are GitHub's non-secret run metadata. This module
has no side effects on import and tests supply a fake SMTP factory locally.
"""

import argparse
from email.message import EmailMessage
from email.utils import formataddr, getaddresses, parseaddr
import hashlib
import io
import json
import os
from pathlib import Path
import re
import smtplib
import ssl
import sys
import zipfile


EXPECTED_REPOSITORY = "quant-maker/moss"
AUDIT_SCHEMA = "moss.android_trial.audit.v1"
SMTP_HOST = "smtp.163.com"
SMTP_PORT = 587
SMTP_TIMEOUT = 30
MAX_APK_BYTES = 50_000_000
MAX_BODY_BYTES = 4 * 1024 * 1024
SECRET_NAMES = ("SMTP_USER", "SMTP_PASS", "MAIL_TO")


class TrialMailError(Exception):
    """A delivery failure whose text is safe to show in public CI logs."""


def _one_address(raw, secret_name):
    """Accept one bare ASCII addr-spec, never a display name or list."""
    if any(character in raw for character in ("\r", "\n", "\x00")):
        raise TrialMailError(
            "%s must contain exactly one valid email address; mail not sent" % secret_name)
    value = raw.strip()
    parsed = getaddresses([value])
    display_name, address = parseaddr(value)
    # The regex intentionally supports ordinary mailbox addr-specs only. It
    # excludes comments, source routes, groups and other ambiguous RFC forms.
    address_pattern = re.compile(
        r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@"
        r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
        r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$")
    if (len(parsed) != 1 or parsed[0] != ("", value) or display_name
            or address != value or address_pattern.fullmatch(value) is None):
        raise TrialMailError(
            "%s must contain exactly one valid bare email address; mail not sent" % secret_name)
    return value


def _configuration(environ):
    missing = [name for name in SECRET_NAMES
               if not isinstance(environ.get(name), str) or not environ[name].strip()]
    if missing:
        raise TrialMailError(
            "missing/empty repository Actions secrets on quant-maker/moss: %s; "
            "mail not sent" % ", ".join(missing))
    user = _one_address(environ["SMTP_USER"], "SMTP_USER")
    recipient = _one_address(environ["MAIL_TO"], "MAIL_TO")
    password = environ["SMTP_PASS"]
    if any(character in password for character in ("\r", "\n", "\x00")):
        raise TrialMailError("SMTP_PASS contains invalid control characters; mail not sent")
    return user, password, recipient


def _select_apk(out_dir):
    try:
        candidates = sorted(path for path in out_dir.iterdir()
                            if path.name.startswith("moss-")
                            and path.name.endswith("-arm64-v8a.apk"))
    except OSError:
        raise TrialMailError("APK output directory is unavailable; mail not sent")
    if len(candidates) != 1:
        raise TrialMailError(
            "expected exactly one out/moss-*-arm64-v8a.apk, found %d; mail not sent"
            % len(candidates))
    apk = candidates[0]
    if apk.is_symlink() or not apk.is_file():
        raise TrialMailError("selected trial APK is not one regular file; mail not sent")
    return apk


def _validated_source_sha(value):
    if not isinstance(value, str) or re.fullmatch(r"[0-9a-fA-F]{40}", value) is None:
        raise TrialMailError("a full 40-hex source commit is required; mail not sent")
    return value.lower()


def _load_report(report_path, source_sha, run_id):
    try:
        with report_path.open("r", encoding="utf-8") as handle:
            report = json.load(handle)
    except (OSError, ValueError):
        raise TrialMailError("missing or unreadable trial audit report; mail not sent")
    if not isinstance(report, dict) or report.get("schema") != AUDIT_SCHEMA:
        raise TrialMailError("trial audit schema is missing or unsupported; mail not sent")
    if report.get("ok") is not True:
        raise TrialMailError("trial audit did not pass; mail not sent")
    if report.get("signature_verified") is not True:
        raise TrialMailError("APK signature is not verified by the trial audit; mail not sent")
    if "version_verified" in report and report.get("version_verified") is not True:
        raise TrialMailError("APK version is not verified by the trial audit; mail not sent")
    report_revision = report.get("source_revision")
    if (not isinstance(report_revision, str)
            or report_revision.lower() != source_sha):
        raise TrialMailError("trial audit source revision mismatch; mail not sent")
    github_sha = report.get("github_sha")
    if github_sha and (not isinstance(github_sha, str) or github_sha.lower() != source_sha):
        raise TrialMailError("trial audit GitHub commit mismatch; mail not sent")
    if not isinstance(report.get("run_id"), str) or report.get("run_id") != run_id:
        raise TrialMailError("trial audit CI run mismatch; mail not sent")
    version_name = report.get("expected_version_name")
    version_code = report.get("expected_version_code")
    if (not isinstance(version_name, str)
            or re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version_name) is None
            or not isinstance(version_code, int) or isinstance(version_code, bool)
            or not 0 < version_code <= 2100000000):
        raise TrialMailError("trial audit has no valid expected app version; mail not sent")
    return report


def _read_verified_apk(apk, report):
    try:
        declared_size = apk.stat().st_size
    except OSError:
        raise TrialMailError("cannot stat selected trial APK; mail not sent")
    if declared_size > MAX_APK_BYTES:
        raise TrialMailError(
            "trial APK is %d bytes, above the %d-byte email limit; mail not sent"
            % (declared_size, MAX_APK_BYTES))
    try:
        data = apk.read_bytes()
    except OSError:
        raise TrialMailError("cannot read selected trial APK; mail not sent")
    actual_size = len(data)
    if actual_size != declared_size:
        raise TrialMailError("trial APK changed while being read; mail not sent")
    if actual_size > MAX_APK_BYTES:
        raise TrialMailError(
            "trial APK is %d bytes, above the %d-byte email limit; mail not sent"
            % (actual_size, MAX_APK_BYTES))
    actual_sha = hashlib.sha256(data).hexdigest()
    reported_bytes = report.get("apk_bytes")
    if (not isinstance(reported_bytes, int) or isinstance(reported_bytes, bool)
            or reported_bytes != actual_size):
        raise TrialMailError("trial audit APK byte count mismatch; mail not sent")
    if (not isinstance(report.get("apk_sha256"), str)
            or report.get("apk_sha256").lower() != actual_sha):
        raise TrialMailError("trial audit APK SHA-256 mismatch; mail not sent")
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            if archive.testzip() is not None or "AndroidManifest.xml" not in archive.namelist():
                raise TrialMailError("selected trial APK failed ZIP/CRC checks; mail not sent")
    except TrialMailError:
        raise
    except (OSError, RuntimeError, ValueError, zipfile.BadZipFile, zipfile.LargeZipFile):
        raise TrialMailError("selected trial APK failed ZIP/CRC checks; mail not sent")
    return data, actual_sha


def _message(user, recipient, apk_name, apk_data, version, source_sha, run_url, actual_sha):
    body = (
        "Moss verified trial APK\n"
        "Version: %s\n"
        "Commit: %s\n"
        "CI run: %s\n"
        "APK bytes: %d\n"
        "APK SHA-256: %s\n"
        "Before installing, check the attached APK SHA-256 against the value above.\n"
        % (version, source_sha, run_url, len(apk_data), actual_sha))
    if len(body.encode("utf-8")) > MAX_BODY_BYTES:
        raise TrialMailError("trial email body exceeds 4 MiB; mail not sent")
    message = EmailMessage()
    message["Subject"] = "Moss %s verified trial APK" % version
    message["From"] = formataddr(("Moss Trial Builder", user))
    message["To"] = recipient
    message.set_content(body, subtype="plain", charset="utf-8")
    message.add_attachment(
        apk_data,
        maintype="application",
        subtype="vnd.android.package-archive",
        filename=apk_name,
    )
    return message


def _smtp_code(exception):
    code = getattr(exception, "smtp_code", None)
    return str(code) if isinstance(code, int) and not isinstance(code, bool) else "unknown"


def _deliver(message, user, password, smtp_factory=None):
    """Submit once, with STARTTLS before login and sanitized public errors."""
    factory = smtplib.SMTP if smtp_factory is None else smtp_factory
    smtp = None
    try:
        smtp = factory(SMTP_HOST, SMTP_PORT, timeout=SMTP_TIMEOUT)
        smtp.ehlo()
        smtp.starttls(context=ssl.create_default_context())
        smtp.ehlo()
        smtp.login(user, password)
        refused = smtp.send_message(message)
        if refused:
            raise TrialMailError("SMTP did not accept the configured recipient; mail not sent")
    except TrialMailError:
        raise
    except smtplib.SMTPAuthenticationError as exception:
        raise TrialMailError(
            "SMTP authentication failed (code %s); verify the 163 app authorization; "
            "mail not sent" % _smtp_code(exception)) from None
    except smtplib.SMTPRecipientsRefused:
        raise TrialMailError("SMTP refused the configured recipient; mail not sent") from None
    except ssl.SSLError as exception:
        raise TrialMailError(
            "SMTP TLS failed (%s); mail not sent" % type(exception).__name__) from None
    except smtplib.SMTPException as exception:
        raise TrialMailError(
            "SMTP submission failed (%s, code %s); mail not sent"
            % (type(exception).__name__, _smtp_code(exception))) from None
    except OSError as exception:
        raise TrialMailError(
            "SMTP network/TLS failed (%s); mail not sent" % type(exception).__name__) from None
    except Exception as exception:
        # Some SMTP/message implementations raise non-smtplib exceptions. Never
        # interpolate their text: it can contain a server response or credential.
        raise TrialMailError(
            "SMTP submission failed (%s); mail not sent" % type(exception).__name__) from None
    finally:
        if smtp is not None:
            try:
                smtp.quit()
            except Exception:
                try:
                    smtp.close()
                except Exception:
                    pass


def main(argv=None, environ=None, smtp_factory=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", type=Path, default=Path("out"))
    parser.add_argument("--report", type=Path)
    parser.add_argument("--source-sha")
    args = parser.parse_args(argv)
    environ = os.environ if environ is None else environ
    report_path = args.report if args.report is not None else args.out_dir / "trial-audit.json"
    try:
        source_sha = _validated_source_sha(args.source_sha or environ.get("GITHUB_SHA"))
        run_id = environ.get("GITHUB_RUN_ID", "")
        if re.fullmatch(r"[0-9]{1,20}", run_id) is None:
            raise TrialMailError("a valid GITHUB_RUN_ID is required; mail not sent")
        repository = environ.get("GITHUB_REPOSITORY", "")
        if repository != EXPECTED_REPOSITORY:
            raise TrialMailError(
                "trial email is enabled only for quant-maker/moss; mail not sent")
        apk = _select_apk(args.out_dir)
        report = _load_report(report_path, source_sha, run_id)
        apk_data, actual_sha = _read_verified_apk(apk, report)
        # All physical artifact and audit gates precede credential use.
        user, password, recipient = _configuration(environ)
        version = "%s+%d" % (report["expected_version_name"], report["expected_version_code"])
        run_url = "https://github.com/%s/actions/runs/%s" % (repository, run_id)
        message = _message(
            user, recipient, apk.name, apk_data, version, source_sha, run_url, actual_sha)
        _deliver(message, user, password, smtp_factory=smtp_factory)
    except TrialMailError as exception:
        print("Trial APK email not sent: %s" % exception, file=sys.stderr)
        return 1
    print(
        "Verified APK email submitted for configured MAIL_TO recipient; "
        "version=%s, bytes=%d, sha256=%s" % (version, len(apk_data), actual_sha))
    return 0


if __name__ == "__main__":
    sys.exit(main())
