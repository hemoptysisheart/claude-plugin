#!/bin/bash
# state_test.sh : state.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#
# 실행
#   bash sdd/scripts/state_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#   Go로 쓴 yq와 jq가 있어야 한다. 테스트도 출력을 jq로 읽는다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 git 저장소 (repo)를 새로 만들고, 그 안에 이슈 디렉토리
#   doc/issue/7-sample_issue를 둔다. 이 레포지토리의 브랜치와 doc/issue 아래의 파일은 쓰지 않는다.
#   임시 저장소는 지어낸 사용자 이름과 이메일로 커밋하고, 전역 설정과 시스템 설정을 읽지 않는다 (GIT_CONFIG_GLOBAL, GIT_CONFIG_NOSYSTEM).
#   HOME도 임시 디렉토리로 둔다. 끝날 때 trap으로 모두 지운다.
#
# 경우는 함수 하나 (test_로 시작)이거나, 인자의 꼴처럼 표로 도는 것이다.
# 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

set -u
export LC_ALL=C

# 물려받은 git의 환경 변수 (GIT_DIR, GIT_INDEX_FILE 등)를 지운다. git 훅 안에서 실행해도 임시 저장소만 쓰게 하려는 것이다.
# 지울 이름은 git이 저장소마다의 것으로 내는 목록 (git rev-parse --local-env-vars)이다. 이름은 영어 대문자와 _만 받는다.
for git_variable in $(git rev-parse --local-env-vars 2> /dev/null); do
    if [[ $git_variable =~ ^[A-Z_]+$ ]]; then
        unset "$git_variable"
    fi
done
unset git_variable

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/sdd/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../.." || exit 1
else
    cd -- ../.. || exit 1
fi
readonly SCRIPT=$PWD/sdd/scripts/state.sh
readonly ROLES_DIR=$PWD/sdd/skills/design/roles
readonly EXECUTE_ROLES_DIR=$PWD/sdd/skills/execute/roles

work=$(mktemp -d) || exit 1
trap 'rm -rf -- "$work"' EXIT

# 임시 저장소의 git은 전역 설정과 시스템 설정을 읽지 않고, 지어낸 사람으로 커밋한다.
# 스크립트도 이 환경으로 실행되므로, 스크립트가 읽는 설정도 임시 저장소의 것뿐이다.
mkdir -p -- "$work/home"
export HOME=$work/home
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME='Sample Tester'
export GIT_AUTHOR_EMAIL='tester@example.invalid'
export GIT_COMMITTER_NAME='Sample Tester'
export GIT_COMMITTER_EMAIL='tester@example.invalid'
# 임시 디렉토리 위에 있는 저장소를 찾지 않게 한다.
export GIT_CEILING_DIRECTORIES=$work

readonly ISSUE=7-sample_issue
readonly ISSUE_DIR=doc/issue/$ISSUE
readonly IB=issue/$ISSUE/base

# ============================================================
# 도구
# ============================================================

# 지금 경우의 자리. new_case가 정한다.
case_dir=''
repo=''
# 스크립트를 실행할 때의 PATH. 비어 있으면 테스트의 PATH를 그대로 쓴다.
run_path=''
# 스크립트를 실행할 때의 TMPDIR. 비어 있으면 테스트의 TMPDIR을 그대로 쓴다.
run_tmpdir=''
# 스크립트를 실행할 때 더 내보낼 환경 변수 ("이름=값"의 목록). 경우마다 실행 루프가 비운다.
run_env=()
# 스크립트의 경로. 경우가 사본으로 바꿀 수 있다.
script=$SCRIPT
# 마지막 실행의 결과.
status=0
out=''
err=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''

# g {인자...} : 지금 경우의 저장소에서 git을 실행한다.
g() {
    git -C "$repo" "$@"
}

# write_file {저장소 안의 경로} {내용} : 파일을 printf '%s'로 쓴다.
write_file() {
    mkdir -p -- "$repo/$(dirname -- "$1")"
    printf '%s' "$2" > "$repo/$1"
}

# write_doc {저장소 안의 경로} {status의 값} : 프런트매터에 status만 든 문서를 쓴다.
write_doc() {
    write_file "$1" "---"$'\n'"status: $2"$'\n'"---"$'\n\n'"# Title"$'\n'
}

