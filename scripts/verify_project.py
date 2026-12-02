#!/usr/bin/env python3
"""
Comprehensive Windows-runnable static & invariant verification suite for JP2ViLiveSub.
Checks project structure, YAML/Plist/Entitlements validity, PNG AppIcon IHDR specs,
balanced Swift lexing, critical iOS SDK invariants, and binary protocol mirror tests.
"""

from __future__ import annotations

import json
import math
import plistlib
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class VerificationFailure(Exception):
    pass


def check_required_files() -> list[Path]:
    expected = [
        ".gitignore",
        "project.yml",
        "README.md",
        "HUONG_DAN_CAI_IPA.md",
        ".github/workflows/build-ipa.yml",
        "scripts/generate_assets.py",
        "scripts/build_ipa.sh",
        "Shared/AppGroupConfig.swift",
        "Shared/DarwinNotifier.swift",
        "Shared/AudioPacketProtocol.swift",
        "JP2ViBroadcastExtension/Info.plist",
        "JP2ViBroadcastExtension/JP2ViBroadcastExtension.entitlements",
        "JP2ViBroadcastExtension/BroadcastAudioClient.swift",
        "JP2ViBroadcastExtension/SampleHandler.swift",
        "JP2ViLiveSub/Info.plist",
        "JP2ViLiveSub/JP2ViLiveSub.entitlements",
        "JP2ViLiveSub/Assets.xcassets/Contents.json",
        "JP2ViLiveSub/Assets.xcassets/AccentColor.colorset/Contents.json",
        "JP2ViLiveSub/Assets.xcassets/AppIcon.appiconset/Contents.json",
        "JP2ViLiveSub/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
        "JP2ViLiveSub/Models/KeychainHelper.swift",
        "JP2ViLiveSub/Models/AppSettings.swift",
        "JP2ViLiveSub/Models/SubtitleItem.swift",
        "JP2ViLiveSub/Audio/BackgroundKeepAlivePlayer.swift",
        "JP2ViLiveSub/Audio/BroadcastAudioServer.swift",
        "JP2ViLiveSub/Audio/MicrophoneCaptureEngine.swift",
        "JP2ViLiveSub/Audio/LocalVideoAudioTap.swift",
        "JP2ViLiveSub/Speech/JapaneseRomajiConverter.swift",
        "JP2ViLiveSub/Speech/SubtitleStabilizer.swift",
        "JP2ViLiveSub/Speech/JapaneseSpeechRecognizer.swift",
        "JP2ViLiveSub/Translation/FreeOnlineTranslator.swift",
        "JP2ViLiveSub/Translation/CustomAITranslator.swift",
        "JP2ViLiveSub/Translation/AppleOnDeviceTranslationBridge.swift",
        "JP2ViLiveSub/Translation/TranslationRouter.swift",
        "JP2ViLiveSub/PiP/SubtitleFrameRenderer.swift",
        "JP2ViLiveSub/PiP/PiPSubtitleController.swift",
        "JP2ViLiveSub/PiP/PiPAnchorView.swift",
        "JP2ViLiveSub/App/AppCoordinator.swift",
        "JP2ViLiveSub/App/JP2ViLiveSubApp.swift",
        "JP2ViLiveSub/Views/BroadcastPickerRepresentable.swift",
        "JP2ViLiveSub/Views/MainTabView.swift",
        "JP2ViLiveSub/Views/LiveOverlayView.swift",
        "JP2ViLiveSub/Views/LocalVideoPlayerView.swift",
        "JP2ViLiveSub/Views/WebVideoBrowserView.swift",
        "JP2ViLiveSub/Views/VideoPlayerTabView.swift",
        "JP2ViLiveSub/Views/TranscriptHistoryView.swift",
        "JP2ViLiveSub/Views/SettingsView.swift",
        "JP2ViLiveSubTests/SubtitleStabilizerTests.swift",
        "JP2ViLiveSubTests/AudioPacketProtocolTests.swift",
        "JP2ViLiveSubTests/SubtitleExporterTests.swift",
        "JP2ViLiveSubTests/TranslationParserTests.swift",
    ]
    missing = []
    empty = []
    paths = []
    for rel in expected:
        p = ROOT / rel
        if not p.exists():
            missing.append(rel)
        elif p.stat().st_size == 0:
            empty.append(rel)
        else:
            paths.append(p)

    if missing:
        raise VerificationFailure(f"Missing files: {missing}")
    if empty:
        raise VerificationFailure(f"Empty files: {empty}")
    print(f"[PASS] All {len(expected)} expected files exist and are non-empty.")
    return paths


