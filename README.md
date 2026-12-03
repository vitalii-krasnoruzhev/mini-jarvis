# Mini Jarvis

A small native macOS assistant: a pixel character that floats above other windows, a short chat about my software projects, local voice input and spoken answers. Swift 6, SwiftUI + AppKit, no external dependencies. Everything runs on the Mac; the language model is a local one in LM Studio.

The interface language is Russian. A Russian README with all details is in [README.ru.md](README.ru.md).

## What it does

- **Ask about a project** by voice or text: "what is the state of the job search agent?", "what are the next tasks?", "what was done last?". The app finds the project in a local Markdown index, reads only that project's state and plan documents, and streams an answer with links to the files it used.
- **Notes:** every message first goes to the local Jarvis Notes service (a separate project, over loopback HTTP with a private token), which saves notes and answers questions about them.
- **Voice:** one click starts recording, a second click sends it. Russian speech recognition runs on-device; answers are spoken with system voices or a local Qwen3-TTS model.
- **Asks back** when a name is ambiguous instead of guessing.

## Safety boundaries

The app is deliberately read-only and small, and its tests check these limits:

- It reads only the Markdown files the index names for the chosen project; paths outside the project, symlinks out of it and paths invented by the model are rejected.
- Context sent to the model is limited (24,000 characters); shortened parts are marked.
- Network calls go only to loopback addresses, with no redirects.
- No writing to projects, no shell commands, no model tools, no agents. The conversation lives in memory only.

## Build and checks

Requires macOS 14+, Apple Command Line Tools with Swift 6, and LM Studio with its local server for the live part.

```sh
./scripts/check.sh          # 19 boundary checks, no model needed
./scripts/check.sh --live   # also talks to a running LM Studio
./scripts/build.sh          # builds and signs the .app with a local identity
```

The checks run as a plain Swift executable because the Command Line Tools ship without XCTest.

## Code map

- `Sources/MiniJarvisCore/` — index and project reading (`Projects.swift`), model client with streaming (`LLM.swift`), notes client (`Notes.swift`), speech text handling (`Speech.swift`, `Transcript.swift`).
- `Sources/MiniJarvis/` — the app: window and character (`Views.swift`), chat state (`ChatModel.swift`), microphone and voice control.
- `Tests/MiniJarvisCoreTests/` — the boundary checks.

The project index path is `~/Documents/CODE's/PROJECTS_INDEX.md` (set in `ChatModel.swift`).
