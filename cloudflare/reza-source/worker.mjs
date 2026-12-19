const IOS_REPO = "RegramDev/Regram-ios";
const IOS_API_RELEASES = `https://api.github.com/repos/${IOS_REPO}/releases?per_page=15`;
const IOS_RELEASES_ATOM = `https://github.com/${IOS_REPO}/releases.atom`;
const IOS_LATEST_URL = `https://github.com/${IOS_REPO}/releases/latest`;
const GITHUB_RAW_ICON =
  `https://raw.githubusercontent.com/${IOS_REPO}/master/Reza/RGBranding/AppIcons.xcassets/RGCatFluffyMint.appiconset/RGCatFluffyMint-light.png`;

const MACOS_REPO = "RegramDev/Regram-macos";
const MACOS_API_RELEASES = `https://api.github.com/repos/${MACOS_REPO}/releases?per_page=15`;
const MACOS_RELEASES_ATOM = `https://github.com/${MACOS_REPO}/releases.atom`;
const MACOS_LATEST_URL = `https://github.com/${MACOS_REPO}/releases/latest`;

const IOS_RELEASE_TAG_RE = /^v([0-9]+(?:\.[0-9]+){1,3})-b([1-9][0-9]*)$/;
const IPA_FILENAME_RE = /^(Reza|Regram)-([0-9]+(?:\.[0-9]+){1,3})-b([1-9][0-9]*)\.ipa$/;
const MACOS_RELEASE_TAG_RE = /^v(?:([0-9]+(?:\.[0-9]+)*)-)?([1-9][0-9]*)$/;
const MACOS_ASSET_FILENAME_RE = /^Reza-([0-9]+(?:\.[0-9]+)*)-([1-9][0-9]*)-(arm64|x86_64|universal)\.(dmg|zip)$/i;
const SHA256_HEX_RE = /^[0-9a-f]{64}$/;

const MAX_IPA_SIZE = 256 * 1024 * 1024;
const MAX_MACOS_ASSET_SIZE = 512 * 1024 * 1024;
const IOS_SNAPSHOT_KV_KEY = "releases_snapshot_v1";
const MACOS_SNAPSHOT_KV_KEY = "macos_releases_snapshot_v1";
const SNAPSHOT_TTL_MS = 10 * 60 * 1000;

const APP_BUNDLE_ID = "app.swiftgram.ios";
const SOURCE_IDENTIFIER = "dev.regram.reza.source";
const TINT_COLOR = "#26A5E4";

const APP_PERMISSIONS = {
  entitlements: [
    { name: "get-task-allow" },
    { name: "com.apple.security.application-groups" },
    { name: "aps-environment" },
    { name: "keychain-access-groups" },
    { name: "com.apple.developer.usernotifications.communication" },
    { name: "com.apple.developer.usernotifications.filtering" },
  ],
  privacy: [
    {
      name: "Camera",
      usageDescription: "We need this so that you can take and share photos and videos.",
    },
    {
      name: "Contacts",
      usageDescription:
        "Reza stores your contacts heavily encrypted in the Telegram cloud to let you connect with your friends across all your devices.",
    },
    {
      name: "FaceID",
      usageDescription: "You can use Face ID to unlock the app.",
    },
    {
      name: "LocationAlways",
      usageDescription:
        "When you send your location to your friends, Reza needs access to show them a map. You also need this to send locations from an Apple Watch.",
    },
    {
      name: "LocationWhenInUse",
      usageDescription:
        "When you send your location to your friends, Reza needs access to show them a map.",
    },
    {
      name: "Microphone",
      usageDescription:
        "We need this so that you can record and share voice messages and videos with sound.",
    },
    {
      name: "Motion",
      usageDescription:
        "When you send your location to your friends, Reza needs access to show them a map.",
    },
    {
      name: "PhotoLibraryAdd",
      usageDescription:
        "We need this so that you can share photos and videos from your photo library.",
    },
    {
      name: "PhotoLibrary",
      usageDescription:
        "We need this so that you can share photos and videos from your photo library.",
    },
    {
      name: "Siri",
      usageDescription: "You can use Siri to send messages.",
    },
    {
      name: "SpeechRecognition",
      usageDescription: "We need this to transcribe audio messages on your request.",
    },
  ],
};

function compareVersions(a, b) {
  const pa = a.version.split(".").map((n) => Number.parseInt(n, 10) || 0);
  const pb = b.version.split(".").map((n) => Number.parseInt(n, 10) || 0);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i++) {
    const va = pa[i] || 0;
    const vb = pb[i] || 0;
    if (va !== vb) return vb - va;
  }
  return b.build - a.build;
}

function compareMacOSAssets(a, b) {
  if (a.format !== b.format) return a.format === "dmg" ? -1 : 1;
  const order = { arm64: 0, x86_64: 1, universal: 2 };
  const ao = order[a.arch] ?? 9;
  const bo = order[b.arch] ?? 9;
  if (ao !== bo) return ao - bo;
  return a.name.localeCompare(b.name);
}

function escapeXml(value) {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&apos;");
}

function escapeHtml(value) {
  return escapeXml(value);
}

