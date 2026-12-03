// Pool redirects of worker.js, checked without deploying it.
// Usage: node scripts/test-worker.mjs
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const source = readFileSync(new URL("../worker.js", import.meta.url), "utf8");
const worker = (await import(`data:text/javascript,${encodeURIComponent(source)}`)).default;

async function redirectOf(path) {
  const response = await worker.fetch(new Request(`https://core.omakasui.org${path}`));
  return response.headers.get("location");
}

const cases = [
  [
    "/omabuntu/pool/omakasui-nvim-0.0.3/omakub-nvim_0.0.3-1+noble_all.deb",
    "https://github.com/omakasui/build-apt-omakasui/releases/download/omakasui-nvim-0.0.3/omakub-nvim_0.0.3-1+noble_all.deb",
  ],
  [
    "/pool/omakasui-nvim-0.0.3/omakub-nvim_0.0.3-1+noble_all.deb",
    "https://github.com/omakasui/build-apt-omakasui/releases/download/omakasui-nvim-0.0.3/omakub-nvim_0.0.3-1+noble_all.deb",
  ],
  [
    "/omabuntu/pool/omakasui-packages/configs/v0.1.0/omakub-configs_0.1.0+noble_all.deb",
    "https://github.com/omakasui/omakasui-packages/releases/download/configs/v0.1.0/omakub-configs_0.1.0+noble_all.deb",
  ],
];

for (const [path, expected] of cases) {
  assert.equal(await redirectOf(path), expected, path);
}

// A namespaced path from a repo the worker does not know must not redirect.
globalThis.fetch = async () => new Response("metadata");
assert.equal(await redirectOf("/omabuntu/pool/unknown-repo/x/v1/file.deb"), null);

console.log(`Worker redirect tests OK (${cases.length + 1} cases).`);
