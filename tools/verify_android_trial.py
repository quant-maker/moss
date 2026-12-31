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
MNN_DEDICATED = {
    "libMNN.so", "libMNNAudio.so", "libMNN_CL.so", "libmnncore.so",
    "libMNNOpenCV.so", "libMNN_Vulkan.so", "libllm.so", "libMNN_Express.so",
}
# libc++_shared.so is deliberately not a negative signal: sherpa/onnxruntime
# and other third-party native dependencies can legitimately package it.
MNN_DEPENDENCY_STRINGS = (b"libMNN.so", b"libmoss_llm_jni.so", b"libllm.so")


def execute(args):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode:
        raise RuntimeError("Command failed: %s\n%s" % (" ".join(args), result.stdout))
    return result.stdout


def split_xmltree_line(line):
    """Return indentation, node kind, token and body for one AAPT E:/A: line."""
    match = re.match(r"^(\s*)([EAC]):\s*(.*)$", line)
    if match is None:
        return None
    indent, kind, body = match.groups()
    if kind == "A":
        # Literal attributes can be `path="..."`, with no namespace/ID prefix.
        token = re.split(r"[\s(=]", body, maxsplit=1)[0]
    else:
        token = body.split(None, 1)[0]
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


def resource_table_string(data, string_index):
    """Read one string from resources.arsc's initial global ResStringPool.

    This intentionally does not interpret later package/type chunks. It follows
    only the documented table header, string-pool header/index and string bytes.
    """
    if len(data) < 12:
        raise AssertionError("resources.arsc is shorter than ResTable_header")
    table_type, table_header_size, total_size, _ = struct.unpack_from("<HHII", data, 0)
    if table_type != 0x0002 or table_header_size < 12 or total_size != len(data):
        raise AssertionError("invalid ResTable_header type/header/total size")
    pool = table_header_size
    if pool + 28 > total_size:
        raise AssertionError("resources.arsc has no complete global ResStringPool_header")
    (pool_type, header_size, chunk_size, string_count, style_count, flags,
     strings_start, styles_start) = struct.unpack_from("<HHIIIIII", data, pool)
    pool_end = pool + chunk_size
    if pool_type != 0x0001 or header_size < 28 or chunk_size < header_size or pool_end > total_size:
        raise AssertionError("invalid global ResStringPool type/header/chunk bounds")
    indices_end = pool + header_size + 4 * (string_count + style_count)
    strings_base = pool + strings_start
    if indices_end > pool_end or strings_base < indices_end or strings_base > pool_end:
        raise AssertionError("invalid global string offsets/stringsStart bounds")
    if style_count and not styles_start:
        raise AssertionError("nonzero styleCount without stylesStart")
    if styles_start and not strings_base <= pool + styles_start <= pool_end:
        raise AssertionError("invalid global stylesStart bounds")
    if not isinstance(string_index, int) or not 0 <= string_index < string_count:
        raise AssertionError("unresolved resource string index %r outside stringCount=%d" %
                             (string_index, string_count))
    relative = struct.unpack_from("<I", data, pool + header_size + string_index * 4)[0]
    cursor = strings_base + relative
    if cursor >= pool_end:
        raise AssertionError("resource string offset %d exceeds chunk" % relative)

    def length8(position):
        if position >= pool_end:
            raise AssertionError("truncated UTF-8 string length")
        first = data[position]
        position += 1
        if first & 0x80 == 0:
            return first, position
        if position >= pool_end:
            raise AssertionError("truncated extended UTF-8 string length")
        return ((first & 0x7f) << 8) | data[position], position + 1

    if flags & 0x100:
        _, cursor = length8(cursor)  # UTF-16 code-unit count precedes the UTF-8 byte count.
        byte_count, cursor = length8(cursor)
        end = cursor + byte_count
        if end >= pool_end or data[end] != 0:
            raise AssertionError("invalid UTF-8 string bounds or terminator")
        try:
            return data[cursor:end].decode("utf-8")
        except UnicodeDecodeError as exc:
            raise AssertionError("invalid UTF-8 resource string") from exc

    if cursor + 2 > pool_end:
        raise AssertionError("truncated UTF-16 string length")
    first = struct.unpack_from("<H", data, cursor)[0]
    cursor += 2
    if first & 0x8000:
        if cursor + 2 > pool_end:
            raise AssertionError("truncated extended UTF-16 string length")
        second = struct.unpack_from("<H", data, cursor)[0]
        cursor += 2
        code_units = ((first & 0x7fff) << 16) | second
    else:
        code_units = first
    end = cursor + code_units * 2
    if end + 2 > pool_end or data[end:end + 2] != b"\x00\x00":
        raise AssertionError("invalid UTF-16 string bounds or terminator")
    try:
        return data[cursor:end].decode("utf-16-le")
    except UnicodeDecodeError as exc:
        raise AssertionError("invalid UTF-16 resource string") from exc


