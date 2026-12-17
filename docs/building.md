# Building

You need bash and clang. There is no Gradle, CMake, Kotlin or Android Studio.

```sh
git clone https://github.com/spagetmen/radiin
cd radiin
tools/setup.sh         # once, on Windows
./build.sh install     # test, build, install over adb
```

## Windows

Use MSYS2 or Git Bash, with these installed:

- MSYS2 UCRT64 `clang` and `lld`:
  `pacman -S mingw-w64-ucrt-x86_64-clang mingw-w64-ucrt-x86_64-lld`
- `adb` on PATH (or set `ADB`), for installing
- Python 3, only for `test/e2e.py`

Set `MSYS_ROOT` if MSYS2 is not at `C:/msys64`. From PowerShell, name the bash,
because plain `bash` there may be WSL's:

```powershell
C:\msys64\usr\bin\bash.exe ./build.sh
```

`tools/setup.sh` fills `.toolchain/` and changes no global state. Every download is
pinned by hash. Running it accepts the
[Android SDK license](https://developer.android.com/studio/terms).

| Component | On disk |
|---|---|
| Temurin JDK 17 | 303 MB |
| Android platform 36 | 101 MB |
| Build-tools 36.1 | 137 MB |
| Bionic headers and stubs, API 30 | 25 MB |
| Android CLI (`--android-cli`, optional) | 60 MB |

The full NDK is not installed. MSYS2's clang already targets AArch64, so only
headers, stub libraries and compiler builtins are kept from its 694 MB download.

## Linux (untested)

`tools/setup.sh` is for Windows only. Install clang, libc headers and JDK 17 or
newer. Point `ANDROID_HOME` at an SDK with platform 36 and build-tools 36.1.0, and
`ANDROID_NDK_HOME` at NDK r30. Use clang, because gcc generates a different Janet
boot image.

## Commands

```sh
./build.sh                 # test, then build/radiin.apk
./build.sh test            # desktop tests only
./build.sh install         # test, build, install
./build.sh install --dev   # adds the adb REPL used by tools/eval.sh and test/e2e.py
./build.sh unsigned        # test, then build/radiin-unsigned.apk
./build.sh compdb          # only write compile_commands.json
tools/janet.sh --check     # prove vendor/janet is what upstream's source gives
```

The APK is arm64 only, API 31 or newer, with 16 KB page alignment.

Do not leave a `--dev` build installed for daily use. Its receiver evaluates Lisp
sent by anything holding the DUMP permission, which includes adb.

## Editor

Every build writes `compile_commands.json`, which clangd finds by itself. It holds
absolute paths and is not committed. Run `./build.sh compdb` after moving the repo
or adding a file, then restart clangd.

## Signing

The first build creates `.keys/radiin.jks`, a local key with a public password.
Keep it if you want to update your own builds in place, and never publish an APK
signed with it.

Android will not install your build over a release APK, or the reverse, because
their keys differ. Export your config before uninstalling to switch.

## Reproducibility

The same source and toolchain give a byte-identical `radiin-unsigned.apk`.

## Vendored code

[Janet](https://janet-lang.org/) 1.43.1 is in `vendor/janet/` as an amalgamation,
built with `JANET_NO_EV` and `JANET_NO_NET`. `tools/janet.sh` regenerates it from
upstream source. The APK carries its MIT notice and Radiin's in `assets/licenses/`.
