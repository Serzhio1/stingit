#!/usr/bin/env bash
set -euo pipefail
# ============================================================
#          Stingit — установка движка Betterleaks
# ------------------------------------------------------------
# Скрипт скачивает релиз Betterleaks 2.0.3 с GitHub, проверяет его
# и только после успешных проверок ставит в ~/.local/bin/betterleaks.
#
# Репозиторий Betterleaks: https://github.com/betterleaks/betterleaks — лицензия MIT
#
# Почему версия и контрольные суммы SHA256 закреплены в скрипте, а не берутся из сети:
#  - все пользователи получают один и тот же движок, совместимый с betterleaks.toml и pre-commit;
#  - эталонный хеш не приходит из сети вместе с архивом, поэтому подмена архива вместе с суммой
#    на стороне сервера не пройдёт проверку;
#  - обновление движка делается осознанно: правкой BETTERLEAKS_VERSION и хешей ниже
#    с последующим прогоном тестов хуков и установщика.
#
# Что делает скрипт:
#  1. Определяет систему и архитектуру процессора, берёт контрольную сумму SHA256
#     из зашитого в скрипт списка, а не из сети.
#  2. Скачивает архив во временную папку и сверяет его хеш SHA256.
#  3. Распаковывает архив во временную папку и проверяет новый движок ДО замены старого:
#     - команда version возвращает ожидаемую версию 2.0.3;
#     - команда config check компилирует все правила и фильтры из betterleaks.toml;
#     - пробный поиск командой filesystem . с рабочими флагами хука находит тестовый пароль
#       и возвращает код 10, а на чистом файле возвращает код 0.
#     Целостность файла движка уже гарантирует SHA256, а все форматы секретов
#     и заглушек проверяются в pre-commit-tests.bats, поэтому одного тестового
#     пароля для проверки цепочки запуска достаточно.
#  4. Если установленная версия новее 2.0.3, откат выполняется только с флагом --force.
#  5. Перед заменой сохраняет прежний файл как betterleaks.bak и переносит новые файлы
#     атомарно через mv внутри одной папки установки:
#       betterleaks             — сам движок
#       betterleaks.LICENSE     — лицензия MIT из архива релиза
#
# Использование:
#   bash scripts/install-betterleaks.sh
#   bash scripts/install-betterleaks.sh --upgrade
#   bash scripts/install-betterleaks.sh --force
#   bash scripts/install-betterleaks.sh --install-dir <папка> --config <путь к betterleaks.toml>
# ============================================================

readonly BETTERLEAKS_VERSION="2.0.3"
readonly SECRETS_FOUND_EXIT_CODE=10

# Контрольные суммы SHA256 архивов релиза v2.0.3 из официального файла checksums.txt
readonly SHA256_LINUX_X64="08300905d9c526a19712779ba05084a734ed9fdcc633da72a8ec4a708a6ba2ac"
readonly SHA256_LINUX_ARM64="8790663ed57553f56aa8b750773c745fc900a5bf88055a224317fea37f096927"
readonly SHA256_DARWIN_X64="3a6dd8b2ccef0d6afedb5cffa32b5fcdafd19dda249f4df6a7366ab3f3c364a4"
readonly SHA256_DARWIN_ARM64="66b4ee570aeb0a8183503c89f39c5f619a526756ddc07ceaf67e7903754b7fce"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
DEFAULT_CONFIG_FILE="$SCRIPT_DIR/../pre-commit-hook/betterleaks.toml"

INSTALL_DIR=""
if [[ -n "${HOME:-}" ]]; then
  INSTALL_DIR="$HOME/.local/bin"
fi
CONFIG_FILE=""
UPGRADE=0
FORCE=0

WORK_DIR=""
STAGED_BIN=""
STAGED_LICENSE=""

