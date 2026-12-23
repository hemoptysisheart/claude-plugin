#!/bin/bash
# check.sh : 플러그인이 관리하는 규칙과 지침을 모두 찾아, 프로젝트에 들인 것과 쓰지 않고 견준다.
#
# 목적
#   스킬 /h2:check가 규칙과 지침을 견주려고 실행하는 하나뿐인 스크립트다.
#   플러그인의 rule/ 아래의 규칙과 instruction/ 아래의 원문을 모두 찾아 하나마다 견준 결과를 내거나,
#   가리킨 규칙이나 지침 하나의 차이를 찍는다. 아무것도 쓰지 않는다.
#
# 역할
#   이 스크립트는 Claude가 하는 일 (/h2:check가 견준 결과를 읽어 사용자에게 알리는 일)의 기초다.
#   이 스크립트가 하는 것은 견줄 것을 찾고, 형식에 맞는 이름만 골라, 쌍인 스킬의 스크립트에 넘기는 일뿐이다.
#   하나를 견주는 일과 차이를 찍는 일, 인자와 경로의 깊은 검사는 쌍인 스킬의 스크립트에 맡긴다.
#     규칙 : 이 파일에서 ../../rule_overwrite/scripts/overwrite.sh
#     지침 : 이 파일에서 ../../instruction_overwrite/scripts/overwrite.sh
#   쌍인 스킬의 스크립트에 넘기는 플래그는 이 파일에 글자 그대로 적힌 --compare와 --diff뿐이다.
#   받은 값을 플래그로 넘기지 않고, 쓰는 플래그를 넘기는 코드가 없다.
#
# 인자
#   bash check.sh all {플러그인의 루트} {프로젝트의 루트} {플러그인}
#   bash check.sh diff {플러그인의 루트} {프로젝트의 루트} {플러그인} {rule | instruction} {경로}
#   all  : 모두 견주는 방식. 견줄 것마다 쌍인 스킬의 스크립트를 --compare로 실행한다.
#   diff : 차이를 찍는 방식. 종류 (rule이나 instruction)에 맞는 쌍인 스킬의 스크립트를 --diff로 실행한다.
#   플러그인의 루트 : 규칙과 원문이 든 플러그인의 디렉토리. /로 시작한다.
#   프로젝트의 루트 : 견줄 프로젝트의 디렉토리. /로 시작한다.
#   플러그인        : 플러그인의 이름. 예 : h2
#   경로            : diff에서만 받는다. 규칙이면 rule/ 아래의 경로 (예 : markdown.md),
#                     지침이면 instruction/ 아래의 디렉토리 경로 (예 : doc/adr). 형식은 쌍인 스킬의 스크립트가 가린다.
#   인자의 수는 방식마다 정확히 맞아야 한다. 남는 인자가 있으면 거부한다.
#
# 견줄 것을 찾는 방법 (all)
#   규칙 : rule/ 아래의 보통 파일 가운데 이름이 .md로 끝나는 것. rule/에서 본 경로가 규칙의 스크립트가 받는 형식
#          (조각마다 영어 소문자, 숫자, _로 시작하고 영어 소문자, 숫자, _, -, .만 쓰며 .md로 끝난다)에 맞아야 견준다.
#          .md로 끝나지 않는 파일은 규칙이 아니라서 세지 않는다.
#   지침 : instruction/ 아래에서 이름이 CLAUDE.md인 보통 파일이 든 디렉토리. instruction/에서 본 디렉토리의 경로가
#          지침의 스크립트가 받는 형식 (조각마다 영문자, 숫자, _로 시작하고 영문자, 숫자, _, -, .만 쓰며 --가 없다)에 맞아야 견준다.
#          instruction/ 바로 아래의 CLAUDE.md는 경로가 비어 형식에 맞지 않는다.
#   형식에 맞지 않는 것은 견주지 않고 그 수만 낸다. 그 이름은 표준 출력과 표준 오류에 옮기지 않는다.
#   심볼릭 링크는 따라가지 않는다. rule/, instruction/과 그 아래에서 만난 심볼릭 링크는 그 수만 낸다.
#   rule/이나 instruction/이 없거나 디렉토리가 아니면 그 종류에 견줄 것이 없다. 오류가 아니다.
#   견줄 것의 수 (형식에 맞는 규칙과 지침의 합)가 MAX_ITEMS를 넘으면 하나도 견주지 않는다.
#
# 출력
#   all이 성공하면 표준 출력에 먼저 "{이름}: {값}"의 네 줄을 이 차례로 적는다.
#     rules: {견줄 규칙의 수}
#     instructions: {견줄 지침의 수}
#     invalid-names: {형식에 맞지 않아 견주지 않은 것의 수}
#     skipped-symlinks: {따라가지 않은 심볼릭 링크의 수}
#   견줄 것의 수가 상한을 넘으면 그 뒤에 "limit-exceeded: {견줄 것의 수} > {상한}" 한 줄만 적고 끝낸다.
#   넘지 않으면 견줄 것마다 묶음 하나를 적는다. 규칙을 경로의 차례로 모두 적은 뒤 지침을 경로의 차례로 적는다.
#     begin: {rule | instruction} {경로}
#     {쌍인 스킬의 스크립트가 --compare로 낸 표준 출력의 줄. 바꾸지 않고 그대로}
#     end: {rule | instruction} {경로}
#   쌍인 스킬의 스크립트가 0이 아닌 값으로 끝나 견주지 못했으면, begin과 end 사이에 다음을 적는다.
#     compare-failed: {쌍인 스킬의 스크립트의 종료 코드}
#     compare-error: {그 스크립트의 표준 오류의 줄}   (MAX_ERROR_LINES 줄까지, 줄마다 MAX_ERROR_CHARS 바이트까지,
#                                                    제어 문자는 ?로 바꾼다)
#   diff는 쌍인 스킬의 스크립트의 표준 출력, 표준 오류를 그대로 낸다. 무엇이 나오는지는 그 스크립트의 머리 주석의 --diff에 있다.
#   방식이나 인자가 틀렸거나, 쌍인 스킬의 스크립트가 없거나 읽을 수 없으면 표준 출력에는 적지 않고,
#   까닭을 표준 오류에 "error: "로 시작하는 한 줄로 적는다. 받은 값과 절대 경로는 옮기지 않는다.
#
# 종료 코드
#   all
#     0 : 끝까지 실행했다. 견주지 못한 것이 있어도, 상한을 넘었어도 0이다.
#     1 : 쌍인 스킬의 스크립트가 없거나 읽을 수 없다. 아무것도 견주지 않았다.
#     2 : 방식, 인자의 수, 플러그인의 루트나 프로젝트의 루트, 플러그인의 이름이 틀렸다. 아무것도 실행하지 않았다.
#   diff
#     쌍인 스킬의 스크립트를 실행했으면 그 스크립트의 종료 코드를 그대로 낸다.
#     1 : 쌍인 스킬의 스크립트가 없거나 읽을 수 없다. 아무것도 실행하지 않았다.
#     2 : 방식, 인자의 수, 종류가 틀렸다. 아무것도 실행하지 않았다.
#
# 바깥 명령은 bash, find, sort만 쓴다. bash 3.2에서 돈다.

