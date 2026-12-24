#!/usr/bin/env python3
import plistlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main():
    required = [
        "Sources/LiquidUI27-Bridging-Header.h",
        "Sources/Core/LGShaderTypes.h",
        "Sources/Core/LiquidGlass.metal",
        "Sources/Core/LiquidGlassPhysics.swift",
        "Sources/Core/LiquidGlassEngine.swift",
        "Sources/Core/LGMetalContext.swift",
        "Sources/Core/LGGlassSurface.swift",
        "Sources/Core/LUI27Config.swift",
        "Sources/Controls/LGTabBar.swift",
        "Sources/Controls/LGSwitch.swift",
        "Sources/Controls/LGSlider.swift",
        "Sources/Controls/LGSegmentedControl.swift",
        "Sources/Controls/LGButtonAndToolbar.swift",
        "Sources/Controls/LGSurfaceMenuBlur.swift",
        "Sources/Host/LUI27Host.h",
        "Sources/Host/LUI27Host.m",
        "Sources/Host/LUI27Hooks.swift",
        "Prefs/LUI27PrefsController.m",
        "Prefs/Resources/Info.plist",
        "Prefs/Resources/Root.plist",
        "Prefs/entry.plist",
        "tools/mkdeb.py",
        "tools/build.py",
    ]
    for rel in required:
        p = ROOT / rel
        assert p.is_file(), f"Missing required file: {rel}"

    # Verify all plists parse cleanly
    for pl in ["Prefs/Resources/Info.plist", "Prefs/Resources/Root.plist", "Prefs/entry.plist"]:
        with (ROOT / pl).open("rb") as f:
            plistlib.load(f)

    # Verify zero legacy Theseus / desktop / notification / CC symbols
    engine = (ROOT / "Sources/Core/LiquidGlassEngine.swift").read_text(encoding="utf-8")
    for token in ["case knob", "case thumb", "makeLifted", "LUI27Config.shared"]:
        assert token in engine, f"Missing {token} in LiquidGlassEngine.swift"
    assert "NG27TB" not in engine, "Legacy NG27TB token leaked into LiquidGlassEngine.swift"

    hooks = (ROOT / "Sources/Host/LUI27Hooks.swift").read_text(encoding="utf-8")
    for token in ["UITabBar", "UISwitch", "UISlider", "UISegmentedControl", "UIToolbar", "UINavigationBar", "UIAlertController", "UIColorPickerViewController"]:
        assert token in hooks, f"Missing {token} hook in LUI27Hooks.swift"

    print("check_source_liquidui27_ok")


if __name__ == "__main__":
    main()
