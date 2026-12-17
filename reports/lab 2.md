---

## lab: 2

title: "SONiC как маршрутизатор: статика, BGP и сохранение конфигурации"  
min_score: 5  
max_score: 10

# Лабораторная работа №2

## SONiC как маршрутизатор: статика, eBGP и конфигурация в Git

**Максимум: 10 баллов.**

Строим сеть из двух маршрутизаторов SONiC и двух хостов. Сначала связываем подсети статическими маршрутами, затем заменяем их на eBGP. По пути смотрим, как маршрут проходит через SONiC: FRR → APPL_DB → orchagent → ASIC_DB. В конце делаем конфигурацию воспроизводимой: лабораторию можно удалить и поднять заново одной командой.

Персональные параметры (заполните **ДО** начала работы):

| Параметр | Как определить | Ваше значение |
| --- | --- | --- |
| Номер ИСУ | Можно взять из ЛК | 245117  |
| `STUDENT` | Фамилия латиницей в нижнем регистре | marukhno |
| `N` | Последние 2 цифры ИСУ без ведущего нуля | 17 |
| LAN r1 / LAN r2 | `10.N.1.0/24` / `10.N.2.0/24` | 10.17.1.0/24 / 10.17.2.0/24 |
| Канал r1–r2 | `10.N.0.0/31` (r1 — `.0`, r2 — `.1`) | 10.17.0.0/31 |
| Loopback r1 / r2 | `10.N.255.1/32` / `10.N.255.2/32` | 10.17.255.1/32 / 10.17.255.2/32 |
| AS r1 / AS r2 | `65000 + N` / `65100 + N` (например, N=45 → 65045 / 65145) | 65017 / 65117 |

> [!IMPORTANT]
> Все адреса, AS и имена должны использовать ваши значения. Отчёты с `N=0` или чужими AS получают 0 баллов за соответствующие этапы.

## Цель работы

1. Настроить на SONiC L3-интерфейсы и проверить связность.
2. Настроить статическую маршрутизацию и проследить путь маршрута через базы SONiC.
3. Заменить статику на eBGP (FRR).
4. Хранить конфигурацию в Git и восстанавливать её скриптом после пересоздания лаборатории.

## Теория перед работой