def parse_named_xml_resources(resources_dump, resource_name):
    """Parse qualified/bare XML resource IDs and config string-data indices."""
    header = re.compile(
        r"^\s*(?:spec\s+)?resource\s+(?P<id>0x[0-9a-fA-F]+)\s+"
        r"(?:(?P<package>[A-Za-z_][A-Za-z0-9_.]*):)?xml/(?P<name>[A-Za-z0-9_]+)\b"
    )
    records = {}
    current = None
    for line in resources_dump.splitlines():
        match = header.match(line)
        if match is not None:
            current = None
            if match.group("name") == resource_name:
                key = (int(match.group("id"), 16), match.group("package"))
                current = records.setdefault(key, {
                    "id": match.group("id"),
                    "package": match.group("package"),
                    "paths": set(),
                    "data_indices": set(),
                })
                current["paths"].update(re.findall(r"res/[A-Za-z0-9_./-]+\.xml", line[match.end():]))
                value = re.search(r"\bt=0x03\s+d=(0x[0-9a-fA-F]+|[0-9]+)\b", line[match.end():])
                if value is not None:
                    current["data_indices"].add(int(value.group(1), 0))
            continue
        if re.match(r"^\s*(?:spec\s+)?resource\s+0x", line):
            current = None
        if current is not None:
            current["paths"].update(re.findall(r"res/[A-Za-z0-9_./-]+\.xml", line))
            value = re.search(r"\bt=0x03\s+d=(0x[0-9a-fA-F]+|[0-9]+)\b", line)
            if value is not None:
                current["data_indices"].add(int(value.group(1), 0))
    return list(records.values())


def resource_debug_excerpt(resources_dump):
    """Keep CI diagnostics near the named resource instead of dumping every value."""
    lines = resources_dump.splitlines()
    selected = []
    seen = set()
    for index, line in enumerate(lines):
        if "xml/moss_download_paths" not in line:
            continue
        for nearby in range(max(0, index - 2), min(len(lines), index + 9)):
            if nearby not in seen:
                seen.add(nearby)
                selected.append(lines[nearby])
    return ("\n".join(selected) if selected else resources_dump[:12000])[:16000]


def verify_loopback_network_policy(manifest_tree, network_tree, resources_dump,
                                   resource_table_bytes, network_entry):
    """Resolve both symbolic and typed Qingyu resource bindings before checking policy."""
    applications = xmltree_elements(xmltree_rows(manifest_tree), "application")
    if len(applications) != 1:
        raise AssertionError("Expected exactly one application in AndroidManifest")
    app = applications[0]
    if aapt_boolean_attribute(app, "usesCleartextTraffic") is not False:
        raise AssertionError("Global usesCleartextTraffic must be false")
    declaration = aapt_attribute(app, "networkSecurityConfig") or ""
    symbolic = "@xml/network_security_config" in declaration
    typed = re.search(r"@0x([0-9a-fA-F]+)", declaration)
    if not symbolic and typed is None:
        raise AssertionError("Missing scoped network_security_config binding")
    records = parse_named_xml_resources(resources_dump, "network_security_config")
    matching = records
    if typed is not None:
        expected_id = int(typed.group(1), 16)
        matching = [record for record in matching if int(record["id"], 16) == expected_id]
    matching = [record for record in matching
                if record["package"] in (None, "app.moss.moss")]
    if not matching:
        raise AssertionError("network_security_config resource binding failed")
    resolved_paths = set()
    for record in matching:
        resolved_paths.update(record["paths"])
        for data_index in record["data_indices"]:
            resolved_paths.add(resource_table_string(resource_table_bytes, data_index))
    if len(matching) != 1 or resolved_paths != {network_entry}:
        raise AssertionError("network_security_config resource does not resolve to its actual XML")
    rows = xmltree_rows(network_tree)
    base = xmltree_elements(rows, "base-config")
    if len(base) != 1 or aapt_boolean_attribute(base[0], "cleartextTrafficPermitted") is not False:
        raise AssertionError("Network base-config must reject cleartext")
    domains = set()
    for section in xmltree_elements(rows, "domain-config"):
        if aapt_boolean_attribute(section, "cleartextTrafficPermitted") is not True:
            continue
        for domain in xmltree_elements(section, "domain"):
            if aapt_boolean_attribute(domain, "includeSubdomains") is not False:
                raise AssertionError("Qingyu cleartext must not enable subdomains")
            domain_name = (aapt_string_attribute(domain, "value")
                           or aapt_string_attribute(domain, "text"))
            if not domain_name:
                text_nodes = [row[3] for row in domain[1:] if row[1] == "C"]
                if len(text_nodes) == 1:
                    try:
                        domain_name = json.loads(text_nodes[0])
                    except (ValueError, TypeError):
                        pass
            if not domain_name:
                raise AssertionError("Cannot read cleartext domain name from AAPT domain element")
            domains.add(domain_name)
    if domains != {"127.0.0.1", "localhost"}:
        raise AssertionError("Only exact Qingyu loopback domains may allow cleartext: %r" % domains)