export function normalizeGitHubRelease(raw) {
  if (!raw || raw.draft || raw.prerelease || typeof raw.tag_name !== "string") {
    return null;
  }
  const tagMatch = IOS_RELEASE_TAG_RE.exec(raw.tag_name);
  if (!tagMatch || !Array.isArray(raw.assets)) return null;
  const [, tagVersion, tagBuildStr] = tagMatch;
  const tagBuild = Number.parseInt(tagBuildStr, 10);

  const candidates = raw.assets.filter((asset) => {
    if (!asset || typeof asset.name !== "string") return false;
    const m = IPA_FILENAME_RE.exec(asset.name);
    if (!m) return false;
    return m[2] === tagVersion && Number.parseInt(m[3], 10) === tagBuild;
  });
  if (candidates.length !== 1) return null;

  const asset = candidates[0];
  const digest = typeof asset.digest === "string" ? asset.digest : "";
  if (!digest.startsWith("sha256:")) return null;
  const sha256 = digest.slice(7).toLowerCase();
  if (!SHA256_HEX_RE.test(sha256)) return null;

  const size = Number(asset.size);
  if (!Number.isInteger(size) || size <= 0 || size > MAX_IPA_SIZE) return null;

  const expectedDownloadURL = `https://github.com/${IOS_REPO}/releases/download/${raw.tag_name}/${asset.name}`;
  if (asset.browser_download_url !== expectedDownloadURL) return null;

  return {
    tag: raw.tag_name,
    name: typeof raw.name === "string" && raw.name.trim() ? raw.name.trim() : `Reza ${tagVersion} (b${tagBuild})`,
    version: tagVersion,
    build: tagBuild,
    filename: asset.name,
    size,
    sha256,
    publishedAt: typeof raw.published_at === "string" ? raw.published_at : new Date().toISOString(),
    notes: typeof raw.body === "string" ? raw.body.slice(0, 12000) : "",
    githubDownloadURL: expectedDownloadURL,
    releaseURL: `https://github.com/${IOS_REPO}/releases/tag/${raw.tag_name}`,
  };
}

export function normalizeMacOSGitHubRelease(raw) {
  if (!raw || raw.draft || raw.prerelease || typeof raw.tag_name !== "string") {
    return null;
  }
  const tagMatch = MACOS_RELEASE_TAG_RE.exec(raw.tag_name);
  if (!tagMatch || !Array.isArray(raw.assets)) return null;
  const [, tagVersion, tagBuildStr] = tagMatch;
  const tagBuild = Number.parseInt(tagBuildStr, 10);

  const normalizedAssets = [];
  const seenNames = new Set();
  for (const asset of raw.assets) {
    if (!asset || typeof asset.name !== "string") continue;
    if (asset.state && asset.state !== "uploaded") continue;
    const m = MACOS_ASSET_FILENAME_RE.exec(asset.name);
    if (!m) continue;
    const version = m[1];
    const build = Number.parseInt(m[2], 10);
    const arch = m[3].toLowerCase();
    const format = m[4].toLowerCase();
    if (build !== tagBuild) continue;
    if (tagVersion && version !== tagVersion) continue;

    const digest = typeof asset.digest === "string" ? asset.digest : "";
    if (!digest.startsWith("sha256:")) continue;
    const sha256 = digest.slice(7).toLowerCase();
    if (!SHA256_HEX_RE.test(sha256)) continue;

    const size = Number(asset.size);
    if (!Number.isInteger(size) || size <= 0 || size > MAX_MACOS_ASSET_SIZE) continue;

    const expectedDownloadURL = `https://github.com/${MACOS_REPO}/releases/download/${raw.tag_name}/${asset.name}`;
    if (asset.browser_download_url !== expectedDownloadURL) continue;
    if (seenNames.has(asset.name)) continue;
    seenNames.add(asset.name);

    normalizedAssets.push({
      name: asset.name,
      version,
      build,
      arch,
      format,
      size,
      sha256,
      githubDownloadURL: expectedDownloadURL,
    });
  }

  if (normalizedAssets.length === 0) return null;
  normalizedAssets.sort(compareMacOSAssets);

  const releaseVersion = tagVersion || normalizedAssets[0].version;
  return {
    tag: raw.tag_name,
    name:
      typeof raw.name === "string" && raw.name.trim()
        ? raw.name.trim()
        : `Reza for macOS ${releaseVersion} (${tagBuild})`,
    version: releaseVersion,
    build: tagBuild,
    publishedAt: typeof raw.published_at === "string" ? raw.published_at : new Date().toISOString(),
    notes: typeof raw.body === "string" ? raw.body.slice(0, 12000) : "",
    releaseURL: `https://github.com/${MACOS_REPO}/releases/tag/${raw.tag_name}`,
    assets: normalizedAssets,
  };
}

function githubHeaders(env, repo, extra = {}) {
  const headers = {
    "User-Agent": `RezaSourceWorker/1.1 (+https://github.com/${repo})`,
    Accept: "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    ...extra,
  };
  if (env && env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
  }
  return headers;
}

function decodeXmlEntities(str) {
  return str
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(Number.parseInt(hex, 16)))
    .replace(/&#([0-9]+);/g, (_, dec) => String.fromCodePoint(Number.parseInt(dec, 10)));
}

function htmlToPlainNotes(html) {
  return decodeXmlEntities(
    html
      .replace(/<\/(p|div|li|h[1-6]|tr)>/gi, "\n")
      .replace(/<br\s*\/?>/gi, "\n")
      .replace(/<li[^>]*>/gi, "• ")
      .replace(/<[^>]+>/g, "")
  )
    .replace(/\n{3,}/g, "\n\n")
    .trim()
    .slice(0, 12000);
}

