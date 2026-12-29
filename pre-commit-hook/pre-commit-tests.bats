#!/usr/bin/env bats

# ============================================================
#        Git Pre-Commit Hook (Betterleaks) — Tests
# ------------------------------------------------------------
#
# Проверяет хук pre-commit и наш конфиг правил betterleaks.toml.
#
# Как запускать:
#   bats pre-commit-hook/pre-commit-tests.bats   (из корня stingit)
#   bats pre-commit-tests.bats                   (из папки pre-commit-hook)
#
# Если движок Betterleaks лежит не в ~/.local/bin/betterleaks и не в PATH,
# укажите путь явно: BETTERLEAKS_BIN=/путь/к/betterleaks bats ...
# Если движок не найден — тесты хука на реальном сканировании пропускаются
# с пояснением (skip), а тесты логики хука на заглушках выполняются всегда.
#
# Что проверяется:
#  1. Staged-семантика: проверяется только индекс Git, а не рабочая копия;
#     первый коммит без HEAD, удаление/переименование файлов, --no-verify.
#  2. Безопасность: значение секрета не печатается (REDACTED), при любых сбоях
#     сканера или конфига коммит блокируется (fail-closed), ошибка сканера
#     никогда не маскируется под «найден секрет».
#  3. Окружение и тексты ошибок: не git-каталог, .git, bare-репозиторий,
#     отсутствие движка/конфига, неверные пути в BETTERLEAKS_BIN и
#     BETTERLEAKS_CONFIG, битый TOML, слишком старая версия движка (minVersion).
#  4. Приоритеты поиска: движок BETTERLEAKS_BIN > PATH > ~/.local/bin;
#     конфиг BETTERLEAKS_CONFIG > <корень>/.betterleaks.toml > рядом с хуком.
#  5. Пять наших правил и граничные значения длины (проверяются только они,
#     встроенные правила Betterleaks тестируют авторы движка).
#  6. Сборка конфига: config check, 510 правил (5 наших включены, выключен
#     только generic-password, generic-credential-uri включён), minVersion
#     и права исполняемости.
#  7. Дополнительная проверка файлов, невидимых в текстовом diff: UTF-16 (с BOM
#     и без), NUL-байты, архивы и lock-файлы проверяются прямо из индекса Git.
#
# Изоляция: каждый тест работает в своей временной папке со своим HOME и
# git-репозиторием. Реальный $HOME и файлы проекта не изменяются, после каждого
# теста временная папка полностью удаляется.
# ============================================================


setup_file() {
  # Находим реальный движок ДО того, как setup подменит HOME и PATH на песочницу.
  if [ -n "${BETTERLEAKS_BIN:-}" ] && [ -x "${BETTERLEAKS_BIN:-}" ]; then
    REAL_BETTERLEAKS_BIN="$BETTERLEAKS_BIN"
  elif command -v betterleaks >/dev/null 2>&1; then
    REAL_BETTERLEAKS_BIN=$(command -v betterleaks)
  elif [ -n "${HOME:-}" ] && [ -x "$HOME/.local/bin/betterleaks" ]; then
    REAL_BETTERLEAKS_BIN="$HOME/.local/bin/betterleaks"
  else
    REAL_BETTERLEAKS_BIN=""
  fi
  export REAL_BETTERLEAKS_BIN
}

setup() {
  ORIGINAL_PATH="$PATH"
  TEST_TMP=$(mktemp -d)

  export HOME="$TEST_TMP/home"
  export XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME/.local/bin"

  # Не читаем ни системный /etc/gitconfig, ни глобальные настройки пользователя.
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_TERMINAL_PROMPT=0
  git config --global init.defaultBranch main
  git config --global user.name "Stingit Tests"
  git config --global user.email "tests@example.com"
  git config --global commit.gpgsign false

  HOOK_SOURCE="$BATS_TEST_DIRNAME/pre-commit"
  CONFIG_SOURCE="$BATS_TEST_DIRNAME/betterleaks.toml"

  REPO_DIR="$TEST_TMP/repo"
  mkdir -p "$REPO_DIR"
  cd "$REPO_DIR"
  git init -q

  # По умолчанию хук и конфиг уже установлены «рядом с хуком» в .git/hooks.
  cp "$HOOK_SOURCE" "$REPO_DIR/.git/hooks/pre-commit"
  chmod +x "$REPO_DIR/.git/hooks/pre-commit"
  cp "$CONFIG_SOURCE" "$REPO_DIR/.git/hooks/betterleaks.toml"

  if [ -n "$REAL_BETTERLEAKS_BIN" ]; then
    export BETTERLEAKS_BIN="$REAL_BETTERLEAKS_BIN"
  else
    unset BETTERLEAKS_BIN
  fi
  unset BETTERLEAKS_CONFIG
}

teardown() {
  cd /
  if [ -n "${TEST_TMP:-}" ] && [ -d "$TEST_TMP" ]; then
    rm -rf -- "$TEST_TMP"
  fi
}


# ---------- Вспомогательные функции ----------

require_engine() {
  if [ -z "${REAL_BETTERLEAKS_BIN:-}" ]; then
    skip "Betterleaks не найден: установите в ~/.local/bin/betterleaks или задайте BETTERLEAKS_BIN"
  fi
}

# Пишет строку в файл (путь относительно корня репозитория) и делает git add.
stage_text() {
  local rel_path="$1"
  local content="$2"
  ( cd "$REPO_DIR" && printf '%s\n' "$content" > "$rel_path" && git add -- "$rel_path" )
}

# Базовый коммит, чтобы HEAD существовал.
make_base_commit() {
  stage_text "base.properties" "app.name=demo"
  git -C "$REPO_DIR" commit -qm "chore: базовый коммит"
}

run_hook() {
  run "$REPO_DIR/.git/hooks/pre-commit"
}

# Проверяет блокировку по секрету: код 1, нужный текст и отсутствие самого секрета в выводе.
assert_secret_blocked() {
  local secret_value="${1:-}"
  [ "$status" -eq 1 ] || { echo "Ожидался код 1, получен $status. Вывод: $output" >&2; return 1; }
  [[ "$output" == *"найден секрет!"* ]] || { echo "Нет текста «найден секрет!». Вывод: $output" >&2; return 1; }
  if [ -n "$secret_value" ]; then
    [[ "$output" != *"$secret_value"* ]] || { echo "СЕКРЕТ НЕ ЗАМАСКИРОВАН в выводе хука!" >&2; return 1; }
  fi
}

