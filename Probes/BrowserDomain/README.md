# P0.0: браузерный источник домена

01.12.2026. Выбран **Google Chrome как первый технический кандидат**. Подготовлен
изолированный Manifest V3 прототип. Поддержка браузера ещё не прошла runtime-приёмку;
P0.0 остаётся открытым. Основной Focuselle и его база не меняются.

## Сравнение источников и поставки

| Браузер | Активный домен / согласие | Приватный режим | Поставка и связь с Focuselle | Решение |
| --- | --- | --- | --- | --- |
| Chromium / Chrome | Tabs API; optional `tabs`, запрашиваемый кнопкой. `activeTab` даёт временный доступ после жеста и не выбран для непрерывного источника [1, 2] | `incognito: not_allowed` плюс проверка флага окна/вкладки [3] | Локальная unpacked-проба; для продукта отдельное расширение и native messaging host с разрешённым extension origin [4] | Первый кандидат; на Mac установлен Chrome 158.0.8127.37 |
| Safari | Safari Web Extension, разрешения сайтов управляются пользователем [5] | Доступ к сайтам может распространяться на private browsing; нужен отдельный проверенный фильтр приватности [5] | Содержащее приложение, native app extension, для общей памяти — app groups [6]. Упаковка через Xcode [7] | Второй адаптер: сначала подтвердить приватность и схему поставки |
| Firefox | WebExtensions tabs, `active` отдельно от фокуса окна [8] | `Tab.incognito`, политика `not_allowed` [8, 9] | Отдельная сборка/проверка совместимости; native messaging [10] | После Chrome/Safari; Firefox здесь не установлен |

Chrome 102 указан в manifest как нижняя граница API `storage.session` [11],
а не как обещание поддержки старой версии браузера или подтверждённая версия
на macOS 14. Единственная локально обнаруженная версия Chrome — 158.0.8127.37;
расширение в неё не устанавливалось. Safari/Firefox runtime не проверялись.
Выбор Chrome — инженерное решение: можно проверить протокол домена отдельно
от упаковки Safari. Это не результат сравнительных измерений трёх браузеров.

## Что делает прототип

После отдельного согласия он получает активную вкладку только сфокусированного
обычного окна. URL преобразуется в DNS hostname на границе обработки. Сохраняется
единственный текущий snapshot `{status, domain?, observedAt}`, без истории.
Hostname приводится к нижнему регистру, IDN — к ASCII, конечная точка удаляется.
Поддомены сохраняются; объединения по registrable domain здесь нет.
IP, localhost, служебные страницы, file/data URL и неизвестные состояния
дают обезличенный статус. Путь, query, fragment, credentials, порт, title,
favicon, tab ID и window ID в snapshot не попадают.

Исключения совпадают с доменом и его поддоменами по границе DNS-метки.
Идентификатор исключённой вкладки удаляется до сохранения snapshot; выбранный
пользователем список исключений остаётся настройкой в памяти сессии.
Сбор выключен при установке. До включения вкладки не запрашиваются.
Кнопка остановки стирает домен, выключает сбор и снимает optional `tabs`.
При внешнем отзыве разрешения домен заменяется `noAccess`.

`storage.session` очищается при перезапуске браузера, отключении/перезагрузке
расширения; нового согласия после перезапуска worker внутри той же сессии нет [11].
Нет storage.local/sync, content scripts, сети, чтения history и native host.
Разрешение `tabs` технически шире домена: Chrome отдаёт чувствительные свойства
вкладки [1]. Минимизация делается кодом сразу после ответа браузера, а не более
узким системным разрешением. Полный URL кратковременно существует в ответе API.

Источник событийный: активация, навигация, закрытие вкладки, фокус окна,
отзыв доступа; нет таймера опроса. Последовательная очередь и ревизия запроса
не дают старому ответу восстановить домен после остановки. Это текущий snapshot,
не интервалы активности: `observedAt` — время проверки, по нему нельзя считать
время чтения. Сон/lock Mac и сопоставление Chrome с frontmost app потребуют
будущего моста к app-only источнику. До этого данные в Focuselle не импортируются.

## Получение домена отдельно от ограничения

Прототип ничего не блокирует и не запрашивает DNR-разрешений. Для следующей
пробы Chromium/Firefox рассматривается declarativeNetRequest [12, 13]. Это
фильтрация запросов браузера, а не запрет исполнения приложений и не системный
фильтр. В Chrome dynamic rules переживают перезапуск браузера, session rules
очищаются при завершении браузера/обновлении расширения [12].

