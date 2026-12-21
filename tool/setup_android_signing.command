#!/bin/sh
exec python3 -I "$(dirname "$0")/android_signing.py" setup
