"""Build the pinned, dependency-free TinyASR snapshot. Android: CI only."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--android", action="store_true")
    parser.add_argument("--macos-universal", action="store_true")
    args = parser.parse_args()
    if args.android and args.macos_universal:
        parser.error("Choose one build platform")
    source = ROOT / "native/tinyasr"
    hashes = json.loads((source / "vendor/SHA256SUMS.json").read_text())
    for name, expected in hashes.items():
        actual = hashlib.sha256((source / "vendor" / name).read_bytes()).hexdigest()
        if actual != expected:
            raise RuntimeError("TinyASR source checksum changed: " + name)
    env = os.environ.copy()
    command = ["cargo", "build", "--release", "--locked", "--offline",
               "--manifest-path", str(source / "Cargo.toml")]
    if args.macos_universal:
        if sys.platform != "darwin":
            raise RuntimeError("Universal macOS build requires a macOS host")
        targets = ("x86_64-apple-darwin", "aarch64-apple-darwin")
        for target in targets:
            subprocess.run(command + ["--target", target], cwd=str(ROOT), env=env, check=True)
        destination = source / "target/release/libtinyasr.dylib"
        destination.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["lipo", "-create"] + [str(source / "target" / target / "release/libtinyasr.dylib")
                        for target in targets] + ["-output", str(destination)], check=True)
        subprocess.run(["lipo", str(destination), "-verify_arch", "x86_64", "arm64"], check=True)
        return
    if args.android:
        if env.get("GITHUB_ACTIONS") != "true":
            raise RuntimeError("Android native builds are allowed only in GitHub Actions")
        sdk = Path(env.get("ANDROID_HOME") or env["ANDROID_SDK_ROOT"])
        ndk = sdk / "ndk/27.0.12077973/toolchains/llvm/prebuilt/linux-x86_64/bin"
        linker = ndk / "aarch64-linux-android21-clang"
        if not linker.is_file():
            raise RuntimeError("Missing CI NDK linker: " + str(linker))
        env["CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER"] = str(linker)
        # Rust shared objects must be loadable on devices using 16 KB pages.
        env["CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS"] = "-C link-arg=-Wl,-z,max-page-size=16384"
        command += ["--target", "aarch64-linux-android"]
    subprocess.run(command, cwd=str(ROOT), env=env, check=True)
    if args.android:
        built = source / "target/aarch64-linux-android/release/libtinyasr.so"
        destination = ROOT / "android/app/src/main/jniLibs/arm64-v8a/libtinyasr.so"
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(str(built), str(destination))
        print("TinyASR arm64 runtime:", destination.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
