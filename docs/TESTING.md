# Тесты и сборка

## Локальные тесты

Команды выполняются из корня репозитория.

Для проверки Lua API нужен Lua 5.1 или LuaJIT:

```sh
lua tests/contract.lua
```

Для Java-теста достаточно JDK. Его можно запустить как `AdStateTest.main` в IntelliJ IDEA или из терминала:

```powershell
New-Item -ItemType Directory -Force build/java-tests | Out-Null
javac -encoding UTF-8 -d build/java-tests qb-yandexads/src/java/com/defold/extension/qb/ads/AdState.java tests/java/com/defold/extension/qb/ads/AdStateTest.java
java -cp build/java-tests com.defold.extension.qb.ads.AdStateTest
```

Для общего запуска откройте `tests/CMakeLists.txt` в CLion либо используйте CMake:

```sh
cmake -S tests -B build/tests
cmake --build build/tests --config Debug
ctest --test-dir build/tests -C Debug --output-on-failure
```

Нужен компилятор C++11 или новее. Java- и Lua-тесты добавляются в CTest, если найдены соответствующие инструменты. Путь к интерпретатору вне PATH можно передать через `-DLUA_EXECUTABLE=/path/to/luajit`. На Windows с MSVC выполняйте сборку из Developer PowerShell.

Тесты проверяют параметры Lua API, выбор общих и платформенных ID, маршрутизацию Android/iOS, обёртки load/show/hide/destroy, callbacks, отмену и повторные ответы, состояния загрузки и показа, единственность награды и очереди событий. C++-проверка также покрывает AdState, который использует iOS-мост. Для настольных платформ и HTML5 проверяются безопасные вызовы, имитация пяти форматов, смена режима, отмена таймеров удалённого компонента и контекст listener. Платформы и кадровые таймеры в Lua-тестах подменяются.

## Сборка Android

Используйте локальный Extender с Android toolchain. Укажите его адрес в настройках Defold **Preferences → Extensions → Build Server** перед сборкой. Не используйте внешний сервер сборки для этого проекта.

Если в корне лежит Bob, а локальный Extender доступен на порту 9000:

```sh
java -jar bob.jar --build-server http://127.0.0.1:9000 --platform arm64-android --variant release --archive --with-symbols --bundle-output build/android resolve build bundle
```

Для проверки на устройстве откройте проект в Defold, соберите APK и запустите демо. Сначала нажмите инициализацию SDK, затем выберите формат, загрузите его и дождитесь готовности. После этого нажмите показ.

Проверьте каждый формат, скрытие и повторный показ панелей, поворот экрана, отсутствие сети и отмену загрузки. Для rewarded отдельно проверьте полный просмотр, раннее закрытие и отсутствие повторной награды. Повторите проверку для Release-сборки с R8 и APK, полученного из AAB.

Работоспособность myTarget проверяется на собственных блоках с настроенной медиацией. Тестовые блоки Яндекса этого не подтверждают.

## Сборка iOS

Нужен Mac с Xcode и локальным Extender, который умеет собирать iOS и обрабатывать CocoaPods. Подключаемые версии указаны в `qb-yandexads/manifests/ios/Podfile`. Встроенный внешний сервер сборки использовать нельзя.

Для проверки Objective-C++ без сборки движка распакуйте официальный архив `YandexMobileAds 8.7.1` и выполните на Mac:

```sh
sh tests/check_ios.sh /path/to/YandexMobileAds.xcframework/ios-arm64
```

Скрипт использует настоящий Apple SDK и заголовки фреймворка: проверяет исходники моста и native-панели, включая обязательные методы делегатов. В CLion/CTest на Mac проверку можно подключить при настройке CMake через `-DYANDEX_IOS_FRAMEWORK_DIRECTORY=/path/to/YandexMobileAds.xcframework/ios-arm64`.

Для сборки IPA откройте проект на Mac, задайте Bundle Identifier и параметры подписи в Defold, укажите локальный сервер сборки и выберите iOS. Проверьте, что в итоговом Info.plist минимальная версия iOS не ниже 15.0 и сохранены все SKAdNetworkItems, а ресурсы и privacy manifests SDK попали в приложение.

На устройстве проверьте пять форматов, загрузку без сети, отмену, раннее закрытие rewarded, единственность награды, возвращение из фона и поворот экрана. Баннер/native должны находиться в safe area и не закрывать игровые кнопки. Отдельно проверьте уничтожение компонента до callback, несколько полноэкранных запросов и освобождение ресурсов при перезапуске движка.

## Что проверено

Локальные Lua-, Java- и C++-тесты проходят. Java-адаптер компилируется с Яндекс Mobile Ads SDK 8.7.0.

Для iOS версии CocoaPods и их совместимость сверены по podspec; SDK 8.7.1 загружен с проверкой SHA-256, имена методов и делегаты сверены с его заголовками. Lua-тесты проверяют выбор нативного моста для iOS, игнорирование test_mode на обеих мобильных платформах и приоритет ID блоков. Это не заменяет компиляцию под Apple SDK.

Компиляция Objective-C++, сборка IPA, подключение CocoaPods к движку, объединение Info.plist и реальные показы iOS пока не проверены: текущая среда работает на Windows. Сборка APK/AAB, JNI в Android-движке, обработка всей цепочки зависимостей Gradle и D8/R8 также остаются для проверки на целевых платформах.