set -u
# 글자의 범위 ([a-z] 등)가 ASCII 밖의 글자를 받지 않게 하고, sort가 바이트의 차례로 늘어놓게 한다.
export LC_ALL=C

# 견줄 것의 수의 상한. sdd는 규칙 다섯과 원문 넷을 둔다. 그보다 훨씬 커서 정상인 플러그인은 걸리지 않는다.
readonly MAX_ITEMS=200
# 견주지 못한 것마다 옮기는 쌍인 스킬의 스크립트의 표준 오류의 줄 수와 줄 하나의 바이트 수의 상한.
readonly MAX_ERROR_LINES=5
readonly MAX_ERROR_CHARS=400

# 이름의 형식. 모두 ^와 $로 값 전체를 묶는다. =~의 오른쪽에서는 따옴표 없이 풀어야 정규식으로 읽힌다.
# 쌍인 스킬의 스크립트의 정규식과 같다. 그 스크립트가 받지 않을 이름을 견줄 것으로 세지 않으려는 것이다.
readonly RE_PLUGIN='^[a-z0-9][a-z0-9_-]*$'
readonly RE_RULE_PATH='^([a-z0-9_][a-z0-9_.-]*/)*[a-z0-9_][a-z0-9_.-]*\.md$'
readonly RE_INSTRUCTION_PATH='^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$'
readonly RE_ABSOLUTE='^/.*$'

readonly USAGE='usage: check.sh all PLUGIN_ROOT PROJECT_ROOT PLUGIN | check.sh diff PLUGIN_ROOT PROJECT_ROOT PLUGIN {rule | instruction} PATH'

# fail {종료 코드} {메시지} : 까닭을 표준 오류에 적고 끝낸다.
fail() {
    printf 'error: %s\n' "$2" >&2
    exit "$1"
}

