#!/bin/bash
# overwrite_test.sh : overwrite.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#
# 실행
#   bash h2/skills/rule_overwrite/scripts/overwrite_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 플러그인 (plugins/{이름}), 프로젝트 (project),
#   홈 (home), 스크립트의 임시 디렉토리 (tmp), 프로젝트 밖의 자리 (outside)를 새로 만든다.
#   그 밖에는 쓰지 않고, 끝날 때 trap으로 지운다.
#   h2가 성공하는 경우는 보지 않는다. h2는 거부되는 경우 (스크립트가 든 플러그인이 아닌 루트)만 본다.
#
# 경우는 함수 하나 (test_로 시작)이거나, 인자의 꼴처럼 표로 도는 것이다.
# 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

set -u
export LC_ALL=C

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/h2/skills/rule_overwrite/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../../../.." || exit 1
else
    cd -- ../../../.. || exit 1
fi
readonly SCRIPT=$PWD/h2/skills/rule_overwrite/scripts/overwrite.sh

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
outside=''
# 지금 경우의 HOME. home_mode가 unset이면 HOME을 지우고 실행한다.
home_value=''
home_mode=set
# 마지막 실행의 결과.
status=0
out=''
err=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''
# 거부를 보기 전에 찍어 둔 상태.
before=''

# new_case {이름} : 경우의 디렉토리와 픽스처를 새로 만든다.
#   플러그인 other (버전 1.2.3)와 빈 프로젝트를 둔다. 원본은 경우마다 write_rule로 쓴다.
new_case() {
    case_dir=$work/$1
    plugin_root=$case_dir/plugins/other
    project=$case_dir/project
    home_dir=$case_dir/home
    tmp_dir=$case_dir/tmp
    outside=$case_dir/outside
    mkdir -p -- "$plugin_root/rule" "$plugin_root/.claude-plugin" "$project" "$home_dir" "$tmp_dir" "$outside"
    printf '{\n    "name": "other",\n    "version": "1.2.3"\n}\n' > "$plugin_root/.claude-plugin/plugin.json"
    home_value=$home_dir
    home_mode=set
}

