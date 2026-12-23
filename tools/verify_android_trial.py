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
            for name in ("PluginBootstrap", "LocalMnnBridge", "SoulContextBridge"):
                needle = ("Lapp/moss/moss/" + name + ";").encode("ascii")
                if needle not in dex:
                    raise AssertionError("Missing native bridge: " + name)
            native = archive.read("lib/arm64-v8a/libmoss_llm_jni.so")
            for symbol in ("Java_app_moss_moss_LocalMnnBridge_generate",
                           "Java_app_moss_moss_LocalMnnBridge_libraryStatus"):
                if symbol.encode("ascii") not in native:
                    raise AssertionError("Missing JNI export: " + symbol)
            app = archive.read("lib/arm64-v8a/libapp.so")
            for value in (expected_name, "本机主聊天", "准备本机模型",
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
        badge = execute([str(build_tools.joinpath("aapt")), "dump", "badging", str(args.apk)])
        if f"package: name='app.moss.moss' versionCode='{expected_code}' versionName='{expected_name}'" not in badge:
            raise AssertionError("Unexpected package/version: " + badge[:1000])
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
