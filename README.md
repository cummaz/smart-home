# smart-home

Учебный стенд Т41 для Android. На экране «Свет в комнате» владелец видит доступность реле и его последнее подтверждённое состояние. Flutter отправляет команду домашнему узлу FastAPI. Узел передаёт её через Mosquitto в отдельный процесс, имитирующий реле ESP. Для локального запуска достаточно компьютера и Android-эмулятора.

## Запуск стенда

Требуются Docker с Compose v2 и поддержкой Linux-контейнеров, Flutter SDK в PATH и Android SDK с виртуальным устройством (AVD). На Windows запустите Docker Desktop и проверьте доступность движка командой `docker info`. Примеры ниже предназначены для PowerShell.

Из корня репозитория запустите:

```powershell
docker compose up -d --build
docker compose ps
Invoke-RestMethod http://127.0.0.1:8000/devices
```

Дождитесь `online = True` у устройства `light-1`. При старте симулятора реле выключено. Если статус не обновляется, проверьте `docker compose logs broker api simulator`.

## Запуск приложения

Запустите виртуальное устройство в Device Manager Android Studio. Проверьте SDK и установите недостающие компоненты по выводу `flutter doctor -v`. В отдельном терминале:

```powershell
cd client
dart tool/bootstrap_android.dart
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d emulator-5554
```

В последней команде подставьте идентификатор из `flutter devices`. Для стандартного Android Emulator адрес API по умолчанию — `http://10.0.2.2:8000`: это адрес компьютера со стороны эмулятора. При необходимости передайте другой адрес через `--dart-define=API_BASE_URL=http://10.0.2.2:8000`. Порт API опубликован только на loopback компьютера. MQTT-брокер доступен только контейнерам стенда.

## Проверка на экране «Свет в комнате»

В режиме `normal` нажмите переключатель. Пока узел ожидает ответ, отображается прежнее состояние, повторное нажатие заблокировано. После подтверждения от реле состояние меняется. Нажмите ещё раз, чтобы выключить свет.

Для других сценариев смените режим **из корня репозитория** и пересоздайте только симулятор:

```powershell
$env:SIM_MODE = 'silent'
docker compose up -d --no-deps --force-recreate simulator
```

После смены режима дождитесь, пока карточка покажет онлайн и исходное «выкл». Затем отправьте одну команду включения. Для каждого следующего опыта замените значение `SIM_MODE` и повторите команду Compose.

| Режим | Ответ симулятора | Что проверить |
|---|---|---|
| `normal` | Подтверждение примерно через 0,1 с | На экране появляется «вкл». |
| `silent` | Команда доставлена через брокер, ответ реле отсутствует | Через 5 с — отказ; на экране остаётся «выкл». |
| `wrong_id` | Ответ с другим идентификатором команды | Команда остаётся в ожидании до тайм-аута. |
| `slow` | Правильный ответ через 3 с | Команда успешно завершена до тайм-аута. Измерение от нажатия до обновления экрана учитывается отдельно. |
| `late` | Правильный ответ через 6 с | На пятой секунде — отказ. Позже фактическое состояние меняется на «вкл»; у исходной команды остаётся статус `timed_out`. |

Чтобы проверить недоступность устройства, выполните `docker compose stop simulator`. Через 30 с после последнего сигнала присутствия переключатель должен стать недоступным. Для возврата к обычному режиму:

```powershell
$env:SIM_MODE = 'normal'
docker compose up -d --no-deps --force-recreate simulator
```

## Проверка через API

Следующие команды создают одну команду включения и позволяют сверить результат приложения с сервером. Начните с выключенного реле, включённого режима `late` и отсутствия незавершённых команд.

```powershell
$api = 'http://127.0.0.1:8000'
$command = Invoke-RestMethod -Method Post -Uri "$api/devices/light-1/commands" -ContentType 'application/json' -Body '{"state":true}'
Start-Sleep -Seconds 7
Invoke-RestMethod "$api/commands/$($command.id)"
Invoke-RestMethod "$api/devices"
```

Команда должна иметь статус `timed_out`, а фактическое состояние реле — `true`. Спецификация REST доступна на [локальной странице FastAPI](http://127.0.0.1:8000/docs). Для остановки стенда выполните `docker compose down`.

## Запуск без Docker

Для разработки на Windows сервис и симулятор также можно запустить отдельными процессами с локальным брокером aMQTT. Этот вариант проверен с Python 3.12. Из корня репозитория подготовьте временное окружение:

```powershell
python -m venv "$env:TEMP/smart-home-dev"
& "$env:TEMP/smart-home-dev/Scripts/python.exe" -m pip install -r server/requirements.txt amqtt==0.12.2
@'
listeners:
  default:
    type: tcp
    bind: 127.0.0.1:1883
plugins:
  amqtt.plugins.authentication.AnonymousAuthPlugin:
    allow_anonymous: true
'@ | Set-Content -Encoding ascii "$env:TEMP/smart-home-broker.yml"
```

Запустите три команды в трёх отдельных терминалах, каждый из корня репозитория:

1. Брокер: `& "$env:TEMP/smart-home-dev/Scripts/amqtt.exe" -c "$env:TEMP/smart-home-broker.yml"`
2. API: `& "$env:TEMP/smart-home-dev/Scripts/python.exe" -m uvicorn --app-dir server app:app --host 127.0.0.1 --port 8000`
3. Реле: `& "$env:TEMP/smart-home-dev/Scripts/python.exe" server/simulator.py`

Команды Flutter и адрес API те же. Для смены режима остановите только реле с помощью Ctrl+C, задайте `$env:SIM_MODE` в этом терминале и снова запустите третью команду. Для завершения работы остановите каждый процесс с помощью Ctrl+C.
