#!/bin/bash
# diff_test.sh : diff.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#
# 실행
#   bash h2/skills/rule_diff/scripts/diff_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#
# 확인하는 것
#   1. diff.sh가 쌍인 스킬의 스크립트 (rule_overwrite/scripts/overwrite.sh)를 쓰지 않는 방식으로 실행한 것과
#      표준 출력, 표준 오류, 종료 코드가 같다.
#   2. 방식을 받는 값이 compare나 diff가 아니면 쌍인 스킬의 스크립트를 실행하지 않고 0이 아닌 값으로 끝난다.
#   3. 쓰는 플래그나 그 밖의 플래그를 인자 어디에 주어도 쓰는 방식으로 실행되지 않는다.
#   4. 실행한 앞과 뒤에 파일이 바뀌지 않는다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 플러그인 (plugins/other), 프로젝트 (project),
#   홈 (home), 스크립트의 임시 디렉토리 (tmp)를 새로 만든다.
#   쌍인 스킬의 스크립트가 실행되었는지 보는 경우는 diff.sh의 사본과 가짜 쌍인 스크립트를 둔 skills를 경우의 디렉토리에 만든다.
#   그 밖에는 쓰지 않고, 끝날 때 trap으로 지운다.
#
# 경우는 함수 하나 (test_로 시작)이거나, 방식을 받는 값처럼 표로 도는 것이다.
# 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

set -u
export LC_ALL=C

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/h2/skills/rule_diff/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../../../.." || exit 1
else
    cd -- ../../../.. || exit 1
fi
readonly SCRIPT=$PWD/h2/skills/rule_diff/scripts/diff.sh
readonly PAIRED=$PWD/h2/skills/rule_overwrite/scripts/overwrite.sh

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
# 마지막 실행의 결과. run이 diff.sh의 것을, run_paired가 쌍인 스킬의 스크립트의 것을 담는다.
status=0
out=''
err=''
paired_status=0
paired_out=''
paired_err=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''

readonly RULE_TARGET=.claude/rules/other/markdown.md

# new_case {이름} : 경우의 디렉토리와 픽스처를 새로 만든다.
#   플러그인 other (버전 1.2.3)와 빈 프로젝트를 둔다. 원본은 경우마다 write_rule로 쓴다.
new_case() {
    case_dir=$work/$1
    plugin_root=$case_dir/plugins/other
    project=$case_dir/project
    home_dir=$case_dir/home
    tmp_dir=$case_dir/tmp
    mkdir -p -- "$plugin_root/rule" "$plugin_root/.claude-plugin" "$project" "$home_dir" "$tmp_dir"
    printf '{\n    "name": "other",\n    "version": "1.2.3"\n}\n' > "$plugin_root/.claude-plugin/plugin.json"
}

# write_rule {rule/ 아래의 경로} {내용} : 원본을 printf '%s'로 쓴다.
write_rule() {
    mkdir -p -- "$plugin_root/rule/$(dirname -- "$1")"
    printf '%s' "$2" > "$plugin_root/rule/$1"
}

# write_target {내용} : 들인 규칙의 자리에 내용을 printf '%s'로 쓴다.
write_target() {
    mkdir -p -- "$project/.claude/rules/other"
    printf '%s' "$1" > "$project/$RULE_TARGET"
}

