import test from "node:test";
import assert from "node:assert/strict";
import worker, {
  normalizeGitHubRelease,
  normalizeMacOSGitHubRelease,
  buildAltStoreSource,
  buildUpdateFallbackPayload,
  buildMacOSUpdateFallbackPayload,
  buildMacOSAppcastXML,
  validateIOSDownloadParams,
  validateMacOSDownloadParams,
} from "./worker.mjs";

const HASH_A = "a".repeat(64);
const HASH_B = "b".repeat(64);

function makeRawIOSRelease(overrides = {}) {
  return {
    tag_name: "v13.5-b34673",
    name: "Reza 13.5 (b34673)",
    draft: false,
    prerelease: false,
    published_at: "2026-12-19T13:54:19Z",
    body: "Fix bugs and improve ReSieve",
    assets: [
      {
        name: "Reza-13.5-b34673.ipa",
        size: 133504751,
        digest: `sha256:${HASH_A}`,
        browser_download_url:
          "https://github.com/RegramDev/Regram-ios/releases/download/v13.5-b34673/Reza-13.5-b34673.ipa",
      },
    ],
    ...overrides,
  };
}

function makeRawMacOSRelease(overrides = {}) {
  return {
    tag_name: "v13.5.0-283728",
    name: "Reza for macOS 13.5.0 (283728)",
    draft: false,
    prerelease: false,
    published_at: "2026-12-14T13:00:15Z",
    body: "macOS release notes",
    assets: [
      {
        name: "Reza-13.5.0-283728-arm64.dmg",
        size: 176442576,
        state: "uploaded",
        digest: `sha256:${HASH_A}`,
        browser_download_url:
          "https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283728/Reza-13.5.0-283728-arm64.dmg",
      },
      {
        name: "Reza-13.5.0-283728-x86_64.dmg",
        size: 189977485,
        state: "uploaded",
        digest: `sha256:${HASH_B}`,
        browser_download_url:
          "https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283728/Reza-13.5.0-283728-x86_64.dmg",
      },
      {
        name: "SHA256SUMS.txt",
        size: 191,
        state: "uploaded",
        digest: `sha256:${"c".repeat(64)}`,
        browser_download_url:
          "https://github.com/RegramDev/Regram-macos/releases/download/v13.5.0-283728/SHA256SUMS.txt",
      },
    ],
    ...overrides,
  };
}

test("normalizeGitHubRelease and normalizeMacOSGitHubRelease validate tags, assets, and reject drafts", () => {
  const ios = normalizeGitHubRelease(makeRawIOSRelease());
  assert.equal(ios.tag, "v13.5-b34673");
  assert.equal(ios.build, 34673);
  assert.equal(normalizeGitHubRelease(makeRawIOSRelease({ draft: true })), null);

  const mac = normalizeMacOSGitHubRelease(makeRawMacOSRelease());
  assert.equal(mac.tag, "v13.5.0-283728");
  assert.equal(mac.version, "13.5.0");
  assert.equal(mac.build, 283728);
  assert.equal(mac.assets.length, 2);
  assert.equal(mac.assets[0].arch, "arm64");
  assert.equal(mac.assets[1].arch, "x86_64");
  assert.equal(normalizeMacOSGitHubRelease(makeRawMacOSRelease({ prerelease: true })), null);
  assert.equal(normalizeMacOSGitHubRelease(makeRawMacOSRelease({ tag_name: "v13.5.0-999999" })), null);
});

test("macOS fallback JSON and appcast XML emit valid schemas", () => {
  const mac = normalizeMacOSGitHubRelease(makeRawMacOSRelease());
  const snapshot = {
    syncedAt: "2026-12-20T00:00:00Z",
    syncedAtMs: Date.now(),
    source: "github-api",
    releases: [mac],
  };

  const payload = buildMacOSUpdateFallbackPayload(snapshot, "https://reza.vki.im");
  assert.equal(payload.tag_name, "v13.5.0-283728");
  assert.equal(payload.assets.length, 2);
  assert.equal(payload.assets[0].state, "uploaded");
  assert.equal(payload.assets[0].digest, `sha256:${HASH_A}`);
  assert.equal(
    payload.assets[0].fallback_download_url,
    "https://reza.vki.im/macos/download/v13.5.0-283728/Reza-13.5.0-283728-arm64.dmg"
  );
  assert.equal(
    payload.assets[1].fallback_download_url,
    "https://reza.vki.im/macos/download/v13.5.0-283728/Reza-13.5.0-283728-x86_64.dmg"
  );

  const xml = buildMacOSAppcastXML(snapshot, "https://reza.vki.im", "x86_64");
  assert.ok(xml.includes("Reza-13.5.0-283728-x86_64.dmg"));
  assert.ok(xml.includes('sparkle:version="283728"'));
});