# Проверяет блокировку из-за сбоя сканера: код 1 и текст про ошибку сканера, а НЕ про секрет.
assert_scanner_error() {
  [ "$status" -eq 1 ] || { echo "Ожидался код 1, получен $status. Вывод: $output" >&2; return 1; }
  [[ "$output" == *"ошибка работы сканера Betterleaks"* ]] || { echo "Нет сообщения об ошибке сканера. Вывод: $output" >&2; return 1; }
  [[ "$output" != *"найден секрет!"* ]] || { echo "Ошибка сканера ошибочно выдана за находку секрета!" >&2; return 1; }
}

# Создаёт исполняемую заглушку движка: дочитывает stdin, печатает метку в stderr и выходит с нужным кодом.
make_stub_engine() {
  local dest="$1"
  local exit_code="$2"
  local marker="$3"
  mkdir -p "$(dirname -- "$dest")"
  cat > "$dest" <<EOF
#!/usr/bin/env bash
cat >/dev/null
echo "$marker" >&2
exit $exit_code
EOF
  chmod +x "$dest"
}

# Минимальный PATH (без betterleaks), в котором есть только команды, нужные самому bash-скрипту хука.
make_minimal_bin_dir() {
  local dir="$TEST_TMP/minimal_bin"
  mkdir -p "$dir"
  local tool tool_path
  for tool in git dirname cat env bash; do
    tool_path=$(PATH="$ORIGINAL_PATH" command -v "$tool")
    ln -s "$tool_path" "$dir/$tool"
  done
  printf '%s' "$dir"
}

# Проверяет ОДНО наше правило через боевой движок с нашим конфигом (--isolate-rule отключает остальные правила).
# should_find = "yes" -> ждём код 10 и id правила в выводе; should_find = "no" -> ждём код 0.
check_rule() {
  local rule_id="$1"
  local should_find="$2"
  local input="$3"
  require_engine

  local rc=0
  local out=""
  out=$(printf '%s\n' "$input" | "$REAL_BETTERLEAKS_BIN" stdin \
    --redact --no-color --no-banner --log-level error \
    --exit-code 10 --isolate-rule "$rule_id" -c "$CONFIG_SOURCE" 2>&1) || rc=$?

  if [ "$should_find" = "yes" ]; then
    if [ "$rc" -ne 10 ] || [[ "$out" != *"$rule_id"* ]]; then
      echo "FAIL: ожидали находку $rule_id (код 10), получили код $rc. Строка: $input" >&2
      echo "Вывод движка: $out" >&2
      return 1
    fi
    # Значение секрета тоже должно быть скрыто флагом --redact.
    if [[ "$out" == *"REDACTED"* ]]; then
      return 0
    fi
    echo "FAIL: движок не вывел REDACTED для $input" >&2
    return 1
  else
    if [ "$rc" -ne 0 ]; then
      echo "FAIL: ложное срабатывание $rule_id (код $rc). Строка: $input" >&2
      echo "Вывод движка: $out" >&2
      return 1
    fi
  fi
}

# Создаёт маленький самостоятельный конфиг с одним правилом-маркером (для проверки приоритетов конфигов).
make_marker_config() {
  local dest="$1"
  local rule_id="$2"
  local marker_word="$3"
  cat > "$dest" <<EOF
[[rules]]
id = "$rule_id"
description = "Marker rule for priority tests"
regex = '''$marker_word[0-9]{6}'''
EOF
}


# ============================================================
# Блок 1. Staged-семантика: что проверяется, а что нет
# ============================================================

@test "Чистый staged-файл проходит проверку (и через git commit)" {
  require_engine
  stage_text "application.properties" "spring.application.name=textik"
  run_hook
  [ "$status" -eq 0 ]

  run git -C "$REPO_DIR" commit -m "feat: clean commit"
  [ "$status" -eq 0 ]
}

@test "Коммит с пустым индексом (нет staged-изменений) проходит проверку" {
  require_engine
  make_base_commit
  run_hook
  [ "$status" -eq 0 ]
}

@test "Секрет нашего правила в staged блокируется реальным git commit с кодом 1 и без утечки значения" {
  require_engine
  local secret="P@ssw0rdSecure2026"
  stage_text "application.properties" "spring.datasource.password=$secret"

  run git -C "$REPO_DIR" commit -m "feat: add config"
  assert_secret_blocked "$secret"
}

@test "Контроль встроенного правила (useDefault=true): ключ Stripe в staged ловится и маскируется" {
  require_engine
  local secret="sk_live_4eC39HqLyjWDarjtT1zdp7dc"
  stage_text "billing.env" "STRIPE_KEY=$secret"
  run_hook
  assert_secret_blocked "$secret"
  [[ "$output" == *"stripe-access-token"* ]]
}

@test "Секрет только в рабочей копии (не добавленный через git add) коммит не блокирует" {
  require_engine
  make_base_commit
  stage_text "settings.properties" "app.mode=dev"
  # Дописываем секрет уже после git add — в индексе его нет:
  printf 'password = R9vT2xW7pQ5mZ\n' >> "$REPO_DIR/settings.properties"

  run_hook
  [ "$status" -eq 0 ]
}

@test "Секрет в untracked-файле (не добавленном в Git) коммит не блокирует" {
  require_engine
  make_base_commit
  stage_text "clean.txt" "hello"
  printf 'password = R9vT2xW7pQ5mZ\n' > "$REPO_DIR/untracked.properties"

  run_hook
  [ "$status" -eq 0 ]
}

@test "Секрет попал в git add, но стёрт из рабочего файла — всё равно блокируется" {
  require_engine
  local secret="R9vT2xW7pQ5mZ"
  stage_text "staged.properties" "password=$secret"
  printf 'password=changeme\n' > "$REPO_DIR/staged.properties"

  run_hook
  assert_secret_blocked "$secret"
}

@test "Удаление из Git файла, в котором уже был секрет (git rm), не блокируется" {
  require_engine
  stage_text "old_secret.properties" "password=R9vT2xW7pQ5mZ"
  git -C "$REPO_DIR" commit -qm "base with secret" --no-verify
  git -C "$REPO_DIR" rm -q old_secret.properties

  run_hook
  [ "$status" -eq 0 ]
}