- Курс: разделы о дезагрегации сети и открытых сетевых ОС, о роли сетевой инфраструктуры в NFVI.
- [Anuket RM, глава 4 «Infrastructure Capabilities, Measurements and Catalogue»](https://cntt.readthedocs.io/projects/rm/en/latest/chapters/chapter04.html): какие сетевые возможности инфраструктура предоставляет нагрузкам.
- Маршрут в SONiC проходит такой путь: **FRR (zebra)** → `fpmsyncd` → **APPL_DB** `ROUTE_TABLE` → `orchagent` → **ASIC_DB** `SAI_OBJECT_TYPE_ROUTE_ENTRY` → `syncd` → ASIC (в VS — ядро Linux). Адреса интерфейсов идут из CONFIG_DB через `intfmgrd`.
- [SONiC Command Reference](https://github.com/sonic-net/sonic-utilities/blob/master/doc/Command-Reference.md), разделы Interface, Loopback, Routing.

## Этап 1. Топология

### Задание 1.1 - Создайте `lab2/lab2.clab.yml`

```yaml
name: ${STUDENT:=ivanov}-l2

mgmt:
  network: clab-${STUDENT:=ivanov}-l2
  ipv4-subnet: 10.102.${N:=0}.0/24

topology:
  kinds:
    sonic-vs:
      image: sonic-course:202511
    linux:
      image: lab-tools:1.0

  nodes:
    r1: {kind: sonic-vs}
    r2: {kind: sonic-vs}
    pc1:
      kind: linux
      exec:
        - ip addr add 10.${N:=0}.1.10/24 dev eth1
        - ip route replace default via 10.${N:=0}.1.1 dev eth1
    pc2:
      kind: linux
      exec:
        - ip addr add 10.${N:=0}.2.10/24 dev eth1
        - ip route replace default via 10.${N:=0}.2.1 dev eth1

  links:
    - endpoints: ["pc1:eth1", "r1:eth1"]   # r1 Ethernet0
    - endpoints: ["r1:eth2",  "r2:eth2"]   # r1 Ethernet4 <-> r2 Ethernet4
    - endpoints: ["pc2:eth1", "r2:eth1"]   # r2 Ethernet0
```

```bash
export STUDENT=<фамилия> N=<N>
cd ~/nfv-labs-$STUDENT/lab2
containerlab deploy -t lab2.clab.yml
```

Удобные функции для входа в маршрутизаторы:

```bash
r1() { docker exec -it clab-$STUDENT-l2-r1 bash; }
r2() { docker exec -it clab-$STUDENT-l2-r2 bash; }
```

## Этап 2. Адресация

### Задание 2.1 - Настройте интерфейсы r1

Внутри r1 (`r1`), подставив свой `N`:

```bash
sudo config interface startup Ethernet0
sudo config interface startup Ethernet4
sudo config interface ip add Ethernet0 10.N.1.1/24
sudo config interface ip add Ethernet4 10.N.0.0/31
sudo config loopback add Loopback0
sudo config interface ip add Loopback0 10.N.255.1/32
show ip interfaces
show interfaces status Ethernet0,Ethernet4
```

### Задание 2.2 - Настройте r2 аналогично

Ethernet0 — `10.N.2.1/24`, Ethernet4 — `10.N.0.1/31`, Loopback0 — `10.N.255.2/32`.

### Задание 2.3 - Проверьте связность

```bash
docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.N.1.1     # шлюз: работает
docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.N.0.1     # канал r1–r2: ?
docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.N.2.10    # pc2: ?
```

Вопрос: почему pc1 достаёт до `10.N.0.1`, но не до pc2? Ответ подтвердите выводом `show ip route` на r2.

## Этап 3. Статическая маршрутизация и путь маршрута

### Задание 3.1 - Попробуйте «штатную» команду SONiC

На r1:

```bash
sudo config route add prefix 10.N.2.0/24 nexthop 10.N.0.1
redis-cli -n 4 keys "STATIC_ROUTE*"
show ip route 10.N.2.0/24
```

Маршрут появится в CONFIG_DB, но не в таблице маршрутизации. Вопрос: какая служба полноценного SONiC превращает `STATIC_ROUTE` в конфигурацию FRR и почему её нет в `docker-sonic-vs` (проверьте `supervisorctl status`)? Удалите запись: `sudo config route del prefix 10.N.2.0/24 nexthop 10.N.0.1`.

### Задание 3.2 - Настройте статику через FRR

На r1:

```bash
supervisorctl status zebra mgmtd staticd   # все RUNNING; если нет: supervisorctl start zebra mgmtd staticd
vtysh -c "configure terminal" -c "ip route 10.N.2.0/24 10.N.0.1" -c "end" -c "write memory"
```

На r2 — обратный маршрут `10.N.1.0/24` через `10.N.0.0`. Проверьте:

```bash
docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.N.2.10
docker exec clab-$STUDENT-l2-pc1 traceroute -n 10.N.2.10
```

### Задание 3.3 - Проследите маршрут по всем уровням (на r1)

```bash
vtysh -c "show ip route 10.N.2.0/24"                       # 1. FRR (RIB)
redis-cli -n 0 hgetall "ROUTE_TABLE:10.N.2.0/24"           # 2. APPL_DB
redis-cli -n 1 keys "*ROUTE_ENTRY*10.N.2.0/24*"            # 3. ASIC_DB (объект SAI)
ip route show 10.N.2.0/24                                  # 4. ядро Linux
```

Нарисуйте в отчёте схему: какая служба на каком шаге переносит маршрут дальше.

## Этап 4. Динамическая маршрутизация eBGP

### Задание 4.1 - Удалите статику и запустите bgpd

```bash
vtysh -c "configure terminal" -c "no ip route 10.N.2.0/24 10.N.0.1" -c "end"
supervisorctl start bgpd
```

### Задание 4.2 - Настройте eBGP на r1

```bash
vtysh
```

```text
configure terminal
router bgp <AS r1>
 bgp router-id 10.N.255.1
 no bgp ebgp-requires-policy
 neighbor 10.N.0.1 remote-as <AS r2>
 address-family ipv4 unicast
  network 10.N.1.0/24
  network 10.N.255.1/32
 exit-address-family
end
write memory
```

На r2 — зеркально (сосед `10.N.0.0`, свои сети). Проверьте:

```bash
vtysh -c "show bgp summary"
vtysh -c "show ip route bgp"
docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.N.2.10
docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.N.255.2
```

Вопросы:

- Зачем `no bgp ebgp-requires-policy`? Что FRR делает с маршрутами eBGP без политики по умолчанию?
- Почему мы анонсируем сети через `network`, а не через `redistribute connected`? (Подсказка: посмотрите `show ip route connected` — какая лишняя сеть попала бы в BGP?)
- В `show ip route` есть маршрут `K>* 0.0.0.0/0 via ... eth0`. Откуда он и чем опасен management-маршрут по умолчанию в той же таблице, что и рабочий трафик? Как эту проблему решают в production (management VRF)?

## Этап 5. Конфигурация как код

### Задание 5.1 - Вынесите конфигурацию в файлы

Создайте в `lab2/configs/` шаблоны (вместо `N` и AS — переменные `${N}`, `${AS1}`, `${AS2}`):

`configs/r1.sh`:

```bash
supervisorctl start zebra mgmtd staticd bgpd >/dev/null 2>&1 || true
sudo config interface startup Ethernet0
sudo config interface startup Ethernet4
sudo config interface ip add Ethernet0 10.${N}.1.1/24
sudo config interface ip add Ethernet4 10.${N}.0.0/31
sudo config loopback add Loopback0
sudo config interface ip add Loopback0 10.${N}.255.1/32
sudo config save -y
```

`configs/r1-frr.conf`:

```text
router bgp ${AS1}
 bgp router-id 10.${N}.255.1
 no bgp ebgp-requires-policy
 neighbor 10.${N}.0.1 remote-as ${AS2}
 address-family ipv4 unicast
  network 10.${N}.1.0/24
  network 10.${N}.255.1/32
 exit-address-family
exit
```

Аналогично `configs/r2.sh` и `configs/r2-frr.conf`.

### Задание 5.2 - Напишите `apply.sh`

```bash
#!/usr/bin/env bash
# Применяет конфигурацию из configs/ ко всем маршрутизаторам лаборатории
set -euo pipefail
: "${STUDENT:?export STUDENT}" "${N:?export N}"
export N AS1=$((65000 + N)) AS2=$((65100 + N))

for r in r1 r2; do
  c="clab-${STUDENT}-l2-${r}"
  echo "== ${c}: ждём готовности SONiC"
  until docker exec "$c" redis-cli -n 4 exists "PORT|Ethernet0" 2>/dev/null | grep -q 1; do sleep 5; done
  echo "== ${c}: интерфейсы"
  envsubst < "configs/${r}.sh" | docker exec -i "$c" bash
  echo "== ${c}: FRR"
  envsubst < "configs/${r}-frr.conf" | docker exec -i "$c" bash -c 'cat > /tmp/frr.conf && vtysh -f /tmp/frr.conf && vtysh -c "write memory" >/dev/null'
done
echo "Готово"
```

Если `envsubst` не найден: `sudo apt-get install -y gettext-base`.

### Задание 5.3 - Проверьте воспроизводимость

```bash
containerlab destroy -t lab2.clab.yml --cleanup
containerlab deploy -t lab2.clab.yml
chmod +x apply.sh && ./apply.sh
sleep 20 && docker exec clab-$STUDENT-l2-pc1 ping -c 3 10.$N.2.10
```

Вопрос: чем такой подход лучше, чем сохранять `config_db.json` целиком? В каких случаях целесообразнее `config load <файл.json>`?

Бонус (+1 балл, необязательно): добавьте GitHub Actions/GitLab CI, который при каждом push проверяет синтаксис файлов: `yamllint lab2.clab.yml` и `bash -n apply.sh configs/*.sh`.

## Этап 6. Финальный артефакт

```bash
echo "========================================" && \
echo "ЛР2 завершена: $(date '+%d.%m.%Y %H:%M:%S')" && \
echo "Студент: $(whoami)@$(hostname), STUDENT=$STUDENT, N=$N" && \
echo "========================================" && \
docker exec clab-$STUDENT-l2-r1 show ip interfaces && \
docker exec clab-$STUDENT-l2-r1 vtysh -c "show bgp summary" && \
docker exec clab-$STUDENT-l2-r1 show ip route && \
docker exec clab-$STUDENT-l2-pc1 traceroute -n 10.$N.2.10
```

Скриншот полного вывода. Должны быть видны:

1. Ваши адреса `10.N.x.x` на интерфейсах r1
2. BGP-сессия с r2 в состоянии Established (число принятых префиксов)
3. Маршруты к `10.N.2.0/24` и `10.N.255.2/32` с пометкой `B>*`
4. Трассировка pc1 → pc2 через `10.N.0.1`
5. Логин, хост и время выполнения

## Оформление репозитория

Каталог `lab2/` в репозитории `nfv-labs-<фамилия>`:

- `lab2.clab.yml`, `apply.sh`, `configs/r1.sh`, `configs/r2.sh`, `configs/r1-frr.conf`, `configs/r2-frr.conf`;
- `README.md`: схема, адресный план, как развернуть (`deploy` + `apply.sh`), схема пути маршрута из задания 3.3;
- коммиты вида `lab2: add bgp config`.

## Критерии приема результатов

| Этап                                        | Баллы |
| ------------------------------------------- | ----- |
| 1. Топология                                | 1     |
| 2. Адресация и связность                    | 2     |
| 3. Статика и путь маршрута через базы SONiC | 2     |
| 4. eBGP                                     | 2     |
| 5. Конфигурация как код, воспроизводимость  | 2     |
| 6. Артефакт                                 | 1     |
| Итого                                       | 10    |

## Требования к защите

1. Вывод задания 2.3 и объяснение, почему pc2 недоступен без маршрутов.
2. Выводы четырёх уровней из задания 3.3 и схема пути маршрута.
3. `show bgp summary` и `show ip route bgp` на обоих маршрутизаторах.
4. Демонстрация задания 5.3: destroy → deploy → `apply.sh` → ping проходит.
5. Ответы на вопросы заданий 3.1, 4.2 и 5.3.

## Типичные проблемы

Типичные проблемы и решения

| Симптом | Причина и решение |
| --- | --- |
| `Cannot find device "Ethernet4"` | SONiC ещё не создал порты. Подождите или используйте цикл ожидания из `apply.sh` |
| Порт `Oper down` | Не выполнен `config interface startup` |
| `Unable to get summary from bgp` при удалении IP | `bgpd` не запущен. `supervisorctl start bgpd` |
| BGP в состоянии `Active`/`Idle` | Неверный адрес соседа или AS. Проверьте `ping 10.N.0.1` с r1 и `show bgp neighbors` |
| Сессия `Established`, но маршрутов нет | Нет `no bgp ebgp-requires-policy` или `network` не совпадает с подсетью интерфейса |
| `zebra is not running` / `mgmtd is not running` в vtysh | Службы FRR не запущены. `supervisorctl start zebra mgmtd staticd bgpd` (в FRR 10 статикой управляет `mgmtd`) |
| Статический маршрут через `10.N.0.1` уходит в `eth0` (recursive) | Канал r1–r2 не поднят, и next-hop разрешился через management-маршрут по умолчанию. Проверьте `show interfaces status Ethernet4` |

## Формат сдачи

Файл: ЛР2_Фамилия_ИО_ИСУ.pdf.

Обязательные разделы:

1. Заполненная таблица персональных параметров.
2. Схема сети с адресами и AS.
3. Скриншоты и выводы по пунктам «Требования к защите».
4. Полные тексты `apply.sh` и файлов из `configs/`.
5. Ссылка на репозиторий и ответы на вопросы.
