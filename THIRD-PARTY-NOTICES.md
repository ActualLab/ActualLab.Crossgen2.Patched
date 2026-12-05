# Third-party notices

This package redistributes .NET's crossgen2 and its native JIT libraries, which are part of
[dotnet/runtime](https://github.com/dotnet/runtime):

- `packs/<rid>/tools/crossgen2` (`crossgen2.exe` on Windows) is built from dotnet/runtime at the
  commit named in `build/versions.env` of this repository, with the patches in `patches/` applied.
- Every other file in `packs/<rid>/tools` is copied unchanged from Microsoft's
  `Microsoft.NETCore.App.Crossgen2.<rid>` package of the same version.

dotnet/runtime is licensed under the MIT License, Copyright (c) .NET Foundation and Contributors.
Its license and third-party notices ship next to the files they cover, as
`packs/<rid>/LICENSE.TXT` and `packs/<rid>/THIRD-PARTY-NOTICES.TXT`.

This is not an official Microsoft build. ".NET" is a trademark of Microsoft Corporation, used here
only to name the software this package modifies.