# write_record {항목...} : 이터레이션의 기록을 쓴다. 항목은 "{number}:{status}:{debate}"이고, 없으면 빈 목록이다.
write_record() {
    local text=$'---\n'
    local item number rest
    if [ "$#" -eq 0 ]; then
        text+=$'iterations: []\n'
    else
        text+=$'iterations:\n'
        for item in "$@"; do
            number=${item%%:*}
            rest=${item#*:}
            text+="    - number: $number"$'\n'"      status: ${rest%%:*}"$'\n'"      debate: ${rest#*:}"$'\n'
        done
    fi
    text+=$'---\n\n# Iterations\n'
    write_file "$ISSUE_DIR/iteration.md" "$text"
}

# write_parcel {parcel 파일의 이름} {status의 값} [{기다리는 parcel의 번호}...] : 프런트매터에 status와 waits가 든 parcel 문서를 쓴다.
#   번호가 없으면 waits는 빈 목록이다.
write_parcel() {
    local name=$1 value=$2 text
    shift 2
    text="---"$'\n'"status: $value"$'\n'
    if [ "$#" -eq 0 ]; then
        text+="waits: []"$'\n'
    else
        text+="waits:"$'\n'
        local number
        for number in "$@"; do
            text+="    - $number"$'\n'
        done
    fi
    text+="---"$'\n\n'"# Title"$'\n'
    write_file "$ISSUE_DIR/plan/$name" "$text"
}

# write_parcel_front {parcel 파일의 이름} {프런트매터의 내용} : 프런트매터를 글 그대로 쓴 parcel 문서를 쓴다.
write_parcel_front() {
    write_file "$ISSUE_DIR/plan/$1" "---"$'\n'"$2"$'\n'"---"$'\n\n'"# Title"$'\n'
}

# commit_all {메시지} : 작업 트리의 모든 변경을 커밋한다.
commit_all() {
    g add -A > /dev/null && g commit -q -m "$1" > /dev/null
}

# merge_into {브랜치} : 지금 브랜치에 그 브랜치를 머지 커밋을 남기는 머지로 머지한다.
merge_into() {
    g merge -q --no-ff -m "Merge $1" "$1" > /dev/null
}

# files_of {필드} : 출력의 그 필드 (문자열이나 객체의 목록)에서 parcel 파일의 이름만 공백으로 이어 찍는다.
files_of() {
    jq -r --arg k "$1" '[.[$k][]? | if type == "object" then .file else . end | split("/") | last] | join(" ")' <<< "$out" 2> /dev/null
}

# has_notice {코드} {parcel 파일의 이름} : notices에 그 코드와 그 parcel의 객체가 있다.
has_notice() {
    jq_true '[.notices[] | select(.code == "'"$1"'" and .file == "'"$ISSUE_DIR/plan/$2"'")] | length == 1'
}

# start_execution {회차} {이슈 브랜치의 기록...} : 이슈 브랜치에서 이터레이션 브랜치를 만들고, 그 기록에 회차의 항목을 execution으로 더해
#   지금까지의 작업 트리와 함께 커밋한다. 이슈 브랜치의 기록은 뒤의 인자로 받는다.
start_execution() {
    local number=$1
    shift
    start_iteration "$number"
    write_record "$@" "$number:execution:done"
    commit_all "Iteration $number designed"
}

# new_case {이름} : 경우의 디렉토리와 저장소를 새로 만든다.
#   main에 설치된 규칙과 이슈 디렉토리를 커밋하고, 이슈 브랜치로 옮긴다.
#   개요는 open, 요구사항과 두 색인은 empty, 이터레이션의 기록은 빈 목록이다.
new_case() {
    case_dir=$work/$1
    repo=$case_dir/repo
    run_path=''
    run_tmpdir=''
    script=$SCRIPT
    mkdir -p -- "$repo"
    git init -q -b main "$repo"
    local rule
    for rule in sdd/issue.md sdd/issue_readme.md sdd/issue_prd.md sdd/issue_decision.md sdd/issue_plan.md h2/markdown.md h2/readme.md; do
        write_file ".claude/rules/$rule" $'# Rule\n'
    done
    write_file doc/issue/README.md $'# Issue\n'
    write_doc "$ISSUE_DIR/README.md" open
    write_doc "$ISSUE_DIR/PRD.md" empty
    write_doc "$ISSUE_DIR/decision/README.md" empty
    write_doc "$ISSUE_DIR/plan/README.md" empty
    write_record
    commit_all 'Start the sample issue'
    g switch -q -c "$IB"
}

# start_iteration {회차} : 지금 브랜치에서 이터레이션 브랜치 issue/7-sample_issue/{회차}/base를 만들어 옮긴다.
start_iteration() {
    g switch -q -c "issue/$ISSUE/$1/base"
}

# run {인자...} : 지금 경우의 저장소의 루트에서 state.sh를 실행하고 status, out, err에 담는다.
run() {
    run_in "$repo" "$@"
}

# run_in {디렉토리} {인자...} : 그 디렉토리에서 state.sh를 실행한다.
run_in() {
    local dir=$1
    shift
    (
        cd -- "$dir" || exit 1
        if [ -n "$run_path" ]; then
            export PATH=$run_path
        fi
        if [ -n "$run_tmpdir" ]; then
            export TMPDIR=$run_tmpdir
        fi
        for assignment in ${run_env[@]+"${run_env[@]}"}; do
            export "$assignment"
        done
        "$BASH" "$script" "$@"
    ) > "$case_dir/out" 2> "$case_dir/err"
    status=$?
    out=$(< "$case_dir/out")
    err=$(< "$case_dir/err")
}

# field {이름} : 출력의 맨 위 필드의 값. 문자열과 수는 그대로, 그 밖은 JSON으로 찍는다. 없으면 빈 글이다.
field() {
    jq -r --arg k "$1" '.[$k] // empty | if type == "string" or type == "number" then tostring else tojson end' <<< "$out" 2> /dev/null
}

# jq_true {식} : 출력에 식을 적용한 값이 true다.
jq_true() {
    [ "$(jq -r "$1" <<< "$out" 2> /dev/null)" = true ]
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

# lacks {글} {찾을 글} : 글에 찾을 글이 없다.
lacks() {
    [[ $1 != *"$2"* ]]
}

# is_one_error_line {글} : "error: "로 시작하는 한 줄이다.
is_one_error_line() {
    [[ $1 == 'error: '* && $1 != *$'\n'* ]]
}

# is_one_object : 출력이 JSON 값 하나이고 그것이 객체다.
is_one_object() {
    [ "$(jq -s 'length == 1 and (.[0] | type) == "object"' <<< "$out" 2> /dev/null)" = true ]
}

# has_no_absolute_path : 출력의 어느 문자열도 /로 시작하지 않고, 출력에 경우의 디렉토리의 경로가 없다.
has_no_absolute_path() {
    jq_true '[.. | strings | select(startswith("/"))] | length == 0' && lacks "$out" "$work"
}

# expect_ok {verdict} : 종료 코드가 0이고, 출력이 객체 하나이고, verdict가 그 값이고, 절대 경로가 없다.
expect_ok() {
    expect "exit status is 0 (got $status, stderr: $err)" [ "$status" -eq 0 ] || return 1
    expect "stdout is one JSON object (got: $out)" is_one_object || return 1
    expect "verdict is $1 (got: $out)" [ "$(field verdict)" = "$1" ] || return 1
    expect "no absolute path in stdout (got: $out)" has_no_absolute_path || return 1
}

# expect_blocked {reason} : verdict가 blocked이고 reason이 그 코드다.
expect_blocked() {
    expect_ok blocked || return 1
    expect "reason is $1 (got: $out)" [ "$(field reason)" = "$1" ] || return 1
}

# repo_snapshot : 저장소의 상태 (git status, 브랜치의 목록, 인덱스 파일의 체크섬과 시각)를 찍는다.
repo_snapshot() {
    git -C "$repo" --no-optional-locks -c core.fsmonitor=false status --porcelain=v1 -z --untracked-files=all | od -c
    git -C "$repo" for-each-ref --format='%(refname) %(objectname)'
    git -C "$repo" symbolic-ref HEAD
    cksum < "$repo/.git/index"
    ls -lT -- "$repo/.git/index" 2> /dev/null || ls -l --full-time -- "$repo/.git/index"
}

# fake_bin {이름...} : 그 명령들만 실제 명령으로 이어 둔 디렉토리를 만들고 run_path에 둔다.
fake_bin() {
    local bin=$case_dir/bin
    local name
    mkdir -p -- "$bin"
    for name in "$@"; do
        ln -s -- "$(command -v "$name")" "$bin/$name"
    done
    run_path=$bin
}

# 스크립트가 쓰는 바깥 명령 가운데 yq와 jq를 뺀 것.
readonly BASE_COMMANDS='git awk head find'

# ============================================================
# 인자
# ============================================================

# argument_case {이름} {인자...} : 인자의 수나 스킬의 이름이 틀렸다.
argument_case() {
    local name=$1
    shift
    # GIVEN 개요가 있는 이슈
    new_case "argument_$name"
    # WHEN 틀린 인자로 부르면
    run "$@"
    # THEN 종료 코드가 0이 아니고, 표준 출력이 비었고, 표준 오류는 정해진 한 줄이다
    expect "exit status is not 0 (got $status)" [ "$status" -ne 0 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one line starting with error: (got: $err)" is_one_error_line "$err" || return 1
}

test_argument_none() { argument_case none; }
test_argument_one() { argument_case one design; }
test_argument_three() { argument_case three design 7 extra; }
test_argument_unknown_skill() { argument_case unknown_skill planner 7; }
# 이슈 스킬은 둘째 인자 없이도 받으므로, 인자가 셋인 것이 틀린 인자다.
test_argument_issue_skill() { argument_case issue_skill issue 7 extra; }
test_argument_issue_none_after_skill() { argument_case issue_none_after_skill; }

test_argument_one_message_unchanged() {
    # GIVEN 개요가 있는 이슈
    new_case argument_one_message_unchanged
    local skill
    for skill in design execute iterate; do
        # WHEN 이슈 스킬이 아닌 스킬을 둘째 인자 없이 부르면
        run "$skill"
        # THEN 종료 코드가 2이고 표준 오류의 글이 둘째 인자를 받기 전과 같다
        expect "exit status is 2 for $skill (got $status)" [ "$status" -eq 2 ] || return 1
        expect "stdout is empty for $skill (got: $out)" [ -z "$out" ] || return 1
        expect "stderr is the usage line for $skill (got: $err)" [ "$err" = 'error: usage: state.sh SKILL ISSUE' ] || return 1
    done
}
test_argument_upper_case_skill() { argument_case upper_case_skill Design 7; }

# ============================================================
# 저장소
# ============================================================

test_not_git_repository() {
    # GIVEN git 저장소가 아닌 디렉토리
    case_dir=$work/not_git_repository
    mkdir -p -- "$case_dir/plain"
    run_path=''
    script=$SCRIPT
    # WHEN 거기서 부르면
    run_in "$case_dir/plain" design 7
    # THEN blocked이고 종료 코드가 0이다
    expect_blocked not_git_repository || return 1
}

test_not_repository_root() {
    # GIVEN 저장소의 하위 디렉토리
    new_case not_repository_root
    # WHEN 거기서 부르면
    run_in "$repo/doc" design 7
    # THEN blocked이다
    expect_blocked not_repository_root || return 1
}

test_document_path_symlink() {
    # GIVEN doc/issue가 저장소 밖을 가리키는 심볼릭 링크
    new_case document_path_symlink
    mv -- "$repo/doc/issue" "$case_dir/real_issue"
    ln -s -- "$case_dir/real_issue" "$repo/doc/issue"
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked document_path_symlink || return 1
}

test_operation_in_progress() {
    # GIVEN 머지가 진행 중인 저장소 (충돌한 머지)
    new_case operation_in_progress
    start_iteration 1
    write_file a.txt $'one\n'
    commit_all 'one'
    g switch -q "$IB"
    write_file a.txt $'two\n'
    commit_all 'two'
    g merge -q "issue/$ISSUE/1/base" > /dev/null 2>&1
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked operation_in_progress || return 1
}

# ============================================================
# 이슈를 가리키는 글
# ============================================================

# issue_found_case {이름} {이슈를 가리키는 글} : 받는 꼴의 글은 이슈 하나를 가린다.
issue_found_case() {
    # GIVEN 첫 이터레이션 브랜치
    new_case "issue_found_$1"
    start_iteration 1
    # WHEN 그 꼴의 글로 부르면
    run design "$2"
    # THEN 이슈를 가리고 start다
    expect_ok start || return 1
    expect "issue is $ISSUE (got: $out)" [ "$(field issue)" = "$ISSUE" ] || return 1
}

test_issue_found_number() { issue_found_case number 7; }
test_issue_found_hash_number() { issue_found_case hash_number '#7'; }
test_issue_found_name() { issue_found_case name "$ISSUE"; }
test_issue_found_path() { issue_found_case path "doc/issue/$ISSUE"; }
test_issue_found_path_slash() { issue_found_case path_slash "doc/issue/$ISSUE/"; }

# issue_rejected_case {이름} {이슈를 가리키는 글} {reason} : 이슈 하나와 맞지 않는 글.
#   저장소 밖에 이슈처럼 꾸민 디렉토리를 두어, 글을 경로로 열면 start가 나오게 한다.
#   글에 든 표지 (MARK)가 출력에 없는지도 본다.
issue_rejected_case() {
    # GIVEN 첫 이터레이션 브랜치와, 저장소 밖의 이슈처럼 꾸민 디렉토리
    new_case "issue_rejected_$1"
    start_iteration 1
    mkdir -p -- "$case_dir/outside/7-MARK"
    cp -R -- "$repo/$ISSUE_DIR/." "$case_dir/outside/7-MARK/"
    # WHEN 그 글로 부르면
    run design "$2"
    # THEN blocked이고 글은 출력에 없다
    expect_blocked "$3" || return 1
    expect "issue is absent (got: $out)" [ -z "$(field issue)" ] || return 1
    expect "stdout lacks the argument (got: $out)" lacks "$out" MARK || return 1
    expect "stdout lacks the argument (got: $out)" lacks "$out" "$2" || return 1
}

test_issue_rejected_dash() { issue_rejected_case dash '-MARK' issue_argument_invalid; }
test_issue_rejected_dot_dot() { issue_rejected_case dot_dot '../outside/7-MARK' issue_argument_invalid; }
test_issue_rejected_dot_dot_inside() { issue_rejected_case dot_dot_inside "doc/issue/../issue/$ISSUE" issue_argument_invalid; }
test_issue_rejected_absolute() { issue_rejected_case absolute "$work/issue_rejected_absolute/outside/7-MARK" issue_argument_invalid; }
test_issue_rejected_quote() { issue_rejected_case quote "7'MARK" issue_argument_invalid; }
test_issue_rejected_space() { issue_rejected_case space '7 MARK' issue_argument_invalid; }
test_issue_rejected_unknown_number() { issue_rejected_case unknown_number '8' issue_not_found; }
test_issue_rejected_unknown_name() { issue_rejected_case unknown_name '7-MARK' issue_not_found; }

test_issue_absolute_path_to_real_issue() {
    # GIVEN 첫 이터레이션 브랜치
    new_case issue_absolute_path_to_real_issue
    start_iteration 1
    # WHEN 진짜 이슈 디렉토리의 절대 경로로 부르면
    run design "$repo/$ISSUE_DIR"
    # THEN 경로로 열지 않으므로 blocked이다
    expect_blocked issue_argument_invalid || return 1
    expect "stdout lacks the case directory (got: $out)" lacks "$out" "$case_dir" || return 1
}

test_issue_ambiguous() {
    # GIVEN 번호가 같은 이슈 디렉토리 둘
    new_case issue_ambiguous
    write_doc doc/issue/7-other_issue/README.md open
    commit_all 'Another issue with the same number'
    start_iteration 1
    # WHEN 번호로 부르면
    run design 7
    # THEN blocked이다
    expect_blocked issue_ambiguous || return 1
}

test_issue_symlink_inside() {
    # GIVEN 이슈 디렉토리 아래에 심볼릭 링크
    new_case issue_symlink_inside
    start_iteration 1
    ln -s -- "$case_dir" "$repo/$ISSUE_DIR/decision/link.md"
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked issue_symlink || return 1
}

# ============================================================
# 도구
# ============================================================

test_yq_missing() {
    # GIVEN yq가 없는 PATH
    new_case yq_missing
    start_iteration 1
    fake_bin $BASE_COMMANDS jq
    # WHEN 부르면
    run design 7
    # THEN blocked이고 reason이 yq가 없는 것을 가린다
    expect_blocked yq_missing || return 1
}

test_yq_other_implementation() {
    # GIVEN Python으로 쓴 yq처럼 버전을 내는 yq가 있는 PATH
    new_case yq_other_implementation
    start_iteration 1
    fake_bin $BASE_COMMANDS jq
    printf '#!/bin/sh\necho "yq 3.4.3"\n' > "$run_path/yq"
    chmod +x "$run_path/yq"
    # WHEN 부르면
    run design 7
    # THEN blocked이고 reason이 다른 구현인 것을 가린다
    expect_blocked yq_not_go || return 1
}

test_jq_missing() {
    # GIVEN jq가 없는 PATH
    new_case jq_missing
    start_iteration 1
    fake_bin $BASE_COMMANDS yq
    # WHEN 부르면
    run design 7
    # THEN blocked이고 reason이 jq가 없는 것을 가린다
    expect_blocked jq_missing || return 1
}

# ============================================================
# 설치한 규칙과 역할의 지침
# ============================================================

test_rules_missing() {
    # GIVEN h2/readme.md가 설치되지 않은 저장소
    new_case rules_missing
    g rm -q -- .claude/rules/h2/readme.md
    commit_all 'Remove a rule'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이고 없는 규칙이 출력에 있다
    expect_blocked rules_missing || return 1
    expect "missing_rules is [\"h2/readme.md\"] (got: $out)" [ "$(field missing_rules)" = '["h2/readme.md"]' ] || return 1
}

test_role_files_missing() {
    # GIVEN 역할의 지침 하나 (opponent.md)가 없는 플러그인의 사본
    new_case role_files_missing
    start_iteration 1
    local plugin=$case_dir/plugin
    mkdir -p -- "$plugin/scripts" "$plugin/skills/design/roles"
    cp -- "$SCRIPT" "$plugin/scripts/state.sh"
    cp -- "$ROLES_DIR/common.md" "$ROLES_DIR/verifier.md" "$ROLES_DIR/first_reader.md" "$plugin/skills/design/roles/"
    script=$plugin/scripts/state.sh
    # WHEN 그 사본으로 부르면
    run design 7
    # THEN blocked이고 없는 파일이 출력에 있다
    expect_blocked role_files_missing || return 1
    expect "missing_roles is [\"roles/opponent.md\"] (got: $out)" [ "$(field missing_roles)" = '["roles/opponent.md"]' ] || return 1
}

# ============================================================
# 개요
# ============================================================

test_overview_draft() {
    # GIVEN 개요의 값이 draft로 커밋되었다
    new_case overview_draft
    write_doc "$ISSUE_DIR/README.md" draft
    commit_all 'Commit a draft overview'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked overview_draft || return 1
    expect "file is the overview (got: $out)" [ "$(field file)" = "$ISSUE_DIR/README.md" ] || return 1
}

test_overview_missing() {
    # GIVEN 개요가 커밋되지 않은 이슈
    new_case overview_missing
    g rm -q -- "$ISSUE_DIR/README.md"
    commit_all 'Remove the overview'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked overview_missing || return 1
}

test_overview_status_invalid() {
    # GIVEN 개요의 status가 규칙에 없는 값이다
    new_case overview_status_invalid
    write_doc "$ISSUE_DIR/README.md" 'MARK_OVERVIEW'
    commit_all 'Bad overview status'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이고 그 값은 출력에 없다
    expect_blocked status_invalid || return 1
    expect "stdout lacks the value (got: $out)" lacks "$out" MARK_OVERVIEW || return 1
}

test_overview_without_front_matter() {
    # GIVEN 프런트매터가 없는 개요
    new_case overview_without_front_matter
    write_file "$ISSUE_DIR/README.md" $'# Title\n\nbody\n'
    commit_all 'Overview without front matter'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked front_matter_unreadable || return 1
    expect "file is the overview (got: $out)" [ "$(field file)" = "$ISSUE_DIR/README.md" ] || return 1
}

# ============================================================
# 이터레이션의 기록
# ============================================================

test_record_missing() {
    # GIVEN 이터레이션의 기록이 없는 이슈 (이 기록을 쓰기 전에 시작한 이슈)
    new_case record_missing
    g rm -q -- "$ISSUE_DIR/iteration.md"
    commit_all 'Remove the record'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이고 읽지 못한 파일이 출력에 있다
    expect_blocked iteration_record_missing || return 1
    expect "file is the record (got: $out)" [ "$(field file)" = "$ISSUE_DIR/iteration.md" ] || return 1
}

# record_invalid_case {이름} {프런트매터의 내용} : 기록의 값이 규칙이 정한 값이 아니다.
#   값에 든 표지 (MARK)가 출력에 없는지도 본다.
record_invalid_case() {
    # GIVEN 그 기록이 커밋된 이터레이션 브랜치
    new_case "record_invalid_$1"
    start_iteration 1
    write_file "$ISSUE_DIR/iteration.md" "---"$'\n'"$2"$'\n'"---"$'\n'
    commit_all 'Bad record'
    # WHEN 부르면
    run design 7
    # THEN blocked이고 그 값의 글은 출력에 없다
    expect_blocked iteration_record_invalid || return 1
    expect "file is the record (got: $out)" [ "$(field file)" = "$ISSUE_DIR/iteration.md" ] || return 1
    expect "stdout lacks the value (got: $out)" lacks "$out" MARK || return 1
}

test_record_invalid_status_word() {
    record_invalid_case status_word $'iterations:\n    - number: 1\n      status: MARK_status\n      debate: draft'
}
test_record_invalid_status_list() {
    record_invalid_case status_list $'iterations:\n    - number: 1\n      status: [MARK_a, MARK_b]\n      debate: draft'
}
test_record_invalid_status_object() {
    record_invalid_case status_object $'iterations:\n    - number: 1\n      status: {MARK_key: MARK_value}\n      debate: draft'
}
test_record_invalid_debate_word() {
    record_invalid_case debate_word $'iterations:\n    - number: 1\n      status: design\n      debate: MARK_round'
}
test_record_invalid_number_string() {
    record_invalid_case number_string $'iterations:\n    - number: "1"\n      status: design\n      debate: draft\n      note: MARK'
}
test_record_invalid_number_gap() {
    record_invalid_case number_gap $'iterations:\n    - number: 1\n      status: done\n      debate: done\n    - number: 3\n      status: design\n      debate: draft'
}
test_record_invalid_not_a_list() {
    record_invalid_case not_a_list $'iterations: MARK_text'
}
test_record_invalid_missing_key() {
    record_invalid_case missing_key $'other: MARK_text'
}
test_record_invalid_design_with_debate_done() {
    record_invalid_case design_with_debate_done $'iterations:\n    - number: 1\n      status: design\n      debate: done'
}

test_record_in_progress_on_issue_branch() {
    # GIVEN 이슈 브랜치의 기록에 진행 중인 항목이 있다
    new_case record_in_progress_on_issue_branch
    write_record 1:design:draft
    commit_all 'In-progress item on the issue branch'
    start_iteration 2
    # WHEN 다음 회차처럼 보이는 브랜치에서 부르면
    run design 7
    # THEN blocked이다
    expect_blocked issue_branch_record_in_progress || return 1
}

# ============================================================
# 설계 스킬의 실행 여부
# ============================================================

test_start_first_iteration() {
    # GIVEN 이슈 브랜치의 기록이 빈 목록이고, 첫 이터레이션 브랜치에 커밋이 없다
    new_case start_first_iteration
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN start이고 새 항목의 회차가 1이다
    expect_ok start || return 1
    expect "next is write_draft (got: $out)" [ "$(field next)" = write_draft ] || return 1
    expect "iteration is 1 (got: $out)" [ "$(field iteration)" = 1 ] || return 1
    expect "branch is the iteration branch (got: $out)" [ "$(field branch)" = "issue/$ISSUE/1/base" ] || return 1
    expect "issue_branch is the issue branch (got: $out)" [ "$(field issue_branch)" = "$IB" ] || return 1
    expect "overview is open (got: $out)" [ "$(field overview)" = open ] || return 1
}

test_start_after_done_iteration() {
    # GIVEN 이슈 브랜치의 기록의 마지막 항목이 done이고, 둘째 이터레이션 브랜치에 커밋이 없다
    new_case start_after_done_iteration
    write_record 1:done:done
    commit_all 'First iteration merged'
    start_iteration 2
    # WHEN 부르면
    run design 7
    # THEN start이고 새 항목의 회차가 2다
    expect_ok start || return 1
    expect "iteration is 2 (got: $out)" [ "$(field iteration)" = 2 ] || return 1
}

test_resume_design() {
    # GIVEN 둘째 이터레이션 브랜치의 기록의 마지막 항목이 design이고 debate가 round_1이다
    new_case resume_design
    write_record 1:done:done
    commit_all 'First iteration merged'
    start_iteration 2
    write_record 1:done:done 2:design:round_1
    commit_all 'Second iteration draft'
    # WHEN 부르면
    run design 7
    # THEN resume이고 debate가 출력에 있다
    expect_ok resume || return 1
    expect "next is continue_debate (got: $out)" [ "$(field next)" = continue_debate ] || return 1
    expect "iteration is 2 (got: $out)" [ "$(field iteration)" = 2 ] || return 1
    expect "debate is round_1 (got: $out)" [ "$(field debate)" = round_1 ] || return 1
}

# record_only_iteration {경우의 이름} {회차} {debate} : 이터레이션 브랜치의 첫 커밋이 기록에 그 회차의 항목만 더한 저장소를 만든다.
#   이터레이션 스킬이 설계 스킬을 부르기 전에 하는 첫 커밋 (기록의 항목과 요약)과 같은 꼴이다.
#   회차가 1보다 크면 앞 회차는 이슈 브랜치의 기록에 done으로 있다.
record_only_iteration() {
    local round=$2 debate=$3 items=() i
    new_case "$1"
    for ((i = 1; i < round; i++)); do
        items+=("$i:done:done")
    done
    if [ "${#items[@]}" -gt 0 ]; then
        write_record "${items[@]}"
        commit_all 'Earlier iterations merged'
    fi
    start_iteration "$round"
    write_record ${items[@]+"${items[@]}"} "$round:design:$debate"
    commit_all "Iteration $round started with a summary"
}

test_write_draft_after_record_only_commit() {
    # GIVEN 첫 이터레이션 브랜치의 기록에 design, draft인 항목이 있고, 이터레이션 브랜치에만 있는 커밋은 기록만 바꿨다
    record_only_iteration write_draft_after_record_only_commit 1 draft
    # WHEN 부르면
    run design 7
    # THEN 초안부터 쓰라고 낸다
    expect_ok resume || return 1
    expect "next is write_draft (got: $out)" [ "$(field next)" = write_draft ] || return 1
    expect "iteration is 1 (got: $out)" [ "$(field iteration)" = 1 ] || return 1
    expect "debate is draft (got: $out)" [ "$(field debate)" = draft ] || return 1
}

test_write_draft_after_record_only_commit_second_round() {
    # GIVEN 첫 이터레이션이 이슈 브랜치의 기록에 done이고, 둘째 이터레이션 브랜치에만 있는 커밋은 기록에 둘째 항목만 더했다
    record_only_iteration write_draft_after_record_only_commit_second_round 2 draft
    # WHEN 부르면
    run design 7
    # THEN 초안부터 쓰라고 낸다
    expect_ok resume || return 1
    expect "next is write_draft (got: $out)" [ "$(field next)" = write_draft ] || return 1
    expect "iteration is 2 (got: $out)" [ "$(field iteration)" = 2 ] || return 1
}

test_write_draft_after_two_record_only_commits() {
    # GIVEN 이터레이션 브랜치에만 있는 커밋이 둘이고, 둘 다 기록만 바꿨다 (요약을 고친 커밋)
    record_only_iteration write_draft_after_two_record_only_commits 1 draft
    printf '%s\n' 'Summary edited' >> "$repo/$ISSUE_DIR/iteration.md"
    commit_all 'Summary edited'
    # WHEN 부르면
    run design 7
    # THEN 초안부터 쓰라고 낸다
    expect_ok resume || return 1
    expect "next is write_draft (got: $out)" [ "$(field next)" = write_draft ] || return 1
}

# draft_committed_case {경우의 이름} {바꿀 파일 (이슈 디렉토리 안의 경로)} : 기록만 바꾼 커밋 뒤에 설계 문서 하나를 바꾼 커밋이 더 있다.
draft_committed_case() {
    # GIVEN 기록만 바꾼 첫 커밋 뒤에 설계 문서 하나를 바꾼 커밋이 더 있다
    record_only_iteration "$1" 1 draft
    write_doc "$ISSUE_DIR/$2" written
    commit_all 'Draft committed'
    # WHEN 부르면
    run design 7
    # THEN 커밋된 초안에서 토론을 이으라고 낸다
    expect_ok resume || return 1
    expect "next is continue_debate (got: $out)" [ "$(field next)" = continue_debate ] || return 1
    expect "debate is draft (got: $out)" [ "$(field debate)" = draft ] || return 1
}

test_continue_debate_after_prd_committed() { draft_committed_case continue_debate_after_prd_committed PRD.md; }
test_continue_debate_after_decision_committed() {
    draft_committed_case continue_debate_after_decision_committed decision/1-some_decision.md
}
test_continue_debate_after_plan_committed() { draft_committed_case continue_debate_after_plan_committed plan/README.md; }

test_continue_debate_when_file_outside_issue_changed() {
    # GIVEN 이터레이션 브랜치에만 있는 커밋이 기록과 함께 이슈 디렉토리 밖의 파일도 바꿨다
    new_case continue_debate_when_file_outside_issue_changed
    start_iteration 1
    write_record 1:design:draft
    write_file notes.txt $'note\n'
    commit_all 'Record and another file'
    # WHEN 부르면
    run design 7
    # THEN 지금처럼 토론을 이으라고 낸다
    expect_ok resume || return 1
    expect "next is continue_debate (got: $out)" [ "$(field next)" = continue_debate ] || return 1
}

test_continue_debate_round_1_after_record_only_commit() {
    # GIVEN 이터레이션 브랜치에만 있는 커밋은 기록만 바꿨고, 그 회차의 debate가 round_1이다
    record_only_iteration continue_debate_round_1_after_record_only_commit 1 round_1
    # WHEN 부르면
    run design 7
    # THEN 지금처럼 토론을 이으라고 낸다
    expect_ok resume || return 1
    expect "next is continue_debate (got: $out)" [ "$(field next)" = continue_debate ] || return 1
    expect "debate is round_1 (got: $out)" [ "$(field debate)" = round_1 ] || return 1
}

test_start_without_item_keeps_output() {
    # GIVEN 첫 이터레이션 브랜치에 커밋이 없고 기록에 그 회차의 항목이 없다
    new_case start_without_item_keeps_output
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN 출력이 설명서에 적은 첫 이터레이션의 출력과 같다 (start, write_draft, debate 없음)
    expect_ok start || return 1
    expect "output equals the documented first-iteration output (got: $out)" \
        jq_true '. == {"verdict":"start","next":"write_draft","issue":"7-sample_issue","changed_files":[],"branch":"issue/7-sample_issue/1/base","overview":"open","issue_branch":"issue/7-sample_issue/base","iteration":1,"parcels":[],"draft_files":[],"other_issue_files":[],"notices":[]}' || return 1
}

test_iterate_calls_design_after_record_only_commit() {
    # GIVEN 이터레이션 브랜치에만 있는 커밋은 기록만 바꿨다
    record_only_iteration iterate_calls_design_after_record_only_commit 1 draft
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 지금처럼 설계 스킬을 부르라고 낸다
    expect_ok resume || return 1
    expect "next is call_design (got: $out)" [ "$(field next)" = call_design ] || return 1
}

test_execution_blocks_design() {
    # GIVEN 이터레이션 브랜치의 기록의 마지막 항목이 execution이다
    new_case execution_blocks_design
    start_iteration 1
    write_record 1:execution:done
    commit_all 'Design finished'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked design_finished || return 1
}

test_done_blocks_design() {
    # GIVEN 이터레이션 브랜치의 기록의 마지막 항목이 done이다 (머지하기 전)
    new_case done_blocks_design
    start_iteration 1
    write_record 1:done:done
    commit_all 'Iteration finished'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked iteration_finished || return 1
}

test_issue_branch_blocks_design() {
    # GIVEN 이슈 브랜치 (기록의 마지막 항목이 done)
    new_case issue_branch_blocks_design
    write_record 1:done:done
    commit_all 'First iteration merged'
    # WHEN 이슈 브랜치에서 부르면
    run design 7
    # THEN blocked이다
    expect_blocked not_iteration_branch || return 1
}

test_other_branch_blocks_design() {
    # GIVEN 이터레이션 브랜치의 이름이 아닌 브랜치에 design인 항목이 있다
    new_case other_branch_blocks_design
    g switch -q -c feature/work
    write_record 1:design:draft
    commit_all 'Hand-written item'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked not_iteration_branch || return 1
}

test_skipped_round_blocks_design() {
    # GIVEN 다음 회차가 2인데 셋째 이터레이션 브랜치에 있다
    new_case skipped_round_blocks_design
    write_record 1:done:done
    commit_all 'First iteration merged'
    start_iteration 3
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked not_next_iteration || return 1
}

test_merged_iteration_branch_blocks_design() {
    # GIVEN 이슈 브랜치의 기록에 done으로 있는 회차의 이터레이션 브랜치에 있다
    new_case merged_iteration_branch_blocks_design
    start_iteration 1
    g switch -q "$IB"
    write_record 1:done:done
    commit_all 'First iteration merged'
    g switch -q "issue/$ISSUE/1/base"
    # WHEN 남은 그 브랜치에서 부르면
    run design 7
    # THEN blocked이다
    expect_blocked iteration_branch_merged || return 1
}

test_detached_head_blocks_design() {
    # GIVEN 어느 브랜치에도 있지 않다
    new_case detached_head_blocks_design
    g switch -q --detach
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked no_branch || return 1
}

test_record_mismatch() {
    # GIVEN 이슈 브랜치의 기록에는 항목이 하나 있는데, 둘째 이터레이션 브랜치의 기록은 빈 목록이다
    new_case record_mismatch
    write_record 1:done:done
    commit_all 'First iteration merged'
    start_iteration 2
    write_record
    commit_all 'Record replaced'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked iteration_record_mismatch || return 1
}

test_record_mismatch_two_items() {
    # GIVEN 이터레이션 브랜치의 기록이 이슈 브랜치의 기록에 항목 둘을 더했다
    new_case record_mismatch_two_items
    start_iteration 1
    write_record 1:done:done 2:design:draft
    commit_all 'Two items'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked iteration_record_mismatch || return 1
}

test_record_mismatch_changed_old_item() {
    # GIVEN 셋째 이터레이션 브랜치에서 앞 이터레이션의 항목을 지우고 둘째 회차의 항목을 design으로 다시 적었다
    new_case record_mismatch_changed_old_item
    write_record 1:done:done 2:done:done
    commit_all 'Two iterations merged'
    start_iteration 3
    write_record 1:done:done 2:design:draft
    commit_all 'Changed an old item'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked iteration_record_mismatch || return 1
}

test_commits_without_record() {
    # GIVEN 다음 회차의 이터레이션 브랜치에만 커밋이 있는데 기록에 그 회차의 항목이 없다
    new_case commits_without_record
    start_iteration 1
    write_doc "$ISSUE_DIR/PRD.md" written
    commit_all 'A commit without the record'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked iteration_commits_without_record || return 1
}

test_notice_iteration_branch_left() {
    # GIVEN 첫 이터레이션은 기록에 done이고 그 브랜치가 남았으며, 둘째 이터레이션 브랜치에 있다
    new_case notice_iteration_branch_left
    start_iteration 1
    g switch -q "$IB"
    write_record 1:done:done
    commit_all 'First iteration merged'
    start_iteration 2
    # WHEN 부르면
    run design 7
    # THEN start이고 남은 브랜치를 notices에 낸다
    expect_ok start || return 1
    expect "notices has iteration_branch_left (got: $out)" \
        jq_true '[.notices[] | select(.code == "iteration_branch_left" and .branch == "issue/'$ISSUE'/1/base")] | length == 1' || return 1
}

# ============================================================
# parcel
# ============================================================

test_unfinished_parcels() {
    # GIVEN 둘째 이터레이션의 설계를 잇는 중이고, parcel이 다섯이다.
    #   1-done_one : 이터레이션 브랜치에서 done. 첫째 이터레이션의 브랜치가 남아 있다.
    #   2-todo_one : 이터레이션 브랜치에서 todo. 브랜치가 없다.
    #   3-doing_one : 이터레이션 브랜치에서 todo. 같은 회차의 브랜치에서 doing.
    #   4-stopped_one : 이터레이션 브랜치에서 todo. 첫째 이터레이션의 브랜치에서 stopped.
    #   5-discarded_one : 이터레이션 브랜치에서 discarded.
    new_case unfinished_parcels
    local plan=$ISSUE_DIR/plan
    write_doc "$plan/README.md" written
    write_doc "$plan/1-done_one.md" todo
    write_doc "$plan/4-stopped_one.md" todo
    commit_all 'Plan'
    start_iteration 1
    g switch -q -c "issue/$ISSUE/1/1-done_one"
    write_doc "$plan/1-done_one.md" doing
    commit_all 'Parcel 1 doing'
    g switch -q "issue/$ISSUE/1/base"
    g switch -q -c "issue/$ISSUE/1/4-stopped_one"
    write_doc "$plan/4-stopped_one.md" stopped
    commit_all 'Parcel 4 stopped'
    g switch -q "$IB"
    write_doc "$plan/1-done_one.md" done
    write_record 1:done:done
    commit_all 'First iteration merged'
    g branch -q -D "issue/$ISSUE/1/base"
    start_iteration 2
    write_doc "$plan/2-todo_one.md" todo
    write_doc "$plan/3-doing_one.md" todo
    write_doc "$plan/5-discarded_one.md" discarded
    write_record 1:done:done 2:design:round_2
    commit_all 'Second iteration draft'
    g switch -q -c "issue/$ISSUE/2/3-doing_one"
    write_doc "$plan/3-doing_one.md" doing
    commit_all 'Parcel 3 doing'
    g switch -q "issue/$ISSUE/2/base"
    # WHEN 부르면
    run design 7
    # THEN resume이고 끝나지 않은 parcel과 상태가 출력에 있다
    expect_ok resume || return 1
    local expected
    expected='[{"file":"'$plan'/2-todo_one.md","status":"todo"},{"file":"'$plan'/3-doing_one.md","status":"doing","branch":"issue/'$ISSUE'/2/3-doing_one"},{"file":"'$plan'/4-stopped_one.md","status":"stopped","branch":"issue/'$ISSUE'/1/4-stopped_one"}]'
    expect "parcels are the unfinished ones (got: $(field parcels))" [ "$(field parcels)" = "$expected" ] || return 1
    # THEN 끝난 parcel의 남은 브랜치를 notices에 낸다
    expect "notices has parcel_branch_left for 1-done_one (got: $out)" \
        jq_true '[.notices[] | select(.code == "parcel_branch_left" and .branch == "issue/'$ISSUE'/1/1-done_one")] | length == 1' || return 1
}

test_parcel_doing_on_iteration_branch() {
    # GIVEN 이터레이션 브랜치에 doing인 parcel이 커밋되었다
    new_case parcel_doing_on_iteration_branch
    start_iteration 1
    write_doc "$ISSUE_DIR/plan/1-some_parcel.md" doing
    write_record 1:design:draft
    commit_all 'Draft with a doing parcel'
    # WHEN 부르면
    run design 7
    # THEN blocked이다
    expect_blocked parcel_status_on_iteration_branch || return 1
    expect "file is the parcel (got: $out)" [ "$(field file)" = "$ISSUE_DIR/plan/1-some_parcel.md" ] || return 1
}

test_parcel_status_invalid() {
    # GIVEN 이터레이션 브랜치의 parcel의 status가 규칙에 없는 값이다
    new_case parcel_status_invalid
    start_iteration 1
    write_doc "$ISSUE_DIR/plan/1-some_parcel.md" 'MARK_parcel'
    write_record 1:design:draft
    commit_all 'Draft with a bad parcel'
    # WHEN 부르면
    run design 7
    # THEN blocked이고 그 값은 출력에 없다
    expect_blocked status_invalid || return 1
    expect "stdout lacks the value (got: $out)" lacks "$out" MARK || return 1
}

test_plan_index_missing() {
    # GIVEN 실행 계획의 색인이 없는 이슈
    new_case plan_index_missing
    g rm -q -- "$ISSUE_DIR/plan/README.md"
    commit_all 'Remove the plan index'
    start_iteration 1
    # WHEN 부르면
    run design 7
    # THEN blocked이고 그 파일이 출력에 있다
    expect_blocked document_missing || return 1
    expect "file is the plan index (got: $out)" [ "$(field file)" = "$ISSUE_DIR/plan/README.md" ] || return 1
}

# ============================================================
# 커밋하지 않은 변경
# ============================================================

test_uncommitted_design_files() {
    # GIVEN 설계 문서에 커밋하지 않은 변경 (고친 파일, 추적하지 않는 디렉토리의 파일)과, 설계 문서가 아닌 변경이 있다
    new_case uncommitted_design_files
    start_iteration 1
    write_doc "$ISSUE_DIR/plan/README.md" written
    write_doc "$ISSUE_DIR/decision/1-new.md" followed
    write_doc "$ISSUE_DIR/decision/new_dir/1-deep.md" followed
    write_doc "$ISSUE_DIR/PRD.md" written
    write_file "$ISSUE_DIR/notes.txt" $'note\n'
    write_file other.txt $'other\n'
    # WHEN 부르면
    run design 7
    # THEN start이고 설계 문서의 변경과 그 밖의 변경이 나뉘어 출력에 있다
    expect_ok start || return 1
    expect "draft_files (got: $(field draft_files))" \
        [ "$(field draft_files)" = '["'$ISSUE_DIR'/PRD.md","'$ISSUE_DIR'/decision/1-new.md","'$ISSUE_DIR'/plan/README.md"]' ] || return 1
    expect "other_issue_files (got: $(field other_issue_files))" \
        [ "$(field other_issue_files)" = '["'$ISSUE_DIR'/decision/new_dir/1-deep.md","'$ISSUE_DIR'/notes.txt"]' ] || return 1
    expect "changed_files has other.txt (got: $out)" jq_true '.changed_files | index("other.txt") != null' || return 1
}

# ============================================================
# 이름과 저장소를 바꾸지 않는 것
# ============================================================

test_unsafe_names() {
    # GIVEN 이름에 줄바꿈이나 따옴표가 든 파일, 디렉토리, 브랜치
    new_case unsafe_names
    start_iteration 1
    g branch "issue/$ISSUE/1/2-x\"MARK_branch"
    g branch "issue/$ISSUE/1/MARK'quote/base"
    write_file "$ISSUE_DIR/plan/MARK"$'\n'"line.md" $'x\n'
    write_file "$ISSUE_DIR/MARK\"quote.md" $'x\n'
    mkdir -p -- "$repo/doc/issue/9-MARK\"dir"
    # WHEN 부르면
    run design 7
    # THEN 출력이 JSON 객체 하나이고, 그 이름의 글이 없고, 그런 이름이 있었다는 것과 수를 notices에 낸다
    expect_ok start || return 1
    expect "stdout lacks the names (got: $out)" lacks "$out" MARK || return 1
    expect "notices has unsafe_names_skipped (got: $out)" \
        jq_true '[.notices[] | select(.code == "unsafe_names_skipped" and .count >= 3)] | length == 1' || return 1
}

test_unsafe_current_branch() {
    # GIVEN 지금 브랜치의 이름에 따옴표가 들었다
    new_case unsafe_current_branch
    g switch -q -c "issue/$ISSUE/1/base\"MARK"
    # WHEN 부르면
    run design 7
    # THEN blocked이고 그 이름은 출력에 없다
    expect_blocked branch_name_unsafe || return 1
    expect "stdout lacks the name (got: $out)" lacks "$out" MARK || return 1
}

test_repository_unchanged() {
    # GIVEN 설계 문서에 커밋하지 않은 변경과 남은 parcel 브랜치가 있는 저장소
    new_case repository_unchanged
    write_doc "$ISSUE_DIR/plan/1-some_parcel.md" todo
    write_doc "$ISSUE_DIR/plan/README.md" written
    write_record 1:done:done
    commit_all 'Plan'
    g branch "issue/$ISSUE/1/1-some_parcel"
    start_iteration 2
    write_doc "$ISSUE_DIR/PRD.md" written
    write_doc "$ISSUE_DIR/decision/1-new.md" followed
    local before
    before=$(repo_snapshot)
    # WHEN 부르면
    run design 7
    # THEN 실행하기 전과 git status, 브랜치의 목록, 인덱스 파일이 같다
    expect_ok start || return 1
    expect "repository is unchanged" [ "$(repo_snapshot)" = "$before" ] || return 1
}

test_large_front_matter() {
    # GIVEN 프런트매터가 크기의 상한을 넘는 기록
    new_case large_front_matter
    start_iteration 1
    local text=$'---\niterations: []\n' i
    for ((i = 0; i < 2000; i++)); do
        text+="# padding line number $i"$'\n'
    done
    text+=$'---\n'
    write_file "$ISSUE_DIR/iteration.md" "$text"
    commit_all 'Large record'
    # WHEN 부르면
    run design 7
    # THEN 읽을 수 없는 것으로 blocked이다
    expect_blocked front_matter_unreadable || return 1
}

test_alias_in_front_matter() {
    # GIVEN 프런트매터에 YAML의 앵커와 별칭이 있는 기록
    new_case alias_in_front_matter
    start_iteration 1
    write_file "$ISSUE_DIR/iteration.md" $'---\nbase: &a []\niterations: *a\n---\n'
    commit_all 'Record with an alias'
    # WHEN 부르면
    run design 7
    # THEN 읽을 수 없는 것으로 blocked이다
    expect_blocked front_matter_unreadable || return 1
}

test_record_as_symlink_in_commit() {
    # GIVEN 이터레이션의 기록이 커밋에서 심볼릭 링크이고, 작업 트리에서는 지웠다
    new_case record_as_symlink_in_commit
    start_iteration 1
    rm -f -- "$repo/$ISSUE_DIR/iteration.md"
    ln -s -- ../../../.claude/rules/h2/readme.md "$repo/$ISSUE_DIR/iteration.md"
    commit_all 'Record as a symbolic link'
    rm -f -- "$repo/$ISSUE_DIR/iteration.md"
    # WHEN 부르면
    run design 7
    # THEN 링크를 따라 읽지 않고 blocked이다
    expect_blocked front_matter_unreadable || return 1
}

# ============================================================
# 임시 파일과 출력의 상한
# ============================================================

test_unwritable_tmpdir() {
    # GIVEN parcel과 parcel 브랜치가 있어 프런트매터를 여럿 읽는 저장소와, 쓸 수 없는 임시 디렉토리
    new_case unwritable_tmpdir
    write_doc "$ISSUE_DIR/plan/README.md" written
    write_doc "$ISSUE_DIR/plan/1-some_parcel.md" todo
    write_record 1:done:done
    commit_all 'Plan'
    start_iteration 2
    write_record 1:done:done 2:design:round_1
    commit_all 'Second iteration draft'
    g branch "issue/$ISSUE/1/1-some_parcel"
    mkdir -p -- "$case_dir/readonly_tmp"
    chmod 500 "$case_dir/readonly_tmp"
    run design 7
    local expected=$out
    # WHEN 쓸 수 없는 임시 디렉토리를 TMPDIR로 주어 부르면
    run_tmpdir=$case_dir/readonly_tmp
    run design 7
    chmod 700 "$case_dir/readonly_tmp"
    # THEN 판정과 출력이 TMPDIR을 주지 않았을 때와 같다
    expect_ok resume || return 1
    expect "stdout is the same as with a writable TMPDIR (got: $out, expected: $expected)" [ "$out" = "$expected" ] || return 1
}

test_long_names() {
    # GIVEN 상한을 넘는 이름 : 브랜치 (200바이트 초과), 파일의 경로 (512바이트 초과), 이슈 디렉토리 (200바이트 초과)
    new_case long_names
    start_iteration 1
    local long_piece i
    long_piece=MARK
    for ((i = 0; i < 20; i++)); do
        long_piece+=abcdefghij
    done
    g branch "issue/$ISSUE/1/$long_piece/$long_piece"
    mkdir -p -- "$repo/$ISSUE_DIR/$long_piece/$long_piece"
    printf 'x\n' > "$repo/$ISSUE_DIR/$long_piece/$long_piece/$long_piece.txt"
    mkdir -p -- "$repo/doc/issue/9-$long_piece"
    # WHEN 부르면
    run design 7
    # THEN 그 이름은 출력에 없고, 그 수를 long_names_skipped로 낸다
    expect_ok start || return 1
    expect "stdout lacks the long names (got: $out)" lacks "$out" MARK || return 1
    expect "notices has long_names_skipped with count 3 (got: $out)" \
        jq_true '[.notices[] | select(.code == "long_names_skipped" and .count == 3)] | length == 1' || return 1
}

test_long_current_branch() {
    # GIVEN 지금 브랜치의 이름이 200바이트를 넘는다
    new_case long_current_branch
    local long_piece=MARK i
    for ((i = 0; i < 20; i++)); do
        long_piece+=abcdefghij
    done
    g switch -q -c "issue/$ISSUE/x/$long_piece/1/base"
    # WHEN 부르면
    run design 7
    # THEN blocked이고 그 이름은 출력에 없다
    expect_blocked branch_name_unsafe || return 1
    expect "stdout lacks the name (got: $out)" lacks "$out" MARK || return 1
}

test_list_truncated() {
    # GIVEN 이슈 디렉토리 아래에 커밋하지 않은 파일이 105개
    new_case list_truncated
    start_iteration 1
    local i
    mkdir -p -- "$repo/$ISSUE_DIR/notes"
    for ((i = 0; i < 105; i++)); do
        printf 'x\n' > "$repo/$ISSUE_DIR/notes/note_$i.txt"
    done
    # WHEN 부르면
    run design 7
    # THEN 목록은 100개까지만 내고, 남은 5개를 list_truncated로 낸다
    expect_ok start || return 1
    expect "changed_files has 100 items (got: $out)" jq_true '.changed_files | length == 100' || return 1
    expect "other_issue_files has 100 items (got: $out)" jq_true '.other_issue_files | length == 100' || return 1
    expect "notices has list_truncated for changed_files (got: $out)" \
        jq_true '[.notices[] | select(.code == "list_truncated" and .field == "changed_files" and .count == 5)] | length == 1' || return 1
    expect "notices has list_truncated for other_issue_files (got: $out)" \
        jq_true '[.notices[] | select(.code == "list_truncated" and .field == "other_issue_files" and .count == 5)] | length == 1' || return 1
}

test_parcels_truncated() {
    # GIVEN 끝나지 않은 parcel이 103개
    new_case parcels_truncated
    start_iteration 1
    local i
    for ((i = 1; i <= 103; i++)); do
        write_doc "$ISSUE_DIR/plan/$i-parcel.md" todo
    done
    write_record 1:design:draft
    commit_all 'Many parcels'
    # WHEN 부르면
    run design 7
    # THEN parcels는 번호의 차례로 100개까지만 내고, 남은 3개를 list_truncated로 낸다
    expect_ok resume || return 1
    expect "parcels has 100 items ending at 100-parcel.md (got: $out)" \
        jq_true '(.parcels | length == 100) and (.parcels[99].file | endswith("/100-parcel.md"))' || return 1
    expect "notices has list_truncated for parcels (got: $out)" \
        jq_true '[.notices[] | select(.code == "list_truncated" and .field == "parcels" and .count == 3)] | length == 1' || return 1
}

test_notices_truncated() {
    # GIVEN 끝난 parcel 하나의 브랜치가 회차마다 102개 남아 있다
    new_case notices_truncated
    write_doc "$ISSUE_DIR/plan/README.md" written
    write_doc "$ISSUE_DIR/plan/1-done_one.md" done
    write_record 1:done:done
    commit_all 'Plan'
    local i
    for ((i = 1; i <= 102; i++)); do
        g branch "issue/$ISSUE/$i/1-done_one"
    done
    start_iteration 2
    # WHEN 부르면
    run design 7
    # THEN notices는 100개까지만 내고, 끝에 남은 2개를 list_truncated로 낸다
    expect_ok start || return 1
    expect "notices has 101 items and the last is list_truncated for notices with count 2 (got: $out)" \
        jq_true '(.notices | length == 101) and (.notices[100] == {"code": "list_truncated", "field": "notices", "count": 2})' || return 1
}

# ============================================================
# 실행 스킬
# ============================================================
# 실행 스킬의 경우는 이터레이션 브랜치 issue/7-sample_issue/{회차}/base에서 부르는 것이 기본이다.

readonly PLAN=$ISSUE_DIR/plan

# plan_written : 실행 계획의 색인을 written으로 쓴다.
plan_written() {
    write_doc "$PLAN/README.md" written
}

# parcel_branch {회차} {parcel 파일의 이름} {status의 값} : 지금 브랜치에서 그 parcel의 브랜치를 만들어 값을 커밋하고 돌아온다.
#   parcel 문서의 waits는 지금 브랜치의 것을 그대로 둔다 (값만 바꾼다).
parcel_branch() {
    local back stem=${2%.md}
    back=$(g symbolic-ref --short HEAD)
    g switch -q -c "issue/$ISSUE/$1/$stem"
    sed -i.bak -e "s/^status: .*/status: $3/" "$repo/$PLAN/$2" && rm -f -- "$repo/$PLAN/$2.bak"
    commit_all "Parcel $stem $3"
    g switch -q "$back"
}

test_execute_run_order() {
    # GIVEN 실행하는 중인 첫 이터레이션. 1은 끝났고, 2는 3을 기다리고, 3은 기다리는 것이 없고, 4는 끝난 1을 기다린다
    new_case execute_run_order
    plan_written
    write_parcel 1-first.md done
    write_parcel 2-second.md todo 3
    write_parcel 3-third.md todo
    write_parcel 4-fourth.md todo 1
    start_execution 1
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN start이고 실행할 parcel이 waits로 가린 차례대로 있고, 2는 기다리는 중이다
    expect_ok start || return 1
    expect "next is run_parcel (got: $out)" [ "$(field next)" = run_parcel ] || return 1
    expect "runnable is 3, 4 (got: $out)" [ "$(files_of runnable)" = '3-third.md 4-fourth.md' ] || return 1
    expect "waiting is 2 (got: $out)" [ "$(files_of waiting)" = '2-second.md' ] || return 1
    expect "waiting 2 waits for 3 (got: $out)" jq_true '.waiting[0].waits == [3]' || return 1
    expect "call_branch is the iteration branch (got: $out)" [ "$(field call_branch)" = "issue/$ISSUE/1/base" ] || return 1
    expect "on_parcel_branch is false (got: $out)" jq_true '.on_parcel_branch == false' || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 실행 스킬을 부르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is call_execute (got: $out)" [ "$(field next)" = call_execute ] || return 1
    expect "iteration_branch (got: $out)" [ "$(field iteration_branch)" = "issue/$ISSUE/1/base" ] || return 1
    expect "design_done is true (got: $out)" [ "$(field design_done)" = true ] || return 1
}

test_execute_resume_doing() {
    # GIVEN 2의 parcel 브랜치에서 값이 doing이다
    new_case execute_resume_doing
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo
    start_execution 1
    parcel_branch 1 2-second.md doing
    # WHEN 이터레이션 브랜치에서 부르면
    run execute 7
    # THEN resume이고 그 parcel이 끊긴 parcel로 맨 앞에 있다
    expect_ok resume || return 1
    expect "next is resume_parcel (got: $out)" [ "$(field next)" = resume_parcel ] || return 1
    expect "runnable is 2, 1 (got: $out)" [ "$(files_of runnable)" = '2-second.md 1-first.md' ] || return 1
    expect "interrupted is 2 on its branch with doing (got: $out)" \
        jq_true '.interrupted == [{"file": "'$PLAN'/2-second.md", "status": "doing", "branch": "issue/'$ISSUE'/1/2-second"}]' || return 1
}

test_execute_interrupted_todo_and_done() {
    # GIVEN 1은 브랜치가 없고, 2의 브랜치는 todo (첫 커밋 전), 3의 브랜치는 done (머지 전)이다
    new_case execute_interrupted_todo_and_done
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo
    write_parcel 3-third.md todo
    start_execution 1
    g branch "issue/$ISSUE/1/2-second"
    parcel_branch 1 3-third.md done
    # WHEN 부르면
    run execute 7
    # THEN 2와 3이 끊긴 parcel로 번호가 작은 1보다 먼저 나온다
    expect_ok resume || return 1
    expect "runnable is 2, 3, 1 (got: $out)" [ "$(files_of runnable)" = '2-second.md 3-third.md 1-first.md' ] || return 1
    expect "interrupted statuses are todo, done (got: $out)" jq_true '[.interrupted[].status] == ["todo", "done"]' || return 1
}

test_execute_on_parcel_branch() {
    # GIVEN 끊긴 parcel의 브랜치에 있다
    new_case execute_on_parcel_branch
    plan_written
    write_parcel 1-first.md todo
    start_execution 1
    parcel_branch 1 1-first.md doing
    g switch -q "issue/$ISSUE/1/1-first"
    # WHEN 부르면
    run execute 7
    # THEN 부른 때의 브랜치는 그것을 가른 이터레이션 브랜치이고, 지금 브랜치가 parcel 브랜치라는 것이 출력에 있다
    expect_ok resume || return 1
    expect "call_branch is the iteration branch (got: $out)" [ "$(field call_branch)" = "issue/$ISSUE/1/base" ] || return 1
    expect "on_parcel_branch is true (got: $out)" [ "$(field on_parcel_branch)" = true ] || return 1
    expect "current_parcel is 1 (got: $out)" [ "$(field current_parcel)" = "$PLAN/1-first.md" ] || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 옮기지 않고 그 이터레이션 브랜치로 실행 스킬을 부르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is call_execute (got: $out)" [ "$(field next)" = call_execute ] || return 1
    expect "iteration_branch (got: $out)" [ "$(field iteration_branch)" = "issue/$ISSUE/1/base" ] || return 1
}

test_execute_parcel_branch_parent_missing() {
    # GIVEN 이름이 parcel 브랜치인데 그것을 가른 브랜치가 없다
    new_case execute_parcel_branch_parent_missing
    plan_written
    write_parcel 1-first.md todo
    commit_all 'Plan'
    g switch -q -c "work/1-first"
    # WHEN 부르면
    run execute 7
    # THEN blocked이다
    expect_blocked parcel_branch_parent_missing || return 1
}

test_execute_stopped() {
    # GIVEN 2의 parcel 브랜치에서 값이 stopped이다
    new_case execute_stopped
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo
    start_execution 1
    parcel_branch 1 2-second.md stopped
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN blocked이고 멈춘 parcel이 출력에 있다
    expect_blocked parcel_stopped || return 1
    expect "stopped is 2 of this iteration (got: $out)" \
        jq_true '.stopped == [{"file": "'$PLAN'/2-second.md", "branch": "issue/'$ISSUE'/1/2-second", "previous": false}]' || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 멈춘 parcel을 가르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is classify_stopped (got: $out)" [ "$(field next)" = classify_stopped ] || return 1
}

test_execute_stopped_in_previous_iteration() {
    # GIVEN 1은 첫 이터레이션의 브랜치에서 stopped, 2는 첫 이터레이션의 브랜치에서 doing이고, 둘째 이터레이션을 실행하는 중이다
    new_case execute_stopped_in_previous_iteration
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo
    commit_all 'Plan'
    start_iteration 1
    write_record 1:execution:done
    commit_all 'Iteration 1 designed'
    parcel_branch 1 1-first.md stopped
    parcel_branch 1 2-second.md doing
    g switch -q "$IB"
    write_record 1:done:done
    commit_all 'Iteration 1 finished'
    g branch -q -D "issue/$ISSUE/1/base"
    start_execution 2 1:done:done
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN 1은 앞 이터레이션에서 멈춘 parcel이고, 2의 doing은 읽지 않는다
    expect_blocked parcel_stopped || return 1
    expect "stopped is 1 of the previous iteration (got: $out)" \
        jq_true '.stopped == [{"file": "'$PLAN'/1-first.md", "branch": "issue/'$ISSUE'/1/1-first", "previous": true}]' || return 1
    expect "interrupted is empty (got: $out)" jq_true '.interrupted == []' || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked earlier_parcel_stopped || return 1
}

test_discarded_parcel_with_stopped_branch() {
    # GIVEN 1은 이터레이션 브랜치에서 discarded인데 그 브랜치가 stopped로 남았고, 2는 끝났다
    new_case discarded_parcel_with_stopped_branch
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo
    start_execution 1
    parcel_branch 1 1-first.md stopped
    write_doc "$PLAN/1-first.md" discarded
    write_doc "$PLAN/2-second.md" done
    commit_all 'Parcel 1 discarded, parcel 2 done'
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 멈춘 parcel로 읽지 않고 이터레이션을 마무리하는 것을 가리키며, 남은 브랜치를 알린다
    expect_ok resume || return 1
    expect "next is finish_iteration (got: $out)" [ "$(field next)" = finish_iteration ] || return 1
    expect "notices has parcel_branch_left (got: $out)" has_notice parcel_branch_left 1-first.md || return 1
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN 멈춘 parcel이 없고 더 실행할 것이 없다
    expect_blocked no_parcel_to_run || return 1
    expect "stopped is empty (got: $out)" jq_true '.stopped == []' || return 1
}

test_execute_waiting_smaller_number() {
    # GIVEN 1은 2를 기다리고, 2는 기다리는 것이 없다
    new_case execute_waiting_smaller_number
    plan_written
    write_parcel 1-first.md todo 2
    write_parcel 2-second.md todo
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN 번호가 작아도 1은 실행할 parcel에 없고 기다리는 중이다
    expect_ok start || return 1
    expect "runnable is 2 (got: $out)" [ "$(files_of runnable)" = '2-second.md' ] || return 1
    expect "waiting is 1 (got: $out)" [ "$(files_of waiting)" = '1-first.md' ] || return 1
}

test_execute_waits_done_only_on_parcel_branch() {
    # GIVEN 1의 done이 parcel 브랜치에만 있고 머지되지 않았으며, 2는 1을 기다린다
    new_case execute_waits_done_only_on_parcel_branch
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo 1
    start_execution 1
    parcel_branch 1 1-first.md done
    # WHEN 부르면
    run execute 7
    # THEN 2는 기다리는 중이고, 1은 끊긴 parcel이다
    expect_ok resume || return 1
    expect "runnable is 1 (got: $out)" [ "$(files_of runnable)" = '1-first.md' ] || return 1
    expect "interrupted is 1 with done (got: $out)" jq_true '[.interrupted[] | .status] == ["done"]' || return 1
    expect "waiting is 2 (got: $out)" [ "$(files_of waiting)" = '2-second.md' ] || return 1
}

test_waits_to_discarded_only() {
    # GIVEN 1은 폐기했고, 2는 1을, 3은 2를 기다린다. 남은 todo는 둘뿐이다
    new_case waits_to_discarded_only
    plan_written
    write_doc "$PLAN/1-first.md" discarded
    write_parcel 2-second.md todo 1
    write_parcel 3-third.md todo 2
    start_execution 1
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN 둘은 실행할 parcel에도 기다리는 중인 parcel에도 없고 notices에 있으며, 더 실행할 것이 없다
    expect_blocked no_parcel_to_run || return 1
    expect "runnable is empty (got: $out)" [ -z "$(files_of runnable)" ] || return 1
    expect "waiting is empty (got: $out)" [ -z "$(files_of waiting)" ] || return 1
    expect "notices has 2 (got: $out)" has_notice parcel_waits_discarded 2-second.md || return 1
    expect "notices has 3 (got: $out)" has_notice parcel_waits_discarded 3-third.md || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN blocked이고, 이터레이션을 마무리하는 것을 가리키지 않는다
    expect_blocked only_unrunnable_parcels || return 1
    expect "next is absent (got: $out)" [ -z "$(field next)" ] || return 1
}

test_waits_to_discarded_with_other() {
    # GIVEN 1은 폐기했고, 2는 1을 기다리고, 3은 기다리는 것이 없다
    new_case waits_to_discarded_with_other
    plan_written
    write_doc "$PLAN/1-first.md" discarded
    write_parcel 2-second.md todo 1
    write_parcel 3-third.md todo
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN 3만 실행할 parcel이고 2는 notices에 있다
    expect_ok start || return 1
    expect "runnable is 3 (got: $out)" [ "$(files_of runnable)" = '3-third.md' ] || return 1
    expect "notices has 2 (got: $out)" has_notice parcel_waits_discarded 2-second.md || return 1
}

# waits_invalid_case {이름} {2의 프런트매터} {reason} : 끝나지 않은 parcel 2의 waits가 검사를 통과하지 못한다.
#   parcel은 1 (끝남), 2, 3 (기다리는 것이 없다)이다. 값에 든 표지 (MARK)가 출력에 없는지도 본다.
waits_invalid_case() {
    # GIVEN 실행하는 중인 이터레이션에서 2의 waits가 틀렸다
    new_case "waits_invalid_$1"
    plan_written
    write_parcel 1-first.md done
    write_parcel_front 2-second.md "$2"
    write_parcel 3-third.md todo
    start_execution 1
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN blocked이고 그 파일이 출력에 있고 그 값은 없다
    expect_blocked "$3" || return 1
    expect "file is parcel 2 (got: $out)" [ "$(field file)" = "$PLAN/2-second.md" ] || return 1
    expect "stdout lacks the value (got: $out)" lacks "$out" MARK || return 1
    expect "runnable is absent (got: $out)" [ -z "$(field runnable)" ] || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 마지막 항목이 execution이므로 blocked이다
    expect_blocked "$3" || return 1
}

test_waits_invalid_missing() { waits_invalid_case missing $'status: todo' parcel_waits_invalid; }
test_waits_invalid_not_a_list() { waits_invalid_case not_a_list $'status: todo\nwaits: 3' parcel_waits_invalid; }
test_waits_invalid_object() { waits_invalid_case object $'status: todo\nwaits: {MARK_key: 1}' parcel_waits_invalid; }
test_waits_invalid_string_number() { waits_invalid_case string_number $'status: todo\nwaits: ["1"]' parcel_waits_invalid; }
test_waits_invalid_string_word() { waits_invalid_case string_word $'status: todo\nwaits: [MARK_word]' parcel_waits_invalid; }
test_waits_invalid_float() { waits_invalid_case float $'status: todo\nwaits: [1.0]' parcel_waits_invalid; }
test_waits_invalid_zero() { waits_invalid_case zero $'status: todo\nwaits: [0]' parcel_waits_invalid; }
test_waits_invalid_negative() { waits_invalid_case negative $'status: todo\nwaits: [-1]' parcel_waits_invalid; }
test_waits_invalid_duplicate() { waits_invalid_case duplicate $'status: todo\nwaits: [1, 1]' parcel_waits_invalid; }
test_waits_invalid_unknown_parcel() { waits_invalid_case unknown_parcel $'status: todo\nwaits: [9]' parcel_waits_invalid; }
test_waits_invalid_self() { waits_invalid_case self $'status: todo\nwaits: [2]' parcel_waits_invalid; }

test_waits_invalid_exponent_e0() { waits_invalid_case exponent_e0 $'status: todo\nwaits: [1e0]' parcel_waits_invalid; }
test_waits_invalid_exponent_upper_e0() { waits_invalid_case exponent_upper_e0 $'status: todo\nwaits: [1E0]' parcel_waits_invalid; }
test_waits_invalid_exponent_fraction() { waits_invalid_case exponent_fraction $'status: todo\nwaits: [1.5e1]' parcel_waits_invalid; }
test_waits_invalid_ten_digits() { waits_invalid_case ten_digits $'status: todo\nwaits: [1000000001]' parcel_waits_invalid; }

test_waits_hexadecimal_integer() {
    # GIVEN 2의 waits가 16진수로 적은 YAML의 정수 0x3이다
    new_case waits_hexadecimal_integer
    plan_written
    write_parcel_front 2-second.md $'status: todo\nwaits: [0x3]'
    write_parcel 3-third.md todo
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN 그 값 (3)으로 번호와 견주어, 2는 3을 기다린다
    expect_ok start || return 1
    expect "runnable is 3 (got: $out)" [ "$(files_of runnable)" = '3-third.md' ] || return 1
    expect "waiting 2 waits for 3 (got: $out)" jq_true '.waiting == [{"file": "'$PLAN'/2-second.md", "waits": [3]}]' || return 1
}

test_parcel_number_too_long() {
    # GIVEN 번호가 스무 자리인 parcel 파일과, 1을 기다리는 2가 있다. 1이라는 parcel은 없다
    new_case parcel_number_too_long
    plan_written
    write_parcel 18446744073709551617-x.md todo
    write_parcel 2-second.md todo 1
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN 그 파일은 번호 1로 읽히지 않아 2의 waits는 없는 parcel을 가리키고, 그 이름은 출력에 없다
    expect_blocked parcel_waits_invalid || return 1
    expect "file is parcel 2 (got: $out)" [ "$(field file)" = "$PLAN/2-second.md" ] || return 1
    expect "stdout lacks the long number (got: $out)" lacks "$out" 18446744073709551617 || return 1
    expect "notices has unsafe_names_skipped (got: $out)" \
        jq_true '[.notices[] | select(.code == "unsafe_names_skipped" and .count >= 1)] | length == 1' || return 1
}

test_waits_truncated() {
    # GIVEN 102는 끝나지 않은 parcel 101개 (1 ~ 101)를 기다린다
    new_case waits_truncated
    plan_written
    local i numbers=()
    for ((i = 1; i <= 101; i++)); do
        write_parcel "$i-parcel.md" todo
        numbers+=("$i")
    done
    write_parcel 102-last.md todo "${numbers[@]}"
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN 102의 waits는 100개까지만 내고, 남은 1개를 그 파일과 함께 list_truncated로 낸다
    expect_ok start || return 1
    expect "waiting 102 has 100 waits (got: $out)" jq_true '.waiting[0].waits | length == 100' || return 1
    expect "notices has list_truncated for the waits of 102 (got: $out)" \
        jq_true '[.notices[] | select(.code == "list_truncated" and .field == "waits" and .file == "'$PLAN'/102-last.md" and .count == 1)] | length == 1' || return 1
}

test_waits_read_from_call_branch() {
    # GIVEN 1의 parcel 브랜치에서 값이 doing이고 그 브랜치의 waits는 틀렸지만, 이터레이션 브랜치의 waits는 맞다
    new_case waits_read_from_call_branch
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo 1
    start_execution 1
    g switch -q -c "issue/$ISSUE/1/1-first"
    write_parcel_front 1-first.md $'status: doing\nwaits: MARK_text'
    commit_all 'Parcel 1 doing with other waits'
    g switch -q "issue/$ISSUE/1/base"
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN 이터레이션 브랜치의 waits를 쓰므로 blocked가 아니다
    expect_ok resume || return 1
    expect "runnable is 1 (got: $out)" [ "$(files_of runnable)" = '1-first.md' ] || return 1
    expect "stdout lacks the value (got: $out)" lacks "$out" MARK || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 실행 스킬을 부르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is call_execute (got: $out)" [ "$(field next)" = call_execute ] || return 1
}

# started_parcel_waits_invalid_case {이름} {parcel 브랜치의 값} : 이터레이션 브랜치에서 waits가 틀린 1의 parcel 브랜치가 그 값이다.
started_parcel_waits_invalid_case() {
    # GIVEN 이터레이션 브랜치에서 1의 waits가 목록이 아니고, 1의 parcel 브랜치의 값이 끊긴 것이나 멈춘 것이다
    new_case "started_parcel_waits_invalid_$1"
    plan_written
    write_parcel_front 1-first.md $'status: todo\nwaits: 3'
    write_parcel 2-second.md todo
    start_execution 1
    parcel_branch 1 1-first.md "$2"
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN blocked이다
    expect_blocked parcel_waits_invalid || return 1
    expect "file is parcel 1 (got: $out)" [ "$(field file)" = "$PLAN/1-first.md" ] || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked parcel_waits_invalid || return 1
}

test_started_parcel_waits_invalid_doing() { started_parcel_waits_invalid_case doing doing; }
test_started_parcel_waits_invalid_stopped() { started_parcel_waits_invalid_case stopped stopped; }

# unreadable_issue_case {이름} {스킬} {가릴 것 (record_missing, overview_draft)} : 실행 스킬과 이터레이션 스킬도 기록이 없거나
#   개요가 draft로 커밋된 이슈를 진행하지 않는다.
unreadable_issue_case() {
    # GIVEN 기록이 없거나 개요가 draft로 커밋된 이슈의 실행하는 중인 이터레이션
    new_case "unreadable_issue_$1"
    plan_written
    write_parcel 1-first.md todo
    start_execution 1
    case $3 in
        record_missing) g rm -q -- "$ISSUE_DIR/iteration.md" ;;
        overview_draft) write_doc "$ISSUE_DIR/README.md" draft ;;
    esac
    commit_all 'Make the issue unreadable'
    # WHEN 부르면
    run "$2" 7
    # THEN blocked이고 그 파일이 출력에 있다
    case $3 in
        record_missing)
            expect_blocked iteration_record_missing || return 1
            expect "file is the record (got: $out)" [ "$(field file)" = "$ISSUE_DIR/iteration.md" ] || return 1
            ;;
        overview_draft)
            expect_blocked overview_draft || return 1
            expect "file is the overview (got: $out)" [ "$(field file)" = "$ISSUE_DIR/README.md" ] || return 1
            ;;
    esac
}

