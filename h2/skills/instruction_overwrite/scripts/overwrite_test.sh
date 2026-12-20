#!/bin/bash
# overwrite_test.sh : overwrite.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#   끝에 실패한 경우의 이름을 모아 다시 찍는다.
#
# 실행
#   bash h2/skills/instruction_overwrite/scripts/overwrite_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 플러그인 (plugins/other), 프로젝트 (project),
#   홈 (home), 스크립트의 임시 디렉토리 (tmp), 프로젝트 밖의 자리 (outside)를 새로 만든다.
#   그 밖에는 쓰지 않고, 끝날 때 trap으로 지운다. 레포지토리 안에는 시험용 CLAUDE.md를 두지 않는다.
#   h2가 성공하는 경우는 보지 않는다. h2는 거부되는 경우 (스크립트가 든 플러그인이 아닌 루트)만 본다.
#
# 경우는 함수 하나 (test_로 시작)이거나, 인자의 꼴처럼 표로 도는 것이다.
# 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

set -u
export LC_ALL=C

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/h2/skills/instruction_overwrite/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../../../.." || exit 1
else
    cd -- ../../../.. || exit 1
fi
readonly SCRIPT=$PWD/h2/skills/instruction_overwrite/scripts/overwrite.sh

work=$(mktemp -d) || exit 1
trap 'chmod -R u+rwx -- "$work" 2> /dev/null; rm -rf -- "$work"' EXIT

# 스크립트의 상한과 같은 값. 상한의 안과 밖을 테스트로 고정한다.
readonly MAX_TARGET_BYTES=1048576
readonly MAX_DIFF_LINES=300
readonly MAX_DIFF_LINE_CHARS=400
readonly MAX_DIFF_LINE_BYTES=1600

# 시험용 원문. V1을 반영한 뒤 V2로 바꾸어 원문이 바뀐 경우를 만든다.
readonly SOURCE_V1=$'# Rules\n\n- one\n'
readonly SOURCE_V2=$'# Rules\n\n- one\n- two\n'
# 시험용 경로.
readonly IPATH=doc/adr

# ============================================================
# 도구
# ============================================================

# 지금 경우의 자리. new_case가 정한다.
case_dir=''
plugin_root=''
project=''
home_dir=''
tmp_dir=''
outside=''
target=''
# 지금 경우의 HOME. home_mode가 unset이면 HOME을 지우고 실행한다.
home_value=''
home_mode=set
# 마지막 실행의 결과.
status=0
out=''
err=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''
# 실행 전에 찍어 둔 상태.
before=''

# new_case {이름} : 경우의 디렉토리와 픽스처를 새로 만든다.
#   플러그인 other (버전 1.2.3)와 빈 프로젝트를 둔다. 원문은 경우마다 write_source로 쓴다.
new_case() {
    case_dir=$work/$1
    plugin_root=$case_dir/plugins/other
    project=$case_dir/project
    home_dir=$case_dir/home
    tmp_dir=$case_dir/tmp
    outside=$case_dir/outside
    target=$project/$IPATH/CLAUDE.md
    mkdir -p -- "$plugin_root/instruction" "$plugin_root/.claude-plugin" "$project" "$home_dir" "$tmp_dir" "$outside"
    write_manifest 1.2.3
    home_value=$home_dir
    home_mode=set
}

# write_manifest {버전} : 플러그인 매니페스트의 버전을 바꾼다.
write_manifest() {
    printf '{\n    "name": "other",\n    "version": "%s"\n}\n' "$1" > "$plugin_root/.claude-plugin/plugin.json"
}

# write_source {경로} {내용} : 원문을 printf '%s'로 쓴다. 내용의 바이트가 그대로 들어간다.
write_source() {
    mkdir -p -- "$plugin_root/instruction/$1"
    printf '%s' "$2" > "$plugin_root/instruction/$1/CLAUDE.md"
}

# write_target {경로} {내용} : 대상을 printf '%s'로 쓴다.
write_target() {
    mkdir -p -- "$project/$1"
    printf '%s' "$2" > "$project/$1/CLAUDE.md"
}

# run {인자...} : overwrite.sh를 실행하고 status, out, err에 담는다.
#   HOME은 경우의 홈으로, TMPDIR은 경우의 tmp로 둔다. 진짜 홈과 임시 디렉토리를 건드리지 않는다.
run() {
    if [ "$home_mode" = unset ]; then
        env -u HOME TMPDIR="$tmp_dir" bash "$SCRIPT" "$@" > "$case_dir/out" 2> "$case_dir/err"
    else
        HOME=$home_value TMPDIR=$tmp_dir bash "$SCRIPT" "$@" > "$case_dir/out" 2> "$case_dir/err"
    fi
    status=$?
    out=$(< "$case_dir/out")
    err=$(< "$case_dir/err")
}

# run_default {플래그...} : 기본 픽스처 (플러그인 other, 경로 doc/adr)로 실행한다.
run_default() {
    run "$@" "$plugin_root" "$project" other "$IPATH"
}

