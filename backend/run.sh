#!/usr/bin/env bash
# Start the Mohalla API. Used by mohalla-api.service on the Oracle VM.
set -euo pipefail
cd "$(dirname "$0")"
exec /usr/bin/python3 app.py
