# Мониторинг приложения в Docker Swarm

[English version](README.md)

Prometheus, Loki, Promtail, Grafana, Alertmanager, node-exporter, cAdvisor и blackbox-exporter для Java-приложения из семи сервисов, развёрнутого в Docker Swarm на трёх узлах.

Репозиторий содержит лабораторный стенд Docker Swarm, манифесты развёртывания приложения и стек мониторинга. Исходников Java-приложения здесь нет: используются готовые образы. См. [NOTICE](NOTICE).

## Что это

Лабораторный стенд Docker Swarm из трёх узлов с двумя стеками:

- `do7` — приложение: семь Java-сервисов, PostgreSQL, RabbitMQ, nginx и Portainer;
- `monitoring` — Prometheus, Loki, Promtail, Grafana, Alertmanager, node-exporter, cAdvisor и blackbox-exporter.

Стек мониторинга подключён к внешней overlay-сети `do7_default`, собирает метрики приложения по `/actuator/prometheus`, логи контейнеров через Promtail и отправляет алерты в email и Telegram.

## Архитектура

```mermaid
flowchart LR
    subgraph SW[Docker Swarm из 3 узлов]
        APP[стек приложения do7<br/>7 Java-сервисов, PostgreSQL, RabbitMQ]
        PROM[Prometheus]
        LOKI[Loki]
        GRAF[Grafana]
        AM[Alertmanager]
        PT[Promtail<br/>global]
        NE[node-exporter<br/>global]
        CAD[cAdvisor<br/>global]
        BB[blackbox-exporter]
    end

    APP -->|/actuator/prometheus| PROM
    PT -->|логи контейнеров| LOKI
    PROM --> GRAF
    LOKI --> GRAF
    PROM --> AM
    AM -->|email + Telegram| R[Получатель]
    NE --> PROM
    CAD --> PROM
    BB --> PROM
```

Узлы — `manager01`, `worker01` и `worker02`. Prometheus, Loki, Grafana, Alertmanager и blackbox-exporter закреплены на `worker01`; Promtail, node-exporter и cAdvisor работают глобально на каждом узле.

## Стек

| Уровень | Компоненты |
|---|---|
| Виртуализация | Vagrant, libvirt/QEMU, три виртуальные машины Debian |
| Оркестрация | Docker Swarm, три узла |
| Метрики | Prometheus v2.49.1, node-exporter v1.7.0, cAdvisor v0.47.2 |
| Логи | Loki 2.9.6, Promtail 2.9.6 |
| Визуализация | Grafana 10.4.3 |
| Оповещения | Alertmanager v0.27.0, email и Telegram |
| Blackbox-проверки | blackbox-exporter v0.25.0 |
| Приложение | 7 Java-сервисов, PostgreSQL, RabbitMQ, nginx, Portainer |

## Результаты

- Все цели Prometheus в статусе `UP`: четыре из семи сервисов приложения (booking, report, gateway и session), node-exporter, cAdvisor, blackbox и сам Prometheus.
- Loki получает логи контейнеров с метками `container`, `service` и `stack`.
- Дашборд Grafana `DO9 Monitoring - App & Nodes` содержит 15 панелей: узлы, контейнеры, CPU, память, RabbitMQ, бронирования, запросы gateway и авторизации, логи приложения.
- Alertmanager доставил алерт `ServiceCpuUsageHigh` по RabbitMQ в email и Telegram.
- В Prometheus видны пять счётчиков приложения.
- В отчёте описана проверка `node_filesystem_device_error`; ожидаемое значение — ноль.

## Структура репозитория

```text
.
├── Vagrantfile
├── LICENSE
├── NOTICE
└── src
    ├── database
    │   └── init.sql
    ├── monitoring
    │   ├── alertmanager
    │   ├── blackbox
    │   ├── grafana
    │   ├── loki
    │   ├── prometheus
    │   ├── promtail
    │   └── docker-compose.monitoring.yml
    ├── nginx
    │   └── nginx.conf
    ├── scripts
    │   ├── deploy-app.sh
    │   ├── deploy-monitoring.sh
    │   ├── install-docker.sh
    │   ├── swarm-init.sh
    │   └── swarm-join.sh
    ├── screenshots
    ├── DEPLOY.md
    ├── REPORT.MD
    └── docker-compose.swarm.yml
```

## Требования

- Linux-хост с аппаратной виртуализацией и доступом к `/dev/kvm`.
- Минимум 6 потоков CPU, 12 ГБ RAM и около 30 ГБ диска.
- sudo и доступ в интернет для Vagrant box, образов и пакетов.
- Vagrant и `vagrant-libvirt`.
- `gettext-base` для `envsubst`.
- Gmail app password и токен Telegram-бота для Alertmanager.

В стенде три VM по 2 vCPU и 3 ГБ RAM. Если хост сам является виртуальной машиной, нужна вложенная виртуализация.

## Быстрый старт

### Поднять кластер

```bash
vagrant up --no-parallel
vagrant status
vagrant ssh manager01 -c 'docker node ls'
```

Vagrant создаёт сеть `do7-cluster`, устанавливает Docker CE, инициализирует Swarm на `manager01` и подключает оба воркера.

### Настроить секреты Alertmanager

```bash
cp src/monitoring/alertmanager/alertmanager.env.example \
   src/monitoring/alertmanager/alertmanager.env
```

Заполните `EMAIL`, `APP_PASSWORD`, `BOT_TOKEN` и `CHAT_ID`. Реальный `alertmanager.env` игнорируется Git и подставляется в `alertmanager.yml` скриптом `deploy-monitoring.sh`.

