#!/bin/bash
# check_test.sh : check.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#
# 실행
#   bash h2/skills/check/scripts/check_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#
# 확인하는 것
#   1. 모두 견주는 방식 (all)이 규칙과 지침을 하위 디렉토리까지 모두 찾고, 하나마다 묶음을 낸다.
#   2. 묶음 안의 줄은 같은 입력에서 쌍인 스킬의 스크립트가 --compare로 낸 줄과 같다.
#   3. 견주지 못한 것은 견주지 못한 것으로 나오고, 나머지는 견준다.
#   4. rule/이나 instruction/이 없어도 0으로 끝난다.
#   5. 형식에 맞지 않는 이름은 견주지 않고 그 수만 내며, 그 이름을 출력에 옮기지 않는다.
#   6. 심볼릭 링크를 따라가지 않는다.
#   7. 견줄 것이 상한을 넘으면 하나도 견주지 않는다.
#   8. 차이를 찍는 방식 (diff)의 출력이 쌍인 스킬의 스크립트의 --diff와 같다.
#   9. 방식을 받는 값이 all이나 diff가 아니면 아무것도 실행하지 않고 0이 아닌 값으로 끝난다.
#   10. 실행한 앞과 뒤에 파일이 바뀌지 않는다. 쌍인 스킬의 스크립트와 테스트도 바뀌지 않는다.
#   11. 머리 주석에 목적, 역할, 인자, 출력, 종료 코드, 바깥 명령이 있다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 플러그인 (plugins/other), 프로젝트 (project),
#   홈 (home), 스크립트의 임시 디렉토리 (tmp)를 새로 만든다.
#   쌍인 스킬의 스크립트가 무엇을 받았는지 보는 경우는 check.sh의 사본과 가짜 쌍인 스크립트 둘을 둔 skills를
#   경우의 디렉토리에 만든다. 그 밖에는 쓰지 않고, 끝날 때 trap으로 지운다.
#
# 경우는 함수 하나 (test_로 시작)이거나, 방식을 받는 값처럼 표로 도는 것이다.
# 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

set -u
export LC_ALL=C

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/h2/skills/check/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../../../.." || exit 1
else
    cd -- ../../../.. || exit 1
fi
readonly SCRIPT=$PWD/h2/skills/check/scripts/check.sh
readonly RULE_PAIRED=$PWD/h2/skills/rule_overwrite/scripts/overwrite.sh
readonly INSTRUCTION_PAIRED=$PWD/h2/skills/instruction_overwrite/scripts/overwrite.sh

work=$(mktemp -d) || exit 1
trap 'rm -rf -- "$work"' EXIT

# ============================================================
# 도구
# ============================================================

# 지금 경우의 자리. new_case가 정한다.
case_dir=''
plugin_root=''
project=''
home_dir=''
tmp_dir=''
# 마지막 실행의 결과. run이 check.sh의 것을, run_paired가 쌍인 스킬의 스크립트의 것을 담는다.
status=0
out=''
err=''
paired_status=0
paired_out=''
paired_err=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''

# new_case {이름} : 경우의 디렉토리와 픽스처를 새로 만든다.
#   플러그인 other (버전 1.2.3)와 빈 프로젝트를 둔다. rule/과 instruction/은 만들지 않는다.
new_case() {
    case_dir=$work/$1
    plugin_root=$case_dir/plugins/other
    project=$case_dir/project
    home_dir=$case_dir/home
    tmp_dir=$case_dir/tmp
    mkdir -p -- "$plugin_root/.claude-plugin" "$project" "$home_dir" "$tmp_dir"
    printf '{\n    "name": "other",\n    "version": "1.2.3"\n}\n' > "$plugin_root/.claude-plugin/plugin.json"
}

# write_rule {rule/ 아래의 경로} {내용} : 규칙을 printf '%s'로 쓴다.
write_rule() {
    mkdir -p -- "$plugin_root/rule/$(dirname -- "$1")"
    printf '%s' "$2" > "$plugin_root/rule/$1"
}

# write_instruction {instruction/ 아래의 디렉토리} {내용} : 원문을 printf '%s'로 쓴다.
write_instruction() {
    mkdir -p -- "$plugin_root/instruction/$1"
    printf '%s' "$2" > "$plugin_root/instruction/$1/CLAUDE.md"
}

# install {rule | instruction} {경로} : 쌍인 스킬의 스크립트로 들인다. 들이지 못하면 1을 돌려준다.
install() {
    local script=$RULE_PAIRED
    if [ "$1" = instruction ]; then
        script=$INSTRUCTION_PAIRED
    fi
    HOME=$home_dir TMPDIR=$tmp_dir bash "$script" --write "$plugin_root" "$project" other "$2" > /dev/null 2>&1
    expect "install of $1 $2 exits 0" [ "$?" -eq 0 ] || return 1
}

# run_script {스크립트} {출력 파일의 머리} {인자...} : 스크립트를 실행하고 종료 코드를 last_status에 담는다.
#   HOME은 경우의 홈으로, TMPDIR은 경우의 tmp로 둔다. 진짜 홈과 임시 디렉토리를 건드리지 않는다.
last_status=0
run_script() {
    local script=$1
    local prefix=$2
    shift 2
    HOME=$home_dir TMPDIR=$tmp_dir bash "$script" "$@" > "$case_dir/$prefix.out" 2> "$case_dir/$prefix.err"
    last_status=$?
}

