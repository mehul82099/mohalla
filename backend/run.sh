#!/usr/bin/env bash
# Start the Mohalla API by hand (the VM runs the Dockerfile instead).
set -euo pipefail
cd "$(dirname "$0")"
exec /usr/bin/python3 app.py
