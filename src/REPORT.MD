## Отчёт по проекту DO9_Monitoring
Выполнил: LimonJohn

## Содержание

- [Part 1. Получение метрик и логов](#part-1-получение-метрик-и-логов)
- [Part 2. Визуализация](#part-2-визуализация)
- [Part 3. Отслеживание критических событий](#part-3-отслеживание-критических-событий)
- [Полезные команды (любая часть)](#полезные-команды-любая-часть)

## Part 1. Получение метрик и логов

1. Использовать Docker Swarm из первого проекта.  
Vagrantfile, docker-compose.swarm.yml, nginx.conf и скрипты создания Swarm лежат в текущем репозитории. Исходники Java-сервисов и Dockerfile'ы в него намеренно не входят: приложение использует готовые образы.
2. Написать при помощи библиотеки Micrometer сборщики метрик приложения.

В четыре сервиса (`booking-service`, `report-service`, `gateway-service`, `session-service`) добавлены зависимости
`spring-boot-starter-actuator` и `io.micrometer:micrometer-registry-prometheus` в `pom.xml`, а в
`application.properties` (`management.endpoints.web.exposure.include=prometheus,health,info`) - каждый сервис
отдаёт метрики на `/actuator/prometheus`. Логика приложения не менялась: добавлены только счётчики (инкременты в существующем коде) и, для gateway/session, новый фильтр запросов.

| Метрика | Сервис | Точка счётчика |
|---|---|---|
| количество отправленных сообщений в rabbitmq | booking | `booking_messages_sent_total` - `QueueProducer.putStatistics` |
| количество бронирований | booking | `booking_bookings_total` - после успешного сохранения брони в `bookHotel` |
| количество обработанных сообщений в rabbitmq | report | `report_messages_processed_total` - `QueueConsumer.processMessage` |
| количество полученных запросов на gateway | gateway | `gateway_requests_total` - `RequestsCountFilter` на `/api/v1/gateway/*` |
| количество запросов на авторизацию пользователей | session | `session_auth_requests_total` - `RequestsCountFilter` на `/api/v1/auth/*` |

Для gateway/session запросы считает отдельный `OncePerRequestFilter`, зарегистрированный через
`FilterRegistrationBean` с ограниченным URL-паттерном, чтобы скрейпы самого Prometheus не учитывались в счётчике.

Четыре инструментированных сервиса опубликованы в Docker Hub как `elinorco/<service>:v4.0`
(booking, gateway, report, session). Hotel, loyalty и payment остаются на `v3.0`.

Проверка счётчиков через Prometheus (после генерации нагрузки):  
![Pt1_prom_counters](screenshots/Pt1_prom_counters.png)

3. Добавить логи приложения с помощью Loki.

Loki развёрнут в стеке мониторинга (конфиг `src/monitoring/loki/loki-config.yml`). На каждой ноде кластера в режиме
`deploy.mode: global` работает `promtail`, который по Docker socket находит контейнеры, читает их stdout-логи
из `/var/lib/docker/containers` и пушит их в Loki. Логи помечаются метками `container`, `service`, `stack`
(`do7` / `monitoring`) и `swarm_node` (конфиг `src/monitoring/promtail/promtail-config.yml`). Запрос к логам
выполняется языком LogQL.

Пример запроса из браузера (Loki API):
```
http://localhost:3100/loki/api/v1/query_range?query={stack=%22do7%22,%20service=%22do7_gateway%22}
```

![Pt1_loki_logs](screenshots/Pt1_loki_logs.png)

4. Создать новый стек для Docker Swarm из сервисов с Prometheus Server, Loki, node-exporter, blackbox-exporter, cAdvisor. Проверить получение метрик на порту 9090 через браузер.

Создан отдельный стек мониторинга (`src/monitoring/docker-compose.monitoring.yml`), развернутый рядом со стеком
приложения поверх той же оверлейной сети `do7_default`:

| Сервис | Образ | Назначение |
|---|---|---|
| `prometheus` | prom/prometheus:v2.49.1 | сбор и хранение метрик, веб-интерфейс на 9090 |
| `loki` | grafana/loki:2.9.6 | хранение и запрос логов приложения |
| `promtail` | grafana/promtail:2.9.6 | сбор логов со всех нод, доставка в Loki |
| `node-exporter` | prom/node-exporter:v1.7.0 (global) | метрики ОС каждой ноды |
| `cadvisor` | gcr.io/cadvisor/cadvisor:v0.47.2 (global) | метрики docker-контейнеров каждой ноды |
| `blackbox-exporter` | prom/blackbox-exporter:v0.25.0 | активная проверка доступности `https://google.com` |

Конфигурация скрейпинга - `src/monitoring/prometheus/prometheus.yml`: три ноды кластера
(`192.168.200.101-103`), сервисы приложения (booking/report/gateway/session на `/actuator/prometheus`),
blackbox (probe google.com), сам Prometheus. Развёртывание: `src/scripts/deploy-monitoring.sh`.

Проверка получение метрик через браузер на `http://localhost:9090` - страница Targets, все таргеты в статусе UP:

![Pt1_prom_targets](screenshots/Pt1_prom_targets.png)

Проверка корректности метрик сервисов приложения в интерфейсе Prometheus:

![Pt1_prom_actuator](screenshots/Pt1_prom_actuator.png)

### Изменения в `docker-compose.monitoring.yml` (Part 1)

Создан `src/monitoring/docker-compose.monitoring.yml`, в него добавлены сервисы сбора и хранения:

- **Добавлен `prometheus`** (`prom/prometheus:v2.49.1`): команда `--config.file=/etc/prometheus/prometheus.yml`,
  `--storage.tsdb.path=/prometheus`, `--storage.tsdb.retention.time=168h`; порт `9090` (ingress);
  config `prometheus_config`; volume `prometheus_data`; закреплён на `worker01`.
- **Добавлен `loki`** (`grafana/loki:2.9.6`): config `loki_config` → `/etc/loki/local-config.yaml`; порт `3100`;
  volume `loki_data`; закреплён на `worker01`.
- **Добавлен `promtail`** (`grafana/promtail:2.9.6`): `deploy.mode: global` (по одной задаче на ноду);
  монтирует `/var/run/docker.sock` и `/var/lib/docker/containers:ro`; config `promtail_config`.
- **Добавлен `node-exporter`** (`prom/node-exporter:v1.7.0`): `deploy.mode: global`, публикация порта `9100`
  в режиме `mode: host` (обращение к конкретной ноде, а не через балансировку), монтирует `/proc`, `/sys`,
  `/` (rootfs) в режиме `ro`; `--path.rootfs=/rootfs` и т.д.
- **Добавлен `cadvisor`** (`gcr.io/cadvisor/cadvisor:v0.47.2`): `deploy.mode: global`, `privileged: true`,
  публикация `8080` в режиме `mode: host`, монтирует `/var/run`, `/sys`, `/var/lib/docker`, `/dev/disk` (ro).
- **Добавлен `blackbox-exporter`** (`prom/blackbox-exporter:v0.25.0`): config `blackbox_config`; закреплён на `worker01`.

Также добавлены секции `configs` (`prometheus_config`, `loki_config`, `promtail_config`, `blackbox_config`)
и `volumes` (`prometheus_data`, `loki_data`); сеть `do7_default` подключена как `external`, чтобы стек
мониторинга видел сервисы приложения по DNS-именам.

### Конфигурации сервисов мониторинга (Part 1)

**`src/monitoring/prometheus/prometheus.yml`** - глобальные настройки скрейпинга и список джобов. Сервисы
приложения скрейпятся по `/actuator/prometheus`, инфраструктура - по статическим IP нод, blackbox - через
`relabel_configs`, которые подменяют адрес цели на `blackbox-exporter:9115`:

```yaml
global:
  scrape_interval: 15s
  evaluation_interval: 15s
  scrape_timeout: 10s

scrape_configs:
  - job_name: "prometheus"
    static_configs:
      - targets: ["localhost:9090"]

  - job_name: "booking-service"
    metrics_path: /actuator/prometheus
    static_configs:
      - targets: ["booking:8083"]
  # report-service :8086, gateway-service :8087, session-service :8081 - аналогично

  - job_name: "node_exporter"
    static_configs:
      - targets: ["192.168.200.101:9100", "192.168.200.102:9100", "192.168.200.103:9100"]

  - job_name: "cadvisor"
    static_configs:
      - targets: ["192.168.200.101:8080", "192.168.200.102:8080", "192.168.200.103:8080"]

  - job_name: "blackbox"
    metrics_path: /probe
    params:
      module: [http_2xx]
    static_configs:
      - targets: ["https://google.com"]
    relabel_configs:
      - source_labels: [__address__]
        target_label: __param_target
      - source_labels: [__param_target]
        target_label: instance
      - target_label: __address__
        replacement: blackbox-exporter:9115
```

#### Скрейпинг сервисов приложения

Prometheus работает по pull-модели: раз в `scrape_interval` (15s) он сам делает HTTP GET на цель и парсит
текстовый формат, а метрика `up{job=...}` показывает результат скрейпа (`1` - цель ответила, `0` - недоступна).
Куда именно обращаться, задаёт `metrics_path`: по умолчанию `/metrics`, но Spring Boot отдаёт метрики
Actuator'а на `/actuator/prometheus`, поэтому у четырёх сервисов путь переопределён. Эндпоинт существует
благодаря `spring-boot-starter-actuator` и `micrometer-registry-prometheus` и открыт в `application.properties`
(`management.endpoints.web.exposure.include=prometheus,health,info`). Цели - не IP, а DNS-имена сервисов в
оверлейной сети `do7_default` (`booking:8083` и т.д.): Swarm-DNS резолвит их во внутренний порт контейнера,
наружу он не публикуется.

**`src/monitoring/loki/loki-config.yml`** - хранение чанков и индекса на локальном filesystem, схема `v11` через `boltdb-shipper`, срок хранения 336 ч (14 суток):

```yaml
auth_enabled: false
server:
  http_listen_port: 3100
common:
  path_prefix: /loki
  storage:
    filesystem:
      chunks_directory: /loki/chunks
      rules_directory: /loki/rules
  replication_factor: 1
  ring:
    instance_addr: 127.0.0.1
    kvstore:
      store: inmemory
schema_config:
  configs:
    - from: 2020-10-24
      store: boltdb-shipper
      object_store: filesystem
      schema: v11
      index:
        prefix: index_
        period: 24h
limits_config:
  retention_period: 336h
  reject_old_samples: true
  reject_old_samples_max_age: 336h
```

#### Как Loki хранит логи и как их достать

Loki индексирует только метки, а не текст, поэтому хранение дешёвое. Набор меток задаёт поток
(`{stack="do7", service="do7_gateway", ...}`). Строки потока копятся в памяти и сбрасываются на диск
**чанком** - сжатым (gzip) куском логов одного потока; он закрывается по первому порогу (дефолты Loki):
~1.5 МБ, 1 ч жизни, 30 мин простоя. **Индекс** хранит связь «метки - чанки с их временными диапазонами»:
`boltdb-shipper`, схема `v11`, период 24h, файлы с префиксом `index_`. Backend - локальный filesystem в томе
`loki_data` (`/loki/chunks`, `/loki/index`), при необходимости меняется на S3 сменой `object_store`. Запрос
LogQL - это селектор по меткам плюс фильтры: Loki берёт из индекса нужные чанки, распаковывает и фильтрует
строки. Достать логи можно через HTTP API `query_range`/`query`, Grafana Explore (datasource `loki`) или CLI
`logcli`. В конфиге задан `retention_period: 336h`; удаление старых данных зависит от настроек compactor.

**`src/monitoring/promtail/promtail-config.yml`** - promtail находит контейнеры через Docker SD
(`docker_sd_configs`), а `relabel_configs` превращают служебные метки Docker в удобные `container`, `stack`,
`service`, `swarm_node`; пушит логи в `http://loki:3100`:

```yaml
clients:
  - url: http://loki:3100/loki/api/v1/push
scrape_configs:
  - job_name: docker
    docker_sd_configs:
      - host: unix:///var/run/docker.sock
        refresh_interval: 5s
    relabel_configs:
      - source_labels: ["__meta_docker_container_name"]
        regex: "/(.*)"
        target_label: "container"
      - source_labels: ["__meta_docker_container_label_com_docker_stack_namespace"]
        target_label: "stack"
      - source_labels: ["__meta_docker_container_label_com_docker_swarm_service_name"]
        target_label: "service"
      - source_labels: ["__meta_docker_container_label_com_docker_swarm_node_id"]
        target_label: "swarm_node"
```

**`src/monitoring/blackbox/blackbox.yml`** - модуль `http_2xx`, которым Prometheus проверяет доступность
`https://google.com` (успех = коды 200/201/202/204):

```yaml
modules:
  http_2xx:
    prober: http
    timeout: 5s
    http:
      valid_http_versions: ["HTTP/1.1", "HTTP/2.0"]
      valid_status_codes: [200, 201, 202, 204]
      preferred_ip_protocol: ip4
```

#### Зачем blackbox нужен relabel_configs

`blackbox-exporter` - multi-target: один процесс проверяет много целей, а сама цель передаётся ему параметром
`target`, а не адресом скрейпа. Prometheus всегда скрейпит адрес из `__address__` по `metrics_path`, поэтому
работают три правила: `__address__` копируется в `__param_target` (проверяемый URL уходит в query-параметр
`target`), `__param_target` копируется в `instance` (в метриках видно `instance="https://google.com"`, а не
адрес экспортёра), а `__address__` затирается на `blackbox-exporter:9115` (запрос уходит экспортёру, а не на
google.com). Итог одного скрейпа: `GET /probe?module=http_2xx&target=https://google.com`, серия
`probe_success{instance="https://google.com"}`. Без этих правил Prometheus пошёл бы напрямую на google.com по
пути `/probe`, и скрейп упал бы.

### Полезные команды для поиска неполадок (Part 1)

#### 1. Проверка состояния Swarm и стеков
```bash
# Состояние нод кластера
docker node ls

# Список стеков
docker stack ls

# Сервисы стека приложения do7
docker stack services do7

# Сервисы стека мониторинга
docker stack services monitoring
```

#### 2. Готовность Prometheus и Loki
```bash
# Проверка готовности Prometheus
curl -s http://localhost:9090/-/ready

# Проверка готовности Loki
curl -s http://localhost:3100/ready
```

#### 3. Проверка таргетов Prometheus (UP/DOWN)
```bash
curl -s "http://localhost:9090/api/v1/targets?state=any" |   python3 -c "
import sys,json
d=json.load(sys.stdin)
for t in d['data']['activeTargets']:
  print(f"{t['labels'].get('job'):>20}  {t['health']}  {t['scrapeUrl']}")
"
```

#### 4. Проверка счётчиков приложения (Micrometer/Prometheus)
```bash
# Все 5 целевых счётчиков одним запросом
curl -s --get --data-urlencode 'query={__name__=~"booking_bookings_total|booking_messages_sent_total|report_messages_processed_total|gateway_requests_total|session_auth_requests_total"}'   http://localhost:9090/api/v1/query |   python3 -c "
import sys,json
r=json.load(sys.stdin)['data']['result']
for x in r:
  m=x['metric']
  print(f"{m['__name__']:<40} job={m.get('job')} instance={m.get('instance')}  value={x['value'][1]}")
"
```

#### 5. Просмотр логов ключевых сервисов (Docker Swarm)
```bash
# Логи gateway (запросы через nginx)
docker service logs --tail 40 do7_gateway

# Логи booking (появление booking_bookings_total, отправка в RabbitMQ)
docker service logs --tail 40 do7_booking

# Логи report (обработка сообщений из RabbitMQ)
docker service logs --tail 40 do7_report

# Логи session (авторизация)
docker service logs --tail 40 do7_session

# Логи nginx
docker service logs --tail 30 do7_nginx
```

#### 6. Проверка логов приложения в Loki (LogQL)
```bash
# Последние логи стека do7 за последние 10 минут
end=$(date +%s)000000000
start=$(( $(date +%s) - 600 ))000000000
curl -s -G "http://localhost:3100/loki/api/v1/query_range"   --data-urlencode 'query={stack="do7"}'   --data-urlencode "start=$start"   --data-urlencode "end=$end"   --data-urlencode 'limit=50' |   python3 -c "
import sys,json
d=json.load(sys.stdin)
for s in d['data']['result']:
  for v in s['values'][:5]:
    print(v[1])
"
```

#### 7. Node Exporter / файловые метрики (проверка rootfs-фикса)
```bash
# Проверка, что файловые метрики собраны без device_error (должно быть 0 по всем точкам)
curl -s --get --data-urlencode 'query=node_filesystem_device_error'   http://localhost:9090/api/v1/query |   python3 -c "
import sys,json
r=json.load(sys.stdin)['data']['result']
ok = all(float(x['value'][1]) == 0.0 for x in r)
print('ALL device_error==0:', ok, '| series:', len(r))
"
```

#### 8. Blackbox Exporter (проверка доступности внешних ресурсов)
```bash
# Статус проверки google.com (должно быть 1)
curl -s --get --data-urlencode 'query=probe_success{job="blackbox", instance="https://google.com"}'   http://localhost:9090/api/v1/query |   python3 -c "
import sys,json
r=json.load(sys.stdin)['data']['result']
print(r[0]['value'][1] if r else 'no data')
"
```

#### 9. Smoke-тест приложения через nginx (проверка проксирования)
```bash
# Проверка доступности публичного API (через nginx:8000)
curl -s -o /dev/null -w "HTTP %{http_code}
" http://localhost:8000/api/v1/gateway/hotels
```

#### 10. Диагностика DNS (при transient ошибках apk/curl во время сборки)
```bash
# Проверка резолва с нод Swarm (manager01)
cd observability-stack && vagrant ssh manager01 -c 'getent ahostsv4 dl-cdn.alpinelinux.org | head -1; getent ahostsv4 registry-1.docker.io | head -1; printf "loop:"; for i in 1 2 3 4 5; do getent ahostsv4 dl-cdn.alpinelinux.org >/dev/null 2>&1 && printf "." || printf "x"; done; echo'
```

## Part 2. Визуализация

1. Развернуть grafana как новый сервис в стеке мониторинга.

Grafana добавлена сервисом `grafana` в `src/monitoring/docker-compose.monitoring.yml` (образ
`grafana/grafana:10.4.3`, публикует порт 3000, закреплён на `worker01`). Логин по умолчанию - `admin` / `admin`.

Провижининг (datasource'ы и дашборд) раздаётся через Docker Swarm configs, а не бинд-маунтами: каталог
`/vagrant` существует только на `manager01`, а сервис может стартовать на любой ноде, поэтому файлы
конфигурации приезжают из configs:

| config | точка монтирования | назначение |
|---|---|---|
| `grafana_datasources_config` | `/etc/grafana/provisioning/datasources/datasources.yml` | datasource'ы Prometheus (`uid: prometheus`, `http://prometheus:9090`) и Loki (`uid: loki`, `http://loki:3100`) |
| `grafana_dashboards_provider_config` | `/etc/grafana/provisioning/dashboards/provider.yml` | провайдер дашбордов, каталог `/etc/grafana/dashboards` |
| `grafana_dashboard_json` | `/etc/grafana/dashboards/app-monitoring.json` | сам дашборд |

Файлы лежат в `src/monitoring/grafana/`. Деплой: `src/scripts/deploy-monitoring.sh` (заливает дерево
`src/monitoring` на `manager01` и пересоздаёт стек).

Проверка, что datasource'ы поднялись и доступны:
```bash
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:3000/api/health
curl -s -u admin:admin http://localhost:3000/api/datasources
curl -s -u admin:admin http://localhost:3000/api/datasources/uid/prometheus/health
curl -s -u admin:admin http://localhost:3000/api/datasources/uid/loki/health
```

2. Добавить в Grafana дашборд с метриками

Дашборд `DO9 Monitoring - App & Nodes` (uid `do9-monitoring`) содержит 15 панелей: количество нод,
контейнеров и стеков кластера, суммарное число CPU, доступность `google.com`, потребление CPU по сервисам
и по ядрам/узлам, затраченную RAM, доступную и занятую память, счётчики RabbitMQ (отправка/обработка),
бронирования, запросы gateway и авторизации, а также логи приложения из Loki.

| Панель | Источник | Запрос |
|---|---|---|
| Количество нод | node_exporter | `count(count by (instance) (node_uname_info{job="node_exporter"}))` |
| Количество контейнеров | cadvisor | `count(container_last_seen{job="cadvisor"})` |
| Количество стеков | cadvisor | `count(count by (container_label_com_docker_stack_namespace) (container_last_seen{job="cadvisor", container_label_com_docker_stack_namespace!=""}))` |
| Количество CPU | node_exporter | `count(node_cpu_seconds_total{job="node_exporter",mode="idle"})` |
| Доступность google.com | blackbox | `probe_success{job="blackbox",instance="https://google.com"}` |
| Использование CPU по сервисам | cadvisor | `sum(rate(container_cpu_usage_seconds_total{container_label_com_docker_swarm_service_name!=""}[5m])) by (container_label_com_docker_swarm_service_name)` |
| Использование CPU по ядрам и узлам | node_exporter | `sum(rate(node_cpu_seconds_total{job="node_exporter",mode!="idle"}[5m])) by (instance)` |
| Затраченная RAM | cadvisor | `sum(container_memory_usage_bytes{container_label_com_docker_swarm_service_name!=""}) by (container_label_com_docker_swarm_service_name)` |
| Доступная и занятая память | node_exporter | `node_memory_MemAvailable_bytes{job="node_exporter"}` / `node_memory_MemTotal_bytes{job="node_exporter"} - node_memory_MemAvailable_bytes{job="node_exporter"}` |
| Отправленные в rabbitmq | booking | `booking_messages_sent_total` |
| Обработанные в rabbitmq | report | `report_messages_processed_total` |
| Количество бронирований | booking | `booking_bookings_total` |
| Запросы на gateway | gateway | `gateway_requests_total` |
| Запросы на авторизацию | session | `session_auth_requests_total` |
| Логи приложения | Loki (LogQL) | `{stack="do7"}` |

Дашборд в браузере (`http://localhost:3000`, datasource'ы и панели наполнены данными):
![Pt2_grafana_dashboard](screenshots/Pt2_grafana_dashboard.png)

### Изменения в `docker-compose.monitoring.yml` (Part 2)

- **Добавлен `grafana`** (`grafana/grafana:10.4.3`): публикует порт `3000`; закреплён на `worker01`;
  `restart_policy: on-failure`; переменные `GF_SECURITY_ADMIN_USER/PASSWORD=admin`, `GF_PATHS_PROVISIONING`
  и `GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH`.
- **Добавлены swarm-конфиги** `grafana_datasources_config`, `grafana_dashboards_provider_config`,
  `grafana_dashboard_json` (файлы из `src/monitoring/grafana/`); сервис монтирует их в `/etc/grafana/...`.

### Конфигурации Grafana (провижининг)

**`src/monitoring/grafana/provisioning/datasources/datasources.yml`** - два datasource'а с фиксированными
`uid` (`prometheus`, `loki`), чтобы ссылки в дашборде были стабильны; Prometheus - источник по умолчанию:

```yaml
apiVersion: 1
datasources:
  - name: Prometheus
    type: prometheus
    uid: prometheus
    access: proxy
    url: http://prometheus:9090
    isDefault: true
  - name: Loki
    type: loki
    uid: loki
    access: proxy
    url: http://loki:3100
    jsonData:
      maxLines: 1000
```

**`src/monitoring/grafana/provisioning/dashboards/provider.yml`** - провайдер дашбордов: читает JSON из
`/etc/grafana/dashboards` и перечитывает каталог каждые 10 секунд:

```yaml
apiVersion: 1
providers:
  - name: 'default'
    orgId: 1
    folder: ''
    type: file
    disableDeletion: false
    updateIntervalSeconds: 10
    options:
      path: /etc/grafana/dashboards
```

### Полезные команды (Part 2)

```bash
# Готовность Grafana и список datasource'ов с их uid
curl -s http://localhost:3000/api/health
curl -s -u admin:admin http://localhost:3000/api/datasources | python3 -c "import sys,json;[print(d['uid'],d['type'],d['url']) for d in json.load(sys.stdin)]"

# Проверка подключения datasource'ов к бэкендам
curl -s -u admin:admin http://localhost:3000/api/datasources/uid/prometheus/health
curl -s -u admin:admin http://localhost:3000/api/datasources/uid/loki/health

# Найти дашборд и посчитать панели
curl -s -u admin:admin "http://localhost:3000/api/search?query=DO9" | python3 -c "import sys,json;[print(d['uid'],d['title']) for d in json.load(sys.stdin)]"
curl -s -u admin:admin http://localhost:3000/api/dashboards/uid/do9-monitoring | python3 -c "import sys,json;print('panels:',len(json.load(sys.stdin)['dashboard']['panels']))"

# Выполнить запрос через прокси Grafana (проверка, что datasource реально отдаёт данные)
curl -s -u admin:admin "http://localhost:3000/api/datasources/proxy/uid/prometheus/api/v1/query?query=up" | head -c 200
```

## Part 3. Отслеживание критических событий

1. Развернуть Alert Manager как новый сервис в стеке мониторинга.

Alertmanager добавлен сервисом `alertmanager` в `src/monitoring/docker-compose.monitoring.yml`
(образ `prom/alertmanager:v0.27.0`, порт 9093, закреплён на `worker01`). Конфиг приходит swarm-конфигом
`alertmanager_config` в `/etc/alertmanager/alertmanager.yml` - по той же причине, что у Grafana
(`/vagrant` есть только на `manager01`). `prometheus.yml` получил `rule_files` с правилами и блок
`alerting.alertmanagers` с адресом `alertmanager:9093`.

```yaml
rule_files:
  - /etc/prometheus/alert-rules.yml
alerting:
  alertmanagers:
    - static_configs:
        - targets: ["alertmanager:9093"]
```

Проверка:
```bash
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9093/-/healthy
curl -s http://localhost:9093/api/v2/status
curl -s http://localhost:9090/api/v1/alertmanagers   # должен показать активный alertmanager:9093
```

#### Как Prometheus и Alertmanager взаимодействуют

Связь односторонняя: Prometheus сам отправляет алерты в Alertmanager (push), обратно ничего не запрашивает.
Раз в `evaluation_interval` (15s) Prometheus прогоняет правила: `inactive` (условие ложно), `pending` (истина,
но не выдержан `for: 1m`), `firing`. Для сработавшего алерта он делает POST `/api/v2/alerts` на
`alertmanager:9093`, передавая метки, аннотации и timestamps (не метрики); идентичность алерта - его набор
меток. Если Alertmanager недоступен, алерты остаются у Prometheus (`droppedAlertmanagers`). Alertmanager
дедуплицирует по меткам, группирует (`group_by: [alertname]`, `group_wait: 10s`), применяет silences и
inhibition, маршрутизирует в получателя `default` и рассылает в email и Telegram, повторяя не чаще
`repeat_interval: 1h`. Когда условие спало, Prometheus шлёт resolved, и при `send_resolved: true`
Alertmanager отправляет уведомление «resolved». HA делается не в Prometheus, а gossip-кластером между самими
Alertmanager (порт 9094); у нас один инстанс.

2. Добавить критические события.

Правила лежат в `src/monitoring/prometheus/alert-rules.yml` (группа `critical-events`), подключаются
через `rule_files`:

| Критическое событие | Alert | PromQL | for |
|---|---|---|---|
| доступная память < 100 Мб | `NodeMemoryAvailableLow` | `node_memory_MemAvailable_bytes{job="node_exporter"} < 100 * 1024 * 1024` | 1m |
| затраченная RAM > 1 Гб | `ServiceMemoryUsageHigh` | `sum(container_memory_usage_bytes{container_label_com_docker_swarm_service_name!=""}) by (container_label_com_docker_swarm_service_name) > 1024 * 1024 * 1024` | 1m |
| использование CPU по сервису > 10% | `ServiceCpuUsageHigh` | `sum(rate(container_cpu_usage_seconds_total{container_label_com_docker_swarm_service_name!=""}[5m])) by (container_label_com_docker_swarm_service_name) * 100 > 10` | 1m |

Все правила с `severity: critical`. Проверка загрузки и состояния правил:
```bash
curl -s http://localhost:9090/api/v1/rules
curl -s http://localhost:9093/api/v2/alerts
```

3. Настроить получение оповещений через личные email и Телеграм.

Получатель один - `default` в `src/monitoring/alertmanager/alertmanager.yml`, с двумя каналами:
`email_configs` (SMTP `smtp.gmail.com:587`, пароль приложения) и `telegram_configs` (`bot_token`, `chat_id`).

Секреты в репозиторий не попадают: в git лежит шаблон `alertmanager.yml` с плейсхолдерами `${EMAIL}`,
`${APP_PASSWORD}`, `${BOT_TOKEN}`, `${CHAT_ID}`, а реальные значения - в `alertmanager.env`
(добавлен в `.gitignore`, рядом есть `alertmanager.env.example`). На этапе деплоя `deploy-monitoring.sh`
копирует дерево `src/monitoring` во временный каталог, подставляет значения через `envsubst` и заливает
результат на `manager01`, поэтому реальные креды есть только на ноде.

```yaml
receivers:
  - name: default
    email_configs:
      - send_resolved: true
        to: ${EMAIL}
        from: ${EMAIL}
        smarthost: smtp.gmail.com:587
        auth_username: ${EMAIL}
        auth_password: ${APP_PASSWORD}
        require_tls: true
    telegram_configs:
      - send_resolved: true
        bot_token: ${BOT_TOKEN}
        chat_id: ${CHAT_ID}
        parse_mode: HTML
```

Доставка проверена на сработавшем правиле `ServiceCpuUsageHigh` (в логах Alertmanager
`msg="Notify success"` для интеграции `telegram[0]`, письмо приходит на почту):
![Pt3_alertmanager](screenshots/Pt3_alertmanager.png)
![Pt3_telegram](screenshots/Pt3_telegram.png)

### Изменения в `docker-compose.monitoring.yml` (Part 3)

- **Добавлен `alertmanager`** (`prom/alertmanager:v0.27.0`): команда `--config.file=/etc/alertmanager/alertmanager.yml`,
  `--web.listen-address=:9093`; публикует порт `9093`; config `alertmanager_config`; volume `alertmanager_data`;
  закреплён на `worker01`.
- **В сервис `prometheus` добавлен config** `prometheus_alert_rules` → `/etc/prometheus/alert-rules.yml`.
- **Добавлены swarm-конфиги** `prometheus_alert_rules` и `alertmanager_config`; **добавлен volume** `alertmanager_data`.
- **В `prometheus.yml` добавлены** блок `rule_files` (подключение правил) и блок `alerting.alertmanagers`
  с адресом `alertmanager:9093`.

### Полезные команды (Part 3)

```bash
# Здоровье Alertmanager и его статус/получатели
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9093/-/healthy
curl -s http://localhost:9093/api/v2/status | python3 -c "import sys,json;d=json.load(sys.stdin);print('uptime:',d['uptime'],'| config:',d['config']['original'][:40].replace(chr(10),' '))"

# Активные алерты и группы правил в Prometheus
curl -s http://localhost:9093/api/v2/alerts | python3 -c "import sys,json;[print(a['labels'].get('alertname'),a['status']['state']) for a in json.load(sys.stdin)]"
curl -s http://localhost:9090/api/v1/rules | python3 -c "import sys,json;[print(g['name'],r['name'],r['state']) for g in json.load(sys.stdin)['data']['groups'] for r in g['rules']]"

# Что Prometheus видит как получателей алертов
curl -s http://localhost:9090/api/v1/alertmanagers | python3 -c "import sys,json;d=json.load(sys.stdin)['data'];print('active:',[a['url'] for a in d['activeAlertmanagers']],'| dropped:',d['droppedAlertmanagers'])"

# Искусственно поднять критический алерт и проверить рассылку (mail + telegram)
curl -s -XPOST http://localhost:9093/api/v2/alerts -H 'Content-Type: application/json' \
  -d '[{"labels":{"alertname":"TestDelivery","severity":"critical"},"annotations":{"summary":"Тест","description":"Проверка доставки"},"startsAt":"'$(date -u +%Y-%m-%dT%H:%M:%S.000Z)'"}]'
docker service logs monitoring_alertmanager --since 2m 2>&1 | grep -iE 'notify success|notify for alerts failed'   # ожидаем msg="Notify success"
```

## Полезные команды (любая часть)

### Виртуальные машины (libvirt / virsh)

Имена доменов зависят от каталога клонирования. Проверить их: `virsh list --all`.

```bash
# Список доменов и их состояние
virsh list --all

# Сводка по машине: vCPU, максимум/текущий объём памяти, состояние
virsh dominfo observability-stack_manager01

# XML домена: постоянный конфиг (--inactive) и текущий работающий (live)
virsh dumpxml observability-stack_manager01 --inactive
virsh dumpxml observability-stack_manager01

# IP-адреса машины (management-сеть vagrant-libvirt)
virsh domifaddr observability-stack_manager01

# Изменить память: live (сразу, пока VM работает) и постоянно (на следующий старт)
virsh setmem observability-stack_manager01 3145728
virsh setmem observability-stack_manager01 3145728 --config

# Изменить число vCPU: сначала максимум, затем текущее; --config = применится на следующий старт
virsh setvcpus observability-stack_worker01 2 --config --maximum
virsh setvcpus observability-stack_worker01 2 --config

# Перезапуск машины средствами libvirt (когда vagrant ssh не отвечает)
virsh destroy observability-stack_manager01 && virsh start observability-stack_manager01

# Диагностика хоста: память, давление на память и CPU, средняя загрузка
free -h; cat /proc/pressure/memory; cat /proc/pressure/cpu; uptime

# Файлы постоянных конфигов доменов
ls -1 /etc/libvirt/qemu/observability-stack_*.xml
```

#### Флаги virsh: live против --config

Ключевое правило: `virsh` **без** `--config` меняет только live-состояние (слетит после `halt`/ребута), а **с** `--config` пишет в постоянный XML и переживает перезапуск. Значения из `virsh ... --config` должны совпадать с `Vagrantfile`, иначе Vagrant перезапишет их при следующем `up`.

### Ресурсы виртуальных машин

Хост лаборатории даёт 6 потоков, поэтому три VM суммарно не должны превышать 6 vCPU — сейчас по **2 vCPU** и по **3 ГБ** на машину (`Vagrantfile`: `common_provider` и `lv.memory`). Ограничение памяти важнее: при 2 ГБ `manager01` во время старта стека уходил в reclaim памяти (`kswapd0`), load внутри VM доходил до ~90, и `sshd` переставал отвечать (`Connection timed out during banner exchange`). Поднять память можно без перезагрузки: `virsh setmem ... 3145728`.

Особенность `vagrant-libvirt` 0.12.2 (`action/start_domain.rb`): память домена синхронизируется только при условии `config.memory*1024 != max_memory`. Мы ранее поднимали `max_memory` до 3072 ровно под `config.memory`, поэтому блок пропускается, и `currentMemory` остаётся прежним. Итог: после `vagrant halt` и ребута хоста `manager01` снова поднимался с 2 ГБ. Лечится записью нужного значения в постоянный конфиг:

```bash
virsh setmem  observability-stack_manager01 3145728 --config   # currentMemory -> 3 ГБ
virsh setvcpus observability-stack_manager01 2 --config --maximum
virsh setvcpus observability-stack_manager01 2 --config       # vCPU -> 2
```

#### Как читать PSI

PSI (`/proc/pressure/{memory,cpu,io}`) показывает время простоя задач в ожидании ресурса. `some` - ждала хотя
бы одна задача, `full` - ждали все (полный стоп). `avgN` - процент простоя за последние N секунд, `total` -
накопленные микросекунды с момента загрузки. Ориентир: `some` выше ~10% устойчиво - ресурс мешает, выше
~20-25% - заметны просадки отклика; рост `avg10` означает давление прямо сейчас, а если `avg10` много меньше
`avg300`, проблема была и уже прошла.