# run {인자...} : check.sh를 실행하고 status, out, err에 담는다.
run() {
    run_script "$SCRIPT" run "$@"
    status=$last_status
    out=$(< "$case_dir/run.out")
    err=$(< "$case_dir/run.err")
}

# run_all : 지금 경우의 플러그인과 프로젝트로 모두 견주는 방식을 실행한다.
run_all() {
    run all "$plugin_root" "$project" other
}

# run_paired {스크립트} {인자...} : 쌍인 스킬의 스크립트를 실행하고 paired_status, paired_out, paired_err에 담는다.
run_paired() {
    local script=$1
    shift
    run_script "$script" paired "$@"
    paired_status=$last_status
    paired_out=$(< "$case_dir/paired.out")
    paired_err=$(< "$case_dir/paired.err")
}

# snapshot : 경우의 디렉토리 아래의 모든 이름, 링크의 대상, 파일의 내용의 체크섬을 찍는다.
#   테스트가 쓴 출력 파일 (*.out, *.err)과 가짜 스크립트의 기록 (calls)은 뺀다.
snapshot() {
    (
        cd -- "$case_dir" || exit 1
        find . \( -name '*.out' -o -name '*.err' -o -name calls \) -prune -o -print | LC_ALL=C sort
        find . \( -name '*.out' -o -name '*.err' -o -name calls \) -prune -o -type l -exec ls -l {} + | awk '{ print $(NF - 2), $NF }' | LC_ALL=C sort
        find . \( -name '*.out' -o -name '*.err' -o -name calls \) -prune -o -type f -exec cksum {} + | LC_ALL=C sort
    )
}

# expect {설명} {명령...} : 명령이 실패하면 설명을 reason에 담고 1을 돌려준다.
expect() {
    local what=$1
    shift
    if "$@"; then
        return 0
    fi
    reason=$what
    return 1
}

# contains {글} {찾을 글}
contains() {
    [[ $1 == *"$2"* ]]
}

# lacks {글} {찾을 글} : 글에 찾을 글이 없다.
lacks() {
    [[ $1 != *"$2"* ]]
}

# is_one_error_line {글} : "error: "로 시작하는 한 줄이다.
is_one_error_line() {
    [[ $1 == 'error: '* && $1 != *$'\n'* ]]
}

# tmp_is_empty : 스크립트의 임시 디렉토리 (TMPDIR)에 남은 것이 없다.
tmp_is_empty() {
    [ -z "$(ls -A -- "$tmp_dir")" ]
}

# line_of {이름} : 출력의 앞에서 처음 나오는 "{이름}: " 줄의 값.
line_of() {
    local line
    while IFS= read -r line; do
        if [[ $line == "$1: "* ]]; then
            printf '%s' "${line#"$1: "}"
            return 0
        fi
    done <<< "$out"
    return 1
}

# block_of {종류} {경로} : 출력에서 "begin: {종류} {경로}"와 "end: {종류} {경로}" 사이의 줄. 묶음이 없으면 1을 돌려준다.
block_of() {
    local line inside=no found=no body=''
    while IFS= read -r line; do
        if [ "$inside" = yes ]; then
            if [ "$line" = "end: $1 $2" ]; then
                found=yes
                break
            fi
            body=$body$line$'\n'
        elif [ "$line" = "begin: $1 $2" ]; then
            inside=yes
        fi
    done <<< "$out"
    [ "$found" = yes ] || return 1
    printf '%s' "${body%$'\n'}"
}

# begin_count : 출력의 묶음의 수.
begin_count() {
    local line n=0
    while IFS= read -r line; do
        if [[ $line == 'begin: '* ]]; then
            n=$((n + 1))
        fi
    done <<< "$out"
    printf '%d' "$n"
}

# result_of {종류} {경로} : 그 묶음의 result 줄의 값.
result_of() {
    local block line
    block=$(block_of "$1" "$2") || return 1
    while IFS= read -r line; do
        if [[ $line == 'result: '* ]]; then
            printf '%s' "${line#result: }"
            return 0
        fi
    done <<< "$block"
    return 1
}

# block_is_paired_compare {종류} {경로} : 그 묶음의 줄이 쌍인 스킬의 스크립트의 --compare가 낸 표준 출력과 같다.
block_is_paired_compare() {
    local script=$RULE_PAIRED block
    if [ "$1" = instruction ]; then
        script=$INSTRUCTION_PAIRED
    fi
    block=$(block_of "$1" "$2")
    expect "there is a block for $1 $2" [ "$?" -eq 0 ] || return 1
    run_paired "$script" --compare "$plugin_root" "$project" other "$2"
    expect "the paired --compare for $1 $2 exits 0 (got $paired_status)" [ "$paired_status" -eq 0 ] || return 1
    expect "block of $1 $2 is the paired --compare output (expected: $paired_out, got: $block)" [ "$block" = "$paired_out" ] || return 1
}

# run_all_unchanged : 모두 견주는 방식을 실행하고, 경우의 디렉토리가 바뀌지 않았고 0으로 끝났는지 본다.
run_all_unchanged() {
    local before
    before=$(snapshot)
    run_all
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
    expect "exit status is 0 (got $status, stderr: $err)" [ "$status" -eq 0 ] || return 1
}

