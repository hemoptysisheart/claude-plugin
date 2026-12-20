#!/bin/bash
# diff_test.sh : diff.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#
# 실행
#   bash h2/skills/instruction_diff/scripts/diff_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#
# 확인하는 것
#   1. diff.sh가 쌍인 스킬의 스크립트 (instruction_overwrite/scripts/overwrite.sh)를 쓰지 않는 방식으로 실행한 것과
#      표준 출력, 표준 오류, 종료 코드가 같다.
#   2. 방식을 받는 값이 compare나 diff가 아니면 쌍인 스킬의 스크립트를 실행하지 않고 0이 아닌 값으로 끝난다.
#   3. 쓰는 플래그나 그 밖의 플래그를 인자 어디에 주어도 쓰는 방식으로 실행되지 않는다.
#   4. 실행한 앞과 뒤에 파일이 바뀌지 않는다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 플러그인 (plugins/other), 프로젝트 (project),
#   홈 (home), 스크립트의 임시 디렉토리 (tmp)를 새로 만든다.
#   쌍인 스킬의 스크립트가 실행되었는지 보는 경우는 diff.sh의 사본과 가짜 쌍인 스크립트를 둔 skills를 경우의 디렉토리에 만든다.
#   그 밖에는 쓰지 않고, 끝날 때 trap으로 지운다. 레포지토리 안에는 시험용 CLAUDE.md를 두지 않는다.
#
# 경우는 함수 하나 (test_로 시작)이거나, 방식을 받는 값처럼 표로 도는 것이다.
# 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

set -u
export LC_ALL=C

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/h2/skills/instruction_diff/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../../../.." || exit 1
else
    cd -- ../../../.. || exit 1
fi
readonly SCRIPT=$PWD/h2/skills/instruction_diff/scripts/diff.sh
readonly PAIRED=$PWD/h2/skills/instruction_overwrite/scripts/overwrite.sh
readonly H2_ROOT=$PWD/h2

work=$(mktemp -d) || exit 1
trap 'chmod -R u+rwx -- "$work" 2> /dev/null; rm -rf -- "$work"' EXIT

# 시험용 경로와 원문.
readonly IPATH=doc/adr
readonly SOURCE_V1=$'# Rules\n\n- one\n'
readonly SOURCE_V2=$'# Rules\n\n- one\n- two\n'

# ============================================================
# 도구
# ============================================================

# 지금 경우의 자리. new_case가 정한다.
case_dir=''
plugin_root=''
project=''
home_dir=''
tmp_dir=''
target=''
# 마지막 실행의 결과. run이 diff.sh의 것을, run_paired가 쌍인 스킬의 스크립트의 것을 담는다.
status=0
out=''
err=''
paired_status=0
paired_out=''
paired_err=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''

# new_case {이름} : 경우의 디렉토리와 픽스처를 새로 만든다.
#   플러그인 other (버전 1.2.3)와 빈 프로젝트를 둔다. 원문은 경우마다 write_source로 쓴다.
new_case() {
    case_dir=$work/$1
    plugin_root=$case_dir/plugins/other
    project=$case_dir/project
    home_dir=$case_dir/home
    tmp_dir=$case_dir/tmp
    target=$project/$IPATH/CLAUDE.md
    mkdir -p -- "$plugin_root/instruction" "$plugin_root/.claude-plugin" "$project" "$home_dir" "$tmp_dir"
    printf '{\n    "name": "other",\n    "version": "1.2.3"\n}\n' > "$plugin_root/.claude-plugin/plugin.json"
}

# write_source {내용} : 원문 instruction/doc/adr/CLAUDE.md를 printf '%s'로 쓴다.
write_source() {
    mkdir -p -- "$plugin_root/instruction/$IPATH"
    printf '%s' "$1" > "$plugin_root/instruction/$IPATH/CLAUDE.md"
}

# write_target {내용} : 대상 doc/adr/CLAUDE.md를 printf '%s'로 쓴다.
write_target() {
    mkdir -p -- "$project/$IPATH"
    printf '%s' "$1" > "$target"
}