@test "Переименование уже закоммиченного файла с секретом (git mv) не блокируется" {
  require_engine
  stage_text "old_name.properties" "password=R9vT2xW7pQ5mZ"
  git -C "$REPO_DIR" commit -qm "base with secret" --no-verify
  git -C "$REPO_DIR" mv old_name.properties new_name.properties

  run_hook
  [ "$status" -eq 0 ]
}

@test "Первый коммит в новом репозитории (HEAD ещё не существует): чистый файл проходит" {
  require_engine
  [ ! -f "$REPO_DIR/.git/HEAD.lock" ]
  run git -C "$REPO_DIR" rev-parse --verify HEAD
  [ "$status" -ne 0 ]

  stage_text "first.txt" "clean content"
  run_hook
  [ "$status" -eq 0 ]
}

@test "Первый коммит в новом репозитории (HEAD ещё не существует): секрет блокируется" {
  require_engine
  local secret="FirstCommitSecret99"
  stage_text "first.properties" "password=$secret"
  run_hook
  assert_secret_blocked "$secret"
}

@test "Разовый пропуск через git commit --no-verify работает" {
  require_engine
  stage_text "leak.properties" "password=R9vT2xW7pQ5mZ"
  run git -C "$REPO_DIR" commit --no-verify -m "false positive override"
  [ "$status" -eq 0 ]
}

@test "Запуск git commit из вложенной подпапки проекта: конфиг рядом с хуком находится, секрет блокируется" {
  require_engine
  make_base_commit
  mkdir -p "$REPO_DIR/src/main/java"
  stage_text "app.properties" "password=NestedDirSecret77"
  cd "$REPO_DIR/src/main/java"

  run_hook
  assert_secret_blocked "NestedDirSecret77"
}

@test "Имена файлов с пробелами и кириллицей проверяются корректно" {
  require_engine
  local secret="CyrillicFileSecret55"
  stage_text "мой файл настроек.properties" "password=$secret"
  run_hook
  assert_secret_blocked "$secret"
}

@test "Нетекстовый для Git файл без секретов в staged проходит и не вызывает ошибки сканера" {
  require_engine
  printf '\000\001\002\177\200\377%.0s' {1..64} > "$REPO_DIR/image.bin"
  git -C "$REPO_DIR" add image.bin

  run_hook
  [ "$status" -eq 0 ]
}

@test "Файл с окончаниями строк CRLF проверяется корректно (чистый проходит, секрет ловится)" {
  require_engine
  printf 'name=demo\r\nport=8080\r\n' > "$REPO_DIR/crlf.properties"
  git -C "$REPO_DIR" add crlf.properties
  run_hook
  [ "$status" -eq 0 ]

  printf 'name=demo\r\npassword=CrlfSecretPass88\r\n' > "$REPO_DIR/crlf.properties"
  git -C "$REPO_DIR" add crlf.properties
  run_hook
  assert_secret_blocked "CrlfSecretPass88"
}


# ============================================================
# Блок 2. Коды возврата сканера и защита от сбоев (fail-closed)
# ============================================================

@test "Сканер вернул 0 (нет секретов) — хук пропускает коммит" {
  make_stub_engine "$TEST_TMP/stub/betterleaks" 0 "STUB_ZERO"
  export BETTERLEAKS_BIN="$TEST_TMP/stub/betterleaks"
  stage_text "a.txt" "hello"
  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"STUB_ZERO"* ]]
}

@test "Сканер вернул 10 (--exit-code) — хук выводит памятку про секрет и завершается кодом 1" {
  make_stub_engine "$TEST_TMP/stub/betterleaks" 10 "STUB_FOUND"
  export BETTERLEAKS_BIN="$TEST_TMP/stub/betterleaks"
  stage_text "a.txt" "hello"
  run_hook
  assert_secret_blocked
  [[ "$output" == *"--no-verify"* ]]
  [[ "$output" == *"git add"* ]]
}

@test "Сканер вернул 1 (обычная ошибка) — хук выводит ошибку сканера, а не сообщение о секрете" {
  make_stub_engine "$TEST_TMP/stub/betterleaks" 1 "STUB_ERR_1"
  export BETTERLEAKS_BIN="$TEST_TMP/stub/betterleaks"
  stage_text "a.txt" "hello"
  run_hook
  assert_scanner_error
  [[ "$output" == *"(код 1)"* ]]
  [[ "$output" == *"config check"* ]]
}

@test "Сканер вернул нестандартный код 42 — хук блокирует коммит и печатает этот код" {
  make_stub_engine "$TEST_TMP/stub/betterleaks" 42 "STUB_ERR_42"
  export BETTERLEAKS_BIN="$TEST_TMP/stub/betterleaks"
  stage_text "a.txt" "hello"
  run_hook
  assert_scanner_error
  [[ "$output" == *"(код 42)"* ]]
}

@test "Сканер вернул 127 — хук блокирует коммит (fail-closed)" {
  make_stub_engine "$TEST_TMP/stub/betterleaks" 127 "STUB_ERR_127"
  export BETTERLEAKS_BIN="$TEST_TMP/stub/betterleaks"
  run_hook
  assert_scanner_error
  [[ "$output" == *"(код 127)"* ]]
}

@test "Ошибка сканера не теряется в конвейере с git diff (pipefail работает)" {
  # Если бы pipefail не работал, код конвейера был бы 0 от успешного git diff — тест бы упал.
  make_stub_engine "$TEST_TMP/stub/betterleaks" 42 "PIPEFAIL_CHECK"
  export BETTERLEAKS_BIN="$TEST_TMP/stub/betterleaks"
  stage_text "clean.txt" "completely clean content"
  run_hook
  assert_scanner_error
  [[ "$output" == *"(код 42)"* ]]
}


# ============================================================
# Блок 3. Ошибки окружения и тексты подсказок
# ============================================================

@test "Запуск в каталоге вне git-репозитория: блок с понятным сообщением" {
  mkdir -p "$TEST_TMP/not_a_repo"
  cp "$HOOK_SOURCE" "$TEST_TMP/not_a_repo/pre-commit"
  cd "$TEST_TMP/not_a_repo"
  run "./pre-commit"
  [ "$status" -eq 1 ]
  [[ "$output" == *"каталог не является git-репозиторием"* ]]
}