# ============================================================
# 모두 견주는 방식
# ============================================================

test_all_two_rules_and_two_instructions() {
    # GIVEN 규칙 둘과 원문 둘을 둔 플러그인과, 그 가운데 규칙 하나와 원문 하나를 들인 프로젝트
    new_case all_two_rules_and_two_instructions
    write_rule alpha.md $'alpha\n'
    write_rule beta.md $'beta\n'
    write_instruction doc $'doc rule\n'
    write_instruction guide $'guide rule\n'
    install rule alpha.md || return 1
    install instruction doc || return 1
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 넷의 묶음이 저마다 있고, 묶음의 머리가 종류와 경로를 말한다
    expect "rules is 2 (got: $out)" [ "$(line_of rules)" = 2 ] || return 1
    expect "instructions is 2 (got: $out)" [ "$(line_of instructions)" = 2 ] || return 1
    expect "there are four blocks (got: $out)" [ "$(begin_count)" = 4 ] || return 1
    expect "alpha.md is unchanged (got: $out)" [ "$(result_of rule alpha.md)" = unchanged ] || return 1
    expect "beta.md is missing (got: $out)" [ "$(result_of rule beta.md)" = missing ] || return 1
    expect "doc is unchanged (got: $out)" [ "$(result_of instruction doc)" = unchanged ] || return 1
    expect "guide is check-created (got: $out)" [ "$(result_of instruction guide)" = check-created ] || return 1
}

test_all_nested_paths() {
    # GIVEN 하위 디렉토리의 규칙과 깊은 경로의 원문을 둔 플러그인
    new_case all_nested_paths
    write_rule sub/a.md $'nested rule\n'
    write_instruction doc/adr $'deep instruction\n'
    install rule sub/a.md || return 1
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 둘 다 찾아 견준다
    expect "sub/a.md is unchanged (got: $out)" [ "$(result_of rule sub/a.md)" = unchanged ] || return 1
    expect "doc/adr is check-created (got: $out)" [ "$(result_of instruction doc/adr)" = check-created ] || return 1
}

test_all_blocks_equal_paired_compare() {
    # GIVEN 규칙과 원문을 들인 뒤 저마다 고친 프로젝트
    new_case all_blocks_equal_paired_compare
    write_rule sub/a.md $'---\ndescription: x\n---\nbody\n'
    write_rule b.md $'body\n'
    write_instruction doc/adr $'deep instruction\n'
    write_instruction top $'top instruction\n'
    install rule sub/a.md || return 1
    install rule b.md || return 1
    install instruction doc/adr || return 1
    printf 'added by project\n' >> "$project/.claude/rules/other/b.md"
    write_instruction top $'top instruction changed\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 묶음마다의 줄이 쌍인 스킬의 스크립트의 --compare와 같다
    block_is_paired_compare rule sub/a.md || return 1
    block_is_paired_compare rule b.md || return 1
    block_is_paired_compare instruction doc/adr || return 1
    block_is_paired_compare instruction top || return 1
}

test_all_states_in_one_run() {
    # GIVEN 들인 규칙이 없는 것, 같은 것, 플러그인만 고친 것, 프로젝트만 고친 것을 함께 둔 플러그인과 프로젝트
    new_case all_states_in_one_run
    write_rule missing.md $'missing\n'
    write_rule same.md $'same\n'
    write_rule plugin.md $'plugin\n'
    write_rule project.md $'project\n'
    install rule same.md || return 1
    install rule plugin.md || return 1
    install rule project.md || return 1
    write_rule plugin.md $'plugin\nnew line by plugin\n'
    printf 'added by project\n' >> "$project/.claude/rules/other/project.md"
    # 지침도 같은 넷을 둔다
    write_instruction i_missing $'missing\n'
    write_instruction i_same $'same\n'
    write_instruction i_plugin $'plugin\n'
    write_instruction i_project $'project\n'
    install instruction i_same || return 1
    install instruction i_plugin || return 1
    install instruction i_project || return 1
    write_instruction i_plugin $'plugin changed\n'
    # 구역 밖에 더한 줄은 견주지 않으므로, 구역 안의 원문의 줄을 고친다
    local target
    target=$(< "$project/i_project/CLAUDE.md")
    printf '%s\n' "${target/$'\nproject\n'/$'\nproject changed by project\n'}" > "$project/i_project/CLAUDE.md"
    # WHEN 모두 견주는 방식으로 한 번 실행하면
    run_all_unchanged || return 1
    # THEN 저마다 맞는 결과가 나온다
    expect "missing.md is missing (got: $out)" [ "$(result_of rule missing.md)" = missing ] || return 1
    expect "same.md is unchanged (got: $out)" [ "$(result_of rule same.md)" = unchanged ] || return 1
    expect "plugin.md is plugin-modified (got: $out)" [ "$(result_of rule plugin.md)" = plugin-modified ] || return 1
    expect "project.md is project-modified (got: $out)" [ "$(result_of rule project.md)" = project-modified ] || return 1
    expect "i_missing is check-created (got: $out)" [ "$(result_of instruction i_missing)" = check-created ] || return 1
    expect "i_same is unchanged (got: $out)" [ "$(result_of instruction i_same)" = unchanged ] || return 1
    expect "i_plugin is check-updated (got: $out)" [ "$(result_of instruction i_plugin)" = check-updated ] || return 1
    expect "i_project is modified (got: $out)" [ "$(result_of instruction i_project)" = modified ] || return 1
}

