#!/bin/sh
set -eu

if [ "$(cat /proc/1/comm)" != haproxy ]; then
    printf 'reload: HAProxy master is not running as PID 1\n' >&2
    exit 1
fi

render
kill -USR2 1
