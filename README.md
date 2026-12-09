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
- `*` задаёт запасной сервер независимо от позиции строки. Он принимает неизвестные и отсутствующие SNI, а также обычный TCP-трафик после проверки ClientHello. Без `*` такие соединения закрываются. При ECH маршрутизация использует видимое внешнее SNI, если оно есть.
- Адрес назначения — IPv4 или DNS-имя, порт — от 1 до 65535. HAProxy разрешает DNS-имя при загрузке конфига. Для IDN используйте Punycode.
- Суффикс `:v2` включает PROXY protocol v2 для этого маршрута. HAProxy передаёт бэкенду адрес и порт клиента перед исходным TCP-потоком. Без суффикса HAProxy передаёт только исходный поток. Суффикс можно указать и для wildcard, и для `*`.
- Разрешены пустые строки и комментарии после `#`. Кавычки и пробелы вокруг двоеточий не нужны. Поддерживаются файлы с LF или CRLF и UTF-8 BOM.

## Запуск

Нужны Linux с Docker Engine и Docker Compose, свободный TCP-порт 443 и доступ к серверам из `routes.conf`. В WSL2 команды выполняются в дистрибутиве с нативным Docker Engine. Compose использует сеть хоста, `restart: always`, capability `NET_ADMIN` и `nofile=1048576` для soft и hard.

HAProxy выбирает число потоков автоматически по доступным CPU. Серверу с одним доступным логическим CPU подходит тот же Compose.

Для пересылки данных включён `option splice-auto`. HAProxy сам решает, когда использовать Linux splice для передачи TCP.

**Локальный образ**

```bash
docker build -t sni-router:local ./image
docker compose up -d
```

**Образ из GHCR**

Достаточно разместить рядом `docker-compose.yml` и `routes.conf`. Подставьте имя своего пакета. Для приватного пакета сначала выполните `docker login ghcr.io` с доступом на чтение пакета.

```bash
export SNI_ROUTER_IMAGE=ghcr.io/owner/repo:latest
docker compose pull
docker compose up -d
```

GitHub Actions собирает образ и проверяет `routes.conf` перед публикацией для `linux/amd64` и `linux/arm64`. Ветка по умолчанию получает тег `latest`, сборки получают тег `sha-<коммит>`, а Git-тег вида `v1.2.3` даёт тег образа `1.2.3`.

## Проверка и обновление маршрутов

```bash
# Проверить routes.conf в отдельном контейнере
docker compose run --rm --entrypoint render sni-router

# Применить новый список маршрутов к запущенному контейнеру
docker compose exec -T sni-router reload

# Посмотреть сгенерированный конфиг и сообщения HAProxy
docker compose exec -T sni-router cat /run/haproxy/haproxy.cfg
docker compose logs -f sni-router

# Проверить сертификат выбранного сервера
openssl s_client -connect ROUTER_IP:443 -servername a.example.com </dev/null
```

При запуске и reload скрипт `render` собирает конфиг во временном каталоге, запускает `haproxy -c` и атомарно заменяет рабочий файл после успешной проверки. Ошибка в маршрутах оставляет прежний конфиг и запущенный worker. После reload новые соединения обрабатывает новый worker, а открытые соединения продолжаются на прежнем. Монтирование каталога позволяет сохранять `routes.conf` через атомарную замену файла из редактора.

## Xray

- Клиент обращается по адресу HAProxy. Значение `serverName` выбирает строку в `routes.conf` и должно входить в `serverNames` соответствующего Reality-бэкенда.
- `xtls-rprx-vision` согласовывается на клиенте и на сервере. HAProxy маршрутизирует начальный ClientHello, а дальше передаёт байты TCP независимо от выбранного Xray flow.
- `timeout tunnel 1h` — время бездействия на стороне HAProxy. Если разрыв по бездействию должен первым обрабатывать Xray, задайте его `policy.levels.<уровень>.connIdle` меньше этого значения. `timeout connect 5s` относится к установлению TCP-соединения с бэкендом, а HAProxy ждёт ClientHello до 5 секунд.
- Для маршрутов с `:v2` задайте на соответствующем входящем подключении Xray `streamSettings.sockopt.acceptProxyProtocol: true`. Для маршрутов без суффикса на бэкенде должен приниматься обычный TCP-поток. [Документация Xray](https://xtls.github.io/en/config/transports/sockopt.html#acceptproxyprotocol)

