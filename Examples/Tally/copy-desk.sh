#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: sh $0 /path/to/zod" >&2
    exit 1
fi

desk=$(CDPATH= cd "$(dirname "$0")/desk" && pwd)
cd "$1"
if [ ! -f tally/lib/default-agent.hoon ]; then
    echo 'Create %tally with =gall %.y and mount it before copying.' >&2
    exit 1
fi

mkdir -p tally/sur
cp base/lib/server.hoon landscape/lib/docket.hoon tally/lib/
cp landscape/mar/docket-0.hoon tally/mar/
cp landscape/sur/docket.hoon tally/sur/
cp -R "$desk/." tally/
