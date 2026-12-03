from pathlib import Path
import argparse
import hashlib
import json
import plistlib
import re
import shlex
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    cursor = opening + 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--derived", type=Path, default=Path("/tmp/RegramMacReleaseDerivedData"))
    parser.add_argument("--output", type=Path, default=Path("/tmp/regram-native-ui"))
    parser.add_argument("--resources-app", type=Path, default=Path("/Applications/Regram.app"))
    parser.add_argument("--compile-only", action="store_true")
    parser.add_argument("--search-only", action="store_true")
    parser.add_argument("--search-navigation-only", action="store_true")
    parser.add_argument("--page-builder", type=Path, default=ROOT / "packages/RegramUI/Sources/RegramUI/RegramPageBuilder.swift")
    parser.add_argument("--baseline-rows", type=Path)
    parser.add_argument("--scroll-benchmark-only", action="store_true")
    options = parser.parse_args()
    products = options.derived / "Build/Products/Release"
    intermediates = options.derived / "Build/Intermediates.noindex"
    output = options.output
    output.mkdir(parents=True, exist_ok=True)
    (output / "report.json").unlink(missing_ok=True)
    bundle = output / "NativeUIChecks.app/Contents"
    resources = bundle / "Resources"
    executable = bundle / "MacOS/native-ui-checks"
    executable.parent.mkdir(parents=True, exist_ok=True)
    resources.mkdir(parents=True, exist_ok=True)
    (bundle / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "local.regram.NativeUIChecks", "CFBundleExecutable": executable.name, "CFBundleName": "Native UI Checks", "CFBundlePackageType": "APPL", "LSUIElement": True}))
    shutil.copyfile(options.resources_app / "Contents/Resources/Assets.car", resources / "Assets.car")
    shutil.copytree(options.resources_app / "Contents/Resources/RegramCore_RegramCore.bundle", resources / "RegramCore_RegramCore.bundle", dirs_exist_ok=True)
    generated_assets = intermediates / "Telegram.build/Release/Telegram.build/DerivedSources/GeneratedAssetSymbols.swift"
    assets = output / "GeneratedAssetSymbols.swift"
    assets.write_text(generated_assets.read_text().replace("Foundation.Bundle.module", "Foundation.Bundle.main"))
    theme_hooks = (ROOT / "Telegram-Mac/packages-integration/hooks/TelegramThemeHooksInstall.swift").read_text()
    image_hook = declaration(theme_hooks, "private func themeHookImage(")
    extracted = output / "ProductionIconFunctions.swift"
    bookmarks = (ROOT / "packages/RegramUI/Sources/RegramUI/RegramBookmarksController.swift").read_text()
    reset = declaration(bookmarks, "clearSearch = { [weak controller] in")
    extracted.write_text("import Cocoa\nimport TGUIKit\nimport InputDataUI\nimport SwiftSignalKit\nimport TelegramTheme\n" + image_hook + "\nfunc nativeThemeImage(_ image: TelegramThemeImage) -> NSImage { themeHookImage(image) }\nprivate let bookmarkSearchId = InputDataIdentifier(\"bookmarks_search\")\nfunc resetBookmarkSearch(_ controller: InputDataController) { let clearSearch: () -> Void\n" + reset + "\nclearSearch() }\n")
    with extracted.open("a") as source:
        appearance_source = ROOT / "Telegram-Mac/packages-integration/bridges/RegramAppearanceIntegration.swift"
        source.write("import RegramCore\nimport ColorPalette\nimport ThemeSettings\nimport Postbox\nimport TelegramCore\n")
        source.write(declaration(appearance_source.read_text(), "func regramRepairedThemePalette(") + "\n")
        source.write(declaration(appearance_source.read_text(), "func bindRegramThemeRepairs(") + "\n")
    with extracted.open("a") as source:
        source.write("\nextension Bundle { static var module: Bundle { .main } }\n")
    category_source = ROOT / "packages/RegramUI/Sources/RegramUI/RegramMessageMediaSettingsController.swift"
    category_fixture = output / "ProductionCategoryPages.swift"
    category_declarations = category_source.read_text().split("private func regramMessageMediaController(", 1)[0]
    category_declarations = category_declarations.replace("private ", "").replace("any AccountContextProtocol", "RegramCategoryFixtureContext")
    category_fixture.write_text("import Postbox\nstruct RegramCategoryFixtureContext { let peerId: PeerId }\n" + category_declarations)
    for language in ["en", "zh-Hans", "zh-Hant"]:
        shutil.copyfile(ROOT / "packages/RegramCore/Sources/RegramCore/Resources" / (language + ".lproj") / "Regram.strings", resources / (language + ".strings"))
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    args = ["xcrun", "swiftc", "-module-name", "RegramNativeUIChecks", "-parse-as-library", "-O", "-D", "SWIFT_PACKAGE", "-D", "STABLE", "-target", "arm64-apple-macos12.0", "-sdk", sdk, "-F", str(products), "-I", str(products), "-I", str(products / "include")]
    for module_map in sorted((intermediates / "GeneratedModuleMaps").glob("*.modulemap")):
        args += ["-Xcc", "-fmodule-map-file=" + str(module_map)]
    headers = [ROOT / "submodules/tgcalls/macos/PublicHeaders", ROOT / "submodules/telegram-ios/submodules/TelegramApi/ObjC/PublicHeaders", ROOT / "packages/Svg/PublicHeaders/SvgCore"]
    for package in sorted((ROOT / "packages").iterdir()):
        headers += [package / suffix for suffix in ["PublicHeaders", "PublicHeaders/" + package.name, "Sources/PublicHeaders"] if (package / suffix).is_dir()]
    for package in sorted((ROOT / "submodules/telegram-ios/submodules").iterdir()):
        headers += [package / suffix for suffix in ["PublicHeaders", "Public", "Sources/PublicHeaders"] if (package / suffix).is_dir()]
    for header in headers:
        args += ["-Xcc", "-I" + str(header)]
    link_file = intermediates / "Telegram.build/Release/Telegram.build/Objects-normal/arm64/Regram.LinkFileList"
    objects = [path for path in link_file.read_text().splitlines() if str(products) + "/" in path and path.endswith(".o") and not Path(path).stem.endswith("Share")]
    (output / "Objects.LinkFileList").write_text("\n".join(objects) + "\n")
    formkit_sources = [ROOT / "packages/RegramUI/Sources/RegramUI/FormKit" / name for name in ["GeneralRowItem.swift", "GeneralRowView.swift", "GeneralTextRowItem.swift", "SearchRowItem.swift", "InputDataControllerEntries.swift", "InputDataController.swift"]]
    native_forms = formkit_sources + [ROOT / "packages/RegramUI/Sources/RegramUI" / name for name in ["Strings+RegramUI.swift", "RegramNativeForm.swift", "RegramNativeRows.swift", "RegramNativeInput.swift", "RegramEmptyRow.swift", "RegramSearchMessageRowItem.swift", "RegramWebTranslationView.swift", "RegramSettingsHomeEntries.swift", "RegramSettingsArtwork.swift"]]
    if options.baseline_rows:
        native_forms = [options.baseline_rows if path.name == "RegramNativeRows.swift" else path for path in native_forms]
    args += list(map(str, native_forms))
    args += [str(HERE / "NativeUIChecks.swift"), str(HERE / "NativeFormChecks.swift"), str(HERE / "RefinedSettingsChecks.swift"), str(HERE / "CategoryPageChecks.swift"), str(HERE / "ThemeRefreshChecks.swift"), str(category_fixture), str(extracted), str(assets), str(options.page_builder), str(ROOT / "packages/RegramUI/Sources/RegramUI/RegramSelectionRows.swift"), "-Xlinker", "-filelist", "-Xlinker", str(output / "Objects.LinkFileList"), "-Xlinker", "-dead_strip"]
    native_paths = ["libvpx/build/libvpx/lib", "ffmpeg/build/ffmpeg/lib", "libopus/build/libopus/lib", "libwebp/build/libwebp/lib", "Mozjpeg/build", "openssl/build/openssl/lib", "webrtc/build/webrtc", "OpenH264/build/output/lib", "dav1d/build/dav1d/lib", "tde2e/build/tde2e/lib", "tlottie/build"]
    for path in native_paths:
        args += ["-L", str(ROOT / "core-xprojects" / path)]
    args += ["-L", str(products), "-L", str(intermediates / "Telegram.build/Release/Telegram.build/DerivedSources/on-device-speech"), "-F", str(products / "PackageFrameworks"), "-F", str(ROOT / "submodules"), "-F", str(ROOT / "submodules/AppCenter"), "-Xlinker", "-rpath", "-Xlinker", str(products), "-Xlinker", "-rpath", "-Xlinker", str(products / "PackageFrameworks"), "-Xlinker", "-rpath", "-Xlinker", str(ROOT / "submodules")]
    for library in ["c++", "tlottie", "resolv", "z", "mtproto_engine_ffi", "wallet_engine", "telegram_speech", "tdutils", "tde2e", "openh264", "avutil", "webpdecoder", "bz2.1.0", "crypto", "avformat", "webp", "swresample", "webpdemux", "opus", "iconv", "ssl", "dav1d", "jpeg", "sharpyuv", "avcodec", "vpx", "mac_framework_objc_static"]:
        args.append("-l" + library)
    for framework in ["SharedCore", "AppKit", "Foundation", "Security", "Speech", "AuthenticationServices", "SceneKit", "ScreenCaptureKit", "CoreMediaIO", "Carbon", "WebKit", "MetalKit", "Metal", "CoreSpotlight", "CoreMedia", "Sparkle", "Contacts", "QuartzCore", "VideoToolbox", "Accelerate", "EventKit", "LocalAuthentication", "CoreServices", "CoreVideo", "OpenGL", "IOKit", "QuickLook", "JavaScriptCore", "MapKit", "Quartz", "AVFoundation", "MediaPlayer"]:
        args += ["-framework", framework]
    args += ["-o", str(executable)]
    source_files = [category_source, options.page_builder, ROOT / "packages/RegramUI/Sources/RegramUI/RegramSelectionRows.swift", ROOT / "packages/RegramUI/Sources/RegramUI/RegramBookmarksController.swift", appearance_source]
    manifest = {"productionSources": {str(path.relative_to(ROOT)) if path.is_relative_to(ROOT) else str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in source_files + native_forms}, "cachedObjects": len(objects), "applicationObjectsLinked": False, "shareExtensionObjectsLinked": False, "imageResources": "installed Assets.car", "target": "arm64-apple-macos12.0"}
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2))
    (output / "compile-command.txt").write_text(shlex.join(args))
    with (output / "compile.log").open("w") as log:
        result = subprocess.run(args, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    print(f"native UI compile exit={result.returncode}; objects={len(objects)}; log={output / 'compile.log'}", flush=True)
    if result.returncode:
        raise SystemExit(result.returncode)
    if not options.compile_only:
        subprocess.run([str(executable), str(output)] + (["--search-only"] if options.search_only else []) + (["--search-navigation-only"] if options.search_navigation_only else []) + (["--scroll-benchmark-only"] if options.scroll_benchmark_only else []), check=True, cwd=output)


if __name__ == "__main__":
    main()
