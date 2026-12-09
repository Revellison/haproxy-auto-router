# SNI-маршрутизатор на HAProxy

HAProxy принимает TCP-соединения на порту 443, читает имя SNI из TLS ClientHello и передаёт исходный поток выбранному серверу. TLS-сессию и сертификат обслуживает бэкенд. Это подходит, например, для публикации нескольких Xray-серверов через один адрес.

```text
Клиент ── TCP/TLS :443 ──► HAProxy ── TCP/TLS ──► сервер из routes.conf
```

## Маршруты

В [routes.conf](routes.conf) одна строка задаёт один маршрут в формате `sni:host:port[:v2]`.

```text
a.example.com:10.0.0.11:443:v2
b.example.com:10.0.0.12:443
*.cdn.example.org:10.0.0.13:8443
*:10.0.0.99:443
```

- Маршруты проверяются сверху вниз без учёта регистра. При пересечении правил срабатывает первое совпадение. Из одинаковых записей SNI используется первая.
- `*.cdn.example.org` покрывает `img.cdn.example.org` и `img.eu.cdn.example.org`. Сам `cdn.example.org` можно задать отдельно.
- `edge-demo.*:10.0.0.14:443` направляет имена вида `edge-demo.example.com` и `edge-demo.example.org` на один бэкенд. После `edge-demo.` должна быть хотя бы одна часть доменного имени.
- `*` задаёт запасной сервер независимо от позиции строки. Он принимает неизвестные и отсутствующие SNI, а также обычный TCP-трафик после проверки ClientHello. Без `*` такие соединения закрываются. При ECH маршрутизация использует видимое внешнее SNI, если оно есть.
- Адрес назначения — IPv4 или DNS-имя, порт — от 1 до 65535. HAProxy разрешает DNS-имя при загрузке конфига. Для IDN используйте Punycode.
- Суффикс `:v2` включает PROXY protocol v2 для этого маршрута. HAProxy передаёт бэкенду адрес и порт клиента перед исходным TCP-потоком. Без суффикса HAProxy передаёт только исходный поток. Суффикс можно указать и для wildcard, и для `*`.
- Разрешены пустые строки и комментарии после `#`. Кавычки и пробелы вокруг двоеточий не нужны. Поддерживаются файлы с LF или CRLF и UTF-8 BOM.



**Установка из образа**

Достаточно разместить рядом `docker-compose.yml` и `routes.conf`.

```dockerfile
services:
  sni-router:
    image: ghcr.io/revellison/haproxy-auto-router:latest
    network_mode: host
    restart: always
    cap_add:
      - NET_ADMIN
    ulimits:
      nofile:
        soft: 1048576
        hard: 1048576
    volumes:
      - ./:/etc/sni-router
```

```bash
docker compose pull && docker compose up -d && docker compose logs -f
```

- Для маршрутов с `:v2` задайте на соответствующем входящем подключении Xray `streamSettings.sockopt.acceptProxyProtocol: true`. Для маршрутов без суффикса на бэкенде должен приниматься обычный TCP-поток. [Документация Xray](https://xtls.github.io/en/config/transports/sockopt.html#acceptproxyprotocol)
