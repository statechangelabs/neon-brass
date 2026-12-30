// Disposable interoperability fixture. Redirect stdout to game/signature_test.json before export.
// Only the public halves and signatures leave this process. No account or external service is used.
import { createHash, generateKeyPairSync, sign } from "node:crypto";

const version = "999.0.0";
const files = {};
for (const [platform, suffix] of [
  ["linux", "linux-x86_64.tar.gz"], ["mac", "mac.zip"], ["windows", "windows-x86_64.zip"],
]) {
  const name = `neon-brass-${version}-${suffix}`;
  const contents = Buffer.from(`Test file for ${platform}\n`);
  files[platform] = {
    name, size: contents.length, sha256: createHash("sha256").update(contents).digest("hex"),
    url: `/download/files/${version}/${name}`,
  };
}

const fixture = { public_keys: {}, offers: {} };
for (const id of ["release", "spare"]) {
  const { publicKey, privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  fixture.public_keys[id] = publicKey.export({ type: "spki", format: "pem" });
  const rows = Object.entries(files).map(([platform, f]) => [platform, f.name, f.size, f.sha256, f.url]);
  const payload = JSON.stringify(["Neon Brass update 1", id, version, ...rows]);
  const value = sign("sha256", Buffer.from(payload), privateKey).toString("base64");
  fixture.offers[id] = { version, files, signature: { key: id, value } };
}
process.stdout.write(JSON.stringify(fixture) + "\n");

// To repeat this branch-only trial in a clean checkout:
//   node scripts/make_signature_fixture.mjs > game/signature_test.json
//   scripts/desktop_bundle.sh --version=0.1.925
// Run each unpacked game with --headless --audio-driver Dummy -- --manifest-signature-test.
// Expect exit 0, "packaged":true and all 25 checks true. This does not change the normal update path.
