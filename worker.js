/** Redirect APT pool paths to GitHub Release assets. */

// Flat pool paths, pool/<tag>/<file>, point at the build repo. Other repos are
// namespaced, pool/<repo>/<tag>/<file>, and their tags may contain slashes.
// scripts/lib/pool.sh keeps the same list.
const BUILD_REPO = "omakasui/build-apt-omakasui";
const POOL_REPOS = { "omakasui-packages": "omakasui/omakasui-packages" };
const KEYRING = "omakasui-core-archive-keyring";
const PRODUCTS = ["omabuntu", "omadeb"];

// Release asset URL of a pool path (the parts after "pool"), or null.
function releaseAsset(parts) {
  if (parts.length === 2) {
    const [tag, filename] = parts;
    return `https://github.com/${BUILD_REPO}/releases/download/${tag}/${filename}`;
  }

  const repo = POOL_REPOS[parts[0]];
  if (repo && parts.length >= 3) {
    const tag = parts.slice(1, -1).join("/");
    const filename = parts[parts.length - 1];
    return `https://github.com/${repo}/releases/download/${tag}/${filename}`;
  }

  return null;
}

// Resolve the pool path of `pkg` from a Packages index, or null.
async function poolPath(origin, index, pkg) {
  const res = await fetch(`${origin}${index}`, { cf: { cacheTtl: 300 } });
  if (!res.ok) return null;
  const stanza = (await res.text())
    .split("\n\n")
    .find((s) => s.startsWith(`Package: ${pkg}\n`));
  return stanza?.match(/^Filename: (pool\/[^\n]+)$/m)?.[1] ?? null;
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    const isRead = request.method === "GET" || request.method === "HEAD";

    // Stable bootstrap URL: /omakasui-core-archive-keyring/<suite>.deb, looked
    // up in the product that publishes the suite.
    const keyring = url.pathname.match(new RegExp(`^/${KEYRING}/([a-z]+)\\.deb$`));
    if (isRead && keyring) {
      let path = null;
      for (const product of PRODUCTS) {
        path = await poolPath(
          url.origin, `/${product}/dists/${keyring[1]}/main/binary-amd64/Packages`, KEYRING);
        if (path) break;
      }
      if (!path) return new Response("Not found\n", { status: 404 });
      url.pathname = `/${path}`;
    }

    // Match legacy and namespaced pool paths.
    if (isRead && /^(?:\/[a-z0-9-]+)?\/pool\//.test(url.pathname)) {
      const parts = url.pathname.split("/").filter(Boolean);
      const poolIndex = parts.indexOf("pool");
      const target = poolIndex >= 0 ? releaseAsset(parts.slice(poolIndex + 1)) : null;
      if (target) {
        return Response.redirect(target, 302);
      }
    }

    // Serve repository metadata from GitHub Pages.
    return fetch(request);
  },
};