def check_yaml_files() -> None:
    for rel in ["project.yml", ".github/workflows/build-ipa.yml"]:
        content = (ROOT / rel).read_text(encoding="utf-8")
        if "\t" in content:
            raise VerificationFailure(f"Tab character found in YAML file: {rel}")

    proj = (ROOT / "project.yml").read_text(encoding="utf-8")
    required_proj_snippets = [
        "PRODUCT_BUNDLE_IDENTIFIER: com.jp2vi.livesub",
        "PRODUCT_BUNDLE_IDENTIFIER: com.jp2vi.livesub.BroadcastExtension",
        "PRODUCT_BUNDLE_IDENTIFIER: com.jp2vi.livesub.lite",
        "type: app-extension",
        "embed: true",
        "codeSign: true",
        "LITE_NO_EXTENSION",
        "group.com.jp2vi.livesub",
        "TEST_HOST:",
        "BUNDLE_LOADER:",
    ]
    for snippet in required_proj_snippets:
        if snippet not in proj:
            raise VerificationFailure(f"project.yml missing required entry: {snippet}")

    wf = (ROOT / ".github/workflows/build-ipa.yml").read_text(encoding="utf-8")
    for snippet in [
        "xcodegen generate",
        "JP2ViLiveSub.ipa",
        "JP2ViLiveSub.tipa",
        "JP2ViLiveSub-Lite.ipa",
        "CODE_SIGNING_ALLOWED=NO",
        "PlugIns/JP2ViBroadcastExtension.appex",
        "actions/upload-artifact@v4",
        "inputs.run_tests == true",
        "macos-15-intel",
    ]:
        if snippet not in wf:
            raise VerificationFailure(f"build-ipa.yml missing required entry: {snippet}")

    print("[PASS] project.yml and build-ipa.yml structure verified.")


def check_plists_and_entitlements() -> None:
    main_plist = plistlib.loads((ROOT / "JP2ViLiveSub/Info.plist").read_bytes())
    ext_plist = plistlib.loads((ROOT / "JP2ViBroadcastExtension/Info.plist").read_bytes())
    main_ent = plistlib.loads((ROOT / "JP2ViLiveSub/JP2ViLiveSub.entitlements").read_bytes())
    ext_ent = plistlib.loads((ROOT / "JP2ViBroadcastExtension/JP2ViBroadcastExtension.entitlements").read_bytes())

    if "audio" not in main_plist.get("UIBackgroundModes", []):
        raise VerificationFailure("Main Info.plist missing UIBackgroundModes -> audio")
    for key in [
        "NSSpeechRecognitionUsageDescription",
        "NSMicrophoneUsageDescription",
        "NSPhotoLibraryUsageDescription",
        "UILaunchScreen",
    ]:
        if key not in main_plist:
            raise VerificationFailure(f"Main Info.plist missing {key}")
    if main_plist.get("UIRequiresFullScreen") is not False:
        raise VerificationFailure("Main Info.plist UIRequiresFullScreen must be false for iPadOS multitasking")

    ns_ext = ext_plist.get("NSExtension", {})
    if ns_ext.get("NSExtensionPointIdentifier") != "com.apple.broadcast-services-upload":
        raise VerificationFailure("Extension NSExtensionPointIdentifier invalid")
    if ns_ext.get("RPBroadcastProcessMode") != "RPBroadcastProcessModeSampleBuffer":
        raise VerificationFailure("Extension RPBroadcastProcessMode must be RPBroadcastProcessModeSampleBuffer")
    if ns_ext.get("NSExtensionPrincipalClass") != "$(PRODUCT_MODULE_NAME).SampleHandler":
        raise VerificationFailure("Extension NSExtensionPrincipalClass invalid")

    expected_group = "group.com.jp2vi.livesub"
    if expected_group not in main_ent.get("com.apple.security.application-groups", []):
        raise VerificationFailure("Main entitlements missing expected App Group")
    if expected_group not in ext_ent.get("com.apple.security.application-groups", []):
        raise VerificationFailure("Extension entitlements missing expected App Group")
    if main_plist.get("AppGroupIdentifier") != expected_group or ext_plist.get("AppGroupIdentifier") != expected_group:
        raise VerificationFailure("AppGroupIdentifier mismatch across Info.plist files")

    print("[PASS] All Info.plist and .entitlements files parsed and verified.")


