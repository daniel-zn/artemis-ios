#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The key events the PC gets (Artemis/Desktop/HostKeyboard.swift), built for the Mac with
# ArtemisKeyTests/ and run: the key row's sticky modifiers (latched, locked), a hardware
# keyboard's held keys, both together. No Simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
xcrun swiftc -Onone -o "$out/key-tests" Artemis/Desktop/HostKeyboard.swift ArtemisKeyTests/*.swift
"$out/key-tests"
