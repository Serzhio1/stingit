#!/usr/bin/env bats

# ============================================================
#                   Git Commit Message Hook — Tests
# ------------------------------------------------------------
#
# Этот набор тестов проверяет git-hook "commit-msg" для валидации сообщений коммитов.
#
# Как запускать:
#   bats commit-msg-hook/commit-msg-tests.bats   из корня stingit
#   bats commit-msg-tests.bats                   из папки commit-msg-hook
#
# Основные требования к поведению хука, которые тестируются:
#  1. Сообщение начинается с одного из разрешенных типов из commit-msg.conf:
#       fix:, refactor:, test:, feat:, docs:, chore:, build:, ci:, style:, perf:, revert:
#  2. Обязательность задачи задается параметром TASK_CHECK_MODE в commit-msg.conf:
#       disabled — проверка задачи выключена, задача не обязательна;
#       optional — задача по желанию, но если она указана, то формат, префикс и номер проверяются, это значение по умолчанию;
#       required — задача обязательна, формат [OSG-123], [OSG-12], [OSG-00123] после одного пробела.
#  3. После типа и задачи, если она есть, через ровно один пробел идет описание изменений:
#       - количество слов в описании строго больше MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES, по умолчанию от 5 слов;
#       - количество символов в описании строго больше MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES, по умолчанию от 31 символа;
#       - максимальная длина всего сообщения коммита MAX_LEN_COMMIT_MESSAGE, по умолчанию 250.
#
# Хук берет все настройки только из commit-msg.conf рядом с собой.
# Тесты ничего не меняют в исходных файлах и не оставляют временных файлов в /tmp:
# все копии и временные сообщения создаются внутри $BATS_TEST_TMPDIR и удаляются в teardown().
#
# ============================================================

HOOK_SOURCE="$BATS_TEST_DIRNAME/commit-msg"
CONF_SOURCE="$BATS_TEST_DIRNAME/commit-msg.conf"
VERSION_FILE="$BATS_TEST_DIRNAME/VERSION"

ALL_TYPES="fix:|refactor:|test:|feat:|docs:|chore:|build:|ci:|style:|perf:|revert:"
EXAMPLE_GOOD_COMMIT_MESSAGE="Пример хорошего коммита «fix: [OSG-1194] написал метод 'calcDevSalary()', который увеличивает зарплату программистам вдвое»"

setup() {
  TEST_CASE_DIR="$BATS_TEST_TMPDIR/case"
  mkdir -p "$TEST_CASE_DIR"
  HOOK="$HOOK_SOURCE"
}

teardown() {
  if [[ -n "${TEST_CASE_DIR:-}" && -d "$TEST_CASE_DIR" ]]; then
    rm -rf "$TEST_CASE_DIR"
  fi
}

run_hook() {
  local msg="$1"
  local tmp="$BATS_TEST_TMPDIR/message.txt"
  printf '%s\n' "$msg" > "$tmp"
  run "$HOOK" "$tmp"
}

run_hook_raw() {
  local content="$1"
  local tmp="$BATS_TEST_TMPDIR/message_raw.txt"
  printf '%s' "$content" > "$tmp"
  run "$HOOK" "$tmp"
}

setup_hook_copy() {
  cp "$HOOK_SOURCE" "$TEST_CASE_DIR/commit-msg"
  chmod +x "$TEST_CASE_DIR/commit-msg"
  cp "$CONF_SOURCE" "$TEST_CASE_DIR/commit-msg.conf"
  HOOK="$TEST_CASE_DIR/commit-msg"
}

set_conf_param() {
  local param="$1"
  local new_line="$2"
  local conf="$TEST_CASE_DIR/commit-msg.conf"
  local tmp="$TEST_CASE_DIR/conf.tmp"
  local line
  local found=0
  : > "$tmp"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "${param}="* ]]; then
      printf '%s\n' "$new_line" >> "$tmp"
      found=1
    else
      printf '%s\n' "$line" >> "$tmp"
    fi
  done < "$conf"
  if [[ "$found" -eq 0 ]]; then
    printf '%s\n' "$new_line" >> "$tmp"
  fi
  mv "$tmp" "$conf"
}

use_task_mode() {
  local mode="$1"
  setup_hook_copy
  set_conf_param "TASK_CHECK_MODE" "TASK_CHECK_MODE=\"${mode}\""
}

# ---------- Проверка файлов хука, настроек и версии ----------

@test "Файл хука commit-msg исполняемый, права на запуск тесты сами не меняют" {
  [ -x "$HOOK_SOURCE" ]
}

@test "Файл VERSION существует и содержит номер версии хука 1.0.0" {
  [ -f "$VERSION_FILE" ]
  [ "$(cat "$VERSION_FILE")" = "1.0.0" ]
}

@test "Все основные переменные сообщения объявлены и заполнены до проверок и не пересчитываются внутри проверок" {
  run grep -E '^declare .*\bAFTER_TYPE\b.*\bDESCRIPTION_CHANGES\b' "$HOOK_SOURCE"
  [ "$status" -eq 0 ]

  local checks_part
  checks_part=$(sed -n '/^# ---------- 1\. /,$p' "$HOOK_SOURCE")
  [ -n "$checks_part" ]

  run grep -E '^[[:space:]]*(COMMIT_MESSAGE_FILE|EXAMPLE_GOOD_COMMIT_MESSAGE|ROW_COMMIT_MESSAGE|COMMIT_MESSAGE|LEN_COMMIT_MESSAGE|AFTER_TYPE|DESCRIPTION_CHANGES|COUNT_WORDS_IN_DESCRIPTION_CHANGES|COUNT_CHARS_IN_DESCRIPTION_CHANGES)[[:space:]]*=' <<< "$checks_part"
  [ "$status" -eq 1 ]
}

@test "В commit-msg.conf заданы все шесть параметров, задача по умолчанию проверяется в режиме optional" {
  grep -q '^ALLOWED_COMMIT_TYPES=' "$CONF_SOURCE"
  grep -q '^TASK_CHECK_MODE="optional"$' "$CONF_SOURCE"
  grep -q '^PREFIX_TASK_NAME=' "$CONF_SOURCE"
  grep -q '^MAX_LEN_COMMIT_MESSAGE=' "$CONF_SOURCE"
  grep -q '^MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES=' "$CONF_SOURCE"
  grep -q '^MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES=' "$CONF_SOURCE"
}