# install_rule {원본의 내용} : 원본 markdown.md를 쓰고 쌍인 스킬의 스크립트로 들인다. 들이지 못하면 1을 돌려준다.
install_rule() {
    write_rule markdown.md "$1"
    HOME=$home_dir TMPDIR=$tmp_dir bash "$PAIRED" --write "$plugin_root" "$project" other markdown.md > /dev/null 2>&1
    expect "install exits 0" [ "$?" -eq 0 ] || return 1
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

# run {인자...} : diff.sh를 실행하고 status, out, err에 담는다.
run() {
    run_script "$SCRIPT" run "$@"
    status=$last_status
    out=$(< "$case_dir/run.out")
    err=$(< "$case_dir/run.err")
}

# run_paired {인자...} : 쌍인 스킬의 스크립트를 실행하고 paired_status, paired_out, paired_err에 담는다.
run_paired() {
    run_script "$PAIRED" paired "$@"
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

# same_as_paired {방식} {쌍인 스킬의 스크립트의 플래그} {네 값...} :
#   diff.sh를 방식으로, 쌍인 스킬의 스크립트를 플래그로 같은 네 값을 주어 실행하고,
#   두 실행이 표준 출력, 표준 오류, 종료 코드가 같고 어느 쪽도 파일을 바꾸지 않았는지 본다.
same_as_paired() {
    local mode=$1
    local flag=$2
    shift 2
    local before
    before=$(snapshot)
    run "$mode" "$@"
    expect "diff.sh changed nothing under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left after diff.sh" tmp_is_empty || return 1
    run_paired "$flag" "$@"
    expect "the paired script changed nothing under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "exit status is the paired script's ($paired_status, got $status)" [ "$status" -eq "$paired_status" ] || return 1
    expect "stdout is the paired script's (expected: $paired_out, got: $out)" [ "$out" = "$paired_out" ] || return 1
    expect "stderr is the paired script's (expected: $paired_err, got: $err)" [ "$err" = "$paired_err" ] || return 1
}

# same_in_both_modes : 지금 경우를 두 방식으로 쌍인 스킬의 스크립트와 견준다.
same_in_both_modes() {
    same_as_paired compare --compare "$plugin_root" "$project" other markdown.md || return 1
    same_as_paired diff --diff "$plugin_root" "$project" other markdown.md || return 1
}

# line_of {이름} : 출력에서 "{이름}: " 줄의 값.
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

# ============================================================
# 쌍인 스킬의 스크립트와 같은 출력
# ============================================================

test_same_when_unchanged() {
    # GIVEN 원본을 방금 들인 프로젝트
    new_case same_when_unchanged
    install_rule $'---\npaths:\n    - "**/*.md"\n---\n# Title\n\nbody\n' || return 1
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    # THEN 견준 결과는 같다이고 차이는 비어 있다
    run compare "$plugin_root" "$project" other markdown.md
    expect "result is unchanged (got: $out)" [ "$(line_of result)" = unchanged ] || return 1
    run diff "$plugin_root" "$project" other markdown.md
    expect "diff prints nothing (got: $out)" [ -z "$out" ] || return 1
}

test_same_when_project_modified() {
    # GIVEN 들인 뒤 프로젝트가 본문을 고친 규칙
    new_case same_when_project_modified
    install_rule $'---\ndescription: x\n---\nbody\n' || return 1
    printf 'added by project\n' >> "$project/$RULE_TARGET"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    run compare "$plugin_root" "$project" other markdown.md
    expect "result is project-modified (got: $out)" [ "$(line_of result)" = project-modified ] || return 1
    run diff "$plugin_root" "$project" other markdown.md
    expect "diff mentions the added line (got: $out)" contains "$out" 'added by project' || return 1
}

test_same_when_plugin_modified() {
    # GIVEN 들인 뒤 플러그인이 원본을 고친 규칙
    new_case same_when_plugin_modified
    install_rule $'body\n' || return 1
    write_rule markdown.md $'body\nnew line by plugin\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    run compare "$plugin_root" "$project" other markdown.md
    expect "result is plugin-modified (got: $out)" [ "$(line_of result)" = plugin-modified ] || return 1
}

test_same_when_without_stamp() {
    # GIVEN 표식 없이 손으로 둔, 원본과 다른 규칙
    new_case same_when_without_stamp
    write_rule markdown.md $'body\n'
    write_target $'body by hand\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    run compare "$plugin_root" "$project" other markdown.md
    expect "result is differs-without-stamp (got: $out)" [ "$(line_of result)" = differs-without-stamp ] || return 1
}

test_same_when_missing() {
    # GIVEN 원본은 있고 들인 규칙은 없는 프로젝트
    new_case same_when_missing
    write_rule markdown.md $'body\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같고, 들인 규칙이 생기지 않는다
    same_in_both_modes || return 1
    expect "no target is created" [ ! -e "$project/$RULE_TARGET" ] || return 1
}

test_same_when_source_missing() {
    # GIVEN 원본이 없는 플러그인
    new_case same_when_source_missing
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_in_both_modes || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
}

test_same_when_stamp_malformed() {
    # GIVEN 표식의 plugin을 바꾼 들인 규칙
    new_case same_when_stamp_malformed
    install_rule $'---\ndescription: x\n---\nbody\n' || return 1
    write_target $'---\ndescription: x\nsource:\n    plugin: "another"\n    path: "markdown.md"\n    version: "1.2.3"\n    sha256: "'"$(printf '%064d' 0)"$'"\n---\nbody\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_in_both_modes || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
}

test_same_when_argument_malformed() {
    # GIVEN 형식에 맞지 않는 경로
    new_case same_when_argument_malformed
    write_rule markdown.md $'body\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_as_paired compare --compare "$plugin_root" "$project" other ../markdown.md || return 1
    same_as_paired diff --diff "$plugin_root" "$project" other ../markdown.md || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
}

test_same_when_relative_root() {
    # GIVEN 상대 경로인 플러그인의 루트
    new_case same_when_relative_root
    write_rule markdown.md $'body\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_as_paired compare --compare plugins/other "$project" other markdown.md || return 1
    same_as_paired diff --diff plugins/other "$project" other markdown.md || return 1
}

# ============================================================
# 쓰는 플래그를 주어도 쓰지 않는다 (진짜 쌍인 스크립트)
# ============================================================

# no_write_case {이름} {인자...} : 들인 규칙을 고친 프로젝트에서 diff.sh를 이 인자로 실행해도 아무것도 바뀌지 않는다.
#   인자의 PLUGIN_ROOT와 PROJECT는 경우의 플러그인의 루트와 프로젝트로 바꾼다.
no_write_case() {
    # GIVEN 들인 뒤 프로젝트가 고친 규칙과, 그와 다른 원본
    new_case "no_write_$1"
    install_rule $'body\n' || return 1
    printf 'added by project\n' >> "$project/$RULE_TARGET"
    write_rule markdown.md $'body\nnew line by plugin\n'
    shift
    local args=()
    local arg
    for arg in "$@"; do
        case $arg in
            PLUGIN_ROOT) args+=("$plugin_root") ;;
            PROJECT) args+=("$project") ;;
            *) args+=("$arg") ;;
        esac
    done
    local before
    before=$(snapshot)
    # WHEN 쓰는 플래그나 그 밖의 플래그를 섞어 실행하면
    run "${args[@]}"
    # THEN 0이 아닌 값으로 끝나고, 표준 출력이 비었고, 아무것도 바뀌지 않았다
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# 이름, 인자들. 경우마다 한 줄이고 인자는 공백으로 가른다 (인자에 공백이 없다).
no_write_table=(
    'write_as_mode --write PLUGIN_ROOT PROJECT other markdown.md'
    'write_after_compare compare --write PLUGIN_ROOT PROJECT other markdown.md'
    'write_after_diff diff --write PLUGIN_ROOT PROJECT other markdown.md'
    'write_at_end compare PLUGIN_ROOT PROJECT other markdown.md --write'
    'write_as_plugin_root compare --write PROJECT other markdown.md'
    'write_as_plugin diff PLUGIN_ROOT PROJECT --write markdown.md'
    'write_as_path compare PLUGIN_ROOT PROJECT other --write'
    'compare_flag_as_mode --compare PLUGIN_ROOT PROJECT other markdown.md'
    'diff_flag_as_mode --diff PLUGIN_ROOT PROJECT other markdown.md'
    'replace_modified_after_compare compare --replace-modified PLUGIN_ROOT PROJECT other markdown.md'
    'compare_twice compare --compare PLUGIN_ROOT PROJECT other markdown.md'
    'no_mode PLUGIN_ROOT PROJECT other markdown.md'
)