# snapshot : 경우의 디렉토리 아래의 모든 이름, 권한, 링크의 대상, 파일의 내용의 체크섬을 찍는다.
#   스크립트가 쓴 출력 파일 (out, err)과 테스트가 남긴 사본 (saved*)은 뺀다.
snapshot() {
    (
        cd -- "$case_dir" || exit 1
        find . -path ./out -prune -o -path ./err -prune -o -name 'saved*' -prune -o -print | LC_ALL=C sort
        find . -path ./out -prune -o -path ./err -prune -o -name 'saved*' -prune -o -exec ls -ld {} + | awk '{ print $1, $NF }' | LC_ALL=C sort
        find . -path ./out -prune -o -path ./err -prune -o -name 'saved*' -prune -o -type f -exec cksum {} + | LC_ALL=C sort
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

# is_one_error_line {글} : "error: instruction_overwrite: "로 시작하는 한 줄이다.
is_one_error_line() {
    [[ $1 == 'error: instruction_overwrite: '* && $1 != *$'\n'* ]]
}

# tmp_is_empty : 스크립트의 임시 디렉토리 (TMPDIR)에 남은 것이 없다.
tmp_is_empty() {
    [ -z "$(ls -A -- "$tmp_dir")" ]
}

# no_temporary_file {디렉토리} : 디렉토리에 스크립트의 임시 파일 (.instruction_overwrite.*)이 남지 않았다.
no_temporary_file() {
    local entry
    for entry in "$1"/.instruction_overwrite.*; do
        if [ -e "$entry" ] || [ -L "$entry" ]; then
            return 1
        fi
    done
    return 0
}

# expect_rejected {표준 오류에 들 글} : 거부나 멈춤을 확인한다.
#   종료 코드가 0이 아니고, 표준 출력이 비었고, 표준 오류가 스크립트의 한 줄이고 까닭이 들었고,
#   경우의 디렉토리가 실행 전 (before)과 같고 (대상이 바이트까지 같고, 없었으면 지금도 없고, 임시 파일이 남지 않았다),
#   스크립트의 임시 디렉토리가 비었다.
expect_rejected() {
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr mentions '$1' (got: $err)" contains "$err" "$1" || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# sha256_of {파일}
sha256_of() {
    local line
    if command -v shasum > /dev/null 2>&1; then
        line=$(shasum -a 256 < "$1")
    else
        line=$(sha256sum < "$1")
    fi
    printf '%s' "${line%% *}"
}

# sha256_of_text {글}
sha256_of_text() {
    printf '%s' "$1" > "$case_dir/saved_text"
    sha256_of "$case_dir/saved_text"
}

# begin_of {플러그인} {경로} {버전} {sha256}, end_of {플러그인} {경로} : 결정이 정한 표식.
begin_of() {
    printf '<!-- h2:instruction begin plugin="%s" path="%s" version="%s" sha256="%s" -->' "$1" "$2" "$3" "$4"
}
end_of() {
    printf '<!-- h2:instruction end plugin="%s" path="%s" -->' "$1" "$2"
}

# region_of {플러그인} {경로} {버전} {sha256} {원문} : 결정이 정한 구역의 바이트 (원문은 줄바꿈으로 끝난다).
region_of() {
    printf '%s\n\n%s\n%s\n' "$(begin_of "$1" "$2" "$3" "$4")" "$5" "$(end_of "$1" "$2")"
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

# expect_value {이름} {값}
expect_value() {
    expect "$1 is $2 (got $(line_of "$1"))" [ "$(line_of "$1")" = "$2" ] || return 1
}

# expect_names : 출력이 결정의 이름 열다섯 줄을 그 차례로 갖는다.
expect_names() {
    local names
    names=$(printf '%s\n' "$out" | awk -F ': ' '{ printf "%s ", $1 }')
    expect "output names in order (got: $names)" \
        [ "$names" = 'result target directory version sha256 recorded-version recorded-sha256 region-sha256 source-changed lines hidden-chars comment-lines import-lines other-regions target-chars ' ] || return 1
}

# mode_of {파일} : 권한 (예 : -rw-r--r--).
mode_of() {
    local listing
    listing=$(ls -l -- "$1")
    printf '%s' "${listing:0:10}"
}

# save_target : 실행 전의 대상을 saved_target에 남긴다. 대상이 없으면 남기지 않는다.
#   cp는 권한까지 옮겨 읽기 전용인 사본이 생기므로 cat으로 옮긴다.
save_target() {
    rm -f -- "$case_dir/saved_target"
    if [ -f "$target" ]; then
        cat -- "$target" > "$case_dir/saved_target"
    fi
}

# split_region {파일} {플러그인} {경로}
#   파일에서 그 짝의 여는 표식과 닫는 표식을 글자로 찾아, 바이트 단위로 셋으로 가른다.
#     saved_before : 여는 표식의 앞, saved_after : 닫는 표식 (줄바꿈 포함)의 뒤,
#     saved_body : 여는 표식의 다음 줄부터 닫는 표식의 앞 줄까지.
#   표식을 찾지 못하면 1을 돌려준다.
split_region() {
    local offsets begin_offset end_offset size
    offsets=$(T_PLUGIN=$2 T_PATH=$3 awk '
        BEGIN {
            b = "<!-- h2:instruction begin plugin=\"" ENVIRON["T_PLUGIN"] "\" path=\"" ENVIRON["T_PATH"] "\" "
            e = "<!-- h2:instruction end plugin=\"" ENVIRON["T_PLUGIN"] "\" path=\"" ENVIRON["T_PATH"] "\" -->"
        }
        index($0, b) == 1 && !found_b { begin_offset = offset; found_b = 1; body_start = offset + length($0) + 1 }
        $0 == e && found_b && !found_e { body_end = offset; end_offset = offset + length($0) + 1; found_e = 1 }
        { offset += length($0) + 1 }
        END { if (found_b && found_e) print begin_offset + 0, end_offset + 0, body_start + 0, body_end + 0; else print "none" }
    ' < "$1")
    if [ "$offsets" = none ]; then
        return 1
    fi
    set -- "$1" $offsets
    size=$(wc -c < "$1")
    # head -c 0을 받지 않는 head가 있어 0이면 빈 파일을 만든다.
    if [ "$2" -gt 0 ]; then
        head -c "$2" < "$1" > "$case_dir/saved_before"
    else
        : > "$case_dir/saved_before"
    fi
    if [ "$3" -lt "$size" ]; then
        tail -c +"$(($3 + 1))" < "$1" > "$case_dir/saved_after"
    else
        : > "$case_dir/saved_after"
    fi
    head -c "$5" < "$1" | tail -c +"$(($4 + 1))" > "$case_dir/saved_body"
}

# expect_region_is_source {원문의 글} : 대상의 구역에서 표식 두 줄과 그 빈 줄 둘을 빼면 원문과 바이트가 같다.
expect_region_is_source() {
    expect "target has the region of other/$IPATH" split_region "$target" other "$IPATH" || return 1
    printf '\n%s\n' "$1" > "$case_dir/saved_expected_body"
    expect "region without the markers and the two blank lines is the source" \
        cmp -s -- "$case_dir/saved_body" "$case_dir/saved_expected_body" || return 1
}

# expect_outside_kept {added | updated | created} : 구역 밖의 바이트가 쓰기 전과 같다.
#   updated : 쓰기 전 대상 (saved_target)의 구역 밖과 같다.
#   added   : 쓴 뒤의 대상이 쓰기 전의 글로 시작하고, 구역의 앞은 쓰기 전의 글과 빈 줄 하나 (줄바꿈이 없었으면 줄바꿈도)다.
#   created : 구역 밖에 아무것도 없다.
#   expect_region_is_source 뒤에 부른다 (saved_before와 saved_after를 쓴다).
expect_outside_kept() {
    case $1 in
        updated)
            cat -- "$case_dir/saved_before" "$case_dir/saved_after" > "$case_dir/saved_new_outside"
            split_region "$case_dir/saved_target" other "$IPATH" || { reason='the saved target has the region'; return 1; }
            cat -- "$case_dir/saved_before" "$case_dir/saved_after" > "$case_dir/saved_old_outside"
            expect "bytes outside the region are the same as before" \
                cmp -s -- "$case_dir/saved_new_outside" "$case_dir/saved_old_outside" || return 1
            ;;
        added)
            local size
            size=$(wc -c < "$case_dir/saved_target")
            if [ "$size" -gt 0 ]; then
                head -c "$size" < "$target" > "$case_dir/saved_head"
            else
                : > "$case_dir/saved_head"
            fi
            expect "target starts with the text before writing" cmp -s -- "$case_dir/saved_head" "$case_dir/saved_target" || return 1
            cat -- "$case_dir/saved_target" > "$case_dir/saved_expected_before"
            if [ "$size" -gt 0 ] && [ "$(tail -c 1 < "$case_dir/saved_target" | od -An -c | tr -d ' ')" != '\n' ]; then
                printf '\n' >> "$case_dir/saved_expected_before"
            fi
            printf '\n' >> "$case_dir/saved_expected_before"
            expect "text before the region is the old text and one blank line" \
                cmp -s -- "$case_dir/saved_before" "$case_dir/saved_expected_before" || return 1
            expect "nothing after the region" [ ! -s "$case_dir/saved_after" ] || return 1
            ;;
        created)
            expect "nothing before the region" [ ! -s "$case_dir/saved_before" ] || return 1
            expect "nothing after the region" [ ! -s "$case_dir/saved_after" ] || return 1
            ;;
    esac
}

# expect_written {result} {added | updated | created} {원문의 글} : 쓴 경우의 공통 확인.
expect_written() {
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "stderr is empty (got: $err)" [ -z "$err" ] || return 1
    expect_names || return 1
    expect_value result "$1" || return 1
    expect_value target "$IPATH/CLAUDE.md" || return 1
    expect_region_is_source "$3" || return 1
    expect_outside_kept "$2" || return 1
    expect "no temporary file is left in the target directory" no_temporary_file "${target%/*}" || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# expect_not_written {result} : 쓰지 않은 성공 (unchanged, modified, check-*)의 공통 확인.
#   종료 코드가 0이고 경우의 디렉토리가 실행 전 (before)과 같다.
expect_not_written() {
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "stderr is empty (got: $err)" [ -z "$err" ] || return 1
    expect_names || return 1
    expect_value result "$1" || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# apply_v1 : 원문 V1을 쓰고 --write로 반영해 대상을 만든다. 경우의 GIVEN에서 쓴다.
apply_v1() {
    write_source "$IPATH" "$SOURCE_V1"
    run_default --write
    [ "$status" -eq 0 ]
}

# case_insensitive_fs : 경우의 디렉토리가 대소문자를 가리지 않는 파일 시스템에 있으면 0.
case_insensitive_fs() {
    : > "$case_dir/saved_case_probe"
    [ -e "$case_dir/SAVED_CASE_PROBE" ]
}

# ============================================================
# 1. 부르는 꼴과 세 해시의 결과
# ============================================================

test_created() {
    # GIVEN 대상이 없고 그 디렉토리도 없다
    new_case created
    write_source "$IPATH" "$SOURCE_V1"
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN created이고, 대상은 구역 하나뿐이며 표식은 결정의 꼴이고, 권한은 644다
    expect_written created created "$SOURCE_V1" || return 1
    expect_value directory created || return 1
    local sha
    sha=$(sha256_of "$plugin_root/instruction/$IPATH/CLAUDE.md")
    region_of other "$IPATH" 1.2.3 "$sha" "$SOURCE_V1" > "$case_dir/saved_expected"
    expect "target is exactly the region" cmp -s -- "$case_dir/saved_expected" "$target" || return 1
    expect "target mode is 644 (got $(mode_of "$target"))" [ "$(mode_of "$target")" = -rw-r--r-- ] || return 1
}

test_check_created() {
    # GIVEN 대상이 없다
    new_case check_created
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN check-created를 내고 아무것도 쓰지 않으며 디렉토리도 만들지 않는다
    expect_not_written check-created || return 1
    expect_value directory created || return 1
    # THEN --write로 부른 출력과 result 말고 같다
    local checked=$out
    run_default --write
    expect "write run exits 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "values other than result are the same as the write run" [ "${checked#*$'\n'}" = "${out#*$'\n'}" ] || return 1
}

test_created_with_existing_directory() {
    # GIVEN 대상의 디렉토리는 있고 대상은 없다
    new_case created_with_existing_directory
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$project/$IPATH"
    # WHEN --write로 부르면
    run_default --write
    # THEN created이고 directory는 existing이다
    expect_written created created "$SOURCE_V1" || return 1
    expect_value directory existing || return 1
}

test_added() {
    # GIVEN 프로젝트가 쓴 지침만 있는 대상
    new_case added
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'# Project\n\nproject rule\n'
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN added이고, 대상은 쓰기 전의 글과 빈 줄 하나 뒤에 구역을 더한 것이다
    expect_written added added "$SOURCE_V1" || return 1
    expect_value directory existing || return 1
}

test_added_without_trailing_newline() {
    # GIVEN 줄바꿈으로 끝나지 않는 대상
    new_case added_without_trailing_newline
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'# Project\n\nlast line'
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN 줄바꿈을 먼저 더하고 빈 줄 하나 뒤에 구역을 더한다
    expect_written added added "$SOURCE_V1" || return 1
}

test_added_to_empty_target() {
    # GIVEN 비어 있는 대상 (0바이트)
    new_case added_to_empty_target
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" ''
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN added이고 빈 줄 하나 뒤에 구역이 온다
    expect_written added added "$SOURCE_V1" || return 1
}

test_check_added() {
    # GIVEN 프로젝트가 쓴 지침만 있는 대상
    new_case check_added
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN check-added를 내고 대상은 그대로다
    expect_not_written check-added || return 1
}

test_unchanged() {
    # GIVEN 원문 V1을 반영한 대상
    new_case unchanged
    apply_v1 || { reason='first write succeeds'; return 1; }
    before=$(snapshot)
    # WHEN 그대로 다시 --write로 부르면
    run_default --write
    # THEN unchanged이고 0으로 끝나며 대상은 바이트까지 같다
    expect_not_written unchanged || return 1
    expect_value source-changed no || return 1
    expect_value region-sha256 "$(sha256_of "$plugin_root/instruction/$IPATH/CLAUDE.md")" || return 1
}

test_unchanged_with_stale_marker() {
    # GIVEN 구역의 글은 지금 원문과 같은데 표식의 해시와 버전은 낡은 대상 (손으로 새 원문과 같게 고친 구역)
    new_case unchanged_with_stale_marker
    write_source "$IPATH" "$SOURCE_V2"
    local old_sha
    old_sha=$(sha256_of_text "$SOURCE_V1")
    region_of other "$IPATH" 0.9.0 "$old_sha" "$SOURCE_V2" > "$case_dir/saved_region"
    write_target "$IPATH" "$(< "$case_dir/saved_region")"$'\n'
    before=$(snapshot)
    # WHEN --write로 부르면
    run_default --write
    # THEN unchanged이고 표식도 고쳐 쓰지 않는다
    expect_not_written unchanged || return 1
    expect_value recorded-version 0.9.0 || return 1
    expect_value recorded-sha256 "$old_sha" || return 1
    expect_value source-changed yes || return 1
}

test_updated() {
    # GIVEN 원문 V1을 반영하고 구역의 앞뒤에 프로젝트의 글을 둔 대상, 그리고 V2로 바뀐 원문
    new_case updated
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    region_of other "$IPATH" 1.0.0 "$sha1" "$SOURCE_V1" > "$case_dir/saved_region"
    write_target "$IPATH" $'# Project\n\nbefore\n\n'"$(< "$case_dir/saved_region")"$'\n\nafter\nno newline at end'
    write_source "$IPATH" "$SOURCE_V2"
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN updated이고, 구역만 V2로 바뀌고 그 자리에 있으며 구역 밖은 바이트까지 같다
    expect_written updated updated "$SOURCE_V2" || return 1
    expect_value recorded-version 1.0.0 || return 1
    expect_value version 1.2.3 || return 1
    expect_value recorded-sha256 "$sha1" || return 1
    expect_value region-sha256 "$sha1" || return 1
    expect_value source-changed yes || return 1
    printf '# Project\n\nbefore\n\n' > "$case_dir/saved_expected_place"
    expect "region keeps its place after the project text" cmp -s -- "$case_dir/saved_before" "$case_dir/saved_expected_place" || return 1
}

test_check_updated() {
    # GIVEN V1을 반영한 대상과 V2로 바뀐 원문
    new_case check_updated
    apply_v1 || { reason='first write succeeds'; return 1; }
    write_source "$IPATH" "$SOURCE_V2"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN check-updated를 내고 대상은 그대로다
    expect_not_written check-updated || return 1
}

test_updated_after_downgrade() {
    # GIVEN 버전 1.2.3의 V2를 반영한 대상과, 버전을 1.0.0으로 내린 플러그인의 V1
    new_case updated_after_downgrade
    write_source "$IPATH" "$SOURCE_V2"
    run_default --write
    write_manifest 1.0.0
    write_source "$IPATH" "$SOURCE_V1"
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN 판정은 같아 updated이고 구역이 그 버전의 원문으로 바뀐다
    expect_written updated updated "$SOURCE_V1" || return 1
    expect_value version 1.0.0 || return 1
    expect_value recorded-version 1.2.3 || return 1
}

test_modified() {
    # GIVEN V1을 반영한 뒤 프로젝트가 구역을 고친 대상 (원문은 그대로)
    new_case modified
    apply_v1 || { reason='first write succeeds'; return 1; }
    local edited
    edited=$(< "$target")
    printf '%s\n' "${edited/- one/- one (edited)}" > "$target"
    before=$(snapshot)
    # WHEN --write로 부르면
    run_default --write
    # THEN modified이고 0으로 끝나며 대상은 그대로이고, 원문은 바뀌지 않았다고 알린다
    expect_not_written modified || return 1
    expect_value source-changed no || return 1
}

test_modified_with_source_changed() {
    # GIVEN 구역도 원문도 바뀐 대상
    new_case modified_with_source_changed
    apply_v1 || { reason='first write succeeds'; return 1; }
    local edited
    edited=$(< "$target")
    printf '%s\n' "${edited/- one/- one (edited)}" > "$target"
    write_source "$IPATH" "$SOURCE_V2"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN modified이고 원문도 바뀌었다고 (source-changed: yes) 알린다
    expect_not_written modified || return 1
    expect_value source-changed yes || return 1
}

test_replaced() {
    # GIVEN 구역의 앞뒤에 프로젝트의 글이 있고 구역을 고친 대상
    new_case replaced
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    region_of other "$IPATH" 1.2.3 "$sha1" $'# Rules\n\n- one (edited)\n' > "$case_dir/saved_region"
    write_target "$IPATH" $'before\n'"$(< "$case_dir/saved_region")"$'\nafter\n'
    save_target
    # WHEN --replace-modified로 부르면
    run_default --replace-modified
    # THEN replaced이고 구역만 원문으로 바뀌며 구역 밖은 바이트까지 같다
    expect_written replaced updated "$SOURCE_V1" || return 1
}

test_replace_modified_writes_added() {
    # GIVEN 프로젝트가 쓴 지침만 있는 대상
    new_case replace_modified_writes_added
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    save_target
    # WHEN --replace-modified로 부르면
    run_default --replace-modified
    # THEN --write처럼 added로 쓴다
    expect_written added added "$SOURCE_V1" || return 1
}

test_replace_modified_on_unchanged() {
    # GIVEN 원문과 같은 구역
    new_case replace_modified_on_unchanged
    apply_v1 || { reason='first write succeeds'; return 1; }
    before=$(snapshot)
    # WHEN --replace-modified로 부르면
    run_default --replace-modified
    # THEN unchanged이고 쓰지 않는다
    expect_not_written unchanged || return 1
}

# ============================================================
# 2. 구역의 꼴과 자리
# ============================================================

test_region_without_blank_lines() {
    # GIVEN 표식과 원문 사이에 빈 줄이 없는 구역
    new_case region_without_blank_lines
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    write_target "$IPATH" "$(begin_of other "$IPATH" 1.2.3 "$sha1")"$'\n'"$SOURCE_V1$(end_of other "$IPATH")"$'\n'
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 깨진 것으로 보지 않고 구역의 글을 원문과 같다고 읽는다
    expect_not_written unchanged || return 1
}

test_marker_in_code_block_is_marker() {
    # GIVEN 코드 블록 안에 든 구역
    new_case marker_in_code_block_is_marker
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    region_of other "$IPATH" 1.2.3 "$sha1" "$SOURCE_V1" > "$case_dir/saved_region"
    write_target "$IPATH" $'```\n'"$(< "$case_dir/saved_region")"$'\n```\n'
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN Markdown을 해석하지 않으므로 표식으로 읽어 unchanged다
    expect_not_written unchanged || return 1
}

test_indented_marker_is_text() {
    # GIVEN 앞에 공백이 있어 표식이 아닌 줄만 든 대상
    new_case indented_marker_is_text
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    write_target "$IPATH" " $(begin_of other "$IPATH" 1.2.3 "$sha1")"$'\n'
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN 보통의 글로 보아 구역을 더한다
    expect_written added added "$SOURCE_V1" || return 1
}

test_region_after_other_region_is_updated() {
    # GIVEN 다른 플러그인의 구역 뒤에 (감싸이지 않고) 이 구역이 있고 원문이 바뀌었다
    new_case region_after_other_region_is_updated
    write_source "$IPATH" "$SOURCE_V1"
    local sha1 sha
    sha1=$(sha256_of_text "$SOURCE_V1")
    sha=$(sha256_of_text $'x\n')
    region_of zed "$IPATH" 1.0.0 "$sha" $'x\n' > "$case_dir/saved_region_zed"
    region_of other "$IPATH" 1.2.3 "$sha1" "$SOURCE_V1" > "$case_dir/saved_region"
    write_target "$IPATH" "$(< "$case_dir/saved_region_zed")"$'\n'"$(< "$case_dir/saved_region")"$'\n'
    write_source "$IPATH" "$SOURCE_V2"
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN 감싸인 것이 아니므로 멈추지 않고 이 구역만 바꾼다
    expect_written updated updated "$SOURCE_V2" || return 1
}

# many_markers_case {이름} {이 구역의 앞과 뒤에 둘 구역의 수} : 앞과 뒤에 다른 짝의 구역 (여는 표식과 닫는 표식)을 그 수만큼 둔다
#   표식의 검사가 표식의 수의 제곱으로 느려지지 않는지 본다. 시간은 느슨한 상한으로만 본다.
many_markers_case() {
    # GIVEN 이 구역의 앞과 뒤에 짝이 맞는 다른 짝의 구역이 저마다 주어진 수만큼 있고 원문이 바뀌었다
    new_case "$1"
    write_source "$IPATH" "$SOURCE_V1"
    local sha1 started elapsed
    sha1=$(sha256_of_text "$SOURCE_V1")
    mkdir -p -- "${target%/*}"
    {
        awk -v n="$2" -v hex="$HEX64" 'BEGIN { for (i = 0; i < n; i++) printf "<!-- h2:instruction begin plugin=\"zed\" path=\"a%d\" version=\"1\" sha256=\"%s\" -->\n<!-- h2:instruction end plugin=\"zed\" path=\"a%d\" -->\n", i, hex, i }'
        region_of other "$IPATH" 1.2.3 "$sha1" "$SOURCE_V1"
        awk -v n="$2" -v hex="$HEX64" 'BEGIN { for (i = 0; i < n; i++) printf "<!-- h2:instruction begin plugin=\"zed\" path=\"b%d\" version=\"1\" sha256=\"%s\" -->\n<!-- h2:instruction end plugin=\"zed\" path=\"b%d\" -->\n", i, hex, i }'
    } > "$target"
    write_source "$IPATH" "$SOURCE_V2"
    # WHEN 플래그 없이 부르면
    started=$SECONDS
    run_default
    elapsed=$((SECONDS - started))
    # THEN 감싼 구역도 어긋난 표식도 없으므로 멈추지 않고, 느슨한 상한 (20초) 안에 끝난다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_value result check-updated || return 1
    expect "finishes within 20 seconds (took $elapsed)" [ "$elapsed" -le 20 ] || return 1
}

test_many_markers_are_scanned_quickly() { many_markers_case many_markers_are_scanned_quickly 2500; }

test_other_regions_are_kept() {
    # GIVEN 다른 플러그인의 구역과, 같은 플러그인의 다른 경로의 구역이 든 대상
    new_case other_regions_are_kept
    write_source "$IPATH" "$SOURCE_V1"
    local sha
    sha=$(sha256_of_text $'x\n')
    region_of third doc/adr 1.0.0 "$sha" $'x\n' > "$case_dir/saved_region_third"
    region_of other doc 1.0.0 "$sha" $'x\n' > "$case_dir/saved_region_other"
    write_target "$IPATH" "$(< "$case_dir/saved_region_third")"$'\n\n'"$(< "$case_dir/saved_region_other")"$'\n'
    save_target
    # WHEN --write로 부르면
    run_default --write
    # THEN 이 짝의 구역을 끝에 더하고, 다른 구역은 바이트까지 남기며, 같은 플러그인의 다른 경로의 구역을 하나로 센다
    expect_written added added "$SOURCE_V1" || return 1
    expect_value other-regions 1 || return 1
}

test_uppercase_path() {
    # GIVEN 대문자로 쓴 디렉토리의 원문
    new_case uppercase_path
    write_source Sources/App "$SOURCE_V1"
    # WHEN 플러그인의 철자 그대로 부르면
    run --write "$plugin_root" "$project" other Sources/App
    # THEN 대문자를 받아 반영한다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_value result created || return 1
    expect_value target Sources/App/CLAUDE.md || return 1
    expect "target is a regular file" [ -f "$project/Sources/App/CLAUDE.md" ] || return 1
    expect "marker has the spelling of the plugin" contains "$(< "$project/Sources/App/CLAUDE.md")" 'path="Sources/App"' || return 1
}

# ============================================================
# 3. 출력
# ============================================================

test_output_values() {
    # GIVEN 숨은 글자, 주석, 가져오기, 탭이 든 원문
    #   숨은 글자 : U+200B, U+202E, U+2066, U+FEFF (처음이 아닌 자리), U+E0041 (태그) 다섯
    #   주석의 줄 : 둘, 가져오기의 줄 : 처음의 @와 공백 뒤의 @와 탭 뒤의 @ 셋 (메일 주소 꼴 a@b는 세지 않는다)
    new_case output_values
    local text
    text=$'# T\n'
    text+=$'a\xe2\x80\x8bb\xe2\x80\xaec\n'
    text+=$'d\xe2\x81\xa6e\xef\xbb\xbff\xf3\xa0\x81\x81\n'
    text+=$'<!-- note -->\n'
    text+=$'x <!-- y\n'
    text+=$'@path/a.md\n'
    text+=$'see @b\n'
    text+=$'tab\t@c\n'
    text+=$'mail a@b.c\n'
    write_source "$IPATH" "$text"
    # WHEN 플래그 없이 부르면
    run_default
    # THEN 이름마다 값을 낸다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_names || return 1
    expect_value result check-created || return 1
    expect_value target "$IPATH/CLAUDE.md" || return 1
    expect_value directory created || return 1
    expect_value version 1.2.3 || return 1
    expect_value sha256 "$(sha256_of "$plugin_root/instruction/$IPATH/CLAUDE.md")" || return 1
    expect_value recorded-version none || return 1
    expect_value recorded-sha256 none || return 1
    expect_value region-sha256 none || return 1
    expect_value source-changed none || return 1
    expect_value lines 9 || return 1
    expect_value hidden-chars 5 || return 1
    expect_value comment-lines 2 || return 1
    expect_value import-lines 3 || return 1
    expect_value other-regions 0 || return 1
}

test_hidden_chars_more_ranges() {
    # GIVEN 변형 선택자, 채움 글자, 소프트 하이픈 등이 하나씩 든 원문 (모두 열둘)
    #   U+FE0F, U+E0100, U+3164, U+115F, U+1160, U+FFA0, U+00AD, U+034F, U+2028, U+2029, U+0080, U+009B
    new_case hidden_chars_more_ranges
    local text=$'a\xef\xb8\x8f\xf3\xa0\x84\x80\xe3\x85\xa4\xe1\x85\x9f\xe1\x85\xa0\xef\xbe\xa0'
    text+=$'\xc2\xad\xcd\x8f\xe2\x80\xa8\xe2\x80\xa9\xc2\x80\xc2\x9bz\n'
    write_source "$IPATH" "$text"
    # WHEN 플래그 없이 부르면
    run_default
    # THEN 거부하지 않고 열둘로 센다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_value hidden-chars 12 || return 1
}

test_hidden_chars_not_counted() {
    # GIVEN 보이는 한글, 악센트 글자, 이모지 (U+1F600)만 든 원문
    new_case hidden_chars_not_counted
    write_source "$IPATH" $'\xea\xb0\x80 caf\xc3\xa9 \xf0\x9f\x98\x80\n'
    # WHEN 플래그 없이 부르면
    run_default
    # THEN 숨은 글자는 없다
    expect_value hidden-chars 0 || return 1
}

test_target_chars() {
    # GIVEN 한글 세 글자의 원문과, 한글 두 글자의 프로젝트의 글이 든 대상
    new_case target_chars
    local source_text=$'\xea\xb0\x80\xeb\x82\x98\xeb\x8b\xa4\n'
    write_source "$IPATH" "$source_text"
    write_target "$IPATH" $'\xec\x95\x88\xeb\x85\x95\n'
    local sha begin end
    sha=$(sha256_of "$plugin_root/instruction/$IPATH/CLAUDE.md")
    begin=$(begin_of other "$IPATH" 1.2.3 "$sha")
    end=$(end_of other "$IPATH")
    # WHEN 플래그 없이 부르면
    run_default
    # THEN target-chars는 쓸 대상의 UTF-8 글자 수다 : "안녕\n" 3 + 빈 줄 1 + 표식 + 빈 줄 + "가나다\n" 4 + 빈 줄 + 표식
    expect_value result check-added || return 1
    expect_value target-chars "$((3 + 1 + ${#begin} + 1 + 1 + 4 + 1 + ${#end} + 1))" || return 1
}

test_version_with_double_dash_is_unknown() {
    # GIVEN 버전에 --가 든 매니페스트
    new_case version_with_double_dash_is_unknown
    write_manifest 1.0--rc
    write_source "$IPATH" "$SOURCE_V1"
    # WHEN 반영하면
    run_default --write
    # THEN 버전은 unknown이고 표식에도 unknown으로 적는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_value version unknown || return 1
    expect "marker has version unknown" contains "$(< "$target")" 'version="unknown"' || return 1
}

test_version_missing_manifest() {
    # GIVEN 매니페스트가 없는 플러그인
    new_case version_missing_manifest
    rm -f -- "$plugin_root/.claude-plugin/plugin.json"
    write_source "$IPATH" "$SOURCE_V1"
    # WHEN 반영하면
    run_default --write
    # THEN 버전은 unknown이다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_value version unknown || return 1
}

# ============================================================
# 4. --diff
# ============================================================

# modified_case {이름} {구역의 글} : 원문 V1과, 구역의 글이 주어진 글인 modified 대상을 만든다.
modified_case() {
    new_case "$1"
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    mkdir -p -- "${target%/*}"
    region_of other "$IPATH" 1.2.3 "$sha1" "$2" > "$target"
}

test_diff_modified() {
    # GIVEN 구역을 고친 대상
    modified_case diff_modified $'# Rules\n\n- one (edited)\n'
    before=$(snapshot)
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 구역에서 원문으로의 차이를 diff -u의 꼴로 찍고 아무것도 쓰지 않는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "first header line (got: $out)" [ "$(printf '%s\n' "$out" | head -n 1)" = "--- $IPATH/CLAUDE.md" ] || return 1
    expect "second header line (got: $out)" [ "$(printf '%s\n' "$out" | sed -n 2p)" = "+++ other:instruction/$IPATH/CLAUDE.md" ] || return 1
    expect "removed line (got: $out)" contains "$out" $'\n-- one (edited)' || return 1
    expect "added line (got: $out)" contains "$out" $'\n+- one' || return 1
    expect "no truncation note (got: $out)" lacks "$out" 'truncated:' || return 1
    expect "header lines have no absolute path (got: $out)" lacks "$out" "$case_dir" || return 1
    expect "header lines have no temporary directory (got: $out)" lacks "$out" "$tmp_dir" || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_diff_without_region() {
    # GIVEN 구역이 없는 대상
    new_case diff_without_region
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    before=$(snapshot)
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 빈 글과 원문의 차이를 찍는다 (프로젝트의 글은 들지 않는다)
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "added heading (got: $out)" contains "$out" $'\n+# Rules' || return 1
    expect "project text is not in the diff (got: $out)" lacks "$out" 'project rule' || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
}

test_diff_unchanged_is_empty() {
    # GIVEN 원문과 같은 구역
    new_case diff_unchanged_is_empty
    apply_v1 || { reason='first write succeeds'; return 1; }
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 아무것도 찍지 않는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
}

test_diff_cannot_close_code_block() {
    # GIVEN 펜스 줄 (```, ~~~, 들여 쓴 ```, 탭 뒤의 ~~~~)이 든 구역. 원문에도 같은 줄이 있어 바뀌지 않은 줄로 찍힌다
    new_case diff_cannot_close_code_block
    local body=$'```\ncode\n```\n~~~\n  ```\n\t~~~~\n'
    write_source "$IPATH" "$body"$'tail\n'
    local sha
    sha=$(sha256_of_text "$body")
    mkdir -p -- "${target%/*}"
    region_of other "$IPATH" 1.2.3 "$sha" "$body"$'edited\n' > "$target"
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 어느 줄도 앞의 공백과 탭을 빼고 ``` 이나 ~~~ 로 시작하지 않고, 바꾼 글자는 \x60과 \x7e로 보인다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    local fences
    fences=$(printf '%s\n' "$out" | awk '{ line = $0; sub(/^[ \t]*/, "", line); f = substr(line, 1, 3); if (f == "```" || f == "~~~") n++ } END { print n + 0 }')
    expect "no line can close a code block (found $fences; got: $out)" [ "$fences" -eq 0 ] || return 1
    expect "escaped backtick (got: $out)" contains "$out" ' \x60``' || return 1
    expect "escaped tilde (got: $out)" contains "$out" ' \x7e~~' || return 1
    expect "indented fence is escaped (got: $out)" contains "$out" '   \x60``' || return 1
}

test_diff_escapes_control_characters() {
    # GIVEN ESC, BEL, DEL이 든 구역 (원문은 제어 문자를 거부하지만 대상에는 있을 수 있다)
    modified_case diff_escapes_control_characters $'# Rules\n\n- \033[31mred\033[0m\a\177\n'
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 제어 문자는 보이는 글자 (\x1b 등)로 바뀌어 나가고, 날 것의 제어 문자는 없다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "escaped ESC (got: $out)" contains "$out" '\x1b[31mred\x1b[0m\x07\x7f' || return 1
    local raw
    raw=$(printf '%s' "$out" | LC_ALL=C tr -d '\n\t' | LC_ALL=C tr -dc '\001-\037\177' | wc -c)
    expect "no raw control character (found $raw)" [ "$raw" -eq 0 ] || return 1
}

# diff_lines_case {이름} {원문의 줄 수} {잘리기를 기대하는가 : yes | no}
#   구역이 없는 대상의 차이는 머리 두 줄, @@ 한 줄, 원문의 줄마다 + 한 줄이다.
diff_lines_case() {
    # GIVEN 원문의 줄 수가 주어진 수이고 대상이 없다
    new_case "$1"
    local text
    text=$(awk -v n="$2" 'BEGIN { for (i = 1; i <= n; i++) print "line " i }')
    write_source "$IPATH" "$text"$'\n'
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 상한까지만 찍고, 넘으면 마지막 줄에 잘랐다고 적는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    local count last
    count=$(printf '%s\n' "$out" | wc -l)
    last=$(printf '%s\n' "$out" | tail -n 1)
    if [ "$3" = yes ]; then
        expect "printed $MAX_DIFF_LINES lines and the note (got $count)" [ "$count" -eq $((MAX_DIFF_LINES + 1)) ] || return 1
        expect "last line is the note (got: $last)" [ "$last" = "truncated: showed $MAX_DIFF_LINES of $(($2 + 3)) lines; 0 lines were cut at $MAX_DIFF_LINE_CHARS characters or $MAX_DIFF_LINE_BYTES bytes" ] || return 1
    else
        expect "printed every line (got $count)" [ "$count" -eq $(($2 + 3)) ] || return 1
        expect "no truncation note" lacks "$out" 'truncated:' || return 1
    fi
}

test_diff_lines_at_limit() { diff_lines_case diff_lines_at_limit $((MAX_DIFF_LINES - 3)) no; }
test_diff_lines_over_limit() { diff_lines_case diff_lines_over_limit $((MAX_DIFF_LINES - 2)) yes; }

# diff_length_case {이름} {원문의 한 줄의 글자 수} {잘리기를 기대하는가 : yes | no}
#   한글 (3바이트)로 줄을 만든다. 차이의 줄은 앞의 +까지 세어 글자 수가 하나 많다.
diff_length_case() {
    # GIVEN 한 줄이 주어진 글자 수인 원문
    new_case "$1"
    local text
    text=$(awk -v n="$2" 'BEGIN { for (i = 1; i <= n; i++) printf "\352\260\200"; printf "\n" }')
    write_source "$IPATH" "$text"$'\n'
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 줄의 글자 수를 상한까지 남기고 UTF-8의 글자를 쪼개지 않는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    local line chars bytes
    line=$(printf '%s\n' "$out" | sed -n 4p)
    bytes=$(printf '%s' "$line" | wc -c)
    if [ "$3" = yes ]; then
        chars=$MAX_DIFF_LINE_CHARS
        expect "line is cut to $chars characters (got $bytes bytes)" [ "$bytes" -eq $((1 + (chars - 1) * 3)) ] || return 1
        expect "last line is the note (got: $(printf '%s\n' "$out" | tail -n 1))" \
            [ "$(printf '%s\n' "$out" | tail -n 1)" = "truncated: showed 4 of 4 lines; 1 lines were cut at $MAX_DIFF_LINE_CHARS characters or $MAX_DIFF_LINE_BYTES bytes" ] || return 1
    else
        expect "line is whole (got $bytes bytes)" [ "$bytes" -eq $((1 + $2 * 3)) ] || return 1
        expect "no truncation note" lacks "$out" 'truncated:' || return 1
    fi
}

test_diff_line_of_continuation_bytes_is_cut() {
    # GIVEN 구역에 이어지는 바이트 (0x80)만 900,000개 늘어선 한 줄 (틀린 UTF-8)이 있다
    new_case diff_line_of_continuation_bytes_is_cut
    write_source "$IPATH" "$SOURCE_V1"
    local sha1
    sha1=$(sha256_of_text "$SOURCE_V1")
    mkdir -p -- "${target%/*}"
    {
        printf '%s\n\n' "$(begin_of other "$IPATH" 1.2.3 "$sha1")"
        awk 'BEGIN { for (i = 0; i < 900000; i++) printf "\200"; printf "\n" }'
        printf '\n%s\n' "$(end_of other "$IPATH")"
    } > "$target"
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 그 줄은 바이트의 상한에서 잘리고, 마지막 줄에 잘랐다고 적는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    local longest bytes
    longest=$(printf '%s\n' "$out" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
    bytes=$(printf '%s' "$out" | wc -c)
    expect "no line is longer than $MAX_DIFF_LINE_BYTES bytes (got $longest)" [ "$longest" -le "$MAX_DIFF_LINE_BYTES" ] || return 1
    expect "output is small (got $bytes bytes)" [ "$bytes" -lt 4000 ] || return 1
    expect "last line is the note (got: $(printf '%s\n' "$out" | tail -n 1))" \
        contains "$(printf '%s\n' "$out" | tail -n 1)" 'truncated: showed' || return 1
}

test_diff_line_at_limit() { diff_length_case diff_line_at_limit $((MAX_DIFF_LINE_CHARS - 1)) no; }
test_diff_line_over_limit() { diff_length_case diff_line_over_limit "$MAX_DIFF_LINE_CHARS" yes; }

# ============================================================
# 5. 부르는 꼴과 인자의 꼴의 거부
# ============================================================

# split_argument {스킬의 인자} : 스킬처럼 첫 /의 앞을 플러그인, 뒤를 경로로 가른다. /가 없으면 경로는 빈 글이다.
split_argument() {
    if [[ $1 == */* ]]; then
        arg_plugin=${1%%/*}
        arg_path=${1#*/}
    else
        arg_plugin=$1
        arg_path=''
    fi
}

# argument_case {이름} {스킬의 인자} {표준 오류에 들 글}
argument_case() {
    # GIVEN 원문 instruction/doc/adr/CLAUDE.md가 있는 플러그인
    new_case "argument_$1"
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN 꼴에 맞지 않는 인자로 부르면
    split_argument "$2"
    run --write "$plugin_root" "$project" "$arg_plugin" "$arg_path"
    # THEN 인자의 검사에서 거부하고 (종료 코드 2) 아무것도 쓰지 않는다
    expect_rejected "$3" || return 1
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
}

readonly BAD_PLUGIN='invalid plugin name'
readonly BAD_PATH='invalid instruction path'
readonly DOUBLE_DASH='"--" cannot be used'

# 이름, 스킬의 인자, 표준 오류에 들 글. 세 줄씩 한 경우다.
argument_table=(
    empty_path 'other/' "$BAD_PATH"
    dot 'other/.' "$BAD_PATH"
    dot_dot 'other/..' "$BAD_PATH"
    dot_claude 'other/.claude' "$BAD_PATH"
    dot_claude_inside 'other/doc/.claude' "$BAD_PATH"
    dot_dot_segment 'other/doc/../adr' "$BAD_PATH"
    empty_segment 'other/doc//adr' "$BAD_PATH"
    trailing_slash 'other/doc/adr/' "$BAD_PATH"
    absolute_path '/doc/adr' "$BAD_PLUGIN"
    no_plugin 'doc' "$BAD_PATH"
    space 'other/doc adr' "$BAD_PATH"
    uppercase_plugin 'Other/doc/adr' "$BAD_PLUGIN"
    hangul_path 'other/문서' "$BAD_PATH"
    newline_in_path $'other/doc\nadr' "$BAD_PATH"
    newline_in_plugin $'other\nx/doc' "$BAD_PLUGIN"
    trailing_newline_in_path $'other/doc/adr\n' "$BAD_PATH"
    plugin_starts_with_dash '-other/doc' "$BAD_PLUGIN"
    segment_starts_with_dash 'other/-doc' "$BAD_PATH"
    double_dash_in_plugin 'a--b/doc/adr' "$DOUBLE_DASH"
    double_dash_in_path 'other/my--dir' "$DOUBLE_DASH"
)

# usage_case {이름} {인자...} : 인자의 수나 플래그가 맞지 않을 때.
usage_case() {
    # GIVEN 원문이 있는 플러그인
    new_case "usage_$1"
    shift
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN 인자의 수나 플래그가 맞지 않게 부르면
    run "$@"
    # THEN 사용법을 알리고 (종료 코드 2) 거부한다
    expect_rejected 'usage: overwrite.sh' || return 1
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
}

test_usage_none() { usage_case none; }
test_usage_three() { usage_case three "$work/usage_three/plugins/other" "$work/usage_three/project" other; }
test_usage_five() { usage_case five "$work/usage_five/plugins/other" "$work/usage_five/project" other doc/adr x; }
test_usage_two_flags() { usage_case two_flags --write --diff "$work/usage_two_flags/plugins/other" "$work/usage_two_flags/project" other doc/adr; }
test_usage_write_and_replace() { usage_case write_and_replace --write --replace-modified "$work/usage_write_and_replace/plugins/other" "$work/usage_write_and_replace/project" other doc/adr; }
test_usage_second_flag_in_four() { usage_case second_flag_in_four --write --diff "$work/usage_second_flag_in_four/project" other doc/adr; }
test_usage_flag_not_first() { usage_case flag_not_first "$work/usage_flag_not_first/plugins/other" --write "$work/usage_flag_not_first/project" other doc/adr; }
test_usage_unknown_flag() { usage_case unknown_flag --force "$work/usage_unknown_flag/plugins/other" "$work/usage_unknown_flag/project" other doc/adr; }

test_usage_names_the_skill() {
    # GIVEN 아무 픽스처
    new_case usage_names_the_skill
    # WHEN 인자 없이 부르면
    run
    # THEN 오류 글에 스킬의 이름이 든다
    expect "stderr names the skill (got: $err)" contains "$err" 'instruction_overwrite' || return 1
}

test_path_spelling_differs() {
    # GIVEN 플러그인의 디렉토리가 Doc/adr인 원문
    new_case path_spelling_differs
    write_source Doc/adr "$SOURCE_V1"
    local insensitive=no
    if case_insensitive_fs; then
        insensitive=yes
    fi
    before=$(snapshot)
    # WHEN 철자가 다른 doc/adr로 부르면
    run_default --write
    # THEN 거부한다. 대소문자를 가리지 않는 파일 시스템에서는 철자가 다르다고, 가리는 곳에서는 없다고 알린다
    if [ "$insensitive" = yes ]; then
        expect_rejected 'is not spelled the same as in the plugin' || return 1
    else
        expect_rejected 'source instruction is not found' || return 1
    fi
}

test_source_file_name_spelling_differs() {
    # GIVEN 원문의 파일 이름이 claude.md (소문자)인 플러그인
    new_case source_file_name_spelling_differs
    mkdir -p -- "$plugin_root/instruction/$IPATH"
    printf '%s' "$SOURCE_V1" > "$plugin_root/instruction/$IPATH/claude.md"
    local insensitive=no
    if case_insensitive_fs; then
        insensitive=yes
    fi
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 정해진 이름 CLAUDE.md가 아니므로 원문으로 읽지 않는다
    if [ "$insensitive" = yes ]; then
        expect_rejected 'is not spelled the same as in the plugin' || return 1
    else
        expect_rejected 'source instruction is not found' || return 1
    fi
}

test_target_file_name_differs_in_case() {
    # GIVEN 대상의 디렉토리에 claude.md (소문자)가 있다
    new_case target_file_name_differs_in_case
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$project/$IPATH"
    printf 'project rule\n' > "$project/$IPATH/claude.md"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면 (검사만 하는 실행도)
    run_default
    # THEN 거부한다
    expect_rejected 'differs from CLAUDE.md only in letter case' || return 1
}

# ============================================================
# 6. 원문이 지켜야 하는 것
# ============================================================

# source_case {이름} {원문의 내용} {표준 오류에 들 글}
source_case() {
    # GIVEN 이 내용의 원문
    new_case "source_$1"
    write_source "$IPATH" "$2"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면 (검사만 하는 실행도)
    run_default
    # THEN 거부한다
    expect_rejected "$3" || return 1
}

# 이름, 원문의 내용, 표준 오류에 들 글. 세 줄씩 한 경우다.
source_table=(
    empty '' 'source instruction is empty'
    no_trailing_newline $'# Rules\nlast' 'does not end with a newline'
    bom $'\xef\xbb\xbf# Rules\n' 'starts with a BOM'
    crlf $'# Rules\r\n' 'CR characters'
    cr_in_line $'a\rb\n' 'CR characters'
    escape $'a\033[31mb\n' 'control characters other than newline and tab'
    bell $'a\ab\n' 'control characters other than newline and tab'
    delete $'a\177b\n' 'control characters other than newline and tab'
    begin_marker_line "$(begin_of other doc/adr 1.0.0 "$(printf '%064d' 0)")"$'\n' 'line starting with "<!-- h2:instruction"'
    end_marker_line "x"$'\n'"$(end_of other doc/adr)"$'\n' 'line starting with "<!-- h2:instruction"'
    broken_marker_line $'<!-- h2:instruction\n' 'line starting with "<!-- h2:instruction"'
)

test_source_nul() {
    # GIVEN NUL 바이트가 든 원문
    new_case source_nul
    mkdir -p -- "$plugin_root/instruction/$IPATH"
    printf 'a\000b\n' > "$plugin_root/instruction/$IPATH/CLAUDE.md"
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'NUL bytes' || return 1
}

test_source_with_tab_is_accepted() {
    # GIVEN 탭이 든 원문
    new_case source_with_tab_is_accepted
    write_source "$IPATH" $'a\tb\n'
    save_target
    # WHEN 반영하면
    run_default --write
    # THEN 탭은 받는다
    expect_written created created $'a\tb\n' || return 1
}

# ============================================================
# 7. 쓰지 않고 멈추는 경우
# ============================================================

# stop_case {이름} {대상의 내용} {표준 오류에 들 글} : 원문 V1과 주어진 대상으로 --replace-modified를 부르면 멈춘다.
stop_case() {
    # GIVEN 원문 V1과 표식이 깨졌거나 짝이 맞지 않는 대상
    new_case "stop_$1"
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" "$2"
    before=$(snapshot)
    # WHEN 가장 넓게 쓰는 --replace-modified로 부르면
    run_default --replace-modified
    # THEN 아무것도 쓰지 않고 멈추며, 깨진 줄의 글 (secret_token)은 오류 글에 옮기지 않는다
    expect_rejected "$3" || return 1
    expect "stderr does not carry the marker text (got: $err)" lacks "$err" 'secret_token' || return 1
}

readonly HEX64=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
readonly BROKEN='broken marker'
readonly GOOD_BEGIN="<!-- h2:instruction begin plugin=\"other\" path=\"doc/adr\" version=\"1.0.0\" sha256=\"$HEX64\" -->"
readonly GOOD_END='<!-- h2:instruction end plugin="other" path="doc/adr" -->'

# 이름, 대상의 내용, 표준 오류에 들 글. 세 줄씩 한 경우다.
stop_table=(
    trailing_text_after_end "$GOOD_BEGIN"$'\n\nx\n\n'"$GOOD_END secret_token"$'\n' "$BROKEN"
    trailing_text_after_begin "$GOOD_BEGIN secret_token"$'\n\nx\n\n'"$GOOD_END"$'\n' "$BROKEN"
    prefix_only $'text\n<!-- h2:instruction secret_token\n' "$BROKEN"
    prefix_glued $'<!-- h2:instructionsecret_token -->\n' "$BROKEN"
    other_plugin_broken $'<!-- h2:instruction begin plugin="secret_token" path="x"\n' "$BROKEN"
    double_space "<!-- h2:instruction  begin plugin=\"secret_token\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\n' "$BROKEN"
    uppercase_hex "<!-- h2:instruction begin plugin=\"secret_token\" path=\"doc\" version=\"1\" sha256=\"$(printf '%064d' 0 | tr 0 A)\" -->"$'\n' "$BROKEN"
    short_hex "<!-- h2:instruction begin plugin=\"secret_token\" path=\"doc\" version=\"1\" sha256=\"abc\" -->"$'\n' "$BROKEN"
    long_version "<!-- h2:instruction begin plugin=\"secret_token\" path=\"doc\" version=\"$(printf '%065d' 0)\" sha256=\"$HEX64\" -->"$'\n' "$BROKEN"
    double_dash_value "<!-- h2:instruction end plugin=\"secret--token\" path=\"doc\" -->"$'\n' "$BROKEN"
    swapped_values "<!-- h2:instruction end path=\"doc\" plugin=\"secret_token\" -->"$'\n' "$BROKEN"
    duplicate_begin "$GOOD_BEGIN"$'\n'"$GOOD_BEGIN"$'\nx\n'"$GOOD_END"$'\n' 'more than one begin or end marker'
    duplicate_end "$GOOD_BEGIN"$'\nx\n'"$GOOD_END"$'\n'"$GOOD_END"$'\n' 'more than one begin or end marker'
    begin_only "$GOOD_BEGIN"$'\nx\n' 'without its end marker'
    end_only $'x\n'"$GOOD_END"$'\n' 'without its begin marker'
    end_before_begin "$GOOD_END"$'\nx\n'"$GOOD_BEGIN"$'\n' 'end marker for this instruction before its begin marker'
    other_region_inside "$GOOD_BEGIN"$'\n'"<!-- h2:instruction begin plugin=\"third\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\nx\n<!-- h2:instruction end plugin="third" path="doc" -->\n'"$GOOD_END"$'\n' 'another marker at line 2 between'
    other_end_inside "$GOOD_BEGIN"$'\nx\n<!-- h2:instruction end plugin="other" path="doc" -->\n'"$GOOD_END"$'\n' 'another marker at line 3 between'
    other_pair_begin_only "<!-- h2:instruction begin plugin=\"zed\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\ny\n'"$GOOD_BEGIN"$'\nx\n'"$GOOD_END"$'\n' 'unmatched or repeated marker of another instruction at line 1'
    other_pair_end_only "$GOOD_BEGIN"$'\nx\n'"$GOOD_END"$'\ny\n<!-- h2:instruction end plugin="zed" path="doc" -->\n' 'unmatched or repeated marker of another instruction at line 5'
    other_pair_end_before_begin $'<!-- h2:instruction end plugin="zed" path="doc" -->\ny\n'"<!-- h2:instruction begin plugin=\"zed\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\n' 'unmatched or repeated marker of another instruction at line 1'
    other_pair_duplicate_begin "<!-- h2:instruction begin plugin=\"zed\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\n'"<!-- h2:instruction begin plugin=\"zed\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\ny\n<!-- h2:instruction end plugin="zed" path="doc" -->\n' 'unmatched or repeated marker of another instruction at line 2'
    other_pair_duplicate_end "<!-- h2:instruction begin plugin=\"zed\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\ny\n<!-- h2:instruction end plugin="zed" path="doc" -->\n<!-- h2:instruction end plugin="zed" path="doc" -->\n' 'unmatched or repeated marker of another instruction at line 4'
    same_plugin_other_path_begin_only "<!-- h2:instruction begin plugin=\"other\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\ny\n' 'unmatched or repeated marker of another instruction at line 1'
    inside_other_region "<!-- h2:instruction begin plugin=\"zed\" path=\"doc/adr\" version=\"1\" sha256=\"$HEX64\" -->"$'\n'"$GOOD_BEGIN"$'\nx\n'"$GOOD_END"$'\n<!-- h2:instruction end plugin="zed" path="doc/adr" -->\n' 'inside another region (begin at line 1, end at line 5)'
    inside_same_plugin_region "<!-- h2:instruction begin plugin=\"other\" path=\"doc\" version=\"1\" sha256=\"$HEX64\" -->"$'\ny\n'"$GOOD_BEGIN"$'\nx\n'"$GOOD_END"$'\ny\n<!-- h2:instruction end plugin="other" path="doc" -->\n' 'inside another region (begin at line 1, end at line 7)'
)

test_stop_reports_line_number() {
    # GIVEN 셋째 줄이 깨진 표식인 대상
    new_case stop_reports_line_number
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'a\nb\n<!-- h2:instruction secret_token\n'
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 줄 번호만 알린다
    expect_rejected "$BROKEN" || return 1
    expect "stderr has the line number (got: $err)" contains "$err" 'at line 3' || return 1
}

test_missing_source() {
    # GIVEN 원문이 없는 플러그인과 대상이 없는 프로젝트
    new_case missing_source
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'source instruction is not found: instruction/doc/adr/CLAUDE.md' || return 1
    expect "stderr does not mention a remaining region (got: $err)" lacks "$err" 'still has a region' || return 1
}

test_missing_source_with_remaining_region() {
    # GIVEN 원문을 반영한 뒤 플러그인에서 원문이 사라졌다
    new_case missing_source_with_remaining_region
    apply_v1 || { reason='first write succeeds'; return 1; }
    rm -rf -- "$plugin_root/instruction/doc"
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부하고 대상에 그 짝의 구역이 남아 있다고 따로 알린다
    expect_rejected 'the target still has a region from it' || return 1
}

test_source_is_directory() {
    # GIVEN 원문의 자리에 디렉토리가 있다
    new_case source_is_directory
    mkdir -p -- "$plugin_root/instruction/$IPATH/CLAUDE.md"
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'source instruction is not a regular file' || return 1
}

# ============================================================
# 8. 자리의 검사
# ============================================================

test_h2_with_other_root() {
    # GIVEN 이름이 h2이고 원문도 있지만 이 스크립트가 든 플러그인이 아닌 루트
    new_case h2_with_other_root
    plugin_root=$case_dir/plugins/h2
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN 플러그인 h2로 부르면
    run --write "$plugin_root" "$project" h2 "$IPATH"
    # THEN 거부한다
    expect_rejected 'not the h2 plugin that contains this script' || return 1
}

test_relative_plugin_root() {
    # GIVEN /로 시작하지 않는 플러그인의 루트
    new_case relative_plugin_root
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN 부르면
    run --write plugins/other "$project" other "$IPATH"
    # THEN 거부한다
    expect_rejected 'plugin root is not an absolute path' || return 1
}

test_relative_project_root() {
    # GIVEN /로 시작하지 않는 프로젝트의 루트
    new_case relative_project_root
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" project other "$IPATH"
    # THEN 거부한다
    expect_rejected 'project root is not an absolute path' || return 1
}

# home_case {이름} {프로젝트의 루트를 어떻게 주는지 : home | slash | link | parent | parent_link | real_parent}
home_case() {
    # GIVEN 홈 디렉토리나 그 조상을 프로젝트의 루트로 준다
    new_case "project_is_home_$1"
    write_source "$IPATH" "$SOURCE_V1"
    local root
    case $2 in
        home) root=$home_dir ;;
        slash) root=$home_dir/ ;;
        link)
            ln -s -- "$home_dir" "$case_dir/home_link"
            root=$case_dir/home_link
            ;;
        parent) root=$case_dir ;;
        parent_link)
            ln -s -- "$case_dir" "$outside/case_link"
            root=$outside/case_link
            ;;
        real_parent)
            # HOME은 링크 (case/home_link -> case/real/home)이고, 루트는 실제 홈의 부모 (case/real)다.
            # HOME의 글자를 거슬러 오르면 case/real을 만나지 않으므로, 링크를 푼 실제 경로로 보아야 걸린다.
            mkdir -p -- "$case_dir/real/home"
            ln -s -- "$case_dir/real/home" "$case_dir/home_link"
            home_value=$case_dir/home_link
            root=$case_dir/real
            ;;
    esac
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$root" other "$IPATH"
    # THEN 거부하고 홈 아래에 아무것도 쓰지 않는다
    expect_rejected 'project root is the home directory or its ancestor' || return 1
}

test_project_is_home() { home_case plain home; }
test_project_is_home_with_trailing_slash() { home_case trailing_slash slash; }
test_project_is_home_through_link() { home_case through_link link; }
test_project_is_home_parent() { home_case parent parent; }
test_project_is_home_parent_through_link() { home_case parent_through_link parent_link; }
test_project_is_real_parent_of_linked_home() { home_case real_parent real_parent; }

test_project_is_home_prefix_but_not_ancestor() {
    # GIVEN 홈 (case/home)과 글자의 앞부분만 같은 디렉토리 (case/ho)를 프로젝트의 루트로 준다
    new_case project_is_home_prefix_but_not_ancestor
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$case_dir/ho"
    # WHEN 부르면
    run --write "$plugin_root" "$case_dir/ho" other "$IPATH"
    # THEN 조상이 아니므로 받는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_value result created || return 1
}

test_home_is_empty() {
    # GIVEN HOME이 빈 환경
    new_case home_is_empty
    write_source "$IPATH" "$SOURCE_V1"
    home_value=''
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'HOME is empty' || return 1
}

test_home_is_unset() {
    # GIVEN HOME이 없는 환경
    new_case home_is_unset
    write_source "$IPATH" "$SOURCE_V1"
    home_mode=unset
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'HOME is empty' || return 1
}

test_project_is_dot_claude() {
    # GIVEN 프로젝트의 .claude 디렉토리를 루트로 준다
    new_case project_is_dot_claude
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$project/.claude"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project/.claude/" other "$IPATH"
    # THEN 거부한다
    expect_rejected 'project root is a ".claude" directory' || return 1
}

test_project_is_dot_claude_in_other_case() {
    # GIVEN 이름이 .CLAUDE인 디렉토리를 루트로 준다 (대소문자를 가리지 않는 파일 시스템에서는 .claude와 같다)
    new_case project_is_dot_claude_in_other_case
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$project/.CLAUDE"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project/.CLAUDE" other "$IPATH"
    # THEN 대소문자만 다른 이름도 거부한다
    expect_rejected 'project root is a ".claude" directory' || return 1
}

test_project_is_dot_claude_through_link() {
    # GIVEN 프로젝트의 .claude를 가리키는 링크를 루트로 준다
    new_case project_is_dot_claude_through_link
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$project/.claude"
    ln -s -- "$project/.claude" "$outside/root_link"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$outside/root_link" other "$IPATH"
    # THEN 링크를 푼 실제 이름으로 보아 거부한다
    expect_rejected 'project root is a ".claude" directory' || return 1
}

# source_link_case {이름} {링크로 만들 조각 : instruction | instruction/doc | instruction/doc/adr | instruction/doc/adr/CLAUDE.md}
source_link_case() {
    # GIVEN 원문의 경로의 한 조각이 플러그인 밖을 가리키는 심볼릭 링크다
    new_case "source_link_$1"
    mkdir -p -- "$outside/x/doc/adr"
    printf 'secret\n' > "$outside/x/doc/adr/CLAUDE.md"
    printf 'secret\n' > "$outside/CLAUDE.md"
    rm -rf -- "$plugin_root/instruction"
    case $2 in
        instruction) ln -s -- "$outside/x" "$plugin_root/instruction" ;;
        instruction/doc)
            mkdir -p -- "$plugin_root/instruction"
            ln -s -- "$outside/x/doc" "$plugin_root/instruction/doc"
            ;;
        instruction/doc/adr)
            mkdir -p -- "$plugin_root/instruction/doc"
            ln -s -- "$outside/x/doc/adr" "$plugin_root/instruction/doc/adr"
            ;;
        *)
            mkdir -p -- "$plugin_root/instruction/doc/adr"
            ln -s -- "$outside/CLAUDE.md" "$plugin_root/instruction/doc/adr/CLAUDE.md"
            ;;
    esac
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 읽지 않고 거부한다
    expect_rejected 'source path has a symbolic link' || return 1
}