@test "Запуск внутри служебной папки .git: блок с сообщением о не-git каталоге" {
  make_base_commit
  cd "$REPO_DIR/.git"
  run "./hooks/pre-commit"
  [ "$status" -eq 1 ]
  [[ "$output" == *"каталог не является git-репозиторием"* ]]
}

@test "Запуск в bare-репозитории: блок с сообщением о не-git каталоге" {
  local bare_dir="$TEST_TMP/bare.git"
  git init -q --bare "$bare_dir"
  cd "$bare_dir"
  run bash "$HOOK_SOURCE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"каталог не является git-репозиторием"* ]]
}

@test "Движок не найден нигде (ни в BETTERLEAKS_BIN, ни в PATH, ни в ~/.local/bin) — подробная инструкция" {
  local min_bin
  min_bin=$(make_minimal_bin_dir)
  run env -u BETTERLEAKS_BIN PATH="$min_bin" "$REPO_DIR/.git/hooks/pre-commit"
  [ "$status" -eq 1 ]
  [[ "$output" == *"не найден движок сканирования секретов Betterleaks"* ]]
  [[ "$output" == *'$BETTERLEAKS_BIN'* ]]
  [[ "$output" == *"install.sh"* ]]
}

@test "BETTERLEAKS_BIN задан, но файл не существует: блок, без молчаливой подмены движком из PATH" {
  local path_bin="$TEST_TMP/path_bin"
  make_stub_engine "$path_bin/betterleaks" 0 "SHOULD_NOT_BE_CALLED"
  export PATH="$path_bin:$ORIGINAL_PATH"
  export BETTERLEAKS_BIN="$TEST_TMP/does_not_exist"

  run_hook
  [ "$status" -eq 1 ]
  [[ "$output" == *"не найден движок сканирования секретов Betterleaks"* ]]
  [[ "$output" != *"SHOULD_NOT_BE_CALLED"* ]]
}

@test "BETTERLEAKS_BIN указывает на файл без права исполнения: блок" {
  local non_exec="$TEST_TMP/not_exec"
  echo "not executable" > "$non_exec"
  chmod 644 "$non_exec"
  export BETTERLEAKS_BIN="$non_exec"

  run_hook
  [ "$status" -eq 1 ]
  [[ "$output" == *"не найден движок сканирования секретов Betterleaks"* ]]
}

@test "Конфиг не найден ни в одном из трёх мест: подробная инструкция и код 1" {
  rm -f "$REPO_DIR/.git/hooks/betterleaks.toml"
  run_hook
  [ "$status" -eq 1 ]
  [[ "$output" == *"не найден конфиг правил поиска секретов"* ]]
  [[ "$output" == *'$BETTERLEAKS_CONFIG'* ]]
  [[ "$output" == *".betterleaks.toml"* ]]
  [[ "$output" == *"install.sh"* ]]
}

@test "BETTERLEAKS_CONFIG задан, но файл не существует: блок, без молчаливого отката на конфиг рядом с хуком" {
  # Конфиг рядом с хуком лежит (создан в setup), но явный BETTERLEAKS_CONFIG приоритетнее и он сломан:
  export BETTERLEAKS_CONFIG="$TEST_TMP/missing_config.toml"
  run_hook
  [ "$status" -eq 1 ]
  [[ "$output" == *"не найден конфиг правил поиска секретов"* ]]
}

@test "Синтаксически сломанный TOML-конфиг: сообщение об ошибке сканера и команда config check" {
  require_engine
  printf '[[rules]\nbroken toml ===\n' > "$TEST_TMP/broken.toml"
  export BETTERLEAKS_CONFIG="$TEST_TMP/broken.toml"
  stage_text "clean.txt" "hello"
  run_hook
  assert_scanner_error
  [[ "$output" == *"config check"* ]]
  [[ "$output" == *"$TEST_TMP/broken.toml"* ]]
}

@test "Слишком старая версия движка (minVersion выше текущей): блок с подсказкой --upgrade-engine" {
  require_engine
  sed 's/^minVersion = "2.0.3"/minVersion = "99.0.0"/' "$CONFIG_SOURCE" > "$TEST_TMP/newer_req.toml"
  export BETTERLEAKS_CONFIG="$TEST_TMP/newer_req.toml"
  stage_text "clean.txt" "hello"
  run_hook
  assert_scanner_error
  [[ "$output" == *"--upgrade-engine"* ]]
  [[ "$output" == *"requires Betterleaks"* ]]
}


# ============================================================
# Блок 4. Приоритеты поиска движка и конфига правил
# ============================================================

@test "Движок: BETTERLEAKS_BIN имеет приоритет над PATH" {
  make_stub_engine "$TEST_TMP/custom/betterleaks" 0 "ENGINE_FROM_ENV"
  make_stub_engine "$TEST_TMP/path_bin/betterleaks" 0 "ENGINE_FROM_PATH"
  export BETTERLEAKS_BIN="$TEST_TMP/custom/betterleaks"
  export PATH="$TEST_TMP/path_bin:$ORIGINAL_PATH"

  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"ENGINE_FROM_ENV"* ]]
  [[ "$output" != *"ENGINE_FROM_PATH"* ]]
}

@test "Движок: PATH имеет приоритет над ~/.local/bin, если BETTERLEAKS_BIN не задан" {
  make_stub_engine "$TEST_TMP/path_bin/betterleaks" 0 "ENGINE_FROM_PATH"
  make_stub_engine "$HOME/.local/bin/betterleaks" 0 "ENGINE_FROM_LOCAL_BIN"
  unset BETTERLEAKS_BIN
  export PATH="$TEST_TMP/path_bin:$ORIGINAL_PATH"

  run_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"ENGINE_FROM_PATH"* ]]
  [[ "$output" != *"ENGINE_FROM_LOCAL_BIN"* ]]
}

@test "Движок: если нет ни BETTERLEAKS_BIN, ни записи в PATH, используется ~/.local/bin/betterleaks" {
  local min_bin
  min_bin=$(make_minimal_bin_dir)
  make_stub_engine "$HOME/.local/bin/betterleaks" 0 "ENGINE_FROM_HOME_LOCAL"
  unset BETTERLEAKS_BIN

  run env PATH="$min_bin" "$REPO_DIR/.git/hooks/pre-commit"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ENGINE_FROM_HOME_LOCAL"* ]]
}