# ============================================================
# 방식을 받는 값 (가짜 쌍인 스크립트)
# ============================================================

# fake_dir : 가짜 쌍인 스크립트를 둔 skills 디렉토리. make_fake가 정한다.
fake_dir=''

# make_fake {이름} : 경우의 디렉토리에 diff.sh의 사본과, 받은 인자를 한 줄에 하나씩 calls에 적는 가짜 쌍인 스크립트를 둔다.
#   diff.sh는 쌍인 스크립트를 자기 경로에서 상대 경로로 찾으므로 이 사본은 가짜를 실행한다.
make_fake() {
    new_case "$1"
    fake_dir=$case_dir/skills
    mkdir -p -- "$fake_dir/rule_diff/scripts" "$fake_dir/rule_overwrite/scripts"
    cp -- "$SCRIPT" "$fake_dir/rule_diff/scripts/diff.sh"
    printf '#!/bin/bash\nprintf "%%s\\n" "$@" >> "%s/calls"\nprintf "fake stdout\\n"\nprintf "fake stderr\\n" >&2\nexit 7\n' "$case_dir" \
        > "$fake_dir/rule_overwrite/scripts/overwrite.sh"
}

# run_fake {인자...} : diff.sh의 사본을 실행한다.
run_fake() {
    run_script "$fake_dir/rule_diff/scripts/diff.sh" run "$@"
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

# bad_mode_case {이름} {방식을 받는 값} : 이 값으로는 쌍인 스크립트를 실행하지 않고 0이 아닌 값으로 끝난다.
bad_mode_case() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake "bad_mode_$1"
    # WHEN 방식을 받는 값을 이 값으로 주면
    run_fake "$2" /plugin /project other markdown.md
    # THEN 쌍인 스크립트는 실행되지 않고, 0이 아닌 값으로 끝나며, 표준 출력이 비었고, 표준 오류에 까닭이 있다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
}