print_usage() {
  cat <<'EOF'
Установка движка Betterleaks для хука pre-commit от Stingit.

Использование:
  bash scripts/install-betterleaks.sh [флаги]

Флаги:
  --upgrade            Переустановить версию 2.0.3 заново, даже если она уже установлена.
                       Старый файл сохраняется как betterleaks.bak рядом с программой.
  --force              Разрешить установку поверх более новой уже установленной версии,
                       то есть откат до 2.0.3. Также переустанавливает текущую версию.
  --install-dir <путь> Папка для установки. По умолчанию: ~/.local/bin
                       Рядом с betterleaks создаются betterleaks.LICENSE и betterleaks.bak.
  --config <путь>      Файл правил betterleaks.toml для проверки нового движка перед установкой.
                       По умолчанию: pre-commit-hook/betterleaks.toml из репозитория stingit.
  -h, --help           Показать эту справку и выйти.

Примеры:
  bash scripts/install-betterleaks.sh
  bash scripts/install-betterleaks.sh --upgrade
  bash scripts/install-betterleaks.sh --install-dir /tmp/bl-test --config ./pre-commit-hook/betterleaks.toml
EOF
}

fail() {
  echo "install-betterleaks: ошибка: $*" >&2
  exit 1
}

# Чистим временную папку и недоперенесённые временные файлы при любом выходе из скрипта
cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "${WORK_DIR:-}" ]]; then
    rm -rf "$WORK_DIR"
  fi
  if [[ -n "${STAGED_BIN:-}" && -e "${STAGED_BIN:-}" ]]; then
    rm -f "$STAGED_BIN"
  fi
  if [[ -n "${STAGED_LICENSE:-}" && -e "${STAGED_LICENSE:-}" ]]; then
    rm -f "$STAGED_LICENSE"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Сравнение версий X.Y.Z без внешних утилит сортировки:
# печатает -1 если первая меньше второй, 0 если равны, 1 если первая больше второй
compare_versions() {
  local a b c d e f
  IFS='.' read -r a b c <<< "$1"
  IFS='.' read -r d e f <<< "$2"
  a=${a:-0}
  b=${b:-0}
  c=${c:-0}
  d=${d:-0}
  e=${e:-0}
  f=${f:-0}
  if (( a != d )); then
    if (( a < d )); then echo "-1"; else echo "1"; fi
    return 0
  fi
  if (( b != e )); then
    if (( b < e )); then echo "-1"; else echo "1"; fi
    return 0
  fi
  if (( c != f )); then
    if (( c < f )); then echo "-1"; else echo "1"; fi
    return 0
  fi
  echo "0"
}

# Достаёт номер вида X.Y.Z из первой строки вывода команды version
extract_version() {
  printf '%s\n' "$1" | sed -nE "1{s/^[^0-9]*v?([0-9]+\.[0-9]+\.[0-9]+).*$/\1/p;}"
}

sha256_of_file() {
  local hash_line
  if command -v sha256sum >/dev/null 2>&1; then
    hash_line=$(sha256sum "$1")
  elif command -v shasum >/dev/null 2>&1; then
    hash_line=$(shasum -a 256 "$1")
  else
    fail "не найдена утилита sha256sum или shasum для проверки контрольной суммы архива"
  fi
  printf '%s\n' "${hash_line%% *}"
}

download_file() {
  local url="$1"
  local dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fSL --retry 3 --connect-timeout 15 --max-time 300 -o "$dest" "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=3 --timeout=30 -O "$dest" "$url"
  else
    fail "не найдена утилита curl или wget для скачивания архива"
  fi
}

# ---------- Разбор аргументов командной строки ----------

while [[ $# -gt 0 ]]; do
  case "$1" in
    --upgrade)
      UPGRADE=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --install-dir)
      [[ $# -ge 2 ]] || fail "после флага --install-dir нужно указать путь к папке"
      INSTALL_DIR="$2"
      shift 2
      ;;
    --config)
      [[ $# -ge 2 ]] || fail "после флага --config нужно указать путь к файлу betterleaks.toml"
      CONFIG_FILE="$2"
      shift 2
      ;;
    -h|--help)
      print_usage
      exit 0
      ;;
    *)
      fail "неизвестный аргумент: $1. Запустите с --help для справки."
      ;;
  esac
done

if [[ -z "$INSTALL_DIR" ]]; then
  fail "не удалось определить папку установки: переменная HOME пуста. Укажите папку через --install-dir"
fi

# ---------- Проверка конфига правил ДО скачивания ----------

if [[ -z "$CONFIG_FILE" ]]; then
  CONFIG_FILE="$DEFAULT_CONFIG_FILE"
fi
[[ -f "$CONFIG_FILE" && -r "$CONFIG_FILE" ]] || fail "файл правил betterleaks.toml не найден или недоступен для чтения: $CONFIG_FILE. Укажите его через --config"
CONFIG_DIR=$(cd "$(dirname "$CONFIG_FILE")" && pwd -P)
CONFIG_FILE="$CONFIG_DIR/$(basename "$CONFIG_FILE")"

# ---------- Определение платформы и контрольной суммы ----------

OS_NAME=$(uname -s)
case "$OS_NAME" in
  Linux)  PLATFORM="linux" ;;
  Darwin) PLATFORM="darwin" ;;
  *)      fail "неподдерживаемая система $OS_NAME: поддерживаются только Linux и macOS" ;;