test_unreadable_issue_execute_record_missing() { unreadable_issue_case execute_record_missing execute record_missing; }
test_unreadable_issue_iterate_record_missing() { unreadable_issue_case iterate_record_missing iterate record_missing; }
test_unreadable_issue_execute_overview_draft() { unreadable_issue_case execute_overview_draft execute overview_draft; }
test_unreadable_issue_iterate_overview_draft() { unreadable_issue_case iterate_overview_draft iterate overview_draft; }

test_waits_cycle() {
    # GIVEN 끝나지 않은 2와 3이 서로를 기다린다
    new_case waits_cycle
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo 3
    write_parcel 3-third.md todo 2
    start_execution 1
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN blocked이다
    expect_blocked parcel_waits_cycle || return 1
    expect "file is parcel 2 or 3 (got: $out)" jq_true '.file == "'$PLAN'/2-second.md" or .file == "'$PLAN'/3-third.md"' || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked parcel_waits_cycle || return 1
}

test_waits_not_checked_outside_execution() {
    # GIVEN 이슈 브랜치에 waits가 없는 끝나지 않은 parcel이 커밋되었다
    new_case waits_not_checked_outside_execution
    plan_written
    write_doc "$PLAN/1-first.md" todo
    write_record 1:done:done
    commit_all 'Parcel without waits'
    # WHEN 이터레이션 사이에 이터레이션 스킬로 부르면
    run iterate 7
    # THEN waits 때문에 blocked가 되지 않는다
    expect_ok start || return 1
    expect "next is judge_next_iteration (got: $out)" [ "$(field next)" = judge_next_iteration ] || return 1
    # GIVEN 둘째 이터레이션의 설계를 잇는 중이다
    start_iteration 2
    write_record 1:done:done 2:design:round_1
    commit_all 'Second iteration draft'
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN 설계 스킬을 부르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is call_design (got: $out)" [ "$(field next)" = call_design ] || return 1
    # WHEN 설계 스킬로 부르면
    run design 7
    # THEN 설계 스킬의 출력은 그대로다
    expect_ok resume || return 1
    expect "parcels has 1 (got: $out)" jq_true '.parcels == [{"file": "'$PLAN'/1-first.md", "status": "todo"}]' || return 1
    expect "design output has no runnable (got: $out)" [ -z "$(field runnable)" ] || return 1
}