Из этого **не следует** снятие правил при завершении Focuselle или остановке
worker. Пока не подтверждены lease/TTL и аварийная очистка, ограничения не
внедрять. Кандидат безопасного выхода из браузерного прототипа — явная очистка
правил из popup, резервный путь — отключение/удаление расширения; фактическое
снятие правил ещё надо испытать. Обход другим браузером/профилем, отключением
расширения, private mode и незапрошенным URL остаётся известным ограничением.
Сетевые обходы, открытые соединения и отключение native host не проверены.

## Проверка кода

```sh
node --test Tests/BrowserDomainTests.mjs
node --check Probes/BrowserDomain/worker.mjs
node --check Probes/BrowserDomain/popup.mjs
```

Все **12 тестов проходят** на Node 26.7.0: нормализация/IDN, удаление полей URL,
private/неизвестная приватность до чтения URL, фокус окна, pending navigation,
исключения с поддоменами, выключенное состояние, отказ/отзыв permissions,
остановка во время async-запроса, restart worker/session reset и обработчики
событий/проверка отправителя popup. Chrome API подставлены; это не browser runtime.

## Воспроизводимая runtime-приёмка

В отдельном тестовом профиле Chrome открыть `chrome://extensions`, включить
режим разработчика, выбрать «Загрузить распакованное расширение» и каталог
`Probes/BrowserDomain`. Открыть popup и дать согласие кнопкой. Для снятия пробы —
остановить сбор, затем удалить расширение на той же странице. Автоматически
расширение не установлено, настройки обычного профиля не менялись.

| Сценарий | Ожидание | Фактический статус |
| --- | --- | --- |
| До согласия / отказ optional permission | disabled; нет домена | Только тест API |
| HTTPS с path/query/fragment, IDN, поддомены | Только нормализованный hostname | Только тест модели |
| Фоновая вкладка, окно без фокуса, другое приложение | Домен не приписывается активному времени | Только тест модели; другое приложение требует runtime |
| Обычное → private окно → обычное | Никаких данных private; старый домен не остаётся текущим | Обязательная runtime-проверка; до неё источник не выпускать |
| Исключённый домен и поддомен | excluded без hostname | Только тест API |
| Отзыв tabs, пауза во время навигации | Текущий домен очищается | Только тест API |
| Закрытие вкладки/окна, crash/restart браузера, disable/uninstall | Нет восстановления старой активности | Worker/session reset протестированы на mock; browser runtime открыт |
| Другой профиль, offline, сон/lock, перевод часов | Нет двойного учёта или выдуманных интервалов | Не проверено; интервалы пока не реализованы |

CPU/wakeups/память/Energy Impact расширения не измерены. Не переходить к
браузерной интеграции P0.1 или блокировке, пока приватность и очистка при отказе
не проверены в реальном Chrome. Следующий независимый технический шаг —
согласовать формат сообщений и проверку их свежести для локального native bridge;
его установка и изменение профиля браузера не являются частью этой пробы.

## Источники

Проверены 01.12.2026; официальные документы разработчиков:

1. [Chrome Tabs: URL и разрешения](https://developer.chrome.com/docs/extensions/reference/api/tabs)
2. [Chrome optional permissions](https://developer.chrome.com/docs/extensions/reference/api/permissions)
3. [Chrome incognito policy](https://developer.chrome.com/docs/extensions/reference/manifest/incognito)
4. [Chrome native messaging и allowed_origins](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging)
5. [Safari permissions](https://developer.apple.com/documentation/safariservices/managing-safari-web-extension-permissions)
6. [Safari native messaging](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension)
7. [Safari Web Extensions и упаковка](https://developer.apple.com/documentation/safariservices/safari-web-extensions)
8. [Firefox Tab: active и incognito](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/tabs/Tab)
9. [Firefox incognito policy](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/manifest.json/incognito)
10. [Firefox native messaging](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/runtime/sendNativeMessage)
11. [Chrome session storage](https://developer.chrome.com/docs/extensions/reference/api/storage)
12. [Chrome declarativeNetRequest: срок жизни rulesets](https://developer.chrome.com/docs/extensions/reference/api/declarativeNetRequest)
13. [Firefox declarativeNetRequest](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/declarativeNetRequest)