# ---------- Валидные сообщения коммитов ----------

@test "Валидное сообщение коммита без задачи «fix: исправил ошибку проверки пароля при входе пользователя в систему»" {
  msg="fix: исправил ошибку проверки пароля при входе пользователя в систему"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита без задачи «feat: добавил новую страницу оплаты заказа с выбором способа оплаты»" {
  msg="feat: добавил новую страницу оплаты заказа с выбором способа оплаты"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита без задачи «refactor: вынес повторяющийся код проверки токена в отдельный метод»" {
  msg="refactor: вынес повторяющийся код проверки токена в отдельный метод"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита без задачи «docs: обновил инструкцию по запуску проекта и настройке окружения в README»" {
  msg="docs: обновил инструкцию по запуску проекта и настройке окружения в README"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита без задачи «test: написал тесты на проверку валидности email и длины пароля пользователя»" {
  msg="test: написал тесты на проверку валидности email и длины пароля пользователя"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-123] fix some bugs with authorization in payment-service»" {
  msg="fix: [OSG-123] fix some bugs with authorization in payment-service"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-0] сделал часть задачи 'OSG-0', в которой реализовал метод 'Method_A'»" {
  msg="fix: [OSG-0] сделал часть задачи 'OSG-0', в которой реализовал метод 'Method_A'"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-0101] сделал часть задачи \"OSG-0101\", в которой реализовал метод \"Method_A\"»" {
  msg='fix: [OSG-0101] сделал часть задачи "OSG-0101", в которой реализовал метод "Method_A"'
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-010101] сделал часть задачи «OSG-0101», в которой реализовал метод «Method_A»»" {
  msg="fix: [OSG-010101] сделал часть задачи «OSG-0101», в которой реализовал метод «Method_A»"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-999999] Реализовал фичу, с помощью которой можно пользоваться сервисом целых 999999 секунд!»" {
  msg="fix: [OSG-999999] Реализовал фичу, с помощью которой можно пользоваться сервисом целых 999999 секунд!"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «refactor: [OSG-1245] отрефакторил файл 'README.md', исправив в нем орфографические ошибки»" {
  msg="refactor: [OSG-1245] отрефакторил файл 'README.md', исправив в нем орфографические ошибки"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «test: [OSG-101010] написал testValidateUserData, который проверяет данные пользователя на null»" {
  msg="test: [OSG-101010] написал testValidateUserData, который проверяет данные пользователя на null"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «test: [OSG-1] написал testValifateUserData, который проверяет данные пользователя на null»" {
  msg="test: [OSG-1] написал testValifateUserData, который проверяет данные пользователя на null"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-00123] ИЗМЕНИЛ РАСШИРЕНИЕ У ФАЙЛА НАСТРОЕК 'APPLICATION' С 'PROPERTIES' на 'YAML'»" {
  msg="fix: [OSG-00123] ИЗМЕНИЛ РАСШИРЕНИЕ У ФАЙЛА НАСТРОЕК 'APPLICATION' С 'PROPERTIES' на 'YAML'"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-001] CHANGED NAMES IN METHOD 'aaaBbbCcc' TO IMPROVE READABILITY»" {
  msg="fix: [OSG-001] CHANGED NAMES IN METHOD 'aaaBbbCcc' TO IMPROVE READABILITY"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-8234] теперь метод 'qwe@!#123' может обрабатывать вот такую строку: '////\\\\////asd\\\\\\/a\\s/d\\f/g\\'»" {
  msg='fix: [OSG-8234] теперь метод '\''qwe@!#123'\'' может обрабатывать вот такую строку: '\''////\\////asd\\\/a\s/d\f/g\'''\'''
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «test: [OSG-59] внедрил  новые   компоненты    в     класс     'SankiSanta' »" {
  msg="test: [OSG-59] внедрил  новые   компоненты    в     класс     'SankiSanta' "
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «test: [OSG-60] сообщение ровно из пяти словечек»" {
  msg="test: [OSG-60] сообщение ровно из пяти словечек"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «test: [OSG-61] в сообщении ровно пять словечек       »" {
  msg="test: [OSG-61] в сообщении ровно пять словечек       "
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Валидное сообщение коммита «fix: [OSG-4520] Lorem Ipsum is simply dummy text of the printing and typesetting industry. Lorem Ipsum has been the industry's standard dummy text ever since the 1500s, when an unknown printer took a galley of type and scrambled it to make a type spe»" {
  msg="fix: [OSG-4520] Lorem Ipsum is simply dummy text of the printing and typesetting industry. Lorem Ipsum has been the industry's standard dummy text ever since the 1500s, when an unknown printer took a galley of type and scrambled it to make a type spe"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------- 1. Проверка на наличие разрешенного типа коммита ----------

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «»" {
  msg=""
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: « »" {
  msg=" "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «  »" {
  msg="  "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «            »" {
  msg="            "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «a»" {
  msg="a"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «fix»" {
  msg="fix"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: « test»" {
  msg=" test"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «fix »" {
  msg="fix "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «fiks»" {
  msg="fiks"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «refactor :»" {
  msg="refactor :"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «fix some bugs»" {
  msg="fix some bugs"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «OSG-321»" {
  msg="OSG-321"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «[OSG-010]»" {
  msg="[OSG-010]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «[OSG-5300] fix: fix some bugs»" {
  msg="[OSG-5300] fix: fix some bugs"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «fix some bugs [OSG-5300] fix:»" {
  msg="fix some bugs [OSG-5300] fix:"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «fiks: [OSG-001] тут ошибка в название префикса 'fix'»" {
  msg="fiks: [OSG-001] тут ошибка в название префикса 'fix'"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «refaktor: [OSG-002] тут ошибка в название префикса 'refactor'»" {
  msg="refaktor: [OSG-002] тут ошибка в название префикса 'refactor'"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «tect: [OSG-012] тут ошибка в название префикса 'test'»" {
  msg="tect: [OSG-012] тут ошибка в название префикса 'test'"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «tеst: [OSG-011] тут русская буква 'е' вместо английской»" {
  msg="tеst: [OSG-011] тут русская буква 'е' вместо английской"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: « test: [OSG-0110] тут ненужный пробел перед префиксом»" {
  msg=" test: [OSG-0110] тут ненужный пробел перед префиксом"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Плохое сообщение коммита, не проходящее проверку на наличие разрешенного типа коммита: «test : [OSG-12345] тут ненужный пробел после типа коммита»" {
  msg="test : [OSG-12345] тут ненужный пробел после типа коммита"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 2. Задача обязательна, TASK_CHECK_MODE=required: наличие задачи и описания ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: тип двоеточие без задачи «test:» не проходит" {
  use_task_mode "required"
  msg="test:"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита, в сообщении обязательно должны присутствовать задача и описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: тип с пробелом без задачи «fix: » не проходит" {
  use_task_mode "required"
  msg="fix: "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита, в сообщении обязательно должны присутствовать задача и описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: тип с двумя пробелами «refactor:  » не проходит" {
  use_task_mode "required"
  msg="refactor:  "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита, в сообщении обязательно должны присутствовать задача и описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: тип с длинной строкой пробелов «fix:            » не проходит" {
  use_task_mode "required"
  msg="fix:            "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита, в сообщении обязательно должны присутствовать задача и описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 3. Задача обязательна, TASK_CHECK_MODE=required: пробел перед задачей ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: без пробела перед задачей «fix:[OSG-034]»" {
  use_task_mode "required"
  msg="fix:[OSG-034]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: перед задачей должен находиться один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: лишние символы перед задачей «fix:qwe[OSG-99]»" {
  use_task_mode "required"
  msg="fix:qwe[OSG-99]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: перед задачей должен находиться один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: лишнее двоеточие перед задачей «test:: [OSG-98]»" {
  use_task_mode "required"
  msg="test:: [OSG-98]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: перед задачей должен находиться один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: лишняя буква перед задачей «test:f [OSG-96]»" {
  use_task_mode "required"
  msg="test:f [OSG-96]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: перед задачей должен находиться один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: два пробела перед задачей «test:  [OSG-555] тут два пробела перед задачей»" {
  use_task_mode "required"
  msg="test:  [OSG-555] тут два пробела перед задачей"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: перед задачей должен находиться только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: семь пробелов перед задачей «fix:       [OSG-545] тут семь пробелов перед задачей»" {
  use_task_mode "required"
  msg="fix:       [OSG-545] тут семь пробелов перед задачей"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: перед задачей должен находиться только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 4. Формат задачи [OSG-N] в режиме required: раздельные ошибки префикса и номера ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: пустой номер задачи «fix: [OSG-]» дает ошибку про номер из цифр" {
  use_task_mode "required"
  msg="fix: [OSG-]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: буквы вместо номера «fix: [OSG-abc]» дают ошибку про номер из цифр" {
  use_task_mode "required"
  msg="fix: [OSG-abc] нормальное длинное описание изменений"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: чужой префикс «fix: [WRONG-1]» дает ошибку про чужой префикс" {
  use_task_mode "required"
  msg="fix: [WRONG-1] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «WRONG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: неправильный короткий префикс «fix: [OS-123]» дает ошибку про чужой префикс" {
  use_task_mode "required"
  msg="fix: [OS-123]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «OS» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: буквы OSG вместо номера «fix: [OSG-OSG]» дают ошибку про номер из цифр" {
  use_task_mode "required"
  msg="fix: [OSG-OSG]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: перепутаны местами номер и префикс «test: [32111-OSG]» показывает найденный кусок до дефиса" {
  use_task_mode "required"
  msg="test: [32111-OSG]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «32111» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: префикс в нижнем регистре «test: [osg-8790]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="test: [osg-8790]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «osg» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: префикс в нижнем регистре без описания «fix: [osg-123]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="fix: [osg-123]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «osg» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: префикс в смешанном регистре «refactor: [oSg-8791]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="refactor: [oSg-8791]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «oSg» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: префикс со строчной первой буквой «refactor: [Osg-8792]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="refactor: [Osg-8792]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «Osg» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: русская буква О в префиксе «refactor: [ОSG-8793] тут русская буква 'О'» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="refactor: [ОSG-8793] тут русская буква 'О'"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «ОSG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: круглые скобки вместо квадратных «refactor: (ОSG-8795)» считаются пропуском задачи" {
  use_task_mode "required"
  msg="refactor: (ОSG-8795)"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: смешанные скобки «refactor: (ОSG-879]» считаются пропуском задачи" {
  use_task_mode "required"
  msg="refactor: (ОSG-879]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: лишняя открывающая скобка «refactor: [(ОSG-8679]» дает общую ошибку формата в скобках" {
  use_task_mode "required"
  msg="refactor: [(ОSG-8679]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: задача в скобках после типа коммита должна быть в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: нет дефиса в задаче «refactor: [ОSG86679]» дает общую ошибку формата в скобках" {
  use_task_mode "required"
  msg="refactor: [ОSG86679]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: задача в скобках после типа коммита должна быть в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: тильда вместо дефиса «fix: [ОSG~986679]» дает общую ошибку формата в скобках" {
  use_task_mode "required"
  msg="fix: [ОSG~986679]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: задача в скобках после типа коммита должна быть в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: два дефиса «fix: [OSG--0003]» дают ошибку про номер из цифр" {
  use_task_mode "required"
  msg="fix: [OSG--0003]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: лишняя буква в префиксе «fix: [OSGG-0004]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="fix: [OSGG-0004]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «OSGG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: удвоенная первая буква префикса «fix: [OOSG-0005]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="fix: [OOSG-0005]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «OOSG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: удвоенная последняя буква префикса «fix: [OSSG-0006]» показывает несовпадение префиксов" {
  use_task_mode "required"
  msg="fix: [OSSG-0006]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «OSSG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минус перед префиксом «test: [-OSG-0007]» дает общую ошибку формата в скобках" {
  use_task_mode "required"
  msg="test: [-OSG-0007]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: задача в скобках после типа коммита должна быть в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: плюс в конце номера «test: [OSG-0008+]» дает ошибку про номер из цифр" {
  use_task_mode "required"
  msg="test: [OSG-0008+]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: буквы в конце номера «test: [OSG-0009abba]» дают ошибку про номер из цифр" {
  use_task_mode "required"
  msg="test: [OSG-0009abba]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Режимы required и optional дают одинаковый полный вывод на ошибках внутри скобок задачи и пробелов после неё" {
  local msg expected_output
  for msg in \
    "fix: [WRONG-1] нормальное длинное описание изменений тут" \
    "fix: [OS-123] нормальное длинное описание изменений тут" \
    "fix: [osg-123] нормальное длинное описание изменений тут" \
    "fix: [ОSG-1] нормальное длинное описание изменений тут" \
    "fix: [OSG-abc] нормальное длинное описание изменений" \
    "fix: [OSG-] нормальное длинное описание изменений тут" \
    "fix: [OSG123] нормальное длинное описание изменений тут" \
    "fix: [OSG-123]" \
    "fix: [OSG-123]без пробела после задачи с длинным текстом" \
    "fix: [OSG-123]  два пробела после задачи с длинным описанием"; do

    use_task_mode "required"
    run_hook "$msg"
    [ "$status" -eq 1 ]
    required_output="$output"

    use_task_mode "optional"
    run_hook "$msg"
    [ "$status" -eq 1 ]
    optional_output="$output"

    [ "$required_output" = "$optional_output" ]
  done

  use_task_mode "required"
  run_hook "fix: [WRONG-1] нормальное длинное описание изменений тут"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «WRONG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]

  run_hook "fix: [OSG-abc] нормальное длинное описание изменений"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 5. Задача обязательна, TASK_CHECK_MODE=required: наличие описания после задачи ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: нет описания «fix: [OSG-0004]»" {
  use_task_mode "required"
  msg="fix: [OSG-0004]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита и задачи, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: один пробел после задачи без текста «fix: [OSG-0005] »" {
  use_task_mode "required"
  msg="fix: [OSG-0005] "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита и задачи, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: два пробела после задачи без текста «fix: [OSG-0006]  »" {
  use_task_mode "required"
  msg="fix: [OSG-0006]  "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита и задачи, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: много пробелов после задачи без текста «fix: [OSG-00012]           »" {
  use_task_mode "required"
  msg="fix: [OSG-00012]           "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита и задачи, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 6. Задача обязательна, TASK_CHECK_MODE=required: пробел после задачи ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: нет пробела после задачи «refactor: [OSG-51511]некоторые изменения в коде»" {
  use_task_mode "required"
  msg="refactor: [OSG-51511]некоторые изменения в коде"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: слитное начало описания «refactor: [OSG-51512]qwe некоторые изменения»" {
  use_task_mode "required"
  msg="refactor: [OSG-51512]qwe некоторые изменения"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: скобка сразу после задачи «refactor: [OSG-51513]) некоторые_изменения»" {
  use_task_mode "required"
  msg="refactor: [OSG-51513]) некоторые_изменения"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: два пробела после задачи «refactor: [OSG-51515]  два пробела после задачи»" {
  use_task_mode "required"
  msg="refactor: [OSG-51515]  два пробела после задачи"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: десять пробелов после задачи «refactor: [OSG-51519]          десять пробелов после задачи»" {
  use_task_mode "required"
  msg="refactor: [OSG-51519]          десять пробелов после задачи"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 7. Проверка на минимальное количество слов в описании изменений ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112233] одно_слово»" {
  use_task_mode "required"
  msg="test: [OSG-112233] одно_слово"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 1"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112234] a»" {
  use_task_mode "required"
  msg="test: [OSG-112234] a"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 1"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112235] _»" {
  use_task_mode "required"
  msg="test: [OSG-112235] _"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 1"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112236] []»" {
  use_task_mode "required"
  msg="test: [OSG-112236] []"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 1"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112237] два слова»" {
  use_task_mode "required"
  msg="test: [OSG-112237] два слова"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112238] два слова_в_коммите»" {
  use_task_mode "required"
  msg="test: [OSG-112238] два слова_в_коммите"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112239] _ _»" {
  use_task_mode "required"
  msg="test: [OSG-112239] _ _"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112240] _ __»" {
  use_task_mode "required"
  msg="test: [OSG-112240] _ __"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112241] здесь три слова»" {
  use_task_mode "required"
  msg="test: [OSG-112241] здесь три слова"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 3"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум слов не пройден «test: [OSG-112242] a b c»" {
  use_task_mode "required"
  msg="test: [OSG-112242] a b c"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 3"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: подчеркивания не увеличивают число слов «test: [OSG-112243] тут на_самом_деле_все_еще_три слова»" {
  use_task_mode "required"
  msg="test: [OSG-112243] тут на_самом_деле_все_еще_три слова"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 3"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: точка отдельно считается словом, но четырех слов все равно мало «test: [OSG-112244] тут четыре слова .»" {
  use_task_mode "required"
  msg="test: [OSG-112244] тут четыре слова ."
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 4"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 8. Проверка на минимальное количество символов в описании изменений ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум символов не пройден «fix: [OSG-292] тут нет тридцати символов !»" {
  use_task_mode "required"
  msg="fix: [OSG-292] тут нет тридцати символов !"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 30 символов. Сейчас - 27"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум символов не пройден «fix: [OSG-293] раз два три четыре пять шесть»" {
  use_task_mode "required"
  msg="fix: [OSG-293] раз два три четыре пять шесть"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 30 символов. Сейчас - 29"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: минимум символов не пройден «fix: [OSG-294] в этом сообщении пять слов»" {
  use_task_mode "required"
  msg="fix: [OSG-294] в этом сообщении пять слов"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 30 символов. Сейчас - 26"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

# ---------- 9. Проверка на максимальную длину всего сообщения коммита ----------

@test "Задача обязательна, TASK_CHECK_MODE=required: превышение максимальной длины сообщения на один символ" {
  use_task_mode "required"
  msg="fix: [OSG-4519] Lorem Ipsum is simply dummy text of the printing and typesetting industry. Lorem Ipsum has been the industry's standard dummy text ever since the 1500s, when an unknown printer took a galley of type and scrambled it to make a type spec"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: текущая длина сообщения коммита: 251. Это превышает лимит в 250 символов"$'\n'"Пожалуйста, опиши свои изменения более компактно"
  [ "$output" = "$expected_output" ]
}

# ---------- Проверка задачи выключена, TASK_CHECK_MODE=disabled ----------

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: все 11 разрешенных типов без задачи проходят" {
  use_task_mode "disabled"
  local t
  for t in fix refactor test feat docs chore build ci style perf revert; do
    msg="${t}: исправил ошибку проверки пароля при входе пользователя в систему"
    run_hook "$msg"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: реальные сообщения коммитов stingit проходят" {
  use_task_mode "disabled"
  run_hook "chore: убрал маркеры версии из pre-commit и добавил файл версии"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_hook "feat: добавил режимы проверки задачи и новые типы в commit-msg хук"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_hook "test: обновил и дополнил тесты для commit-msg хука"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: короткое описание «fix: поправил баг» не проходит" {
  use_task_mode "disabled"
  msg="fix: поправил баг"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: один тип с двоеточием без описания «fix:» не проходит" {
  use_task_mode "disabled"
  msg="fix:"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: тип и пробелы без описания «fix:   » не проходят" {
  use_task_mode "disabled"
  msg="fix:   "
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: нет пробела после двоеточия «fix:текст...»" {
  use_task_mode "disabled"
  msg="fix:текст без пробела после двоеточия и с длинным описанием"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита должен находиться один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: два пробела после двоеточия «fix:  текст...»" {
  use_task_mode "disabled"
  msg="fix:  два пробела после типа с длинным описанием текста"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита должен находиться только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Проверка задачи выключена, TASK_CHECK_MODE=disabled: содержимое квадратных скобок задачей не проверяется" {
  use_task_mode "disabled"
  msg="fix: [любой текст не задача] нормальное описание изменений в этом коммите"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------- Задача по желанию, TASK_CHECK_MODE=optional: проверка только если задача указана ----------

@test "Задача по желанию, TASK_CHECK_MODE=optional: режим по умолчанию без переопределения .conf — без задачи проходит, чужой префикс не проходит" {
  run_hook "fix: исправлен баг с авторизацией в методе 'authUser'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run_hook "fix: [WRONG-1] нормальное длинное описание изменений тут"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «WRONG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: сообщение без задачи проходит" {
  use_task_mode "optional"
  msg="fix: исправлен баг с авторизацией в методе 'authUser'"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: сообщение с правильной задачей [OSG-123] проходит" {
  use_task_mode "optional"
  msg="fix: [OSG-123] исправлен баг с авторизацией в методе 'authUser'"
  run_hook "$msg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: явная ошибка про чужой префикс задачи [WRONG-1]" {
  use_task_mode "optional"
  msg="fix: [WRONG-1] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «WRONG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: явная ошибка про чужой короткий префикс [OS-123]" {
  use_task_mode "optional"
  msg="fix: [OS-123] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «OS» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: префикс в нижнем регистре [osg-1] показывает несовпадение префиксов" {
  use_task_mode "optional"
  msg="fix: [osg-1] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «osg» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: русская буква в префиксе [ОSG-1] показывает несовпадение префиксов" {
  use_task_mode "optional"
  msg="fix: [ОSG-1] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «ОSG» вместо «OSG», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: явная ошибка что после префикса нужен номер для [OSG-abc]" {
  use_task_mode "optional"
  msg="fix: [OSG-abc] нормальное длинное описание изменений"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: пустой номер после префикса [OSG-] дает ошибку про номер" {
  use_task_mode "optional"
  msg="fix: [OSG-] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: дробный номер [OSG-12.5] дает ошибку про цифры номера" {
  use_task_mode "optional"
  msg="fix: [OSG-12.5] нормальное длинное описание изменений"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: буквы после номера [OSG-123ab] дают ошибку про номер задачи" {
  use_task_mode "optional"
  msg="fix: [OSG-123ab] нормальное длинное описание изменений"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после префикса задачи OSG- должен идти номер задачи из цифр"$'\n'"Ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: скобки без дефиса [OSG123] дают общую ошибку формата задачи" {
  use_task_mode "optional"
  msg="fix: [OSG123] нормальное длинное описание изменений тут"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: задача в скобках после типа коммита должна быть в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: указанная задача без описания не проходит" {
  use_task_mode "optional"
  msg="fix: [OSG-123]"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: помимо типа коммита и задачи, в сообщении обязательно должно присутствовать описание изменений"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: без пробела после указанной задачи не проходит" {
  use_task_mode "optional"
  msg="fix: [OSG-1]без пробела после задачи с длинным текстом"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: два пробела после указанной задачи не проходят" {
  use_task_mode "optional"
  msg="fix: [OSG-1]  два пробела после задачи с длинным описанием"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после задачи должен находится только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: два пробела после типа не проходят" {
  use_task_mode "optional"
  msg="fix:  два пробела после типа с длинным описанием здесь"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита должен находиться только один пробел"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: без пробела после типа не проходит" {
  use_task_mode "optional"
  msg="fix:[OSG-1] без пробела после типа с длинным описанием"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита должен находиться один пробел и никаких лишних символов"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: чужой префикс сверяется с заданным PREFIX_TASK_NAME=TEXTIK" {
  use_task_mode "optional"
  set_conf_param "PREFIX_TASK_NAME" 'PREFIX_TASK_NAME="TEXTIK"'
  run_hook "feat: [TEXTIK-42] добавил новую проверку валидации данных"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run_hook "feat: [OSG-42] добавил новую проверку валидации данных"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: указан чужой префикс задачи «OSG» вместо «TEXTIK», который указан в файле 'commit-msg.conf'"$'\n'"Ожидается задача в формате [TEXTIK-123]"$'\n'"Пример хорошего коммита «fix: [TEXTIK-1194] написал метод 'calcDevSalary()', который увеличивает зарплату программистам вдвое»"
  [ "$output" = "$expected_output" ]
}

@test "Задача по желанию, TASK_CHECK_MODE=optional: слова и символы указанной задачи не идут в зачет минимума описания" {
  use_task_mode "optional"
  msg="fix: [OSG-123] one two three four"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 4"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Пример хорошего коммита из текста ошибок сам проходит при любом положении переключателя TASK_CHECK_MODE" {
  msg="fix: [OSG-1194] написал метод 'calcDevSalary()', который увеличивает зарплату программистам вдвое"
  local mode
  for mode in disabled optional required; do
    use_task_mode "$mode"
    run_hook "$msg"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

# ---------- Очистка комментариев Git со знаком #, переносов CRLF, пропуск Merge и Revert ----------

@test "Строки с # подсказками Git не помогают короткому сообщению набрать слова" {
  local content="fix: one two"$'\n\n'
  local i
  for i in $(seq 1 50); do
    content+="# Please enter the commit message for your changes. On branch master #${i}"$'\n'
  done
  run_hook_raw "$content"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Строки с # списком измененных файлов не раздувают длину хорошего сообщения" {
  local content="fix: нормальное содержательное описание изменений в коде проекта"$'\n\n'
  local i
  for i in $(seq 1 40); do
    content+="# modified: src/main/java/com/example/very/long/package/path/FileNumber${i}.java"$'\n'
  done
  run_hook_raw "$content"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Строка с # в середине многострочного описания удаляется перед проверкой" {
  local content="fix: нормальная первая строка описания изменений"$'\n# комментарий гита в середине файла\n'"вторая строка реального описания с деталями"
  run_hook_raw "$content"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Сообщение, состоящее только из строк со знаком #, не проходит проверку типа" {
  run_hook_raw $'# one\n# two\n# three\n'
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Служебные сообщения Merge и Revert пропускаются при любом положении переключателя TASK_CHECK_MODE" {
  local mode
  for mode in disabled optional required; do
    use_task_mode "$mode"
    run_hook "Merge branch 'feature-very-long-name-without-task-and-type' into master"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    run_hook 'Revert "feat: коротко"'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "Строки merge с маленькой буквы и Merge без пробела не считаются служебным сообщением слияния" {
  run_hook "merge branch 'feature-foo' into master"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]

  run_hook "Merge"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Переводы строк CRLF очищаются и символ возврата каретки не накручивает длину описания" {
  local desc="one two three four five abcdef"
  [ "${#desc}" -eq 30 ]
  run_hook_raw "fix: ${desc}"$'\r\n'
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 30 символов. Сейчас - 30"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Переводы строк CRLF вместе с комментариями Git со знаком # корректно очищаются" {
  local content=$'fix: исправил ошибку проверки пароля при входе пользователя\r\n\r\n# Please enter the commit message\r\n# On branch master\r\n'
  run_hook_raw "$content"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# ---------- Точные границы минимума слов, минимума символов и максимальной длины ----------

@test "Граница слов: ровно 4 слова при длине больше 30 символов не проходят, 5 слов проходят" {
  local w4="alpha bravo charlie deltaechofoxtrot"
  local w5="alpha bravo charlie delta echofoxtrot"
  [ "${#w4}" -gt 30 ]
  run_hook "fix: ${w4}"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 4 слов. Сейчас - 4"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]

  run_hook "fix: ${w5}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Граница символов: ровно 30 символов описания при шести словах не проходят, 31 символ проходит" {
  local c30="one two three four five abcdef"
  local c31="one two three four five abcdefg"
  [ "${#c30}" -eq 30 ]
  [ "${#c31}" -eq 31 ]
  run_hook "fix: ${c30}"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 30 символов. Сейчас - 30"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]

  run_hook "fix: ${c31}"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Задача обязательна, TASK_CHECK_MODE=required: символы задачи [OSG-N] не засчитываются в минимум символов описания" {
  use_task_mode "required"
  run_hook "fix: [OSG-999999] one two three four five abcdef"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 30 символов. Сейчас - 30"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Граница длины всего сообщения: ровно 250 символов проходит, 251 символ не проходит" {
  local desc="a"
  while (( ${#desc} < 245 )); do
    desc+=" a"
  done
  local m250="fix: ${desc}"
  [ "${#m250}" -eq 250 ]
  run_hook_raw "$m250"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run_hook_raw "${m250}"$'\n\n# modified: very/long/path/to/file.java\n# On branch master\n'
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  local m251="${m250}a"
  [ "${#m251}" -eq 251 ]
  run_hook_raw "$m251"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: текущая длина сообщения коммита: 251. Это превышает лимит в 250 символов"$'\n'"Пожалуйста, опиши свои изменения более компактно"
  [ "$output" = "$expected_output" ]
}

# ---------- Настройки берутся только из commit-msg.conf и проверяются на корректность ----------

@test "Переменные окружения не переопределяют настройки из commit-msg.conf" {
  local tmp="$BATS_TEST_TMPDIR/env_msg.txt"
  printf 'fix: исправил ошибку проверки пароля при входе в систему\n' > "$tmp"
  run env TASK_CHECK_MODE=required PREFIX_TASK_NAME=HACK ALLOWED_COMMIT_TYPES=evil: MAX_LEN_COMMIT_MESSAGE=5 "$HOOK" "$tmp"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  printf 'evil: исправил ошибку проверки пароля при входе в систему\n' > "$tmp"
  run env ALLOWED_COMMIT_TYPES="evil:" "$HOOK" "$tmp"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: ${ALL_TYPES}"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Хук ищет commit-msg.conf рядом с собой, а не в текущей рабочей папке" {
  setup_hook_copy
  set_conf_param "TASK_CHECK_MODE" 'TASK_CHECK_MODE="required"'
  local other_dir="$BATS_TEST_TMPDIR/other_dir"
  mkdir -p "$other_dir"
  cp "$CONF_SOURCE" "$other_dir/commit-msg.conf"

  local tmp="$BATS_TEST_TMPDIR/cwd_msg.txt"
  printf 'fix: исправлен баг с авторизацией в методе authUser без задачи\n' > "$tmp"
  run bash -c 'cd "$1" && shift && exec "$@"' _ "$other_dir" "$HOOK" "$tmp"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: после типа коммита ожидается задача в формате [OSG-123]"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Отсутствующий commit-msg.conf блокирует коммит и печатает точные команды восстановления" {
  setup_hook_copy
  rm -f "$TEST_CASE_DIR/commit-msg.conf"
  msg="fix: нормальное описание изменений в коде проекта сегодня"
  run_hook "$msg"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: не найден файл настроек хука: ${TEST_CASE_DIR}/commit-msg.conf"$'\n'
  expected_output+="Хук commit-msg берёт все настройки только из файла commit-msg.conf, который лежит рядом с ним."$'\n'
  expected_output+="Как восстановить файл настроек — выберите один из двух вариантов и выполните команды в терминале:"$'\n'
  expected_output+="  Вариант 1. Репозиторий stingit уже скачан на компьютер, например в папку ~/stingit:"$'\n'
  expected_output+="     cp ~/stingit/commit-msg-hook/commit-msg.conf \"${TEST_CASE_DIR}/commit-msg.conf\""$'\n'
  expected_output+="  Вариант 2. Репозиторий stingit ещё не скачан — скачать его и установить хуки заново:"$'\n'
  expected_output+="     git clone https://github.com/Serzhio1/stingit.git ~/stingit"$'\n'
  expected_output+="     bash ~/stingit/install.sh --target \"<путь_к_вашему_проекту>\""
  [ "$output" = "$expected_output" ]
}

@test "Отсутствующий commit-msg.conf в папке .git/hooks подставляет реальный путь проекта в команду install.sh" {
  mkdir -p "$TEST_CASE_DIR/proj/.git/hooks"
  cp "$HOOK_SOURCE" "$TEST_CASE_DIR/proj/.git/hooks/commit-msg"
  chmod +x "$TEST_CASE_DIR/proj/.git/hooks/commit-msg"
  local conf="${TEST_CASE_DIR}/proj/.git/hooks/commit-msg.conf"
  local tmp="$BATS_TEST_TMPDIR/noconf_msg.txt"
  printf 'fix: нормальное описание изменений в коде проекта сегодня\n' > "$tmp"
  run "$TEST_CASE_DIR/proj/.git/hooks/commit-msg" "$tmp"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: не найден файл настроек хука: ${conf}"$'\n'
  expected_output+="Хук commit-msg берёт все настройки только из файла commit-msg.conf, который лежит рядом с ним."$'\n'
  expected_output+="Как восстановить файл настроек — выберите один из двух вариантов и выполните команды в терминале:"$'\n'
  expected_output+="  Вариант 1. Репозиторий stingit уже скачан на компьютер, например в папку ~/stingit:"$'\n'
  expected_output+="     cp ~/stingit/commit-msg-hook/commit-msg.conf \"${conf}\""$'\n'
  expected_output+="  Вариант 2. Репозиторий stingit ещё не скачан — скачать его и установить хуки заново:"$'\n'
  expected_output+="     git clone https://github.com/Serzhio1/stingit.git ~/stingit"$'\n'
  expected_output+="     bash ~/stingit/install.sh --target \"${TEST_CASE_DIR}/proj\""
  [ "$output" = "$expected_output" ]
}

@test "Пустой commit-msg.conf блокирует работу с указанием первого незаданного параметра" {
  setup_hook_copy
  : > "$TEST_CASE_DIR/commit-msg.conf"
  run_hook "fix: нормальное описание изменений в коде проекта сегодня"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: в файле настроек ${TEST_CASE_DIR}/commit-msg.conf не задан или пуст параметр ALLOWED_COMMIT_TYPES"
  [ "$output" = "$expected_output" ]
}

@test "Отсутствие каждого из шести параметров в commit-msg.conf блокирует коммит с полным текстом ошибки" {
  local param
  for param in ALLOWED_COMMIT_TYPES TASK_CHECK_MODE PREFIX_TASK_NAME MAX_LEN_COMMIT_MESSAGE MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES; do
    setup_hook_copy
    grep -v "^${param}=" "$CONF_SOURCE" > "$TEST_CASE_DIR/conf_without_param"
    mv "$TEST_CASE_DIR/conf_without_param" "$TEST_CASE_DIR/commit-msg.conf"
    run_hook "fix: нормальное описание изменений в коде проекта сегодня"
    [ "$status" -eq 1 ]
    expected_output="Ошибка: в файле настроек ${TEST_CASE_DIR}/commit-msg.conf не задан или пуст параметр ${param}"
    [ "$output" = "$expected_output" ]
  done
}

@test "Закомментированный в commit-msg.conf параметр считается незаданным" {
  setup_hook_copy
  grep -v '^TASK_CHECK_MODE=' "$CONF_SOURCE" > "$TEST_CASE_DIR/conf_commented"
  printf '#TASK_CHECK_MODE="disabled"\n' >> "$TEST_CASE_DIR/conf_commented"
  mv "$TEST_CASE_DIR/conf_commented" "$TEST_CASE_DIR/commit-msg.conf"
  run_hook "fix: нормальное описание изменений в коде проекта сегодня"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: в файле настроек ${TEST_CASE_DIR}/commit-msg.conf не задан или пуст параметр TASK_CHECK_MODE"
  [ "$output" = "$expected_output" ]
}

@test "Неверное значение TASK_CHECK_MODE в commit-msg.conf блокирует коммит" {
  setup_hook_copy
  set_conf_param "TASK_CHECK_MODE" 'TASK_CHECK_MODE="sometimes"'
  run_hook "fix: нормальное описание изменений в коде проекта сегодня"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: параметр TASK_CHECK_MODE в ${TEST_CASE_DIR}/commit-msg.conf должен быть одним из значений: required, optional, disabled. Сейчас указано значение: sometimes"
  [ "$output" = "$expected_output" ]
}

@test "Неверный PREFIX_TASK_NAME в commit-msg.conf блокирует коммит с указанием текущего значения" {
  local bad
  for bad in 'OSG-1' 'OSG!' 'ОСГ'; do
    setup_hook_copy
    set_conf_param "PREFIX_TASK_NAME" "PREFIX_TASK_NAME=\"${bad}\""
    run_hook "fix: нормальное описание изменений в коде проекта сегодня"
    [ "$status" -eq 1 ]
    expected_output="Ошибка: параметр PREFIX_TASK_NAME в ${TEST_CASE_DIR}/commit-msg.conf должен состоять только из латинских букв и цифр. Сейчас указано значение: ${bad}"
    [ "$output" = "$expected_output" ]
  done
}

@test "Нечисловые, нулевые и отрицательные числовые лимиты в commit-msg.conf блокируют коммит" {
  local key bad
  for key in MAX_LEN_COMMIT_MESSAGE MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES; do
    for bad in 0 -5 abc 10.5; do
      setup_hook_copy
      set_conf_param "$key" "${key}=\"${bad}\""
      run_hook "fix: нормальное описание изменений в коде проекта сегодня"
      [ "$status" -eq 1 ]
      expected_output="Ошибка: параметр ${key} в ${TEST_CASE_DIR}/commit-msg.conf должен быть целым положительным числом. Сейчас указано значение: ${bad}"
      [ "$output" = "$expected_output" ]
    done
  done
}

@test "Неправильный формат ALLOWED_COMMIT_TYPES в commit-msg.conf блокирует коммит с примером списка" {
  local bad
  for bad in 'fix' 'fix:|' 'fix:||test:' 'fix;test:'; do
    setup_hook_copy
    set_conf_param "ALLOWED_COMMIT_TYPES" "ALLOWED_COMMIT_TYPES=\"${bad}\""
    run_hook "fix: нормальное описание изменений в коде проекта сегодня"
    [ "$status" -eq 1 ]
    expected_output="Ошибка: параметр ALLOWED_COMMIT_TYPES в ${TEST_CASE_DIR}/commit-msg.conf должен быть списком типов с двоеточием через |. Пример списка: fix:|refactor:|test:"
    [ "$output" = "$expected_output" ]
  done
}

@test "Кастомный ALLOWED_COMMIT_TYPES из commit-msg.conf реально применяется" {
  setup_hook_copy
  set_conf_param "ALLOWED_COMMIT_TYPES" 'ALLOWED_COMMIT_TYPES="fix:|feat:"'
  run_hook "feat: добавил новую функцию проверки данных пользователя"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run_hook "test: добавил новые тесты проверки данных пользователя"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: сообщение коммита должно начинаться с одного из следующих типов с двоеточием: fix:|feat:"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]
}

@test "Кастомные лимиты слов, символов и общей длины из commit-msg.conf реально применяются" {
  setup_hook_copy
  set_conf_param "MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES" 'MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES=2'
  set_conf_param "MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES" 'MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES=10'
  run_hook "fix: alpha bravo charlie"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run_hook "fix: alpha bravo"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 2 слов. Сейчас - 2"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]

  run_hook "fix: a b c"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: описание изменений должно состоять более, чем из 10 символов. Сейчас - 5"$'\n'"${EXAMPLE_GOOD_COMMIT_MESSAGE}"
  [ "$output" = "$expected_output" ]

  set_conf_param "MAX_LEN_COMMIT_MESSAGE" 'MAX_LEN_COMMIT_MESSAGE=30'
  run_hook "fix: alpha bravo charlie"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run_hook "fix: alpha bravo charlie delta echo"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: текущая длина сообщения коммита: 35. Это превышает лимит в 30 символов"$'\n'"Пожалуйста, опиши свои изменения более компактно"
  [ "$output" = "$expected_output" ]
}

@test "Одинарные и двойные кавычки, пробелы вокруг знака = и переводы строк CRLF в commit-msg.conf читаются корректно" {
  setup_hook_copy
  printf '# комментарий\r\n  TASK_CHECK_MODE = '\''disabled'\''  \r\nALLOWED_COMMIT_TYPES = "fix:|feat:"  \r\nPREFIX_TASK_NAME = "OSG"\r\nMAX_LEN_COMMIT_MESSAGE = 250\r\nMIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES = 4\r\nMIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES = 30\r\n' > "$TEST_CASE_DIR/commit-msg.conf"
  run_hook "feat: добавил новую функцию проверки данных пользователя"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Неизвестные ключи в commit-msg.conf игнорируются и не мешают работе" {
  setup_hook_copy
  printf '\nUNKNOWN_FUTURE_SETTING="что-нибудь"\n' >> "$TEST_CASE_DIR/commit-msg.conf"
  run_hook "fix: исправил ошибку проверки пароля при входе пользователя в систему"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Код и подстановки команд внутри commit-msg.conf не исполняются" {
  setup_hook_copy
  local marker="$BATS_TEST_TMPDIR/PWNED_BY_CONF"
  {
    printf 'TASK_CHECK_MODE="disabled"\n'
    printf 'ALLOWED_COMMIT_TYPES="fix:"\n'
    printf 'PREFIX_TASK_NAME="$(touch %s)"\n' "$marker"
    printf 'MAX_LEN_COMMIT_MESSAGE=250\n'
    printf 'MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES=4\n'
    printf 'MIN_COUNT_CHARS_IN_DESCRIPTION_CHANGES=30\n'
    printf 'touch %s\n' "${marker}_line"
  } > "$TEST_CASE_DIR/commit-msg.conf"
  run_hook "fix: нормальное описание изменений в коде проекта сегодня"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: параметр PREFIX_TASK_NAME в ${TEST_CASE_DIR}/commit-msg.conf должен состоять только из латинских букв и цифр. Сейчас указано значение: \$(touch ${marker})"
  [ "$output" = "$expected_output" ]
  [ ! -e "$marker" ]
  [ ! -e "${marker}_line" ]
}

# ---------- Проверка аргументов командной строки ----------

@test "Запуск без аргумента пути к файлу дает внятную ошибку и не падает с unbound variable" {
  run "$HOOK"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: не передан путь к файлу с сообщением коммита"
  [ "$output" = "$expected_output" ]
}

@test "Запуск с пустым аргументом пути дает внятную ошибку" {
  run "$HOOK" ""
  [ "$status" -eq 1 ]
  expected_output="Ошибка: не передан путь к файлу с сообщением коммита"
  [ "$output" = "$expected_output" ]
}

@test "Несуществующий файл сообщения дает внятную ошибку и код возврата 1" {
  local path="$BATS_TEST_TMPDIR/no_such_message_file"
  run "$HOOK" "$path"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: файл с сообщением коммита не существует или недоступен для чтения: ${path}"
  [ "$output" = "$expected_output" ]
}

@test "Папка вместо файла сообщения дает внятную ошибку и код возврата 1" {
  run "$HOOK" "$TEST_CASE_DIR"
  [ "$status" -eq 1 ]
  expected_output="Ошибка: файл с сообщением коммита не существует или недоступен для чтения: ${TEST_CASE_DIR}"
  [ "$output" = "$expected_output" ]
}
