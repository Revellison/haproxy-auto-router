#!/bin/sh
set -eu

render
exec haproxy -W -db -f "${OUT:-/run/haproxy/haproxy.cfg}"