def resolve_video_paths_entry(manifest_resource, resources_dump, resource_table_bytes,
                              archive_names, path_candidates):
    """Bind provider metadata to exactly one physical XML, or block the audit.

    Primary proof ties @xml/moss_download_paths and/or its typed @0x... reference
    to the expected package/resource id and maps config t=0x03 d=... through the
    ARSC global string pool. The symbolic-only fallback retains its separate,
    explicit binding description; an unresolved typed id never uses it.
    """
    resource_name = "moss_download_paths"
    named_reference = re.search(r"@xml/" + resource_name + r"\b", manifest_resource) is not None
    typed_references = set(re.findall(r"@0x[0-9a-fA-F]+", manifest_resource))
    if not named_reference and not typed_references:
        raise AssertionError("provider metadata is neither @xml/%s nor a typed reference" % resource_name)
    if len(typed_references) > 1:
        raise AssertionError("provider metadata has multiple resource ids: %r" % sorted(typed_references))
    records = parse_named_xml_resources(resources_dump, resource_name)
    if records:
        matching = records
        if typed_references:
            expected_id = int(next(iter(typed_references))[1:], 16)
            matching = [record for record in records if int(record["id"], 16) == expected_id]
            if not matching:
                raise AssertionError("typed id is not the parsed @xml/%s resource" % resource_name)
        wrong_packages = sorted({record["package"] for record in matching
                                 if record["package"] not in (None, "app.moss.moss")})
        if wrong_packages:
            raise AssertionError("wrong qualified XML resource package: %r" % wrong_packages)
        entries = {path for record in matching for path in record["paths"]}
        data_indices = sorted({index for record in matching for index in record["data_indices"]})
        for data_index in data_indices:
            try:
                value = resource_table_string(resource_table_bytes, data_index)
            except Exception as exc:
                raise AssertionError("unresolved resource string index 0x%x: %s" % (data_index, exc)) from exc
            if not value.startswith("res/") or value.startswith("../") or "/../" in value:
                raise AssertionError("xml resource string index 0x%x is not a safe res/ path" % data_index)
            entries.add(value)
        entries = sorted(entries)
        if len(entries) != 1:
            raise AssertionError("@xml/%s resolves to missing/multiple paths: %r" % (resource_name, entries))
        entry = entries[0]
        if entry not in archive_names:
            raise AssertionError("@xml/%s resolved entry is absent from APK payload: %s" % (resource_name, entry))
        if data_indices:
            binding = ("qualified_package_typed_id_global_string_pool" if typed_references
                       else "qualified_package_symbolic_name_global_string_pool")
        else:
            binding = "resource_table_name_and_typed_id_file_value" if typed_references else "resource_table_symbolic_file_value"
        return entry, binding

    # An unresolved numeric ID cannot be rescued by an arbitrary payload match.
    if typed_references:
        raise AssertionError("cannot resolve manifest typed reference to @xml/%s in resource table" % resource_name)
    if not named_reference:
        raise AssertionError("provider metadata has no symbolic @xml/%s binding" % resource_name)
    source = Path(__file__).resolve().parent.parent.joinpath(
        "android", "app", "src", "main", "res", "xml", "moss_download_paths.xml").read_bytes()
    if not binary_xml_has_string(source, "moss_download_videos") or not binary_xml_has_string(source, "moss/videos/"):
        raise AssertionError("source @xml/moss_download_paths no longer declares the scoped video payload")
    if len(path_candidates) != 1:
        raise AssertionError("fallback needs exactly one scoped XML candidate, got %r" % path_candidates)
    return path_candidates[0], "symbolic_metadata_source_name_and_unique_structure_fallback"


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
    if not resource:
        raise AssertionError("Missing/unsafe video FileProvider: empty paths resource reference")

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
    return resource


