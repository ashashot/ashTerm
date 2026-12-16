# ashTerm

Нативный терминал для macOS 27+, который показывает, что запущено в каждой сессии: процессы, ресурсы, порты, git, AI-агенты и комнаты агентов.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![macOS](https://img.shields.io/badge/macOS-27%2B-black)
![Swift](https://img.shields.io/badge/Swift-6.2-orange)

> English version: [README.md](README.md) · Спецификация: [docs/SPEC.md](docs/SPEC.md)

## Сборка

Нужен Xcode с компонентом Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`).
Если `xcode-select` указывает на Command Line Tools, задайте `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

Проект для Xcode: `open ashTerm.xcodeproj` (схема `AshTerm`, подпись командой разработчика, ⌘R запускает с отладчиком). Файл генерируется из `project.yml`: после изменения настроек или набора файлов — `xcodegen generate`. При первой сборке Xcode спросит доверие к плагину SwiftTerm — разрешите.

Сборка из консоли без Xcode-проекта (подпись ad-hoc):

```sh
scripts/build-app.sh          # build/ashTerm.app (release)
scripts/build-app.sh debug    # отладочная сборка
open build/ashTerm.app

scripts/test.sh               # тесты ядра
swift run ashterm ps --here   # отладочный CLI: процессы текущей сессии
swift run ashterm agents      # запущенные Claude Code: статус, токены, стоимость
```

## Структура

| Путь | Что там |
|---|---|
| `Sources/AshCore` | Ядро: процессы (sysctl/libproc), дерево, сессии, классификация, git |
| `Sources/AshTermApp` | Приложение: SwiftUI, три колонки, SwiftTerm |
| `Sources/ashterm` | Отладочный CLI поверх ядра |
| `Tests/AshCoreTests` | Тесты ядра |
| `iOS` | Приложение-компаньон для iPhone/iPad ([iOS/README.md](iOS/README.md)) |

## Комната проекта

Агенты комнаты — Claude Code, Codex или Gemini CLI, в том числе на локальной модели (Ollama, LM Studio для Claude Code и Codex). Они переписываются командами `ashterm msg`; переписка и ваши сообщения агентам — на экране проекта, вкладка **Chat** (журнал `.ashterm/chat.jsonl`).

- Codex запускается с профилем песочницы, который открывает только сокет приложения; интернет остаётся закрытым.
- Codex и Gemini не сообщают свой статус: «ждёт задания» определяется по молчащему пять секунд экрану без вопроса на нём.
- Токены, стоимость и лимиты считаются только для Claude Code.

### Задачи проекта

Откройте **Tasks → New Task** на дашборде проекта на Mac. Укажите заголовок, описание и статус; комнату и исполнителя можно выбрать по желанию (если выбраны оба, агент должен состоять в этой комнате).

Назначенная задача сразу уходит агенту. Неназначенные задачи распределяет **Project Manager** (или лидер комнаты, если менеджера нет). Агенты работают с задачами через CLI:

```sh
ashterm tasks                         # список доступных задач
ashterm tasks ID                      # детали и кандидаты
ashterm tasks ID assign NAME          # назначить (менеджер или лидер)
ashterm tasks ID status inProgress    # todo, inProgress, blocked, done
ashterm tasks ID rework "Добавь тест на пустой ввод"
```

## Горячие клавиши

| Клавиши | Действие |
|---|---|
| ⌘T | Новая сессия в папке текущей |
| ⌘W | Закрыть сессию (панель в фокусе) |
| ⌘D / ⌘⇧D | Разделить по вертикали / горизонтали |
| ⌥⌘→ / ⌥⌘← | Следующая / предыдущая панель |
| ⌘1…⌘9 | Перейти к сессии |
| ⌘⇧] / ⌘⇧[ | Следующая / предыдущая сессия |
| ⌘I | Показать / скрыть панель информации |
| ⌘⇧A | Запустить агента (пресет, папка, первое задание) |
| ⌘⇧N | Новый проект: папка + git + шаблон + агент |
| ⌘F / ⌘G / ⌘⇧G | Поиск в выводе, следующее / предыдущее совпадение |
| ⌘K | Очистить прокрутку |
| ⌘↑ / ⌘↓ | Предыдущая / следующая команда (метки OSC 133) |
| ⌘⇧R | Отчёт о расходах за день / неделю / месяц, экспорт CSV и JSON |
| ⌘, | Настройки: уведомления, бюджеты, история, папка проектов |

История: `~/Library/Application Support/ashTerm/history.sqlite`, снимки вывода — в `output/` рядом.

Внутри каждой сессии доступна команда `ashterm` (её можно вызывать и из агентов):

```sh
ashterm notify "тесты прошли"     # уведомление macOS и отметка «ждёт вас»
ashterm name "рефакторинг API"    # название сессии в боковой панели
ashterm run --split "npm run dev" # команда в соседней панели (без --split — в новой вкладке)
ashterm agents                    # Claude Code: статус, токены, стоимость
ashterm projects [~/Sites]        # проекты и группы папок, как в боковой панели
```

Запуск с командой в первой сессии: `open -a build/ashTerm.app --env ASHTERM_INITIAL_COMMAND='claude'`.

## Участие в разработке

Будем рады вашим PR и идеям — см. [CONTRIBUTING.md](CONTRIBUTING.md), [Кодекс поведения](CODE_OF_CONDUCT.md) и [Политику безопасности](SECURITY.md).

## Автор

Автор и мейнтейнер — **Ashot Mirzoian** ([@ashashot](https://github.com/ashashot)).

## Лицензия

Проект распространяется под лицензией MIT. Подробнее — в [LICENSE](LICENSE).