test_finished_parcels_without_waits() {
    # GIVEN 끝난 parcel과 폐기한 parcel에 waits가 없고, 남은 parcel 3은 waits가 있다
    new_case finished_parcels_without_waits
    plan_written
    write_doc "$PLAN/1-first.md" done
    write_doc "$PLAN/2-second.md" discarded
    write_parcel 3-third.md todo 1
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN blocked가 아니다
    expect_ok start || return 1
    expect "runnable is 3 (got: $out)" [ "$(files_of runnable)" = '3-third.md' ] || return 1
}

test_execute_parcel_number_duplicate() {
    # GIVEN 번호가 같은 parcel 파일 둘
    new_case execute_parcel_number_duplicate
    plan_written
    write_parcel 1-first.md todo
    write_parcel 1-other.md todo
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN blocked이다
    expect_blocked parcel_number_duplicate || return 1
}

test_execute_parcel_doing_on_iteration_branch() {
    # GIVEN 이터레이션 브랜치에 doing인 parcel이 커밋되었다
    new_case execute_parcel_doing_on_iteration_branch
    plan_written
    write_parcel 1-first.md doing
    start_execution 1
    # WHEN 실행 스킬로 부르면
    run execute 7
    # THEN blocked이다
    expect_blocked parcel_status_on_iteration_branch || return 1
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked parcel_status_on_iteration_branch || return 1
}

