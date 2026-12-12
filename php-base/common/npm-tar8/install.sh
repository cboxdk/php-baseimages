#!/bin/sh
# Replaces the tar 7 that npm bundles with tar 8 behind the adapter in this
# directory (see index.js for why), then proves npm still packs, installs,
# lists and diffs packages (check.sh). Any mismatch fails the build.
#
# Usage: install.sh <tar version> <tar sha512 integrity>
set -eu

version="$1"
integrity="$2"
here="$(cd "$(dirname "$0")" && pwd)"
npm_dir="$(npm root -g)/npm"
work="$(mktemp -d)"

# npm checks the registry's integrity on download; the pin also holds the
# registry to the reviewed tarball.
cd "$work"
# npm 12 prints an object keyed by name; npm 10 and 11 printed an array.
got="$(npm pack "tar@${version}" --json --silent | node -e 'const r = JSON.parse(require("fs").readFileSync(0, "utf8")); process.stdout.write(Object.values(r)[0].integrity)')"
if [ "$got" != "$integrity" ]; then
    echo "tar@${version} has integrity ${got}, expected ${integrity}" >&2
    exit 1
fi
mkdir unpacked
tar -xzf "tar-${version}.tgz" -C unpacked --no-same-owner

rm -rf "${npm_dir}/node_modules/tar"
mkdir -p "${npm_dir}/node_modules/tar/node_modules"
cp "${here}/package.json" "${here}/index.js" "${npm_dir}/node_modules/tar/"
mv unpacked/package "${npm_dir}/node_modules/tar/node_modules/tar"

cd /
rm -rf "$work"
sh "${here}/check.sh" "$version"
