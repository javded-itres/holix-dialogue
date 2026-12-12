# Holix Dialogue

Отдельный клиент живого диалога: веб, iPhone, Mac и Android. Мозг остаётся на шлюзе Holix. Здесь тот же экран (ядро, ореол, диалог) и действия устройства: звонок, сообщение, камера, фото, контакты, место, уведомление.

## Сборки

GitHub Actions собирает пакеты на каждый push в `main`. Тег `v*` публикует их в [релизах](https://github.com/javded-itres/holix-dialogue/releases).

| Система | Файл |
|---------|------|
| macOS | `HolixDialogue-macos.zip` |
| iPhone | `HolixDialogue-ios.zip` |
| Android, телефон и головное устройство | `HolixDialogue-android.apk` |
| Linux и веб | `HolixDialogue-web.zip` |
| Windows | `HolixDialogue-windows.zip` |

Архив для iPhone собран без подписи Apple. На свой телефон приложение ставится из Xcode с Apple ID. Пакет Android ставится как обычный APK. Веб-архив запускается так: `python3 server.py --gateway http://127.0.0.1:8001 --profile default`.

## Веб

Рядом должен работать шлюз, например `http://127.0.0.1:8001`. Для телефона шлюз слушает локальную сеть, а страница указывает его адрес в этой сети:

```bash
python3 web/server.py --host 0.0.0.0 --port 8094 --gateway http://192.168.0.10:8001 --profile default
```

На этом компьютере страница открывается как `http://127.0.0.1:8094`. С телефона в той же сети — `http://<адрес-компьютера>:8094`.

## Mac и iPhone

В каталоге проекта:

```bash
xcodegen generate
xcodebuild -scheme "HolixDialogue macOS" -destination "platform=macOS" build
xcodebuild -scheme "HolixDialogue iOS" -destination "generic/platform=iOS Simulator" build
```

Кнопка «Связь» задаёт адрес шлюза, профиль и ключ. На iPhone это адрес компьютера в локальной сети. Установка на свой iPhone идёт через Xcode с Apple ID.

## Windows

Окно Holix на Windows повторяет Mac: то же ядро, боковое меню, вкладки и плавающее ядро. Нужны [.NET 8 SDK](https://dotnet.microsoft.com/download) и среда выполнения [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/) (на Windows 11 она уже есть).

```bash
dotnet publish windows/HolixDialogue.csproj -c Release -r win-x64 --self-contained true -o dist/HolixDialogue
dist/HolixDialogue/HolixDialogue.exe
```

Кнопка «Связь» в настройках задаёт адрес шлюза, профиль и ключ. Сочетания вкладок те же, что на Mac, только с Ctrl вместо Command: Ctrl+1 ядро, Ctrl+2 чат, Ctrl+3 генерации.

## Android

Телефон и головное устройство на Android ставят один и тот же файл `android/app/build/outputs/apk/debug/app-debug.apk`.

```bash
cd android
./gradlew assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

При первом запуске приложение спрашивает адрес шлюза в локальной сети, профиль и ключ. Для головного устройства отметьте «Головное устройство»: экран остаётся с ядром, кнопки крупнее, разговор идёт через микрофон и динамики машины. На телефоне интерфейс тот же, что у iPhone. Адрес `127.0.0.1` с телефона и из машины до компьютера не доходит.

## CarPlay

На экране машины Holix — голосовой диалог с тем же шлюзом, профилем и ключом, что в приложении. «Начать разговор» слушает микрофон автомобиля и отвечает в колонки. Ядро и ореол остаются на телефоне: CarPlay показывает только свои экраны.

В машине iPhone должен быть подключён по проводу или по беспроводному CarPlay, а в Настройках приложения указан адрес компьютера в сети, не `127.0.0.1`. Личная команда Apple не может подписать CarPlay. Поэтому обычная установка на iPhone идёт без этого права: файл `iOS/HolixDialogue.entitlements` его не содержит. Право лежит отдельно в `iOS/HolixDialogue.carplay.entitlements` и подключается только после того, как Apple выдаст команде `com.apple.developer.carplay-communication`.
