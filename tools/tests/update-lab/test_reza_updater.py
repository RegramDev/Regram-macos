from __future__ import annotations

import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

from build import framework_path


HARNESS = r'''
import Cocoa
import Sparkle

final class Driver: NSObject, SPUUserDriver, SPUUpdaterDelegate {
    let feedURL: String
    let localArchiveURL: URL?
    let autoInstall: Bool
    var finished = false
    var outcome = "timeout"

    init(feedURL: String, localArchiveURL: URL?, autoInstall: Bool) {
        self.feedURL = feedURL
        self.localArchiveURL = localArchiveURL
        self.autoInstall = autoInstall
    }

    func feedURLString(for updater: SPUUpdater) -> String? { feedURL }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }
    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        if let localArchiveURL {
            request.url = localArchiveURL
        }
    }

    func finish(_ value: String) {
        guard !finished else { return }
        finished = true
        outcome = value
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if autoInstall {
            reply(.install)
        } else {
            reply(.dismiss)
            finish("found:\(appcastItem.versionString)")
        }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish("not-found")
    }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        let nsError = error as NSError
        finish("updater-error:\(nsError.domain):\(nsError.code):\(nsError.localizedDescription)|\(nsError.userInfo)")
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(.dismiss)
        finish("ready-to-install")
    }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish("installed")
    }
    func showUpdateInFocus() {}
    func dismissUpdateInstallation() {}
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let nsError = error as NSError
        finish("abort:\(nsError.domain):\(nsError.code):\(nsError.localizedDescription)|\(nsError.userInfo)")
    }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        if let error {
            let nsError = error as NSError
            finish("cycle-error:\(nsError.domain):\(nsError.code):\(nsError.localizedDescription)")
        } else if !finished {
            finish("cycle-done")
        }
    }
}

let args = CommandLine.arguments
guard args.count >= 4 else { exit(2) }
let mode = args[1]
let hostPath = args[2]
let feedURL = args[3]
let archiveURL = args.count >= 5 ? URL(fileURLWithPath: args[4]) : nil
guard let bundle = Bundle(path: hostPath) else {
    fputs("missing host bundle\n", stderr)
    exit(2)
}
let driver = Driver(feedURL: feedURL, localArchiveURL: archiveURL, autoInstall: mode == "extract")
let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: driver)
do {
    try updater.start()
} catch {
    let nsError = error as NSError
    print("start-error:\(nsError.domain):\(nsError.code):\(nsError.localizedDescription)")
    exit(0)
}
if mode == "start" {
    print("started")
    exit(0)
}
_ = updater.clearFeedURLFromUserDefaults()
updater.automaticallyChecksForUpdates = false
updater.automaticallyDownloadsUpdates = false
updater.checkForUpdates()
let deadline = Date().addingTimeInterval(25)
while !driver.finished && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
}
print(driver.outcome)
'''


class RezaUpdaterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory(prefix="reza-updater-tests-")
        cls.addClassCleanup(cls.build.cleanup)
        folder = Path(cls.build.name)
        cls.framework = framework_path()
        source = folder / "harness.swift"
        source.write_text(HARNESS)
        cls.binary = folder / "reza-updater-harness"
        result = subprocess.run(
            [
                "xcrun", "swiftc", "-O",
                "-module-cache-path", str(folder / "modules"),
                "-F", str(cls.framework.parent),
                "-framework", "Sparkle",
                "-Xlinker", "-rpath", "-Xlinker", str(cls.framework.parent),
                str(source), "-o", str(cls.binary),
            ],
            capture_output=True,
            text=True,
        )
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)

    def make_app(self, root: Path, version: str, bundle_id: str, sign: bool = True) -> Path:
        app = root / "Reza.app"
        contents = app / "Contents"
        macos = contents / "MacOS"
        frameworks = contents / "Frameworks"
        macos.mkdir(parents=True)
        frameworks.mkdir(parents=True)
        executable = macos / "Reza"
        shutil.copy2(self.binary, executable)
        shutil.copytree(self.framework, frameworks / "Sparkle.framework", symlinks=True)
        plist = {
            "CFBundleIdentifier": bundle_id,
            "CFBundleExecutable": "Reza",
            "CFBundleName": "Reza",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "13.5.0",
            "CFBundleVersion": version,
        }
        (contents / "Info.plist").write_bytes(plistlib.dumps(plist))
        if sign:
            for target in [frameworks / "Sparkle.framework", app]:
                signed = subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(target)], capture_output=True, text=True)
                self.assertEqual(signed.returncode, 0, signed.stdout + signed.stderr)
        return app

    def run_harness(self, app: Path, mode: str, feed_url: str, archive: Path | None = None) -> str:
        home = app.parent / "home"
        home.mkdir(exist_ok=True)
        cmd = [str(app / "Contents/MacOS/Reza"), mode, str(app), feed_url]
        if archive is not None:
            cmd.append(str(archive))
        result = subprocess.run(
            cmd,
            env=dict(os.environ, CFFIXED_USER_HOME=str(home)),
            capture_output=True,
            text=True,
            timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout.strip()

    def write_appcast(self, path: Path, build_version: str, length: int, asset_name: str) -> str:
        xml = f'''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Reza</title><item><title>Reza 13.5.1</title><enclosure url="https://github.com/RegramDev/Regram-macos/releases/download/v13.5.1/{asset_name}" length="{length}" type="application/octet-stream" sparkle:version="{build_version}" sparkle:shortVersionString="13.5.1" /></item></channel></rss>'''
        path.write_text(xml)
        return path.as_uri()

    def test_start_accepts_local_file_feed_without_eddsa_key_and_rejects_http(self):
        with tempfile.TemporaryDirectory(prefix="reza-updater-start-") as tmp:
            root = Path(tmp)
            bundle_id = "app.reza.macos.test." + root.name
            app = self.make_app(root, "283726", bundle_id)
            feed = root / "versions.xml"
            feed_uri = self.write_appcast(feed, "283727", 1024, "Reza-13.5.1-283727-arm64.dmg")
            self.assertEqual(self.run_harness(app, "start", feed_uri), "started")
            http_result = self.run_harness(app, "start", "http://example.invalid/versions.xml")
            self.assertTrue(http_result.startswith("start-error:SUSparkleErrorDomain:1:"), http_result)

    def test_extract_and_validate_adhoc_dmg_without_eddsa_key(self):
        self.maxDiff = None
        tg_updater = Path(tempfile.gettempdir()) / "tg-updater"
        tg_updater.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="reza-updater-dmg-", dir=tg_updater) as tmp:
            root = Path(tmp)
            bundle_id = "app.reza.macos.test." + root.name
            host_dir = root / "host"
            host_dir.mkdir()
            host_app = self.make_app(host_dir, "283726", bundle_id)

            update_dir = root / "update"
            update_dir.mkdir()
            self.make_app(update_dir, "283727", bundle_id)
            dmg = root / "Reza-13.5.1-283727-arm64.dmg"
            subprocess.run(
                ["hdiutil", "create", "-volname", "Reza", "-srcfolder", str(update_dir), "-ov", "-format", "UDZO", str(dmg)],
                check=True,
                capture_output=True,
            )

            feed = root / "versions.xml"
            feed_uri = self.write_appcast(feed, "283727", dmg.stat().st_size, dmg.name)
            outcome = self.run_harness(host_app, "extract", feed_uri, dmg)
            self.assertEqual(outcome, "ready-to-install")

            bad_version_feed = root / "versions-mismatch.xml"
            bad_version_uri = self.write_appcast(bad_version_feed, "283728", dmg.stat().st_size, dmg.name)
            mismatch_outcome = self.run_harness(host_app, "extract", bad_version_uri, dmg)
            self.assertNotEqual(mismatch_outcome, "ready-to-install")

            bad_size_feed = root / "versions-size.xml"
            bad_size_uri = self.write_appcast(bad_size_feed, "283727", dmg.stat().st_size + 1, dmg.name)
            size_outcome = self.run_harness(host_app, "extract", bad_size_uri, dmg)
            self.assertNotEqual(size_outcome, "ready-to-install")


if __name__ == "__main__":
    unittest.main()