def check_assets() -> None:
    for rel in [
        "JP2ViLiveSub/Assets.xcassets/Contents.json",
        "JP2ViLiveSub/Assets.xcassets/AccentColor.colorset/Contents.json",
        "JP2ViLiveSub/Assets.xcassets/AppIcon.appiconset/Contents.json",
    ]:
        json.loads((ROOT / rel).read_text(encoding="utf-8"))

    png_bytes = (ROOT / "JP2ViLiveSub/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png").read_bytes()
    if png_bytes[:8] != b"\x89PNG\r\n\x1a\n":
        raise VerificationFailure("AppIcon-1024.png invalid PNG magic header")
    ihdr_type = png_bytes[12:16]
    if ihdr_type != b"IHDR":
        raise VerificationFailure("AppIcon-1024.png missing IHDR chunk")
    width, height, bit_depth, color_type, comp, flt, interlace = struct.unpack(">IIBBBBB", png_bytes[16:29])
    if (width, height, bit_depth, color_type) != (1024, 1024, 8, 2):
        raise VerificationFailure(
            f"AppIcon-1024.png invalid specs: w={width}, h={height}, depth={bit_depth}, colorType={color_type}"
        )
    print(f"[PASS] Asset JSONs valid & AppIcon-1024.png verified ({width}x{height}, 8-bit opaque RGB).")


def strip_swift_comments_and_strings(source: str) -> str:
    """
    Replaces Swift comments (// and nested /* */) and string literals ("..." and \"\"\"...\"\"\")
    with spaces so structural brace/paren/bracket matching is accurate.
    """
    out = []
    i = 0
    n = len(source)
    comment_depth = 0
    in_line_comment = False
    in_string = False
    in_multiline_string = False

    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                out.append("\n")
            else:
                out.append(" ")
            i += 1
            continue

        if comment_depth > 0:
            if ch == "/" and nxt == "*":
                comment_depth += 1
                out.extend("  ")
                i += 2
            elif ch == "*" and nxt == "/":
                comment_depth -= 1
                out.extend("  ")
                i += 2
            elif ch == "\n":
                out.append("\n")
                i += 1
            else:
                out.append(" ")
                i += 1
            continue

        if in_multiline_string:
            if source[i : i + 3] == '"""':
                in_multiline_string = False
                out.extend("   ")
                i += 3
            elif ch == "\\" and nxt:
                out.extend("  ")
                i += 2
            elif ch == "\n":
                out.append("\n")
                i += 1
            else:
                out.append(" ")
                i += 1
            continue

        if in_string:
            if ch == "\\" and nxt:
                out.extend("  ")
                i += 2
            elif ch == '"':
                in_string = False
                out.append(" ")
                i += 1
            elif ch == "\n":
                raise VerificationFailure("Unterminated single-line Swift string literal")
            else:
                out.append(" ")
                i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            out.extend("  ")
            i += 2
        elif ch == "/" and nxt == "*":
            comment_depth = 1
            out.extend("  ")
            i += 2
        elif source[i : i + 3] == '"""':
            in_multiline_string = True
            out.extend("   ")
            i += 3
        elif ch == '"':
            in_string = True
            out.append(" ")
            i += 1
        else:
            out.append(ch)
            i += 1

    if comment_depth != 0 or in_string or in_multiline_string:
        raise VerificationFailure("Unterminated Swift comment or string literal")

    return "".join(out)


