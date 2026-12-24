"""Inspect the actual Android trial APK in CI, without installing it."""
from __future__ import print_function

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import zipfile

PLUGINS = (
    "xyz/luan/audioplayers/AudioplayersPlugin",
    "com/masicai/flutteronnxruntime/FlutterOnnxruntimePlugin",
    "io/flutter/plugins/flutter_plugin_android_lifecycle/FlutterAndroidLifecyclePlugin",
    "com/eyedeadevelopment/fluttertts/FlutterTtsPlugin",
    "studio/midoridesign/gal/GalPlugin",
    "io/flutter/plugins/imagepicker/ImagePickerPlugin",
    "io/flutter/plugins/pathprovider/PathProviderPlugin",
    "com/llfbandit/record/RecordPlugin",
    "io/flutter/plugins/sharedpreferences/SharedPreferencesPlugin",
    "com/csdcorp/speech_to_text/SpeechToTextPlugin",
    "eu/simonbinder/sqlite3_flutter_libs/Sqlite3FlutterLibsPlugin",
    "io/flutter/plugins/videoplayer/VideoPlayerPlugin",
    "io/flutter/plugins/webviewflutter/WebViewFlutterPlugin",
)
MNN = (
    "libMNN.so", "libMNNAudio.so", "libc++_shared.so", "libMNN_CL.so",
    "libmnncore.so", "libMNNOpenCV.so", "libMNN_Vulkan.so", "libllm.so",
    "libMNN_Express.so",
)


def execute(args):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode:
        raise RuntimeError("Command failed: %s\n%s" % (" ".join(args), result.stdout))
    return result.stdout


def split_xmltree_line(line):
    """Return indentation, node kind, token and body for one AAPT E:/A: line."""
    match = re.match(r"^(\s*)([EA]):\s*(.*)$", line)
    if match is None:
        return None
    indent, kind, body = match.groups()
    token = body.split("(", 1)[0].strip() if kind == "A" else body.split(None, 1)[0]
    return len(indent), kind, token, body


def xmltree_rows(output):
    return [row for row in (split_xmltree_line(line) for line in output.splitlines())
            if row is not None]


def local_xml_name(token):
    # AAPT may print either android:name or the expanded namespace plus :name.
    return token.rsplit(":", 1)[-1]


def xmltree_elements(rows, element_name):
    """Slice each matching E: element, retaining only its indented own section."""
    sections = []
    index = 0
    while index < len(rows):
        row = rows[index]
        if row[1] != "E" or local_xml_name(row[2]) != element_name:
            index += 1
            continue
        owner_indent = row[0]
        end = index + 1
        while end < len(rows):
            if rows[end][1] == "E" and rows[end][0] <= owner_indent:
                break
            end += 1
        sections.append(rows[index:end])
        index = end
    return sections


def aapt_attribute(section, attribute_name):
    """Read only the element's own attributes, never those of child components."""
    for row in section[1:]:
        if row[1] == "E":
            break
        if row[1] == "A" and local_xml_name(row[2]) == attribute_name:
            return row[3]
    return None


def aapt_string_attribute(section, attribute_name):
    body = aapt_attribute(section, attribute_name)
    if body is None:
        return None
    match = re.search(r'="((?:\\.|[^"\\])*)"', body)
    return match.group(1) if match is not None else None


def aapt_boolean_attribute(section, attribute_name):
    body = aapt_attribute(section, attribute_name)
    if body is None:
        return None
    raw = re.search(r'\(Raw:\s*"(true|false)"\)', body)
    if raw is not None:
        return raw.group(1) == "true"
    typed = re.search(r"\(type\s+0x12\)(0x[0-9a-fA-F]+|[01])", body)
    if typed is None:
        return None
    value = typed.group(1)
    return bool(int(value, 16) if value.startswith("0x") else int(value))


def binary_xml_has_string(raw, value):
    """Compiled Android XML string pools may legitimately use UTF-8 or UTF-16LE."""
    return value.encode("utf-8") in raw or value.encode("utf-16-le") in raw