def verify_video_paths(paths_tree, paths_binary, entry):
    # AGP may shorten the packaged XML path; verify the real resource content.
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
    parser.add_argument("--expected-version-code", type=int,
                        help="Tagged builds use a timestamp code; trials use pubspec.yaml")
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
    if args.expected_version_code is not None:
        if args.expected_version_code <= 0:
            parser.error("--expected-version-code must be positive")
        expected_code = str(args.expected_version_code)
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
            resource_table_bytes = archive.read("resources.arsc")
            result["license_candidates"] = [
                n for n in names
                if "licen" in n.lower() or "notice" in n.lower() or "/vendor/mnn/" in n.lower()
            ]
            libs = [n for n in names if n.startswith("lib/") and n.endswith(".so")]
            abis = sorted({n.split("/")[1] for n in libs})
            if abis != ["arm64-v8a"]:
                raise AssertionError("Unexpected ABIs: %r" % abis)
            mnn_packaged = sorted(
                n for n in libs
                if n.rsplit("/", 1)[-1] in MNN_DEDICATED
                or n.endswith("/libmoss_llm_jni.so")
            )
            if mnn_packaged:
                raise AssertionError("MNN runtime/JNI must be absent from the APK: %r" % mnn_packaged)
            # A package with no files is not enough: reject MNN dynamic deps
            # accidentally retained by any remaining native deliverable.
            for entry in libs:
                native = archive.read(entry)
                for dependency in MNN_DEPENDENCY_STRINGS:
                    if dependency in native:
                        raise AssertionError("MNN dynamic dependency retained by %s: %r" % (entry, dependency))
            result["mnn_libraries_absent"] = True
            result["mnn_dynamic_dependencies_absent"] = True
            if "lib/arm64-v8a/libapp.so" not in names:
                raise AssertionError("Missing Flutter application library")
            tiny_runtime = "lib/arm64-v8a/libtinyasr.so"
            if tiny_runtime not in names:
                raise AssertionError("Missing TinyASR native runtime")
            tiny_native = archive.read(tiny_runtime)
            for symbol in (b"tinyasr_version", b"tinyasr_load_file", b"tinyasr_file_new",
                           b"tinyasr_file_push", b"tinyasr_file_next", b"tinyasr_file_free"):
                if symbol not in tiny_native:
                    raise AssertionError("Missing TinyASR C API export: %r" % symbol)
            result["tinyasr_runtime_present"] = True
            dex = b"".join(archive.read(n) for n in names if re.fullmatch(r"classes\d*\.dex", n))
            result["plugin_classes"] = {}
            for name in PLUGINS:
                found = dex.find(("L" + name + ";").encode("ascii")) >= 0
                if not found:
                    raise AssertionError("Missing plugin: " + name)
                result["plugin_classes"][name] = True
            mnn_bridge = b"Lapp/moss/moss/LocalMnnBridge;"
            if mnn_bridge in dex:
                raise AssertionError("LocalMnnBridge must be absent from compiled dex")
            result["local_mnn_bridge_dex_absent"] = True
            for name in ("PluginBootstrap", "SoulContextBridge", "VideoDownloadBridge"):
                needle = ("Lapp/moss/moss/" + name + ";").encode("ascii")
                if needle not in dex:
                    raise AssertionError("Missing native bridge: " + name)
            for value in ("moss/video_downloads", "openUrl", "saveGallery", "importUri"):
                if value.encode("utf-8") not in dex:
                    raise AssertionError("Missing compiled video channel/method string: " + value)
            # These are package-structure facts, not evidence that a public site yielded a video.
            result["video_download_bridge_present"] = True
            app = archive.read("lib/arm64-v8a/libapp.so")
            if b"TinyASR" not in app and "TinyASR".encode("utf-16-le") not in app:
                raise AssertionError("Missing TinyASR UI text")
            for value in (expected_name, "轻语", "测试轻语连接", "下载视频",
                          "用当前草稿继续修改", "只使用当前可见文字片段，不是完整 SOUL 历史。"):
                if value.encode("utf-16-le") not in app:
                    raise AssertionError("Missing current version/UI text: " + value)
            mnn_assets = [n for n in names if n.startswith("assets/flutter_assets/assets/vendor/mnn/")]
            if mnn_assets:
                raise AssertionError("MNN vendor assets must be absent: %r" % mnn_assets)
            result["mnn_vendor_assets_absent"] = True
            for leaf in ("tinyasr-LICENSE.txt", "tinyasr-NOTICE.txt"):
                if "assets/flutter_assets/assets/voice/" + leaf not in names:
                    raise AssertionError("Missing TinyASR license/attribution: " + leaf)
            asr_weights = [n for n in names if n.lower().endswith((".tzf", ".tzf.gz"))]
            if asr_weights:
                raise AssertionError("TinyASR weights must be downloaded, not bundled: %r" % asr_weights)
            weights = [n for n in names if n.lower().endswith((".gguf", ".mnn.weight"))]
            if weights:
                raise AssertionError("Bundled chat weights were not expected: %r" % weights)
            result["abis"] = abis
            result["native_bridges_present"] = True
            result["current_ui_strings_present"] = True
            result["bundled_chat_weights"] = weights
            network_candidates = [
                name for name in names
                if name.endswith(".xml")
                and binary_xml_has_string(archive.read(name), "127.0.0.1")
                and binary_xml_has_string(archive.read(name), "localhost")
            ]
            path_candidates = [
                name for name in names
                if name.endswith(".xml")
                and binary_xml_has_string(archive.read(name), "moss_download_videos")
                and binary_xml_has_string(archive.read(name), "moss/videos/")
            ]
        badge = execute([str(build_tools.joinpath("aapt")), "dump", "badging", str(args.apk)])
        if f"package: name='app.moss.moss' versionCode='{expected_code}' versionName='{expected_name}'" not in badge:
            raise AssertionError("Unexpected package/version: " + badge[:1000])
        aapt = str(build_tools.joinpath("aapt"))
        # An ACTION_SEND receiver is only a pending-input entry, never proof of an autonomous send.
        manifest_tree = execute([aapt, "dump", "xmltree", str(args.apk), "AndroidManifest.xml"])
        if len(network_candidates) != 1:
            raise AssertionError("Expected exactly one packaged loopback network XML: %r" % network_candidates)
        network_tree = execute([aapt, "dump", "xmltree", str(args.apk), network_candidates[0]])
        manifest_resource = verify_video_manifest(manifest_tree)
        result["video_share_file_provider_metadata_resource"] = manifest_resource
        result["video_share_file_provider_present"] = True
        print("VIDEO_PROVIDER_PATHS_METADATA_RESOURCE: " + manifest_resource, flush=True)
        resources_command = [aapt, "dump", "resources", str(args.apk)]
        resources_dump = execute(resources_command)
        print("QINGYU_LOOPBACK_NETWORK_POLICY:\n" + network_tree, flush=True)
        verify_loopback_network_policy(
            manifest_tree, network_tree, resources_dump, resource_table_bytes,
            network_candidates[0])
        result["qingyu_loopback_cleartext_only"] = True
        try:
            paths_entry, paths_binding = resolve_video_paths_entry(
                manifest_resource, resources_dump, resource_table_bytes, names, path_candidates)
        except Exception as exc:
            print("VIDEO_PROVIDER_PATHS_RESOURCES_COMMAND: " + " ".join(resources_command), flush=True)
            print("VIDEO_PROVIDER_PATHS_RESOURCES_EXCERPT:\n" + resource_debug_excerpt(resources_dump), flush=True)
            raise AssertionError(
                "Cannot establish provider metadata to target XML binding for %r: %s" % (manifest_resource, exc)
            ) from exc
        if paths_binding.endswith("fallback"):
            # Even when the guarded fallback succeeds, retain the actual table format for CI debugging.
            print("VIDEO_PROVIDER_PATHS_RESOURCES_COMMAND: " + " ".join(resources_command), flush=True)
            print("VIDEO_PROVIDER_PATHS_RESOURCES_EXCERPT:\n" + resource_debug_excerpt(resources_dump), flush=True)
        with zipfile.ZipFile(args.apk) as archive:
            paths_binary = archive.read(paths_entry)
        paths_tree = execute([
            aapt, "dump", "xmltree", str(args.apk), paths_entry,
        ])
        print("VIDEO_PROVIDER_PATHS_TREE:\n" + paths_tree, flush=True)
        result["video_share_file_paths_entry"] = paths_entry
        result["video_share_file_paths_binding"] = paths_binding
        verify_video_paths(paths_tree, paths_binary, paths_entry)
        result["video_share_files_paths_scoped"] = True
        print("VIDEO_PROVIDER_PATHS_RESOLVED_ENTRY: " + paths_entry, flush=True)
        print("VIDEO_PROVIDER_PATHS_BINDING: " + paths_binding, flush=True)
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
