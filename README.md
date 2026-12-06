# ActualLab.Crossgen2.Patched

.NET 11's crossgen2 (the ReadyToRun compiler), with fixes from dotnet/runtime `main` that .NET 11 doesn't
have yet, plus one opt-in of our own. It's a drop-in NuGet package: reference it, and the .NET SDK compiles
your ReadyToRun code with it.

| Fix | Affects | Upstream |
|---|---|---|
| [No LSE in the arm64 ReadyToRun baseline](#lse-atomics-on-linux-and-android-arm64) | Linux and Android arm64 | [#137369](https://github.com/dotnet/runtime/pull/137369) for [#137348](https://github.com/dotnet/runtime/issues/137348) |
| [Hardware intrinsics in partial ReadyToRun images](#partial-readytorun-on-ios-and-other-targets-without-a-jit) | iOS, tvOS, Mac Catalyst, browser: targets without a JIT | [#134030](https://github.com/dotnet/runtime/pull/134030), [#138183](https://github.com/dotnet/runtime/pull/138183) |
| [Opt-in: precompile `[AggressiveOptimization]` methods](#opt-in-precompiled-aggressiveoptimization-methods) | Targets with a JIT, when JIT time at startup matters | None: this package only |
| [`.mibc` entries after an unresolvable method are no longer dropped](#mibc-entries-after-an-unresolvable-method) | Every target compiled with `.mibc` profiles | None: this package only |

**This is not an official Microsoft build.** Remove it once a .NET servicing release contains the fixes.

## LSE atomics on Linux and Android arm64

### The problem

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

### The fix

[`0001-keep-lse-out-of-arm64-r2r-baseline.patch`](patches/0001-keep-lse-out-of-arm64-r2r-baseline.patch)
is the same as dotnet/runtime#137369: ReadyToRun code for Linux arm64 no longer assumes LSE. On a CPU
without LSE, only the methods that actually use LSE get JIT-compiled; everything else still runs
precompiled. CPUs with LSE run the same code as before.

## Partial ReadyToRun on iOS and other targets without a JIT

### The problem

Where there's no JIT, CoreCLR interprets every method the ReadyToRun image doesn't contain. The ReadyToRun
code and the interpreter then disagree about the hardware: crossgen2 compiles `AdvSimd.IsSupported` and
`Vector128.IsHardwareAccelerated` as `true`, while the interpreter answers `false` for every such query it
has to evaluate itself, and throws `PlatformNotSupportedException` for every other hardware intrinsic.

crossgen2 accounts for this by always compiling the hardware intrinsic methods for these targets, so that
interpreted code calls compiled ones and gets the same answers. In .NET 11, `--partial` (compile only what
the `.mibc` profiles name) silently discards those roots. A precompiled method then decides that AdvSimd is
present and calls a helper that isn't in the image; the interpreter runs the helper, finds AdvSimd
unsupported, and reaches the `throw new PlatformNotSupportedException()` its CPU-specific branches end with.

What we saw on a .NET MAUI Blazor Hybrid app for iOS with partial composite ReadyToRun: the first victim
was `Ascii.GetIndexOfFirstNonAsciiByte_Intrinsified`, so UTF-8 decoding threw. The runtime decodes UTF-8
to build an exception's stack trace, so every later exception threw again while being raised, and the app
hung on its splash screen with one core at 100%, with no crash and no error. Which code fails first
depends on what the profile leaves out.

| crossgen2 | Hardware intrinsic methods in the image | Result |
|---|---|---|
| .NET 11.0.0 | 0 | Hangs at startup |
| this package | 58, plus the 4 `IsHardwareAccelerated` queries (+2.6 KB of code) | Starts and runs normally |

Full (non-partial) ReadyToRun isn't affected: it compiles these methods anyway.

### The fix

[`0002-allow-intrinsic-roots-in-partial-no-jit.patch`](patches/0002-allow-intrinsic-roots-in-partial-no-jit.patch)
(dotnet/runtime#134030) lets hardware intrinsic methods past the profile filter of `--partial` on targets
without a JIT, and
[`0003-root-vector-acceleration-queries-in-partial-no-jit.patch`](patches/0003-root-vector-acceleration-queries-in-partial-no-jit.patch)
(dotnet/runtime#138183) does the same for the `Vector*.IsHardwareAccelerated` queries. Targets with a JIT,
and every other method, are filtered as before.

## Opt-in: precompiled `[AggressiveOptimization]` methods

### The problem

crossgen2 never precompiles a method marked `[MethodImpl(MethodImplOptions.AggressiveOptimization)]` for a
target with a JIT, so each one is JIT-compiled at full optimization on first call. CoreLib marks
`AsyncTaskMethodBuilder<T>.AwaitUnsafeOnCompleted<TAwaiter>` this way to keep its Tier0 code from boxing,
and an app gets one instantiation per result and awaiter type it awaits on. On the app below that was the
largest group of methods still JIT-compiled at startup.

### The fix

[`0004-opt-in-compile-aggressive-optimization.patch`](patches/0004-opt-in-compile-aggressive-optimization.patch)
adds a crossgen2 option, `--compile-aggressive-optimization`, that precompiles these methods like any other.
It's off by default; turn it on with:

```xml
<PropertyGroup>
  <ActualLabCrossgen2CompileAggressiveOptimization>true</ActualLabCrossgen2CompileAggressiveOptimization>
</PropertyGroup>
```

The runtime doesn't tier these methods, so their precompiled code is used for the life of the process
and never replaced with code for the actual CPU. That costs nothing for methods like the one above, but a
vectorized hot loop marked this way would stay on the baseline instruction set. Use it with `--partial`
(profile-guided) ReadyToRun, where only the methods your `.mibc` profiles name are compiled.

What we measured on the Android emulator (x64) with partial composite ReadyToRun, at the first screen:

| `ActualLabCrossgen2CompileAggressiveOptimization` | Methods JIT-compiled | JIT time |
|---|---|---|
| off | 138-140 | 58-74 ms |
| on | 64-66 | 28-38 ms |

## .mibc entries after an unresolvable method

### The problem

crossgen2's profile reader (`MIbcProfileParser.ReadMIbcGroup`) drops the entry that follows one whose
method doesn't resolve: a method renamed since the profile was recorded, or one that exists only on
another platform. After an unresolvable entry it doesn't return to looking for the next method, so the
next entry's method token is read as optional data. A profile merged from several builds and platforms
has many such entries, and each one silently costs a neighbour.

The workaround without this fix is to write every entry twice: the unresolvable entry swallows the
first copy of its neighbour, and the second copy is read.

### The fix

[`0005-mibc-reader-keeps-entry-after-unresolvable-one.patch`](patches/0005-mibc-reader-keeps-entry-after-unresolvable-one.patch)
resets the reader after every entry, resolvable or not. Profiles written twice keep working: the
reader adds methods with `TryAdd`, so the second copy changes nothing.

Measured on a .NET MAUI Blazor Hybrid app for Android arm64, with a profile merged from Android,
iOS and Windows recordings (~64k entries): the single-copy profile with this package compiled every
method that the doubled profile compiled with 11.0.0.3, plus 132 more that the doubling still lost.

## Usage

```xml
<ItemGroup>
  <PackageReference Include="ActualLab.Crossgen2.Patched" Version="11.0.0.4" PrivateAssets="all" />
</ItemGroup>
```

Add it to the project you publish with ReadyToRun (e.g. the Android or iOS app). When it's used, the build
log says `ActualLab.Crossgen2.Patched: ReadyToRun uses <path>`.

- It applies only when the project's crossgen2 pack is exactly the .NET version the package was built
  for (the first three parts of its version). With any other version, it warns (`ALCG2001`) and the SDK's
  own crossgen2 is used.
- Supported build hosts: `win-x64`, `linux-x64`, `osx-arm64`. On other hosts it warns (`ALCG2002`) and
  the SDK's crossgen2 is used.
- To turn it off without removing it: `<ActualLabCrossgen2PatchedEnabled>false</ActualLabCrossgen2PatchedEnabled>`.

To check an Android device for the LSE problem: if ReadyToRun code is rejected,
`System.Runtime.JitInfo.GetCompiledMethodCount()` at your first screen is in the tens of thousands instead
of hundreds, and `adb shell grep -m1 Features /proc/cpuinfo` lists `atomics` when the CPU has LSE.

To check a partial image for the intrinsics problem: build with crossgen2's `--mapcsv` and look for
`System_Runtime_Intrinsics_Arm` methods in the `.r2r.map.csv` next to the image. With this package there
are some; with .NET 11.0.0's crossgen2 there are none.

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

If a .NET servicing release still lacks the fixes: update `build/versions.env` (the .NET version, the
dotnet/runtime commit it was built from, the package version) and the version in the targets file,
check that the patches still apply, and publish. The dotnet/runtime commit is the `runtime` entry of
`src/source-manifest.json` in [dotnet/dotnet](https://github.com/dotnet/dotnet) at the commit that
Microsoft's crossgen2 reports in its version info (`ProductVersion` on Windows).

## License

MIT, like dotnet/runtime, which this package modifies and redistributes; see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