def verify_video_manifest(manifest_tree):
    provider_name = "androidx.core.content.FileProvider"
    expected_authority = "app.moss.moss.moss_downloads"
    rows = xmltree_rows(manifest_tree)
    providers = [section for section in xmltree_elements(rows, "provider")
                 if aapt_string_attribute(section, "name") == provider_name]
    if len(providers) != 1:
        raise AssertionError("Missing/unsafe video FileProvider: expected one matching provider section")
    provider = providers[0]
    if aapt_string_attribute(provider, "authorities") != expected_authority:
        raise AssertionError("Missing/unsafe video FileProvider: wrong moss_downloads authority")
    if aapt_boolean_attribute(provider, "exported") is not False:
        raise AssertionError("Missing/unsafe video FileProvider: exported must be false in its own section")
    if aapt_boolean_attribute(provider, "grantUriPermissions") is not True:
        raise AssertionError("Missing/unsafe video FileProvider: grantUriPermissions must be true")
    metadata = [section for section in xmltree_elements(provider, "meta-data")
                if aapt_string_attribute(section, "name") == "android.support.FILE_PROVIDER_PATHS"]
    if len(metadata) != 1:
        raise AssertionError("Missing/unsafe video FileProvider: missing scoped paths metadata")
    resource = aapt_attribute(metadata[0], "resource") or ""
    if "@xml/moss_download_paths" not in resource:
        raise AssertionError("Missing/unsafe video FileProvider: wrong paths resource reference")

    activities = [section for section in xmltree_elements(rows, "activity")
                  if (aapt_string_attribute(section, "name") or "").endswith("MainActivity")]
    share_filters = []
    for activity in activities:
        for intent_filter in xmltree_elements(activity, "intent-filter"):
            actions = [aapt_string_attribute(child, "name")
                       for child in xmltree_elements(intent_filter, "action")]
            mimes = [aapt_string_attribute(child, "mimeType")
                     for child in xmltree_elements(intent_filter, "data")]
            if "android.intent.action.SEND" in actions and "video/*" in mimes:
                share_filters.append(intent_filter)
    if not share_filters:
        raise AssertionError("Missing video ACTION_SEND/video/* intent filter on MainActivity")