test_all_continues_after_failure() {
    # GIVEN 표식이 깨진 들인 규칙 하나와, 바르게 들인 규칙 하나와 원문 하나
    new_case all_continues_after_failure
    write_rule broken.md $'---\ndescription: x\n---\nbody\n'
    write_rule good.md $'good\n'
    write_instruction doc $'doc\n'
    install rule broken.md || return 1
    install rule good.md || return 1
    install instruction doc || return 1
    printf '%s' $'---\ndescription: x\nsource:\n    plugin: "another"\n    path: "broken.md"\n    version: "1.2.3"\n    sha256: "'"$(printf '%064d' 0)"$'"\n---\nbody\n' \
        > "$project/.claude/rules/other/broken.md"
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 깨진 것은 견주지 못한 것으로, 나머지는 견준 결과로 나온다
    local block
    block=$(block_of rule broken.md)
    expect "there is a block for broken.md (got: $out)" [ "$?" -eq 0 ] || return 1
    expect "broken.md has compare-failed (got: $block)" contains "$block" 'compare-failed: ' || return 1
    expect "broken.md has an error line (got: $block)" contains "$block" 'compare-error: error: ' || return 1
    expect "broken.md has no result (got: $block)" lacks "$block" 'result: ' || return 1
    expect "good.md is unchanged (got: $out)" [ "$(result_of rule good.md)" = unchanged ] || return 1
    expect "doc is unchanged (got: $out)" [ "$(result_of instruction doc)" = unchanged ] || return 1
    expect "no absolute path in stdout" lacks "$out" "$case_dir" || return 1
}

test_all_without_rule_directory() {
    # GIVEN instruction/만 있는 플러그인
    new_case all_without_rule_directory
    write_instruction doc $'doc\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 규칙의 결과는 없고 지침의 결과는 있다
    expect "rules is 0 (got: $out)" [ "$(line_of rules)" = 0 ] || return 1
    expect "no rule block (got: $out)" lacks "$out" 'begin: rule ' || return 1
    expect "doc block exists (got: $out)" [ "$(result_of instruction doc)" = check-created ] || return 1
}

test_all_without_instruction_directory() {
    # GIVEN rule/만 있는 플러그인
    new_case all_without_instruction_directory
    write_rule a.md $'a\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 지침의 결과는 없고 규칙의 결과는 있다
    expect "instructions is 0 (got: $out)" [ "$(line_of instructions)" = 0 ] || return 1
    expect "no instruction block (got: $out)" lacks "$out" 'begin: instruction ' || return 1
    expect "a.md block exists (got: $out)" [ "$(result_of rule a.md)" = missing ] || return 1
}

test_all_without_both_directories() {
    # GIVEN rule/도 instruction/도 없는 플러그인
    new_case all_without_both_directories
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 결과가 없다
    expect "rules is 0 (got: $out)" [ "$(line_of rules)" = 0 ] || return 1
    expect "instructions is 0 (got: $out)" [ "$(line_of instructions)" = 0 ] || return 1
    expect "no block (got: $out)" [ "$(begin_count)" = 0 ] || return 1
    expect "stderr is empty (got: $err)" [ -z "$err" ] || return 1
}

test_all_invalid_names() {
    # GIVEN 대문자가 든 규칙, 공백이 든 규칙, 공백이 든 원문의 디렉토리, instruction/ 바로 아래의 원문, 맞는 규칙 하나
    new_case all_invalid_names
    write_rule Upper.md $'upper\n'
    write_rule 'space name.md' $'space\n'
    write_rule good.md $'good\n'
    write_instruction 'Bad Dir' $'bad\n'
    printf 'top\n' > "$plugin_root/instruction/CLAUDE.md"
    # 줄바꿈이 든 규칙, -로 시작하는 규칙, 줄바꿈이 든 디렉토리의 원문
    write_rule $'new\nline.md' $'newline\n'
    write_rule -x.md $'dash\n'
    write_instruction $'nl\ndir' $'newline dir\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 맞는 것만 견주고, 맞지 않는 것의 수가 있고, 그 이름은 출력에 없다
    expect "invalid-names is 7 (got: $out)" [ "$(line_of invalid-names)" = 7 ] || return 1
    expect "rules is 1 (got: $out)" [ "$(line_of rules)" = 1 ] || return 1
    expect "instructions is 0 (got: $out)" [ "$(line_of instructions)" = 0 ] || return 1
    expect "good.md is compared (got: $out)" [ "$(result_of rule good.md)" = missing ] || return 1
    local name
    for name in Upper 'space name' 'Bad Dir' $'new\nline' -x.md $'nl\ndir'; do
        expect "stdout lacks $name (got: $out)" lacks "$out" "$name" || return 1
        expect "stderr lacks $name (got: $err)" lacks "$err" "$name" || return 1
    done
}

