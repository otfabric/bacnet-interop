#!/bin/sh
# SPDX-License-Identifier: MIT
# The first argument is the role: hub, device or client (README.md).
exec python3 /usr/local/bin/run_sc.py "$@"