# write_rule {rule/ 아래의 경로} {내용} : 원본을 printf '%s'로 쓴다. 내용의 바이트가 그대로 들어간다.
write_rule() {
    mkdir -p -- "$plugin_root/rule/$(dirname -- "$1")"
    printf '%s' "$2" > "$plugin_root/rule/$1"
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

# snapshot : 경우의 디렉토리 아래의 모든 이름, 링크의 대상, 파일의 내용의 체크섬을 찍는다.
#   스크립트가 쓴 출력 파일 (out, err)은 뺀다.
snapshot() {
    (
        cd -- "$case_dir" || exit 1
        find . -path ./out -prune -o -path ./err -prune -o -print | LC_ALL=C sort
        find . -path ./out -prune -o -path ./err -prune -o -type l -exec ls -l {} + | awk '{ print $(NF - 2), $NF }' | LC_ALL=C sort
        find . -path ./out -prune -o -path ./err -prune -o -type f -exec cksum {} + | LC_ALL=C sort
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

# expect_rejected {표준 오류에 들 글} : 거부를 확인한다.
#   종료 코드가 0이 아니고, 표준 출력이 비었고, 표준 오류에 까닭이 들었고,
#   경우의 디렉토리가 실행 전 (before)과 같고 (들이는 자리에 아무것도 생기지 않았고 임시 파일이 남지 않았다),
#   스크립트의 임시 디렉토리가 비었다.
expect_rejected() {
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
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

# stamp_of {플러그인} {경로} {버전} {sha256} : 결정이 정한 표식 다섯 줄.
stamp_of() {
    printf 'source:\n    plugin: "%s"\n    path: "%s"\n    version: "%s"\n    sha256: "%s"\n' "$1" "$2" "$3" "$4"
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

# expect_output {result} {target} {version} {paths} {lines} : 성공한 출력의 여섯 줄을 본다. sha256은 원본에서 계산한다.
expect_output() {
    local sha
    sha=$(sha256_of "$plugin_root/rule/${2#.claude/rules/*/}")
    local expected
    expected=$(printf 'result: %s\ntarget: %s\nversion: %s\nsha256: %s\npaths: %s\nlines: %s' "$1" "$2" "$3" "$sha" "$4" "$5")
    expect "stdout is the six lines (got: $out)" [ "$out" = "$expected" ] || return 1
}

# mode_of {파일} : 권한 (예 : -rw-r--r--).
mode_of() {
    local listing
    listing=$(ls -l -- "$1")
    printf '%s' "${listing:0:10}"
}

# ============================================================
# 성공하는 경우
# ============================================================

test_stamp_into_existing_frontmatter() {
    # GIVEN 프런트매터에 paths가 있는 원본
    new_case stamp_into_existing_frontmatter
    local head=$'---\npaths:\n    - "**/*.md"\n'
    local tail=$'---\n# Title\n\nbody\n'
    write_rule markdown.md "$head$tail"
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 닫는 --- 바로 앞에 표식이 들어가고, 표식을 빼면 원본과 같다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output created .claude/rules/other/markdown.md 1.2.3 yes 7 || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    { printf '%s' "$head"; stamp_of other markdown.md 1.2.3 "$sha"; printf '%s' "$tail"; } > "$case_dir/expected"
    expect "target is the source with the stamp before the closing ---" cmp -s -- "$case_dir/expected" "$project/.claude/rules/other/markdown.md" || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_stamp_without_frontmatter() {
    # GIVEN 프런트매터가 없는 원본
    new_case stamp_without_frontmatter
    local body=$'# Title\n\nbody\n'
    write_rule readme.md "$body"
    # WHEN 들이면
    run --write "$plugin_root" "$project" other readme.md
    # THEN 맨 앞에 표식만 든 프런트매터가 생기고, 그것을 빼면 원본과 같다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output created .claude/rules/other/readme.md 1.2.3 no 3 || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/readme.md")
    { printf -- '---\n'; stamp_of other readme.md 1.2.3 "$sha"; printf -- '---\n'; printf '%s' "$body"; } > "$case_dir/expected"
    expect "target is the source after a frontmatter of the stamp" cmp -s -- "$case_dir/expected" "$project/.claude/rules/other/readme.md" || return 1
}

test_source_without_trailing_newline() {
    # GIVEN 마지막 줄이 줄바꿈으로 끝나지 않는 원본
    new_case source_without_trailing_newline
    local head=$'---\ndescription: x\n'
    local tail=$'---\nlast line'
    write_rule markdown.md "$head$tail"
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 끝에 줄바꿈이 붙지 않고, 줄 수는 마지막 줄을 센다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output created .claude/rules/other/markdown.md 1.2.3 no 4 || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    { printf '%s' "$head"; stamp_of other markdown.md 1.2.3 "$sha"; printf '%s' "$tail"; } > "$case_dir/expected"
    expect "target keeps the missing trailing newline" cmp -s -- "$case_dir/expected" "$project/.claude/rules/other/markdown.md" || return 1
}

test_empty_source() {
    # GIVEN 빈 원본
    new_case empty_source
    write_rule empty.md ''
    # WHEN 들이면
    run --write "$plugin_root" "$project" other empty.md
    # THEN 표식만 든 프런트매터가 생긴다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output created .claude/rules/other/empty.md 1.2.3 no 0 || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/empty.md")
    { printf -- '---\n'; stamp_of other empty.md 1.2.3 "$sha"; printf -- '---\n'; } > "$case_dir/expected"
    expect "target is only the stamp" cmp -s -- "$case_dir/expected" "$project/.claude/rules/other/empty.md" || return 1
}

test_subdirectory_path() {
    # GIVEN rule/ 아래의 하위 디렉토리에 든 원본. 조각에 _, -, .이 든다.
    new_case subdirectory_path
    write_rule sub_dir/a-b/c_d.e.md $'body\n'
    # WHEN 들이면
    run --write "$plugin_root" "$project" other sub_dir/a-b/c_d.e.md
    # THEN 들이는 자리에도 같은 하위 디렉토리가 생긴다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output created .claude/rules/other/sub_dir/a-b/c_d.e.md 1.2.3 no 1 || return 1
    expect "target is a regular file" [ -f "$project/.claude/rules/other/sub_dir/a-b/c_d.e.md" ] || return 1
}

test_paths_yes() {
    # GIVEN paths에 항목이 있는 원본 (항목이 들여 쓰지 않은 - 로 시작해도)
    new_case paths_yes
    write_rule a.md $'---\ndescription: x\npaths:\n- "**/*.md"\n---\nbody\n'
    # WHEN 들이면
    run --write "$plugin_root" "$project" other a.md
    # THEN paths: yes
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "paths is yes" [ "$(line_of paths)" = yes ] || return 1
}

test_comment_and_blank_before_keys() {
    # GIVEN 프런트매터의 키 앞에 주석과 빈 줄이 있고 키는 들여 쓰지 않았다
    new_case comment_and_blank_before_keys
    write_rule a.md $'---\n# c\n\npaths:\n    - "*.md"\n---\nbody\n'
    # WHEN 들이면
    run --write "$plugin_root" "$project" other a.md
    # THEN 들여 쓴 프런트매터로 거부하지 않고 들인다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "paths is yes" [ "$(line_of paths)" = yes ] || return 1
}

test_paths_no_without_paths() {
    # GIVEN 프런트매터에 paths가 없는 원본
    new_case paths_no_without_paths
    write_rule a.md $'---\ndescription: "- x"\n---\n- item\n'
    # WHEN 들이면
    run --write "$plugin_root" "$project" other a.md
    # THEN paths: no
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "paths is no" [ "$(line_of paths)" = no ] || return 1
}

test_paths_no_without_item() {
    # GIVEN paths는 있지만 그 아래에 항목이 없는 원본 (다음 키의 아래에만 -가 있다)
    new_case paths_no_without_item
    write_rule a.md $'---\npaths:\ntags:\n    - x\n---\nbody\n'
    # WHEN 들이면
    run --write "$plugin_root" "$project" other a.md
    # THEN paths: no
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "paths is no" [ "$(line_of paths)" = no ] || return 1
}

test_check_create() {
    # GIVEN 들이는 자리에 파일이 없다
    new_case check_create
    write_rule markdown.md $'---\npaths:\n    - "*.md"\n---\nbody\n'
    before=$(snapshot)
    # WHEN --write 없이 부르면
    run "$plugin_root" "$project" other markdown.md
    # THEN check-create와 같은 값을 내고 아무것도 생기지 않는다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output check-create .claude/rules/other/markdown.md 1.2.3 yes 5 || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
    # THEN --write를 주어 부른 출력과 result 말고 같다
    local checked=$out
    run --write "$plugin_root" "$project" other markdown.md
    expect "write run exits 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "values other than result are the same as the write run" [ "${checked#*$'\n'}" = "${out#*$'\n'}" ] || return 1
}

test_check_overwrite() {
    # GIVEN 들이는 자리에 파일이 이미 있다
    new_case check_overwrite
    write_rule markdown.md $'body\n'
    mkdir -p -- "$project/.claude/rules/other"
    printf 'old\n' > "$project/.claude/rules/other/markdown.md"
    before=$(snapshot)
    # WHEN --write 없이 부르면
    run "$plugin_root" "$project" other markdown.md
    # THEN check-overwrite를 내고 파일은 그대로다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output check-overwrite .claude/rules/other/markdown.md 1.2.3 no 1 || return 1
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$before" ] || return 1
}

test_overwrite_existing() {
    # GIVEN 들이는 자리에 권한이 600인 파일이 이미 있다
    new_case overwrite_existing
    write_rule markdown.md $'body\n'
    mkdir -p -- "$project/.claude/rules/other"
    printf 'old\n' > "$project/.claude/rules/other/markdown.md"
    chmod -- 600 "$project/.claude/rules/other/markdown.md"
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 묻지 않고 덮어쓰고 overwritten을 내며, 권한은 644다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect_output overwritten .claude/rules/other/markdown.md 1.2.3 no 1 || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    { printf -- '---\n'; stamp_of other markdown.md 1.2.3 "$sha"; printf -- '---\nbody\n'; } > "$case_dir/expected"
    expect "target has the new content" cmp -s -- "$case_dir/expected" "$project/.claude/rules/other/markdown.md" || return 1
    expect "target mode is 644 (got $(mode_of "$project/.claude/rules/other/markdown.md"))" \
        [ "$(mode_of "$project/.claude/rules/other/markdown.md")" = "-rw-r--r--" ] || return 1
}

test_created_mode_is_644() {
    # GIVEN umask가 077인 환경
    new_case created_mode_is_644
    write_rule markdown.md $'body\n'
    # WHEN 들이면
    ( umask 077; run --write "$plugin_root" "$project" other markdown.md; exit "$status" )
    # THEN 새로 쓴 파일의 권한도 644다
    expect "exit status is 0" [ "$?" -eq 0 ] || return 1
    expect "target mode is 644 (got $(mode_of "$project/.claude/rules/other/markdown.md"))" \
        [ "$(mode_of "$project/.claude/rules/other/markdown.md")" = "-rw-r--r--" ] || return 1
}

# ============================================================
# 버전
# ============================================================

# version_case {이름} {매니페스트의 내용 또는 빈 글 (매니페스트를 지운다)} {기대하는 버전}
version_case() {
    # GIVEN 매니페스트가 이 꼴인 플러그인
    new_case "version_$1"
    if [ -z "$2" ]; then
        rm -f -- "$plugin_root/.claude-plugin/plugin.json"
    else
        printf '%s' "$2" > "$plugin_root/.claude-plugin/plugin.json"
    fi
    write_rule markdown.md $'body\n'
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 최상위 version만 읽고, 읽지 못하면 unknown이다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "version is $3 (got $(line_of version))" [ "$(line_of version)" = "$3" ] || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    { printf -- '---\n'; stamp_of other markdown.md "$3" "$sha"; printf -- '---\nbody\n'; } > "$case_dir/expected"
    expect "stamp has the version" cmp -s -- "$case_dir/expected" "$project/.claude/rules/other/markdown.md" || return 1
}

long_64=$(printf '%064d' 0)

# 이름, 매니페스트, 기대하는 버전. 세 줄씩 한 경우다.
version_table=(
    missing_manifest '' unknown
    no_version_key '{"name": "other"}' unknown
    dependencies_before_top_level '{"name": "other", "dependencies": {"x": {"version": "9.9.9"}, "y": [{"version": "8.8.8"}]}, "version": "1.0.0"}' 1.0.0
    author_with_version '{"author": {"name": "a", "version": "9.9.9"}, "version": "2.0.0"}' 2.0.0
    keywords_with_version '{"keywords": ["version", "9.9.9", "version"], "version": "3.0.0"}' 3.0.0
    value_is_version '{"a": "version", "b": "9.9.9", "version": "4.0.0"}' 4.0.0
    description_with_brace_and_quote '{"description": "a { b } \" c \"version\": \"9.9.9\" {", "version": "5.0.0"}' 5.0.0
    description_ends_with_backslash '{"description": "a\\", "version": "6.0.0"}' 6.0.0
    numeric_version '{"version": 1}' unknown
    version_is_64_chars "{\"version\": \"$long_64\"}" "$long_64"
    version_is_65_chars "{\"version\": \"${long_64}1\"}" unknown
    version_with_bad_character '{"version": "1.0 beta"}' unknown
    version_with_escape '{"version": "1.0\"x"}' unknown
    pretty_printed $'{\n    "name": "other",\n    "version"  :  "7.0.0-rc.1+b2"\n}\n' 7.0.0-rc.1+b2
)

# ============================================================
# 거부하는 경우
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
    # GIVEN 원본 rule/markdown.md가 있는 플러그인
    new_case "argument_$1"
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    # WHEN 꼴에 맞지 않는 인자로 부르면
    split_argument "$2"
    run --write "$plugin_root" "$project" "$arg_plugin" "$arg_path"
    # THEN 인자의 검사에서 거부하고 아무것도 쓰지 않는다
    expect_rejected "$3" || return 1
}

readonly BAD_PLUGIN='invalid plugin name'
readonly BAD_PATH='invalid rule path'

# 이름, 스킬의 인자, 표준 오류에 들 글. 세 줄씩 한 경우다.
# 앞의 열한 경우는 인자의 꼴의 표 그대로다. 뒤는 줄바꿈과 ASCII가 아닌 글자.
argument_table=(
    dot_dot_segment 'h2/../x.md' "$BAD_PATH"
    dot_segment 'h2/./markdown.md' "$BAD_PATH"
    absolute_path '/abs/x.md' "$BAD_PLUGIN"
    empty_segment 'h2//markdown.md' "$BAD_PATH"
    no_md_extension 'h2/markdown' "$BAD_PATH"
    no_plugin 'markdown.md' "$BAD_PLUGIN"
    space 'h2/a b.md' "$BAD_PATH"
    two_arguments 'h2/markdown.md x.md' "$BAD_PATH"
    uppercase_plugin 'H2/markdown.md' "$BAD_PLUGIN"
    uppercase_path 'h2/Markdown.md' "$BAD_PATH"
    hangul_path 'h2/문서.md' "$BAD_PATH"
    newline_in_path $'other/a.md\nb.md' "$BAD_PATH"
    newline_in_plugin $'other\nx/markdown.md' "$BAD_PLUGIN"
    trailing_newline_in_path $'other/markdown.md\n' "$BAD_PATH"
    non_ascii_path 'other/caf'$'\xc3\xa9''.md' "$BAD_PATH"
    non_ascii_plugin 'oth'$'\xc3\xa9''r/markdown.md' "$BAD_PLUGIN"
    plugin_starts_with_dash '-other/markdown.md' "$BAD_PLUGIN"
    segment_starts_with_dash 'other/-a.md' "$BAD_PATH"
    only_md_extension 'other/.md' "$BAD_PATH"
)

# count_case {이름} {인자...} : 인자의 수가 넷이 아닐 때.
count_case() {
    # GIVEN 원본이 있는 플러그인
    new_case "count_$1"
    shift
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    # WHEN 인자의 수가 넷이 아니게 부르면
    run "$@"
    # THEN 거부한다
    expect_rejected 'usage:' || return 1
}

test_count_none() { count_case none; }
test_count_three() { count_case three --write "$work/count_three/plugins/other" "$work/count_three/project" other; }
test_count_five() { count_case five --write "$work/count_five/plugins/other" "$work/count_five/project" other markdown.md x.md; }
test_count_five_without_write() { count_case five_without_write "$work/count_five_without_write/plugins/other" "$work/count_five_without_write/project" other markdown.md x.md; }
test_count_write_not_first() { count_case write_not_first "$work/count_write_not_first/plugins/other" --write "$work/count_write_not_first/project" other markdown.md; }

test_h2_with_other_root() {
    # GIVEN 이름이 h2이고 원본도 있지만 이 스크립트가 든 플러그인이 아닌 루트
    new_case h2_with_other_root
    plugin_root=$case_dir/plugins/h2
    mkdir -p -- "$plugin_root/rule"
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    # WHEN 플러그인 h2로 부르면
    run --write "$plugin_root" "$project" h2 markdown.md
    # THEN 거부한다
    expect_rejected 'not the h2 plugin that contains this script' || return 1
}

test_relative_plugin_root() {
    # GIVEN /로 시작하지 않는 플러그인의 루트
    new_case relative_plugin_root
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    # WHEN 부르면
    run --write plugins/other "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'plugin root is not an absolute path' || return 1
}

test_relative_project_root() {
    # GIVEN /로 시작하지 않는 프로젝트의 루트
    new_case relative_project_root
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" project other markdown.md
    # THEN 거부한다
    expect_rejected 'project root is not an absolute path' || return 1
}

# home_case {이름} {프로젝트의 루트를 홈에서 어떻게 주는지 : plain | slash | link}
home_case() {
    # GIVEN 홈 디렉토리를 프로젝트의 루트로 준다
    new_case "project_is_home_$1"
    write_rule markdown.md $'body\n'
    local root=$home_dir
    if [ "$2" = slash ]; then
        root=$home_dir/
    elif [ "$2" = link ]; then
        ln -s -- "$home_dir" "$case_dir/home_link"
        root=$case_dir/home_link
    fi
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$root" other markdown.md
    # THEN 거부하고 홈의 .claude에 아무것도 쓰지 않는다
    expect_rejected 'project root is the home directory' || return 1
}

test_project_is_home() { home_case plain plain; }
test_project_is_home_with_trailing_slash() { home_case trailing_slash slash; }
test_project_is_home_through_link() { home_case through_link link; }

test_home_is_empty() {
    # GIVEN HOME이 빈 환경
    new_case home_is_empty
    write_rule markdown.md $'body\n'
    home_value=''
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'HOME is empty' || return 1
}

test_home_is_unset() {
    # GIVEN HOME이 없는 환경
    new_case home_is_unset
    write_rule markdown.md $'body\n'
    home_mode=unset
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'HOME is empty' || return 1
}

test_missing_source() {
    # GIVEN 원본이 없는 플러그인
    new_case missing_source
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'source rule is not found' || return 1
}

test_source_is_directory() {
    # GIVEN 원본의 자리에 디렉토리가 있다
    new_case source_is_directory
    mkdir -p -- "$plugin_root/rule/markdown.md"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'source rule is not found or not a regular file' || return 1
}

test_source_is_symlink() {
    # GIVEN 원본이 플러그인 밖의 파일을 가리키는 심볼릭 링크다
    new_case source_is_symlink
    printf 'secret\n' > "$outside/secret.md"
    ln -s -- "$outside/secret.md" "$plugin_root/rule/markdown.md"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 읽지 않고 거부한다
    expect_rejected 'source path has a symbolic link' || return 1
}

test_rule_subdirectory_is_symlink() {
    # GIVEN rule의 하위 디렉토리가 플러그인 밖을 가리키는 심볼릭 링크다
    new_case rule_subdirectory_is_symlink
    mkdir -p -- "$outside/dir"
    printf 'secret\n' > "$outside/dir/markdown.md"
    ln -s -- "$outside/dir" "$plugin_root/rule/sub"
    before=$(snapshot)
    # WHEN 그 아래의 경로로 부르면
    run --write "$plugin_root" "$project" other sub/markdown.md
    # THEN 거부한다
    expect_rejected 'source path has a symbolic link' || return 1
}

test_rule_directory_is_symlink() {
    # GIVEN rule 자체가 플러그인 밖을 가리키는 심볼릭 링크다
    new_case rule_directory_is_symlink
    rmdir -- "$plugin_root/rule"
    printf 'secret\n' > "$outside/markdown.md"
    ln -s -- "$outside" "$plugin_root/rule"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'source path has a symbolic link' || return 1
}

# target_link_case {이름} {링크로 만들 조각 : .claude | .claude/rules | .claude/rules/other | .claude/rules/other/markdown.md}
target_link_case() {
    # GIVEN 들이는 자리의 한 조각이 프로젝트 밖을 가리키는 심볼릭 링크다
    new_case "target_link_$1"
    write_rule markdown.md $'body\n'
    local link=$project/$2
    mkdir -p -- "$(dirname -- "$link")"
    if [ "$2" = .claude/rules/other/markdown.md ]; then
        printf 'outside file\n' > "$outside/file.md"
        ln -s -- "$outside/file.md" "$link"
    else
        ln -s -- "$outside" "$link"
    fi
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부하고 링크가 가리키는 곳에 아무것도 쓰지 않는다
    expect_rejected 'target path has a symbolic link' || return 1
}

test_target_link_claude() { target_link_case claude .claude; }
test_target_link_rules() { target_link_case rules .claude/rules; }
test_target_link_plugin() { target_link_case plugin .claude/rules/other; }
test_target_link_file() { target_link_case file .claude/rules/other/markdown.md; }

test_target_link_without_write() {
    # GIVEN 들이는 자리의 .claude가 심볼릭 링크다
    new_case target_link_without_write
    write_rule markdown.md $'body\n'
    ln -s -- "$outside" "$project/.claude"
    before=$(snapshot)
    # WHEN --write 없이 부르면
    run "$plugin_root" "$project" other markdown.md
    # THEN 검사만 하는 실행도 거부한다
    expect_rejected 'target path has a symbolic link' || return 1
}

# non_directory_case {이름} {보통 파일로 만들 조각}
non_directory_case() {
    # GIVEN 들이는 파일의 앞의 조각이 보통 파일이다
    new_case "target_not_directory_$1"
    write_rule sub/markdown.md $'body\n'
    mkdir -p -- "$(dirname -- "$project/$2")"
    printf 'file\n' > "$project/$2"
    before=$(snapshot)
    # WHEN 검사만 하는 실행으로 부르면
    run "$plugin_root" "$project" other sub/markdown.md
    # THEN check-create를 내지 않고 거부한다
    expect_rejected 'piece that is not a directory' || return 1
}

test_target_not_directory_claude() { non_directory_case claude .claude; }
test_target_not_directory_subdirectory() { non_directory_case subdirectory .claude/rules/other/sub; }

test_target_is_directory() {
    # GIVEN 들이는 파일의 자리에 디렉토리가 있다
    new_case target_is_directory
    write_rule markdown.md $'body\n'
    mkdir -p -- "$project/.claude/rules/other/markdown.md"
    before=$(snapshot)
    # WHEN 부르면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected 'target exists but is not a regular file' || return 1
}

# source_case {이름} {원본의 내용} {표준 오류에 들 글}
source_case() {
    # GIVEN 이 내용의 원본
    new_case "source_$1"
    write_rule markdown.md "$2"
    before=$(snapshot)
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 거부한다
    expect_rejected "$3" || return 1
}

# 이름, 원본의 내용, 표준 오류에 들 글. 세 줄씩 한 경우다.
source_table=(
    with_crlf $'---\r\npaths:\r\n    - "*.md"\r\n---\r\nbody\r\n' 'CR characters'
    with_cr_in_body $'body\rmore\n' 'CR characters'
    with_bom $'\xef\xbb\xbf---\npaths:\n    - "*.md"\n---\nbody\n' 'BOM'
    opening_with_space $'--- \npaths:\n    - "*.md"\n---\nbody\n' 'opening line must be exactly'
    opening_with_four_dashes $'----\npaths:\n---\nbody\n' 'opening line must be exactly'
    unclosed $'---\npaths:\n    - "*.md"\nbody\n' 'not closed'
    only_opening $'---\n' 'not closed'
    empty_frontmatter $'---\n---\nbody\n' 'frontmatter is empty'
    only_empty_frontmatter $'---\n---\n' 'frontmatter is empty'
    has_source $'---\nsource:\n    plugin: "x"\n---\nbody\n' 'already has a "source" key'
    has_quoted_source $'---\n"source":\n    plugin: "x"\n---\nbody\n' 'already has a "source" key'
    has_single_quoted_source $'---\n\'source\': x\n---\nbody\n' 'already has a "source" key'
    has_source_with_space $'---\nsource : x\n---\nbody\n' 'already has a "source" key'
    indented_top_level_keys $'---\n  paths:\n    - "*.md"\n  source: x\n---\nbody\n' 'do not indent top-level keys'
    tab_indented_first_line $'---\n\tpaths:\n---\nbody\n' 'do not indent top-level keys'
    comment_then_indented_keys $'---\n# c\n  paths:\n    - "**/*.md"\n  source: x\n---\nbody\n' 'do not indent top-level keys'
    blank_then_indented_keys $'---\n\n  paths:\n    - "**/*.md"\n  source: x\n---\nbody\n' 'do not indent top-level keys'
)

test_write_denied_hides_absolute_path() {
    # GIVEN 들이는 디렉토리에 쓸 권한이 없다
    new_case write_denied_hides_absolute_path
    write_rule markdown.md $'body\n'
    mkdir -p -- "$project/.claude/rules/other"
    chmod -- 555 "$project/.claude/rules/other"
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    chmod -- 755 "$project/.claude/rules/other"
    # THEN 실패하고, 표준 오류는 스크립트의 메시지 한 줄뿐이며 절대 경로를 싣지 않고 권한의 까닭을 붙인다
    expect "exit status is 3 (got $status)" [ "$status" -eq 3 ] || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
    expect "stderr names the denial (got: $err)" contains "$err" '(Permission denied)' || return 1
    expect "target directory is empty" [ -z "$(ls -A -- "$project/.claude/rules/other")" ] || return 1
}

test_unreadable_source_hides_absolute_path() {
    # GIVEN 읽을 권한이 없는 원본
    new_case unreadable_source_hides_absolute_path
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    chmod -- 000 "$plugin_root/rule/markdown.md"
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    chmod -- 644 "$plugin_root/rule/markdown.md"
    # THEN 거부하고, 표준 오류는 스크립트의 메시지 한 줄뿐이며 절대 경로를 싣지 않는다
    expect_rejected 'cannot read the source rule' || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

test_target_link_after_mkdir() {
    # GIVEN mkdir이 디렉토리를 만든 뒤 .claude/rules/other를 프로젝트 밖을 가리키는 링크로 바꾸는 환경
    #   (검사와 쓰기 사이에 자리가 바뀌는 경쟁을 가짜 mkdir로 만든다)
    new_case target_link_after_mkdir
    write_rule markdown.md $'body\n'
    local real_mkdir
    real_mkdir=$(command -v mkdir)
    mkdir -p -- "$case_dir/bin"
    {
        printf '#!/bin/bash\n'
        printf '%q "$@" || exit\n' "$real_mkdir"
        printf 'rmdir -- %q && ln -s -- %q %q\n' "$project/.claude/rules/other" "$outside" "$project/.claude/rules/other"
    } > "$case_dir/bin/mkdir"
    chmod -- +x "$case_dir/bin/mkdir"
    # WHEN 들이면
    PATH=$case_dir/bin:$PATH run --write "$plugin_root" "$project" other markdown.md
    # THEN 만든 뒤의 다시 검사에서 거부하고, 링크가 가리키는 밖에는 아무것도 쓰지 않는다
    expect "the fake mkdir replaced the directory with a link" [ -L "$project/.claude/rules/other" ] || return 1
    expect "exit status is 1 (got $status)" [ "$status" -eq 1 ] || return 1
    expect "stderr mentions the link (got: $err)" contains "$err" 'target path has a symbolic link' || return 1
    expect "nothing is written outside (got: $(ls -A -- "$outside"))" [ -z "$(ls -A -- "$outside")" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

test_predictable_temporary_name_links() {
    # GIVEN 들이는 디렉토리에 짐작할 수 있는 임시 파일의 이름으로 프로젝트 밖을 가리키는 링크가 있다
    new_case predictable_temporary_name_links
    write_rule markdown.md $'body\n'
    local dir=$project/.claude/rules/other
    mkdir -p -- "$dir"
    local name
    for name in markdown.md.tmp .markdown.md.tmp .rule_overwrite.tmp .rule_overwrite.XXXXXX; do
        ln -s -- "$outside/$name" "$dir/$name"
    done
    # WHEN 들이면
    run --write "$plugin_root" "$project" other markdown.md
    # THEN 들인 파일은 보통 파일이고, 링크를 따라 밖에 쓰지 않으며, 링크는 그대로다
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "target is a regular file" [ -f "$dir/markdown.md" ] || return 1
    expect "target is not a link" [ ! -L "$dir/markdown.md" ] || return 1
    expect "nothing is written outside (got: $(ls -A -- "$outside"))" [ -z "$(ls -A -- "$outside")" ] || return 1
    for name in markdown.md.tmp .markdown.md.tmp .rule_overwrite.tmp .rule_overwrite.XXXXXX; do
        expect "link $name is still a link" [ -L "$dir/$name" ] || return 1
    done
}

# nul_case {이름} {printf의 형식 (\000으로 NUL을 적는다)} {--write를 줄지 : write | check}
#   bash의 변수는 NUL을 담지 못해 source_table에 넣지 못한다. 원본을 printf로 바로 쓴다.
nul_case() {
    # GIVEN NUL 바이트가 든 원본
    new_case "source_nul_$1"
    printf -- "$2" > "$plugin_root/rule/markdown.md"
    before=$(snapshot)
    # WHEN 들이면 (검사만 하는 실행도)
    if [ "$3" = write ]; then
        run --write "$plugin_root" "$project" other markdown.md
    else
        run "$plugin_root" "$project" other markdown.md
    fi
    # THEN 쓰기 전에 거부한다
    expect_rejected 'NUL bytes' || return 1
}

test_source_nul_in_body() { nul_case in_body 'a\000b\n' write; }
test_source_nul_without_write() { nul_case without_write 'a\000b\n' check; }
test_source_nul_before_cr() { nul_case before_cr 'a\000b\r\nbody\n' check; }
test_source_nul_in_frontmatter() { nul_case in_frontmatter '---\npaths:\n    - "*.md"\000\n---\nbody\n' check; }
test_source_nul_at_end() { nul_case at_end 'body\n\000' check; }

test_write_failure_leaves_no_temporary_file() {
    # GIVEN 이름을 바꾸는 mv가 실패하는 환경
    new_case write_failure_leaves_no_temporary_file
    write_rule markdown.md $'body\n'
    mkdir -p -- "$case_dir/bin"
    printf '#!/bin/sh\nexit 1\n' > "$case_dir/bin/mv"
    chmod -- +x "$case_dir/bin/mv"
    # WHEN 들이면
    PATH=$case_dir/bin:$PATH run --write "$plugin_root" "$project" other markdown.md
    # THEN 실패하고, 들이는 자리의 디렉토리에 임시 파일과 들이는 파일이 남지 않는다
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stderr mentions the move (got: $err)" contains "$err" 'cannot move the temporary file' || return 1
    expect "target directory is empty (got: $(ls -A -- "$project/.claude/rules/other"))" \
        [ -z "$(ls -A -- "$project/.claude/rules/other")" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# ============================================================
# 견주는 방식 (--compare, --diff)
# ============================================================

readonly RULE_TARGET=.claude/rules/other/markdown.md

# install_rule {원본의 내용} : 원본 markdown.md를 쓰고 --write로 들인다. 들이지 못하면 1을 돌려준다.
install_rule() {
    write_rule markdown.md "$1"
    run --write "$plugin_root" "$project" other markdown.md
    expect "install exits 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
}

# run_without_change {인자...} : 실행하고, 경우의 디렉토리가 실행 전과 바이트까지 같고 임시 디렉토리가 빈 것을 본다.
run_without_change() {
    local snap
    snap=$(snapshot)
    run "$@"
    expect "nothing changed under the case directory" [ "$(snapshot)" = "$snap" ] || return 1
    expect "no temporary directory is left" tmp_is_empty || return 1
}

# compare_as {기대하는 result} : --compare로 견주어 0으로 끝나고 result가 기대한 것인지 본다.
compare_as() {
    run_without_change --compare "$plugin_root" "$project" other markdown.md || return 1
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
    expect "result is $1 (got: $out)" [ "$(line_of result)" = "$1" ] || return 1
}

# diff_runs : --diff로 차이를 찍어 0으로 끝나는지 본다.
diff_runs() {
    run_without_change --diff "$plugin_root" "$project" other markdown.md || return 1
    expect "exit status is 0 (got $status, $err)" [ "$status" -eq 0 ] || return 1
}

# write_target {내용} : 들인 규칙의 자리에 내용을 printf '%s'로 쓴다.
write_target() {
    mkdir -p -- "$project/.claude/rules/other"
    printf '%s' "$1" > "$project/$RULE_TARGET"
}

# has_fence_line {글} : 앞의 공백과 탭 뒤에 ``` 이나 ~~~ 로 시작하는 줄이 있다.
has_fence_line() {
    local line rest
    while IFS= read -r line; do
        rest=${line#"${line%%[! 	]*}"}
        if [[ $rest == '```'* || $rest == '~~~'* ]]; then
            return 0
        fi
    done <<< "$1"
    return 1
}

# unchanged_case {이름} {원본의 내용} : 방금 들인 파일은 같다로 나오고, 차이가 없다.
unchanged_case() {
    # GIVEN 이 원본을 방금 들인 프로젝트
    new_case "compare_unchanged_$1"
    install_rule "$2" || return 1
    # WHEN 견주면
    compare_as unchanged || return 1
    # THEN 세 해시가 원본의 해시이고, 차이를 찍는 방식은 아무것도 찍지 않는다
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    local expected
    expected=$(printf 'result: unchanged\ntarget: %s\nversion: 1.2.3\nsha256: %s\nrecorded-version: 1.2.3\nrecorded-sha256: %s\ntarget-sha256: %s\nsource-hidden-chars: 0\ntarget-hidden-chars: 0' \
        "$RULE_TARGET" "$sha" "$sha" "$sha")
    expect "stdout is the nine lines (got: $out)" [ "$out" = "$expected" ] || return 1
    diff_runs || return 1
    expect "diff prints nothing (got: $out)" [ -z "$out" ] || return 1
}

readonly ZERO_SHA=$(printf '%064d' 0)
readonly STAMP_LIKE=$'source:\n    plugin: "other"\n    path: "markdown.md"\n    version: "1.2.3"\n    sha256: "'"$ZERO_SHA"$'"\n'

test_compare_unchanged_with_frontmatter() { unchanged_case with_frontmatter $'---\npaths:\n    - "**/*.md"\n---\n# Title\n\nbody\n'; }
test_compare_unchanged_without_frontmatter() { unchanged_case without_frontmatter $'# Title\n\nbody\n'; }
test_compare_unchanged_without_trailing_newline() { unchanged_case without_trailing_newline $'---\ndescription: x\n---\nlast line'; }
test_compare_unchanged_without_frontmatter_and_trailing_newline() { unchanged_case without_frontmatter_and_trailing_newline 'last line'; }
test_compare_unchanged_empty() { unchanged_case empty ''; }
test_compare_unchanged_stamp_like_body() { unchanged_case stamp_like_body $'---\ndescription: x\n---\n'"$STAMP_LIKE"; }
test_compare_unchanged_stamp_like_body_without_frontmatter() { unchanged_case stamp_like_body_without_frontmatter $'# Title\n'"$STAMP_LIKE"$'body\n'; }

test_compare_plugin_modified() {
    # GIVEN 들인 뒤에 원본만 바뀐 프로젝트
    new_case compare_plugin_modified
    install_rule $'body\n' || return 1
    local old_sha
    old_sha=$(sha256_of "$plugin_root/rule/markdown.md")
    write_rule markdown.md $'body changed\n'
    # WHEN 견주면
    compare_as plugin-modified || return 1
    # THEN 표식의 해시와 표식을 뺀 글의 해시는 들인 때의 원본의 것이고, 지금 원본의 해시만 다르다
    expect "sha256 is the current source (got: $out)" [ "$(line_of sha256)" = "$(sha256_of "$plugin_root/rule/markdown.md")" ] || return 1
    expect "recorded-sha256 is the old source (got: $out)" [ "$(line_of recorded-sha256)" = "$old_sha" ] || return 1
    expect "target-sha256 is the old source (got: $out)" [ "$(line_of target-sha256)" = "$old_sha" ] || return 1
}

test_compare_project_modified() {
    # GIVEN 들인 뒤에 들인 규칙만 바뀐 프로젝트
    new_case compare_project_modified
    install_rule $'body\n' || return 1
    printf 'added by the project\n' >> "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 프로젝트가 고쳤다
    compare_as project-modified || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    expect "recorded-sha256 is the source (got: $out)" [ "$(line_of recorded-sha256)" = "$sha" ] || return 1
    expect "target-sha256 differs from the source (got: $out)" [ "$(line_of target-sha256)" != "$sha" ] || return 1
}

test_compare_both_modified() {
    # GIVEN 들인 뒤에 원본과 들인 규칙이 모두 바뀐 프로젝트
    new_case compare_both_modified
    install_rule $'body\n' || return 1
    write_rule markdown.md $'body changed\n'
    printf 'added by the project\n' >> "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 둘 다 고쳤다
    compare_as both-modified || return 1
}

test_compare_project_and_plugin_made_the_same_change() {
    # GIVEN 들인 뒤에 원본과 들인 규칙이 같은 글로 바뀐 프로젝트
    new_case compare_project_and_plugin_made_the_same_change
    install_rule $'body\n' || return 1
    write_rule markdown.md $'body\nadded\n'
    printf 'added\n' >> "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 같다
    compare_as unchanged || return 1
}

# frontmatter_key_case {이름} {원본} {표식 앞의 프런트매터} {표식 뒤의 프런트매터} {본문}
#   들인 규칙을 "---, 표식 앞, 표식, 표식 뒤, ---, 본문"으로 바꾼다.
frontmatter_key_case() {
    # GIVEN 들인 규칙의 프런트매터에 표식 말고 다른 키를 더한 프로젝트
    new_case "compare_frontmatter_key_$1"
    install_rule "$2" || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    write_target "---"$'\n'"$3$(stamp_of other markdown.md 1.2.3 "$sha")"$'\n'"$4---"$'\n'"$5"
    # WHEN 견주면 THEN 프로젝트가 고쳤다
    compare_as project-modified || return 1
}

test_compare_frontmatter_key_after_stamp() { frontmatter_key_case after_stamp $'---\ndescription: x\n---\nbody\n' $'description: x\n' $'title: y\n' $'body\n'; }
test_compare_frontmatter_key_before_stamp() { frontmatter_key_case before_stamp $'---\ndescription: x\n---\nbody\n' $'description: x\ntitle: y\n' '' $'body\n'; }
test_compare_frontmatter_key_with_block_value_after_stamp() { frontmatter_key_case with_block_value_after_stamp $'---\ndescription: x\n---\nbody\n' $'description: x\n' $'\n# c\ntags:\n    - y\n' $'body\n'; }
test_compare_frontmatter_key_in_stamp_only_frontmatter() { frontmatter_key_case stamp_only $'body\n' $'title: y\n' '' $'body\n'; }

test_compare_stamp_only_frontmatter_over_source_frontmatter() {
    # GIVEN 프런트매터가 있는 원본인데, 들인 규칙은 표식만 든 프런트매터 뒤에 원본을 둔 프로젝트
    new_case compare_stamp_only_frontmatter_over_source_frontmatter
    install_rule $'---\ndescription: x\n---\nbody\n' || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    write_target "---"$'\n'"$(stamp_of other markdown.md 1.2.3 "$sha")"$'\n'"---"$'\n'$'---\ndescription: x\n---\nbody\n'
    # WHEN 견주면 THEN 원본의 프런트매터가 본문으로 밀려났으므로 같다로 나오지 않는다
    compare_as project-modified || return 1
}

test_compare_unchanged_unindented_list() { unchanged_case unindented_list $'---\npaths:\n- "a/**"\n---\nbody\n'; }

test_compare_stamp_moved_before_unindented_item() {
    # GIVEN 들여 쓰지 않은 목록이 든 원본을 들인 뒤, 표식을 paths:와 그 항목 사이로 옮긴 프로젝트
    new_case compare_stamp_moved_before_unindented_item
    install_rule $'---\npaths:\n- "a/**"\n---\nbody\n' || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    write_target $'---\npaths:\n'"$(stamp_of other markdown.md 1.2.3 "$sha")"$'\n- "a/**"\n---\nbody\n'
    # WHEN 견주거나 차이를 찍으면 THEN 같다로 내지 않고 형식에 맞지 않는 표식으로 거부한다
    expect_target_rejected --compare 'in the frontmatter of the target' || return 1
    expect_target_rejected --diff 'in the frontmatter of the target' || return 1
}

test_compare_stamp_moved_before_comment_and_item() {
    # GIVEN 키와 그 항목 사이에 주석 줄이 있는 원본을 들인 뒤, 표식을 키와 주석 줄 사이로 옮긴 프로젝트
    new_case compare_stamp_moved_before_comment_and_item
    install_rule $'---\npaths:\n# c\n- "a/**"\n---\nbody\n' || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    write_target $'---\npaths:\n'"$(stamp_of other markdown.md 1.2.3 "$sha")"$'\n# c\n- "a/**"\n---\nbody\n'
    # WHEN 견주거나 차이를 찍으면 THEN 주석 줄을 건너뛰어 보고, 같다로 내지 않고 형식에 맞지 않는 표식으로 거부한다
    expect_target_rejected --compare 'in the frontmatter of the target' || return 1
    expect_target_rejected --diff 'in the frontmatter of the target' || return 1
}

# 줄의 맨 앞에서 이어지는 여러 줄의 paths 값. 항목이 따옴표로 시작하는 것과 따옴표 없이 쓴 것이다.
readonly FLOW_QUOTED=$'---\npaths: [\n"a/**",\n"b/**"\n]\n---\nbody\n'
readonly FLOW_PLAIN=$'---\npaths: [\na/**,\nc:/x/**\n]\n---\nbody\n'

test_compare_unchanged_flow_quoted() { unchanged_case flow_quoted "$FLOW_QUOTED"; }
test_compare_unchanged_flow_plain() { unchanged_case flow_plain "$FLOW_PLAIN"; }

# stamp_in_value_case {이름} {원본} {표식 앞의 프런트매터} {표식 뒤의 프런트매터}
#   원본을 들인 뒤 들인 규칙을 "---, 표식 앞, 표식, 표식 뒤, ---, body"로 바꾸고, 형식에 맞지 않는 표식으로 거부되는지 본다.
stamp_in_value_case() {
    # GIVEN paths의 값이 줄의 맨 앞에서 이어지는 원본을 들인 뒤, 표식을 그 값의 가운데로 옮긴 프로젝트
    new_case "compare_stamp_in_value_$1"
    install_rule "$2" || return 1
    local sha
    sha=$(sha256_of "$plugin_root/rule/markdown.md")
    write_target "---"$'\n'"$3$(stamp_of other markdown.md 1.2.3 "$sha")"$'\n'"$4---"$'\n'$'body\n'
    # WHEN 견주거나 차이를 찍으면 THEN 같다로 내지 않고 형식에 맞지 않는 표식으로 거부한다
    expect_target_rejected --compare 'in the frontmatter of the target' || return 1
    expect_target_rejected --diff 'in the frontmatter of the target' || return 1
}

test_compare_stamp_in_value_quoted_before_first_item() { stamp_in_value_case quoted_before_first_item "$FLOW_QUOTED" $'paths: [\n' $'"a/**",\n"b/**"\n]\n'; }
test_compare_stamp_in_value_quoted_before_closing() { stamp_in_value_case quoted_before_closing "$FLOW_QUOTED" $'paths: [\n"a/**",\n"b/**"\n' $']\n'; }
test_compare_stamp_in_value_plain_before_first_item() { stamp_in_value_case plain_before_first_item "$FLOW_PLAIN" $'paths: [\n' $'a/**,\nc:/x/**\n]\n'; }
test_compare_stamp_in_value_plain_before_second_item() { stamp_in_value_case plain_before_second_item "$FLOW_PLAIN" $'paths: [\na/**,\n' $'c:/x/**\n]\n'; }
test_compare_stamp_in_value_plain_before_closing() { stamp_in_value_case plain_before_closing "$FLOW_PLAIN" $'paths: [\na/**,\nc:/x/**\n' $']\n'; }
test_compare_stamp_in_value_before_blank_comment_and_item() { stamp_in_value_case before_blank_comment_and_item "$FLOW_QUOTED" $'paths: [\n' $'\n# c\n"a/**",\n"b/**"\n]\n'; }

test_compare_missing() {
    # GIVEN 원본은 있고 들인 규칙은 없는 프로젝트
    new_case compare_missing
    write_rule markdown.md $'body\n'
    # WHEN 견주면 THEN 들인 규칙이 없다고 나오고, 들인 규칙에서 읽는 값은 none이다
    compare_as missing || return 1
    expect "recorded-version is none (got: $out)" [ "$(line_of recorded-version)" = none ] || return 1
    expect "recorded-sha256 is none (got: $out)" [ "$(line_of recorded-sha256)" = none ] || return 1
    expect "target-sha256 is none (got: $out)" [ "$(line_of target-sha256)" = none ] || return 1
    expect "target-hidden-chars is none (got: $out)" [ "$(line_of target-hidden-chars)" = none ] || return 1
    expect "no target is created" [ ! -e "$project/$RULE_TARGET" ] || return 1
}

test_compare_without_stamp_differs() {
    # GIVEN 표식 없는 파일이 원본과 다른 프로젝트
    new_case compare_without_stamp_differs
    write_rule markdown.md $'---\ndescription: x\n---\nbody\n'
    write_target $'---\ndescription: x\n---\nbody by hand\n'
    # WHEN 견주면 THEN 표식이 없고 다르다
    compare_as differs-without-stamp || return 1
    expect "recorded-version is none (got: $out)" [ "$(line_of recorded-version)" = none ] || return 1
    expect "recorded-sha256 is none (got: $out)" [ "$(line_of recorded-sha256)" = none ] || return 1
}

test_compare_without_stamp_same() {
    # GIVEN 표식 없는 파일이 원본과 바이트까지 같은 프로젝트
    new_case compare_without_stamp_same
    write_rule markdown.md $'body\n'
    write_target $'body\n'
    # WHEN 견주면 THEN 같다
    compare_as unchanged || return 1
    expect "recorded-sha256 is none (got: $out)" [ "$(line_of recorded-sha256)" = none ] || return 1
}

# malformed_case {이름} {플래그} {표식의 자리에 둘 글} : 프런트매터에 형식에 맞지 않는 source를 둔 들인 규칙.
malformed_case() {
    # GIVEN 원본을 들인 뒤 표식을 이 글로 바꾼 프로젝트
    new_case "malformed_$1_${2#--}"
    install_rule $'---\ndescription: x\n---\nbody\n' || return 1
    write_target $'---\ndescription: x\n'"$3"$'---\nbody\n'
    before=$(snapshot)
    # WHEN 견주거나 차이를 찍으면
    run "$2" "$plugin_root" "$project" other markdown.md
    # THEN 0이 아닌 값으로 끝나고 표준 출력에 아무것도 적지 않으며, 오류 글에 절대 경로가 없다
    expect_rejected 'in the frontmatter of the target' || return 1
    expect "stderr is one error line (got: $err)" is_one_error_line "$err" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

# stamp_with {plugin} {path} {version} {sha256} : 값을 그대로 넣은 표식 다섯 줄.
stamp_with() {
    printf 'source:\n    plugin: "%s"\n    path: "%s"\n    version: "%s"\n    sha256: "%s"\n' "$1" "$2" "$3" "$4"
}

# 이름, 표식의 자리에 둘 글. 두 줄씩 한 경우다. 경우마다 --compare와 --diff를 모두 본다.
malformed_table=(
    indented_line_under_source "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n    extra: "x"\n'
    blank_then_indented_line_under_source "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n\n    extra: "x"\n'
    short_hash "$(stamp_with other markdown.md 1.2.3 "${ZERO_SHA:1}")"$'\n'
    uppercase_hash "$(stamp_with other markdown.md 1.2.3 "A${ZERO_SHA:1}")"$'\n'
    version_with_space "$(stamp_with other markdown.md '1.0 beta' "$ZERO_SHA")"$'\n'
    plugin_differs "$(stamp_with another markdown.md 1.2.3 "$ZERO_SHA")"$'\n'
    path_differs "$(stamp_with other readme.md 1.2.3 "$ZERO_SHA")"$'\n'
    reordered $'source:\n    path: "markdown.md"\n    plugin: "other"\n    version: "1.2.3"\n    sha256: "'"$ZERO_SHA"$'"\n'
    tab_indent $'source:\n\tplugin: "other"\n\tpath: "markdown.md"\n\tversion: "1.2.3"\n\tsha256: "'"$ZERO_SHA"$'"\n'
    unquoted_value $'source:\n    plugin: other\n    path: "markdown.md"\n    version: "1.2.3"\n    sha256: "'"$ZERO_SHA"$'"\n'
    source_with_value $'source: x\n'
    source_key_with_space "source :"$'\n'"$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA" | awk 'NR > 1')"$'\n'
    quoted_source_key "\"source\":"$'\n'"$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA" | awk 'NR > 1')"$'\n'
    missing_last_line "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA" | awk 'NR < 5')"$'\n'
    two_stamps "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n'"$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n'
    quoted_value_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n"a/**",\n'
    plain_value_with_colon_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\nc:/x/**,\n'
    closing_bracket_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n]\n'
    key_without_space_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\ntitle:y\n'
    quoted_key_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n"title": y\n'
    flow_mapping_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n{a: b},\n'
    spaces_only_under_stamp "$(stamp_with other markdown.md 1.2.3 "$ZERO_SHA")"$'\n    \n'
)

# expect_target_rejected {플래그} {표준 오류에 들 글} : GIVEN에서 만든 들인 규칙을 이 플래그로 견주어 거부되는지 본다.
expect_target_rejected() {
    before=$(snapshot)
    run "$1" "$plugin_root" "$project" other markdown.md
    expect_rejected "$2" || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

test_compare_target_with_nul() {
    # GIVEN 들인 규칙에 NUL 바이트가 든 프로젝트
    new_case compare_target_with_nul
    install_rule $'body\n' || return 1
    printf 'a\000b\n' >> "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 거부한다
    expect_target_rejected --compare 'target has NUL bytes' || return 1
    expect_target_rejected --diff 'target has NUL bytes' || return 1
}

test_compare_target_with_crlf() {
    # GIVEN 줄 끝이 CRLF인 줄이 든 들인 규칙
    new_case compare_target_with_crlf
    install_rule $'body\n' || return 1
    printf 'more\r\n' >> "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 거부한다
    expect_target_rejected --compare 'target has CR characters' || return 1
    expect_target_rejected --diff 'target has CR characters' || return 1
}

test_compare_target_too_large() {
    # GIVEN 상한 (1 MiB)보다 큰 들인 규칙
    new_case compare_target_too_large
    install_rule $'body\n' || return 1
    head -c 1048577 < /dev/zero | tr '\000' 'a' >> "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 거부한다
    expect_target_rejected --compare 'target is larger than' || return 1
    expect_target_rejected --diff 'target is larger than' || return 1
}

test_compare_unreadable_target() {
    # GIVEN 읽을 권한이 없는 들인 규칙
    new_case compare_unreadable_target
    install_rule $'body\n' || return 1
    before=$(snapshot)
    chmod -- 000 "$project/$RULE_TARGET"
    if [ -r "$project/$RULE_TARGET" ]; then
        # 권한과 상관없이 읽는 사용자 (root 등)에서는 이 경우를 만들 수 없다.
        chmod -- 644 "$project/$RULE_TARGET"
        return 0
    fi
    # WHEN 견주면
    run --compare "$plugin_root" "$project" other markdown.md
    chmod -- 644 "$project/$RULE_TARGET"
    # THEN 들인 규칙이 없다고 내지 않고 거부한다
    expect_rejected 'cannot read the target' || return 1
    expect "stderr has no absolute path (got: $err)" lacks "$err" "$case_dir" || return 1
}

test_compare_target_link() {
    # GIVEN 들인 규칙의 자리가 프로젝트 밖의 파일을 가리키는 심볼릭 링크인 프로젝트
    new_case compare_target_link
    write_rule markdown.md $'body\n'
    printf 'body\n' > "$outside/markdown.md"
    mkdir -p -- "$project/.claude/rules/other"
    ln -s -- "$outside/markdown.md" "$project/$RULE_TARGET"
    # WHEN 견주면 THEN 거부한다
    expect_target_rejected --compare 'symbolic link' || return 1
    expect_target_rejected --diff 'symbolic link' || return 1
}

test_compare_source_check_is_kept() {
    # GIVEN 줄 끝이 CRLF인 원본
    new_case compare_source_check_is_kept
    write_rule markdown.md $'body\r\n'
    # WHEN 견주면 THEN 플래그 없는 방식과 같은 원본의 검사에서 거부한다
    expect_target_rejected --compare 'source rule has CR characters' || return 1
    expect_target_rejected --diff 'source rule has CR characters' || return 1
}

test_compare_hidden_chars() {
    # GIVEN 폭이 없는 글자 하나가 든 원본을 들인 뒤, 들인 규칙에 글의 방향을 바꾸는 글자와 BOM 글자를 더한 프로젝트
    new_case compare_hidden_chars
    install_rule $'a\xe2\x80\x8bb\n' || return 1
    printf 'c\xe2\x80\xaed\xef\xbb\xbf\n' >> "$project/$RULE_TARGET"
    # WHEN 견주면
    compare_as project-modified || return 1
    # THEN 견주는 두 글마다 눈에 보이지 않는 글자의 수가 나온다
    expect "source-hidden-chars is 1 (got: $out)" [ "$(line_of source-hidden-chars)" = 1 ] || return 1
    expect "target-hidden-chars is 3 (got: $out)" [ "$(line_of target-hidden-chars)" = 3 ] || return 1
}

test_diff_has_no_stamp() {
    # GIVEN 들인 뒤에 원본의 프런트매터가 바뀐 프로젝트
    new_case diff_has_no_stamp
    install_rule $'---\ndescription: x\n---\nbody\n' || return 1
    write_rule markdown.md $'---\ndescription: y\n---\nbody\n'
    # WHEN 차이를 찍으면
    diff_runs || return 1
    # THEN 머리 두 줄은 정한 상대 경로이고, 표식의 줄은 차이로 나오지 않으며, 임시 파일의 경로가 없다
    local first second
    first=$(printf '%s\n' "$out" | awk 'NR == 1')
    second=$(printf '%s\n' "$out" | awk 'NR == 2')
    expect "first line names the target (got: $first)" [ "$first" = "--- $RULE_TARGET" ] || return 1
    expect "second line names the source (got: $second)" [ "$second" = '+++ other:rule/markdown.md' ] || return 1
    expect "diff shows the change (got: $out)" contains "$out" $'\n-description: x\n+description: y' || return 1
    expect "diff has no stamp line (got: $out)" lacks "$out" 'source:' || return 1
    expect "diff has no stamp value (got: $out)" lacks "$out" 'sha256' || return 1
    expect "diff has no absolute path (got: $out)" lacks "$out" "$case_dir" || return 1
}

test_diff_missing_target() {
    # GIVEN 들인 규칙이 없는 프로젝트
    new_case diff_missing_target
    write_rule markdown.md $'body\n'
    # WHEN 차이를 찍으면 THEN 빈 글에서 원본으로 가는 차이가 나온다
    diff_runs || return 1
    expect "diff adds the source (got: $out)" contains "$out" $'\n+body' || return 1
}

test_diff_escapes_fence_and_control() {
    # GIVEN 원본과 들인 규칙에 코드 블록의 펜스가 있고, 들인 규칙에만 제어 문자가 든 줄을 더한 프로젝트
    new_case diff_escapes_fence_and_control
    install_rule $'```\ncode\n```\n  ~~~\nbody\n' || return 1
    printf 'a\033[31mb\n' >> "$project/$RULE_TARGET"
    # WHEN 차이를 찍으면
    diff_runs || return 1
    # THEN 코드 블록을 닫을 수 있는 줄과 제어 문자가 그대로 나오지 않는다
    expect "diff has the control line (got: $out)" contains "$out" '-a\x1b[31mb' || return 1
    expect "diff has no raw escape character" lacks "$out" $'\033' || return 1
    expect "diff has an escaped fence (got: $out)" contains "$out" '\x7e~~' || return 1
    expect "diff has no line that closes a code block (got: $out)" eval '! has_fence_line "$out"' || return 1
}

test_diff_truncates_lines() {
    # GIVEN 들인 규칙에 줄 400개를 더한 프로젝트
    new_case diff_truncates_lines
    install_rule $'body\n' || return 1
    awk 'BEGIN { for (i = 1; i <= 400; i++) print "line " i }' >> "$project/$RULE_TARGET"
    # WHEN 차이를 찍으면
    diff_runs || return 1
    # THEN 상한까지만 찍고 마지막 줄이 잘렸다고 알린다
    local count last
    count=$(printf '%s\n' "$out" | awk 'END { print NR }')
    last=$(printf '%s\n' "$out" | awk 'END { print }')
    expect "diff has at most 301 lines (got $count)" [ "$count" -le 301 ] || return 1
    expect "last line says it was truncated (got: $last)" [ "${last#truncated: }" != "$last" ] || return 1
}

test_diff_truncates_long_line() {
    # GIVEN 들인 규칙에 500글자인 줄 하나를 더한 프로젝트
    new_case diff_truncates_long_line
    install_rule $'body\n' || return 1
    awk 'BEGIN { s = ""; for (i = 1; i <= 500; i++) s = s "x"; print s }' >> "$project/$RULE_TARGET"
    # WHEN 차이를 찍으면
    diff_runs || return 1
    # THEN 줄을 상한에서 자르고 마지막 줄이 잘렸다고 알린다
    local longest last
    longest=$(printf '%s\n' "$out" | awk '{ if (length($0) > n) n = length($0) } END { print n }')
    last=$(printf '%s\n' "$out" | awk 'END { print }')
    expect "no line is longer than 400 bytes (got $longest)" [ "$longest" -le 400 ] || return 1
    expect "last line says it was truncated (got: $last)" [ "${last#truncated: }" != "$last" ] || return 1
}

# flag_pair_case {이름} {인자...} : 새 플래그를 다른 플래그와 함께 주면 거부하고 아무것도 쓰지 않는다.
flag_pair_case() {
    # GIVEN 원본은 있고 들인 규칙은 없는 프로젝트
    new_case "flag_pair_$1"
    shift
    write_rule markdown.md $'body\n'
    before=$(snapshot)
    # WHEN 플래그 둘을 주면
    run "$@" "$plugin_root" "$project" other markdown.md
    # THEN 인자가 틀렸다고 거부하고, 들인 규칙을 만들지 않는다
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect_rejected 'give at most one flag' || return 1
}

test_flag_pair_write_compare() { flag_pair_case write_compare --write --compare; }
test_flag_pair_compare_write() { flag_pair_case compare_write --compare --write; }
test_flag_pair_write_diff() { flag_pair_case write_diff --write --diff; }
test_flag_pair_diff_write() { flag_pair_case diff_write --diff --write; }
test_flag_pair_compare_diff() { flag_pair_case compare_diff --compare --diff; }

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
while [ "$i" -lt "${#version_table[@]}" ]; do
    reason=''
    version_case "${version_table[i]}" "${version_table[i + 1]}" "${version_table[i + 2]}"
    report "version_${version_table[i]}" "$?"
    i=$((i + 3))
done

i=0
while [ "$i" -lt "${#malformed_table[@]}" ]; do
    for flag in --compare --diff; do
        reason=''
        malformed_case "${malformed_table[i]}" "$flag" "${malformed_table[i + 1]}"
        report "malformed_${malformed_table[i]}_${flag#--}" "$?"
    done
    i=$((i + 2))
done

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'failed:%s\n' "$failed_names"
    exit 1
fi
exit 0