test_all_does_not_follow_symlinks() {
    # GIVEN rule/과 instruction/ 아래에 플러그인 밖을 가리키는 심볼릭 링크 셋
    new_case all_does_not_follow_symlinks
    write_rule good.md $'good\n'
    mkdir -p -- "$case_dir/outside/dir" "$case_dir/outside/inst"
    printf 'outside\n' > "$case_dir/outside/file.md"
    printf 'outside\n' > "$case_dir/outside/dir/x.md"
    printf 'outside\n' > "$case_dir/outside/inst/CLAUDE.md"
    mkdir -p -- "$plugin_root/instruction"
    ln -s "$case_dir/outside/file.md" "$plugin_root/rule/link.md"
    ln -s "$case_dir/outside/dir" "$plugin_root/rule/linkdir"
    ln -s "$case_dir/outside/inst" "$plugin_root/instruction/linked"
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 링크를 따라가지 않고 그 수만 낸다
    expect "skipped-symlinks is 3 (got: $out)" [ "$(line_of skipped-symlinks)" = 3 ] || return 1
    expect "rules is 1 (got: $out)" [ "$(line_of rules)" = 1 ] || return 1
    expect "instructions is 0 (got: $out)" [ "$(line_of instructions)" = 0 ] || return 1
    expect "link.md is not compared (got: $out)" lacks "$out" 'link.md' || return 1
    expect "linkdir is not compared (got: $out)" lacks "$out" 'linkdir' || return 1
    expect "linked is not compared (got: $out)" lacks "$out" 'linked' || return 1
}

test_all_does_not_follow_symlinked_kind_directory() {
    # GIVEN rule/과 instruction/ 자체가 심볼릭 링크인 플러그인
    new_case all_does_not_follow_symlinked_kind_directory
    mkdir -p -- "$case_dir/outside/rule" "$case_dir/outside/instruction/doc"
    printf 'outside\n' > "$case_dir/outside/rule/a.md"
    printf 'outside\n' > "$case_dir/outside/instruction/doc/CLAUDE.md"
    ln -s "$case_dir/outside/rule" "$plugin_root/rule"
    ln -s "$case_dir/outside/instruction" "$plugin_root/instruction"
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 아무것도 견주지 않고 링크 둘을 센다
    expect "skipped-symlinks is 2 (got: $out)" [ "$(line_of skipped-symlinks)" = 2 ] || return 1
    expect "no block (got: $out)" [ "$(begin_count)" = 0 ] || return 1
}

test_all_limit_exceeded() {
    # GIVEN 상한 (200)을 넘는 규칙 201개
    new_case all_limit_exceeded
    mkdir -p -- "$plugin_root/rule"
    local i=0
    while [ "$i" -lt 201 ]; do
        printf 'r\n' > "$plugin_root/rule/r$i.md"
        i=$((i + 1))
    done
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 넘었다는 줄이 있고 견준 결과는 하나도 없다
    expect "limit-exceeded line exists (got: $out)" contains "$out" 'limit-exceeded: 201 > 200' || return 1
    expect "no block (got: $out)" [ "$(begin_count)" = 0 ] || return 1
}

test_all_at_limit() {
    # GIVEN 상한과 같은 수의 견줄 것 (규칙 199개와 원문 하나)
    new_case all_at_limit
    mkdir -p -- "$plugin_root/rule"
    local i=0
    while [ "$i" -lt 199 ]; do
        printf 'r\n' > "$plugin_root/rule/r$i.md"
        i=$((i + 1))
    done
    write_instruction doc $'doc\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_all_unchanged || return 1
    # THEN 모두 견준다
    expect "no limit-exceeded line" lacks "$out" 'limit-exceeded' || return 1
    expect "there are 200 blocks (got: $(begin_count))" [ "$(begin_count)" = 200 ] || return 1
}

test_all_rejects_bad_roots() {
    # GIVEN 상대 경로인 플러그인의 루트, 없는 프로젝트의 루트, 형식에 맞지 않는 플러그인의 이름
    new_case all_rejects_bad_roots
    write_rule a.md $'a\n'
    local before
    before=$(snapshot)
    # WHEN 저마다 실행하면 THEN 2로 끝나고, 표준 출력이 비었고, 오류 글은 한 줄이며 받은 값을 옮기지 않는다
    run all plugins/other "$project" other
    expect "relative plugin root exits 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    run all "$plugin_root" "$case_dir/none" other
    expect "missing project root exits 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
    run all "$plugin_root" "$project" 'Bad Name'
    expect "bad plugin name exits 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect "stderr lacks the name (got: $err)" lacks "$err" 'Bad Name' || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
}

# ============================================================
# 차이를 찍는 방식
# ============================================================

# same_as_paired_diff {종류} {경로} : diff 방식과 쌍인 스킬의 스크립트의 --diff가 같은 것을 내고 아무것도 바꾸지 않는다.
same_as_paired_diff() {
    local script=$RULE_PAIRED before
    if [ "$1" = instruction ]; then
        script=$INSTRUCTION_PAIRED
    fi
    before=$(snapshot)
    run diff "$plugin_root" "$project" other "$1" "$2"
    expect "check.sh changed nothing under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
    run_paired "$script" --diff "$plugin_root" "$project" other "$2"
    expect "the paired script changed nothing" [ "$(snapshot)" = "$before" ] || return 1
    expect "exit status is the paired script's ($paired_status, got $status)" [ "$status" -eq "$paired_status" ] || return 1
    expect "stdout is the paired script's (expected: $paired_out, got: $out)" [ "$out" = "$paired_out" ] || return 1
    expect "stderr is the paired script's (expected: $paired_err, got: $err)" [ "$err" = "$paired_err" ] || return 1
}

