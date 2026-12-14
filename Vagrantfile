# Три машины для Docker Swarm: manager01, worker01, worker02.
#
# Порядок не вынесен в отдельную команду: машины определены в нужном порядке,
# provisioner каждой следующей машины стартует после предыдущей.

Vagrant.configure("2") do |config|
  config.vm.box = "debian/bookworm64"

  # Сеть кластера отделена от сети управления vagrant-libvirt. Management
  # (192.168.121.0/24, DHCP) несёт vagrant ssh и интернет через eth0, а адреса
  # нод Swarm живут в отдельной сети 192.168.200.0/24 - только статика, DHCP
  # там отключён. Раньше оба интерфейса попадали в одну подсеть, ядро для
  # двух равных маршрутов брало первый (eth0, DHCP), и адрес источника
  # кластерного трафика - регистрация ноды, VXLAN - оказывался динамическим.
  # Сеть vagrant-libvirt создаст сам при первом vagrant up, если её нет.
  manager_addr = "192.168.200.101"
  worker01_addr = "192.168.200.102"
  worker02_addr = "192.168.200.103"
  cluster_network = "do7-cluster"

  # Путь к приватному ключу, которым Vagrant ходит в manager01. Воркерам он
  # нужен, чтобы swarm-join.sh сам забрал join-token по ssh, без ручной
  # передачи токена между машинами.
  dotfile_path = ENV["VAGRANT_DOTFILE_PATH"] || File.expand_path("~/.vagrant")
  manager01_key = File.join(dotfile_path, "machines", "manager01", "libvirt", "private_key")

  # Хост даёт 6 потоков на три VM, поэтому суммарно держим 6 vCPU: по 2 на
  # машину, без переподписки Основная причина зависаний после
  # перезагрузки была в памяти manager01 (2 ГБ) - см. примечание про ресурсы
  # виртуальных машин в REPORT.MD.
  common_provider = proc do |lv|
    lv.cpus = 2
  end

  # ---------------------------------------------------------------- manager01
  config.vm.define "manager01" do |manager01|
    manager01.vm.hostname = "manager01"
    manager01.vm.network "private_network", ip: manager_addr,
      libvirt__network_name: cluster_network,
      libvirt__dhcp_enabled: false

    # Синхронизацию отключаем намеренно: vagrant-libvirt умеет только 9p и
    # virtiofs, а каталог лежит на /mnt/d, и гонять его через два прыжка
    # (WSL -> 9p -> гость) смысла нет. Файлы раскладывает provisioner.
    manager01.vm.synced_folder ".", "/vagrant", disabled: true

    # Менеджер держит на себе Swarm-лидера, ingress, nginx, Portainer и часть
    # Java-сервисов стека do7, поэтому 2 ГБ ему мало: при старте всех сервисов
    # память и грузит CPU упирается в 100%, VM не отвечает.
    manager01.vm.provider "libvirt" do |lv|
      common_provider.call(lv)
      lv.memory = 3072
    end

    # Проброс для доступа из Windows-браузера к прокси и Portainer.
    # 8081 и 8087 тоже пробрасываем, чтобы затем показать, что прямой доступ
    # к session и gateway закрыт.
    # Порты стека мониторинга: Prometheus (9090), Loki (3100),
    # Grafana (3000) и Alert Manager (9093) из следующих частей.
    {
      8081 => 8081,    # session service, должен быть недоступен
      8087 => 8087,    # gateway service, должен быть недоступен
      8000 => 8000,    # прокси nginx
      8001 => 8001,    # Portainer
      9090 => 9090,    # Prometheus
      3100 => 3100,    # Loki
      3000 => 3000,    # Grafana (Part 2)
      9093 => 9093,    # Alert Manager (Part 3)
    }.each do |guest_port, host_port|
      manager01.vm.network "forwarded_port",
        guest: guest_port, host: host_port, host_ip: "127.0.0.1"
    end

    manager01.vm.provision "shell", path: "src/scripts/install-docker.sh"
    manager01.vm.provision "shell", path: "src/scripts/swarm-init.sh" do |s|
      s.env = { "SWARM_ADVERTISE_ADDR" => manager_addr }
    end
  end

  # ---------------------------------------------------------------- worker01
  config.vm.define "worker01" do |worker01|
    worker01.vm.hostname = "worker01"
    worker01.vm.network "private_network", ip: worker01_addr,
      libvirt__network_name: cluster_network,
      libvirt__dhcp_enabled: false

    worker01.vm.synced_folder ".", "/vagrant", disabled: true

    worker01.vm.provider "libvirt" do |lv|
      common_provider.call(lv)
      lv.memory = 3072
    end

    worker01.vm.provision "shell", path: "src/scripts/install-docker.sh"

    # Ключ к менеджеру нужен, чтобы swarm-join.sh сам забрал join-token по ssh.
    # Копируем тот же ключ, которым Vagrant ходит в manager01.
    worker01.vm.provision "file",
      source: manager01_key, destination: "/home/vagrant/.ssh/cluster_key"
    worker01.vm.provision "shell", inline: <<-SHELL
      chmod 600 /home/vagrant/.ssh/cluster_key
    SHELL

    worker01.vm.provision "shell", path: "src/scripts/swarm-join.sh" do |s|
      s.env = { "SWARM_MANAGER_ADDR" => manager_addr,
                "SWARM_ADVERTISE_ADDR" => worker01_addr }
    end
  end

  # ---------------------------------------------------------------- worker02
  config.vm.define "worker02" do |worker02|
    worker02.vm.hostname = "worker02"
    worker02.vm.network "private_network", ip: worker02_addr,
      libvirt__network_name: cluster_network,
      libvirt__dhcp_enabled: false

    worker02.vm.synced_folder ".", "/vagrant", disabled: true

    worker02.vm.provider "libvirt" do |lv|
      common_provider.call(lv)
      lv.memory = 3072
    end

    worker02.vm.provision "shell", path: "src/scripts/install-docker.sh"

    worker02.vm.provision "file",
      source: manager01_key, destination: "/home/vagrant/.ssh/cluster_key"
    worker02.vm.provision "shell", inline: <<-SHELL
      chmod 600 /home/vagrant/.ssh/cluster_key
    SHELL

    worker02.vm.provision "shell", path: "src/scripts/swarm-join.sh" do |s|
      s.env = { "SWARM_MANAGER_ADDR" => manager_addr,
                "SWARM_ADVERTISE_ADDR" => worker02_addr }
    end
  end
end