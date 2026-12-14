#!/bin/sh
# Proves npm works on tar 8 through the adapter, offline: pack (tar create and
# list), install and ci of a local tarball (extract), a global install, and
# diff of two tarballs (libnpmdiff's list). Fails on the first difference.
#
# Usage: check.sh <expected tar version>
set -eu

version="$1"
npm_dir="$(npm root -g)/npm"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export npm_config_audit=false npm_config_fund=false npm_config_update_notifier=false npm_config_cache="$work/cache"

fail() { echo "npm tar 8 check: $*" >&2; exit 1; }

got="$(node -e 'process.stdout.write(require(process.argv[1] + "/node_modules/tar/node_modules/tar/package.json").version)' "$npm_dir")"
[ "$got" = "$version" ] || fail "tar is ${got}, expected ${version}"

# A package with a bin that is not executable on disk, a .gitignore and a
# nested file: npm must make the bin executable and keep the paths.
mkdir -p "$work/pkg/bin" "$work/pkg/lib"
cat > "$work/pkg/package.json" <<'JSON'
{ "name": "tar8-check", "version": "1.0.0", "bin": { "tar8-check": "bin/cli.js" }, "main": "lib/index.js" }
JSON
printf '#!/usr/bin/env node\nconsole.log("tar8 ok")\n' > "$work/pkg/bin/cli.js"
chmod 0644 "$work/pkg/bin/cli.js"
echo 'module.exports = 42' > "$work/pkg/lib/index.js"
echo 'ignored.txt' > "$work/pkg/.gitignore"

cd "$work/pkg"
npm pack --json --pack-destination "$work" > "$work/pack.json"
node -e '
  const r = Object.values(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")))[0]
  const paths = r.files.map(f => f.path).sort().join(",")
  if (paths !== "bin/cli.js,lib/index.js,package.json") throw new Error("pack listed " + paths)
  if (r.entryCount !== 3 || !r.integrity.startsWith("sha512-")) throw new Error("pack summary " + JSON.stringify(r))
' "$work/pack.json" || fail "npm pack"
tarball="$work/tar8-check-1.0.0.tgz"
tar -tzf "$tarball" | grep -qx 'package/bin/cli.js' || fail "the packed archive has no package/bin/cli.js"

# A second version, for diff.
sed -i 's/"1.0.0"/"1.0.1"/' package.json
echo 'module.exports = 43' > lib/index.js
npm pack --silent --pack-destination "$work" > /dev/null

mkdir "$work/app" && cd "$work/app"
npm init -y > /dev/null
npm install --silent "$tarball"
[ "$(node -e 'process.stdout.write(String(require("tar8-check")))')" = 42 ] || fail "npm install"
[ -x node_modules/tar8-check/bin/cli.js ] || fail "the installed bin is not executable"
[ "$(./node_modules/.bin/tar8-check)" = "tar8 ok" ] || fail "the installed bin does not run"

rm -rf node_modules
npm ci --silent
[ "$(node -e 'process.stdout.write(String(require("tar8-check")))')" = 42 ] || fail "npm ci"

npm diff --diff="$tarball" --diff="$work/tar8-check-1.0.1.tgz" > "$work/diff.txt"
grep -q '^+module.exports = 43' "$work/diff.txt" || fail "npm diff"

# patchedDependencies: npm 12 packs a copy of package.json without them, through
# onWriteEntry pointing the entry at another file. v1 ships Node 22's own npm 10,
# which has no patchedDependencies, so there is nothing to check there.
if [ "$(npm --version | cut -d. -f1)" -ge 12 ]; then
    cd "$work/pkg"
    node -e 'const f = "package.json"; const p = JSON.parse(require("fs").readFileSync(f)); p.version = "1.0.2"; p.patchedDependencies = { "x@1.0.0": "patches/x.patch" }; require("fs").writeFileSync(f, JSON.stringify(p, null, 2) + "\n")'
    npm pack --silent --pack-destination "$work" > /dev/null
    tar -xzOf "$work/tar8-check-1.0.2.tgz" package/package.json > "$work/packed.json"
    node -e 'const p = JSON.parse(require("fs").readFileSync(process.argv[1])); if (p.version !== "1.0.2" || "patchedDependencies" in p) throw new Error(JSON.stringify(p))' "$work/packed.json" || fail "npm pack kept patchedDependencies"
fi

prefix="$work/global"
npm install --silent -g --prefix "$prefix" "$tarball"
[ "$("$prefix/bin/tar8-check")" = "tar8 ok" ] || fail "npm install -g"

echo "npm $(npm --version) works on tar ${version}"