async function resolveIOSTagAsset(tag, meta = {}) {
  const tagMatch = IOS_RELEASE_TAG_RE.exec(tag);
  if (!tagMatch) return null;
  const [, version, buildStr] = tagMatch;
  const build = Number.parseInt(buildStr, 10);

  for (const prefix of ["Reza", "Regram"]) {
    const filename = `${prefix}-${version}-b${build}.ipa`;
    const base = `https://github.com/${IOS_REPO}/releases/download/${tag}`;
    const [shaResp, headResp] = await Promise.all([
      fetch(`${base}/${filename}.sha256`, { headers: { "User-Agent": "RezaSourceWorker/1.1" } }),
      fetch(`${base}/${filename}`, { method: "HEAD", headers: { "User-Agent": "RezaSourceWorker/1.1" } }),
    ]);
    if (!shaResp.ok || !headResp.ok) continue;
    const shaText = (await shaResp.text()).trim();
    const hashToken = shaText.split(/\s+/)[0]?.toLowerCase() || "";
    const size = Number.parseInt(headResp.headers.get("content-length") || "0", 10);
    if (!SHA256_HEX_RE.test(hashToken) || !Number.isInteger(size) || size <= 0 || size > MAX_IPA_SIZE) {
      continue;
    }
    return {
      tag,
      name: meta.name || `Reza ${version} (b${build})`,
      version,
      build,
      filename,
      size,
      sha256: hashToken,
      publishedAt:
        meta.publishedAt ||
        (headResp.headers.get("last-modified")
          ? new Date(headResp.headers.get("last-modified")).toISOString()
          : new Date().toISOString()),
      notes: meta.notes || `Reza ${version} (b${build})`,
      githubDownloadURL: `${base}/${filename}`,
      releaseURL: `https://github.com/${IOS_REPO}/releases/tag/${tag}`,
    };
  }
  return null;
}

async function resolveMacOSTagAssets(tag, meta = {}) {
  const tagMatch = MACOS_RELEASE_TAG_RE.exec(tag);
  if (!tagMatch) return null;
  const [, tagVersion, buildStr] = tagMatch;
  const tagBuild = Number.parseInt(buildStr, 10);
  const base = `https://github.com/${MACOS_REPO}/releases/download/${tag}`;

  const sumsResp = await fetch(`${base}/SHA256SUMS.txt`, {
    headers: { "User-Agent": "RezaSourceWorker/1.1" },
  });
  if (!sumsResp.ok) return null;
  const sumsText = await sumsResp.text();
  const entries = [];
  for (const rawLine of sumsText.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    const match = /^([0-9a-fA-F]{64})\s+\*?(.+)$/.exec(line);
    if (!match) continue;
    const sha256 = match[1].toLowerCase();
    const filename = match[2].trim();
    const assetMatch = MACOS_ASSET_FILENAME_RE.exec(filename);
    if (!assetMatch) continue;
    const version = assetMatch[1];
    const build = Number.parseInt(assetMatch[2], 10);
    if (build !== tagBuild) continue;
    if (tagVersion && version !== tagVersion) continue;
    entries.push({
      name: filename,
      version,
      build,
      arch: assetMatch[3].toLowerCase(),
      format: assetMatch[4].toLowerCase(),
      sha256,
    });
  }
  if (entries.length === 0) return null;

  let lastModified = "";
  const resolved = await Promise.all(
    entries.map(async (entry) => {
      const githubDownloadURL = `${base}/${entry.name}`;
      const headResp = await fetch(githubDownloadURL, {
        method: "HEAD",
        headers: { "User-Agent": "RezaSourceWorker/1.1" },
      });
      if (!headResp.ok) return null;
      const size = Number.parseInt(headResp.headers.get("content-length") || "0", 10);
      if (!Number.isInteger(size) || size <= 0 || size > MAX_MACOS_ASSET_SIZE) return null;
      const lm = headResp.headers.get("last-modified");
      if (lm && !lastModified) lastModified = lm;
      return { ...entry, size, githubDownloadURL };
    })
  );

  const assets = resolved.filter(Boolean).sort(compareMacOSAssets);
  if (assets.length === 0) return null;
  const version = tagVersion || assets[0].version;
  return {
    tag,
    name: meta.name || `Reza for macOS ${version} (${tagBuild})`,
    version,
    build: tagBuild,
    publishedAt:
      meta.publishedAt || (lastModified ? new Date(lastModified).toISOString() : new Date().toISOString()),
    notes: meta.notes || `Reza for macOS ${version} (${tagBuild})`,
    releaseURL: `https://github.com/${MACOS_REPO}/releases/tag/${tag}`,
    assets,
  };
}