# 쌍인 스킬의 스크립트는 이 파일의 자리에서 찾는다. 세 스킬은 같은 플러그인의 skills/ 아래에 나란히 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    script_dir=${BASH_SOURCE[0]%/*}
else
    script_dir=.
fi
readonly RULE_SCRIPT=$script_dir/../../rule_overwrite/scripts/overwrite.sh
readonly INSTRUCTION_SCRIPT=$script_dir/../../instruction_overwrite/scripts/overwrite.sh

# require_script {스크립트} {스킬의 이름} : 쌍인 스킬의 스크립트가 있고 읽을 수 있는지 본다.
#   읽을 수 없으면 bash가 절대 경로를 실은 오류 글을 내므로, 먼저 가려 경로 없이 끝낸다.
require_script() {
    if [ ! -f "$1" ]; then
        fail 1 "the script of $2 is not found next to this skill"
    fi
    if [ ! -r "$1" ]; then
        fail 1 "the script of $2 is not readable"
    fi
}

# ============================================================
# 차이를 찍는 방식
# ============================================================

# run_diff {플러그인의 루트} {프로젝트의 루트} {플러그인} {종류} {경로}
#   종류를 여기 적힌 스크립트로 바꾸고, 그 스크립트로 바뀐다. 받은 글은 플래그가 되지 않는다.
run_diff() {
    local script
    case $4 in
        rule)
            require_script "$RULE_SCRIPT" /h2:rule_overwrite
            script=$RULE_SCRIPT
            ;;
        instruction)
            require_script "$INSTRUCTION_SCRIPT" /h2:instruction_overwrite
            script=$INSTRUCTION_SCRIPT
            ;;
        *) fail 2 'kind must be "rule" or "instruction"' ;;
    esac
    exec bash "$script" --diff "$1" "$2" "$3" "$5"
}

# ============================================================
# 모두 견주는 방식
# ============================================================

# 찾은 것. 형식에 맞는 경로만 담는다.
rule_paths=()
instruction_paths=()
invalid_count=0
symlink_count=0

# count_symlinks {디렉토리} : 디렉토리 아래의 심볼릭 링크를 세어 symlink_count에 더한다. 링크를 따라가지 않는다.
count_symlinks() {
    local found
    while IFS= read -r -d '' found; do
        symlink_count=$((symlink_count + 1))
    done < <(find "$1" -mindepth 1 -type l -print0 2> /dev/null)
}

# sorted_lines {줄...} : 받은 값을 바이트의 차례로 한 줄에 하나씩 찍는다. 값은 형식을 확인한 것이라 줄바꿈이 없다.
sorted_lines() {
    if [ "$#" -gt 0 ]; then
        printf '%s\n' "$@" | sort
    fi
}