@test "Конфиг: BETTERLEAKS_CONFIG важнее и корневого .betterleaks.toml, и конфига рядом с хуком" {
  require_engine
  make_marker_config "$TEST_TMP/env_cfg.toml" "rule-from-env-cfg" "ENVCUSTOM"
  make_marker_config "$REPO_DIR/.betterleaks.toml" "rule-from-root-cfg" "ROOTCUSTOM"
  make_marker_config "$REPO_DIR/.git/hooks/betterleaks.toml" "rule-from-hook-cfg" "HOOKCUSTOM"
  export BETTERLEAKS_CONFIG="$TEST_TMP/env_cfg.toml"
  stage_text "data.txt" "ENVCUSTOM123456 ROOTCUSTOM123456 HOOKCUSTOM123456"

  run_hook
  assert_secret_blocked
  [[ "$output" == *"rule-from-env-cfg"* ]]
  [[ "$output" != *"rule-from-root-cfg"* ]]
  [[ "$output" != *"rule-from-hook-cfg"* ]]
}

@test "Конфиг: .betterleaks.toml в корне проекта важнее конфига рядом с хуком" {
  require_engine
  make_marker_config "$REPO_DIR/.betterleaks.toml" "rule-from-root-cfg" "ROOTCUSTOM"
  make_marker_config "$REPO_DIR/.git/hooks/betterleaks.toml" "rule-from-hook-cfg" "HOOKCUSTOM"
  unset BETTERLEAKS_CONFIG
  stage_text "data.txt" "HOOKCUSTOM123456 ROOTCUSTOM123456"

  run_hook
  assert_secret_blocked
  [[ "$output" == *"rule-from-root-cfg"* ]]
  [[ "$output" != *"rule-from-hook-cfg"* ]]
}

@test "Конфиг: корневой .betterleaks.toml находится даже при запуске коммита из подпапки" {
  require_engine
  make_base_commit
  make_marker_config "$REPO_DIR/.betterleaks.toml" "rule-from-root-cfg" "ROOTCUSTOM"
  make_marker_config "$REPO_DIR/.git/hooks/betterleaks.toml" "rule-from-hook-cfg" "HOOKCUSTOM"
  unset BETTERLEAKS_CONFIG
  mkdir -p "$REPO_DIR/deep/inner"
  stage_text "deep/inner/data.txt" "ROOTCUSTOM123456"
  cd "$REPO_DIR/deep/inner"

  run_hook
  assert_secret_blocked
  [[ "$output" == *"rule-from-root-cfg"* ]]
}

@test "Конфиг: если нет BETTERLEAKS_CONFIG и корневого .betterleaks.toml, берётся betterleaks.toml рядом с хуком" {
  require_engine
  unset BETTERLEAKS_CONFIG
  stage_text "local.properties" "password=HookDirConfigPass42"
  run_hook
  assert_secret_blocked "HookDirConfigPass42"
  [[ "$output" == *"custom-password-assignment"* ]]
}


# ============================================================
# Блок 5. Наши 5 правил: позитивы, негативы и границы
# ============================================================

@test "Правило custom-password-assignment: ловит password, passwd, pwd в кавычках и без" {
  local r="custom-password-assignment"
  check_rule "$r" yes 'spring.datasource.password=P@ssw0rdSecure2026'
  check_rule "$r" yes 'password: "MyDbSecret2026!"'
  check_rule "$r" yes "passwd = 'AnotherStrongPass77'"
  check_rule "$r" yes 'pwd: UnquotedPass99'
  check_rule "$r" yes 'PASSWORD = "UpperCasePass55"'
  check_rule "$r" yes 'db.password = "pass with spaces 42"'
}

@test "Правило custom-password-assignment: граница длины — 4 символа не ловит, 5 ловит" {
  local r="custom-password-assignment"
  check_rule "$r" no  'password = Abc1'
  check_rule "$r" yes 'password = Abcd1'
}

@test "Правило custom-password-assignment: psw, _pw, -pw, =>, :=, обратные кавычки и комментарий после пароля" {
  local r="custom-password-assignment"
  check_rule "$r" yes 'psw = "PswSecretValue77"'
  check_rule "$r" yes 'db_pw = "DbPwSecretValue88"'
  check_rule "$r" yes 'db-pw = "DashPwSecret99"'
  check_rule "$r" yes "'password' => 'PhpStylePass99'"
  check_rule "$r" yes 'password := "GoStylePassw0rd77"'
  check_rule "$r" yes 'export DB_PASSWORD=`ShellBacktickPass88`'
  check_rule "$r" yes 'password = "RealPassWithComment99" # старый пароль'
  check_rule "$r" yes 'password: "YamlSqlCommentPass77" -- старый пароль'
  check_rule "$r" yes '# password = "CommentedRealPass99"'
}

@test "Правило custom-password-assignment: не ловит переменные, вызовы функций, null и значения-имена переменных" {
  local r="custom-password-assignment"
  check_rule "$r" no 'password = null'
  check_rule "$r" no 'password = true'
  check_rule "$r" no 'password = DB_PASSWORD'
  check_rule "$r" no 'password = process.env.DB_PASSWORD'
  check_rule "$r" no 'password = settings.dbPassword'
  check_rule "$r" no 'password = os.getenv("DB_PASS")'
  check_rule "$r" no 'password = config.get("password")'
  check_rule "$r" no 'password = $this->password'
  check_rule "$r" no "password = \$config['db_password']"
  check_rule "$r" no 'password = {{ vault_password }}'
  check_rule "$r" no 'password = $t("auth.password")'
  check_rule "$r" no 'password = "PASSWORD"'
}

@test "Правило custom-password-assignment: пропускает безопасные плейсхолдеры и учебные значения" {
  local r="custom-password-assignment"
  check_rule "$r" no  'password: ${DB_PASSWORD}'
  check_rule "$r" no  'password: $DB_PASSWORD'
  check_rule "$r" no  'password = "<your_password_here>"'
  check_rule "$r" no  'password = "changeme"'
  check_rule "$r" no  'password = "password123"'
  check_rule "$r" no  'password = "admin"'
  check_rule "$r" no  'password = "123456"'
  check_rule "$r" no  'password = "testPassword123"'
  check_rule "$r" no  'password = "super-secret-key"'
  check_rule "$r" no  'password = "your-db-password"'
  check_rule "$r" no  'password = "my-placeholder-value"'
  check_rule "$r" no  'password = "replace-me"'
}

