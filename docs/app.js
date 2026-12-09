(() => {
  "use strict";

  const OWNER = "adhamelzamel1-hash";
  const API_ROOT = `https://api.github.com/repos/${OWNER}`;
  const CACHE_KEY = "az-apps-release-cache-v1";
  const CACHE_MS = 5 * 60 * 1000;

  const formatBytes = (bytes) => {
    if (!Number.isFinite(bytes) || bytes <= 0) return "";
    const units = ["B", "KB", "MB", "GB"];
    let value = bytes;
    let unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit += 1;
    }
    return `${value.toFixed(value >= 100 || unit === 0 ? 0 : 1)} ${units[unit]}`;
  };

  const formatDate = (value) => {
    if (!value) return "";
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return "";
    return new Intl.DateTimeFormat("en", {
      month: "short",
      day: "numeric",
      year: "numeric",
    }).format(date);
  };

  const readCache = () => {
    try {
      return JSON.parse(sessionStorage.getItem(CACHE_KEY) || "{}");
    } catch {
      return {};
    }
  };

  const writeCache = (cache) => {
    try {
      sessionStorage.setItem(CACHE_KEY, JSON.stringify(cache));
    } catch {
      // The page still works when storage is unavailable.
    }
  };

  const loadRelease = async (repo) => {
    const cache = readCache();
    const cached = cache[repo];
    if (cached && Date.now() - cached.savedAt < CACHE_MS) {
      return cached.release;
    }

    const response = await fetch(`${API_ROOT}/${repo}/releases/latest`, {
      headers: { Accept: "application/vnd.github+json" },
      cache: "no-store",
    });
    if (!response.ok) {
      throw new Error(`GitHub release lookup failed with ${response.status}.`);
    }

    const release = await response.json();
    cache[repo] = { savedAt: Date.now(), release };
    writeCache(cache);
    return release;
  };

  const hydrateCard = async (card) => {
    const repo = card.dataset.repo;
    const version = card.querySelector("[data-version]");
    const size = card.querySelector("[data-size]");
    const date = card.querySelector("[data-date]");
    const download = card.querySelector("[data-download]");
    const downloadLabel = card.querySelector("[data-download-label]");
    const releaseLink = card.querySelector("[data-release]");

    try {
      const release = await loadRelease(repo);
      const apk = (release.assets || []).find((asset) =>
        asset.name.toLowerCase().endsWith(".apk"),
      );
      const releaseUrl =
        release.html_url ||
        `https://github.com/${OWNER}/${repo}/releases/latest`;

      version.textContent = release.tag_name || "Latest";
      releaseLink.href = releaseUrl;

      if (apk) {
        download.href = apk.browser_download_url;
        downloadLabel.textContent = "Download APK";
        size.textContent = formatBytes(apk.size) || "APK";
      } else {
        download.href = releaseUrl;
        downloadLabel.textContent = "Open latest release";
        size.textContent = "GitHub release";
      }

      date.textContent = formatDate(release.published_at) || "Latest build";
      card.classList.add("release-loaded");
    } catch {
      version.textContent = "Latest release";
      size.textContent = "Open GitHub";
      date.textContent = "Release info unavailable";
    }
  };

  document
    .querySelectorAll(".app-card[data-repo]")
    .forEach((card) => hydrateCard(card));
})();
