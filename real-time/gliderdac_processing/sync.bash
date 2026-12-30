#!/usr/bin/env bash

set -euo pipefail
shopt -s nullglob

trap 'rc=$?; echo "sync.bash failed (exit $rc) at line $LINENO: $BASH_COMMAND" >&2' ERR

PYTHON="/home/server/hpc/grg/pixi_env/.pixi/envs/default/bin/python"
SCRIPT="/home/server/pi/homes/marqjace/grg/seaglider-raw/software/scripts/sg_to_IOOS.py"
BASE_DIR="/home/server/pi/homes/marqjace/grg/seaglider-raw"

FTP_URL="ftp://gliders.ioos.us/sg686-20260918T0700/"
LOG_FILE="/home/server/pi/homes/marqjace/grg/seaglider-raw/software/logs/sync.log"

for GLIDERDAC_DIR in "$BASE_DIR"/20260918_sg686/real-time/gliderdac; do

    # skip if no match
    [ -d "$GLIDERDAC_DIR" ] || continue

    LAST_SYNC="$GLIDERDAC_DIR/.last_sync"
    COMPLETED_FILE="$(dirname "$GLIDERDAC_DIR")/.completed"
    PROC_DIR="$GLIDERDAC_DIR/gliderdac_proc"

    [[ -f "$COMPLETED_FILE" ]] || continue

    last_sync_t=0
    if [[ -f "$LAST_SYNC" ]]; then
        last_sync_t=$(stat -c '%Y' "$LAST_SYNC")
    fi

    last_complete_t=$(stat -c '%Y' "$COMPLETED_FILE")

    # Nothing new since the last fully successful sync.
    if (( last_complete_t <= last_sync_t )); then
        continue
    fi

    echo "Sync $(date -u +%Y%m%d%H%M%S)" >> "$LOG_FILE"

    "$PYTHON" "$SCRIPT" -i "$GLIDERDAC_DIR" >> "$LOG_FILE" 2>&1

    # Upload every output newer than the last successful sync. Every file is
    # compared against the value read at the start of the run, so the order
    # the files are uploaded in can't cause any to be skipped.
    newest_t=$last_complete_t
    failures=0

    for f in "$PROC_DIR"/*.nc; do

        file_t=$(stat -c '%Y' "$f")

        if (( file_t <= last_sync_t )); then
            continue
        fi

        echo "Uploading $f" >> "$LOG_FILE"

        if curl --netrc \
                --ssl-reqd \
                --ftp-create-dirs \
                --fail --silent --show-error \
                --retry 3 --retry-delay 5 \
                -T "$f" "$FTP_URL" >> "$LOG_FILE" 2>&1; then

            if (( file_t > newest_t )); then
                newest_t=$file_t
            fi

        else
            failures=$((failures + 1))
            echo "Upload failed: $f" >&2
            echo "Upload failed: $f" >> "$LOG_FILE"
        fi
    done

    # Only move .last_sync forward when every upload succeeded. After a
    # failure it stays put, so the next run retries everything from this run.
    if (( failures == 0 )); then
        touch -d "@$newest_t" "$LAST_SYNC"
        echo "Sync complete" >> "$LOG_FILE"
    else
        echo "$failures upload(s) failed; .last_sync not updated, will retry next run" >> "$LOG_FILE"
    fi

done