test_iterate_parcel_stopped_on_iteration_branch_in_design() {
    # GIVEN 설계하는 중인 이터레이션 브랜치에 stopped인 parcel이 커밋되었다
    new_case iterate_parcel_stopped_on_iteration_branch_in_design
    plan_written
    write_parcel 1-first.md stopped
    start_iteration 1
    write_record 1:design:draft
    commit_all 'Draft'
    # WHEN 이터레이션 스킬로 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked parcel_status_on_iteration_branch || return 1
}

test_execute_plan_empty() {
    # GIVEN 실행 계획의 색인이 empty다
    new_case execute_plan_empty
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN blocked이다
    expect_blocked plan_empty || return 1
}

test_execute_not_base_branch() {
    # GIVEN /base로 끝나지 않는 브랜치에 실행할 parcel이 있다
    new_case execute_not_base_branch
    plan_written
    write_parcel 1-first.md todo
    commit_all 'Plan'
    g switch -q -c feature/work
    # WHEN 부르면
    run execute 7
    # THEN blocked이고 실행할 parcel이 출력에 있다
    expect_blocked call_branch_not_base || return 1
    expect "runnable is 1 (got: $out)" [ "$(files_of runnable)" = '1-first.md' ] || return 1
    # GIVEN 실행할 parcel이 없다
    write_parcel 1-first.md done
    commit_all 'Parcel 1 done'
    # WHEN 부르면
    run execute 7
    # THEN 묻지 않고 끝내도록 더 실행할 것이 없다는 것을 낸다
    expect_blocked no_parcel_to_run || return 1
}

test_execute_detached_head() {
    # GIVEN 어느 브랜치에도 있지 않고 실행할 parcel이 있다
    new_case execute_detached_head
    plan_written
    write_parcel 1-first.md todo
    commit_all 'Plan'
    g switch -q --detach
    # WHEN 부르면
    run execute 7
    # THEN blocked이고 실행할 parcel이 출력에 있다
    expect_blocked no_branch || return 1
    expect "runnable is 1 (got: $out)" [ "$(files_of runnable)" = '1-first.md' ] || return 1
}

test_execute_rules_missing() {
    # GIVEN 실행 스킬이 읽는 규칙 sdd/issue_plan.md가 설치되지 않았다
    new_case execute_rules_missing
    g rm -q -- .claude/rules/sdd/issue_plan.md
    commit_all 'Remove a rule'
    start_execution 1
    # WHEN 부르면
    run execute 7
    # THEN blocked이고 없는 규칙이 출력에 있다
    expect_blocked rules_missing || return 1
    expect "missing_rules (got: $out)" [ "$(field missing_rules)" = '["sdd/issue_plan.md"]' ] || return 1
}

test_execute_role_files_missing() {
    # GIVEN 실행 스킬의 역할의 지침 reviewer.md가 없는 플러그인의 사본
    new_case execute_role_files_missing
    start_execution 1
    local plugin=$case_dir/plugin
    mkdir -p -- "$plugin/scripts" "$plugin/skills/execute/roles"
    cp -- "$SCRIPT" "$plugin/scripts/state.sh"
    cp -- "$EXECUTE_ROLES_DIR/common.md" "$EXECUTE_ROLES_DIR/executor.md" "$plugin/skills/execute/roles/"
    script=$plugin/scripts/state.sh
    # WHEN 그 사본으로 부르면
    run execute 7
    # THEN blocked이고 없는 파일이 출력에 있다
    expect_blocked role_files_missing || return 1
    expect "missing_roles (got: $out)" [ "$(field missing_roles)" = '["roles/reviewer.md"]' ] || return 1
}

# ============================================================
# 이터레이션 스킬
# ============================================================

test_iterate_judge_first_iteration() {
    # GIVEN 이슈 브랜치의 기록이 빈 목록이고 개요가 open이며 이터레이션 브랜치가 없다
    new_case iterate_judge_first_iteration
    # WHEN 부르면
    run iterate 7
    # THEN 다음 이터레이션의 판단을 가리키고 다음 회차는 1이다
    expect_ok start || return 1
    expect "next is judge_next_iteration (got: $out)" [ "$(field next)" = judge_next_iteration ] || return 1
    expect "iteration is 1 (got: $out)" [ "$(field iteration)" = 1 ] || return 1
    expect "issue_branch is the issue branch (got: $out)" [ "$(field issue_branch)" = "$IB" ] || return 1
}

test_iterate_judge_after_done() {
    # GIVEN 이슈 브랜치의 기록의 항목이 모두 done이다
    new_case iterate_judge_after_done
    write_record 1:done:done 2:done:done
    commit_all 'Two iterations merged'
    # WHEN 부르면
    run iterate 7
    # THEN 다음 회차는 3이다
    expect_ok start || return 1
    expect "next is judge_next_iteration (got: $out)" [ "$(field next)" = judge_next_iteration ] || return 1
    expect "iteration is 3 (got: $out)" [ "$(field iteration)" = 3 ] || return 1
}

test_iterate_issue_finished() {
    # GIVEN 개요가 done이다
    new_case iterate_issue_finished
    write_doc "$ISSUE_DIR/README.md" done
    write_record 1:done:done
    commit_all 'Issue finished'
    # WHEN 부르면
    run iterate 7
    # THEN 이슈가 끝났다는 것을 가리킨다
    expect_blocked issue_finished || return 1
}

test_iterate_call_design() {
    # GIVEN 첫 이터레이션 브랜치의 기록의 마지막 항목이 design이다
    new_case iterate_call_design
    start_iteration 1
    write_record 1:design:round_1
    commit_all 'Draft'
    # WHEN 그 브랜치에서 부르면
    run iterate 7
    # THEN 설계 스킬을 부르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is call_design (got: $out)" [ "$(field next)" = call_design ] || return 1
    expect "design_done is false (got: $out)" jq_true '.design_done == false' || return 1
    expect "iteration is 1 (got: $out)" [ "$(field iteration)" = 1 ] || return 1
    # WHEN 이슈 브랜치에서 부르면
    g switch -q "$IB"
    run iterate 7
    # THEN 같고, 옮길 이터레이션 브랜치가 출력에 있다
    expect_ok resume || return 1
    expect "next is call_design (got: $out)" [ "$(field next)" = call_design ] || return 1
    expect "iteration_branch (got: $out)" [ "$(field iteration_branch)" = "issue/$ISSUE/1/base" ] || return 1
    expect "branch is the issue branch (got: $out)" [ "$(field branch)" = "$IB" ] || return 1
}

test_iterate_finish_iteration() {
    # GIVEN 실행하는 중인 이터레이션에 끝나지 않은 parcel이 없다
    new_case iterate_finish_iteration
    plan_written
    write_parcel 1-first.md done
    write_doc "$PLAN/2-second.md" discarded
    start_execution 1
    # WHEN 부르면
    run iterate 7
    # THEN 이터레이션을 마무리하는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is finish_iteration (got: $out)" [ "$(field next)" = finish_iteration ] || return 1
}

test_iterate_merge() {
    # GIVEN 이터레이션 브랜치의 항목이 done이고 이슈 브랜치의 기록에 그 항목이 없다
    new_case iterate_merge
    start_iteration 1
    write_record 1:done:done
    commit_all 'Iteration finished'
    # WHEN 부르면
    run iterate 7
    # THEN 머지를 가리킨다
    expect_ok resume || return 1
    expect "next is merge_iteration (got: $out)" [ "$(field next)" = merge_iteration ] || return 1
    # WHEN 이슈 브랜치에서 부르면
    g switch -q "$IB"
    run iterate 7
    # THEN 같다
    expect_ok resume || return 1
    expect "next is merge_iteration (got: $out)" [ "$(field next)" = merge_iteration ] || return 1
}

test_iterate_iteration_branch_left() {
    # GIVEN 이슈 브랜치의 기록에 done으로 있는 첫 이터레이션의 브랜치가 남았다
    new_case iterate_iteration_branch_left
    start_iteration 1
    g switch -q "$IB"
    write_record 1:done:done
    commit_all 'First iteration merged'
    # WHEN 이슈 브랜치에서 부르면
    run iterate 7
    # THEN blocked가 아니고 남은 브랜치가 notices에 있다
    expect_ok start || return 1
    expect "notices has iteration_branch_left (got: $out)" \
        jq_true '[.notices[] | select(.code == "iteration_branch_left" and .branch == "issue/'$ISSUE'/1/base")] | length == 1' || return 1
    # WHEN 남은 그 브랜치에서 부르면
    g switch -q "issue/$ISSUE/1/base"
    run iterate 7
    # THEN blocked이다
    expect_blocked iteration_branch_merged || return 1
}

test_iterate_resume_without_commits() {
    # GIVEN 다음 회차의 이터레이션 브랜치에 그 브랜치에만 있는 커밋이 없고 기록에 그 회차의 항목이 없다
    new_case iterate_resume_without_commits
    start_iteration 1
    g switch -q "$IB"
    # WHEN 부르면
    run iterate 7
    # THEN resume이고 설계 스킬을 부르는 것을 가리킨다
    expect_ok resume || return 1
    expect "next is call_design (got: $out)" [ "$(field next)" = call_design ] || return 1
    expect "iteration_branch (got: $out)" [ "$(field iteration_branch)" = "issue/$ISSUE/1/base" ] || return 1
    # GIVEN 그 브랜치에만 커밋이 생겼다
    g switch -q "issue/$ISSUE/1/base"
    write_doc "$ISSUE_DIR/PRD.md" written
    commit_all 'A commit without the record'
    # WHEN 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked iteration_commits_without_record || return 1
}

test_iterate_record_in_progress_on_issue_branch() {
    # GIVEN 이슈 브랜치의 기록에 진행 중인 항목이 있다
    new_case iterate_record_in_progress_on_issue_branch
    write_record 1:execution:done
    commit_all 'In-progress item on the issue branch'
    # WHEN 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked issue_branch_record_in_progress || return 1
}

test_iterate_record_mismatch() {
    # GIVEN 둘째 이터레이션 브랜치의 기록이 이슈 브랜치의 기록에서 첫 항목을 뺐다
    new_case iterate_record_mismatch
    write_record 1:done:done
    commit_all 'First iteration merged'
    start_iteration 2
    write_record
    commit_all 'Record replaced'
    g switch -q "$IB"
    # WHEN 이슈 브랜치에서 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked iteration_record_mismatch || return 1
}

# merged_iteration {회차} {이슈 브랜치의 기록...} : 이슈 브랜치에서 이터레이션 브랜치를 만들어 기록에 그 회차를 done으로 더하고,
#   지금까지의 작업 트리와 함께 커밋한 뒤 이슈 브랜치로 머지하고 지운다.
merged_iteration() {
    local number=$1
    shift
    start_iteration "$number"
    write_record "$@" "$number:done:done"
    commit_all "Iteration $number finished"
    g switch -q "$IB"
    merge_into "issue/$ISSUE/$number/base"
    g branch -q -d "issue/$ISSUE/$number/base"
}

test_iterate_stalled() {
    # GIVEN 마지막 두 이터레이션을 머지한 커밋이 끝난 parcel도 새로 체크된 Action도 더하지 않았다
    new_case iterate_stalled
    write_file "$ISSUE_DIR/README.md" $'---\nstatus: open\n---\n\n# Title\n\n## 3. Action\n\n- [ ] One\n'
    plan_written
    write_parcel 1-first.md todo
    commit_all 'Plan'
    merged_iteration 1
    merged_iteration 2 1:done:done
    # WHEN 부르면
    run iterate 7
    # THEN 그것을 가리킨다
    expect_blocked iterations_stalled || return 1
    # GIVEN 이슈 브랜치에 그 뒤의 커밋이 있다
    write_file notes.txt $'fixed\n'
    commit_all 'User fixed the cause'
    # WHEN 부르면
    run iterate 7
    # THEN 나아가지 못한 것으로 보지 않는다
    expect_ok start || return 1
}

test_iterate_progressed_by_parcel() {
    # GIVEN 마지막 이터레이션을 머지한 커밋이 끝난 parcel을 더했다
    new_case iterate_progressed_by_parcel
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo
    commit_all 'Plan'
    merged_iteration 1
    write_parcel 1-first.md done
    merged_iteration 2 1:done:done
    # WHEN 부르면
    run iterate 7
    # THEN 다음 이터레이션의 판단을 가리킨다
    expect_ok start || return 1
    expect "iteration is 3 (got: $out)" [ "$(field iteration)" = 3 ] || return 1
}

test_iterate_progressed_by_action() {
    # GIVEN 마지막 이터레이션을 머지한 커밋이 개요의 Action을 새로 체크했다
    new_case iterate_progressed_by_action
    write_file "$ISSUE_DIR/README.md" $'---\nstatus: open\n---\n\n# Title\n\n## 3. Action\n\n- [ ] One\n- [ ] Two\n'
    commit_all 'Overview with actions'
    merged_iteration 1
    write_file "$ISSUE_DIR/README.md" $'---\nstatus: open\n---\n\n# Title\n\n## 3. Action\n\n- [x] One\n- [ ] Two\n'
    merged_iteration 2 1:done:done
    # WHEN 부르면
    run iterate 7
    # THEN 다음 이터레이션의 판단을 가리킨다
    expect_ok start || return 1
}

test_iterate_not_base_branch() {
    # GIVEN /base로 끝나지 않는 브랜치에서 이터레이션 사이다
    new_case iterate_not_base_branch
    g switch -q -c feature/work
    # WHEN 부르면
    run iterate 7
    # THEN blocked이고 다음 회차가 출력에 있다
    expect_blocked call_branch_not_base || return 1
    expect "iteration is 1 (got: $out)" [ "$(field iteration)" = 1 ] || return 1
}

test_iterate_detached_head() {
    # GIVEN 어느 브랜치에도 있지 않다
    new_case iterate_detached_head
    g switch -q --detach
    # WHEN 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked no_branch || return 1
}

test_iterate_skipped_round() {
    # GIVEN 다음 회차가 1인데 둘째 이터레이션 브랜치에 있다
    new_case iterate_skipped_round
    start_iteration 2
    # WHEN 부르면
    run iterate 7
    # THEN blocked이다
    expect_blocked not_next_iteration || return 1
}

# repository_unchanged_case {스킬} : 그 스킬로 부른 뒤에 저장소가 그대로다.
repository_unchanged_case() {
    # GIVEN 커밋하지 않은 변경과 끊긴 parcel의 브랜치가 있는 실행하는 중인 이터레이션
    new_case "repository_unchanged_$1"
    plan_written
    write_parcel 1-first.md todo
    write_parcel 2-second.md todo 1
    start_execution 1
    parcel_branch 1 1-first.md doing
    write_doc "$ISSUE_DIR/PRD.md" written
    write_file notes.txt $'note\n'
    local before
    before=$(repo_snapshot)
    # WHEN 부르면
    run "$1" 7
    # THEN 실행하기 전과 git status, 브랜치의 목록, 인덱스 파일이 같다
    expect_ok resume || return 1
    expect "repository is unchanged" [ "$(repo_snapshot)" = "$before" ] || return 1
}

test_repository_unchanged_execute() { repository_unchanged_case execute; }
test_repository_unchanged_iterate() { repository_unchanged_case iterate; }

test_repository_unchanged_iterate_stalled() {
    # GIVEN 머지한 이터레이션이 둘인 이슈 브랜치
    new_case repository_unchanged_iterate_stalled
    merged_iteration 1
    merged_iteration 2 1:done:done
    local before
    before=$(repo_snapshot)
    # WHEN 부르면
    run iterate 7
    # THEN 저장소가 그대로다
    expect_blocked iterations_stalled || return 1
    expect "repository is unchanged" [ "$(repo_snapshot)" = "$before" ] || return 1
}

# ============================================================
# 이슈 스킬
# ============================================================
# 이슈 스킬의 경우는 new_case 대신 issue_case로 저장소를 만든다. 이슈 브랜치를 만들지 않고 main에 머문다.
# 원격은 받아 오지 않고, 원격을 따르는 참조 (refs/remotes/)를 git update-ref로 직접 만든다. 원격의 주소는 없는 디렉토리다.

# write_index {이슈 디렉토리의 이름...} : 이슈의 색인을 쓴다. 이슈마다 {이름}/README.md로 링크한다.
#   링크 텍스트의 번호는 일부러 디렉토리의 번호와 다르게 (100을 더해) 적는다. 스크립트가 링크 텍스트를 읽지 않는지 보려는 것이다.
write_index() {
    local text=$'[Project](../../README.md) / **Issue**\n\n# Issue\n\n' name i=1
    for name in "$@"; do
        text+="$i. [#$((${name%%-*} + 100)) Title]($name/README.md)"$'\n'
        i=$((i + 1))
    done
    write_file doc/issue/README.md "$text"
}