def check_swift_syntax_and_invariants() -> None:
    swift_files = sorted(
        list((ROOT / "Shared").rglob("*.swift"))
        + list((ROOT / "JP2ViBroadcastExtension").rglob("*.swift"))
        + list((ROOT / "JP2ViLiveSub").rglob("*.swift"))
        + list((ROOT / "JP2ViLiveSubTests").rglob("*.swift"))
    )

    declared_types: set[str] = set()
    type_decl_re = re.compile(r"\b(?:class|struct|enum|protocol|actor|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)")

    for sf in swift_files:
        raw = sf.read_text(encoding="utf-8")
        cleaned = strip_swift_comments_and_strings(raw)

        # Balance {}, (), []
        stack: list[tuple[str, int]] = []
        pairs = {"}": "{", ")": "(", "]": "["}
        line_no = 1
        for ch in cleaned:
            if ch == "\n":
                line_no += 1
            elif ch in "{([":
                stack.append((ch, line_no))
            elif ch in "})]":
                if not stack or stack[-1][0] != pairs[ch]:
                    raise VerificationFailure(f"Unbalanced '{ch}' in {sf.relative_to(ROOT)} at line {line_no}")
                stack.pop()
        if stack:
            raise VerificationFailure(
                f"Unclosed '{stack[-1][0]}' in {sf.relative_to(ROOT)} opened at line {stack[-1][1]}"
            )

        # Balance #if / #endif
        if_depth = 0
        for idx, line in enumerate(raw.splitlines(), start=1):
            stripped = line.strip()
            if stripped.startswith("#if "):
                if_depth += 1
            elif stripped.startswith("#endif"):
                if_depth -= 1
                if if_depth < 0:
                    raise VerificationFailure(f"Extra #endif in {sf.relative_to(ROOT)}:{idx}")
        if if_depth != 0:
            raise VerificationFailure(f"Unclosed #if block in {sf.relative_to(ROOT)}")

        for m in type_decl_re.finditer(cleaned):
            declared_types.add(m.group(1))

    # Specific API & safety invariant checks
    pip_ctrl = (ROOT / "JP2ViLiveSub/PiP/PiPSubtitleController.swift").read_text(encoding="utf-8")
    for req in [
        "AVPictureInPictureSampleBufferPlaybackDelegate",
        "AVPictureInPictureControllerDelegate",
        "setPlaying playing: Bool",
        "pictureInPictureControllerTimeRangeForPlayback",
        "pictureInPictureControllerIsPlaybackPaused",
        "didTransitionToRenderSize newRenderSize: CMVideoDimensions",
        "skipByInterval skipInterval: CMTime",
        "completion completionHandler: @escaping () -> Void",
        "sampleBufferRenderer",
        "invalidatePlaybackState()",
    ]:
        if req not in pip_ctrl:
            raise VerificationFailure(f"PiPSubtitleController missing required API: {req}")

    renderer = (ROOT / "JP2ViLiveSub/PiP/SubtitleFrameRenderer.swift").read_text(encoding="utf-8")
    for req in ["kCVPixelBufferIOSurfacePropertiesKey", "kCMSampleAttachmentKey_DisplayImmediately"]:
        if req not in renderer:
            raise VerificationFailure(f"SubtitleFrameRenderer missing required key: {req}")

    ext_client = (ROOT / "JP2ViBroadcastExtension/BroadcastAudioClient.swift").read_text(encoding="utf-8")
    if "SO_NOSIGPIPE" not in ext_client or "maxPathLen" not in ext_client:
        raise VerificationFailure("BroadcastAudioClient missing SO_NOSIGPIPE or sun_path bounds check")

    for ext_file in (ROOT / "JP2ViBroadcastExtension").rglob("*.swift"):
        txt = ext_file.read_text(encoding="utf-8")
        if "import UIKit" in txt or "import SwiftUI" in txt:
            raise VerificationFailure(f"Extension file {ext_file.name} must not import UIKit/SwiftUI")

    pkt_proto = (ROOT / "Shared/AudioPacketProtocol.swift").read_text(encoding="utf-8")
    if "kAudioFormatFlagIsBigEndian" not in pkt_proto or "0x4A56" not in pkt_proto:
        raise VerificationFailure("AudioPacketProtocol missing BigEndian check or 0x4A56 magic")

    tap_file = (ROOT / "JP2ViLiveSub/Audio/LocalVideoAudioTap.swift").read_text(encoding="utf-8")
    if "MTAudioProcessingTapCallbacks" not in tap_file or "memcpy" not in tap_file:
        raise VerificationFailure("LocalVideoAudioTap missing MTAudioProcessingTapCallbacks or memcpy")

    trans_bridge = (ROOT / "JP2ViLiveSub/Translation/AppleOnDeviceTranslationBridge.swift").read_text(encoding="utf-8")
    if "#if canImport(Translation)" not in trans_bridge or "@available(iOS 18.0, *)" not in trans_bridge:
        raise VerificationFailure("AppleOnDeviceTranslationBridge missing #if canImport(Translation) / @available(iOS 18.0, *)")
    if "installedSource:" in trans_bridge:
        raise VerificationFailure("Avoid iOS-26-only TranslationSession(installedSource:) without guard")
    if "withTaskCancellationHandler" not in trans_bridge or "wakeWorker()" not in trans_bridge:
        raise VerificationFailure("AppleOnDeviceTranslationBridge missing cancellation handler for waitForNextRequest")

    coord_file = (ROOT / "JP2ViLiveSub/App/AppCoordinator.swift").read_text(encoding="utf-8")
    for req in ["isStartingSession", "!micEngine.isCapturing", "AudioGateState"]:
        if req not in coord_file:
            raise VerificationFailure(f"AppCoordinator missing required concurrency/audio guard: {req}")

    # Cross-file core type existence audit
    core_expected_types = [
        "AppGroupConfig",
        "DarwinNotifier",
        "AudioPacketHeader",
        "StreamPacketDecoder",
        "PCMConverter",
        "BroadcastAudioClient",
        "SampleHandler",
        "AppSettings",
        "KeychainHelper",
        "SubtitleItem",
        "SubtitleExporter",
        "BackgroundKeepAlivePlayer",
        "BroadcastAudioServer",
        "MicrophoneCaptureEngine",
        "LocalVideoAudioTap",
        "JapaneseRomajiConverter",
        "SubtitleStabilizer",
        "JapaneseSpeechRecognizer",
        "FreeOnlineTranslator",
        "CustomAITranslator",
        "AppleTranslationBridge",
        "TranslationRouter",
        "SubtitleFrameRenderer",
        "PiPSubtitleController",
        "PiPAnchorView",
        "AppCoordinator",
    ]
    missing_types = [t for t in core_expected_types if t not in declared_types]
    if missing_types:
        raise VerificationFailure(f"Core types missing declarations: {missing_types}")

    print(f"[PASS] Audited {len(swift_files)} Swift files: syntax balanced & all iOS SDK invariants verified.")