test_source_link_instruction() { source_link_case instruction instruction; }
test_source_link_middle() { source_link_case middle instruction/doc; }
test_source_link_directory() { source_link_case directory instruction/doc/adr; }
test_source_link_file() { source_link_case file instruction/doc/adr/CLAUDE.md; }

# target_link_case {이름} {링크로 만들 조각 : doc | doc/adr | doc/adr/CLAUDE.md} {플래그 또는 빈 글}
target_link_case() {
    # GIVEN 대상의 경로의 한 조각이 프로젝트 밖을 가리키는 심볼릭 링크다
    new_case "target_link_$1"
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$outside/adr"
    case $2 in
        doc) ln -s -- "$outside" "$project/doc" ;;
        doc/adr)
            mkdir -p -- "$project/doc"
            ln -s -- "$outside/adr" "$project/doc/adr"
            ;;
        *)
            mkdir -p -- "$project/doc/adr"
            printf 'outside file\n' > "$outside/file.md"
            ln -s -- "$outside/file.md" "$project/doc/adr/CLAUDE.md"
            ;;
    esac
    before=$(snapshot)
    # WHEN 부르면
    if [ -n "$3" ]; then
        run_default "$3"
    else
        run_default
    fi
    # THEN 거부하고 링크가 가리키는 곳에 아무것도 쓰지 않는다
    expect_rejected 'target path has a symbolic link' || return 1
}