# issue_case {이름} : 규칙, 이슈의 색인, 이슈 3과 5의 개요를 main에 커밋한 저장소를 만든다.
#   색인은 이슈 3과 5를 링크한다. 이슈 브랜치와 원격은 없다.
issue_case() {
    case_dir=$work/$1
    repo=$case_dir/repo
    run_path=''
    run_tmpdir=''
    script=$SCRIPT
    mkdir -p -- "$repo"
    git init -q -b main "$repo"
    local rule
    for rule in sdd/issue.md sdd/issue_readme.md sdd/issue_prd.md sdd/issue_decision.md sdd/issue_plan.md h2/markdown.md h2/readme.md; do
        write_file ".claude/rules/$rule" $'# Rule\n'
    done
    write_index 3-old_issue 5-newer_issue
    write_doc doc/issue/3-old_issue/README.md done
    write_doc doc/issue/5-newer_issue/README.md open
    commit_all 'Start'
}

# issue_branch_at {이슈 디렉토리의 이름} {개요 (none, plain, status의 값)} : main에서 이슈 브랜치를 만든다. 지금 브랜치는 main으로 돌아온다.
#   none : 개요를 커밋하지 않는다 (끊긴 시작). plain : 프런트매터가 없는 개요를 커밋한다.
#   그 밖의 값 (open, draft, done 등) : 그 status로 개요를 커밋한다. 규칙에 없는 값도 그대로 적는다.
issue_branch_at() {
    local name=$1 overview=$2
    if [ "$overview" = none ]; then
        g branch "issue/$name/base" main
        return 0
    fi
    g switch -q -c "issue/$name/base" main
    if [ "$overview" = plain ]; then
        write_file "doc/issue/$name/README.md" $'# Title\n'
    else
        write_doc "doc/issue/$name/README.md" "$overview"
    fi
    commit_all "Start issue $name"
    g switch -q main
}

# remote_at {원격} {기본 브랜치를 둘지 (yes, no)} : 원격을 더하고 그 원격의 main을 지금 커밋으로 둔다.
#   yes면 그 원격의 HEAD (refs/remotes/{원격}/HEAD)가 main을 가리키게 한다.
remote_at() {
    g remote add "$1" "$case_dir/nowhere_$1"
    g update-ref "refs/remotes/$1/main" HEAD
    if [ "$2" = yes ]; then
        g symbolic-ref "refs/remotes/$1/HEAD" "refs/remotes/$1/main"
    fi
}

test_issue_start_numbers_from_index() {
    # GIVEN 색인이 이슈 3과 5를 링크하고 이슈 브랜치와 원격이 없는 저장소
    issue_case issue_start_numbers_from_index
    # WHEN 이슈 스킬을 둘째 인자 없이 부르면
    run issue
    # THEN start이고 다음 번호는 색인의 가장 큰 번호에 1을 더한 6이다. 시작점은 지금 브랜치다
    expect_ok start || return 1
    expect "next is start_issue (got: $out)" [ "$(field next)" = start_issue ] || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
    expect "interrupted_starts is empty (got: $out)" [ "$(field interrupted_starts)" = '[]' ] || return 1
    expect "start_point is refs/heads/main (got: $out)" [ "$(field start_point)" = refs/heads/main ] || return 1
    expect "start_point_reason is absent (got: $out)" [ -z "$(field start_point_reason)" ] || return 1
    expect "remotes is empty (got: $out)" [ "$(field remotes)" = '[]' ] || return 1
    expect "issue is absent (got: $out)" [ -z "$(field issue)" ] || return 1
}

test_issue_start_numbers_from_branch() {
    # GIVEN 색인의 가장 큰 번호는 5이고, 개요가 커밋된 로컬의 이슈 브랜치의 번호가 9다
    issue_case issue_start_numbers_from_branch
    issue_branch_at 9-started_issue open
    # WHEN 부르면
    run issue
    # THEN 다음 번호는 10이고, 그 브랜치는 끊긴 시작이 아니다
    expect_ok start || return 1
    expect "next_number is 10 (got: $out)" [ "$(field next_number)" = 10 ] || return 1
    expect "interrupted_starts is empty (got: $out)" [ "$(field interrupted_starts)" = '[]' ] || return 1
}

test_issue_start_without_issue_directory() {
    # GIVEN doc/issue가 없는 저장소
    issue_case issue_start_without_issue_directory
    g rm -r -q -- doc
    commit_all 'Remove doc'
    # WHEN 부르면
    run issue
    # THEN 막지 않고 start이며 다음 번호는 1이다
    expect_ok start || return 1
    expect "next_number is 1 (got: $out)" [ "$(field next_number)" = 1 ] || return 1
}

test_issue_other_skill_without_issue_directory() {
    # GIVEN doc/issue가 없는 저장소
    issue_case issue_other_skill_without_issue_directory
    g rm -r -q -- doc
    commit_all 'Remove doc'
    # WHEN 설계 스킬을 부르면
    run design 7
    # THEN 이슈 스킬이 아니므로 그대로 막는다
    expect_blocked issue_directory_missing || return 1
}

test_issue_start_numbers_from_committed_directories() {
    # GIVEN 이슈의 색인이 작업 트리에도 시작점에도 없고, 커밋된 이슈 디렉토리는 3과 5, 커밋되지 않은 디렉토리는 9다
    issue_case issue_start_numbers_from_committed_directories
    g rm -q -- doc/issue/README.md
    commit_all 'Remove the index'
    write_doc doc/issue/9-untracked_issue/README.md draft
    # WHEN 부르면
    run issue
    # THEN 다음 번호는 커밋된 디렉토리의 가장 큰 번호에 1을 더한 6이다
    expect_ok start || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
}

test_issue_untracked_directory_not_counted_with_index() {
    # GIVEN 색인이 있고, 색인에 없는 커밋된 디렉토리 8과 커밋되지 않은 디렉토리 9가 있다
    issue_case issue_untracked_directory_not_counted_with_index
    write_doc doc/issue/8-unlisted_issue/README.md open
    commit_all 'Unlisted issue'
    write_doc doc/issue/9-untracked_issue/README.md draft
    # WHEN 부르면
    run issue
    # THEN 색인이 있으면 디렉토리를 세지 않으므로 다음 번호는 6이다
    expect_ok start || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
}

test_issue_index_symlink() {
    # GIVEN 이슈의 색인이 저장소 밖을 가리키는 심볼릭 링크
    issue_case issue_index_symlink
    printf '%s\n' '[x](90-outside_issue/README.md)' > "$case_dir/outside.md"
    rm -- "$repo/doc/issue/README.md"
    ln -s -- "$case_dir/outside.md" "$repo/doc/issue/README.md"
    # WHEN 부르면
    run issue
    # THEN blocked이다
    expect_blocked document_path_symlink || return 1
}

test_issue_index_symlink_other_skill() {
    # GIVEN 설계를 시작할 수 있는 이터레이션 브랜치에서 이슈의 색인이 심볼릭 링크다
    new_case issue_index_symlink_other_skill
    start_iteration 1
    printf '%s\n' '# Outside' > "$case_dir/outside.md"
    rm -- "$repo/doc/issue/README.md"
    ln -s -- "$case_dir/outside.md" "$repo/doc/issue/README.md"
    # WHEN 설계 스킬을 부르면
    run design 7
    # THEN 다른 스킬은 이슈의 색인을 가리지 않으므로 그대로 start다
    expect_ok start || return 1
}

test_issue_symlink_in_resumed_issue() {
    # GIVEN 끊긴 시작의 이슈 디렉토리 아래에 심볼릭 링크가 있다
    issue_case issue_symlink_in_resumed_issue
    issue_branch_at 8-new_issue none
    mkdir -p -- "$repo/doc/issue/8-new_issue"
    ln -s -- "$case_dir" "$repo/doc/issue/8-new_issue/link.md"
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN blocked이다
    expect_blocked issue_symlink || return 1
}

test_issue_symlink_as_resumed_issue_directory() {
    # GIVEN 끊긴 시작의 이슈 디렉토리 자체가 심볼릭 링크다
    issue_case issue_symlink_as_resumed_issue_directory
    issue_branch_at 8-new_issue none
    mkdir -p -- "$case_dir/real"
    ln -s -- "$case_dir/real" "$repo/doc/issue/8-new_issue"
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN blocked이다
    expect_blocked issue_symlink || return 1
}

test_issue_branch_ambiguous() {
    # GIVEN 번호가 같은 로컬의 이슈 브랜치 둘
    issue_case issue_branch_ambiguous
    issue_branch_at 8-first_issue none
    issue_branch_at 8-second_issue none
    # WHEN 번호를 둘째 인자로 부르면
    run issue 8
    # THEN blocked이고, 이슈 디렉토리가 여럿이라는 issue_ambiguous가 아닌 코드와 맞는 브랜치가 나온다
    expect_blocked issue_branch_ambiguous || return 1
    expect "issue_branches lists both (got: $out)" \
        [ "$(field issue_branches)" = '["issue/8-first_issue/base","issue/8-second_issue/base"]' ] || return 1
}

test_issue_directory_ambiguous_without_branch() {
    # GIVEN 이슈 브랜치는 없고, 지금 브랜치에 번호가 같은 이슈 디렉토리 둘이 커밋되어 있다
    issue_case issue_directory_ambiguous_without_branch
    write_doc doc/issue/5-same_number/README.md open
    commit_all 'Same number'
    # WHEN 번호를 둘째 인자로 부르면
    run issue 5
    # THEN 맞는 이슈 디렉토리가 여럿이므로 issue_ambiguous다
    expect_blocked issue_ambiguous || return 1
}

test_issue_interrupted_starts() {
    # GIVEN 개요가 커밋되지 않은 이슈 브랜치 둘 (하나는 작업 트리에 초안이 있다), 개요가 draft로 커밋된 이슈 브랜치 하나,
    #   개요가 open으로 커밋된 이슈 브랜치 하나
    issue_case issue_interrupted_starts
    issue_branch_at 6-started_issue open
    issue_branch_at 7-committed_draft draft
    issue_branch_at 8-with_draft none
    issue_branch_at 9-without_draft none
    write_doc doc/issue/8-with_draft/README.md draft
    write_file doc/issue/9-without_draft/notes.txt $'note\n'
    # WHEN 둘째 인자 없이 부르면
    run issue
    # THEN 끊긴 시작의 목록에 개요가 draft로 커밋된 것과 커밋되지 않은 것 셋이 있고, 초안이 작업 트리에 있는지와
    #   커밋됐는지가 실제와 같다. 다음 번호는 10이다
    expect_ok start || return 1
    expect "interrupted_starts lists the three (got: $out)" \
        [ "$(field interrupted_starts)" = '[{"issue":"7-committed_draft","branch":"issue/7-committed_draft/base","draft":false,"draft_committed":true},{"issue":"8-with_draft","branch":"issue/8-with_draft/base","draft":true,"draft_committed":false},{"issue":"9-without_draft","branch":"issue/9-without_draft/base","draft":false,"draft_committed":false}]' ] || return 1
    expect "next_number is 10 (got: $out)" [ "$(field next_number)" = 10 ] || return 1
}

test_issue_not_issue_branches_ignored() {
    # GIVEN 이슈 브랜치의 꼴이 아닌 issue/ 아래의 브랜치 (이터레이션 브랜치, 번호가 0으로 시작하는 것, 이름에 대문자가 든 것)
    issue_case issue_not_issue_branches_ignored
    g branch issue/5-newer_issue/1/base main
    g branch issue/07-zero_issue/base main
    g branch issue/8-Upper/base main
    # WHEN 부르면
    run issue
    # THEN 끊긴 시작이 아니고 번호에도 세지 않는다
    expect_ok start || return 1
    expect "interrupted_starts is empty (got: $out)" [ "$(field interrupted_starts)" = '[]' ] || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
}

test_issue_remote_branch_number() {
    # GIVEN 원격 origin의 기본 브랜치가 main이고, 원격을 따르는 참조에만 이슈 브랜치 12가 있다
    issue_case issue_remote_branch_number
    remote_at origin yes
    g update-ref refs/remotes/origin/issue/12-remote_issue/base HEAD
    # WHEN 부르면
    run issue
    # THEN 다음 번호에 반영되고 끊긴 시작의 목록에는 없다. 시작점은 원격의 기본 브랜치다
    expect_ok start || return 1
    expect "next_number is 13 (got: $out)" [ "$(field next_number)" = 13 ] || return 1
    expect "interrupted_starts is empty (got: $out)" [ "$(field interrupted_starts)" = '[]' ] || return 1
    expect "start_point is refs/remotes/origin/main (got: $out)" [ "$(field start_point)" = refs/remotes/origin/main ] || return 1
    expect "default_remote is origin (got: $out)" [ "$(field default_remote)" = origin ] || return 1
    expect "remotes is [\"origin\"] (got: $out)" [ "$(field remotes)" = '["origin"]' ] || return 1
}

test_issue_start_point_index_number() {
    # GIVEN 원격의 기본 브랜치의 색인에만 이슈 15가 있다
    issue_case issue_start_point_index_number
    g switch -q -c scratch
    write_index 3-old_issue 5-newer_issue 15-far_issue
    commit_all 'Index on the remote'
    g switch -q main
    remote_at origin yes
    g update-ref refs/remotes/origin/main scratch
    g branch -q -D scratch
    # WHEN 부르면
    run issue
    # THEN 다음 번호는 16이다
    expect_ok start || return 1
    expect "next_number is 16 (got: $out)" [ "$(field next_number)" = 16 ] || return 1
}

test_issue_start_point_directories_without_index() {
    # GIVEN 색인이 작업 트리에도 원격의 기본 브랜치에도 없고, 원격의 기본 브랜치에만 이슈 디렉토리 20이 커밋되어 있다
    issue_case issue_start_point_directories_without_index
    g rm -q -- doc/issue/README.md
    commit_all 'Remove the index'
    g switch -q -c scratch
    write_doc doc/issue/20-remote_issue/README.md open
    commit_all 'Remote issue'
    g switch -q main
    remote_at origin yes
    g update-ref refs/remotes/origin/main scratch
    g branch -q -D scratch
    # WHEN 부르면
    run issue
    # THEN 지금 브랜치와 시작점의 디렉토리를 세어 다음 번호는 21이다
    expect_ok start || return 1
    expect "next_number is 21 (got: $out)" [ "$(field next_number)" = 21 ] || return 1
}

test_issue_default_branch_unknown() {
    # GIVEN 원격 origin은 있지만 그 기본 브랜치 (refs/remotes/origin/HEAD)가 없다
    issue_case issue_default_branch_unknown
    remote_at origin no
    # WHEN 부르면
    run issue
    # THEN 시작점이 없고 그 까닭이 start_point_reason에 있다. notices에는 없다
    expect_ok start || return 1
    expect "start_point is absent (got: $out)" [ -z "$(field start_point)" ] || return 1
    expect "start_point_reason is default_branch_unknown (got: $out)" [ "$(field start_point_reason)" = default_branch_unknown ] || return 1
    expect "default_remote is origin (got: $out)" [ "$(field default_remote)" = origin ] || return 1
    expect "notices lacks the code (got: $out)" jq_true '[.notices[] | select(.code == "default_branch_unknown")] | length == 0' || return 1
}

test_issue_default_remote_unknown() {
    # GIVEN origin이 없고 원격이 둘이다
    issue_case issue_default_remote_unknown
    remote_at upstream yes
    remote_at fork yes
    # WHEN 부르면
    run issue
    # THEN 기본 브랜치를 읽을 원격을 정하지 못한다
    expect_ok start || return 1
    expect "start_point is absent (got: $out)" [ -z "$(field start_point)" ] || return 1
    expect "start_point_reason is default_remote_unknown (got: $out)" [ "$(field start_point_reason)" = default_remote_unknown ] || return 1
    expect "default_remote is absent (got: $out)" [ -z "$(field default_remote)" ] || return 1
    expect "remotes lists both (got: $out)" [ "$(field remotes)" = '["fork","upstream"]' ] || return 1
}

test_issue_single_remote_not_origin() {
    # GIVEN origin이 아닌 원격 하나의 기본 브랜치가 main이다
    issue_case issue_single_remote_not_origin
    remote_at upstream yes
    # WHEN 부르면
    run issue
    # THEN 그 원격의 기본 브랜치가 시작점이다
    expect_ok start || return 1
    expect "start_point is refs/remotes/upstream/main (got: $out)" [ "$(field start_point)" = refs/remotes/upstream/main ] || return 1
}

test_issue_current_branch_in_issue() {
    # GIVEN 원격이 없고 지금 브랜치가 이터레이션 브랜치로 보인다
    issue_case issue_current_branch_in_issue
    g switch -q -c issue/5-newer_issue/1/base
    # WHEN 부르면
    run issue
    # THEN 시작점이 없고 그 까닭이 나온다
    expect_ok start || return 1
    expect "start_point is absent (got: $out)" [ -z "$(field start_point)" ] || return 1
    expect "start_point_reason is current_branch_in_issue (got: $out)" [ "$(field start_point_reason)" = current_branch_in_issue ] || return 1
}

test_issue_detached_without_remote() {
    # GIVEN 원격이 없고 어느 브랜치에도 있지 않다
    issue_case issue_detached_without_remote
    g switch -q --detach main
    # WHEN 부르면
    run issue
    # THEN 막지 않고 start이며 시작점의 까닭은 no_branch다
    expect_ok start || return 1
    expect "start_point is absent (got: $out)" [ -z "$(field start_point)" ] || return 1
    expect "start_point_reason is no_branch (got: $out)" [ "$(field start_point_reason)" = no_branch ] || return 1
    expect "branch is absent (got: $out)" [ -z "$(field branch)" ] || return 1
}

test_issue_current_branch_unborn() {
    # GIVEN 원격이 없고 커밋이 하나도 없는 저장소 (규칙은 작업 트리에만 있다)
    issue_case issue_current_branch_unborn
    rm -rf -- "$repo/.git"
    git init -q -b main "$repo"
    # WHEN 부르면
    run issue
    # THEN 막지 않고 start이며, 지금 브랜치에서 가를 커밋이 없다는 까닭이 나온다. 커밋된 것이 없어 다음 번호는 작업 트리의 색인에서 센다
    expect_ok start || return 1
    expect "start_point_reason is current_branch_unborn (got: $out)" [ "$(field start_point_reason)" = current_branch_unborn ] || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
}

test_issue_next_number_dirs() {
    # GIVEN 작업 트리에 이름이 다음 번호 6으로 시작하는 커밋되지 않은 디렉토리가 있다
    issue_case issue_next_number_dirs
    write_file doc/issue/6-leftover/notes.txt $'note\n'
    write_file doc/issue/60-other/notes.txt $'note\n'
    # WHEN 부르면
    run issue
    # THEN 다음 번호는 6이고 그 디렉토리가 목록에 있다
    expect_ok start || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
    expect "next_number_dirs is [\"6-leftover\"] (got: $out)" [ "$(field next_number_dirs)" = '["6-leftover"]' ] || return 1
}

# issue_resume_case {이름} {둘째 인자} : 끊긴 시작을 그 글로 가리켜 부르면 resume이다.
issue_resume_case() {
    # GIVEN 개요가 커밋되지 않은 이슈 브랜치와 작업 트리의 초안
    issue_case "issue_resume_$1"
    issue_branch_at 8-new_issue none
    write_doc doc/issue/8-new_issue/README.md draft
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue "$2"
    # THEN resume이고 초안이 있다. 초안은 커밋되어 있지 않다
    expect_ok resume || return 1
    expect "next is resume_start (got: $out)" [ "$(field next)" = resume_start ] || return 1
    expect "issue is 8-new_issue (got: $out)" [ "$(field issue)" = 8-new_issue ] || return 1
    expect "issue_branch is issue/8-new_issue/base (got: $out)" [ "$(field issue_branch)" = issue/8-new_issue/base ] || return 1
    expect "draft is true (got: $out)" [ "$(field draft)" = true ] || return 1
    expect "draft_committed is false (got: $out)" jq_true '.draft_committed == false' || return 1
}

