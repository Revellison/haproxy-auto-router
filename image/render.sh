#!/bin/sh
set -eu

export LC_ALL=C
routes=${ROUTES:-/etc/sni-router/routes.conf}
base=${BASE:-/usr/local/etc/haproxy/haproxy.base.cfg}
out=${OUT:-/run/haproxy/haproxy.cfg}

if [ ! -r "$routes" ]; then
    printf 'render: cannot read %s\n' "$routes" >&2
    exit 1
fi

out_dir=$(dirname "$out")
mkdir -p "$out_dir"
tmp=$(mktemp -d "$out_dir/render.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

awk -v rules="$tmp/rules" -v backends="$tmp/backends" '
    function fail(message) {
        printf "render: %s:%d: %s\n", FILENAME, FNR, message > "/dev/stderr"
        exit 1
    }

    function hostname(name,    labels, count, i) {
        if (length(name) > 253) return 0
        count = split(name, labels, /\./)
        if (!count) return 0
        for (i = 1; i <= count; i++) {
            if (length(labels[i]) > 63 ||
                labels[i] !~ /^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$/) return 0
        }
        return 1
    }

    function target_host(name,    octets, i) {
        if (name !~ /^[0-9.]+$/) {
            sub(/\.$/, "", name)
            return hostname(name)
        }
        if (split(name, octets, /\./) != 4) return 0
        for (i = 1; i <= 4; i++) {
            if (octets[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || octets[i] > 255) return 0
        }
        return 1
    }

    BEGIN {
        printf "%s", "" > rules
        printf "%s", "" > backends
        fallback = "be_drop"
    }

    FNR == 1 { sub(/^\357\273\277/, "") }
    {
        sub(/#.*/, "")
        sub(/^[[:space:]]+/, "")
        sub(/[[:space:]]+$/, "")
        if ($0 == "") next
        fields = split($0, route, ":")
        if (fields != 3 && (fields != 4 || route[4] != "v2")) fail("expected sni:host:port[:v2]")

        sni = tolower(route[1])
        target = route[2]
        port = route[3]
        suffix_wildcard = sni ~ /^\*\./
        prefix_wildcard = sni ~ /\.\*$/
        if (suffix_wildcard) {
            name = substr(sni, 3)
        } else if (prefix_wildcard) {
            name = substr(sni, 1, length(sni) - 2)
        } else {
            name = sni
        }
        if (sni != "*" && !hostname(name)) fail("invalid SNI name or wildcard")
        if (!target_host(target)) fail("invalid backend IPv4 address or hostname")
        if (port !~ /^[0-9]+$/ || port < 1 || port > 65535) fail("port must be 1..65535")
        if (seen[sni]++) next

        backend = "be_" ++count
        if (sni == "*") {
            fallback = backend
        } else if (suffix_wildcard) {
            printf "    use_backend %s if { req.ssl_sni -m end -i .%s } !{ req.ssl_sni -m beg . }\n", backend, name > rules
        } else if (prefix_wildcard) {
            printf "    use_backend %s if { req.ssl_sni -m beg -i %s. } !{ req.ssl_sni -m str -i %s. }\n", backend, name, name > rules
        } else {
            printf "    use_backend %s if { req.ssl_sni -m str -i %s }\n", backend, name > rules
        }
        proxy = fields == 4 ? " send-proxy-v2" : ""
        printf "backend %s\n    # %s\n    server target %s:%d%s\n\n", backend, sni, target, port, proxy > backends
    }

    END { printf "    default_backend %s\n", fallback > rules }
' "$routes"

awk -v rules="$tmp/rules" -v backends="$tmp/backends" '
    $0 == "#@RULES" { file = rules; rule_markers++ }
    $0 == "#@BACKENDS" { file = backends; backend_markers++ }
    file != "" {
        while ((status = getline line < file) > 0) print line
        if (status < 0) exit 1
        close(file)
        file = ""
        next
    }
    { print }
    END {
        if (rule_markers != 1 || backend_markers != 1) {
            print "render: expected one #@RULES and one #@BACKENDS marker" > "/dev/stderr"
            exit 1
        }
    }
' "$base" > "$tmp/haproxy.cfg"

haproxy -c -f "$tmp/haproxy.cfg"
mv -f -- "$tmp/haproxy.cfg" "$out"
printf 'render: %s -> %s\n' "$routes" "$out"
