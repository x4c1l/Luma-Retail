# Luma Retail

Luma Retail is an offline-first iPhone point-of-sale app for Indonesian warungs.
V1 targets one owner and one store per installation.

## Repository layout

| Path | Responsibility |
| --- | --- |
| `Packages/LumaDomain` | Portable Swift package for domain values and rules. Builds and tests on Linux without Apple device frameworks. |

App targets, persistence, platform adapters and services are added in later
stories.

## Working branch

`foundation/lr-1-2` carries the foundation candidate for LR-1.2.

## Portable checks

See `TOOLCHAIN.md` for the pinned Swift version, toolchain setup and the exact
commands. From a clean checkout:

```
export PATH=<project-local Swift toolchain>/usr/bin:$PATH
cd Packages/LumaDomain
swift build
swift test
```

Reference documents (PRD, Technical Requirements, UI/UX brief, planning) live in
the shared Luma-Retail folder, outside this checkout.