async function fetchReleasesViaAtomFallback({ atomURL, latestURL, tagRegex, resolveTag, hasValidCached }, existingSnapshot) {
  const existingByTag = new Map((existingSnapshot?.releases || []).map((r) => [r.tag, r]));
  const atomResp = await fetch(atomURL, {
    headers: { "User-Agent": "RezaSourceWorker/1.1", Accept: "application/atom+xml, application/xml" },
  });
  if (atomResp.ok) {
    const xml = await atomResp.text();
    const entries = [...xml.matchAll(/<entry>([\s\S]*?)<\/entry>/g)].slice(0, 8);
    const parsed = [];
    for (const match of entries) {
      const block = match[1];
      const hrefMatch = /<link[^>]+href="([^"]*\/releases\/tag\/([^"]+))"/i.exec(block);
      if (!hrefMatch) continue;
      const tag = decodeXmlEntities(hrefMatch[2]).trim();
      if (!tagRegex.test(tag)) continue;
      const titleMatch = /<title[^>]*>([\s\S]*?)<\/title>/i.exec(block);
      const updatedMatch = /<updated[^>]*>([\s\S]*?)<\/updated>/i.exec(block);
      const contentMatch = /<content[^>]*>([\s\S]*?)<\/content>/i.exec(block);
      const name = titleMatch ? decodeXmlEntities(titleMatch[1]).trim() : "";
      const publishedAt = updatedMatch ? decodeXmlEntities(updatedMatch[1]).trim() : "";
      const notes = contentMatch ? htmlToPlainNotes(decodeXmlEntities(contentMatch[1])) : "";

      const cached = existingByTag.get(tag);
      if (cached && hasValidCached(cached)) {
        parsed.push({
          ...cached,
          name: name || cached.name,
          publishedAt: publishedAt || cached.publishedAt,
          notes: notes || cached.notes,
        });
      } else {
        const resolved = await resolveTag(tag, { name, publishedAt, notes });
        if (resolved) parsed.push(resolved);
      }
    }
    if (parsed.length > 0) {
      return parsed.sort(compareVersions);
    }
  }

  const latestResp = await fetch(latestURL, {
    redirect: "manual",
    headers: { "User-Agent": "RezaSourceWorker/1.1" },
  });
  const location = latestResp.headers.get("location") || "";
  const tagIdx = location.lastIndexOf("/releases/tag/");
  if (tagIdx === -1) return [];
  const tag = location.slice(tagIdx + "/releases/tag/".length).split(/[?#]/)[0];
  const resolved = await resolveTag(tag);
  return resolved ? [resolved] : [];
}

async function syncPlatformReleases(config, env, existingSnapshot) {
  const now = Date.now();
  const extraHeaders = {};
  if (existingSnapshot?.etag) {
    extraHeaders["If-None-Match"] = existingSnapshot.etag;
  }

  let apiResp;
  try {
    apiResp = await fetch(config.apiURL, {
      headers: githubHeaders(env, config.repo, extraHeaders),
    });
  } catch (err) {
    console.log(JSON.stringify({ event: "github_api_error", platform: config.platform, message: String(err) }));
    apiResp = null;
  }

  if (apiResp && apiResp.status === 304 && existingSnapshot?.releases?.length) {
    const refreshed = {
      ...existingSnapshot,
      syncedAt: new Date(now).toISOString(),
      syncedAtMs: now,
      source: "github-api-304",
    };
    if (env.REZA_SOURCE_KV) {
      await env.REZA_SOURCE_KV.put(config.kvKey, JSON.stringify(refreshed));
    }
    return refreshed;
  }

  if (apiResp && apiResp.ok) {
    const rawList = await apiResp.json();
    const releases = Array.isArray(rawList)
      ? rawList.map(config.normalize).filter(Boolean).sort(compareVersions)
      : [];
    if (releases.length > 0) {
      const snapshot = {
        etag: apiResp.headers.get("etag") || null,
        syncedAt: new Date(now).toISOString(),
        syncedAtMs: now,
        source: "github-api",
        releases,
      };
      if (env.REZA_SOURCE_KV) {
        await env.REZA_SOURCE_KV.put(config.kvKey, JSON.stringify(snapshot));
      }
      return snapshot;
    }
  }

  try {
    const fallbackReleases = await fetchReleasesViaAtomFallback(config, existingSnapshot);
    if (fallbackReleases.length > 0) {
      const byTag = new Map((existingSnapshot?.releases || []).map((r) => [r.tag, r]));
      for (const rel of fallbackReleases) byTag.set(rel.tag, rel);
      const merged = [...byTag.values()].sort(compareVersions);
      const snapshot = {
        etag: existingSnapshot?.etag || null,
        syncedAt: new Date(now).toISOString(),
        syncedAtMs: now,
        source: "github-atom-fallback",
        releases: merged.slice(0, 15),
      };
      if (env.REZA_SOURCE_KV) {
        await env.REZA_SOURCE_KV.put(config.kvKey, JSON.stringify(snapshot));
      }
      return snapshot;
    }
  } catch (err) {
    console.log(JSON.stringify({ event: "atom_fallback_error", platform: config.platform, message: String(err) }));
  }

  if (existingSnapshot?.releases?.length) {
    return { ...existingSnapshot, stale: true };
  }
  return null;
}

const IOS_PLATFORM = {
  platform: "ios",
  repo: IOS_REPO,
  apiURL: IOS_API_RELEASES,
  atomURL: IOS_RELEASES_ATOM,
  latestURL: IOS_LATEST_URL,
  kvKey: IOS_SNAPSHOT_KV_KEY,
  tagRegex: IOS_RELEASE_TAG_RE,
  normalize: normalizeGitHubRelease,
  resolveTag: resolveIOSTagAsset,
  hasValidCached: (cached) => Boolean(cached.sha256 && cached.size > 0),
};

const MACOS_PLATFORM = {
  platform: "macos",
  repo: MACOS_REPO,
  apiURL: MACOS_API_RELEASES,
  atomURL: MACOS_RELEASES_ATOM,
  latestURL: MACOS_LATEST_URL,
  kvKey: MACOS_SNAPSHOT_KV_KEY,
  tagRegex: MACOS_RELEASE_TAG_RE,
  normalize: normalizeMacOSGitHubRelease,
  resolveTag: resolveMacOSTagAssets,
  hasValidCached: (cached) => Array.isArray(cached.assets) && cached.assets.length > 0,
};

async function getPlatformSnapshot(config, env, ctx, forceRefresh = false) {
  let existing = null;
  if (env.REZA_SOURCE_KV) {
    try {
      existing = await env.REZA_SOURCE_KV.get(config.kvKey, { type: "json" });
    } catch {
      existing = null;
    }
  }

  const age = existing?.syncedAtMs ? Date.now() - existing.syncedAtMs : Number.POSITIVE_INFINITY;
  if (!forceRefresh && existing?.releases?.length && age < SNAPSHOT_TTL_MS) {
    return existing;
  }

  if (!forceRefresh && existing?.releases?.length) {
    if (ctx && typeof ctx.waitUntil === "function") {
      ctx.waitUntil(syncPlatformReleases(config, env, existing));
    }
    return existing;
  }

  return syncPlatformReleases(config, env, existing);
}

export function buildAltStoreSource(snapshot, origin) {
  const iconURL = `${origin}/assets/icon.png`;
  const versions = snapshot.releases.map((rel) => ({
    version: rel.version,
    buildVersion: String(rel.build),
    date: rel.publishedAt,
    localizedDescription: rel.notes || `Reza ${rel.version} (b${rel.build})`,
    downloadURL: `${origin}/download/${rel.tag}/${rel.filename}`,
    size: rel.size,
    sha256: rel.sha256,
    minOSVersion: "15.0",
  }));

  const latest = versions[0];
  const news = snapshot.releases.slice(0, 5).map((rel) => {
    const firstLine = (rel.notes || "")
      .split(/\r?\n/)
      .map((l) => l.replace(/^#+\s*/, "").replace(/^[-*]\s*/, "").trim())
      .find((l) => l.length > 0);
    return {
      title: rel.name,
      identifier: `reza-${rel.tag.toLowerCase()}`,
      caption: (firstLine || `Reza ${rel.version} (b${rel.build}) 现已发布`).slice(0, 180),
      date: rel.publishedAt,
      tintColor: TINT_COLOR,
      appID: APP_BUNDLE_ID,
      url: rel.releaseURL,
      notify: false,
    };
  });

  return {
    name: "Reza",
    identifier: SOURCE_IDENTIFIER,
    subtitle: "基于 Telegram iOS 的开源增强客户端",
    description:
      "Reza 官方 AltStore / SideStore 软件源，自动同步 GitHub Releases 正式版。内置 ReSieve 端侧广告过滤、隐私防撤回、多引擎 AI 翻译与语音识别、深度外观定制与应用内更新。",
    iconURL,
    website: `https://github.com/${IOS_REPO}`,
    tintColor: TINT_COLOR,
    featuredApps: [APP_BUNDLE_ID],
    apps: [
      {
        name: "Reza",
        bundleIdentifier: APP_BUNDLE_ID,
        developerName: "RegramDev",
        subtitle: "端侧广告过滤 · 隐私防撤回 · AI 翻译 · 深度定制",
        localizedDescription:
          "Reza 是基于 Telegram iOS 源码维护的开源第三方客户端。\n\n核心特性：\n• ReSieve 端侧语义广告过滤与关键词/正则规则\n• 全局与单会话防撤回、撤回记录、编辑历史与幽灵模式\n• 多后端 AI 翻译、消息总结与语音转文字\n• 深度外观与底栏定制、多字体导入与可控 DNS/DoH 网络策略\n• 应用内自动更新（支持证书本地重签与 TrollStore）",
        iconURL,
        tintColor: TINT_COLOR,
        category: "social",
        version: latest.version,
        versionDate: latest.date,
        versionDescription: latest.localizedDescription,
        downloadURL: latest.downloadURL,
        size: latest.size,
        versions,
        appPermissions: APP_PERMISSIONS,
      },
    ],
    news,
  };
}

export function buildUpdateFallbackPayload(snapshot, origin) {
  const latest = snapshot.releases[0];
  return {
    tag_name: latest.tag,
    name: latest.name,
    draft: false,
    prerelease: false,
    published_at: latest.publishedAt,
    body: latest.notes,
    assets: [
      {
        name: latest.filename,
        size: latest.size,
        digest: `sha256:${latest.sha256}`,
        browser_download_url: latest.githubDownloadURL,
        fallback_download_url: `${origin}/download/${latest.tag}/${latest.filename}`,
      },
    ],
    synced_at: snapshot.syncedAt,
    source: snapshot.source,
  };
}

export function buildMacOSUpdateFallbackPayload(snapshot, origin) {
  const latest = snapshot.releases[0];
  return {
    tag_name: latest.tag,
    name: latest.name,
    draft: false,
    prerelease: false,
    published_at: latest.publishedAt,
    body: latest.notes,
    assets: latest.assets.map((asset) => ({
      name: asset.name,
      size: asset.size,
      state: "uploaded",
      digest: `sha256:${asset.sha256}`,
      browser_download_url: asset.githubDownloadURL,
      fallback_download_url: `${origin}/macos/download/${latest.tag}/${asset.name}`,
    })),
    synced_at: snapshot.syncedAt,
    source: snapshot.source,
  };
}

export function selectMacOSAsset(release, arch = "arm64") {
  if (!release || !Array.isArray(release.assets) || release.assets.length === 0) return null;
  const normalizedArch = arch === "x86_64" || arch === "intel" ? "x86_64" : "arm64";
  const sorted = [...release.assets].sort(compareMacOSAssets);
  return (
    sorted.find((a) => a.arch === normalizedArch) ||
    sorted.find((a) => a.arch === "universal") ||
    sorted[0]
  );
}

export function buildMacOSAppcastXML(snapshot, origin, arch = "arm64") {
  const items = snapshot.releases
    .slice(0, 10)
    .map((rel) => {
      const asset = selectMacOSAsset(rel, arch);
      if (!asset) return "";
      const downloadURL = `${origin}/macos/download/${rel.tag}/${asset.name}`;
      const description = `<pre>${escapeXml(rel.notes || rel.name)}</pre>`;
      const pubDate = new Date(rel.publishedAt).toUTCString();
      return `<item><title>${escapeXml(`Reza ${rel.version}`)}</title><pubDate>${escapeXml(pubDate)}</pubDate><description>${escapeXml(description)}</description><sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion><enclosure url="${escapeXml(downloadURL)}" length="${asset.size}" type="application/octet-stream" sparkle:version="${rel.build}" sparkle:shortVersionString="${escapeXml(rel.version)}" /></item>`;
    })
    .filter(Boolean)
    .join("");
  return `<?xml version="1.0" encoding="utf-8"?><rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Reza for macOS</title><link>${escapeXml(origin)}</link>${items}</channel></rss>`;
}

export function validateIOSDownloadParams(tag, filename) {
  const tagMatch = IOS_RELEASE_TAG_RE.exec(tag);
  const fileMatch = IPA_FILENAME_RE.exec(filename);
  if (!tagMatch || !fileMatch) return false;
  return tagMatch[1] === fileMatch[2] && tagMatch[2] === fileMatch[3];
}

export function validateMacOSDownloadParams(tag, filename) {
  const tagMatch = MACOS_RELEASE_TAG_RE.exec(tag);
  const fileMatch = MACOS_ASSET_FILENAME_RE.exec(filename);
  if (!tagMatch || !fileMatch) return false;
  if (tagMatch[2] !== fileMatch[2]) return false;
  if (tagMatch[1] && tagMatch[1] !== fileMatch[1]) return false;
  return true;
}

async function streamGitHubDownload(request, repo, tag, filename) {
  const upstreamURL = `https://github.com/${repo}/releases/download/${tag}/${filename}`;
  const reqHeaders = new Headers({
    "User-Agent": "RezaSourceWorker/1.1",
  });
  const range = request.headers.get("range");
  if (range) reqHeaders.set("Range", range);
  const ifRange = request.headers.get("if-range");
  if (ifRange) reqHeaders.set("If-Range", ifRange);

  const upstream = await fetch(upstreamURL, {
    method: request.method === "HEAD" ? "HEAD" : "GET",
    headers: reqHeaders,
    redirect: "follow",
  });

  if (!upstream.ok && upstream.status !== 206) {
    return new Response("Release asset unavailable", { status: upstream.status === 404 ? 404 : 502 });
  }

  const headers = new Headers();
  headers.set("Content-Type", "application/octet-stream");
  headers.set("Content-Disposition", `attachment; filename="${filename}"`);
  headers.set("Cache-Control", "public, max-age=86400, immutable");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Accept-Ranges", upstream.headers.get("accept-ranges") || "bytes");
  for (const key of ["content-length", "content-range", "etag", "last-modified"]) {
    const value = upstream.headers.get(key);
    if (value) headers.set(key, value);
  }

  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: upstream.status,
    headers,
  });
}

async function handleIcon(request) {
  const upstream = await fetch(GITHUB_RAW_ICON, {
    method: request.method === "HEAD" ? "HEAD" : "GET",
    headers: { "User-Agent": "RezaSourceWorker/1.1" },
    cf: { cacheTtl: 86400, cacheEverything: true },
  });
  if (!upstream.ok) {
    return new Response("Icon unavailable", { status: 502 });
  }
  const headers = new Headers({
    "Content-Type": "image/png",
    "Cache-Control": "public, max-age=86400",
    "Access-Control-Allow-Origin": "*",
  });
  const len = upstream.headers.get("content-length");
  if (len) headers.set("Content-Length", len);
  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: 200,
    headers,
  });
}

function formatMB(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return "-";
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function renderLandingHTML(iosSnapshot, macosSnapshot, origin) {
  const iosLatest = iosSnapshot?.releases?.[0];
  const macLatest = macosSnapshot?.releases?.[0];
  const macArm = macLatest ? selectMacOSAsset(macLatest, "arm64") : null;
  const macIntel = macLatest ? selectMacOSAsset(macLatest, "x86_64") : null;

  const sourceURL = `${origin}/source.json`;
  const encodedSource = encodeURIComponent(sourceURL);
  const macUpdateURL = `${origin}/macos/update/latest.json`;

  const iosVersionText = iosLatest ? `${iosLatest.version} (b${iosLatest.build})` : "同步中";
  const iosSizeMB = iosLatest ? formatMB(iosLatest.size) : "-";
  const iosSha = iosLatest ? iosLatest.sha256 : "-";
  const iosPublished = iosLatest ? iosLatest.publishedAt.slice(0, 10) : "-";

  const macVersionText = macLatest ? `${macLatest.version} (${macLatest.build})` : "同步中";
  const macSizeText = macArm ? formatMB(macArm.size) : macIntel ? formatMB(macIntel.size) : "-";
  const macPublished = macLatest ? macLatest.publishedAt.slice(0, 10) : "-";
  const macArmSha = macArm ? macArm.sha256 : "-";
  const macIntelSha = macIntel ? macIntel.sha256 : "-";

  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Reza — 官方更新源与软件源 (iOS &amp; macOS)</title>
  <style>
    :root { color-scheme: light dark; --accent: #26A5E4; --bg: #f6f8fa; --card: #ffffff; --fg: #111827; --muted: #6b7280; --border: #e5e7eb; }
    @media (prefers-color-scheme: dark) { :root { --bg: #0f1115; --card: #171b22; --fg: #f3f4f6; --muted: #9ca3af; --border: #2a313d; } }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif; background: var(--bg); color: var(--fg); line-height: 1.55; padding: 28px 16px; }
    .wrap { max-width: 600px; margin: 0 auto; display: grid; gap: 18px; }
    .card { background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 26px; box-shadow: 0 10px 30px rgba(0,0,0,.06); }
    .head { display: flex; align-items: center; gap: 16px; margin-bottom: 16px; }
    .head img { width: 68px; height: 68px; border-radius: 16px; }
    h1 { margin: 0; font-size: 22px; }
    h2 { margin: 0 0 12px; font-size: 17px; }
    .sub { color: var(--muted); font-size: 13px; margin: 4px 0 0; }
    .meta { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; margin: 14px 0; padding: 12px; border-radius: 12px; background: var(--bg); font-size: 13px; }
    .meta strong { display: block; font-size: 14px; margin-top: 2px; }
    .btns { display: grid; gap: 10px; margin: 16px 0; }
    .btns.two { grid-template-columns: repeat(2, 1fr); }
    @media (max-width: 480px) { .btns.two { grid-template-columns: 1fr; } }
    a.btn { display: block; text-align: center; text-decoration: none; padding: 12px 16px; border-radius: 12px; font-weight: 600; font-size: 14px; }
    a.primary { background: var(--accent); color: #fff; }
    a.secondary { background: var(--bg); color: var(--fg); border: 1px solid var(--border); }
    .code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; background: var(--bg); padding: 10px 12px; border-radius: 10px; word-break: break-all; border: 1px solid var(--border); }
    .foot { margin-top: 14px; color: var(--muted); font-size: 12px; }
    .foot a { color: var(--accent); text-decoration: none; }
  </style>
</head>
<body>
  <div class="wrap">
    <section class="card">
      <div class="head">
        <img src="/assets/icon.png" alt="Reza" />
        <div>
          <h1>Reza 官方更新源</h1>
          <p class="sub">iOS AltStore / SideStore 软件源 · iOS &amp; macOS 自动更新镜像</p>
        </div>
      </div>
      <h2>Reza for macOS</h2>
      <div class="meta">
        <div>最新版本<strong>${escapeHtml(macVersionText)}</strong></div>
        <div>包体大小<strong>${escapeHtml(macSizeText)}</strong></div>
        <div>发布日期<strong>${escapeHtml(macPublished)}</strong></div>
      </div>
      <div class="btns two">
        <a class="btn primary" href="/macos/download/latest?arch=arm64">下载 Apple Silicon (arm64)</a>
        <a class="btn secondary" href="/macos/download/latest?arch=x86_64">下载 Intel (x86_64)</a>
      </div>
      <p class="sub" style="margin-bottom:6px">macOS 备用更新源端点</p>
      <div class="code">${escapeHtml(macUpdateURL)}</div>
      <p class="sub" style="margin:12px 0 6px">arm64 SHA-256</p>
      <div class="code">${escapeHtml(macArmSha)}</div>
      <p class="sub" style="margin:12px 0 6px">x86_64 SHA-256</p>
      <div class="code">${escapeHtml(macIntelSha)}</div>
      <p class="foot">
        端点：<a href="/macos/update/latest.json">/macos/update/latest.json</a> · <a href="/macos/appcast.xml">/macos/appcast.xml</a> · <a href="/health">/health</a><br />
        开源仓库：<a href="https://github.com/${MACOS_REPO}">github.com/${MACOS_REPO}</a>
      </p>
    </section>

    <section class="card">
      <h2>Reza for iOS</h2>
      <div class="meta">
        <div>最新版本<strong>${escapeHtml(iosVersionText)}</strong></div>
        <div>包体大小<strong>${escapeHtml(iosSizeMB)}</strong></div>
        <div>发布日期<strong>${escapeHtml(iosPublished)}</strong></div>
      </div>
      <div class="btns">
        <a class="btn primary" href="altstore://source?url=${encodedSource}">一键添加到 AltStore</a>
        <a class="btn secondary" href="sidestore://source?url=${encodedSource}">一键添加到 SideStore</a>
        <a class="btn secondary" href="/download/latest">下载最新 IPA</a>
      </div>
      <p class="sub" style="margin-bottom:6px">源地址（AltStore / SideStore / Feather）</p>
      <div class="code">${escapeHtml(sourceURL)}</div>
      <p class="sub" style="margin:12px 0 6px">最新包 SHA-256</p>
      <div class="code">${escapeHtml(iosSha)}</div>
      <p class="foot">
        端点：<a href="/source.json">/source.json</a> · <a href="/update/latest.json">/update/latest.json</a> · <a href="/health">/health</a><br />
        开源仓库：<a href="https://github.com/${IOS_REPO}">github.com/${IOS_REPO}</a>
      </p>
    </section>
  </div>
</body>
</html>`;
}

function jsonResponse(data, status = 200, cacheControl = "public, max-age=300, stale-while-revalidate=3600") {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": cacheControl,
      "Access-Control-Allow-Origin": "*",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

function summarizeHealth(snapshot) {
  return {
    ok: Boolean(snapshot?.releases?.length),
    latestTag: snapshot?.releases?.[0]?.tag || null,
    releaseCount: snapshot?.releases?.length || 0,
    syncedAt: snapshot?.syncedAt || null,
    source: snapshot?.source || null,
    stale: Boolean(snapshot?.stale),
  };
}

export default {
  async fetch(request, env, ctx) {
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "Access-Control-Allow-Origin": "*",
          "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
          "Access-Control-Max-Age": "86400",
        },
      });
    }

    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method Not Allowed", { status: 405 });
    }

    const url = new URL(request.url);
    const path = url.pathname;
    const origin = url.origin;

    if (path === "/assets/icon.png") {
      return handleIcon(request);
    }

    if (path === "/download/latest") {
      const snapshot = await getPlatformSnapshot(IOS_PLATFORM, env, ctx);
      const latest = snapshot?.releases?.[0];
      if (!latest) return new Response("No release available", { status: 503 });
      return Response.redirect(`${origin}/download/${latest.tag}/${latest.filename}`, 302);
    }

    if (path.startsWith("/download/")) {
      const parts = path.slice("/download/".length).split("/");
      if (parts.length !== 2) return new Response("Not Found", { status: 404 });
      if (!validateIOSDownloadParams(parts[0], parts[1])) {
        return new Response("Invalid release path", { status: 400 });
      }
      return streamGitHubDownload(request, IOS_REPO, parts[0], parts[1]);
    }

    if (path === "/macos/download/latest") {
      const snapshot = await getPlatformSnapshot(MACOS_PLATFORM, env, ctx);
      const latest = snapshot?.releases?.[0];
      const asset = selectMacOSAsset(latest, url.searchParams.get("arch") || "arm64");
      if (!latest || !asset) return new Response("No release available", { status: 503 });
      return Response.redirect(`${origin}/macos/download/${latest.tag}/${asset.name}`, 302);
    }

    if (path.startsWith("/macos/download/")) {
      const parts = path.slice("/macos/download/".length).split("/");
      if (parts.length !== 2) return new Response("Not Found", { status: 404 });
      if (!validateMacOSDownloadParams(parts[0], parts[1])) {
        return new Response("Invalid release path", { status: 400 });
      }
      return streamGitHubDownload(request, MACOS_REPO, parts[0], parts[1]);
    }

    if (path === "/macos/update/latest.json") {
      const snapshot = await getPlatformSnapshot(MACOS_PLATFORM, env, ctx);
      if (!snapshot || !snapshot.releases?.length) {
        return jsonResponse({ error: "Release metadata temporarily unavailable" }, 503, "no-store");
      }
      return jsonResponse(
        buildMacOSUpdateFallbackPayload(snapshot, origin),
        200,
        "public, max-age=120, stale-while-revalidate=1800"
      );
    }

    if (path === "/macos/appcast.xml") {
      const snapshot = await getPlatformSnapshot(MACOS_PLATFORM, env, ctx);
      if (!snapshot || !snapshot.releases?.length) {
        return new Response("Release metadata temporarily unavailable", { status: 503 });
      }
      const xml = buildMacOSAppcastXML(snapshot, origin, url.searchParams.get("arch") || "arm64");
      return new Response(request.method === "HEAD" ? null : xml, {
        status: 200,
        headers: {
          "Content-Type": "application/xml; charset=utf-8",
          "Cache-Control": "public, max-age=120, stale-while-revalidate=1800",
          "Access-Control-Allow-Origin": "*",
          "X-Content-Type-Options": "nosniff",
        },
      });
    }

    if (path === "/macos/health") {
      const macSnapshot = await getPlatformSnapshot(MACOS_PLATFORM, env, ctx);
      const summary = summarizeHealth(macSnapshot);
      return jsonResponse(summary, summary.ok ? 200 : 503, "no-store");
    }

    if (path === "/health") {
      const [iosSnapshot, macSnapshot] = await Promise.all([
        getPlatformSnapshot(IOS_PLATFORM, env, ctx),
        getPlatformSnapshot(MACOS_PLATFORM, env, ctx),
      ]);
      const iosSummary = summarizeHealth(iosSnapshot);
      const macSummary = summarizeHealth(macSnapshot);
      return jsonResponse(
        {
          ...iosSummary,
          macos: macSummary,
        },
        iosSummary.ok || macSummary.ok ? 200 : 503,
        "no-store"
      );
    }

    if (path === "/source.json" || path === "/altstore.json") {
      const snapshot = await getPlatformSnapshot(IOS_PLATFORM, env, ctx);
      if (!snapshot || !snapshot.releases?.length) {
        return jsonResponse({ error: "Release metadata temporarily unavailable" }, 503, "no-store");
      }
      return jsonResponse(buildAltStoreSource(snapshot, origin));
    }

    if (path === "/update/latest.json") {
      const snapshot = await getPlatformSnapshot(IOS_PLATFORM, env, ctx);
      if (!snapshot || !snapshot.releases?.length) {
        return jsonResponse({ error: "Release metadata temporarily unavailable" }, 503, "no-store");
      }
      return jsonResponse(
        buildUpdateFallbackPayload(snapshot, origin),
        200,
        "public, max-age=120, stale-while-revalidate=1800"
      );
    }

    if (path === "/" || path === "/index.html") {
      const [iosSnapshot, macSnapshot] = await Promise.all([
        getPlatformSnapshot(IOS_PLATFORM, env, ctx),
        getPlatformSnapshot(MACOS_PLATFORM, env, ctx),
      ]);
      if (!iosSnapshot?.releases?.length && !macSnapshot?.releases?.length) {
        return jsonResponse({ error: "Release metadata temporarily unavailable" }, 503, "no-store");
      }
      return new Response(
        request.method === "HEAD" ? null : renderLandingHTML(iosSnapshot, macSnapshot, origin),
        {
          status: 200,
          headers: {
            "Content-Type": "text/html; charset=utf-8",
            "Cache-Control": "public, max-age=300",
          },
        }
      );
    }

    return new Response("Not Found", { status: 404 });
  },

  async scheduled(_controller, env, ctx) {
    const refresh = async (config) => {
      let existing = null;
      if (env.REZA_SOURCE_KV) {
        try {
          existing = await env.REZA_SOURCE_KV.get(config.kvKey, { type: "json" });
        } catch {
          existing = null;
        }
      }
      return syncPlatformReleases(config, env, existing);
    };
    ctx.waitUntil(Promise.all([refresh(IOS_PLATFORM), refresh(MACOS_PLATFORM)]));
  },
};
