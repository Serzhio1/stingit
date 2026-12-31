#!/usr/bin/env bats
# Тесты хука commit-msg. Запуск: bats commit-msg-hook/commit-msg-tests.bats

setup() {
    HOOK="$BATS_TEST_TMPDIR/commit-msg"
    CONF="$BATS_TEST_TMPDIR/commit-msg.conf"
    cp "$BATS_TEST_DIRNAME/commit-msg" "$HOOK"
    cp "$BATS_TEST_DIRNAME/commit-msg.conf" "$CONF"
    chmod +x "$HOOK"

    # Чтобы git в тестах не читал настоящий ~/.gitconfig пользователя
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    mkdir -p "$XDG_CONFIG_HOME"
}

ok() {
    run_msg "$1"
    if [ "$status" -ne 0 ]; then
        echo "Ожидался код 0, получен $status для сообщения: $1" >&2
        echo "$output" >&2
        return 1
    fi
}

fail() {
    run_msg "$1"
    if [ "$status" -ne 1 ]; then
        echo "Ожидался код 1, получен $status для сообщения: $1" >&2
        echo "$output" >&2
        return 1
    fi
}

run_msg() {
    printf '%s\n' "$1" > "$BATS_TEST_TMPDIR/message.txt"
    run "$HOOK" "$BATS_TEST_TMPDIR/message.txt"
}

# Записывает в тестовый .conf три значения: типы, минимум слов, максимум длины
set_conf_values() {
    cat > "$CONF" <<EOF
ALLOWED_COMMIT_TYPES="$1"
MIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES=$2
MAX_LEN_COMMIT_MESSAGE=$3
EOF
}

# ---------- Тип и пробел ----------

@test "все типы из .conf по умолчанию проходят" {
    for type in fix refactor test feat docs chore build ci style perf revert; do
        ok "$type: исправлена ошибка проверки токена доступа"
    done
}

@test "сообщение без разрешённого типа и двоеточия не проходит" {
    fail ""
    fail "исправлена ошибка проверки токена доступа"
    fail "fiks: исправлена ошибка проверки токена доступа"
    fail "fix исправлена ошибка проверки токена доступа"
    fail "feat(scope): добавлена новая страница оплаты заказа"
}

@test "после двоеточия нужен ровно один пробел и описание" {
    fail "fix:"
    fail "fix: "
    fail "fix:исправлена ошибка проверки токена доступа"
    fail "fix:  исправлена ошибка проверки токена доступа"
    fail $'fix:\tисправлена ошибка проверки токена доступа'
}

@test "задача в скобках считается обычным текстом описания" {
    ok "fix: [OSG-123] исправлена ошибка проверки токена доступа"
    ok "feat: [ui] добавлена кнопка оплаты"
}

# ---------- Минимум слов и максимальная длина ----------

@test "минимум слов: 3 слова не проходят, 4 проходят" {
    fail "fix: одно два три"
    ok "fix: одно два три четыре"
}

@test "минимум слов берётся из .conf" {
    set_conf_values "fix:|feat:" 2 250
    ok "fix: два слова"
    fail "fix: одно"
}

@test "максимальная длина: на границе проходит, на символ длиннее — нет" {
    msg="fix: один два три четыре"
    len=${#msg}
    set_conf_values "fix:|feat:" 4 "$len"
    ok "$msg"
    set_conf_values "fix:|feat:" 4 "$((len - 1))"
    fail "$msg"
}

@test "многострочное сообщение с телом коммита проходит" {
    ok $'fix: исправлена ошибка проверки токена доступа\n\nПодробное описание причины ошибки и того, как её исправили'
}

# ---------- Служебные сообщения и файл .conf ----------

@test "служебные сообщения Git пропускаются" {
    ok "Merge branch 'feature/login' into main"
    ok 'Revert "fix: исправлена ошибка проверки токена доступа"'
    ok "fixup! fix: исправлена ошибка проверки токена доступа"
    ok "squash! feat: добавлена новая страница оплаты"
    ok $'Squashed commit of the following:\n\n    commit abc123'
}

@test "без .conf служебные сообщения проходят, а обычные блокируются" {
    rm "$CONF"
    ok "Merge branch 'feature/login' into main"
    fail "fix: исправлена ошибка проверки токена доступа"
}

@test "кастомный список типов из .conf работает" {
    set_conf_values "hotfix:|feature:" 4 250
    ok "hotfix: исправлена срочная ошибка в проде"
    fail "fix: исправлена ошибка проверки токена доступа"
}

@test "без одного из ключей в .conf обычный коммит блокируется" {
    printf 'ALLOWED_COMMIT_TYPES="fix:|feat:"\nMIN_COUNT_WORDS_IN_DESCRIPTION_CHANGES=4\n' > "$CONF"
    run_msg "fix: исправлена ошибка проверки токена доступа"
    [ "$status" -eq 1 ]
    [[ "$output" == *"не задан параметр MAX_LEN_COMMIT_MESSAGE"* ]]
}

# ---------- Настоящий git commit ----------

@test "git commit: хук пропускает валидное, блокирует невалидное, --no-verify пропускает" {
    repo="$BATS_TEST_TMPDIR/repo"
    git init -q "$repo"
    git -C "$repo" config user.name "Test User"
    git -C "$repo" config user.email "test@example.com"
    cp "$BATS_TEST_DIRNAME/commit-msg" "$BATS_TEST_DIRNAME/commit-msg.conf" "$repo/.git/hooks/"
    chmod +x "$repo/.git/hooks/commit-msg"

    echo "one" > "$repo/a.txt"
    git -C "$repo" add a.txt
    run git -C "$repo" commit -m "fix: исправлена ошибка проверки токена доступа"
    [ "$status" -eq 0 ]

    echo "two" >> "$repo/a.txt"
    git -C "$repo" add a.txt
    run git -C "$repo" commit -m "сообщение без типа вообще"
    [ "$status" -eq 1 ]

    run git -C "$repo" commit --no-verify -m "сообщение без типа вообще"
    [ "$status" -eq 0 ]
}

@test "git commit --fixup проходит без --no-verify" {
    repo="$BATS_TEST_TMPDIR/repo"
    git init -q "$repo"
    git -C "$repo" config user.name "Test User"
    git -C "$repo" config user.email "test@example.com"
    git -C "$repo" commit -q --allow-empty -m "fix: начальный коммит для теста исправлений"
    cp "$BATS_TEST_DIRNAME/commit-msg" "$BATS_TEST_DIRNAME/commit-msg.conf" "$repo/.git/hooks/"
    chmod +x "$repo/.git/hooks/commit-msg"

    echo "fix" > "$repo/a.txt"
    git -C "$repo" add a.txt
    run git -C "$repo" commit --fixup=HEAD
    [ "$status" -eq 0 ]
}
