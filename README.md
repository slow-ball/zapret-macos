<div align="center">

<img src=".github/icon.png" width="128" alt="">

# zapret для macOS

**YouTube, Discord и Telegram на Mac.**

[![Release](https://img.shields.io/github/v/release/slow-ball/zapret-macos?label=версия)](https://github.com/slow-ball/zapret-macos/releases/latest)
![macOS](https://img.shields.io/badge/macOS_14+-Intel%20%7C%20Apple%20Silicon-black?logo=apple)
[![Check](https://img.shields.io/github/actions/workflow/status/slow-ball/zapret-macos/check.yml?branch=main&label=проверки)](https://github.com/slow-ball/zapret-macos/actions/workflows/check.yml)

### [Скачать zapret.dmg](https://github.com/slow-ball/zapret-macos/releases/latest/download/zapret.dmg)

Русский · [English](README.en.md)

</div>

> [!IMPORTANT]
> **Переход с 1.0.6 и 1.0.7**<br>
> Рекомендуем один раз обновиться вручную. Встроенное обновление может оставить старую версию приложения и виджета.
>
> Полностью закройте zapret, [скачайте DMG](https://github.com/slow-ball/zapret-macos/releases/latest/download/zapret.dmg) и замените zapret в «Программах». Откройте его оттуда. Если версии приложения и службы различаются, нажмите **«Обновить»**.

<p align="center"><img src=".github/screenshots/hero.jpg" alt="Окно zapret и панель в строке меню" width="100%"></p>

## Возможности

- **YouTube и Discord.** zapret запоминает рабочие настройки для видео и голосовых каналов.
- **Telegram.** Встроенный прокси восстанавливает соединение при сбоях.
- **Стратегии.** Автоподбор, избранное и проверка каждой стратегии. Набор Flowseal обновляется автоматически.
- **DNS для нейросетей.** Выбор провайдера и проверка подключения.
- **Быстрый доступ.** Управляйте zapret из строки меню или виджета.

Как это устроено и чем отличается от SOCKS-обёрток — [docs/why-zapret.md](docs/why-zapret.md).

## Установка

1. Скачать **[zapret.dmg](https://github.com/slow-ball/zapret-macos/releases/latest/download/zapret.dmg)** и перетащить zapret в «Программы».
2. Открыть zapret. Если macOS не даёт: **Системные настройки → Конфиденциальность и безопасность →
   «Всё равно открыть»** (один раз — почему, см. ниже).
3. Нажать **«Установить»** и ввести пароль от мака. Перезапустить браузер.

Через [Homebrew](https://brew.sh): `brew install --cask slow-ball/tap/zapret`

## Если что-то не открывается

**«Сайты» → «Сайт не открывается?»** — zapret за несколько секунд скажет, в чём дело: провайдер, DNS,
заблокированный адрес или сам сервис, — и подберёт способ именно для этого сайта. На странице
**«Адаптация»** видно, какой приём у каждого сайта и почему он менялся.

Не помогло — **«Проверка» → «Сообщить о проблеме»**: откроется готовый отчёт, IP-адреса и имена из него убраны.

## Вопросы

<details>
<summary>Можно вместе с VPN?</summary>

Да. Пока VPN включён, трафик идёт через него; выключите — zapret сразу продолжит работу.
</details>

<details>
<summary>Почему macOS не даёт открыть приложение?</summary>

Подпись Apple требует платный аккаунт на реальное имя, а проект анонимный. Приложение собирается открыто,
в GitHub Actions из этого репозитория. Разрешить открытие нужно один раз.
</details>

<details>
<summary>Это безопасно?</summary>

Всё, что zapret скачивает, проверяется: обновления — подписью ключа проекта, движок и приложение —
контрольными суммами, закреплёнными в коде. Приложение само сверяет установленные файлы с подписанным
релизом. Пароль нужен один раз — для правил файрвола macOS; дальше приложение управляет zapret без пароля,
но только фиксированным набором команд. Движок работает без прав root.

Прокси для Telegram ничего не расшифровывает: данные зашифрованы самим Telegram. DNS для нейросетей — это
сторонние бесплатные сервисы (WebShift DNS, DNS-AI, MagicDNS, Malw.link, Geodema DNS): им видно, какие сайты вы открываете.
</details>

<details>
<summary>Тормозит ли интернет?</summary>

Нет. Движок трогает только первые пакеты соединения, остальное проходит как есть. Если провайдер
замедляет сам сервис целиком — по адресам, а не по имени сайта, — это никакой обход пакетов не снимет,
и zapret честно скажет об этом в «Сайт не открывается?».
</details>

<details>
<summary>Что и куда ставится, как удалить?</summary>

Приложение — в «Программы», папка проекта со своими списками сайтов — `~/zapret-macos`, служебная часть —
`/opt/zapret-macos` и службы `com.zapret-macos.*`. Удалить: **Настройки → «Удалить…»** — уберётся всё,
вместе с правилами файрвола.
</details>

<details>
<summary>Для продвинутых: Терминал</summary>

`~/zapret-macos/zapret.command` — меню, `~/zapret-macos/src/zapret.sh help` — все команды.
Как устроен проект и как его собрать — в [ARCHITECTURE.md](ARCHITECTURE.md).
</details>

## Спасибо

Движок вырос из [zapret](https://github.com/bol-van/zapret) (bol-van) и маковского порта nfqws от
[Flowseal](https://github.com/Flowseal/zapret-mac-discord-youtube). Стратегии Windows-версии и посредники
для Telegram — от [Flowseal](https://github.com/Flowseal) и его сообщества. Лицензия — [MIT](LICENSE).
