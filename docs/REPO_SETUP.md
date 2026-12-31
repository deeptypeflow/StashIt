# План публикации: исходники на GitHub + личный Cydia-репозиторий

Подготовлено (пока **не** заливалось на GitHub и git-репозитории не создавались — по правилам GitHub
только с разрешения пользователя, перед пушем показать полный diff/состояние).

## Что где лежит

1. **`D:\GITHUB\StashIt`** — исходники проекта (будущий GitHub-репозиторий, например `StashIt`):
   - код, `meow.toml`, `Resources/`, `screenshots/`, `README.md` (EN + RU-вставка), `.gitignore`, этот файл;
   - `.gitignore` исключает `build/` и `*.deb` (бинарники в исходники не коммитим);
   - лицензия пока не выбрана — нужно решение (GPL-3.0 / MIT).
2. **`D:\GITHUB\cydia-repo`** — личный Cydia-репозиторий (будущий GitHub-репозиторий с GitHub Pages,
   например с именем `repo` → `https://<user>.github.io/repo/`). **Не только под StashIt** — личный
   репозиторий под все наработки: новые пакеты просто кладутся в `debs/`, скрипт сам добавляет их в индекс.
   - `debs/com.stash-it_0.1.1_iphoneos-arm.deb` — текущий пакет;
   - `update_repo.py` — генератор `Packages` / `Packages.gz` / `Packages.bz2` / `Release` на чистом
     Python 3 (разбирает `.deb` напрямую, без dpkg/apt; работает на Windows, Pi, Linux);
   - `index.html` — страница репозитория; `depiction/index.html` — страница StashIt (Depiction);
   - `CydiaIcon.png` (128px), `screenshots/touch4.png`, `.nojekyll`, `README.md`.

## Как это устроено (по итогам поиска)

Cydia-репозиторий — это обычный статический APT-репозиторий, который можно раздавать с GitHub Pages:

- в корне: `Packages` (текст), `Packages.gz`, `Packages.bz2`, `Release` (метаданные + контрольные суммы);
- `.deb` лежат рядом (у нас в `debs/`), в `Packages` у каждого — `Filename: debs/...`, `Size`,
  `MD5sum`, `SHA1`, `SHA256`, `SHA512`;
- `CydiaIcon.png` — иконка источника; `index.html` — веб-страница; `Depiction:` в `Packages` указывает
  на HTML-страницу пакета (у нас `depiction/index.html`);
- на GitHub: Settings → Pages → Deploy from a branch → `main`, папка `/ (root)` (или Actions-workflow).
- Полезные примеры/шаблоны, которые смотрел: `MDausch/Example-Cydia-Repository` (простая инструкция),
  `supermamon/Reposi3` (популярный шаблон, теперь archived), `nathanaccidentally/Cydia-Repo-Template`.
  Взял оттуда структуру, но скрипт и страницы написал свои — с автоопределением пакетов и без внешних
  зависимостей.

## Что нужно сделать перед публикацией

1. Лицензия выбрана: **GPL-3.0-only** (`D:\GITHUB\StashIt\LICENSE`, указана в README).
2. В `D:\GITHUB\cydia-repo\update_repo.py` заменить `REPO_URL = "https://USERNAME.github.io/repo/"` на
   реальный адрес (или `ORIGIN`/`LABEL`/`DESCRIPTION` на своё усмотрение).
3. В `D:\GITHUB\cydia-repo\index.html` заменить `USERNAME.github.io/repo` (в тексте и в ссылке `cydia://`).
4. Пересобрать индексы: `python3 update_repo.py` (после правки URL/RREADME/добавления deb).
5. Создать на GitHub два пустых репозитория (например `StashIt` и `repo`) — это делает пользователь
   или ассистент после явного разрешения; затем `git init`, commit, push (с показом diff перед пушем).
6. Включить Pages у `repo` (main / root), проверить `https://<user>.github.io/repo/Packages.bz2`.
7. В Cydia на устройстве: Sources → Edit → Add → URL репозитория.

## Как выпускать обновления

1. Собрать `.deb` на Pi (`meow build -j 1` в `~/StashIt`) → `pi_sync.py get` в
   `D:\GITHUB\StashIt\build\`.
2. Скопировать deb в `D:\GITHUB\cydia-repo\debs\`.
3. `python3 D:\GITHUB\cydia-repo\update_repo.py` (перепишет Packages/Release).
4. Обновить `depiction/index.html` (версия/Changelog) при необходимости.
5. Закоммитить и запушить оба репозитория (после разрешения).

## Напоминание из AGENTS.md

- Любые действия на GitHub (`git push`, создание репозиториев, PR/issues, `gh`) — только с разрешения
  пользователя и после показа полного diff/состояния.
- В интернет без разрешения не лазить (исключение — meow); этот поиск по Cydia-репозиториям сделан по
  прямой просьбе пользователя.