esac

ARCH_NAME=$(uname -m)
case "$ARCH_NAME" in
  x86_64|amd64)  ARCH="x64" ;;
  arm64|aarch64) ARCH="arm64" ;;
  *)             fail "неподдерживаемая архитектура процессора $ARCH_NAME: поддерживаются x86_64 и arm64" ;;
esac

case "$PLATFORM" in
  linux)
    if [[ "$ARCH" == "x64" ]]; then
      EXPECTED_SHA256="$SHA256_LINUX_X64"
    else
      EXPECTED_SHA256="$SHA256_LINUX_ARM64"
    fi
    ;;
  darwin)
    if [[ "$ARCH" == "x64" ]]; then
      EXPECTED_SHA256="$SHA256_DARWIN_X64"
    else
      EXPECTED_SHA256="$SHA256_DARWIN_ARM64"
    fi
    ;;
esac

TARGET_BIN="$INSTALL_DIR/betterleaks"
TARGET_LICENSE="$INSTALL_DIR/betterleaks.LICENSE"
BACKUP_BIN="$INSTALL_DIR/betterleaks.bak"

# ---------- Решение: нужно ли скачивать и ставить ----------

if [[ -f "$TARGET_BIN" ]]; then
  INSTALLED_RAW=$("$TARGET_BIN" version 2>/dev/null || true)
  INSTALLED_VERSION=$(extract_version "$INSTALLED_RAW")

  if [[ -z "$INSTALLED_VERSION" ]]; then
    echo "install-betterleaks: файл $TARGET_BIN уже существует, но его версия не определяется."
    echo "install-betterleaks: сделаем копию в betterleaks.bak и заменим на рабочий Betterleaks $BETTERLEAKS_VERSION."
  else
    VERSION_CMP=$(compare_versions "$INSTALLED_VERSION" "$BETTERLEAKS_VERSION")

    if [[ "$VERSION_CMP" == "1" && "$FORCE" -eq 0 ]]; then
      echo "install-betterleaks: установка отменена — уже установлена более новая версия $INSTALLED_VERSION," >&2
      echo "а этот скрипт ставит версию $BETTERLEAKS_VERSION." >&2
      echo "Текущий файл $TARGET_BIN не изменён." >&2
      echo "Если вам действительно нужен откат до $BETTERLEAKS_VERSION, повторите команду с флагом --force:" >&2
      echo "  bash $0 --install-dir \"$INSTALL_DIR\" --force" >&2
      exit 1
    fi

    if [[ "$VERSION_CMP" == "0" && "$UPGRADE" -eq 0 && "$FORCE" -eq 0 ]]; then
      if [[ -f "$TARGET_LICENSE" ]]; then
        echo "install-betterleaks: Betterleaks $BETTERLEAKS_VERSION уже установлен: $TARGET_BIN"
        echo "Ничего не меняем. Для принудительной переустановки запустите с флагом --upgrade."
        exit 0
      fi
      echo "install-betterleaks: Betterleaks $INSTALLED_VERSION уже установлен, но нет файла лицензии betterleaks.LICENSE — восстановим его."
    fi

    if [[ "$VERSION_CMP" == "-1" ]]; then
      echo "install-betterleaks: найдена более старая версия $INSTALLED_VERSION — обновляем до $BETTERLEAKS_VERSION."
    elif [[ "$VERSION_CMP" == "1" ]]; then
      echo "install-betterleaks: указан флаг --force — откатываем версию $INSTALLED_VERSION до $BETTERLEAKS_VERSION."
    fi
  fi
fi

# ---------- Скачивание, проверка хеша и распаковка во временную папку ----------

