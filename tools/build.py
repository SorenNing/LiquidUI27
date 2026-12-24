#!/usr/bin/env python3
import argparse
import hashlib
import json
import os
import plistlib
import shutil
import struct
import subprocess
from pathlib import Path

from mkdeb import build_deb

ROOT = Path(__file__).resolve().parent.parent
PKG = "com.ning.liquidui27"
NAME = "LiquidUI27"
VERSION = "1.0.11"
MIN_IOS = "16.0"
SDK_TOOL = ["xcrun", "--sdk", "iphoneos"]
SNAPSHOT_PATH = "/var/mobile/Library/Accessibility/com.ning.liquidui27.plist"


def make_libsandy_profile(is_roothide: bool) -> bytes:
    target_path = ("/rootfs" if is_roothide else "") + SNAPSHOT_PATH
    profile = {
        "AllowedProcesses": ["*"],
        "Extensions": [
            {
                "type": "file",
                "extension_class": "com.apple.app-sandbox.read",
                "path": target_path,
            }
        ],
    }
    return plistlib.dumps(profile)


def run(*cmd, capture=False):
    print("+", " ".join(str(c) for c in cmd), flush=True)
    return subprocess.run(
        [str(c) for c in cmd],
        check=True,
        text=True,
        stdout=subprocess.PIPE if capture else None,
    )


def verify_macho(path: Path, expect_arm64e: bool) -> None:
    raw = path.read_bytes()
    magic = struct.unpack("<I", raw[:4])[0]
    assert magic == 0xFEEDFACF, f"{path}: expected thin 64-bit Mach-O, got {hex(magic)}"
    cputype, cpusub = struct.unpack("<Ii", raw[4:12])
    cpusub_u = cpusub & 0xFFFFFFFF
    expected = 0x80000002 if expect_arm64e else 0x0
    assert cpusub_u == expected, f"{path}: cpusubtype={hex(cpusub_u)}, expected {hex(expected)}"


