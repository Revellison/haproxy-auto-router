FROM haproxy:3.2

USER root
COPY --chmod=644 haproxy.base.cfg /usr/local/etc/haproxy/haproxy.base.cfg
COPY --chmod=755 render.sh /usr/local/bin/render
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint
COPY --chmod=755 reload.sh /usr/local/bin/reload

ENTRYPOINT ["/usr/local/bin/entrypoint"]
