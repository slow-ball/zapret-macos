# Ссылки zapret://

Приложение принимает ссылки `zapret://` — из виджета, из Shortcuts (действие «Открыть URL»),
из скриптов и автоматизации. Имя после `//` — действие, аргументы — в строке запроса.

| Ссылка | Что делает |
|---|---|
| `zapret://on`, `zapret://start` | включает zapret (если выключен) |
| `zapret://off`, `zapret://stop` | выключает |
| `zapret://toggle` | переключает |
| `zapret://refresh` | проверяет YouTube, Discord и голос Discord без смены стратегии |
| `zapret://check` | подбор стратегии и открытие окна |
| `zapret://adaptive` | включает адаптивную стратегию |
| `zapret://open?page=settings` | открывает окно на странице (`home`, `strategies`, `adaptive`, `sites`, `diagnostics`, `journal`, `settings`) |
| `zapret://site?site=https://example.com/` | проверяет сайт: почему не открывается, своя стратегия |
| `zapret://scope?mode=smart` | режим сайтов: `all`, `smart`, `lists` |
| `zapret://game?mode=off` | игровой фильтр: `off`, `tcp`, `udp`, `all` |
| `zapret://vpn?mode=keep` | «Работать при включённом VPN»: `keep` или `auto` |
| `zapret://telegram` | включает прокси для Telegram и подключает его |
| `zapret://update` | обновляет zapret |

То же самое из терминала — команды `zapret.sh` (`start`, `stop`, `check`, `scope`, `game`, `vpn`):
ссылки нужны там, где терминала нет.

## Shortcuts

1. В приложении «Команды» создайте команду и добавьте действие **«Открыть URL»**.
2. Вставьте ссылку, например `zapret://check`.
3. Назначьте команде клавишу, пункт в меню «Быстрые команды» или триггер (время, Wi-Fi, фокус).

Готовые идеи: «Включить zapret и открыть YouTube» (`zapret://on` + открыть сайт), «Проверить, почему
не открывается сайт» (`zapret://site?site=…`), «Включить умный режим на мобильном интернете»
(`zapret://scope?mode=smart`), «Показать проверку» (`zapret://open?page=diagnostics`).

App Intents (действия приложения прямо в Shortcuts без «Открыть URL») пока нет: приложение
собирается без Xcode, а системе нужен шаг сборки метаданных Intents. Ссылки закрывают тот же сценарий.