ARCHIVE_NAME="betterleaks_${BETTERLEAKS_VERSION}_${PLATFORM}_${ARCH}.tar.gz"
DOWNLOAD_URL="https://github.com/betterleaks/betterleaks/releases/download/v${BETTERLEAKS_VERSION}/${ARCHIVE_NAME}"

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/stingit-betterleaks.XXXXXX")
ARCHIVE_FILE="$WORK_DIR/$ARCHIVE_NAME"
UNPACK_DIR="$WORK_DIR/unpack"

echo "install-betterleaks: скачиваем $ARCHIVE_NAME из релиза v$BETTERLEAKS_VERSION..."
if ! download_file "$DOWNLOAD_URL" "$ARCHIVE_FILE"; then
  fail "не удалось скачать архив $DOWNLOAD_URL. Проверьте подключение к интернету и доступность GitHub"
fi
[[ -s "$ARCHIVE_FILE" ]] || fail "скачанный архив пустой: $ARCHIVE_FILE"

echo "install-betterleaks: проверяем контрольную сумму SHA256..."
ACTUAL_SHA256=$(sha256_of_file "$ARCHIVE_FILE")
if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
  echo "install-betterleaks: контрольная сумма архива не совпала с ожидаемой!" >&2
  echo "  Ожидалась: $EXPECTED_SHA256" >&2
  echo "  Получена:  $ACTUAL_SHA256" >&2
  echo "Архив не распакован и никуда не установлен, временные файлы будут удалены." >&2
  exit 1
fi

mkdir -p "$UNPACK_DIR"
if ! tar -xzf "$ARCHIVE_FILE" -C "$UNPACK_DIR"; then
  fail "не удалось распаковать архив $ARCHIVE_NAME"
fi

NEW_BIN="$UNPACK_DIR/betterleaks"
NEW_LICENSE="$UNPACK_DIR/LICENSE"
[[ -f "$NEW_BIN" ]] || fail "внутри архива нет исполняемого файла betterleaks"
[[ -f "$NEW_LICENSE" ]] || fail "внутри архива нет файла лицензии LICENSE"
chmod 755 "$NEW_BIN"

# ---------- Проверка нового движка ДО замены старого ----------

NEW_VERSION=$(extract_version "$("$NEW_BIN" version 2>/dev/null || true)")
if [[ "$NEW_VERSION" != "$BETTERLEAKS_VERSION" ]]; then
  fail "проверка нового движка не пройдена: ожидали версию $BETTERLEAKS_VERSION, получили '$NEW_VERSION'. Старый файл не тронут"
fi

echo "install-betterleaks: проверяем файл правил betterleaks.toml командой config check..."
if ! "$NEW_BIN" config check --no-color -c "$CONFIG_FILE" > "$WORK_DIR/config_check.log" 2>&1; then
  cat "$WORK_DIR/config_check.log" >&2
  fail "новый движок не принял файл правил $CONFIG_FILE. Старый файл не тронут"
fi

# Один секрет и один чистый файл проверяют команду запуска и коды возврата.
# Форматы секретов и заглушек проверяются отдельно в pre-commit-tests.bats.
SMOKE_LEAK_DIR="$WORK_DIR/smoke_leak"
SMOKE_CLEAN_DIR="$WORK_DIR/smoke_clean"
mkdir -p "$SMOKE_LEAK_DIR" "$SMOKE_CLEAN_DIR"
# Собираем проверочную строку из частей при запуске, чтобы сам код установщика не походил на секрет
SMOKE_NAME_PART_A="pass"
SMOKE_NAME_PART_B="word"
SMOKE_VAL_PART_A="Xk9mP2vL"
SMOKE_VAL_PART_B="7qR4wT8z"
printf '%s%s = "%s%s"\n' "$SMOKE_NAME_PART_A" "$SMOKE_NAME_PART_B" "$SMOKE_VAL_PART_A" "$SMOKE_VAL_PART_B" > "$SMOKE_LEAK_DIR/test.conf"
printf 'просто обычный текст про настройку приложения без паролей\n' > "$SMOKE_CLEAN_DIR/readme.txt"

