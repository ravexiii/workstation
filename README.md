<p align="center">
  <img src="docs/images/island-working.png" width="580" alt="Остров у выреза: слева задача из Jira и кошечка за работой, справа — что делает Claude, таймер хода, кольца лимитов и письма">
</p>

<h1 align="center">WorkStation</h1>

<p align="center">
  Jira, почта, Claude Code и Codex — у выреза камеры MacBook.
</p>

<p align="center">
  <a href="https://github.com/ravexiii/workstation/releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/btn-download-dark.svg"><img src="docs/images/btn-download.svg" height="44" alt="Скачать для Mac"></picture></a>
  &nbsp;
  <a href="docs/GUIDE.md"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/btn-guide-dark.svg"><img src="docs/images/btn-guide.svg" height="44" alt="Руководство"></picture></a>
</p>

<p align="center"><sub>macOS 13+ · Apple Silicon и Intel · без прав администратора</sub></p>

<br>

## Установка и обновление

1. В [последнем релизе](https://github.com/ravexiii/workstation/releases/latest) скачайте **WorkStation.dmg** и **WorkStation.dmg.sha256**. [Проверьте контрольную сумму](docs/GUIDE.md#установка).
2. Откройте образ и дважды щёлкните **WorkStation.app**. Нажмите **Установить** или **Обновить**.
3. После запуска извлеките образ. В **Настройки → Доска Jira** укажите ссылку на доску и токен. Почту, Claude и Codex можно подключить отдельно.

Приложение подписано локально (ad hoc) и не прошло нотариализацию Apple. macOS может заблокировать запуск.
Можно [собрать WorkStation из исходников](docs/GUIDE.md#разработка).

Установщик копирует приложение в `~/Applications` и настраивает запуск при входе в систему. При обновлении настройки сохраняются.

## Что умеет

| Сводка | Разрешения | Оповещения |
|:---:|:---:|:---:|
| <img src="docs/images/island-summary.png" alt="Раскрытый остров: Claude, почта, доска"> | <img src="docs/images/approval.png" alt="Запрос разрешения прямо в острове"> | <img src="docs/images/alert-finished.png" alt="Claude закончил"> |

- **Остров.** Справа от выреза — что делает агент, таймер хода, лимиты подписки и контекст. Слева листаются задачи в работе и свежее письмо. Наведите для сводки. Щёлкните доску или почту для превью. В нём щелчок по строке задачи открывает её в Jira, а по карточке письма со стрелкой ↗ — письмо в Outlook. Удержание открывает всю доску или почтовый ящик.
- **Кошечка.** Ждёт ввода или дремлет — сидит внутри острова у выреза; агент работает — спускается и висит под лентой; остров раскрылся — держится за его край.
- **Разрешения.** Отвечайте Claude Code и Codex прямо с острова. Опасное подсвечено с причиной и разрешается удержанием.
- **Оповещения.** Агент закончил или пришло письмо — остров раскроется сам и спрячется через несколько секунд.
- **Окно.** Вся доска, почта, лимиты Claude и превью дисплея. Закрыли — WorkStation работает в фоне.
- **USB-дисплей.** Маленький экран 600×1024 листает задачи спринта и карточку Claude.

<p align="center">
  <img src="docs/images/cat-working.png" width="64" alt="работает">
  <img src="docs/images/cat-attention.png" width="64" alt="ждёт разрешения">
  <img src="docs/images/cat-newMail.png" width="64" alt="письмо">
  <img src="docs/images/cat-tired.png" width="64" alt="лимит на исходе">
  <img src="docs/images/cat-problem.png" width="64" alt="нужен вход">
  <img src="docs/images/cat-sleeping.png" width="64" alt="спит">
</p>
<p align="center"><sub>Кошечка подскажет, как дела: работает · ждёт · письмо · устала · нужен вход · спит</sub></p>

## Открытый код

Задачи, почта и AI-агенты — сегодня это базовый набор любой команды разработки. WorkStation собирает его в одном месте. Код открыт под лицензией [MIT](LICENSE): не хватает своего помощника для работы — добавьте, [как устроен проект](docs/GUIDE.md#разработка).

<details>
<summary><b>Ещё настройки</b> — почта, Codex, профиль компании, остров, удаление</summary>

<br>

- **Профиль компании** — файл от коллег сам подставит адреса Jira и почты: Настройки → Профиль компании.
- **Почта Exchange** — логин и пароль учётки. Работает из офиса или по VPN.
- **Codex** — Claude → Codex → Подключить, затем один раз `/hooks` в Codex.
- **Остров** — выключить, выбрать экран и что раскрывает его само: Настройки → Остров у выреза. Если у выреза уже живёт NotchNook, Boring Notch или похожее, остров уступает им место и появляется только с запросами разрешений — это тоже выключается там.
- **Удалить** — Настройки → О программе → Удалить WorkStation. Уберёт всё, включая хуки и секреты.

</details>

<details>
<summary><b>Все скриншоты</b></summary>

<br>

| Codex работает | Ждёт разрешения | Новое письмо |
|:---:|:---:|:---:|
| <img src="docs/images/island-codex.png" alt="Codex работает"> | <img src="docs/images/island-attention.png" alt="Ждёт разрешения"> | <img src="docs/images/alert-mail.png" alt="Новое письмо"> |

| Опасная команда | Правка от Codex |
|:---:|:---:|
| <img src="docs/images/approval-risky.png" alt="Опасная команда: разрешить удержанием"> | <img src="docs/images/approval-codex.png" alt="Правка файла от Codex"> |

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-overview-dark.png">
    <img src="docs/images/window-overview-light.png" width="800" alt="Окно WorkStation: обзор">
  </picture>
</p>

<p align="center"><img src="docs/images/lcd-page.png" width="260" alt="USB-дисплей: задачи спринта и карточка Claude"></p>

</details>

<p align="center"><sub><a href="docs/GUIDE.md">Руководство</a> · <a href="https://github.com/ravexiii/workstation/releases">Релизы</a> · <a href="LICENSE">Лицензия MIT</a></sub></p>