def build_variant(variant: str, sdk: str) -> dict:
    is_roothide = (variant == "roothide")
    arch = "arm64e" if is_roothide else "arm64"
    deb_arch = "iphoneos-arm64e" if is_roothide else "iphoneos-arm64"
    prefix = "" if is_roothide else "var/jb/"
    target = f"{arch}-apple-ios{MIN_IOS}"

    out = ROOT / "build" / variant
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True, exist_ok=True)

    # 1. Compile Metal shader -> LiquidUI27.metallib
    air = out / "LiquidGlass.air"
    metallib = out / f"{NAME}.metallib"
    run(*SDK_TOOL, "metal", "-c", ROOT / "Sources/Core/LiquidGlass.metal",
        "-I", ROOT / "Sources/Core",
        f"-mios-version-min={MIN_IOS}", "-o", air)
    run(*SDK_TOOL, "metallib", air, "-o", metallib)

    # 2. Compile ObjC host files (LUI27Host.m + TabBarHost/Host.m + TabBarHost/TabBarRuntime.m)
    objc_objs = []
    for src_rel, obj_name in [
        ("Sources/Host/LUI27Host.m", "LUI27Host.o"),
        ("Sources/TabBarHost/Host.m", "TabBarHost.o"),
        ("Sources/TabBarHost/TabBarRuntime.m", "TabBarRuntime.o"),
    ]:
        obj_path = out / obj_name
        clang_flags = [
            "-target", target, "-isysroot", sdk, "-fobjc-arc", "-O2", "-c",
            ROOT / src_rel, "-o", obj_path
        ]
        if is_roothide:
            clang_flags.insert(4, "-fno-ptrauth-objc-class-ro")
        run(*SDK_TOOL, "clang", *clang_flags)
        objc_objs.append(obj_path)

    # 3. Compile Swift + Host into LiquidUI27.dylib
    swift_files = sorted(
        list((ROOT / "Sources/Core").glob("*.swift")) +
        list((ROOT / "Sources/Controls").glob("*.swift")) +
        list((ROOT / "Sources/Host").glob("*.swift")) +
        list((ROOT / "Sources/TabBarHost").glob("*.swift"))
    )
    dylib = out / f"{NAME}.dylib"
    install_name = f"/{prefix}Library/MobileSubstrate/DynamicLibraries/{NAME}.dylib"
    frameworks = [
        "-framework", "UIKit",
        "-framework", "Foundation",
        "-framework", "Metal",
        "-framework", "QuartzCore",
        "-framework", "CoreGraphics",
    ]
    run(*SDK_TOOL, "swiftc",
        "-target", target, "-sdk", sdk, "-swift-version", "5",
        "-parse-as-library", "-O", "-whole-module-optimization",
        "-emit-library", "-module-name", NAME,
        "-module-cache-path", out / "ModuleCache",
        "-import-objc-header", ROOT / "Sources/LiquidUI27-Bridging-Header.h",
        *swift_files, *objc_objs, *frameworks,
        "-Xlinker", "-install_name", "-Xlinker", install_name,
        "-o", dylib)

    # 4. Compile Prefs bundle
    prefs_bin = out / f"{NAME}Prefs"
    prefs_flags = [
        "-target", target, "-isysroot", sdk, "-fobjc-arc", "-O2", "-bundle",
        "-Wl,-undefined,dynamic_lookup",
        ROOT / "Prefs/LUI27PrefsController.m",
        "-framework", "UIKit", "-framework", "Foundation", "-framework", "CoreFoundation",
        "-o", prefs_bin
    ]
    if is_roothide:
        prefs_flags.insert(4, "-fno-ptrauth-objc-class-ro")
    run(*SDK_TOOL, "clang", *prefs_flags)

    # 5. Strip & ad-hoc strict codesign
    for b in (dylib, prefs_bin):
        run("strip", "-x", b)
        run("codesign", "--force", "--sign", "-", b)
        run("codesign", "--verify", "--strict", b)
        verify_macho(b, expect_arm64e=is_roothide)

    # 6. Stage deb tree
    stage = out / "stage"
    dyn_dir = stage / prefix / "Library/MobileSubstrate/DynamicLibraries"
    prefs_dir = stage / prefix / f"Library/PreferenceBundles/{NAME}Prefs.bundle"
    loader_dir = stage / prefix / "Library/PreferenceLoader/Preferences"
    dyn_dir.mkdir(parents=True, exist_ok=True)
    prefs_dir.mkdir(parents=True, exist_ok=True)
    loader_dir.mkdir(parents=True, exist_ok=True)

    shutil.copy2(dylib, dyn_dir / f"{NAME}.dylib")
    shutil.copy2(metallib, dyn_dir / f"{NAME}.metallib")
    (dyn_dir / f"{NAME}.plist").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0"><dict><key>Filter</key><dict><key>Bundles</key>'
        '<array><string>com.apple.UIKit</string></array></dict></dict></plist>\n',
        encoding="utf-8",
    )

    shutil.copy2(prefs_bin, prefs_dir / f"{NAME}Prefs")
    shutil.copy2(ROOT / "Prefs/Resources/Info.plist", prefs_dir / "Info.plist")
    shutil.copy2(ROOT / "Prefs/Resources/Root.plist", prefs_dir / "Root.plist")
    shutil.copy2(ROOT / "Prefs/entry.plist", loader_dir / f"{NAME}.plist")

    sandy_dir = stage / prefix / "Library/libSandy"
    sandy_dir.mkdir(parents=True, exist_ok=True)
    (sandy_dir / "LiquidUI27_ReadConfig.plist").write_bytes(make_libsandy_profile(is_roothide))

    depends = "firmware (>= 16.0), mobilesubstrate, preferenceloader, com.opa334.libsandy"
    if is_roothide:
        depends += ", roothide (>= 0.0.1)"

    control = (
        f"Package: {PKG}\n"
        f"Name: {NAME}\n"
        f"Version: {VERSION}\n"
        f"Architecture: {deb_arch}\n"
        f"Description: 1:1 iOS UIKit port of @glass-hq/liquid-glass Metal optics & physics\n"
        f"Maintainer: Ning\n"
        f"Author: Ning\n"
        f"Section: Tweaks\n"
        f"Depends: {depends}\n"
    )

    deb_name = f"{PKG}_{VERSION}_{deb_arch}.deb"
    deb_path = ROOT / "dist" / deb_name
    build_deb(stage, control, deb_path)

    raw_deb = deb_path.read_bytes()
    return {
        "package": deb_name,
        "architecture": deb_arch,
        "size": len(raw_deb),
        "sha256": hashlib.sha256(raw_deb).hexdigest(),
        "minimum_ios": MIN_IOS,
        "code_signature": "strict",
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--targets", choices=["roothide", "rootless", "both"], default="both")
    args = ap.parse_args()

    sdk = run(*SDK_TOOL, "--show-sdk-path", capture=True).stdout.strip()
    variants = ["rootless", "roothide"] if args.targets == "both" else [args.targets]
    dist = ROOT / "dist"
    dist.mkdir(parents=True, exist_ok=True)
    results = [build_variant(v, sdk) for v in variants]
    (dist / "verification.json").write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