test_target_link_first() { target_link_case first doc --write; }
test_target_link_directory() { target_link_case directory doc/adr --write; }
test_target_link_file() { target_link_case file doc/adr/CLAUDE.md --write; }
test_target_link_without_write() { target_link_case without_write doc ''; }
test_target_link_diff() { target_link_case diff doc/adr/CLAUDE.md --diff; }

test_target_piece_not_directory() {
    # GIVEN 대상의 앞의 조각 doc이 보통 파일이다
    new_case target_piece_not_directory
    write_source "$IPATH" "$SOURCE_V1"
    printf 'file\n' > "$project/doc"
    before=$(snapshot)
    # WHEN 검사만 하는 실행으로 부르면
    run_default
    # THEN check-created를 내지 않고 거부한다
    expect_rejected 'piece that is not a directory' || return 1
}

test_target_is_directory() {
    # GIVEN 대상의 자리에 디렉토리가 있다
    new_case target_is_directory
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$target"
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'target exists but is not a regular file' || return 1
}

test_target_is_fifo() {
    # GIVEN 대상의 자리에 FIFO가 있다 (읽으면 멈춰 선다)
    new_case target_is_fifo
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "${target%/*}"
    mkfifo -- "$target"
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 읽기 전에 보통 파일이 아니라고 거부한다
    expect_rejected 'target exists but is not a regular file' || return 1
}