# 이름, 방식을 받는 값. 두 칸씩 한 경우다.
bad_mode_table=(
    empty ''
    write write
    write_flag --write
    compare_flag --compare
    diff_flag --diff
    uppercase COMPARE
    trailing_space 'compare '
    leading_space ' diff'
    newline $'compare\n'
    check check
    prefix comp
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

# mode_flag_case {방식} {기대하는 플래그} : 방식의 값이 정한 플래그 하나만 맨 앞에 붙여, 나머지 인자를 그대로 넘긴다.
mode_flag_case() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake "mode_flag_$1"
    # WHEN 이 방식과 네 값으로 실행하면
    run_fake "$1" '/plugin root' /project other markdown.md
    # THEN 쌍인 스크립트가 플래그와 네 값을 그대로 받고, 그 표준 출력, 표준 오류, 종료 코드가 그대로 나온다
    local expected
    expected=$(printf '%s\n/plugin root\n/project\nother\nmarkdown.md' "$2")
    expect "the paired script gets the flag and four values (got: $(calls_of))" [ "$(calls_of)" = "$expected" ] || return 1
    expect "exit status is the fake's 7 (got $status)" [ "$status" -eq 7 ] || return 1
    expect "stdout is the fake's (got: $out)" [ "$out" = 'fake stdout' ] || return 1
    expect "stderr is the fake's (got: $err)" [ "$err" = 'fake stderr' ] || return 1
}

test_mode_flag_compare() { mode_flag_case compare --compare; }
test_mode_flag_diff() { mode_flag_case diff --diff; }

