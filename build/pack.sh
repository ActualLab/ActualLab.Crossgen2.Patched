#!/usr/bin/env bash
# Packs artifacts/packs/<rid> (from build/build-crossgen2.sh) into artifacts/nupkg/ActualLab.Crossgen2.Patched.*.nupkg
#
# usage: build/pack.sh <rid>...     every listed host must be present; by default win-x64 linux-x64 osx-arm64
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/build/versions.env"
rids=("$@")
[ ${#rids[@]} -gt 0 ] || rids=(win-x64 linux-x64 osx-arm64)

targets="$root/src/build/ActualLab.Crossgen2.Patched.targets"
grep -q "<ActualLabCrossgen2PatchedDotNetVersion>$DOTNET_VERSION</ActualLabCrossgen2PatchedDotNetVersion>" "$targets" \
    || { echo "$targets doesn't name DOTNET_VERSION=$DOTNET_VERSION from build/versions.env" >&2; exit 1; }
case "$PACKAGE_VERSION" in
    "$DOTNET_VERSION".*) ;;
    *) echo "PACKAGE_VERSION=$PACKAGE_VERSION must start with DOTNET_VERSION=$DOTNET_VERSION" >&2; exit 1 ;;
esac

for rid in "${rids[@]}"; do
    exe=crossgen2; [ "${rid%-*}" = win ] && exe=crossgen2.exe
    test -f "$root/artifacts/packs/$rid/tools/$exe" || { echo "missing artifacts/packs/$rid: build it first" >&2; exit 1; }
done
for dir in "$root"/artifacts/packs/*/; do
    rid="$(basename "$dir")"
    [[ " ${rids[*]} " == *" $rid "* ]] || { echo "unexpected artifacts/packs/$rid" >&2; exit 1; }
done

dotnet pack "$root/src/ActualLab.Crossgen2.Patched.csproj" -c Release -p:PackageVersion="$PACKAGE_VERSION"
ls -la "$root/artifacts/nupkg"