test_diff_equals_paired_diff() {
    # GIVEN 프로젝트가 고친 규칙, 들이지 않은 규칙, 플러그인이 고친 원문, 들이지 않은 원문, 원문이 없는 경로
    new_case diff_equals_paired_diff
    write_rule sub/a.md $'body\n'
    write_rule b.md $'b\n'
    write_instruction doc/adr $'deep\n'
    write_instruction guide $'guide\n'
    install rule sub/a.md || return 1
    install instruction doc/adr || return 1
    printf 'added by project\n' >> "$project/.claude/rules/other/sub/a.md"
    write_instruction doc/adr $'deep changed\n'
    # WHEN 차이를 찍는 방식으로 저마다 실행하면 THEN 쌍인 스킬의 스크립트의 --diff와 같다
    same_as_paired_diff rule sub/a.md || return 1
    expect "rule diff mentions the added line (got: $out)" contains "$out" 'added by project' || return 1
    same_as_paired_diff rule b.md || return 1
    same_as_paired_diff instruction doc/adr || return 1
    expect "instruction diff mentions the change (got: $out)" contains "$out" 'deep changed' || return 1
    same_as_paired_diff instruction guide || return 1
    same_as_paired_diff rule none.md || return 1
    same_as_paired_diff rule ../b.md || return 1
}

# ============================================================
# 방식과 인자 (가짜 쌍인 스크립트)
# ============================================================

# fake_dir : 가짜 쌍인 스크립트를 둔 skills 디렉토리. make_fake가 정한다.
fake_dir=''

# make_fake {이름} : 경우의 디렉토리에 check.sh의 사본과, 받은 인자를 calls에 적는 가짜 쌍인 스크립트 둘을 둔다.
#   가짜는 이름 (rule이나 instruction)을 적은 뒤 받은 인자를 한 줄에 하나씩 적는다.
#   check.sh는 쌍인 스크립트를 자기 경로에서 상대 경로로 찾으므로 이 사본은 가짜를 실행한다.
make_fake() {
    new_case "$1"
    fake_dir=$case_dir/skills
    mkdir -p -- "$fake_dir/check/scripts" "$fake_dir/rule_overwrite/scripts" "$fake_dir/instruction_overwrite/scripts"
    cp -- "$SCRIPT" "$fake_dir/check/scripts/check.sh"
    local kind
    for kind in rule instruction; do
        printf '#!/bin/bash\nprintf "%%s\\n" %s "$@" >> "%s/calls"\nprintf "fake stdout\\n"\nprintf "fake stderr\\n" >&2\nexit 7\n' "$kind" "$case_dir" \
            > "$fake_dir/${kind}_overwrite/scripts/overwrite.sh"
    done
}

# run_fake {인자...} : check.sh의 사본을 실행한다.
run_fake() {
    run_script "$fake_dir/check/scripts/check.sh" run "$@"
    status=$last_status
    out=$(< "$case_dir/run.out")
    err=$(< "$case_dir/run.err")
}

# calls_of : 가짜가 받은 인자. 실행되지 않았으면 빈 글이다.
calls_of() {
    if [ -f "$case_dir/calls" ]; then
        cat -- "$case_dir/calls"
    fi
}

# bad_mode_case {이름} {방식을 받는 값} : 이 값으로는 아무것도 실행하지 않고 0이 아닌 값으로 끝난다.
bad_mode_case() {
    # GIVEN 가짜 쌍인 스크립트와 규칙 하나를 둔 플러그인
    make_fake "bad_mode_$1"
    write_rule a.md $'a\n'
    local before
    before=$(snapshot)
    # WHEN 방식을 받는 값을 이 값으로 주면
    run_fake "$2" "$plugin_root" "$project" other rule a.md
    # THEN 쌍인 스크립트는 실행되지 않고, 0이 아닌 값으로 끝나며, 표준 출력이 비었고, 표준 오류에 까닭이 있다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
}

# 이름, 방식을 받는 값. 두 칸씩 한 경우다.
bad_mode_table=(
    empty ''
    write write
    write_flag --write
    replace_modified_flag --replace-modified
    compare_flag --compare
    diff_flag --diff
    compare compare
    uppercase ALL
    trailing_space 'all '
    leading_space ' diff'
    newline $'diff\n'
    check check
    prefix al
)

# bad_args_case {이름} {인자...} : 방식은 맞지만 나머지 인자가 틀리면 아무것도 실행하지 않고 2로 끝난다.
#   인자의 PLUGIN_ROOT와 PROJECT는 경우의 플러그인의 루트와 프로젝트로 바꾼다.
bad_args_case() {
    # GIVEN 가짜 쌍인 스크립트와 규칙 하나를 둔 플러그인
    make_fake "bad_args_$1"
    write_rule a.md $'a\n'
    shift
    local args=() arg
    for arg in "$@"; do
        case $arg in
            PLUGIN_ROOT) args+=("$plugin_root") ;;
            PROJECT) args+=("$project") ;;
            *) args+=("$arg") ;;
        esac
    done
    # WHEN 이 인자로 실행하면
    run_fake "${args[@]}"
    # THEN 쌍인 스크립트는 실행되지 않고 2로 끝난다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
}