### Развернуть стеки

```bash
./src/scripts/deploy-app.sh
./src/scripts/deploy-monitoring.sh
```

Приложение разворачивается из готовых образов `elinorco/*` в Docker Hub. Стек мониторинга подключается к внешней сети `do7_default`, которую создаёт стек приложения.

### Доступ

Порты проброшены на `127.0.0.1` хоста:

| Адрес | Сервис |
|---|---|
| http://localhost:8000 | nginx, публичный API |
| http://localhost:8001 | Portainer |
| http://localhost:9090 | Prometheus |
| http://localhost:3100 | Loki |
| http://localhost:3000 | Grafana, `admin` / `admin` |
| http://localhost:9093 | Alertmanager |

### Проверка

```bash
curl -s http://localhost:9090/api/v1/targets?state=any
curl -s http://localhost:3100/ready
curl -s http://localhost:3000/api/health
curl -s http://localhost:9090/api/v1/rules
curl -s http://localhost:9090/api/v1/alertmanagers
curl -s http://localhost:9093/api/v2/alerts
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8000/api/v1/gateway/hotels
```

## Что реализовано

- `Vagrantfile` с тремя виртуальными машинами Debian, статическими адресами кластера и ресурсами libvirt.
- `install-docker.sh`, `swarm-init.sh` и `swarm-join.sh` для идемпотентной настройки Swarm.
- `docker-compose.swarm.yml` для приложения, PostgreSQL, RabbitMQ, nginx и Portainer.
- `docker-compose.monitoring.yml` для Prometheus, Loki, Promtail, node-exporter, cAdvisor, blackbox-exporter, Grafana и Alertmanager.
- Prometheus собирает метрики четырёх сервисов приложения, трёх node-exporter, трёх cAdvisor, blackbox и самого Prometheus.
- Три правила алертов: мало памяти на узле, высокое потребление памяти сервисом, высокая загрузка CPU сервисом.
- Конфигурация Loki и Promtail для логов Docker-контейнеров.
- Автоматическая настройка Grafana: datasource'ы Prometheus и Loki, дашборд на 15 панелей.
- Конфигурация Alertmanager с одним получателем `default` и каналами email и Telegram; секреты подставляются из локального env-файла.
- Скрипты развёртывания обоих стеков.

## Проблемы и решения

| Проблема                                                             | Причина                                                                                   | Решение                                                                                                |
| -------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `manager01` переставал отвечать при старте стека                     | Из-за 2 ГБ RAM начинался reclaim памяти, росла нагрузка и SSH отвечал с таймаутом         | Подняли память до 3 ГБ на VM и описали live/постоянный `virsh setmem`                                  |
| После перезагрузки память снова падала до 2 ГБ                       | `vagrant-libvirt` не синхронизирует память, если `config.memory` совпадает с `max_memory` | Записали `currentMemory` в постоянный конфиг libvirt                                                   |
| Не получалось передеплоить мониторинг после изменения Docker configs | Docker configs в Swarm неизменяемы                                                        | `deploy-monitoring.sh` удаляет старый стек перед развёртыванием нового                                 |
| Секреты Alertmanager могли утечь в Git                               | В конфиге нужны SMTP-пароль и Telegram-токен                                              | Держать `alertmanager.env` локально, а `alertmanager.yml` рендерить через `envsubst` из `gettext-base` |
| В метриках файловых систем были ошибки устройств                     | node-exporter не видел корень хоста                                                       | Смонтировать `/` в `/rootfs` и передать `--path.rootfs=/rootfs`                                        |

## Скриншоты

| | |
|---|---|
| ![Цели Prometheus](src/screenshots/Pt1_prom_targets.png) | ![Счётчики приложения](src/screenshots/Pt1_prom_counters.png) |
| ![Prometheus actuator](src/screenshots/Pt1_prom_actuator.png) | ![Логи Loki](src/screenshots/Pt1_loki_logs.png) |
| ![Дашборд Grafana](src/screenshots/Pt2_grafana_dashboard.png) | ![Alertmanager](src/screenshots/Pt3_alertmanager.png) |
| ![Алерт в Telegram](src/screenshots/Pt3_telegram.png) | |

## Ограничения

- Это лабораторный стенд, а не продакшен-платформа мониторинга.
- Образы приложения готовые: они собраны из стартового кода Школы 21, исходников Java здесь нет.
- Стек мониторинга зависит от сети `do7_default`, которую создаёт стек приложения.
- Prometheus, Loki, Grafana, Alertmanager и blackbox-exporter закреплены на `worker01`; отказоустойчивости у стека мониторинга нет.
- Prometheus хранит метрики 168 часов; Loki и Alertmanager используют локальные тома.
- Alertmanager нужен локальный файл секретов, который не попадает в Git.
- Grafana использует стандартные учётные данные `admin` / `admin`.
- RabbitMQ management UI не опубликован в стеке приложения.
- Порты привязаны к `127.0.0.1` через проброс Vagrant.

## Документация

- Пошаговое развёртывание: [`src/DEPLOY.md`](src/DEPLOY.md).
- Подробный журнал сборки с командами, проверками и исправлениями: [`src/REPORT.MD`](src/REPORT.MD) (русский).

## Лицензия

MIT распространяется на оригинальную инфраструктуру и конфигурацию мониторинга. См. [LICENSE](LICENSE) и [NOTICE](NOTICE).