def verify_video_paths(paths_tree, paths_binary):
    entry = "res/xml/moss_download_paths.xml"
    for value in ("files-path", "moss/videos/"):
        if not binary_xml_has_string(paths_binary, value):
            raise AssertionError("Missing/unsafe video paths: %s lacks binary string %s" % (entry, value))
    rows = xmltree_rows(paths_tree)
    elements = [local_xml_name(row[2]) for row in rows if row[1] == "E"]
    if any(name not in ("paths", "files-path") for name in elements):
        raise AssertionError("Missing/unsafe video paths: unexpected broader path element")
    sections = xmltree_elements(rows, "files-path")
    if len(sections) != 1 or elements.count("paths") != 1:
        raise AssertionError("Missing/unsafe video paths: expected exactly one files-path")
    files_path = sections[0]
    if aapt_string_attribute(files_path, "path") != "moss/videos/":
        raise AssertionError("Missing/unsafe video paths: only app-private moss/videos/ is allowed")
    if aapt_string_attribute(files_path, "name") != "moss_download_videos":
        raise AssertionError("Missing/unsafe video paths: unexpected files-path name")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("apk", type=Path)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    data = args.apk.read_bytes()
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk:
        raise RuntimeError("ANDROID_HOME is not configured")
    build_tools = Path(sdk).joinpath("build-tools", "35.0.0")
    pubspec = Path(__file__).resolve().parent.parent.joinpath("pubspec.yaml")
    match = re.search(
        r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$",
        pubspec.read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    if match is None:
        raise RuntimeError("Invalid app version in pubspec.yaml")
    expected_name, expected_code = match.group(1), match.group(2)
    result = {
        "schema": "moss.android_trial.audit.v1",
        "apk_sha256": hashlib.sha256(data).hexdigest(),
        "apk_bytes": len(data),
        "expected_version_name": expected_name,
        "expected_version_code": int(expected_code),
        "github_sha": os.environ.get("GITHUB_SHA", ""),
        "run_id": os.environ.get("GITHUB_RUN_ID", ""),
        "source_revision": os.environ.get("MOSS_SOURCE_REVISION", ""),
    }
    try:
        with zipfile.ZipFile(args.apk) as archive:
            if archive.testzip() is not None:
                raise AssertionError("APK ZIP CRC failed")
            names = archive.namelist()
            result["license_candidates"] = [
                n for n in names
                if "licen" in n.lower() or "notice" in n.lower() or "/vendor/mnn/" in n.lower()
            ]
            libs = [n for n in names if n.startswith("lib/") and n.endswith(".so")]
            abis = sorted({n.split("/")[1] for n in libs})
            if abis != ["arm64-v8a"]:
                raise AssertionError("Unexpected ABIs: %r" % abis)
            packaged = [n for n in libs if n.startswith("lib/arm64-v8a/libMNN")
                        or n.startswith("lib/arm64-v8a/libmnncore")
                        or n.startswith("lib/arm64-v8a/libllm")
                        or n.startswith("lib/arm64-v8a/libc++_shared")]
            for name in MNN:
                entry = "lib/arm64-v8a/" + name
                if entry not in names:
                    raise AssertionError("Missing MNN library: " + name)
                raw = archive.read(entry)
                if raw[:8] != b"\x7fELF\x02\x01\x01\x00" or struct.unpack_from("<H", raw, 18)[0] != 183:
                    raise AssertionError("Not little-endian 64-bit AArch64 ELF: " + name)
                if archive.getinfo(entry).compress_type != zipfile.ZIP_DEFLATED:
                    raise AssertionError("JNI library must be deflated: " + name)
            if "lib/arm64-v8a/libmoss_llm_jni.so" not in names:
                raise AssertionError("Missing MNN JNI bridge")
            if "lib/arm64-v8a/libapp.so" not in names:
                raise AssertionError("Missing Flutter application library")
            dex = b"".join(archive.read(n) for n in names if re.fullmatch(r"classes\d*\.dex", n))
            result["plugin_classes"] = {}
            for name in PLUGINS:
                found = dex.find(("L" + name + ";").encode("ascii")) >= 0
                if not found:
                    raise AssertionError("Missing plugin: " + name)
                result["plugin_classes"][name] = True
            for name in ("PluginBootstrap", "LocalMnnBridge", "SoulContextBridge", "VideoDownloadBridge"):
                needle = ("Lapp/moss/moss/" + name + ";").encode("ascii")
                if needle not in dex:
                    raise AssertionError("Missing native bridge: " + name)
            for value in ("moss/video_downloads", "openUrl", "saveGallery", "importUri"):
                if value.encode("utf-8") not in dex:
                    raise AssertionError("Missing compiled video channel/method string: " + value)
            # These are package-structure facts, not evidence that a public site yielded a video.
            result["video_download_bridge_present"] = True
            native = archive.read("lib/arm64-v8a/libmoss_llm_jni.so")
            for symbol in ("Java_app_moss_moss_LocalMnnBridge_generate",
                           "Java_app_moss_moss_LocalMnnBridge_libraryStatus"):
                if symbol.encode("ascii") not in native:
                    raise AssertionError("Missing JNI export: " + symbol)
            app = archive.read("lib/arm64-v8a/libapp.so")
            for value in (expected_name, "本机主聊天", "准备本机模型", "下载视频",
                          "用当前草稿继续修改", "只使用当前可见文字片段，不是完整 SOUL 历史。"):
                if value.encode("utf-16-le") not in app:
                    raise AssertionError("Missing current version/UI text: " + value)
            license_entry = "assets/flutter_assets/assets/vendor/mnn/LICENSE.txt"
            if license_entry not in names:
                raise AssertionError("Missing packaged MNN license")
            source_license = Path(__file__).resolve().parent.parent.joinpath(
                "assets", "vendor", "mnn", "LICENSE.txt").read_bytes()
            if archive.read(license_entry) != source_license:
                raise AssertionError("Packaged MNN license differs from the prepared original")
            result["mnn_license_sha256"] = hashlib.sha256(source_license).hexdigest()
            result["mnn_license_exact_bytes_verified"] = True
            weights = [n for n in names if n.lower().endswith((".gguf", ".mnn.weight"))]
            if weights:
                raise AssertionError("Bundled chat weights were not expected: %r" % weights)
            result["abis"] = abis
            result["mnn_libraries"] = [
                {"name": n, "bytes": archive.getinfo("lib/arm64-v8a/" + n).file_size,
                 "sha256": hashlib.sha256(archive.read("lib/arm64-v8a/" + n)).hexdigest(),
                 "compression": "deflated"}
                for n in MNN
            ]
            result["native_bridges_present"] = True
            result["current_ui_strings_present"] = True
            result["mnn_license_present"] = True
            result["bundled_chat_weights"] = weights
            paths_entry = "res/xml/moss_download_paths.xml"
            if paths_entry not in names:
                raise AssertionError("Missing/unsafe video paths: APK lacks " + paths_entry)
            paths_binary = archive.read(paths_entry)
        badge = execute([str(build_tools.joinpath("aapt")), "dump", "badging", str(args.apk)])
        if f"package: name='app.moss.moss' versionCode='{expected_code}' versionName='{expected_name}'" not in badge:
            raise AssertionError("Unexpected package/version: " + badge[:1000])
        aapt = str(build_tools.joinpath("aapt"))
        # An ACTION_SEND receiver is only a pending-input entry, never proof of an autonomous send.
        manifest_tree = execute([aapt, "dump", "xmltree", str(args.apk), "AndroidManifest.xml"])
        verify_video_manifest(manifest_tree)
        result["video_share_file_provider_present"] = True
        paths_tree = execute([
            aapt, "dump", "xmltree", str(args.apk), "res/xml/moss_download_paths.xml",
        ])
        verify_video_paths(paths_tree, paths_binary)
        result["video_share_files_paths_scoped"] = True
        signature = execute([str(build_tools.joinpath("apksigner")), "verify", "--verbose", "--print-certs", str(args.apk)])
        if ": true" not in signature:
            raise AssertionError("APK signature verification failed")
        result["version_verified"] = True
        result["signature_verified"] = True
        result["ok"] = True
    except Exception as exc:
        result["ok"] = False
        result["error"] = "%s: %s" % (type(exc).__name__, exc)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(result, ensure_ascii=False, indent=2))
    if not result["ok"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
