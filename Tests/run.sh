#!/usr/bin/env bash
# Unit tests for the pure rules (fan, die mean), the telemetry store, config and the snapshot contract. No UI.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
OUT="$(mktemp -d)/cc-tests"
swiftc -o "$OUT" Sources/Rules.swift Sources/Telemetry.swift Sources/Model.swift Sources/Config.swift Sources/Actions.swift Tests/main.swift
# Hermetic: never read the real user config.
CC_CONFIG=/nonexistent/config.json "$OUT"