test_write_flag_is_passed_only_after_mode_flag() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake write_flag_is_passed_only_after_mode_flag
    # WHEN 방식 뒤에 쓰는 플래그를 주면
    run_fake compare --write /plugin /project other markdown.md
    # THEN 쌍인 스크립트의 맨 앞 인자는 쓰지 않는 플래그다 (진짜 쌍인 스크립트는 둘째 플래그를 거부한다)
    local first
    first=$(calls_of | head -n 1)
    expect "the first argument is --compare (got: $first)" [ "$first" = --compare ] || return 1
}

test_paired_script_found_from_its_own_directory() {
    # GIVEN 가짜 쌍인 스크립트
    make_fake paired_script_found_from_its_own_directory
    # WHEN diff.sh의 디렉토리에서 경로 없이 실행하면
    (
        cd -- "$fake_dir/rule_diff/scripts" || exit 1
        HOME=$home_dir TMPDIR=$tmp_dir bash diff.sh diff /plugin /project other markdown.md > "$case_dir/run.out" 2> "$case_dir/run.err"
    )
    status=$?
    # THEN 같은 skills 아래의 쌍인 스크립트를 실행한다
    expect "exit status is the fake's 7 (got $status)" [ "$status" -eq 7 ] || return 1
    expect "the paired script gets --diff first (got: $(calls_of))" [ "$(calls_of | head -n 1)" = --diff ] || return 1
}

test_missing_paired_script() {
    # GIVEN 쌍인 스크립트가 없는 skills
    make_fake missing_paired_script
    rm -f -- "$fake_dir/rule_overwrite/scripts/overwrite.sh"
    # WHEN 실행하면
    run_fake compare /plugin /project other markdown.md
    # THEN 0이 아닌 값으로 끝나고, 오류 글에 절대 경로가 없다
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

test_unreadable_paired_script() {
    # root는 권한과 상관없이 읽으므로 이 경우를 볼 수 없다. 통과로 세고 건너뛴다.
    if [ "$(id -u)" -eq 0 ]; then
        return 0
    fi
    # GIVEN 쌍인 스크립트가 있지만 읽을 수 없는 skills
    make_fake unreadable_paired_script
    chmod 000 "$fake_dir/rule_overwrite/scripts/overwrite.sh"
    # WHEN 실행하면
    run_fake compare /plugin /project other markdown.md
    chmod 644 "$fake_dir/rule_overwrite/scripts/overwrite.sh"
    # THEN 쌍인 스크립트를 실행하지 않고 1로 끝나며, 오류 글은 한 줄이고 절대 경로가 없다
    expect "the paired script is not run (got: $(calls_of))" [ ! -e "$case_dir/calls" ] || return 1
    expect "exit status is 1 (got $status)" [ "$status" -eq 1 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

# ============================================================
# diff.sh의 글
# ============================================================

test_script_text_has_no_writing_flag() {
    # GIVEN diff.sh의 글
    local text=''
    if [ -f "$SCRIPT" ]; then
        text=$(< "$SCRIPT")
    fi
    # THEN 글이 있고, 쓰는 플래그 (규칙의 스크립트의 것과 지침의 스크립트의 것)가 없다
    expect "diff.sh exists" [ -n "$text" ] || return 1
    expect "diff.sh has no --write" lacks "$text" '--write' || return 1
    expect "diff.sh has no --replace-modified" lacks "$text" '--replace-modified' || return 1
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
while [ "$i" -lt "${#no_write_table[@]}" ]; do
    reason=''
    # 표의 줄을 공백으로 갈라 이름과 인자로 넘긴다.
    no_write_case ${no_write_table[i]}
    report "no_write_${no_write_table[i]%% *}" "$?"
    i=$((i + 1))
done

i=0
while [ "$i" -lt "${#bad_mode_table[@]}" ]; do
    reason=''
    bad_mode_case "${bad_mode_table[i]}" "${bad_mode_table[i + 1]}"
    report "bad_mode_${bad_mode_table[i]}" "$?"
    i=$((i + 2))
done

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'failed:%s\n' "$failed_names"
    exit 1
fi
exit 0