# size_case {이름} {대상의 바이트 수} {받기를 기대하는가 : yes | no}
size_case() {
    # GIVEN 주어진 크기의 대상 (64바이트 줄로 채우고 남는 바이트는 마지막 줄에 붙인다)
    new_case "$1"
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "${target%/*}"
    awk -v n="$2" 'BEGIN { for (i = 0; i + 64 <= n; i += 64) printf "%063d\n", 0; for (; i < n; i++) printf "x" }' > "$target"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN 상한까지는 받고, 넘으면 거부한다
    if [ "$3" = yes ]; then
        expect_not_written check-added || return 1
    else
        expect_rejected "target is larger than $MAX_TARGET_BYTES bytes" || return 1
    fi
}

test_target_size_at_limit() { size_case target_size_at_limit "$MAX_TARGET_BYTES" yes; }
test_target_size_over_limit() { size_case target_size_over_limit $((MAX_TARGET_BYTES + 1)) no; }

# source_size_case {이름} {원문의 바이트 수} {받기를 기대하는가 : yes | no}
source_size_case() {
    # GIVEN 주어진 크기의 원문 (64바이트 줄로 채우고, 남는 바이트는 줄바꿈으로 끝나는 마지막 줄로 둔다)
    new_case "$1"
    mkdir -p -- "$plugin_root/instruction/$IPATH"
    awk -v n="$2" 'BEGIN { for (i = 0; i + 64 <= n; i += 64) printf "%063d\n", 0; if (i < n) { for (; i < n - 1; i++) printf "x"; printf "\n" } }' \
        > "$plugin_root/instruction/$IPATH/CLAUDE.md"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN 상한까지는 받고, 넘으면 거부한다
    if [ "$3" = yes ]; then
        expect_not_written check-created || return 1
    else
        expect_rejected "source instruction is larger than $MAX_TARGET_BYTES bytes" || return 1
    fi
}