# 이름, 인자들. 경우마다 한 줄이고 인자는 공백으로 가른다 (인자에 공백이 없다).
bad_args_table=(
    'all_extra_write all PLUGIN_ROOT PROJECT other --write'
    'all_missing_plugin all PLUGIN_ROOT PROJECT'
    'diff_kind_write diff PLUGIN_ROOT PROJECT other --write a.md'
    'diff_kind_uppercase diff PLUGIN_ROOT PROJECT other RULE a.md'
    'diff_kind_flag diff PLUGIN_ROOT PROJECT other --compare a.md'
    'diff_extra_write diff PLUGIN_ROOT PROJECT other rule a.md --write'
    'diff_missing_path diff PLUGIN_ROOT PROJECT other rule'
    'no_mode PLUGIN_ROOT PROJECT other'
)

test_bad_mode_without_any_argument() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake bad_mode_without_any_argument
    # WHEN 인자 없이 실행하면
    run_fake
    # THEN 쌍인 스크립트는 실행되지 않고 0이 아닌 값으로 끝난다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
}

test_all_passes_only_compare_flag() {
    # GIVEN 가짜 쌍인 스크립트와 규칙 하나, 원문 하나를 둔 플러그인
    make_fake all_passes_only_compare_flag
    write_rule a.md $'a\n'
    write_instruction doc $'doc\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_fake all "$plugin_root" "$project" other
    # THEN 쌍인 스크립트 둘이 저마다 --compare와 네 값을 받고, 가짜가 실패한 것은 견주지 못한 것으로 나온다
    local expected
    expected=$(printf 'rule\n--compare\n%s\n%s\nother\na.md\ninstruction\n--compare\n%s\n%s\nother\ndoc' \
        "$plugin_root" "$project" "$plugin_root" "$project")
    expect "the paired scripts get --compare and four values (got: $(calls_of))" [ "$(calls_of)" = "$expected" ] || return 1
    expect "exit status is 0 (got $status)" [ "$status" -eq 0 ] || return 1
    local out_block
    out_block=$(block_of rule a.md)
    expect "rule block has the fake stdout and the failure (got: $out)" \
        [ "$out_block" = $'fake stdout\ncompare-failed: 7\ncompare-error: fake stderr' ] || return 1
    expect "stderr is empty (got: $err)" [ -z "$err" ] || return 1
}

test_all_failure_without_stderr() {
    # GIVEN 표준 출력과 표준 오류 없이 3으로 끝나는 가짜 규칙의 쌍인 스크립트와 규칙 하나
    make_fake all_failure_without_stderr
    printf '#!/bin/bash\nexit 3\n' > "$fake_dir/rule_overwrite/scripts/overwrite.sh"
    write_rule a.md $'a\n'
    # WHEN 모두 견주는 방식으로 실행하면
    run_fake all "$plugin_root" "$project" other
    # THEN 묶음에는 compare-failed 줄만 있고 빈 compare-error 줄이 없다
    local block
    block=$(block_of rule a.md)
    expect "exit status is 0 (got $status)" [ "$status" -eq 0 ] || return 1
    expect "rule block has only the failure line (got: $block)" [ "$block" = 'compare-failed: 3' ] || return 1
}

# diff_kind_case {종류} : diff 방식이 종류에 맞는 쌍인 스크립트에 --diff와 네 값만 넘기고, 그 출력과 종료 코드를 그대로 낸다.
diff_kind_case() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake "diff_kind_$1"
    # WHEN 차이를 찍는 방식으로 이 종류를 주면
    run_fake diff '/plugin root' /project other "$1" some/path
    # THEN 그 종류의 가짜가 --diff와 네 값을 받고, 그 표준 출력, 표준 오류, 종료 코드가 그대로 나온다
    local expected
    expected=$(printf '%s\n--diff\n/plugin root\n/project\nother\nsome/path' "$1")
    expect "the paired script gets --diff and four values (got: $(calls_of))" [ "$(calls_of)" = "$expected" ] || return 1
    expect "exit status is the fake's 7 (got $status)" [ "$status" -eq 7 ] || return 1
    expect "stdout is the fake's (got: $out)" [ "$out" = 'fake stdout' ] || return 1
    expect "stderr is the fake's (got: $err)" [ "$err" = 'fake stderr' ] || return 1
}

test_diff_kind_rule() { diff_kind_case rule; }
test_diff_kind_instruction() { diff_kind_case instruction; }

test_paired_script_found_from_its_own_directory() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake paired_script_found_from_its_own_directory
    # WHEN check.sh의 디렉토리에서 경로 없이 실행하면
    (
        cd -- "$fake_dir/check/scripts" || exit 1
        HOME=$home_dir TMPDIR=$tmp_dir bash check.sh diff /plugin /project other rule a.md > "$case_dir/run.out" 2> "$case_dir/run.err"
    )
    status=$?
    # THEN 같은 skills 아래의 쌍인 스크립트를 실행한다
    expect "exit status is the fake's 7 (got $status)" [ "$status" -eq 7 ] || return 1
    expect "the rule fake gets --diff (got: $(calls_of))" [ "$(calls_of | head -n 2 | tr '\n' ' ')" = 'rule --diff ' ] || return 1
}