echo "install-betterleaks: проверяем, что новый движок находит тестовый секрет..."
SMOKE_LEAK_RC=0
( cd "$SMOKE_LEAK_DIR" && "$NEW_BIN" filesystem . \
    --redact --no-color --no-banner --log-level error \
    --exit-code "$SECRETS_FOUND_EXIT_CODE" \
    --config "$CONFIG_FILE" < /dev/null > "$WORK_DIR/smoke_leak.log" 2>&1 ) || SMOKE_LEAK_RC=$?
if [[ "$SMOKE_LEAK_RC" -ne "$SECRETS_FOUND_EXIT_CODE" ]]; then
  cat "$WORK_DIR/smoke_leak.log" >&2
  fail "пробный поиск не обнаружил тестовый пароль — движок вернул код $SMOKE_LEAK_RC вместо $SECRETS_FOUND_EXIT_CODE. Старый файл не тронут"
fi

echo "install-betterleaks: проверяем, что на чистом файле нет ложных ошибок..."
SMOKE_CLEAN_RC=0
( cd "$SMOKE_CLEAN_DIR" && "$NEW_BIN" filesystem . \
    --redact --no-color --no-banner --log-level error \
    --exit-code "$SECRETS_FOUND_EXIT_CODE" \
    --config "$CONFIG_FILE" < /dev/null > "$WORK_DIR/smoke_clean.log" 2>&1 ) || SMOKE_CLEAN_RC=$?
if [[ "$SMOKE_CLEAN_RC" -ne 0 ]]; then
  cat "$WORK_DIR/smoke_clean.log" >&2
  fail "пробный поиск на чистом файле завершился с ошибкой, код $SMOKE_CLEAN_RC. Старый файл не тронут"
fi

# ---------- Атомарная установка в папку назначения ----------

mkdir -p "$INSTALL_DIR" || fail "не удалось создать папку установки: $INSTALL_DIR"
INSTALL_DIR=$(cd "$INSTALL_DIR" && pwd -P)
TARGET_BIN="$INSTALL_DIR/betterleaks"
TARGET_LICENSE="$INSTALL_DIR/betterleaks.LICENSE"
BACKUP_BIN="$INSTALL_DIR/betterleaks.bak"

if [[ -e "$TARGET_BIN" ]]; then
  cp "$TARGET_BIN" "$BACKUP_BIN" || fail "не удалось сохранить прежний файл в $BACKUP_BIN"
fi

STAGED_LICENSE=$(mktemp "$INSTALL_DIR/.betterleaks-license.XXXXXX")
cp "$NEW_LICENSE" "$STAGED_LICENSE" || fail "не удалось подготовить файл лицензии"
chmod 644 "$STAGED_LICENSE"
mv -f "$STAGED_LICENSE" "$TARGET_LICENSE" || fail "не удалось установить файл лицензии $TARGET_LICENSE"
STAGED_LICENSE=""

STAGED_BIN=$(mktemp "$INSTALL_DIR/.betterleaks-bin.XXXXXX")
cp "$NEW_BIN" "$STAGED_BIN" || fail "не удалось подготовить файл движка"
chmod 755 "$STAGED_BIN"
mv -f "$STAGED_BIN" "$TARGET_BIN" || fail "не удалось установить движок $TARGET_BIN"
STAGED_BIN=""

echo "install-betterleaks: готово — установлен Betterleaks $BETTERLEAKS_VERSION."
echo "  Программа:  $TARGET_BIN"
echo "  Лицензия:   $TARGET_LICENSE"
if [[ -f "$BACKUP_BIN" ]]; then
  echo "  Резервная копия прежнего файла: $BACKUP_BIN"
fi

if command -v betterleaks >/dev/null 2>&1; then
  IN_PATH_BIN=$(command -v betterleaks)
  IN_PATH_DIR=$(cd "$(dirname "$IN_PATH_BIN")" && pwd -P)
  if [[ "$IN_PATH_DIR/betterleaks" != "$TARGET_BIN" ]]; then
    echo "install-betterleaks: внимание — команда betterleaks в PATH сейчас находится в другом месте: $IN_PATH_BIN"
    echo "  Хук pre-commit сначала ищет betterleaks в PATH. Если нужно использовать именно $TARGET_BIN,"
    echo "  добавьте \"$INSTALL_DIR\" в начало PATH или задайте переменную окружения BETTERLEAKS_BIN=\"$TARGET_BIN\"."
  fi
fi

exit 0