test_issue_resume_number() { issue_resume_case number 8; }
test_issue_resume_hash_number() { issue_resume_case hash_number '#8'; }
test_issue_resume_name() { issue_resume_case name 8-new_issue; }
test_issue_resume_path() { issue_resume_case path doc/issue/8-new_issue; }

test_issue_resume_without_draft() {
    # GIVEN 개요가 커밋되지 않은 이슈 브랜치가 있고 작업 트리에 초안이 없다
    issue_case issue_resume_without_draft
    issue_branch_at 8-new_issue none
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN resume이고 초안이 작업 트리에도 커밋에도 없다
    expect_ok resume || return 1
    expect "next is resume_start (got: $out)" [ "$(field next)" = resume_start ] || return 1
    # field는 false를 빈 글로 찍으므로 jq로 직접 견준다.
    expect "draft is false (got: $out)" jq_true '.draft == false' || return 1
    expect "draft_committed is false (got: $out)" jq_true '.draft_committed == false' || return 1
}

test_issue_started_on_branch() {
    # GIVEN 개요가 커밋된 이슈 브랜치
    issue_case issue_started_on_branch
    issue_branch_at 8-started_issue open
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN blocked이고 이미 시작된 이슈라는 코드와 그 개요를 읽은 브랜치가 나온다
    expect_blocked issue_started || return 1
    expect "file is the overview (got: $out)" [ "$(field file)" = doc/issue/8-started_issue/README.md ] || return 1
    expect "read_branch is the issue branch (got: $out)" [ "$(field read_branch)" = issue/8-started_issue/base ] || return 1
}

test_issue_started_without_front_matter() {
    # GIVEN 프런트매터가 없는 개요가 커밋된 이슈 브랜치 (프런트매터를 쓰기 전에 시작한 이슈)
    issue_case issue_started_without_front_matter
    issue_branch_at 8-old_issue plain
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN 이미 시작된 이슈다
    expect_blocked issue_started || return 1
}

test_issue_resume_committed_draft_on_issue_branch() {
    # GIVEN 개요가 draft로 커밋된 이슈 브랜치에 있다 (작업 트리에 그 개요가 있다)
    issue_case issue_resume_committed_draft_on_issue_branch
    issue_branch_at 8-draft_issue draft
    g switch -q issue/8-draft_issue/base
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN overview_draft로 막지 않고 끊긴 시작을 잇는다. 초안은 작업 트리에 있고 커밋되어 있다
    expect_ok resume || return 1
    expect "next is resume_start (got: $out)" [ "$(field next)" = resume_start ] || return 1
    expect "issue_branch is issue/8-draft_issue/base (got: $out)" [ "$(field issue_branch)" = issue/8-draft_issue/base ] || return 1
    expect "draft is true (got: $out)" [ "$(field draft)" = true ] || return 1
    expect "draft_committed is true (got: $out)" jq_true '.draft_committed == true' || return 1
}

test_issue_resume_committed_draft_from_other_branch() {
    # GIVEN 개요가 draft로 커밋된 이슈 브랜치가 있고, 작업 트리에 그 개요가 없는 main에 있다
    issue_case issue_resume_committed_draft_from_other_branch
    issue_branch_at 8-draft_issue draft
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN 끊긴 시작을 잇는다. 작업 트리에 초안은 없지만 커밋되어 있다
    expect_ok resume || return 1
    expect "next is resume_start (got: $out)" [ "$(field next)" = resume_start ] || return 1
    expect "draft is false (got: $out)" jq_true '.draft == false' || return 1
    expect "draft_committed is true (got: $out)" jq_true '.draft_committed == true' || return 1
}

test_issue_started_with_done_overview() {
    # GIVEN 개요가 done으로 커밋된 이슈 브랜치
    issue_case issue_started_with_done_overview
    issue_branch_at 8-done_issue done
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN 이미 시작된 이슈다
    expect_blocked issue_started || return 1
}

test_issue_started_with_unreadable_status() {
    # GIVEN 개요의 status가 규칙에 없는 값으로 커밋된 이슈 브랜치
    issue_case issue_started_with_unreadable_status
    issue_branch_at 8-odd_issue unknown
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN status를 읽을 수 없어도 개요가 커밋되어 있으므로 이미 시작된 이슈다
    expect_blocked issue_started || return 1
}

# committed_draft_other_skill_case {스킬} : 개요가 draft로 커밋된 이슈 브랜치에서 이슈 스킬이 아닌 스킬로 부르면 overview_draft다.
committed_draft_other_skill_case() {
    # GIVEN 이슈 스킬이 초안을 커밋한 이슈 브랜치 (개요는 draft, 나머지 설계 문서는 내용 없음, 기록은 빈 목록)
    new_case "committed_draft_blocks_$1"
    write_doc "$ISSUE_DIR/README.md" draft
    commit_all 'Commit the draft overview'
    # WHEN 그 브랜치에서 부르면
    run "$1" 7
    # THEN blocked이고 개요가 draft라는 코드다
    expect_blocked overview_draft || return 1
    expect "file is the overview (got: $out)" [ "$(field file)" = "$ISSUE_DIR/README.md" ] || return 1
}

test_committed_draft_blocks_design() { committed_draft_other_skill_case design; }
test_committed_draft_blocks_execute() { committed_draft_other_skill_case execute; }
test_committed_draft_blocks_iterate() { committed_draft_other_skill_case iterate; }

test_issue_started_on_current_branch() {
    # GIVEN 이슈 브랜치는 없고, 지금 브랜치에 이슈 5의 개요가 커밋되어 있다
    issue_case issue_started_on_current_branch
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 5
    # THEN 이미 시작된 이슈다
    expect_blocked issue_started || return 1
    expect "issue is 5-newer_issue (got: $out)" [ "$(field issue)" = 5-newer_issue ] || return 1
    expect "read_branch is absent (got: $out)" [ -z "$(field read_branch)" ] || return 1
}

test_issue_nothing_to_resume() {
    # GIVEN 이슈 브랜치도 커밋된 개요도 없는 번호
    issue_case issue_nothing_to_resume
    # WHEN 그 번호를 둘째 인자로 부르면
    run issue 99
    # THEN blocked이고 이을 것이 없다는 코드가 나온다
    expect_blocked nothing_to_resume || return 1
}

test_issue_nothing_to_resume_remote_only() {
    # GIVEN 원격을 따르는 참조에만 이슈 브랜치 12가 있다
    issue_case issue_nothing_to_resume_remote_only
    remote_at origin yes
    g update-ref refs/remotes/origin/issue/12-remote_issue/base HEAD
    # WHEN 그 번호를 둘째 인자로 부르면
    run issue 12
    # THEN 원격에만 있는 이슈 브랜치는 이을 수 없다
    expect_blocked nothing_to_resume || return 1
}

test_issue_argument_invalid() {
    # GIVEN 이슈 스킬을 부를 수 있는 저장소
    issue_case issue_argument_invalid
    # WHEN 받지 않는 글을 둘째 인자로 부르면
    run issue '../outside/7-MARK'
    # THEN blocked이다
    expect_blocked issue_argument_invalid || return 1
}

test_issue_rules_missing() {
    # GIVEN 규칙 h2/readme.md가 설치되지 않은 저장소
    issue_case issue_rules_missing
    g rm -q -- .claude/rules/h2/readme.md
    commit_all 'Remove a rule'
    # WHEN 부르면
    run issue
    # THEN blocked이고 없는 규칙이 출력에 있다
    expect_blocked rules_missing || return 1
    expect "missing_rules is [\"h2/readme.md\"] (got: $out)" [ "$(field missing_rules)" = '["h2/readme.md"]' ] || return 1
}

test_issue_unsafe_names() {
    # GIVEN 꼴이 맞지 않는 원격의 이름과 번호가 열 자리인 이슈 브랜치
    issue_case issue_unsafe_names
    g config 'remote.bad"name.url' "$case_dir/nowhere"
    g branch issue/1234567890-long_number/base main
    # WHEN 부르면
    run issue
    # THEN 그 이름은 옮기지 않고 수만 센다
    expect_ok start || return 1
    expect "remotes is empty (got: $out)" [ "$(field remotes)" = '[]' ] || return 1
    expect "stdout lacks the names (got: $out)" lacks "$out" 'bad' || return 1
    expect "notices has unsafe_names_skipped (got: $out)" \
        jq_true '[.notices[] | select(.code == "unsafe_names_skipped" and .count == 2)] | length == 1' || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
}

test_issue_next_number_too_large() {
    # GIVEN 색인이 스크립트가 읽는 가장 큰 번호 (아홉 자리)의 이슈를 링크한다
    issue_case issue_next_number_too_large
    write_index 3-old_issue 999999999-last_issue
    commit_all 'Largest number'
    # WHEN 부르면
    run issue
    # THEN 다음 번호가 열 자리가 되어 내지 않고 blocked다
    expect_blocked next_number_too_large || return 1
    expect "next_number is absent (got: $out)" [ -z "$(field next_number)" ] || return 1
}

test_issue_index_long_line() {
    # GIVEN 색인에 링크가 아주 많은 긴 줄 (20만 바이트쯤)이 있고, 그 줄의 끝에 이슈 40의 링크가 있다
    issue_case issue_index_long_line
    local filler i
    filler=''
    for ((i = 0; i < 20000; i++)); do
        filler+='[x](y.md) '
    done
    printf '%s[#40](40-hidden_issue/README.md)\n' "$filler" >> "$repo/doc/issue/README.md"
    commit_all 'Long line'
    # WHEN 부르면
    run issue
    # THEN 긴 줄의 링크도 세어 다음 번호는 41이다
    expect_ok start || return 1
    expect "next_number is 41 (got: $out)" [ "$(field next_number)" = 41 ] || return 1
}

test_issue_index_many_links() {
    # GIVEN 색인에 이슈 디렉토리의 링크가 3000개 있다
    issue_case issue_index_many_links
    local text='# Issue'$'\n' i
    for ((i = 1; i <= 3000; i++)); do
        text+="$i. [#$i]($i-issue/README.md)"$'\n'
    done
    write_file doc/issue/README.md "$text"
    commit_all 'Many issues'
    # WHEN 부르면
    run issue
    # THEN 모든 링크를 세어 다음 번호는 3001이다
    expect_ok start || return 1
    expect "next_number is 3001 (got: $out)" [ "$(field next_number)" = 3001 ] || return 1
}

test_issue_draft_readme_symlink() {
    # GIVEN 끊긴 시작의 작업 트리의 개요가 심볼릭 링크다
    issue_case issue_draft_readme_symlink
    issue_branch_at 8-new_issue none
    printf '%s\n' '# Outside' > "$case_dir/outside.md"
    mkdir -p -- "$repo/doc/issue/8-new_issue"
    ln -s -- "$case_dir/outside.md" "$repo/doc/issue/8-new_issue/README.md"
    # WHEN 둘째 인자 없이 부르면
    run issue
    # THEN 링크를 따라가지 않고 draft는 false다
    expect_ok start || return 1
    expect "draft is false (got: $out)" jq_true '.interrupted_starts[0].draft == false' || return 1
}

test_issue_draft_directory_symlink() {
    # GIVEN 끊긴 시작의 작업 트리의 이슈 디렉토리가 개요가 든 디렉토리를 가리키는 심볼릭 링크다
    issue_case issue_draft_directory_symlink
    issue_branch_at 8-new_issue none
    mkdir -p -- "$case_dir/real"
    printf '%s\n' '# Outside' > "$case_dir/real/README.md"
    ln -s -- "$case_dir/real" "$repo/doc/issue/8-new_issue"
    # WHEN 둘째 인자 없이 부르면
    run issue
    # THEN 링크를 따라가지 않고 draft는 false다
    expect_ok start || return 1
    expect "draft is false (got: $out)" jq_true '.interrupted_starts[0].draft == false' || return 1
}

test_issue_next_number_symlink() {
    # GIVEN 작업 트리에 이름이 다음 번호 6으로 시작하는 디렉토리와, 디렉토리를 가리키는 심볼릭 링크가 있다
    issue_case issue_next_number_symlink
    write_file doc/issue/6-leftover/notes.txt $'note\n'
    mkdir -p -- "$case_dir/real"
    ln -s -- "$case_dir/real" "$repo/doc/issue/6-linked"
    # WHEN 부르면
    run issue
    # THEN 링크는 next_number_dirs에 넣지 않고 next_number_symlinks에 낸다
    expect_ok start || return 1
    expect "next_number_dirs is [\"6-leftover\"] (got: $out)" [ "$(field next_number_dirs)" = '["6-leftover"]' ] || return 1
    expect "next_number_symlinks is [\"6-linked\"] (got: $out)" [ "$(field next_number_symlinks)" = '["6-linked"]' ] || return 1
}

# commit_gitlink {경로} : 그 경로에 서브모듈의 항목 (gitlink, 모드 160000)을 지금 커밋을 가리키게 넣어 커밋한다.
commit_gitlink() {
    g update-index --add --cacheinfo "160000,$(g rev-parse HEAD),$1"
    g commit -q -m "Gitlink $1" > /dev/null
}

test_issue_gitlink_not_counted() {
    # GIVEN 색인이 없고, doc/issue 아래에 커밋된 디렉토리 3, 5와 서브모듈의 항목 90이 있다
    issue_case issue_gitlink_not_counted
    g rm -q -- doc/issue/README.md
    commit_all 'Remove the index'
    commit_gitlink doc/issue/90-submodule_issue
    # WHEN 부르면
    run issue
    # THEN 서브모듈의 항목은 디렉토리로 세지 않아 다음 번호는 6이다
    expect_ok start || return 1
    expect "next_number is 6 (got: $out)" [ "$(field next_number)" = 6 ] || return 1
}

test_issue_gitlink_not_matched() {
    # GIVEN 이슈 브랜치는 없고, 지금 브랜치에 서브모듈의 항목 90이 커밋되어 있다
    issue_case issue_gitlink_not_matched
    commit_gitlink doc/issue/90-submodule_issue
    # WHEN 그 번호를 둘째 인자로 부르면
    run issue 90
    # THEN 이슈 디렉토리로 맞추지 않아 이을 것이 없다
    expect_blocked nothing_to_resume || return 1
    expect "issue is absent (got: $out)" [ -z "$(field issue)" ] || return 1
}

# failing_git {인자} : 그 인자를 받으면 실패하고, 그 밖에는 실제 git을 실행하는 git을 PATH의 앞에 둔다.
failing_git() {
    local real
    real=$(command -v git)
    fake_bin $BASE_COMMANDS yq jq
    rm -f -- "$run_path/git"
    printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = "%s" ] && exit 128; done\nexec "%s" "$@"\n' "$1" "$real" > "$run_path/git"
    chmod +x "$run_path/git"
}

