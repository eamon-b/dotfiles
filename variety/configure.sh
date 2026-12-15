#!/usr/bin/env bash
# configure.sh CURRENT OUT: write to OUT the variety.conf this repo wants, starting
# from CURRENT (the machine's ~/.config/variety/variety.conf; may be missing).
# Used by install.sh, which compares OUT with the real file (so --diff and the
# backups work as for any other dotfile).
#
# Only these settings are touched; everything else in the file is kept:
#   - sources: NASA APOD via the "apodfeed" plugin (NasaAPODFeedDownloader.py) on;
#     variety's built-in "apod" (broken since APOD moved to science.nasa.gov) and
#     its default /usr/share/backgrounds folder off.
#   - min_size 90 / min_size_enabled: only pictures at least 90% of this screen's
#     resolution (e.g. 3456x1944 on a 4K monitor), so near-native size on each machine.
#   - use_landscape_enabled: landscape pictures only.
# A config holding just these is enough for a fresh install: variety fills in every
# other option with its defaults.
set -euo pipefail

current="$1" out="$2"
APODFEED='True|apodfeed|NASA Astronomy Picture of the Day (RSS feed)'
declare -A WANT=([min_size_enabled]=True [min_size]=90 [use_landscape_enabled]=True)

if [[ ! -s $current ]]; then
    {
        for key in min_size_enabled min_size use_landscape_enabled; do
            echo "$key = ${WANT[$key]}"
        done
        echo
        echo "[sources]"
        echo "src1 = $APODFEED"
        echo "src2 = True|favorites|The Favorites folder"
        echo "src3 = True|fetched|The Fetched folder"
        echo "src4 = False|folder|/usr/share/backgrounds/"
    } > "$out"
    exit 0
fi

cp "$current" "$out"
for key in "${!WANT[@]}"; do
    if grep -qE "^$key = " "$out"; then
        sed -i -E "s/^($key = ).*/\1${WANT[$key]}/" "$out"
    else
        # top-level options must come before the first [section]
        sed -i "1i $key = ${WANT[$key]}" "$out"
    fi
done
sed -i -E 's#^(src[0-9]+ = )True(\|folder\|/usr/share/backgrounds/?)$#\1False\2#;
           s#^(src[0-9]+ = )True(\|apod\|)#\1False\2#;
           s#^(src[0-9]+ = )False(\|apodfeed\|)#\1True\2#' "$out"
if ! grep -q '|apodfeed|' "$out"; then
    if grep -q '^\[sources\]$' "$out"; then
        sed -i "s#^\[sources\]\$#&\nsrc0 = $APODFEED#" "$out"
    else
        printf '\n[sources]\nsrc0 = %s\n' "$APODFEED" >> "$out"
    fi
fi
