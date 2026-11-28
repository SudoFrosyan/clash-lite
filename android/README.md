# Clash Lite (Android)

Рядом лежат три папки: `zig/` (ядро + jni.zig), `android/` (этот проект), `tools/` (скрипты).

## Сборка
1. `./android/build_native.sh` - собирает libclash.so (arm64) в app/src/main/jniLibs
2. Открыть `android/` в Android Studio (он сам создаст Gradle wrapper), Run на arm64-телефоне.

## Картинки карт
```
pip install pillow                      # один раз, чтобы уменьшать картинки до 256 px
python3 tools/import_assets.py --src /путь/к/resources
```
`--src` - папка, в которой лежит `cr/` (можно и сам `cr/`). Скрипт кладёт `card_<id>.png`
в `android/app/src/main/res/drawable-nodpi` и пишет `tools/assets_report.txt`.

- Приоритет: `--extra` > card-gen/0.5 > 0.4 > 0.3 > 0.2 > 0.1 > fan_kit/cards, то есть берётся самая новая версия.
- Для карт, которых нет в архиве, положите картинки в любую папку и добавьте `--extra та_папка`
  (имя файла любое: `Royal-Hogs.png`, `royal_hogs.PNG`, `RoyalHogs.png`).
- `--webp` делает файлы меньше, `--size 192` меняет размер, `--dry-run` только показывает план.
- `tools/assets_plan.txt` - готовый план по вашему списку путей (какая карта откуда берётся).

В игре карта без картинки рисуется буквой, юниты на арене - кружком с буквой.
Если картинка есть, юнит на арене - круглый портрет из неё в кольце цвета команды.

Cards.kt генерируется из unit_defs ядра (build_core.py), после добавления юнитов его надо пересоздать.
