<div align="center">

<img src="TranslateDot/Resources/Brand/TranslateDotIconMaster.png" width="128" alt="TranslateDot icon" />

# TranslateDot

![macOS](https://img.shields.io/badge/macOS-15.0%2B-black?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Xcode](https://img.shields.io/badge/Xcode-16%2B-147EFB?logo=xcode&logoColor=white)
![Translation](https://img.shields.io/badge/Translation-Apple%20Translation-blue)
![Privacy](https://img.shields.io/badge/Privacy-Local%20by%20default-success)

**Lightweight selection and screenshot translation for macOS, local by default**

Select text in any app, and the translation appears instantly in a floating panel next to your selection.

[简体中文](README.md) · English

</div>

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
  - [Text capture and translation](#text-capture-and-translation)
  - [UI and experience](#ui-and-experience)
- [Requirements](#requirements)
- [Getting Started](#getting-started)
  - [Command-line build and test](#command-line-build-and-test)
- [System Permissions](#system-permissions)
- [Privacy](#privacy)
- [Troubleshooting](#troubleshooting)
- [Development](#development)
- [Roadmap](#roadmap)

## Overview

TranslateDot is a native macOS menu bar app. It reads the current text selection through the macOS Accessibility API, translates it on-device with the Apple Translation framework, and presents the result in a non-activating floating panel — with local translation by default and an optional, manually invoked backup service.

Core flow: **select text or a screen region → press a hotkey → local recognition and translation → floating result**.

## Features

### Text capture and translation

- Global hotkey ⌥D (default; re-recordable in Settings)
- Screenshot translation with ⌥S: drag over a screen region, run OCR locally with Apple Vision, then translate automatically
- Reads the selected text and selection bounds of the focused element via the macOS Accessibility API; falls back to the frontmost application when system-level focus is unavailable, and supports controls that expose the selection on a parent element
- When Accessibility data is unavailable, invokes the host app's Copy command to capture the selection and restores the original clipboard afterwards
- On-device translation through the Apple Translation framework, including system language model preparation and download flows
- A Language Models settings page shows installation status, prepares English–Chinese models in advance, and links to system model management
- Automatic source-language detection: Chinese (Simplified/Traditional, Cantonese) is translated to English, other languages to Simplified Chinese; source language, default target language, and automatic reverse target are all customizable, with the language list provided by the system's Apple Translation
- The “source → target” bar at the top of the translation window is clickable: switching languages there is saved automatically and reused for the next translation

### UI and experience

- Menu bar resident, no Dock icon (`LSUIElement`)
- Non-activating `NSPanel` with multi-display, Space, and full-screen support
- New requests cancel stale ones; outdated results never overwrite current results
- Translation window defaults to 640 × 500, resizable from the bottom-right corner, with the size remembered
- Source text can be edited and translated again (⌘Return); source and translation can also be copied independently
- Fully localized in Simplified Chinese and English, following the app language setting in macOS

## Requirements

| Item | Requirement |
| --- | --- |
| Operating system | macOS 15.0 or later |
| Tooling | Xcode with Swift 6 and the macOS 15 SDK (Xcode 16+ recommended) |
| Verified environment | Xcode 26.2 / Swift 6.2.3 |
| Architecture | Apple Silicon and Intel (standard build settings, no Intel-specific code) |

Dependency: [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (≥ 3.1.0, managed via Swift Package Manager and resolved automatically on first open).

## Getting Started

1. Open `TranslateDot.xcodeproj` in Xcode.
2. Select the `TranslateDot` scheme and the `My Mac` destination.
3. Choose your Development Team under Target → Signing & Capabilities. The project intentionally disables App Sandbox so that directly distributed builds can access other apps' Accessibility elements.
4. Click Run. After launch, TranslateDot only appears as a character-bubble icon in the menu bar.
5. Select text in an app such as TextEdit and press **⌥D**. For images, PDFs, or video subtitles, press **⌥S** and drag over the content.
6. On first use, follow the panel's prompt to enable TranslateDot under System Settings → Privacy & Security → Accessibility, then select text again and press **⌥D**.
7. If the required language model is not installed, macOS presents the system download/authorization dialog; translation continues automatically once it completes.

### Command-line build and test

```bash
xcodebuild -project TranslateDot.xcodeproj \
  -scheme TranslateDot \
  -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project TranslateDot.xcodeproj \
  -scheme TranslateDot \
  -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData \
  CODE_SIGNING_ALLOWED=NO test
```

## Signed release packaging

The current development version is **1.5.0**, stored in `VERSION`. Official releases use the version entered in **Actions → Build DMG & Release → Run workflow**, plus the GitHub run number for the bundle build number. Run releases from the default branch after merging the source changes.

Configure the `release` Environment (or repository-level settings) with these Secrets:

- `MACOS_CERTIFICATE_P12_BASE64`: Base64 of the Developer ID certificate and private key `.p12`.
- `MACOS_CERTIFICATE_PASSWORD`: the `.p12` import password.
- `APP_STORE_CONNECT_API_KEY`: the complete team API key `.p8` contents.

Configure Variables `APPLE_TEAM_ID`, `APP_STORE_CONNECT_KEY_ID`, and `APP_STORE_CONNECT_ISSUER_ID`. Base64 does not encrypt the private key; neither private keys nor encoded certificates belong in source control.

The macOS job imports credentials into a temporary keychain, runs the shared packaging script, signs and notarizes universal ZIP/DMG packages, then removes the credentials before uploading artifacts. A separate publishing job creates the tag and Release using GitHub-generated notes. Missing credentials or failed notarization stop the release; official builds never fall back to ad-hoc signing.

The shell script is retained as reusable build logic, with no account-specific defaults. For optional local packaging, copy `.env.signing.example` to the gitignored `.env.signing.local` and fill in `SIGNING_IDENTITY`, `SIGNING_TEAM_ID`, and `NOTARYTOOL_PROFILE` using an already configured local Keychain. Do not put private keys or certificate passwords in that file. CI reads environment variables instead.

```bash
./scripts/package_macos.sh --version 1.5.0 --build 2
```

Running without `--version` prompts with the `VERSION` file as the default. Output is under `dist/`; `--sign-only` makes a local signed ZIP without notarization. Signing and notarization do not bypass first-time Accessibility or Screen Recording consent.

## System Permissions

macOS does not allow a regular app to read another app's current selection. TranslateDot uses `AXFocusedUIElement`, `AXSelectedText`, `AXSelectedTextRange`, and `AXBoundsForRange`, and only reads the selection and its position when the user explicitly presses the hotkey. If the permission is denied or revoked, the app shows guidance instead of crashing.

Screenshot translation requires macOS Screen & System Audio Recording access. TranslateDot captures only the region you deliberately select after invoking the shortcut; it does not record continuously or request Input Monitoring access. Global hotkeys use a Carbon hot key wrapper rather than global keyboard event monitoring.

## Privacy

- Default translation runs on-device through Apple Translation without an API key. Optional backup endpoints receive text only when explicitly invoked; API keys stay in macOS Keychain.
- Screenshot OCR runs on-device through Apple Vision; screenshots are neither uploaded nor saved
- The latest 20 translations are kept in session memory only, can be cleared, and are discarded on quit; nothing is written to disk.
- Logs contain only permission state, error types, state transitions, and request durations — never selected content
- When direct capture fails, the host app's Copy command is invoked briefly and the clipboard is restored afterwards; the clipboard is updated only by explicit copying, OCR extraction, or the copy fallback after replacement fails

## Troubleshooting

### Changing the Bundle ID

The default Bundle ID is `com.simon.translatedot`; change it under Target → Signing & Capabilities → Bundle Identifier in Xcode. If you later regenerate the project files, also update `PRODUCT_BUNDLE_IDENTIFIER` in `scripts/generate_project.rb`.

After changing the Bundle ID, macOS treats it as a new app identity and Accessibility permission must be granted again.

### Resetting Accessibility Permission

Quit TranslateDot, then run:

```bash
tccutil reset Accessibility com.simon.translatedot
```

Relaunch and press ⌥D to walk through the authorization flow again. If you changed the Bundle ID, substitute it in the command.

### Prompted Again Despite Approval

Do not run two copies of TranslateDot — one from Xcode's DerivedData and one from `/Applications` — at the same time. Stop the Xcode-run process, quit every TranslateDot instance, run the `tccutil reset` command above, relaunch from `/Applications/TranslateDot.app`, and grant permission again.

The app requests the system authorization prompt at most once per launch and re-checks permission automatically while System Settings is open. If multiple prompts appear within a single launch, another copy of TranslateDot is likely still running.

## Development

- `scripts/generate_project.rb`: rebuilds the Xcode project with the local `xcodeproj` Ruby gem; not needed for day-to-day builds
- `scripts/generate_app_icons.swift`: regenerates the app icon size set from the brand master image

  ```bash
  swift scripts/generate_app_icons.swift \
    TranslateDot/Resources/Brand/TranslateDotIconMaster.png \
    TranslateDot/Resources/Assets.xcassets/AppIcon.appiconset
  ```

## Roadmap

- [ ] Launch at login
- [x] Developer ID signing, notarization, and direct distribution

## Reading and writing workflows

Apple Translation and Vision OCR remain local by default. The backup engine is disabled by default and is invoked only by an explicit user action. Configure a local Ollama service (`http://localhost:11434/v1/chat/completions`) or an HTTPS Chat Completions endpoint in Settings. API keys are stored in macOS Keychain, never in preferences. No models are downloaded automatically.

The first-launch readiness check shows selection and screenshot permissions and both English/Chinese language model states. It also exposes session-only request counters and successful result latency excluding model downloads. Error states retain the original and offer typed, pasted, screenshot and optional backup actions.

Use compact reading to collapse the editor, or pin the panel to keep it visible when clicking other apps. The history menu retains the latest 20 translations in memory only; it can be cleared and is discarded on quit. Restoring an entry does not query a translation service.

Editable source selections can be replaced after previewing the translation. A changed or unsupported selection falls back to copying. The app offers its own undo only when the original document is unchanged; it never pastes into an arbitrary focused app.

Global shortcuts (customizable in Settings): Option-D selection, Option-S screenshot, Option-A input, Option-Shift-S OCR-only, Option-Shift-R repeat the last capture region. OCR-only copies recognized text and retains it in the editor. Repeated captures reuse the display-relative region and reject unavailable displays or invalid areas; no continuous screen monitoring occurs.

Panel shortcuts: Command-1/2 EN→ZH / ZH→EN, Command-Shift-C copy translation, Command-P pin, Command-Shift-M compact mode, Command-Shift-Return replace selection, Command-Option-Z undo replacement. The panel must have keyboard focus.
