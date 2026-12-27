# Learn the Cache System

Learn about Scipio cache system

## Overview

Scipio attempt to reuse valid artifacts to avoid unnecessary build.

This document explains about how to reuse build artifacts in Scipio.

## Version File

Scipio generates VersionFile to describe built framework details within building XCFrameworks.

VersionFile contains the following information:

- Package State
    - Source control revision or registry package version.
- Build Options
    - Build options built with.
- Compiler Version
    - Xcode or Swift compiler version.
- Scipio Version
    - Scipio build identifier, when available.
- Target Name
    - Name of the framework target.
- Dependency Cache Keys
    - Checksums of direct dependency cache keys, when the target has dependencies.
- Local Package Location
    - Canonical repository location, for local packages only.
- Registry URL
    - Source registry URL, for registry packages only.

They are stored on `$OUTPUT_DIR/.$FRAMEWORK_NAME.version` as a JSON file.

```json
{
  "buildOptions" : {
    "buildConfiguration" : "debug",
    "enableLibraryEvolution" : false,
    "frameworkType" : "static",
    "isDebugSymbolsEmbedded" : true,
    "keepPublicHeadersStructure" : false,
    "sdks" : [
      "iOS",
      "iOSSimulator",
      "watchOS",
      "watchOSSimulator"
    ],
    "stripStaticDWARFSymbols" : false
  },
  "clangVersion" : "clang-1500.3.9.4",
  "pin" : {
    "kind" : "sourceControl",
    "revision" : "32e8d724467f8fe623624570367e3d50c5638e46",
    "version" : "1.5.2"
  },
  "scipioVersion" : "9456405b33f2a25c479ea31cad0ba3c0222d9e20",
  "targetName" : "Logging",
  "xcodeVersion" : {
    "xcodeBuildVersion" : "15F31d",
    "xcodeVersion" : "15.4"
  }
}
```

If the output directory already contains XCFramework and its VersionFile, Scipio compares an existing VersionFile and a current build context. 

Then these are matched. Scipio regards the binary as still valid so a building will be skipped.

```bash
$ scipio prepare MyDependencies --framework-cache-policy project
🔁 Resolving Dependencies...
✅ Valid Logging.xcframework (48775a1aee3999b0225737fdc194e852fe1df222a6a8fa2c71e715399ac1b04a) exists. Skip restoring or building.
❇️ Succeeded.
```

## Cache Policy

Use `--framework-cache-policy` to set how Scipio reuses framework caches. The values are `disabled`, `project`, and `local`. The default is `project`. The `--cache-policy` option is a deprecated alias.

```bash
$ scipio prepare MyDependencies --framework-cache-policy local
```

Use the separate `--resolved-packages-cache-policy` option to control resolved package caches. Its default is `disabled`.

### Disabled

Do not reuse or save framework caches. Scipio does not generate VersionFiles. This policy does not enable overwriting. Use `--overwrite` to replace existing output frameworks.

Use `disabled` for CLI.

### Project Cache (Default)

VersionFiles are stored in output directories. Skip re-building when existing XCFramework is valid.

Use `project` for CLI.

### Local Disk Cache

By default, Scipio stores build artifacts in `~/Library/Caches/Scipio`. It uses the cache key to select an artifact. If a matching artifact is available, Scipio copies it to the output directory and skips the build.

If an output framework and its VersionFile are valid, Scipio reuses that output. It does not copy that existing output to the local cache.

For both cache writes and restores, Scipio first copies the framework to a unique staging path beside the destination. It moves the staged framework to the final path only after the copy is complete. This keeps the move on one file system and prevents a failed copy from leaving a partial framework at the final path. An existing destination is kept.

On a copy or move error, Scipio tries to remove the staging path. If the process exits before cleanup, staging paths can remain in the cache or output directory. Cache lookups ignore these paths. Scipio does not remove staging paths left by an earlier process.

Existing entries from older versions are not checked for complete framework contents. An interrupted copy from an older version can leave an incomplete entry at the final cache path. To remove that entry, delete its directory at `~/Library/Caches/Scipio/<module name>/<cache key checksum>/` before you run Scipio again.

After each target build, Scipio schedules a write to local disk storages with the `producer` role. The build loop can continue while these writes run. At most eight targets have pending local cache writes. Scipio waits for all pending writes before it leaves the build stage, including when a target build fails.

Scipio checks the configured cache storages before it starts to build targets. When a local disk cache has the `consumer` role, Scipio checks it again immediately before each remaining target is built. This lets another process supply a matching artifact during the same run. A target that is already building continues to build. Concurrent processes can still build the same target. The additional check applies only to the built-in local disk storage.

Use `local` for CLI.

### Remote Disk Cache

Use remote cache storage to share build artifacts among developers. Remote and custom consumers take part in the initial cache scan. Scipio does not check them again before each target. Scipio sends newly built targets to remote and custom producers after the build loop ends. Transfer and cleanup behavior depend on the storage implementation.

You can't use this cache policy with CLI. It's necessary to implement a build script to use a remote disk cache. 

See detail in <doc:build-pipeline>

## Skip Resolving Packages (Experimental)

Scipio runs `swift package resolve` at the start of every run, for two purposes: to get the package graph, which is needed to calculate cache keys, and to download the source code needed to build artifacts that are not cached.

If all artifacts are cached, nothing is built, so the downloaded source code is never used. This wastes time, especially on a clean environment such as CI.

With `--experimental-skip-resolve`, Scipio reads the package graph from the resolved packages cache and restores artifacts without running `swift package resolve`. If an artifact is not cached, Scipio resolves packages at that point and builds only the missing artifacts.

```bash
$ scipio prepare MyDependencies \
    --framework-cache-policy local \
    --resolved-packages-cache-policy local \
    --experimental-skip-resolve
```

The option requires a resolved packages cache policy other than `disabled`. In a build script, set `experimentalSkipResolve` of `Runner.Options` to `true`.

### When Resolving Is Not Skipped

Scipio resolves packages at the start as usual, and logs the reason, in the following cases:

- There is no valid cache, such as on the first run or after the dependencies or the path of the root package change.
- `Package.resolved` has no `originHash`, which Scipio uses to find the cache. It requires `swift-tools-version` 6.0 or later.
- The graph contains a local package. Its contents can change without a change in the root package.
- The graph contains a registry package. Its cache key needs a file in the downloaded package.

### Limitation

Scipio cannot detect changes in a dependency's manifest that depend on the environment, such as the toolchain version. In such a case, remove the resolved packages cache.
