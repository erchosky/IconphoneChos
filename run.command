#!/bin/sh
# IconphoneChos — Copyright © 2026. Compila (la primera vez tarda) y abre la app nativa de Mac.
cd "$(dirname "$0")/mac" || exit 1
./build.sh && open build/IconphoneChos.app