# find_rules {플러그인의 루트} : rule/ 아래의 규칙을 찾아 rule_paths와 invalid_count에 담는다.
find_rules() {
    local base=$1/rule
    if [ -L "$base" ]; then
        symlink_count=$((symlink_count + 1))
        return 0
    fi
    if ! [ -d "$base" ]; then
        return 0
    fi
    count_symlinks "$base"
    local found rel
    while IFS= read -r -d '' found; do
        rel=${found#"$base/"}
        if [[ $rel =~ $RE_RULE_PATH ]]; then
            rule_paths+=("$rel")
        else
            invalid_count=$((invalid_count + 1))
        fi
    done < <(find "$base" -mindepth 1 -type f -name '*.md' -print0 2> /dev/null)
}

# find_instructions {플러그인의 루트} : instruction/ 아래의 원문을 찾아 instruction_paths와 invalid_count에 담는다.
find_instructions() {
    local base=$1/instruction
    if [ -L "$base" ]; then
        symlink_count=$((symlink_count + 1))
        return 0
    fi
    if ! [ -d "$base" ]; then
        return 0
    fi
    count_symlinks "$base"
    local found rel
    while IFS= read -r -d '' found; do
        rel=${found#"$base/"}
        if [ "$rel" = CLAUDE.md ]; then
            rel=''
        else
            rel=${rel%/CLAUDE.md}
        fi
        if [[ $rel =~ $RE_INSTRUCTION_PATH ]] && [[ $rel != *--* ]]; then
            instruction_paths+=("$rel")
        else
            invalid_count=$((invalid_count + 1))
        fi
    done < <(find "$base" -mindepth 1 -type f -name CLAUDE.md -print0 2> /dev/null)
}

# compare_one {스크립트} {종류} {플러그인의 루트} {프로젝트의 루트} {플러그인} {경로}
#   쌍인 스킬의 스크립트를 --compare로 실행해 그 표준 출력을 그대로 묶음 안에 적는다.
#   실패하면 종료 코드와 표준 오류의 줄을 묶음 안에 적고, 다음 것으로 넘어간다.
#   표준 출력은 그대로 이 스크립트의 표준 출력으로 흐르고, 표준 오류만 받아 둔다. 임시 파일을 쓰지 않는다.
compare_one() {
    local script=$1 kind=$2 path=$6
    local err code line count=0
    printf 'begin: %s %s\n' "$kind" "$path"
    { err=$(bash "$script" --compare "$3" "$4" "$5" "$path" 2>&1 1>&3 3>&-); } 3>&1
    code=$?
    if [ "$code" -ne 0 ]; then
        printf 'compare-failed: %d\n' "$code"
        # 오류 글이 비었으면 빈 compare-error 줄을 내지 않는다.
        [ -n "$err" ] && while IFS= read -r line && [ "$count" -lt "$MAX_ERROR_LINES" ]; do
            line=${line//[[:cntrl:]]/?}
            printf 'compare-error: %s\n' "${line:0:MAX_ERROR_CHARS}"
            count=$((count + 1))
        done <<< "$err"
    fi
    printf 'end: %s %s\n' "$kind" "$path"
}

# run_all {플러그인의 루트} {프로젝트의 루트} {플러그인}
run_all() {
    local plugin_root=$1 project_root=$2 plugin=$3
    if ! [[ $plugin_root =~ $RE_ABSOLUTE ]] || ! [ -d "$plugin_root" ]; then
        fail 2 'plugin root is not an absolute path to a directory'
    fi
    if ! [[ $project_root =~ $RE_ABSOLUTE ]] || ! [ -d "$project_root" ]; then
        fail 2 'project root is not an absolute path to a directory'
    fi
    if ! [[ $plugin =~ $RE_PLUGIN ]]; then
        fail 2 'invalid plugin name: start with a lowercase letter or digit, then use only lowercase letters, digits, "_" and "-"'
    fi
    require_script "$RULE_SCRIPT" /h2:rule_overwrite
    require_script "$INSTRUCTION_SCRIPT" /h2:instruction_overwrite

    find_rules "$plugin_root"
    find_instructions "$plugin_root"

    local total=$((${#rule_paths[@]} + ${#instruction_paths[@]}))
    printf 'rules: %d\n' "${#rule_paths[@]}"
    printf 'instructions: %d\n' "${#instruction_paths[@]}"
    printf 'invalid-names: %d\n' "$invalid_count"
    printf 'skipped-symlinks: %d\n' "$symlink_count"
    # 앞의 일부만 견주면 견주지 않은 것을 같다고 읽을 수 있어서, 넘으면 하나도 견주지 않는다.
    if [ "$total" -gt "$MAX_ITEMS" ]; then
        printf 'limit-exceeded: %d > %d\n' "$total" "$MAX_ITEMS"
        return 0
    fi

    # 빈 배열을 "${a[@]}"로 풀면 bash 3.2의 set -u가 오류를 내므로, 수를 먼저 본다.
    local path
    if [ "${#rule_paths[@]}" -gt 0 ]; then
        while IFS= read -r path; do
            compare_one "$RULE_SCRIPT" rule "$plugin_root" "$project_root" "$plugin" "$path"
        done < <(sorted_lines "${rule_paths[@]}")
    fi
    if [ "${#instruction_paths[@]}" -gt 0 ]; then
        while IFS= read -r path; do
            compare_one "$INSTRUCTION_SCRIPT" instruction "$plugin_root" "$project_root" "$plugin" "$path"
        done < <(sorted_lines "${instruction_paths[@]}")
    fi
    return 0
}

# ============================================================
# 방식을 가린다
# ============================================================

# 방식은 받은 글이 아니라 여기 적힌 글과 견주어 가린다. 맞지 않으면 아무것도 실행하지 않는다.
mode=''
if [ "$#" -gt 0 ]; then
    mode=$1
    shift
fi
case $mode in
    all)
        if [ "$#" -ne 3 ]; then
            fail 2 "$USAGE"
        fi
        run_all "$1" "$2" "$3"
        exit 0
        ;;
    diff)
        if [ "$#" -ne 5 ]; then
            fail 2 "$USAGE"
        fi
        run_diff "$1" "$2" "$3" "$4" "$5"
        ;;
    *) fail 2 "$USAGE" ;;
esac