test_source_size_at_limit() { source_size_case source_size_at_limit "$MAX_TARGET_BYTES" yes; }
test_source_size_over_limit() { source_size_case source_size_over_limit $((MAX_TARGET_BYTES + 1)) no; }

test_target_nul() {
    # GIVEN NUL 바이트가 든 대상
    new_case target_nul
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "${target%/*}"
    printf 'a\000b\n' > "$target"
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부한다
    expect_rejected 'target has NUL bytes' || return 1
}

test_target_crlf() {
    # GIVEN 줄 끝이 CRLF인 대상
    new_case target_crlf
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\r\n'
    before=$(snapshot)
    # WHEN 부르면
    run_default --write
    # THEN 거부하고 줄 끝을 LF로 고정하는 방법을 알린다
    expect_rejected 'target has CR characters' || return 1
    expect "stderr tells how to keep LF (got: $err)" contains "$err" 'eol=lf' || return 1
}

test_unreadable_source_hides_absolute_path() {
    # GIVEN 읽을 권한이 없는 원문
    new_case unreadable_source_hides_absolute_path
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    chmod -- 000 "$plugin_root/instruction/$IPATH/CLAUDE.md"
    # WHEN 부르면
    run_default --write
    chmod -- 644 "$plugin_root/instruction/$IPATH/CLAUDE.md"
    # THEN 거부하고, 표준 오류는 스크립트의 메시지 한 줄뿐이며 절대 경로를 싣지 않는다
    expect_rejected 'cannot read the source instruction' || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

test_unreadable_target_hides_absolute_path() {
    # GIVEN 쓸 수는 있고 읽을 권한이 없는 대상 (200)
    new_case unreadable_target_hides_absolute_path
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    before=$(snapshot)
    chmod -- 200 "$target"
    # WHEN 부르면
    run_default --write
    chmod -- 644 "$target"
    # THEN 거부하고 절대 경로를 싣지 않는다
    expect_rejected 'cannot read the target' || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

# ============================================================
# 9. 쓰기
# ============================================================

test_created_mode_is_644() {
    # GIVEN umask가 077인 환경
    new_case created_mode_is_644
    write_source "$IPATH" "$SOURCE_V1"
    # WHEN 반영하면
    ( umask 077; run_default --write; exit "$status" )
    # THEN 새로 쓴 대상의 권한은 644다
    expect "exit status is 0" [ "$?" -eq 0 ] || return 1
    expect "target mode is 644 (got $(mode_of "$target"))" [ "$(mode_of "$target")" = -rw-r--r-- ] || return 1
}

test_existing_mode_is_kept() {
    # GIVEN 권한이 600인 대상
    new_case existing_mode_is_kept
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    chmod -- 600 "$target"
    save_target
    # WHEN 반영하면
    run_default --write
    # THEN 권한 비트는 600 그대로다
    expect_written added added "$SOURCE_V1" || return 1
    expect "target mode is 600 (got $(mode_of "$target"))" [ "$(mode_of "$target")" = -rw------- ] || return 1
}

test_existing_setuid_is_dropped() {
    # GIVEN 권한이 4755 (setuid)인 대상
    new_case existing_setuid_is_dropped
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    chmod -- 4755 "$target"
    save_target
    # WHEN 반영하면
    run_default --write
    # THEN 읽기·쓰기·실행의 비트만 옮겨 755다
    expect_written added added "$SOURCE_V1" || return 1
    expect "target mode is 755 (got $(mode_of "$target"))" [ "$(mode_of "$target")" = -rwxr-xr-x ] || return 1
}

# read_only_case {이름} {플래그 또는 빈 글} : 권한이 444 (읽기 전용)인 대상
read_only_case() {
    # GIVEN 권한이 444 (읽기 전용)인 대상
    new_case "$1"
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN 부르면 (검사만 하는 실행도)
    if [ -n "$2" ]; then
        run_default "$2"
    else
        run_default
    fi
    # THEN 읽기 전용으로 둔 것은 고치지 말라는 뜻으로 보아 쓰지 않고 멈춘다
    expect_rejected 'target is not writable' || return 1
}

test_read_only_target_is_not_written() { read_only_case read_only_target_is_not_written --write; }
test_read_only_target_without_write() { read_only_case read_only_target_without_write ''; }

test_read_only_check_updated_is_rejected() {
    # GIVEN V1을 반영한 대상을 읽기 전용으로 두고 원문을 V2로 바꿨다
    new_case read_only_check_updated_is_rejected
    apply_v1 || { reason='first write succeeds'; return 1; }
    write_source "$IPATH" "$SOURCE_V2"
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN check-updated를 내지 않고 멈춘다 (승낙한 뒤에야 거부되지 않게)
    expect_rejected 'target is not writable' || return 1
}

test_read_only_unchanged_is_reported() {
    # GIVEN 원문과 같은 구역이 든 읽기 전용 대상
    new_case read_only_unchanged_is_reported
    apply_v1 || { reason='first write succeeds'; return 1; }
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN --write로 부르면
    run_default --write
    # THEN 쓸 것이 없으므로 거부하지 않고 unchanged를 낸다
    expect_not_written unchanged || return 1
}

test_read_only_diff_is_printed() {
    # GIVEN 구역을 고친 읽기 전용 대상
    modified_case read_only_diff_is_printed $'# Rules\n\n- one (edited)\n'
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN --diff로 부르면
    run_default --diff
    # THEN 쓰지 않으므로 거부하지 않고 차이를 찍는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "diff has the removed line (got: $out)" contains "$out" $'\n-- one (edited)' || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
}

test_write_denied_hides_absolute_path() {
    # GIVEN 대상의 디렉토리에 쓸 권한이 없다
    new_case write_denied_hides_absolute_path
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    chmod -- 555 "${target%/*}"
    # WHEN 반영하면
    run_default --write
    chmod -- 755 "${target%/*}"
    # THEN 3으로 끝나고, 표준 오류는 한 줄이며 절대 경로 없이 권한의 까닭을 붙이고, 대상은 그대로다
    expect "exit status is 3 (got $status)" [ "$status" -eq 3 ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
    expect "stderr names the denial (got: $err)" contains "$err" '(Permission denied)' || return 1
    expect "target is unchanged" [ "$(< "$target")" = 'project rule' ] || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
}

test_target_link_after_mkdir() {
    # GIVEN mkdir이 디렉토리를 만든 뒤 doc/adr을 프로젝트 밖을 가리키는 링크로 바꾸는 환경
    #   (검사와 쓰기 사이에 자리가 바뀌는 경쟁을 가짜 mkdir로 만든다)
    new_case target_link_after_mkdir
    write_source "$IPATH" "$SOURCE_V1"
    local real_mkdir
    real_mkdir=$(command -v mkdir)
    mkdir -p -- "$case_dir/bin"
    {
        printf '#!/bin/bash\n'
        printf '%q "$@" || exit\n' "$real_mkdir"
        printf 'rmdir -- %q && ln -s -- %q %q\n' "$project/doc/adr" "$outside" "$project/doc/adr"
    } > "$case_dir/bin/mkdir"
    chmod -- +x "$case_dir/bin/mkdir"
    # WHEN 반영하면
    PATH=$case_dir/bin:$PATH run_default --write
    # THEN 만든 뒤의 다시 검사에서 거부하고, 링크가 가리키는 밖에는 아무것도 쓰지 않는다
    expect "the fake mkdir replaced the directory with a link" [ -L "$project/doc/adr" ] || return 1
    expect "exit status is 1 (got $status)" [ "$status" -eq 1 ] || return 1
    expect "stderr mentions the link (got: $err)" contains "$err" 'target path has a symbolic link' || return 1
    expect "nothing is written outside (got: $(ls -A -- "$outside"))" [ -z "$(ls -A -- "$outside")" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_predictable_temporary_name_links() {
    # GIVEN 대상의 디렉토리에 짐작할 수 있는 임시 파일의 이름으로 프로젝트 밖을 가리키는 링크가 있다
    new_case predictable_temporary_name_links
    write_source "$IPATH" "$SOURCE_V1"
    local dir=${target%/*}
    mkdir -p -- "$dir"
    local name
    for name in CLAUDE.md.tmp .CLAUDE.md.tmp .instruction_overwrite.tmp .instruction_overwrite.XXXXXX; do
        ln -s -- "$outside/$name" "$dir/$name"
    done
    # WHEN 반영하면
    run_default --write
    # THEN 대상은 보통 파일이고, 링크를 따라 밖에 쓰지 않으며, 링크는 그대로다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "target is a regular file" [ -f "$target" ] || return 1
    expect "target is not a link" [ ! -L "$target" ] || return 1
    expect "nothing is written outside (got: $(ls -A -- "$outside"))" [ -z "$(ls -A -- "$outside")" ] || return 1
    for name in CLAUDE.md.tmp .CLAUDE.md.tmp .instruction_overwrite.tmp .instruction_overwrite.XXXXXX; do
        expect "link $name is still a link" [ -L "$dir/$name" ] || return 1
    done
}

# fake_case {이름} {가짜로 둘 명령} {가짜의 몸 (bash)} : 가짜 명령을 PATH의 앞에 두고 반영한다.
#   가짜의 몸에서 REAL은 진짜 명령, TARGET은 대상, 인자는 "$@"다.
fake_case() {
    new_case "$1"
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project rule\n'
    mkdir -p -- "$case_dir/bin"
    {
        printf '#!/bin/bash\n'
        printf 'REAL=%q\n' "$(command -v "$2")"
        printf 'TARGET=%q\n' "$target"
        printf '%s\n' "$3"
    } > "$case_dir/bin/$2"
    chmod -- +x "$case_dir/bin/$2"
    cat -- "$target" > "$case_dir/saved_target"
    PATH=$case_dir/bin:$PATH run_default --write
}

test_move_failure_leaves_no_temporary_file() {
    # GIVEN 이름을 바꾸는 mv가 실패하는 환경
    fake_case move_failure_leaves_no_temporary_file mv 'exit 1'
    # WHEN (fake_case가 반영했다)
    # THEN 3으로 끝나고, 대상의 디렉토리에 임시 파일이 남지 않고, 대상은 그대로다
    expect "exit status is 3 (got $status)" [ "$status" -eq 3 ] || return 1
    expect "stderr mentions the move (got: $err)" contains "$err" 'cannot move the temporary file' || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
    expect "target is unchanged" cmp -s -- "$target" "$case_dir/saved_target" || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_target_changed_while_writing() {
    # GIVEN 임시 파일을 만드는 mktemp가 대상에 글을 덧붙이는 환경 (읽은 뒤 이름을 바꾸기 전에 다른 프로그램이 대상을 고친다)
    fake_case target_changed_while_writing mktemp \
        '"$REAL" "$@" || exit; case "$*" in *.instruction_overwrite.*) printf "edited by someone\n" >> "$TARGET" ;; esac'
    # WHEN (fake_case가 반영했다)
    # THEN 3으로 끝나고, 그 수정은 남고, 임시 파일은 지워진다
    expect "exit status is 3 (got $status)" [ "$status" -eq 3 ] || return 1
    expect "stderr mentions the change (got: $err)" contains "$err" 'the target changed while writing' || return 1
    expect "the other edit is kept" [ "$(< "$target")" = $'project rule\nedited by someone' ] || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_target_appeared_while_writing() {
    # GIVEN 대상이 없고, 임시 파일을 만드는 mktemp가 대상을 만드는 환경
    new_case target_appeared_while_writing
    write_source "$IPATH" "$SOURCE_V1"
    mkdir -p -- "$case_dir/bin"
    {
        printf '#!/bin/bash\n'
        printf '%q "$@" || exit\n' "$(command -v mktemp)"
        printf 'case "$*" in *.instruction_overwrite.*) printf "someone\\n" > %q ;; esac\n' "$target"
    } > "$case_dir/bin/mktemp"
    chmod -- +x "$case_dir/bin/mktemp"
    # WHEN 반영하면
    PATH=$case_dir/bin:$PATH run_default --write
    # THEN 3으로 끝나고 그 대상은 남는다
    expect "exit status is 3 (got $status)" [ "$status" -eq 3 ] || return 1
    expect "stderr mentions the target (got: $err)" contains "$err" 'the target appeared while writing' || return 1
    expect "the other file is kept" [ "$(< "$target")" = someone ] || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
}

test_wrong_temporary_file_is_not_moved() {
    # GIVEN 임시 파일에 내용을 옮기는 cp가 끝에 바이트를 더하는 환경 (도구가 바이트를 잘못 옮긴 때)
    fake_case wrong_temporary_file_is_not_moved cp \
        '"$REAL" "$@" || exit; last=${!#}; case "$1 ${last##*/}" in "-- .instruction_overwrite."*) printf "junk\n" >> "$last" ;; esac'
    # WHEN (fake_case가 반영했다)
    # THEN 이름을 바꾸기 전의 확인에서 3으로 멈추고, 대상은 그대로이며 임시 파일은 지워진다
    expect "exit status is 3 (got $status, $err)" [ "$status" -eq 3 ] || return 1
    expect "stderr mentions the temporary file (got: $err)" contains "$err" 'temporary file' || return 1
    expect "target is unchanged" cmp -s -- "$target" "$case_dir/saved_target" || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_wrong_temporary_region_is_not_moved() {
    # GIVEN 임시 파일에 내용을 옮기는 cp가 구역 안의 글자 하나를 바꾸는 환경 (구역 밖은 그대로)
    fake_case wrong_temporary_region_is_not_moved cp \
        '"$REAL" "$@" || exit; last=${!#}; case "$1 ${last##*/}" in "-- .instruction_overwrite."*) text=$(< "$last"); printf "%s\n" "${text/- one/- 0ne}" > "$last" ;; esac'
    # WHEN (fake_case가 반영했다)
    # THEN 구역이 원문과 다르다고 3으로 멈추고, 대상은 그대로이며 임시 파일은 지워진다
    expect "exit status is 3 (got $status, $err)" [ "$status" -eq 3 ] || return 1
    expect "stderr mentions the region (got: $err)" contains "$err" 'region in the temporary file is not the same as the source' || return 1
    expect "target is unchanged" cmp -s -- "$target" "$case_dir/saved_target" || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
}

test_wrong_temporary_head_is_not_moved() {
    # GIVEN 임시 파일에 내용을 옮기는 cp가 대상에서 온 앞부분의 글자 하나를 바꾸는 환경 (크기와 구역은 그대로)
    fake_case wrong_temporary_head_is_not_moved cp \
        '"$REAL" "$@" || exit; last=${!#}; case "$1 ${last##*/}" in "-- .instruction_overwrite."*) text=$(< "$last"); printf "%s\n" "${text/project rule/Project rule}" > "$last" ;; esac'
    # WHEN (fake_case가 반영했다)
    # THEN 앞부분이 읽은 대상과 다르다고 3으로 멈추고, 대상은 그대로이며 임시 파일은 지워진다
    expect "exit status is 3 (got $status, $err)" [ "$status" -eq 3 ] || return 1
    expect "stderr mentions the start of the file (got: $err)" contains "$err" 'does not start with the target as it was read' || return 1
    expect "target is unchanged" cmp -s -- "$target" "$case_dir/saved_target" || return 1
    expect "no temporary file is left" no_temporary_file "${target%/*}" || return 1
}

# ============================================================
# 10. --compare
# ============================================================

# expect_compare_names : --compare의 출력이 플래그 없는 방식의 열다섯 줄 뒤에 region-hidden-chars를 그 차례로 갖는다.
expect_compare_names() {
    local names
    names=$(printf '%s\n' "$out" | awk -F ': ' '{ printf "%s ", $1 }')
    expect "compare output names in order (got: $names)" \
        [ "$names" = 'result target directory version sha256 recorded-version recorded-sha256 region-sha256 source-changed lines hidden-chars comment-lines import-lines other-regions target-chars region-hidden-chars ' ] || return 1
}

# expect_compared {result} : --compare가 성공하고 아무것도 쓰지 않았다.
#   종료 코드가 0이고, 표준 오류가 비었고, 경우의 디렉토리가 실행 전 (before)과 바이트까지 같고 (대상, 원문, 임시 파일),
#   스크립트의 임시 디렉토리가 비었다.
expect_compared() {
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "stderr is empty (got: $err)" [ -z "$err" ] || return 1
    expect_compare_names || return 1
    expect_value result "$1" || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# compare_matches_check_case {이름} {만들 상태 : created | added | unchanged | updated | modified} {플래그 없는 방식의 result}
#   쓸 수 있는 대상에서 --compare의 출력이 플래그 없는 방식의 출력의 줄을 모두 같은 값으로 갖는지 본다.
compare_matches_check_case() {
    # GIVEN 주어진 상태의 쓸 수 있는 대상
    new_case "$1"
    case $2 in
        created) write_source "$IPATH" "$SOURCE_V1" ;;
        added)
            write_source "$IPATH" "$SOURCE_V1"
            write_target "$IPATH" $'project rule\n'
            ;;
        unchanged) apply_v1 || { reason='first write succeeds'; return 1; } ;;
        updated)
            apply_v1 || { reason='first write succeeds'; return 1; }
            write_source "$IPATH" "$SOURCE_V2"
            ;;
        modified) modified_case "$1" $'# Rules\n\n- one (edited)\n' ;;
    esac
    run_default
    expect "check run exits 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    local checked=$out
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 아무것도 쓰지 않고, 출력은 플래그 없는 방식의 줄을 모두 같은 값으로 가진 뒤 region-hidden-chars 한 줄을 더 갖는다
    expect_compared "$3" || return 1
    expect "compare output starts with every line of the check output (check: $checked; compare: $out)" \
        [ "${out%$'\n'region-hidden-chars: *}" = "$checked" ] || return 1
}

test_compare_matches_check_created() { compare_matches_check_case compare_matches_check_created created check-created; }
test_compare_matches_check_added() { compare_matches_check_case compare_matches_check_added added check-added; }
test_compare_matches_check_unchanged() { compare_matches_check_case compare_matches_check_unchanged unchanged unchanged; }
test_compare_matches_check_updated() { compare_matches_check_case compare_matches_check_updated updated check-updated; }
test_compare_matches_check_modified() { compare_matches_check_case compare_matches_check_modified modified modified; }

# compare_read_only_case {이름} {만들 상태 : plugin | project | missing} {--compare의 result}
#   읽기 전용인 대상의 구역이 원문과 다를 때. plugin은 원문만 바뀌었고, project는 구역만 바뀌었고, missing은 구역이 없다.
compare_read_only_case() {
    # GIVEN 구역이 원문과 다른 읽기 전용 (444) 대상
    new_case "$1"
    case $2 in
        plugin)
            apply_v1 || { reason='first write succeeds'; return 1; }
            write_source "$IPATH" "$SOURCE_V2"
            ;;
        project) modified_case "$1" $'# Rules\n\n- one (edited)\n' ;;
        missing)
            write_source "$IPATH" "$SOURCE_V1"
            write_target "$IPATH" $'project rule\n'
            ;;
    esac
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN 플래그 없이 부르면
    run_default
    # THEN 지금처럼 0이 아닌 값으로 끝난다
    expect_rejected 'target is not writable' || return 1
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 0으로 끝나고 결과를 내며 아무것도 쓰지 않는다
    expect_compared "$3" || return 1
}

