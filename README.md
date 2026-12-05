# ActualLab.Crossgen2.Patched

.NET 11's crossgen2 (the ReadyToRun compiler), with the one-line fix from
[dotnet/runtime#137369](https://github.com/dotnet/runtime/pull/137369) for
[dotnet/runtime#137348](https://github.com/dotnet/runtime/issues/137348). It's a drop-in NuGet package:
reference it, and the .NET SDK compiles your ReadyToRun code with it.

**This is not an official Microsoft build.** Remove it once a .NET servicing release contains the fix.

## The problem

.NET 11 made ARMv8.1 LSE atomics part of the arm64 ReadyToRun baseline on Linux, and Android counts as
Linux there. On a CPU without LSE, the runtime then rejects the whole ReadyToRun image (a composite image
included), and everything the app runs at startup gets JIT-compiled.

CPUs without LSE are the Cortex-A53/A57/A72/A73 generation, which many phones in use still have:
Snapdragon 4xx/6xx (including 662/665/680/685), Helio A22/P22/P35/G25-G37, Exynos 7884/7904/9611,
Kirin 710, and similar. Raspberry Pi 4 and AWS Graviton1 are affected as well.

What we measured on a .NET MAUI Blazor Hybrid app with composite ReadyToRun, on an LSE-capable phone
with `DOTNET_EnableArm64Atomics=0` simulating a CPU without LSE:

| crossgen2 | LSE | Methods JIT-compiled before the first screen | JIT time | First screen |
|---|---|---|---|---|
| .NET 11.0.0 | yes | ~480 | ~60 ms | 0.55 s |
| .NET 11.0.0 | no | 32,000-38,000 | 2.4-3.0 s | 1.23-1.41 s |
| this package | yes | ~480 | ~55 ms | 0.54 s |
| this package | no | ~1,050 | ~125 ms | 0.58 s |

That phone has fast cores; on a real Cortex-A53 phone the same JIT work takes several seconds, and
reports in the issue above show 2-10x slower cold starts.

## The fix

[`patches/`](patches) holds the change, which is the same as dotnet/runtime#137369: ReadyToRun code for
Linux arm64 no longer assumes LSE. On a CPU without LSE, only the methods that actually use LSE get
JIT-compiled; everything else still runs precompiled. CPUs with LSE run the same code as before.

## Usage

```xml
<ItemGroup>
  <PackageReference Include="ActualLab.Crossgen2.Patched" Version="11.0.0.1" PrivateAssets="all" />
</ItemGroup>
```

Add it to the project you publish with ReadyToRun (e.g. the Android app). When it's used, the build log
says `ActualLab.Crossgen2.Patched: ReadyToRun uses <path>`.

- It applies only when the project's crossgen2 pack is exactly the .NET version the package was built
  for (the first three parts of its version). With any other version, it warns (`ALCG2001`) and the SDK's
  own crossgen2 is used.
- Supported build hosts: `win-x64`, `linux-x64`, `osx-arm64`. On other hosts it warns (`ALCG2002`) and
  the SDK's crossgen2 is used.
- To turn it off without removing it: `<ActualLabCrossgen2PatchedEnabled>false</ActualLabCrossgen2PatchedEnabled>`.

To check a device: if ReadyToRun code is rejected, `System.Runtime.JitInfo.GetCompiledMethodCount()`
at your first screen is in the tens of thousands instead of hundreds. On Android, `adb shell grep -m1
Features /proc/cpuinfo` lists `atomics` when the CPU has LSE.

## How it works

- [`build/build-crossgen2.sh`](build/build-crossgen2.sh) builds crossgen2 for one host. It checks out
  dotnet/runtime at the commit the .NET version was built from ([`build/versions.env`](build/versions.env)),
  applies `patches/`, and builds crossgen2 the way the runtime repository does (`-subset clr.tools`).
  The native JIT libraries crossgen2 needs aren't rebuilt: they're copied unchanged from Microsoft's
  `Microsoft.NETCore.App.Crossgen2.<rid>` package of the same version.
- The package holds one crossgen2 pack layout per host (`packs/<rid>/tools`), identical to Microsoft's
  except for crossgen2 itself.
- [`ActualLab.Crossgen2.Patched.targets`](src/build/ActualLab.Crossgen2.Patched.targets) runs before the
  SDK's `ResolveReadyToRunCompilers` target and points the resolved crossgen2 pack at the layout for the
  build host.

## Building

```bash
build/build-crossgen2.sh win-x64      # or linux-x64 / osx-arm64, on that host
build/pack.sh win-x64                 # packs the hosts you built into artifacts/nupkg
```

`RUNTIME_DIR=<path>` makes `build-crossgen2.sh` use an existing dotnet/runtime clone at the right commit.
On Windows, the dotnet/runtime build requires long paths to be enabled.

CI ([`Build.yml`](.github/workflows/Build.yml)) builds all three hosts and packs them;
[`Publish.yml`](.github/workflows/Publish.yml) publishes to nuget.org.

### Moving to a new .NET version

If a .NET servicing release still lacks the fix: update `build/versions.env` (the .NET version, the
dotnet/runtime commit it was built from, the package version) and the version in the targets file,
check that the patch still applies, and publish. The dotnet/runtime commit is the `runtime` entry of
`src/source-manifest.json` in [dotnet/dotnet](https://github.com/dotnet/dotnet) at the commit that
Microsoft's crossgen2 reports in its version info (`ProductVersion` on Windows).

## License

MIT, like dotnet/runtime, which this package modifies and redistributes; see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