test_missing_paired_script() {
    # GIVEN 지침의 쌍인 스크립트가 없는 skills
    make_fake missing_paired_script
    write_rule a.md $'a\n'
    rm -f -- "$fake_dir/instruction_overwrite/scripts/overwrite.sh"
    # WHEN 모두 견주는 방식으로 실행하면
    run_fake all "$plugin_root" "$project" other
    # THEN 아무것도 실행하지 않고 1로 끝나며, 오류 글에 절대 경로가 없다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is 1 (got $status)" [ "$status" -eq 1 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

test_unreadable_paired_script() {
    # root는 권한과 상관없이 읽으므로 이 경우를 볼 수 없다. 통과로 세고 건너뛴다.
    if [ "$(id -u)" -eq 0 ]; then
        return 0
    fi
    # GIVEN 규칙의 쌍인 스크립트가 있지만 읽을 수 없는 skills
    make_fake unreadable_paired_script
    chmod 000 "$fake_dir/rule_overwrite/scripts/overwrite.sh"
    # WHEN 차이를 찍는 방식으로 규칙을 주면
    run_fake diff /plugin /project other rule a.md
    chmod 644 "$fake_dir/rule_overwrite/scripts/overwrite.sh"
    # THEN 쌍인 스크립트를 실행하지 않고 1로 끝나며, 오류 글은 한 줄이고 절대 경로가 없다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is 1 (got $status)" [ "$status" -eq 1 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

# ============================================================
# 쌍인 스킬의 파일과 check.sh의 글
# ============================================================

test_paired_files_unchanged_by_run() {
    # GIVEN 쌍인 스킬과 차이 스킬의 스크립트와 테스트의 체크섬
    local files=(
        "$RULE_PAIRED"
        "$INSTRUCTION_PAIRED"
        "$PWD/h2/skills/rule_overwrite/scripts/overwrite_test.sh"
        "$PWD/h2/skills/instruction_overwrite/scripts/overwrite_test.sh"
        "$PWD/h2/skills/rule_diff/scripts/diff.sh"
        "$PWD/h2/skills/rule_diff/scripts/diff_test.sh"
        "$PWD/h2/skills/instruction_diff/scripts/diff.sh"
        "$PWD/h2/skills/instruction_diff/scripts/diff_test.sh"
    )
    local before
    before=$(cksum "${files[@]}")
    new_case paired_files_unchanged_by_run
    write_rule a.md $'a\n'
    write_instruction doc $'doc\n'
    # WHEN 두 방식으로 실행하면
    run_all
    run diff "$plugin_root" "$project" other rule a.md
    run diff "$plugin_root" "$project" other instruction doc
    # THEN 그 파일들이 바뀌지 않았다
    expect "paired and diff skill files are unchanged" [ "$(cksum "${files[@]}")" = "$before" ] || return 1
}

test_script_text_has_no_writing_flag() {
    # GIVEN check.sh의 글
    local text=''
    if [ -f "$SCRIPT" ]; then
        text=$(< "$SCRIPT")
    fi
    # THEN 글이 있고, 쓰는 플래그 (규칙의 스크립트의 것과 지침의 스크립트의 것)가 없다
    expect "check.sh exists" [ -n "$text" ] || return 1
    expect "check.sh has no --write" lacks "$text" '--write' || return 1
    expect "check.sh has no --replace-modified" lacks "$text" '--replace-modified' || return 1
}

test_header_comment_has_sections() {
    # GIVEN check.sh의 머리 주석 (첫 줄부터 처음으로 #로 시작하지 않는 줄의 앞까지)
    local header='' line
    if [ -f "$SCRIPT" ]; then
        while IFS= read -r line; do
            [[ $line == '#'* ]] || break
            header=$header$line$'\n'
        done < "$SCRIPT"
    fi
    # THEN 목적, 역할, 인자, 출력, 종료 코드, 바깥 명령, bash 3.2를 말하는 줄이 있다
    local word
    for word in '# 목적' '# 역할' '# 인자' '# 출력' '# 종료 코드' '바깥 명령' 'bash 3.2'; do
        expect "header has $word" contains "$header" "$word" || return 1
    done
}

# ============================================================
# 실행
# ============================================================

passed=0
failed=0
failed_names=''

# report {이름} {경우의 종료 코드}
report() {
    if [ "$2" -eq 0 ]; then
        passed=$((passed + 1))
        printf 'PASS %s\n' "$1"
    else
        failed=$((failed + 1))
        failed_names="$failed_names $1"
        printf 'FAIL %s: expected %s\n' "$1" "$reason"
    fi
}

for name in $(declare -F | awk '$3 ~ /^test_/ { print $3 }'); do
    reason=''
    "$name"
    report "${name#test_}" "$?"
done

i=0
while [ "$i" -lt "${#bad_mode_table[@]}" ]; do
    reason=''
    bad_mode_case "${bad_mode_table[i]}" "${bad_mode_table[i + 1]}"
    report "bad_mode_${bad_mode_table[i]}" "$?"
    i=$((i + 2))
done

i=0
while [ "$i" -lt "${#bad_args_table[@]}" ]; do
    reason=''
    # 표의 줄을 공백으로 갈라 이름과 인자로 넘긴다.
    bad_args_case ${bad_args_table[i]}
    report "bad_args_${bad_args_table[i]%% *}" "$?"
    i=$((i + 1))
done

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'failed:%s\n' "$failed_names"
    exit 1
fi
exit 0
