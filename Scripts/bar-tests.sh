#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The floating glass control bar's layout and edge clamping (Artemis/Desktop/FloatingBarLayout.swift),
# built for the Mac with ArtemisBarTests/ and run. No Simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
xcrun swiftc -O -o "$out/bar-tests" Artemis/Desktop/FloatingBarLayout.swift ArtemisBarTests/*.swift
"$out/bar-tests"