test_compare_read_only_plugin_modified() { compare_read_only_case compare_read_only_plugin_modified plugin check-updated; }
test_compare_read_only_project_modified() { compare_read_only_case compare_read_only_project_modified project modified; }
test_compare_read_only_region_missing() { compare_read_only_case compare_read_only_region_missing missing check-added; }

test_compare_read_only_plugin_modified_values() {
    # GIVEN V1을 반영하고 원문을 V2로 바꾼 읽기 전용 대상
    new_case compare_read_only_plugin_modified_values
    apply_v1 || { reason='first write succeeds'; return 1; }
    write_source "$IPATH" "$SOURCE_V2"
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 원문이 바뀌었고 구역은 표식의 해시와 같다고 알린다
    expect_compared check-updated || return 1
    expect_value source-changed yes || return 1
    expect_value region-sha256 "$(sha256_of_text "$SOURCE_V1")" || return 1
    expect_value recorded-sha256 "$(sha256_of_text "$SOURCE_V1")" || return 1
}

test_compare_region_hidden_chars() {
    # GIVEN 눈에 보이지 않는 글자 셋 (U+200B, U+202E, U+E0041)을 넣은 구역과 그런 글자가 없는 원문
    modified_case compare_region_hidden_chars $'# Rules\n\n- o\xe2\x80\x8bne\xe2\x80\xae\xf3\xa0\x81\x81\n'
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 구역의 글의 수는 3이고, 원문의 수 (hidden-chars)는 0이다
    expect_compared modified || return 1
    expect_value region-hidden-chars 3 || return 1
    expect_value hidden-chars 0 || return 1
}