@test "Правило custom-xml-property-password: ловит пароль в двойных и одинарных кавычках с любыми соседними атрибутами" {
  local r="custom-xml-property-password"
  check_rule "$r" yes '<property name="jdbc.password" value="ProdXmlPass2026"/>'
  check_rule "$r" yes "<property name='dbPassword' value='SingleQuotePass99' />"
  check_rule "$r" yes '<property lazy="true" name="spring.password" scope="singleton" value="ComplexXmlVal77"/>'
}

@test "Правило custom-xml-property-password: порядок атрибутов не важен (name до value и value до name)" {
  local r="custom-xml-property-password"
  check_rule "$r" yes '<property name="jdbc.password" value="NameFirstPass11"/>'
  check_rule "$r" yes '<property value="ValueFirstPass22" name="jdbc.password"/>'
  check_rule "$r" yes "<property value='SingleQuoteValue33' name='myPassword'/>"
}

@test "Правило custom-xml-property-password: пропускает плейсхолдеры и не путает другие атрибуты с value" {
  local r="custom-xml-property-password"
  check_rule "$r" no  '<property name="jdbc.password" value="${DB_PASSWORD}"/>'
  check_rule "$r" no  '<property name="jdbc.password" value="changeme"/>'
  check_rule "$r" no  '<property myvalue="RealLookingValue123" name="jdbc.password"/>'
}

@test "Правило custom-telegram-token: ловит токен в свойстве и внутри URL api.telegram.org" {
  local r="custom-telegram-token"
  check_rule "$r" yes 'telegram.bot.token=7123456789:A1qdXWPJx-d8ut8pdqsxRpvED5hJRaOvRTY'
  check_rule "$r" yes 'url = "https://api.telegram.org/bot1098765432:AZPNvS_I4k9GvvK9JkmW378D-Cn511CFUBW/sendMessage"'
}

@test "Правило custom-telegram-token: граница длины — после A ровно 34 символа (33 и 35 не ловятся)" {
  local r="custom-telegram-token"
  local t33 t34 t35
  printf -v t33 'a%.0s' {1..33}
  printf -v t34 'a%.0s' {1..34}
  printf -v t35 'a%.0s' {1..35}

  check_rule "$r" no  "bot_token = \"7123456789:A${t33}\""
  check_rule "$r" yes "bot_token = \"7123456789:A${t34}\""
  check_rule "$r" no  "bot_token = \"7123456789:A${t35}\""
}

@test "Правило custom-telegram-token: короткие бот-строки и обычные числа не ловит" {
  local r="custom-telegram-token"
  check_rule "$r" no  'bot_id = "123:short"'
  check_rule "$r" no  'bot_chat = "123456789"'
}

@test "Правило custom-telegram-token: ловит одиночный токен без слова bot и префикс bot вплотную к цифрам" {
  local r="custom-telegram-token"
  check_rule "$r" yes '"7123456789:A1qdXWPJx-d8ut8pdqsxRpvED5hJRaOvRTY"'
  check_rule "$r" yes 'bot1098765432:AZPNvS_I4k9GvvK9JkmW378D-Cn511CFUBW'
}

@test "Правило custom-telegram-token: не ловит слова с цифрами внутри и 17-значные числа" {
  local r="custom-telegram-token"
  local t34
  printf -v t34 'a%.0s' {1..34}
  check_rule "$r" no 'clm17791:AgencyIdentificationCodeContentType'
  check_rule "$r" no 'robot17791:AgencyIdentificationCodeContentType'
  check_rule "$r" no 'xbot17791:AgencyIdentificationCodeContentType'
  check_rule "$r" no "bot: 12345678901234567:A${t34}"
}

@test "Правило custom-url-embedded-password: jdbc и диалекты БД, которых не берёт встроенное правило" {
  local r="custom-url-embedded-password"
  check_rule "$r" yes 'spring.datasource.url=jdbc:postgresql://appuser:DbUrlPass2026@localhost:5432/mydb'
  check_rule "$r" yes 'url=mysql+pymysql://root:MySqlPassw0rd77@127.0.0.1:3306/app'
  check_rule "$r" yes 'url=mssql://sa:StrongPassw0rd@host:1433/db'
  check_rule "$r" yes 'url=clickhouse://default:ClickPassw0rd99@host:8123/db'
  check_rule "$r" yes 'url=oracle://scott:TigerPass99@dbhost:1521/orcl'
  check_rule "$r" no  'spring.datasource.url=jdbc:postgresql://appuser:password@localhost:5432/mydb'
  check_rule "$r" no  'url=mysql+pymysql://root:${DB_PASSWORD}@127.0.0.1:3306/app'
}

@test "Пароли в обычных URL (redis, mysql, amqp, mongodb, https) ловит полный конфиг с generic-credential-uri" {
  require_engine
  local line rc out
  for line in \
    'cache.url=redis://cache_admin:R3disUrlSecret99@redis.local:6379/0' \
    'db.url=mysql://root:MySqlPassw0rd77@127.0.0.1:3306/app' \
    'mq.url=amqp://guest:AmqpSecretPass88@rabbit.local:5672/' \
    'mongo.url=mongodb://admin:MongoPass99x@mongo.local:27017/db' \
    'https://alice:s3cr3tPass99@service.internal/api'; do
    rc=0
    out=$(printf '%s\n' "$line" | "$REAL_BETTERLEAKS_BIN" stdin \
      --redact --no-color --no-banner --log-level error \
      --exit-code 10 -c "$CONFIG_SOURCE" 2>&1) || rc=$?
    if [ "$rc" -ne 10 ]; then
      echo "FAIL: URL с паролем не пойман полным конфигом (код $rc): $line" >&2
      echo "$out" >&2
      return 1
    fi
    [[ "$out" == *"REDACTED"* ]] || { echo "FAIL: значение не замаскировано: $out" >&2; return 1; }
  done
}