test("download param validation rejects traversal and mismatched builds", () => {
  assert.equal(validateIOSDownloadParams("v13.5-b34673", "Reza-13.5-b34673.ipa"), true);
  assert.equal(validateIOSDownloadParams("v13.5-b34673", "evil.ipa"), false);
  assert.equal(validateMacOSDownloadParams("v13.5.0-283728", "Reza-13.5.0-283728-arm64.dmg"), true);
  assert.equal(validateMacOSDownloadParams("v13.5.0-283728", "Reza-13.5.0-283727-arm64.dmg"), false);
  assert.equal(validateMacOSDownloadParams("v13.5.0-283728", "SHA256SUMS.txt"), false);
});

test("worker serves both iOS and macOS endpoints cleanly from KV snapshots", async () => {
  const iosSnapshot = {
    syncedAt: "2026-12-20T00:00:00Z",
    syncedAtMs: Date.now(),
    source: "github-api",
    releases: [normalizeGitHubRelease(makeRawIOSRelease())],
  };
  const macSnapshot = {
    syncedAt: "2026-12-20T00:00:00Z",
    syncedAtMs: Date.now(),
    source: "github-api",
    releases: [normalizeMacOSGitHubRelease(makeRawMacOSRelease())],
  };
  const env = {
    REZA_SOURCE_KV: {
      async get(key) {
        if (key === "releases_snapshot_v1") return iosSnapshot;
        if (key === "macos_releases_snapshot_v1") return macSnapshot;
        return null;
      },
      async put() {},
    },
  };

  const iosSrc = await worker.fetch(new Request("https://reza.vki.im/source.json"), env, { waitUntil() {} });
  assert.equal(iosSrc.status, 200);
  const iosSrcJson = await iosSrc.json();
  assert.equal(iosSrcJson.apps[0].versions[0].buildVersion, "34673");

  const iosUpd = await worker.fetch(new Request("https://reza.vki.im/update/latest.json"), env, { waitUntil() {} });
  assert.equal(iosUpd.status, 200);

  const macUpd = await worker.fetch(new Request("https://reza.vki.im/macos/update/latest.json"), env, { waitUntil() {} });
  assert.equal(macUpd.status, 200);
  const macUpdJson = await macUpd.json();
  assert.equal(macUpdJson.tag_name, "v13.5.0-283728");
  assert.equal(macUpdJson.assets.length, 2);

  const macBadDownload = await worker.fetch(
    new Request("https://reza.vki.im/macos/download/v13.5.0-283728/evil.dmg"),
    env,
    { waitUntil() {} }
  );
  assert.equal(macBadDownload.status, 400);

  const macLatestRedirect = await worker.fetch(
    new Request("https://reza.vki.im/macos/download/latest?arch=x86_64"),
    env,
    { waitUntil() {} }
  );
  assert.equal(macLatestRedirect.status, 302);
  assert.equal(
    macLatestRedirect.headers.get("location"),
    "https://reza.vki.im/macos/download/v13.5.0-283728/Reza-13.5.0-283728-x86_64.dmg"
  );

  const health = await worker.fetch(new Request("https://reza.vki.im/health"), env, { waitUntil() {} });
  assert.equal(health.status, 200);
  const healthJson = await health.json();
  assert.equal(healthJson.latestTag, "v13.5-b34673");
  assert.equal(healthJson.macos.latestTag, "v13.5.0-283728");

  const home = await worker.fetch(new Request("https://reza.vki.im/"), env, { waitUntil() {} });
  assert.equal(home.status, 200);
  const html = await home.text();
  assert.ok(html.includes("Reza for macOS"));
  assert.ok(html.includes("Reza for iOS"));
  assert.ok(html.includes("/macos/download/latest?arch=arm64"));
});