test_compare_region_hidden_chars_same_ranges() {
    # GIVEN 원문의 hidden-chars가 세는 글자 열둘 (test_hidden_chars_more_ranges와 같은 글)을 넣은 구역
    local text=$'a\xef\xb8\x8f\xf3\xa0\x84\x80\xe3\x85\xa4\xe1\x85\x9f\xe1\x85\xa0\xef\xbe\xa0'
    text+=$'\xc2\xad\xcd\x8f\xe2\x80\xa8\xe2\x80\xa9\xc2\x80\xc2\x9bz\n'
    modified_case compare_region_hidden_chars_same_ranges "$text"
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 원문을 세는 것과 같은 범위로 열둘로 센다
    expect_compared modified || return 1
    expect_value region-hidden-chars 12 || return 1
}

test_compare_region_hidden_chars_without_region() {
    # GIVEN 구역이 없는 대상
    new_case compare_region_hidden_chars_without_region
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'project \xe2\x80\x8brule\n'
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 구역의 글이 없으므로 none이다 (구역 밖의 글은 세지 않는다)
    expect_compared check-added || return 1
    expect_value region-hidden-chars none || return 1
}

test_compare_region_hidden_chars_unchanged() {
    # GIVEN 원문과 같은 구역
    new_case compare_region_hidden_chars_unchanged
    apply_v1 || { reason='first write succeeds'; return 1; }
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 구역의 글의 수는 0이다
    expect_compared unchanged || return 1
    expect_value region-hidden-chars 0 || return 1
}

# compare_flag_pair_case {이름} {플래그} {플래그} : --compare를 다른 플래그와 함께 준다.
compare_flag_pair_case() {
    # GIVEN 구역을 고친 대상 (--replace-modified가 받으면 쓰는 상태)
    modified_case "$1" $'# Rules\n\n- one (edited)\n'
    before=$(snapshot)
    # WHEN 두 플래그를 함께 주면
    run_default "$2" "$3"
    # THEN 사용법을 알리고 (종료 코드 2) 아무것도 쓰지 않는다
    expect_rejected 'usage: overwrite.sh' || return 1
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect "usage names --compare (got: $err)" contains "$err" '--compare' || return 1
}

test_compare_with_write() { compare_flag_pair_case compare_with_write --compare --write; }
test_write_with_compare() { compare_flag_pair_case write_with_compare --write --compare; }
test_compare_with_replace_modified() { compare_flag_pair_case compare_with_replace_modified --compare --replace-modified; }
test_replace_modified_with_compare() { compare_flag_pair_case replace_modified_with_compare --replace-modified --compare; }
test_compare_with_diff() { compare_flag_pair_case compare_with_diff --compare --diff; }
test_compare_twice() { compare_flag_pair_case compare_twice --compare --compare; }

test_compare_usage_with_three_arguments() {
    # GIVEN 원문이 있는 플러그인
    new_case compare_usage_with_three_arguments
    write_source "$IPATH" "$SOURCE_V1"
    before=$(snapshot)
    # WHEN --compare와 인자 셋으로 부르면
    run --compare "$plugin_root" "$project" other
    # THEN 사용법을 알리고 (종료 코드 2) 거부한다
    expect_rejected 'usage: overwrite.sh' || return 1
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
}

test_compare_stops_at_broken_marker() {
    # GIVEN 깨진 표식이 든 읽기 전용 대상
    new_case compare_stops_at_broken_marker
    write_source "$IPATH" "$SOURCE_V1"
    write_target "$IPATH" $'a\n<!-- h2:instruction secret_token\n'
    chmod -- 444 "$target"
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 플래그 없는 방식과 같은 검사에서 멈추고 깨진 줄의 글은 옮기지 않는다
    expect_rejected "$BROKEN" || return 1
    expect "stderr does not carry the marker text (got: $err)" lacks "$err" 'secret_token' || return 1
}

test_target_link_compare() { target_link_case compare doc/adr/CLAUDE.md --compare; }

test_compare_missing_source() {
    # GIVEN 원문이 없고 대상에 그 구역이 남은 프로젝트
    new_case compare_missing_source
    write_source "$IPATH" "$SOURCE_V1"
    run_default --write
    rm -f -- "$plugin_root/instruction/$IPATH/CLAUDE.md"
    before=$(snapshot)
    # WHEN --compare로 부르면
    run_default --compare
    # THEN 플래그 없는 방식처럼 원문이 없다고 멈춘다
    expect_rejected 'source instruction is not found' || return 1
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
while [ "$i" -lt "${#argument_table[@]}" ]; do
    reason=''
    argument_case "${argument_table[i]}" "${argument_table[i + 1]}" "${argument_table[i + 2]}"
    report "argument_${argument_table[i]}" "$?"
    i=$((i + 3))
done

i=0
while [ "$i" -lt "${#source_table[@]}" ]; do
    reason=''
    source_case "${source_table[i]}" "${source_table[i + 1]}" "${source_table[i + 2]}"
    report "source_${source_table[i]}" "$?"
    i=$((i + 3))
done

i=0
while [ "$i" -lt "${#stop_table[@]}" ]; do
    reason=''
    stop_case "${stop_table[i]}" "${stop_table[i + 1]}" "${stop_table[i + 2]}"
    report "stop_${stop_table[i]}" "$?"
    i=$((i + 3))
done

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'failed:%s\n' "$failed_names"
    exit 1
fi
exit 0
