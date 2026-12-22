#!/usr/bin/env bash
# Builds the patched crossgen2 for one host and lays it out as a crossgen2 pack:
#   artifacts/packs/<rid>/tools/...   (Microsoft's pack contents, with crossgen2 itself replaced)
#
# usage: build/build-crossgen2.sh <rid>          rid: win-x64 | linux-x64 | osx-arm64 | ...
# env:   RUNTIME_DIR  an existing dotnet/runtime clone to use instead of cloning one (optional)
set -euo pipefail

rid="${1:?usage: build-crossgen2.sh <rid>}"
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/build/versions.env"

os="${rid%-*}"; arch="${rid##*-}"
case "$os" in
    win)   artifacts_os=windows; exe=crossgen2.exe ;;
    osx)   artifacts_os=osx;     exe=crossgen2 ;;
    linux) artifacts_os=linux;   exe=crossgen2 ;;
    *)     echo "unsupported rid: $rid" >&2; exit 1 ;;
esac

work="$root/artifacts/work/$rid"
out="$root/artifacts/packs/$rid"
rm -rf "$work" "$out"
mkdir -p "$work" "$out"

# 1. Microsoft's crossgen2 pack for this host: its native JIT libraries are reused unchanged
pack_id="microsoft.netcore.app.crossgen2.$rid"
curl -fsSL -o "$work/pack.nupkg" \
    "https://api.nuget.org/v3-flatcontainer/$pack_id/$DOTNET_VERSION/$pack_id.$DOTNET_VERSION.nupkg"
mkdir -p "$work/pack"
if command -v unzip > /dev/null; then
    (cd "$work/pack" && unzip -q ../pack.nupkg)
else
    # GitHub's Windows image has no unzip. Windows' own tar reads .zip files, Git's GNU tar doesn't
    (cd "$work/pack" && /c/Windows/System32/tar.exe -xf ../pack.nupkg)
fi

# 2. dotnet/runtime at the commit DOTNET_VERSION was built from, plus our patches
runtime="${RUNTIME_DIR:-$work/runtime}"
if [ -z "${RUNTIME_DIR:-}" ]; then
    git init -q "$runtime"
    # dotnet/runtime has paths longer than Windows' default limit
    git -C "$runtime" config core.longpaths true
    git -C "$runtime" fetch -q --depth 1 https://github.com/dotnet/runtime.git "$RUNTIME_COMMIT"
    git -C "$runtime" -c advice.detachedHead=false checkout -q FETCH_HEAD
fi
test "$(git -C "$runtime" rev-parse HEAD)" = "$RUNTIME_COMMIT" \
    || { echo "$runtime is not at $RUNTIME_COMMIT" >&2; exit 1; }
git -C "$runtime" checkout -q -- src/coreclr/tools
for patch in "$root"/patches/*.patch; do
    git -C "$runtime" apply --whitespace=nowarn "$patch"
done

# 3. crossgen2 is managed code; its build only needs the native JIT and jitinterface libraries in place,
#    which would otherwise come from the much larger native CoreCLR build. They're the pack's, same commit.
native_dir="$runtime/artifacts/bin/coreclr/$artifacts_os.$arch.Release"
mkdir -p "$native_dir"
find "$work/pack/tools" -maxdepth 1 -type f ! -name 'crossgen2*' -exec cp {} "$native_dir/" \;

if [ "$os" = win ]; then
    # System32 first: under Git Bash, Git's GNU tar shadows Windows' tar, and the runtime build's
    # SDK install can't extract its .tar.gz with it
    (cd "$runtime" && PATH="/c/Windows/System32:$PATH" ./build.cmd -subset clr.tools -c Release -a "$arch")
else
    (cd "$runtime" && ./build.sh -subset clr.tools -c Release -a "$arch")
fi

# 4. The pack layout the SDK expects (tools/<crossgen2>), with the patched NativeAOT-compiled crossgen2
cp -R "$work/pack/tools" "$out/tools"
cp "$native_dir/crossgen2-published/$exe" "$out/tools/$exe"
# The pack's files come from a .nupkg, which keeps no file modes, and cp keeps the target's mode
chmod +x "$out/tools/$exe"
cp "$work/pack/LICENSE.TXT" "$work/pack/THIRD-PARTY-NOTICES.TXT" "$out/"
"$out/tools/$exe" --version
echo "built $out"