test_issue_git_remote_fails() {
    # GIVEN git remote가 실패한다
    issue_case issue_git_remote_fails
    failing_git remote
    # WHEN 부르면
    run issue
    # THEN 원격이 없는 것으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

test_issue_for_each_ref_fails() {
    # GIVEN 로컬의 이슈 브랜치를 읽는 git for-each-ref가 실패한다
    issue_case issue_for_each_ref_fails
    failing_git refs/heads/issue/
    # WHEN 부르면
    run issue
    # THEN 이슈 브랜치가 없는 것으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

test_issue_overview_lookup_fails() {
    # GIVEN 끊긴 시작이 있고, 개요가 커밋되어 있는지를 읽는 git ls-tree가 실패한다
    issue_case issue_overview_lookup_fails
    issue_branch_at 8-new_issue none
    failing_git ls-tree
    # WHEN 그 이슈를 둘째 인자로 부르면
    run issue 8
    # THEN 개요가 없는 것으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

test_issue_worktree_index_unreadable() {
    # GIVEN 작업 트리의 이슈의 색인을 읽을 수 없다 (권한이 없다)
    issue_case issue_worktree_index_unreadable
    chmod 000 "$repo/doc/issue/README.md"
    # WHEN 부르면
    run issue
    chmod 644 "$repo/doc/issue/README.md"
    # THEN 링크가 없는 색인으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

test_issue_start_point_index_read_fails() {
    # GIVEN 시작점의 이슈의 색인을 읽는 git cat-file이 실패한다
    issue_case issue_start_point_index_read_fails
    failing_git cat-file
    # WHEN 부르면
    run issue
    # THEN 링크가 없는 색인으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

test_issue_start_point_index_larger_than_limit() {
    # GIVEN 시작점의 이슈의 색인이 읽는 상한 (1048576바이트)보다 크고, 앞에 이슈 50의 링크가 있다. 작업 트리에는 색인이 없다
    issue_case issue_start_point_index_larger_than_limit
    {
        printf '%s\n' '[#50](50-big_issue/README.md)'
        head -c 1300000 /dev/zero | tr '\0' 'a'
        printf '\n'
    } > "$repo/doc/issue/README.md"
    commit_all 'Big index'
    rm -- "$repo/doc/issue/README.md"
    # WHEN 부르면
    run issue
    # THEN 상한에서 읽기를 멈춘 것을 실패로 읽지 않고, 다음 번호는 51이다
    expect_ok start || return 1
    expect "next_number is 51 (got: $out)" [ "$(field next_number)" = 51 ] || return 1
}

test_issue_repository_unchanged() {
    # GIVEN 원격을 따르는 참조, 끊긴 시작, 작업 트리의 초안과 커밋하지 않은 변경이 있는 저장소
    issue_case issue_repository_unchanged
    remote_at origin yes
    g update-ref refs/remotes/origin/issue/12-remote_issue/base HEAD
    issue_branch_at 8-new_issue none
    write_doc doc/issue/8-new_issue/README.md draft
    write_file notes.txt $'note\n'
    printf '%s\n' 'edited' >> "$repo/doc/issue/README.md"
    local before
    before=$(repo_snapshot)
    # WHEN 둘째 인자 없이, 그리고 끊긴 시작을 둘째 인자로 부르면
    run issue
    expect_ok start || return 1
    run issue 8
    # THEN 실행하기 전과 파일, 브랜치, 원격을 따르는 참조, 인덱스가 같다
    expect_ok resume || return 1
    expect "repository is unchanged" [ "$(repo_snapshot)" = "$before" ] || return 1
}

# ============================================================
# TODO 스킬
# ============================================================
# TODO 스킬의 경우는 todo_case로 저장소를 만든다. 이슈 디렉토리와 이슈 브랜치는 없고 main에 머문다.

# todo_case {이름} : h2의 문서 형식 규칙 둘, doc의 목차, TODO의 목차, TODO 둘 (alpha_one, beta2)을 main에 커밋한 저장소를 만든다.
#   sdd의 규칙은 설치하지 않는다. TODO 스킬이 그 규칙을 보지 않는지도 함께 보려는 것이다.
todo_case() {
    case_dir=$work/$1
    repo=$case_dir/repo
    run_path=''
    run_tmpdir=''
    script=$SCRIPT
    mkdir -p -- "$repo"
    git init -q -b main "$repo"
    write_file .claude/rules/h2/markdown.md $'# Rule\n'
    write_file .claude/rules/h2/readme.md $'# Rule\n'
    write_file doc/README.md $'# Doc\n'
    write_file doc/todo/README.md $'# TODO\n'
    write_file doc/todo/alpha_one/README.md $'# Alpha\n'
    write_file doc/todo/beta2/README.md $'# Beta\n'
    commit_all 'Start'
}

# todo_notice_count {코드} : notices에서 그 코드이고 field가 todo_names인 객체의 count. 없으면 빈 글이다.
todo_notice_count() {
    jq -r --arg c "$1" '[.notices[] | select(.code == $c and .field == "todo_names") | .count] | if length == 0 then "" else .[0] | tostring end' <<< "$out" 2> /dev/null
}

test_todo_start() {
    # GIVEN 규칙 둘이 설치되고, doc/todo 바로 아래에 디렉토리 둘, 파일 하나, 심볼릭 링크 하나, 목차가 있는 저장소
    todo_case todo_start
    write_file doc/todo/gamma $'memo\n'
    ln -s -- "$case_dir/nowhere" "$repo/doc/todo/delta"
    commit_all 'More names'
    # WHEN TODO 스킬을 인자 하나로 부르면
    run todo
    # THEN start이고, 쓰인 이름은 목차를 뺀 넷을 바이트 순서로 둔 것이다
    expect_ok start || return 1
    expect "next is write_todo (got: $out)" [ "$(field next)" = write_todo ] || return 1
    expect "todo_names is the four names (got: $out)" [ "$(field todo_names)" = '["alpha_one","beta2","delta","gamma"]' ] || return 1
    expect "branch is main (got: $out)" [ "$(field branch)" = main ] || return 1
    expect "branch_reason is absent (got: $out)" [ -z "$(field branch_reason)" ] || return 1
    expect "changed_files is empty (got: $out)" [ "$(field changed_files)" = '[]' ] || return 1
    expect "issue is absent (got: $out)" [ -z "$(field issue)" ] || return 1
    expect "notices is empty (got: $out)" [ "$(field notices)" = '[]' ] || return 1
}

test_todo_without_todo_directory() {
    # GIVEN doc은 있고 doc/todo가 없는 저장소
    todo_case todo_without_todo_directory
    g rm -r -q -- doc/todo
    commit_all 'Remove doc/todo'
    # WHEN 부르면
    run todo
    # THEN start이고 쓰인 이름의 목록이 비었다
    expect_ok start || return 1
    expect "todo_names is empty (got: $out)" [ "$(field todo_names)" = '[]' ] || return 1
}

test_todo_without_doc() {
    # GIVEN doc이 없는 저장소
    todo_case todo_without_doc
    g rm -r -q -- doc
    commit_all 'Remove doc'
    # WHEN 부르면
    run todo
    # THEN start이고 쓰인 이름의 목록이 비었다
    expect_ok start || return 1
    expect "todo_names is empty (got: $out)" [ "$(field todo_names)" = '[]' ] || return 1
}

test_todo_names_truncated() {
    # GIVEN doc/todo 아래에 꼴이 맞는 이름이 105개 있다 (처음의 둘과 더한 103개)
    todo_case todo_names_truncated
    local i
    for ((i = 100; i < 203; i++)); do
        write_file "doc/todo/name_$i/README.md" $'# Name\n'
    done
    commit_all 'Many names'
    # WHEN 부르면
    run todo
    # THEN 목록은 100개까지만 내고, 남은 5개를 list_truncated로 낸다
    expect_ok start || return 1
    expect "todo_names has 100 items (got: $out)" jq_true '.todo_names | length == 100' || return 1
    expect "notices has list_truncated for todo_names (got: $out)" \
        jq_true '[.notices[] | select(.code == "list_truncated" and .field == "todo_names" and .count == 5)] | length == 1' || return 1
}

test_todo_unsafe_names() {
    # GIVEN doc/todo 아래에 꼴이 맞지 않는 이름 셋 (대문자, -, 확장자), 상한보다 긴 이름 하나, 숨은 이름 하나가 커밋되어 있다
    todo_case todo_unsafe_names
    local long
    long=$(printf 'a%.0s' {1..201})
    write_file doc/todo/Upper_mark/README.md $'# Upper\n'
    write_file doc/todo/dash-mark/README.md $'# Dash\n'
    write_file doc/todo/notes_mark.md $'# Notes\n'
    write_file "doc/todo/$long/README.md" $'# Long\n'
    write_file doc/todo/.hidden_mark $'hidden\n'
    commit_all 'Unsafe names'
    # WHEN 부르면
    run todo
    # THEN 그 이름은 출력에 없고, 꼴이 맞지 않는 수와 긴 수를 todo_names의 것으로 따로 낸다. 숨은 이름은 세지 않는다
    expect_ok start || return 1
    expect "todo_names is the safe names (got: $out)" [ "$(field todo_names)" = '["alpha_one","beta2"]' ] || return 1
    expect "stdout lacks the names (got: $out)" lacks "$out" 'mark' || return 1
    expect "stdout lacks the long name (got: $out)" lacks "$out" "$long" || return 1
    expect "unsafe count for todo_names is 3 (got: $out)" [ "$(todo_notice_count unsafe_names_skipped)" = 3 ] || return 1
    expect "long count for todo_names is 1 (got: $out)" [ "$(todo_notice_count long_names_skipped)" = 1 ] || return 1
    expect "no unsafe_names_skipped without field (got: $out)" \
        jq_true '[.notices[] | select(.code == "unsafe_names_skipped" and has("field") == false)] | length == 0' || return 1
}

test_todo_unsafe_changed_file_only() {
    # GIVEN 이름의 꼴이 맞지 않는 바뀐 파일만 있다
    todo_case todo_unsafe_changed_file_only
    write_file 'bad name.txt' $'note\n'
    # WHEN 부르면
    run todo
    # THEN 바뀐 파일의 수만 있고, todo_names의 수는 없다
    expect_ok start || return 1
    expect "notices has unsafe_names_skipped without field (got: $out)" \
        jq_true '[.notices[] | select(.code == "unsafe_names_skipped" and .count == 1 and has("field") == false)] | length == 1' || return 1
    expect "no todo_names unsafe count (got: $out)" [ -z "$(todo_notice_count unsafe_names_skipped)" ] || return 1
    expect "no todo_names long count (got: $out)" [ -z "$(todo_notice_count long_names_skipped)" ] || return 1
}

test_todo_changed_files() {
    # GIVEN 커밋하지 않은 새 파일과 고친 파일이 있다
    todo_case todo_changed_files
    write_file notes.txt $'note\n'
    printf '%s\n' 'edited' >> "$repo/doc/todo/README.md"
    # WHEN 부르면
    run todo
    # THEN 그 파일이 changed_files에 있다
    expect_ok start || return 1
    expect "changed_files has both (got: $out)" [ "$(field changed_files)" = '["doc/todo/README.md","notes.txt"]' ] || return 1
}

test_todo_detached() {
    # GIVEN 어느 브랜치에도 있지 않은 저장소
    todo_case todo_detached
    g switch -q --detach
    # WHEN 부르면
    run todo
    # THEN start이고, branch는 없고 branch_reason이 no_branch다
    expect_ok start || return 1
    expect "branch is absent (got: $out)" [ -z "$(field branch)" ] || return 1
    expect "branch_reason is no_branch (got: $out)" [ "$(field branch_reason)" = no_branch ] || return 1
}

test_todo_branch_name_unsafe() {
    # GIVEN 브랜치의 이름에 ASCII 밖의 글자가 들었다
    todo_case todo_branch_name_unsafe
    g switch -q -c $'feature_\xea\xb8\xb0mark'
    # WHEN 부르면
    run todo
    # THEN start이고, 이름은 출력에 없고 branch_reason이 branch_name_unsafe다
    expect_ok start || return 1
    expect "branch is absent (got: $out)" [ -z "$(field branch)" ] || return 1
    expect "branch_reason is branch_name_unsafe (got: $out)" [ "$(field branch_reason)" = branch_name_unsafe ] || return 1
    expect "stdout lacks the name (got: $out)" lacks "$out" 'mark' || return 1
}

test_todo_branch_name_too_long() {
    # GIVEN 브랜치의 이름이 상한 (200바이트)보다 길다
    todo_case todo_branch_name_too_long
    g switch -q -c "$(printf 'b%.0s' {1..201})"
    # WHEN 부르면
    run todo
    # THEN start이고, 이름은 출력에 없고 branch_reason이 branch_name_unsafe다
    expect_ok start || return 1
    expect "branch is absent (got: $out)" [ -z "$(field branch)" ] || return 1
    expect "branch_reason is branch_name_unsafe (got: $out)" [ "$(field branch_reason)" = branch_name_unsafe ] || return 1
}

test_todo_operation_in_progress() {
    # GIVEN 머지가 진행 중인 저장소 (충돌한 머지)
    todo_case todo_operation_in_progress
    g switch -q -c side
    write_file a.txt $'one\n'
    commit_all 'one'
    g switch -q main
    write_file a.txt $'two\n'
    commit_all 'two'
    g merge -q side > /dev/null 2>&1
    expect "merge is in progress" [ -e "$repo/.git/MERGE_HEAD" ] || return 1
    # WHEN 부르면
    run todo
    # THEN 막지 않고 start다
    expect_ok start || return 1
}

test_todo_issue_directory_symlink() {
    # GIVEN doc/issue가 저장소 밖을 가리키는 심볼릭 링크
    todo_case todo_issue_directory_symlink
    mkdir -p -- "$case_dir/real_issue"
    ln -s -- "$case_dir/real_issue" "$repo/doc/issue"
    # WHEN 부르면
    run todo
    # THEN 막지 않고 start다
    expect_ok start || return 1
}

# todo_symlink_case {이름} {경로} : 그 경로를 저장소 밖을 가리키는 심볼릭 링크로 바꾸면 document_path_symlink다.
todo_symlink_case() {
    # GIVEN 그 경로가 저장소 밖의 같은 것을 가리키는 심볼릭 링크
    todo_case "todo_symlink_$1"
    mv -- "$repo/$2" "$case_dir/real_target"
    ln -s -- "$case_dir/real_target" "$repo/$2"
    # WHEN 부르면
    run todo
    # THEN blocked이다
    expect_blocked document_path_symlink || return 1
}

test_todo_symlink_doc() { todo_symlink_case doc doc; }
test_todo_symlink_doc_readme() { todo_symlink_case doc_readme doc/README.md; }
test_todo_symlink_todo() { todo_symlink_case todo doc/todo; }
test_todo_symlink_todo_readme() { todo_symlink_case todo_readme doc/todo/README.md; }

test_todo_not_repository_root() {
    # GIVEN 저장소의 하위 디렉토리
    todo_case todo_not_repository_root
    # WHEN 거기서 부르면
    run_in "$repo/doc" todo
    # THEN blocked이다
    expect_blocked not_repository_root || return 1
}

test_todo_not_git_repository() {
    # GIVEN git 저장소가 아닌 디렉토리
    case_dir=$work/todo_not_git_repository
    mkdir -p -- "$case_dir/plain"
    run_path=''
    script=$SCRIPT
    # WHEN 거기서 부르면
    run_in "$case_dir/plain" todo
    # THEN blocked이다
    expect_blocked not_git_repository || return 1
}

test_todo_git_missing() {
    # GIVEN git을 찾을 수 없는 환경
    todo_case todo_git_missing
    fake_bin awk head find
    # WHEN 부르면
    run todo
    # THEN blocked이다
    expect_blocked git_missing || return 1
}

test_todo_status_fails() {
    # GIVEN 바뀐 파일을 읽는 git status가 실패한다
    todo_case todo_status_fails
    failing_git status
    # WHEN 부르면
    run todo
    # THEN 바뀐 파일이 없는 것으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

test_todo_directory_unreadable() {
    # GIVEN doc/todo의 목록을 읽을 수 없다
    todo_case todo_directory_unreadable
    chmod 000 "$repo/doc/todo"
    # WHEN 부르면
    run todo
    chmod 755 "$repo/doc/todo"
    # THEN 이름이 없는 것으로 읽지 않고 blocked다
    expect_blocked repository_unreadable || return 1
}

# todo_rules_case {이름} {규칙} : 그 규칙이 없으면 rules_missing이고 없는 규칙이 출력에 있다.
todo_rules_case() {
    # GIVEN 그 규칙이 설치되지 않은 저장소
    todo_case "todo_rules_missing_$1"
    g rm -q -- ".claude/rules/$2"
    commit_all 'Remove a rule'
    # WHEN 부르면
    run todo
    # THEN blocked이고 없는 규칙이 출력에 있다
    expect_blocked rules_missing || return 1
    expect "missing_rules is [\"$2\"] (got: $out)" [ "$(field missing_rules)" = "[\"$2\"]" ] || return 1
}

test_todo_rules_missing_markdown() { todo_rules_case markdown h2/markdown.md; }
test_todo_rules_missing_readme() { todo_rules_case readme h2/readme.md; }

test_todo_without_yq_and_jq() {
    # GIVEN yq와 jq를 찾을 수 없는 환경
    todo_case todo_without_yq_and_jq
    fake_bin $BASE_COMMANDS
    # WHEN 부르면
    run todo
    # THEN 그 까닭으로 막지 않고 start다
    expect_ok start || return 1
    expect "todo_names is the two names (got: $out)" [ "$(field todo_names)" = '["alpha_one","beta2"]' ] || return 1
}

test_todo_ignores_issue_documents() {
    # GIVEN doc/issue가 없는 저장소에서 부른 출력
    todo_case todo_ignores_issue_documents
    run todo
    expect_ok start || return 1
    local before=$out
    # WHEN 이터레이션의 기록이 없는 이슈를 커밋한 뒤 다시 부르면
    write_file doc/issue/README.md $'# Issue\n'
    write_doc doc/issue/7-sample_issue/README.md open
    commit_all 'Issue without record'
    run todo
    # THEN 출력이 같다
    expect_ok start || return 1
    expect "output is unchanged (before: $before, after: $out)" [ "$out" = "$before" ] || return 1
}

test_todo_extra_argument() {
    # GIVEN TODO 스킬을 부를 수 있는 저장소
    todo_case todo_extra_argument
    # WHEN 둘째 인자를 붙여 부르면
    run todo 'some task'
    # THEN 표준 출력이 비었고 종료 코드가 인자가 틀렸을 때의 2다
    expect "exit status is 2 (got $status)" [ "$status" -eq 2 ] || return 1
    expect "stdout is empty (got: $out)" [ -z "$out" ] || return 1
    expect "stderr is one line starting with error: (got: $err)" is_one_error_line "$err" || return 1
}

test_todo_names_in_byte_order() {
    # GIVEN 숫자, _, 영어 소문자가 섞인 이름이 doc/todo 아래에 있다
    todo_case todo_names_in_byte_order
    local name
    for name in b ab a_b a1 _lead 9z; do
        write_file "doc/todo/$name/README.md" $'# Name\n'
    done
    commit_all 'Mixed names'
    # WHEN 부르면
    run todo
    # THEN 이름은 바이트 순서다 (숫자 < _ < 영어 소문자)
    expect_ok start || return 1
    expect "todo_names is in byte order (got: $out)" \
        [ "$(field todo_names)" = '["9z","_lead","a1","a_b","ab","alpha_one","b","beta2"]' ] || return 1
}

test_todo_names_truncated_keeps_first() {
    # GIVEN doc/todo 아래에 꼴이 맞는 이름이 105개 있다 (처음의 둘과 더한 103개)
    todo_case todo_names_truncated_keeps_first
    local i
    for ((i = 100; i < 203; i++)); do
        write_file "doc/todo/name_$i/README.md" $'# Name\n'
    done
    commit_all 'Many names'
    # WHEN 부르면
    run todo
    # THEN 바이트 순서의 앞의 100개가 남는다
    expect_ok start || return 1
    expect "first is alpha_one (got: $out)" jq_true '.todo_names[0] == "alpha_one"' || return 1
    expect "last is name_197 (got: $out)" jq_true '.todo_names[99] == "name_197"' || return 1
    expect "notices has list_truncated with count 5 (got: $out)" \
        jq_true '[.notices[] | select(.code == "list_truncated" and .field == "todo_names" and .count == 5)] | length == 1' || return 1
}

test_todo_globignore() {
    # GIVEN GLOBIGNORE가 쓰인 이름 하나를 가리고, doc/todo 아래에 숨은 이름이 있다.
    #   bash 3.2는 물려받은 GLOBIGNORE를 글롭에 쓰지 않으므로, BASH_ENV에서도 같은 값을 준다
    todo_case todo_globignore
    write_file doc/todo/.hidden_mark $'hidden\n'
    commit_all 'Hidden name'
    printf '%s\n' "GLOBIGNORE='doc/todo/alpha*'" > "$case_dir/bash_env"
    run_env=('GLOBIGNORE=doc/todo/alpha*' "BASH_ENV=$case_dir/bash_env")
    # WHEN 부르면
    run todo
    # THEN 가린 이름도 그대로 나오고, 숨은 이름은 세지 않는다
    expect_ok start || return 1
    expect "todo_names is the two names (got: $out)" [ "$(field todo_names)" = '["alpha_one","beta2"]' ] || return 1
    expect "notices is empty (got: $out)" [ "$(field notices)" = '[]' ] || return 1
}

test_todo_glob_shell_options() {
    # GIVEN BASH_ENV가 글롭과 견주기의 shopt (nullglob, dotglob, nocaseglob, nocasematch)를 켜고,
    #   doc/todo 아래에 숨은 이름과 대문자가 든 이름이 있다
    todo_case todo_glob_shell_options
    write_file doc/todo/.hidden_mark $'hidden\n'
    write_file doc/todo/Upper_mark/README.md $'# Upper\n'
    commit_all 'Hidden and upper case names'
    printf '%s\n' 'shopt -s nullglob dotglob nocaseglob nocasematch' > "$case_dir/bash_env"
    run_env=("BASH_ENV=$case_dir/bash_env")
    # WHEN 부르면
    run todo
    # THEN 그 옵션이 없을 때와 같다. 숨은 이름은 세지 않고, 대문자가 든 이름은 꼴이 맞지 않는 이름으로 센다
    expect_ok start || return 1
    expect "todo_names is the two names (got: $out)" [ "$(field todo_names)" = '["alpha_one","beta2"]' ] || return 1
    expect "notices is one unsafe count of 1 (got: $out)" \
        [ "$(field notices)" = '[{"code":"unsafe_names_skipped","field":"todo_names","count":1}]' ] || return 1
}

test_todo_failglob_empty_directory() {
    # GIVEN BASH_ENV가 failglob을 켜고, doc/todo 아래에 숨은 이름만 있다 (글롭에 맞는 것이 없다)
    todo_case todo_failglob_empty_directory
    g rm -r -q -- doc/todo
    write_file doc/todo/.hidden_mark $'hidden\n'
    commit_all 'Only a hidden name'
    printf '%s\n' 'shopt -s failglob' > "$case_dir/bash_env"
    run_env=("BASH_ENV=$case_dir/bash_env")
    # WHEN 부르면
    run todo
    # THEN 실패하지 않고 start이며 쓰인 이름의 목록이 비었다
    expect_ok start || return 1
    expect "todo_names is empty (got: $out)" [ "$(field todo_names)" = '[]' ] || return 1
}

test_todo_repository_unchanged() {
    # GIVEN 커밋하지 않은 변경, 스테이징한 변경, 다른 브랜치가 있는 저장소
    todo_case todo_repository_unchanged
    g branch side
    write_file notes.txt $'note\n'
    write_file staged.txt $'staged\n'
    g add -- staged.txt
    printf '%s\n' 'edited' >> "$repo/doc/todo/README.md"
    local before
    before=$(repo_snapshot)
    # WHEN 부르면
    run todo
    # THEN 실행하기 전과 파일, 브랜치, 커밋, 인덱스가 같다
    expect_ok start || return 1
    expect "repository is unchanged" [ "$(repo_snapshot)" = "$before" ] || return 1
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
    run_env=()
    "$name"
    report "${name#test_}" "$?"
done

printf '%d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'failed:%s\n' "$failed_names"
    exit 1
fi
exit 0