@test "Правило custom-url-embedded-password: пропускает плейсхолдеры и стандартные учебные пароли" {
  local r="custom-url-embedded-password"
  check_rule "$r" no  'spring.datasource.url=jdbc:postgresql://appuser:${DB_PASSWORD}@localhost:5432/mydb'
  check_rule "$r" no  'spring.datasource.url=jdbc:postgresql://user:password@localhost:5432/db'
  check_rule "$r" no  'spring.datasource.url=jdbc:postgresql://user:changeme@localhost:5432/db'
  check_rule "$r" no  'redis://user:pass@localhost:6379/0'
}

@test "Правило custom-xml-password-tag: ловит пароль в теге <password> (регистр не важен) и границу 6 символов" {
  local r="custom-xml-password-tag"
  check_rule "$r" yes '<password>MyTagPass123</password>'
  check_rule "$r" yes '<password>S3cr3t!TagValue</password>'
  check_rule "$r" yes '<PASSWORD>UpperTagPass77</PASSWORD>'
  check_rule "$r" no  '<password>12345</password>'
  check_rule "$r" yes '<password>123456</password>'
}

@test "Правило custom-xml-password-tag: пропускает переменные окружения в плейсхолдерах" {
  local r="custom-xml-password-tag"
  check_rule "$r" no  '<password>${XML_PASSWORD}</password>'
}


# ============================================================
# Блок 6. Целостность конфига и файлов проекта
# ============================================================

@test "betterleaks config check проходит на нашем конфиге с кодом 0" {
  require_engine
  run "$REAL_BETTERLEAKS_BIN" config check -c "$CONFIG_SOURCE" --no-color
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK: 510 rules"* ]]
}

@test "В итоговом конфиге ровно 510 правил: все 5 наших включены, выключен только generic-password" {
  require_engine
  run "$REAL_BETTERLEAKS_BIN" config show -c "$CONFIG_SOURCE" --no-color
  [ "$status" -eq 0 ]

  local rules_count
  rules_count=$(printf '%s\n' "$output" | grep -c '^\[\[rules\]\]')
  [ "$rules_count" -eq 510 ]

  [[ "$output" == *"id = 'custom-password-assignment'"* ]]
  [[ "$output" == *"id = 'custom-xml-property-password'"* ]]
  [[ "$output" == *"id = 'custom-telegram-token'"* ]]
  [[ "$output" == *"id = 'custom-url-embedded-password'"* ]]
  [[ "$output" == *"id = 'custom-xml-password-tag'"* ]]

  [[ "$output" != *"id = 'generic-password'"* ]]
  [[ "$output" == *"id = 'generic-credential-uri'"* ]]
}

@test "minVersion, файл VERSION и права +x на месте, маркеров версии в файлах нет" {
  [ -x "$HOOK_SOURCE" ]
  ! grep -qF '# Managed by stingit' "$HOOK_SOURCE"
  ! grep -qF '# Stingit version:' "$HOOK_SOURCE"
  ! grep -qF '# Managed by stingit' "$CONFIG_SOURCE"
  ! grep -qF '# Stingit version:' "$CONFIG_SOURCE"
  [ "$(cat "$BATS_TEST_DIRNAME/VERSION")" = "1.0.0" ]
  grep -qF 'minVersion = "2.0.3"' "$CONFIG_SOURCE"
  # В самом конфиге не должно лежать встроенных тестов правил — тесты живут в bats.
  ! grep -qF '[[rules.tests]]' "$CONFIG_SOURCE"
}

# ============================================================
# Блок 7. Дополнительная проверка: UTF-16, NUL, архивы, lock-файлы
# ============================================================

# Записывает текст в файл в UTF-16 и добавляет его в индекс.
# Режим: LE-BOM (по умолчанию), BE-BOM, LE или BE (без BOM).
stage_utf16() {
  local rel_path="$1" content="$2" mode="${3:-LE-BOM}"
  (
    cd "$REPO_DIR"
    case "$mode" in
      LE-BOM) printf '\xff\xfe' > "$rel_path"; printf '%s' "$content" | iconv -f UTF-8 -t UTF-16LE >> "$rel_path" ;;
      BE-BOM) printf '\xfe\xff' > "$rel_path"; printf '%s' "$content" | iconv -f UTF-8 -t UTF-16BE >> "$rel_path" ;;
      LE)     printf '%s' "$content" | iconv -f UTF-8 -t UTF-16LE > "$rel_path" ;;
      BE)     printf '%s' "$content" | iconv -f UTF-8 -t UTF-16BE > "$rel_path" ;;
    esac
    git add -- "$rel_path"
  )
}

# Отдельная временная папка для файлов второго прохода, чтобы проверять её очистку.
isolate_hook_tmpdir() {
  export TMPDIR="$TEST_TMP/hook_tmp"
  mkdir -p "$TMPDIR"
}

assert_hook_tmpdir_empty() {
  [ -d "$TMPDIR" ] || { echo "TMPDIR для проверки не создан: $TMPDIR" >&2; return 1; }
  local left
  left=$(ls -A "$TMPDIR")
  [ -z "$left" ] || { echo "Временные файлы второго прохода не удалены: $left" >&2; return 1; }
}

@test "UTF-16LE и UTF-16BE с BOM: секрет в .env ловится и не печатается, временные папки удалены" {
  require_engine
  isolate_hook_tmpdir
  local secret="sk_live_4eC39HqLyjWDarjtT1zdp7dc"
  stage_utf16 ".env" "STRIPE_KEY=$secret" LE-BOM
  run_hook
  assert_secret_blocked "$secret"
  assert_hook_tmpdir_empty

  git -C "$REPO_DIR" reset -q .env
  stage_utf16 "prod.env" "STRIPE_KEY=$secret" BE-BOM
  run_hook
  assert_secret_blocked "$secret"
  assert_hook_tmpdir_empty
}

@test "UTF-16LE и UTF-16BE без BOM: секрет тоже ловится" {
  require_engine
  isolate_hook_tmpdir
  stage_utf16 "win.env" "password=NoBomLeSecret77" LE
  run_hook
  assert_secret_blocked "NoBomLeSecret77"
  assert_hook_tmpdir_empty

  git -C "$REPO_DIR" reset -q win.env
  stage_utf16 "winbe.env" "password=NoBomBeSecret88" BE
  run_hook
  assert_secret_blocked "NoBomBeSecret88"
  assert_hook_tmpdir_empty
}

