#!/bin/sh
# Start script for the InfoManager Highwind bot container (Unraid template: python:3.12-slim).
# /app = this highwind-bot folder (read-only), /data = shared with the relay.
set -e
pip install --no-cache-dir --disable-pip-version-check -q -r /app/requirements.txt
exec python -u /app/bot.py