# install_source {원문의 내용} : 원문을 쓰고 쌍인 스킬의 스크립트로 반영한다. 반영하지 못하면 1을 돌려준다.
install_source() {
    write_source "$1"
    HOME=$home_dir TMPDIR=$tmp_dir bash "$PAIRED" --write "$plugin_root" "$project" other "$IPATH" > /dev/null 2>&1
    expect "install exits 0" [ "$?" -eq 0 ] || return 1
}

# edit_region {바꿀 줄} {바꾼 줄} : 대상의 구역 안의 한 줄을 프로젝트가 고친 것처럼 바꾼다.
edit_region() {
    local text
    text=$(< "$target")
    printf '%s\n' "${text/"$1"/$2}" > "$target"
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

# snapshot : 경우의 디렉토리 아래의 모든 이름, 권한, 링크의 대상, 파일의 내용의 체크섬을 찍는다.
#   테스트가 쓴 출력 파일 (*.out, *.err)과 가짜 스크립트의 기록 (calls)은 뺀다.
snapshot() {
    (
        cd -- "$case_dir" || exit 1
        find . \( -name '*.out' -o -name '*.err' -o -name calls \) -prune -o -print | LC_ALL=C sort
        find . \( -name '*.out' -o -name '*.err' -o -name calls \) -prune -o -exec ls -ld {} + | awk '{ print $1, $NF }' | LC_ALL=C sort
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
    same_as_paired compare --compare "$plugin_root" "$project" other "$IPATH" || return 1
    same_as_paired diff --diff "$plugin_root" "$project" other "$IPATH" || return 1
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

# compare_default : 기본 픽스처를 견준 결과를 내는 방식으로 실행한다.
compare_default() {
    run compare "$plugin_root" "$project" other "$IPATH"
}

# ============================================================
# 쌍인 스킬의 스크립트와 같은 출력
# ============================================================

test_same_when_unchanged() {
    # GIVEN 원문을 방금 반영한 프로젝트
    new_case same_when_unchanged
    install_source "$SOURCE_V1" || return 1
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    # THEN 견준 결과는 unchanged이고 차이는 비어 있다
    compare_default
    expect "result is unchanged (got: $out)" [ "$(line_of result)" = unchanged ] || return 1
    run diff "$plugin_root" "$project" other "$IPATH"
    expect "diff prints nothing (got: $out)" [ -z "$out" ] || return 1
}

test_same_when_project_modified() {
    # GIVEN 반영한 뒤 프로젝트가 구역을 고친 대상
    new_case same_when_project_modified
    install_source "$SOURCE_V1" || return 1
    edit_region '- one' '- one by project'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    compare_default
    expect "result is modified (got: $out)" [ "$(line_of result)" = modified ] || return 1
    expect "source-changed is no (got: $out)" [ "$(line_of source-changed)" = no ] || return 1
    run diff "$plugin_root" "$project" other "$IPATH"
    expect "diff mentions the edited line (got: $out)" contains "$out" 'one by project' || return 1
}

test_same_when_plugin_modified() {
    # GIVEN 반영한 뒤 플러그인이 원문을 고친 대상
    new_case same_when_plugin_modified
    install_source "$SOURCE_V1" || return 1
    write_source "$SOURCE_V2"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    compare_default
    expect "result is check-updated (got: $out)" [ "$(line_of result)" = check-updated ] || return 1
}

test_same_when_both_modified() {
    # GIVEN 반영한 뒤 플러그인과 프로젝트가 모두 고친 대상
    new_case same_when_both_modified
    install_source "$SOURCE_V1" || return 1
    edit_region '- one' '- one by project'
    write_source "$SOURCE_V2"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    compare_default
    expect "result is modified (got: $out)" [ "$(line_of result)" = modified ] || return 1
    expect "source-changed is yes (got: $out)" [ "$(line_of source-changed)" = yes ] || return 1
}

test_same_when_region_missing() {
    # GIVEN 구역이 없는 대상
    new_case same_when_region_missing
    write_source "$SOURCE_V1"
    write_target $'# Project\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다
    same_in_both_modes || return 1
    compare_default
    expect "result is check-added (got: $out)" [ "$(line_of result)" = check-added ] || return 1
}

test_same_when_target_missing() {
    # GIVEN 원문은 있고 대상은 디렉토리째 없는 프로젝트
    new_case same_when_target_missing
    write_source "$SOURCE_V1"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같고, 대상과 그 디렉토리가 생기지 않는다
    same_in_both_modes || return 1
    compare_default
    expect "result is check-created (got: $out)" [ "$(line_of result)" = check-created ] || return 1
    expect "no target directory is created" [ ! -e "$project/$IPATH" ] || return 1
}

test_same_when_target_read_only() {
    # GIVEN 반영한 뒤 프로젝트가 고치고 읽기 전용으로 둔 대상
    new_case same_when_target_read_only
    install_source "$SOURCE_V1" || return 1
    edit_region '- one' '- one by project'
    chmod 444 "$target"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같고, 견준 결과가 나온다
    same_in_both_modes || return 1
    compare_default
    expect "exit status is 0 (got $status)" [ "$status" -eq 0 ] || return 1
    expect "result is modified (got: $out)" [ "$(line_of result)" = modified ] || return 1
}

test_same_when_source_missing() {
    # GIVEN 원문이 없는 플러그인
    new_case same_when_source_missing
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_in_both_modes || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
}

test_same_when_marker_broken() {
    # GIVEN 여는 표식이 깨진 대상
    new_case same_when_marker_broken
    write_source "$SOURCE_V1"
    write_target $'<!-- h2:instruction begin plugin="other" -->\n'
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_in_both_modes || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
}

test_same_when_argument_malformed() {
    # GIVEN 형식에 맞지 않는 경로
    new_case same_when_argument_malformed
    write_source "$SOURCE_V1"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_as_paired compare --compare "$plugin_root" "$project" other ../doc || return 1
    same_as_paired diff --diff "$plugin_root" "$project" other ../doc || return 1
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
}

test_same_when_relative_root() {
    # GIVEN 상대 경로인 플러그인의 루트
    new_case same_when_relative_root
    write_source "$SOURCE_V1"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_as_paired compare --compare plugins/other "$project" other "$IPATH" || return 1
    same_as_paired diff --diff plugins/other "$project" other "$IPATH" || return 1
}

test_same_when_h2_root_is_this_h2() {
    # GIVEN 이 저장소의 h2를 루트로 준 h2 (h2에는 지침의 원문이 없다)
    new_case same_when_h2_root_is_this_h2
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같다 (diff.sh를 거쳐도 h2의 루트의 검사를 지난다)
    same_as_paired compare --compare "$H2_ROOT" "$project" h2 "$IPATH" || return 1
    same_as_paired diff --diff "$H2_ROOT" "$project" h2 "$IPATH" || return 1
    expect "stderr does not reject the h2 root (got: $err)" lacks "$err" 'is not the h2 plugin' || return 1
}

test_same_when_h2_root_is_other() {
    # GIVEN 다른 플러그인의 디렉토리를 루트로 준 h2
    new_case same_when_h2_root_is_other
    write_source "$SOURCE_V1"
    # WHEN 두 방식으로 실행하면 THEN 쌍인 스킬의 스크립트와 같은 거부를 낸다
    same_as_paired compare --compare "$plugin_root" "$project" h2 "$IPATH" || return 1
    same_as_paired diff --diff "$plugin_root" "$project" h2 "$IPATH" || return 1
    expect "stderr rejects the h2 root (got: $err)" contains "$err" 'is not the h2 plugin' || return 1
}

# ============================================================
# 쓰는 플래그를 주어도 쓰지 않는다 (진짜 쌍인 스크립트)
# ============================================================

# no_write_case {이름} {인자...} : 플러그인이 원문을 고친 프로젝트에서 diff.sh를 이 인자로 실행해도 아무것도 바뀌지 않는다.
#   이 상태에서는 --write와 --replace-modified가 모두 대상을 쓴다. 인자의 PLUGIN_ROOT와 PROJECT는
#   경우의 플러그인의 루트와 프로젝트로 바꾼다.
no_write_case() {
    # GIVEN 반영한 뒤 플러그인이 고친 원문
    new_case "no_write_$1"
    install_source "$SOURCE_V1" || return 1
    write_source "$SOURCE_V2"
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
    'write_as_mode --write PLUGIN_ROOT PROJECT other doc/adr'
    'replace_modified_as_mode --replace-modified PLUGIN_ROOT PROJECT other doc/adr'
    'write_after_compare compare --write PLUGIN_ROOT PROJECT other doc/adr'
    'write_after_diff diff --write PLUGIN_ROOT PROJECT other doc/adr'
    'replace_modified_after_compare compare --replace-modified PLUGIN_ROOT PROJECT other doc/adr'
    'replace_modified_after_diff diff --replace-modified PLUGIN_ROOT PROJECT other doc/adr'
    'write_at_end compare PLUGIN_ROOT PROJECT other doc/adr --write'
    'write_as_plugin_root compare --write PROJECT other doc/adr'
    'write_as_plugin diff PLUGIN_ROOT PROJECT --write doc/adr'
    'write_as_path compare PLUGIN_ROOT PROJECT other --write'
    'compare_flag_as_mode --compare PLUGIN_ROOT PROJECT other doc/adr'
    'diff_flag_as_mode --diff PLUGIN_ROOT PROJECT other doc/adr'
    'compare_twice compare --compare PLUGIN_ROOT PROJECT other doc/adr'
    'no_mode PLUGIN_ROOT PROJECT other doc/adr'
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
    mkdir -p -- "$fake_dir/instruction_diff/scripts" "$fake_dir/instruction_overwrite/scripts"
    cp -- "$SCRIPT" "$fake_dir/instruction_diff/scripts/diff.sh"
    printf '#!/bin/bash\nprintf "%%s\\n" "$@" >> "%s/calls"\nprintf "fake stdout\\n"\nprintf "fake stderr\\n" >&2\nexit 7\n' "$case_dir" \
        > "$fake_dir/instruction_overwrite/scripts/overwrite.sh"
}

# run_fake {인자...} : diff.sh의 사본을 실행한다.
run_fake() {
    run_script "$fake_dir/instruction_diff/scripts/diff.sh" run "$@"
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
    run_fake "$2" /plugin /project other doc/adr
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
    replace_modified_flag --replace-modified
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
    run_fake "$1" '/plugin root' /project other doc/adr
    # THEN 쌍인 스크립트가 플래그와 네 값을 그대로 받고, 그 표준 출력, 표준 오류, 종료 코드가 그대로 나온다
    local expected
    expected=$(printf '%s\n/plugin root\n/project\nother\ndoc/adr' "$2")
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
    run_fake compare --write /plugin /project other doc/adr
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
        cd -- "$fake_dir/instruction_diff/scripts" || exit 1
        HOME=$home_dir TMPDIR=$tmp_dir bash diff.sh diff /plugin /project other doc/adr > "$case_dir/run.out" 2> "$case_dir/run.err"
    )
    status=$?
    # THEN 같은 skills 아래의 쌍인 스크립트를 실행한다
    expect "exit status is the fake's 7 (got $status)" [ "$status" -eq 7 ] || return 1
    expect "the paired script gets --diff first (got: $(calls_of))" [ "$(calls_of | head -n 1)" = --diff ] || return 1
}

test_missing_paired_script() {
    # GIVEN 쌍인 스크립트가 없는 skills
    make_fake missing_paired_script
    rm -f -- "$fake_dir/instruction_overwrite/scripts/overwrite.sh"
    # WHEN 실행하면
    run_fake compare /plugin /project other doc/adr
    # THEN 1로 끝나고, 오류 글은 한 줄이고 절대 경로가 없다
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
    # GIVEN 쌍인 스크립트가 있지만 읽을 수 없는 skills
    make_fake unreadable_paired_script
    chmod 000 "$fake_dir/instruction_overwrite/scripts/overwrite.sh"
    # WHEN 실행하면
    run_fake compare /plugin /project other doc/adr
    chmod 644 "$fake_dir/instruction_overwrite/scripts/overwrite.sh"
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
    # THEN 글이 있고, 쓰는 플래그가 없다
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