@test "NUL-байт рядом со значением или внутри слова password не даёт спрятать секрет" {
  require_engine
  isolate_hook_tmpdir
  printf 'password=NulByteSecret77\0\n' > "$REPO_DIR/nul.env"
  git -C "$REPO_DIR" add nul.env
  run_hook
  assert_secret_blocked "NulByteSecret77"
  assert_hook_tmpdir_empty

  printf 'pass\0word=NulKeySecret88\n' > "$REPO_DIR/nul_key.env"
  git -C "$REPO_DIR" add nul_key.env
  run_hook
  assert_secret_blocked "NulKeySecret88"
  assert_hook_tmpdir_empty
}

@test "Секрет внутри .zip и .tar.gz ловится, чистые архивы и нетекстовые файлы проходят" {
  require_engine
  isolate_hook_tmpdir
  local secret="sk_live_4eC39HqLyjWDarjtT1zdp7dc"
  printf '%s' 'UEsDBBQAAAAAAAAAIVyl+yagLAAAACwAAAAKAAAAaW5uZXIvLmVudlNUUklQRV9LRVk9c2tfbGl2ZV80ZUMzOUhxTHlqV0Rhcmp0VDF6ZHA3ZGMKUEsBAhQDFAAAAAAAAAAhXKX7JqAsAAAALAAAAAoAAAAAAAAAAAAAAIABAAAAAGlubmVyLy5lbnZQSwUGAAAAAAEAAQA4AAAAVAAAAAAA' | base64 -d > "$REPO_DIR/pack.zip"
  git -C "$REPO_DIR" add pack.zip
  run_hook
  assert_secret_blocked "$secret"
  assert_hook_tmpdir_empty

  git -C "$REPO_DIR" reset -q pack.zip
  mkdir -p "$TEST_TMP/tarsrc"
  printf 'STRIPE_KEY=%s\n' "$secret" > "$TEST_TMP/tarsrc/prod.env"
  tar -czf "$REPO_DIR/pack.tar.gz" -C "$TEST_TMP/tarsrc" prod.env
  git -C "$REPO_DIR" add pack.tar.gz
  run_hook
  assert_secret_blocked "$secret"
  assert_hook_tmpdir_empty

  git -C "$REPO_DIR" reset -q pack.tar.gz
  printf 'hello\n' > "$TEST_TMP/tarsrc/readme.txt"
  tar -czf "$REPO_DIR/clean.tar.gz" -C "$TEST_TMP/tarsrc" readme.txt
  printf '\000\001\002\177\200\377%.0s' {1..64} > "$REPO_DIR/image.bin"
  git -C "$REPO_DIR" add clean.tar.gz image.bin
  run_hook
  [ "$status" -eq 0 ]
  assert_hook_tmpdir_empty
}

@test "UTF-16: секрет только в рабочей копии (не в индексе) коммит не блокирует" {
  require_engine
  isolate_hook_tmpdir
  stage_utf16 "wt.env" "A=1" LE-BOM
  printf '\xff\xfe' > "$REPO_DIR/wt.env"
  printf 'password=WorktreeOnlySecret99' | iconv -f UTF-8 -t UTF-16LE >> "$REPO_DIR/wt.env"
  run_hook
  [ "$status" -eq 0 ]
  assert_hook_tmpdir_empty
}

@test "Пометка binary в .gitattributes не скрывает секрет от хука" {
  require_engine
  isolate_hook_tmpdir
  stage_text ".gitattributes" "*.env binary"
  stage_text "marked.env" "password=GitAttrSecret99"
  run_hook
  assert_secret_blocked "GitAttrSecret99"
  assert_hook_tmpdir_empty
}

@test "Lock-файл package-lock.json с токеном блокируется, чистый проходит" {
  require_engine
  isolate_hook_tmpdir
  stage_text "package-lock.json" '{"name":"demo","packages":{"x":{"version":"1.0.0","_auth":"ghp_a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"}}}'
  run_hook
  assert_secret_blocked "ghp_a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
  [[ "$output" == *".stingit-scan"* ]]
  assert_hook_tmpdir_empty

  stage_text "package-lock.json" '{"name":"demo","packages":{"x":{"version":"1.0.0","resolved":"https://registry.npmjs.org/x/-/x-1.0.0.tgz","integrity":"sha512-AAAA"}}}'
  run_hook
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  assert_hook_tmpdir_empty
}

@test "Битая UTF-16 с BOM блокируется как ошибка сканера (fail-closed), временные файлы удалены" {
  require_engine
  isolate_hook_tmpdir
  printf '\xff\xfe\x41\x00\x00' > "$REPO_DIR/broken.env"
  git -C "$REPO_DIR" add broken.env
  run_hook
  assert_scanner_error
  assert_hook_tmpdir_empty
}

@test "Движок вызывается повторно только для бинарных/lock-файлов: для текста — один вызов" {
  local log_file="$TEST_TMP/calls.log"
  local stub="$TEST_TMP/stub-bl"
  cat > "$stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$1" >> "$log_file"
cat >/dev/null
exit 0
EOF
  chmod +x "$stub"
  export BETTERLEAKS_BIN="$stub"

  stage_text "a.txt" "hello"
  run_hook
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$log_file")" -eq 1 ]

  printf '\000\001\002\177\200\377%.0s' {1..64} > "$REPO_DIR/image.bin"
  git -C "$REPO_DIR" add image.bin
  run_hook
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$log_file")" -eq 3 ]
  [ "$(tail -n 2 "$log_file" | tr '\n' ' ')" = "stdin filesystem " ]
}

@test "Второй проход: код 10 от сканера — памятка о секрете, другой код — ошибка сканера без совета --no-verify" {
  local stub="$TEST_TMP/stub-bl"
  cat > "$stub" <<EOF
#!/usr/bin/env bash
cat >/dev/null
if [ "\$1" = "filesystem" ]; then
  exit "\${STUB_FS_RC:-10}"
fi
exit 0
EOF
  chmod +x "$stub"
  export BETTERLEAKS_BIN="$stub"

  printf '\000\001\002\177\200\377%.0s' {1..64} > "$REPO_DIR/image.bin"
  git -C "$REPO_DIR" add image.bin

  export STUB_FS_RC=10
  run_hook
  assert_secret_blocked
  [[ "$output" == *"--no-verify"* ]]

  export STUB_FS_RC=42
  run_hook
  assert_scanner_error
  [[ "$output" == *"(код 42)"* ]]
  [[ "$output" != *"--no-verify"* ]]
}