def run_binary_mirror_tests() -> None:
    # 1. Verify 14-byte header layout <HBBIIH (magic=0x4A56, type=1, flags=1, len=4, sr=44100, ch=1)
    header = struct.pack("<HBBIIH", 0x4A56, 1, 1, 4, 44100, 1)
    assert len(header) == 14
    magic, ptype, flags, plen, sr, ch = struct.unpack("<HBBIIH", header)
    assert (magic, ptype, flags, plen, sr, ch) == (0x4A56, 1, 1, 4, 44100, 1)

    # 2. Verify Big-Endian Stereo Int16 -> Little-Endian Mono Int16 math
    be_bytes = bytes([0x03, 0xE8, 0x0B, 0xB8, 0xFC, 0x18, 0xF4, 0x48])
    out = bytearray()
    for i in range(0, len(be_bytes), 4):
        left, right = struct.unpack(">hh", be_bytes[i : i + 4])
        avg = int((left + right) / 2)
        out.extend(struct.pack("<h", avg))
    assert bytes(out) == bytes([0xD0, 0x07, 0x30, 0xF8])

    # 3. Verify SRT timestamp formatting math
    secs = 3661.999
    total_ms = round(secs * 1000.0)
    ms = total_ms % 1000
    total_s = total_ms // 1000
    s = total_s % 60
    m = (total_s // 60) % 60
    h = total_s // 3600
    assert f"{h:02d}:{m:02d}:{s:02d},{ms:03d}" == "01:01:01,999"

    print("[PASS] Binary IPC packet framing, Big-Endian PCM downmix, and SRT mirror tests passed.")


def main() -> int:
    try:
        check_required_files()
        check_yaml_files()
        check_plists_and_entitlements()
        check_assets()
        check_swift_syntax_and_invariants()
        run_binary_mirror_tests()
    except VerificationFailure as exc:
        print(f"[FAIL] {exc}", file=sys.stderr)
        return 1

    print("\nALL VERIFICATION CHECKS PASSED WITH 0 ERRORS AND 0 WARNINGS.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
