#!/bin/bash
# state_test.sh : state.sh의 테스트.
#
# 역할
#   이 스크립트만으로 검사가 완결된다. 모든 경우가 통과하면 0으로, 하나라도 실패하면 1로 끝난다.
#   경우마다 PASS나 FAIL과 경우의 이름을 영어로 찍고, 실패하면 어느 기대가 어긋났는지 덧붙인다.
#
# 실행
#   bash h2/skills/commit/scripts/state_test.sh
#   어느 디렉토리에서 실행해도 스스로 레포지토리의 루트로 옮겨 간다.
#   git만 있으면 된다. 출력은 기대하는 JSON의 글과 바이트까지 견주므로 jq를 쓰지 않는다.
#
# 픽스처
#   경우마다 mktemp -d로 만든 디렉토리 아래에 임시 git 저장소 (repo)를 새로 만든다. 이 레포지토리는 읽지도 쓰지도 않는다.
#   임시 저장소는 지어낸 사용자 이름과 이메일로 커밋하고, 전역 설정과 시스템 설정을 읽지 않는다 (GIT_CONFIG_GLOBAL, GIT_CONFIG_NOSYSTEM).
#   HOME도 임시 디렉토리로 둔다. 끝날 때 trap으로 모두 지운다.
#
# 경우는 함수 하나 (test_로 시작)다. 경우마다 # GIVEN, # WHEN, # THEN 주석으로 나눈다.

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

# 레포지토리의 루트로 옮겨 간다. 이 파일은 {루트}/h2/skills/commit/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    cd -- "${BASH_SOURCE[0]%/*}/../../../.." || exit 1
else
    cd -- ../../../.. || exit 1
fi
readonly SCRIPT=$PWD/h2/skills/commit/scripts/state.sh

# 스킬이 스크립트를 실행하는 줄. SKILL.md에 그대로 쓸 줄이고, Claude Code가 ${CLAUDE_SKILL_DIR}을 스킬의 디렉토리로 바꿔 실행한다.
# 테스트는 그 바꾸기를 흉내 내어 ${CLAUDE_SKILL_DIR}을 경우의 디렉토리로 바꾼 뒤 bash -c로 실행한다.
readonly SKILL_LINE='bash "${CLAUDE_SKILL_DIR}/scripts/state.sh" || echo none'
readonly FALLBACK=none

# 테스트를 실행하는 bash와 git의 절대 경로. PATH를 줄인 경우에도 이것으로 실행한다.
readonly BASH_BIN=$BASH
GIT_BIN=$(command -v git) || exit 1
readonly GIT_BIN

work=$(mktemp -d) || exit 1
# 경로가 비면 아래의 git -C와 cd가 이 레포지토리에서 돈다. 절대 경로가 아니면 끝낸다.
if [[ $work != /?* ]]; then
    exit 1
fi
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
# 에디터를 띄우지 않는다 (머지, 리버트, 리베이스의 메시지).
export GIT_EDITOR=true
export GIT_SEQUENCE_EDITOR=true
# 임시 디렉토리 위에 있는 저장소를 찾지 않게 한다.
export GIT_CEILING_DIRECTORIES=$work

# 기대하는 출력.
readonly START_CLEAN='{"verdict":"start","no_branch":false,"no_commit":false,"operation":"none","conflict":false}'
readonly BLOCKED_NOT_GIT='{"verdict":"blocked","reason":"not_git_repository"}'
readonly BLOCKED_GIT_MISSING='{"verdict":"blocked","reason":"git_missing"}'
readonly BLOCKED_UNREADABLE='{"verdict":"blocked","reason":"repository_unreadable"}'

# ============================================================
# 도구
# ============================================================

# 지금 경우의 자리. new_case가 정한다.
case_dir=''
repo=''
# 스크립트를 실행할 디렉토리. 비어 있으면 repo다.
run_dir=''
# 스크립트를 실행할 때의 PATH. 비어 있으면 테스트의 PATH를 그대로 쓴다.
run_path=''
# 마지막 실행의 결과.
status=0
out=''
# 실패한 기대. 경우의 함수가 1을 돌려줄 때 찍는다.
reason=''

# abort {메시지} : 픽스처를 만들지 못했다. 이 레포지토리에서 git이 돌지 않게 테스트 전체를 끝낸다.
abort() {
    printf 'ABORT %s\n' "$1"
    exit 1
}

# require_repo : 지금 경우의 저장소가 임시 디렉토리 안의 경로인지 본다. 아니면 테스트 전체를 끝낸다.
# repo가 비면 git -C ""와 cd ""가 이 레포지토리에서 커밋, 머지, 리베이스를 실행하므로, 저장소를 쓰는 도구는 모두 이것을 먼저 부른다.
# 명령 치환 ($(…)) 안에서는 exit가 테스트를 끝내지 못하므로, 치환에 쓰기 전에 밖에서 부른다.
require_repo() {
    case $repo in
        "$work"/case.?*/repo) ;;
        *) abort 'repository path is not in the work directory' ;;
    esac
    if ! [ -d "$repo/.git" ]; then
        abort 'repository is missing'
    fi
}

# g {인자...} : 지금 경우의 저장소에서 git을 실행한다. 출력은 버린다 (픽스처를 만드는 데만 쓴다).
g() {
    require_repo
    git -C "$repo" "$@" > /dev/null 2>&1
}

# new_case : 경우의 디렉토리와 빈 저장소를 새로 만든다. 브랜치는 main이다. 만들지 못하면 테스트 전체를 끝낸다.
new_case() {
    case_dir=$(mktemp -d "$work/case.XXXXXX") || abort 'mktemp failed'
    repo=$case_dir/repo
    run_dir=''
    run_path=''
    mkdir -p -- "$repo" || abort 'mkdir failed'
    git -C "$repo" init -q -b main > /dev/null 2>&1 || abort 'git init failed'
    require_repo
}

# write_file {저장소 안의 경로} {내용} : 파일을 printf '%s'로 쓴다.
write_file() {
    require_repo
    mkdir -p -- "$repo/$(dirname -- "$1")"
    printf '%s' "$2" > "$repo/$1"
}

# commit_file {경로} {내용} {메시지} : 파일을 쓰고 커밋한다.
commit_file() {
    write_file "$1" "$2"
    g add -- "$1"
    g commit -q -m "$3"
}

# new_repo_with_commit : 커밋 하나가 있는 저장소를 만든다.
new_repo_with_commit() {
    new_case
    commit_file a.txt $'base\n' 'base'
}

# make_conflict_branches : a.txt를 서로 다르게 고친 브랜치 둘 (main, other)을 만든다. main에 있는 채로 끝난다.
make_conflict_branches() {
    new_repo_with_commit
    g switch -q -c other
    commit_file a.txt $'other\n' 'other change'
    g switch -q main
    commit_file a.txt $'main\n' 'main change'
}

# run {인자...} : 스크립트를 run_dir (없으면 repo)에서 실행해 out과 status에 둔다. 표준 오류는 버린다.
run() {
    require_repo
    local dir=${run_dir:-$repo}
    if [ -n "$run_path" ]; then
        out=$(cd -- "$dir" && PATH=$run_path "$BASH_BIN" "$SCRIPT" "$@" 2> /dev/null)
    else
        out=$(cd -- "$dir" && "$BASH_BIN" "$SCRIPT" "$@" 2> /dev/null)
    fi
    status=$?
}

# expect_output {기대하는 출력} : 종료 코드가 0이고 출력이 기대와 같은지 본다.
expect_output() {
    if [ "$status" -ne 0 ]; then
        reason="exit status $status"
        return 1
    fi
    if [ "$out" != "$1" ]; then
        reason="output: $out"
        return 1
    fi
    return 0
}

# start_with {no_branch} {no_commit} {operation} {conflict} : start의 기대하는 출력을 지어 낸다.
start_with() {
    printf '{"verdict":"start","no_branch":%s,"no_commit":%s,"operation":"%s","conflict":%s}' "$1" "$2" "$3" "$4"
}

# snapshot : 저장소의 모든 파일 (.git 아래 포함)의 경로와 체크섬, 참조, HEAD, 색인의 항목을 한 덩어리로 낸다.
snapshot() {
    require_repo
    (
        cd -- "$repo" || exit 1
        find . -print0 | sort -z | xargs -0 cksum 2> /dev/null
        git for-each-ref --format='%(refname) %(objectname)'
        git symbolic-ref --quiet HEAD
        git rev-parse --verify --quiet HEAD
        git ls-files -s -z
    )
}

# age_all : 저장소의 모든 파일과 디렉토리의 수정 시각을 2000년으로 돌린다. 그 뒤에 쓴 것을 -newer로 찾으려는 것이다.
# 작업 트리의 파일도 시각이 바뀌어 색인의 stat 정보와 어긋나므로, git status 같은 명령은 색인을 다시 쓰고 싶어 하는 상태가 된다.
age_all() {
    require_repo
    find "$repo" -exec touch -h -t 200001010000 {} + 2> /dev/null
}

# ============================================================
# 경우
# ============================================================

test_clean_repository_starts() {
    # GIVEN 커밋이 있고 main 브랜치에 있는 저장소
    new_repo_with_commit
    # WHEN 저장소의 루트에서 실행하면
    run
    # THEN start이고 넷이 모두 해당 없음이다
    expect_output "$START_CLEAN"
}

test_subdirectory_gives_same_verdict() {
    # GIVEN 커밋이 있는 저장소의 하위 디렉토리
    new_repo_with_commit
    commit_file sub/dir/b.txt $'b\n' 'add sub'
    run_dir=$repo/sub/dir
    # WHEN 하위 디렉토리에서 실행하면
    run
    # THEN 루트와 같은 판정이다
    expect_output "$START_CLEAN"
}

test_subdirectory_sees_merge_and_conflict_of_whole_repository() {
    # GIVEN 충돌한 머지가 진행 중이고, 충돌한 파일 (루트의 a.txt)이 실행하는 디렉토리 밖에 있는 저장소
    make_conflict_branches
    commit_file sub/b.txt $'b\n' 'add sub'
    g merge other
    run_dir=$repo/sub
    # WHEN 하위 디렉토리에서 실행하면
    run
    # THEN 머지와 충돌을 본다
    expect_output "$(start_with false false merge true)"
}

test_not_git_repository_is_blocked() {
    # GIVEN git 저장소가 아닌 디렉토리
    new_case
    run_dir=$case_dir/plain
    mkdir -p -- "$run_dir"
    # WHEN 실행하면
    run
    # THEN blocked이고 저장소가 아니라는 코드다
    expect_output "$BLOCKED_NOT_GIT"
}

test_inside_git_directory_is_blocked() {
    # GIVEN 작업 트리가 아닌 곳 (.git의 안)
    new_repo_with_commit
    run_dir=$repo/.git
    # WHEN 실행하면
    run
    # THEN 커밋할 작업 트리가 없으므로 저장소가 아니라는 코드다
    expect_output "$BLOCKED_NOT_GIT"
}

test_git_missing_is_blocked() {
    # GIVEN git을 찾을 수 없는 PATH
    new_repo_with_commit
    run_path=$case_dir/empty_bin
    mkdir -p -- "$run_path"
    # WHEN 실행하면
    run
    # THEN blocked이고 git이 없다는 코드다
    expect_output "$BLOCKED_GIT_MISSING"
}

test_repository_without_commit_starts_with_no_commit() {
    # GIVEN 커밋이 하나도 없고 추적하지 않는 파일과 스테이징한 파일이 있는 저장소
    new_case
    write_file staged.txt $'staged\n'
    g add -- staged.txt
    write_file untracked.txt $'untracked\n'
    # WHEN 실행하면
    run
    # THEN start이고 커밋이 없다는 값이 있다. 브랜치는 있다 (main을 가리킨다)
    expect_output "$(start_with false true none false)"
}

test_detached_head_starts_with_no_branch() {
    # GIVEN 어느 브랜치에도 있지 않은 저장소
    new_repo_with_commit
    g switch -q --detach HEAD
    # WHEN 실행하면
    run
    # THEN start이고 브랜치가 없다는 값이 있다
    expect_output "$(start_with true false none false)"
}

test_conflicted_merge_is_reported() {
    # GIVEN 충돌한 머지가 진행 중인 저장소
    make_conflict_branches
    g merge other
    # WHEN 실행하면
    run
    # THEN 머지와 충돌을 말한다
    expect_output "$(start_with false false merge true)"
}

test_merge_without_conflict_is_reported() {
    # GIVEN 충돌 없이 커밋하지 않고 멈춘 머지가 진행 중인 저장소
    new_repo_with_commit
    g switch -q -c other
    commit_file b.txt $'b\n' 'other change'
    g switch -q main
    commit_file c.txt $'c\n' 'main change'
    g merge --no-commit --no-ff other
    # WHEN 실행하면
    run
    # THEN 머지를 말하고 충돌은 없다
    expect_output "$(start_with false false merge false)"
}

test_conflicted_rebase_is_reported() {
    # GIVEN 충돌한 리베이스가 진행 중인 저장소
    make_conflict_branches
    g switch -q other
    g rebase main
    # WHEN 실행하면
    run
    # THEN 리베이스와 충돌을 말한다. 리베이스는 브랜치에서 떨어진 채로 진행한다
    expect_output "$(start_with true false rebase true)"
}

test_rebase_stopped_without_conflict_is_reported() {
    # GIVEN 충돌 없이 멈춘 리베이스 (실패한 exec)가 진행 중인 저장소
    new_repo_with_commit
    commit_file b.txt $'b\n' 'second'
    g rebase -x false HEAD~1
    # WHEN 실행하면
    run
    # THEN 리베이스를 말하고 충돌은 없다
    expect_output "$(start_with true false rebase false)"
}

test_apply_backend_rebase_is_reported() {
    # GIVEN 충돌한 리베이스 (apply 백엔드, rebase-apply)가 진행 중인 저장소
    make_conflict_branches
    g switch -q other
    g rebase --apply main
    # WHEN 실행하면
    run
    # THEN 리베이스와 충돌을 말한다
    expect_output "$(start_with true false rebase true)"
}

test_am_is_reported() {
    # GIVEN 패치를 붙이다 멈춘 git am이 진행 중인 저장소
    make_conflict_branches
    require_repo
    git -C "$repo" format-patch -1 --stdout other > "$case_dir/other.patch" 2> /dev/null
    g am -- "$case_dir/other.patch"
    # WHEN 실행하면
    run
    # THEN am을 말한다. am은 색인에 충돌을 남기지 않는다
    expect_output "$(start_with false false am false)"
}

test_conflicted_cherry_pick_is_reported() {
    # GIVEN 충돌한 체리픽이 진행 중인 저장소
    make_conflict_branches
    g cherry-pick other
    # WHEN 실행하면
    run
    # THEN 체리픽과 충돌을 말한다
    expect_output "$(start_with false false cherry_pick true)"
}

test_conflicted_revert_is_reported() {
    # GIVEN 충돌한 리버트가 진행 중인 저장소
    new_repo_with_commit
    commit_file a.txt $'second\n' 'second'
    commit_file a.txt $'third\n' 'third'
    g revert HEAD~1
    # WHEN 실행하면
    run
    # THEN 리버트와 충돌을 말한다
    expect_output "$(start_with false false revert true)"
}

test_merge_in_linked_worktree_is_reported() {
    # GIVEN 연결된 작업 트리에서 충돌한 머지가 진행 중이고, 주 작업 트리는 깨끗한 저장소
    make_conflict_branches
    g branch side main
    g worktree add -q "$case_dir/linked" side
    git -C "$case_dir/linked" merge other > /dev/null 2>&1
    # WHEN 연결된 작업 트리에서 실행하면
    run_dir=$case_dir/linked
    run
    # THEN 머지와 충돌을 말한다
    expect_output "$(start_with false false merge true)" || return 1
    # WHEN 주 작업 트리에서 실행하면
    run_dir=$repo
    run
    # THEN 연결된 작업 트리의 머지를 주 작업 트리의 것으로 보지 않는다
    expect_output "$START_CLEAN"
}

test_conflict_left_after_operation_is_reported() {
    # GIVEN 진행 중인 작업은 없는데 충돌한 파일이 남은 저장소 (git checkout -m으로 남긴 충돌)
    make_conflict_branches
    write_file a.txt $'local\n'
    g checkout -q -m other
    # WHEN 실행하면
    run
    # THEN 충돌이 있다는 값이 있고 진행 중인 작업은 없다
    expect_output "$(start_with false false none true)"
}

test_orphan_branch_starts_with_no_commit() {
    # GIVEN 커밋이 있는 저장소에서 고아 브랜치로 옮겨 가 아직 커밋하지 않은 상태
    new_repo_with_commit
    g switch -q --orphan fresh
    # WHEN 실행하면
    run
    # THEN 브랜치는 있고 커밋이 없다는 값이 있다 (HEAD가 가리키는 브랜치가 아직 없다)
    expect_output "$(start_with false true none false)"
}

# write_marker_command {경로} {표지의 경로} : 실행되면 표지 파일을 만드는 셸 스크립트를 쓴다.
write_marker_command() {
    printf '#!/bin/sh\n: > "%s"\nexit 0\n' "$2" > "$1"
    chmod +x "$1"
}

test_hostile_config_runs_no_command() {
    # GIVEN 저장소의 설정이 fsmonitor (core.fsmonitor)와 훅 (core.hooksPath)으로 표지 파일을 만드는 명령을 가리키고,
    #       파일의 시각을 되돌려 git status 같은 명령이 색인을 다시 읽고 쓰고 싶어 하는 저장소. 표지는 경우의 디렉토리 안에만 만든다
    local fsmonitor_marker hook_marker hook
    new_repo_with_commit
    fsmonitor_marker=$case_dir/fsmonitor_marker
    hook_marker=$case_dir/hook_marker
    mkdir -p -- "$case_dir/hooks"
    write_marker_command "$case_dir/fsmonitor.sh" "$fsmonitor_marker"
    for hook in pre-commit prepare-commit-msg commit-msg post-commit post-checkout post-merge post-rewrite \
        post-index-change reference-transaction pre-auto-gc; do
        write_marker_command "$case_dir/hooks/$hook" "$hook_marker"
    done
    write_file a.txt $'changed\n'
    g config core.fsmonitor "$case_dir/fsmonitor.sh"
    g config core.hooksPath "$case_dir/hooks"
    age_all
    # WHEN 루트에서 실행하면
    run
    # THEN 판정은 같고 어느 표지도 생기지 않는다
    expect_output "$START_CLEAN" || return 1
    if [ -e "$fsmonitor_marker" ] || [ -e "$hook_marker" ]; then
        reason='a configured command ran'
        return 1
    fi
    # THEN (픽스처의 확인) 같은 설정에서 git status와 커밋은 그 명령을 실행한다. 실행하지 않으면 이 경우는 아무것도 보지 못한 것이다
    g status
    g commit -q --allow-empty -m 'fixture check'
    if ! [ -e "$fsmonitor_marker" ] || ! [ -e "$hook_marker" ]; then
        reason='fixture does not trigger the configured commands'
        return 1
    fi
}

test_unusual_names_are_not_in_output() {
    # GIVEN 이름에 공백, 한글, 따옴표, 줄바꿈이 든 파일 (커밋한 것, 바뀐 것, 추적하지 않는 것)과 한글이 든 브랜치가 있는 저장소
    local names name
    names=("space name.txt" "한글 파일.txt" "quote\"double.txt" "quote'single.txt" $'line\nbreak.txt')
    new_repo_with_commit
    g switch -q -c '브랜치/한글'
    for name in "${names[@]}"; do
        commit_file "committed $name" $'x\n' "commit $name"
        write_file "committed $name" $'changed\n'
        write_file "untracked $name" $'y\n'
    done
    # WHEN 실행하면
    run
    # THEN 출력은 JSON 객체 하나 (기대하는 글과 같다)이고 이름은 출력에 없다
    expect_output "$START_CLEAN" || return 1
    for name in "${names[@]}" '브랜치' '한글'; do
        case $out in
            *"$name"*)
                reason="name in output: $name"
                return 1
                ;;
        esac
    done
}

test_argument_is_rejected() {
    # GIVEN 커밋이 있는 저장소
    new_repo_with_commit
    local arg
    for arg in 'x' '' '--help'; do
        # WHEN 인자를 붙여 실행하면
        run "$arg"
        # THEN 표준 출력에 아무것도 없고 종료 코드가 0이 아니다
        if [ "$status" -eq 0 ] || [ -n "$out" ]; then
            reason="argument '$arg': exit status $status, output: $out"
            return 1
        fi
    done
}

test_repository_is_unchanged_after_run() {
    # GIVEN 스테이징한 변경, 스테이징하지 않은 변경, 추적하지 않는 파일, 충돌한 머지가 있고
    #       모든 파일의 시각을 되돌려 색인의 stat 정보가 작업 트리와 어긋난 저장소
    local before after marker newer
    make_conflict_branches
    commit_file sub/tracked.txt $'t\n' 'tracked'
    g merge other
    write_file sub/tracked.txt $'changed\n'
    write_file staged.txt $'s\n'
    g add -- staged.txt
    write_file untracked.txt $'u\n'
    age_all
    marker=$case_dir/marker
    touch -- "$marker"
    before=$(snapshot)
    # WHEN 루트와 하위 디렉토리에서 실행하면
    run
    expect_output "$(start_with false false merge true)" || return 1
    run_dir=$repo/sub
    run
    expect_output "$(start_with false false merge true)" || return 1
    # THEN 파일, 브랜치, 커밋, 스테이징이 실행하기 전과 같고, 수정 시각이 바뀐 것도 없다
    after=$(snapshot)
    if [ "$before" != "$after" ]; then
        reason='snapshot differs'
        return 1
    fi
    newer=$(find "$repo" -newer "$marker" -print)
    if [ -n "$newer" ]; then
        reason='something was written in the repository'
        return 1
    fi
}

test_same_output_without_jq_and_yq() {
    # GIVEN git만 있고 jq와 yq를 찾을 수 없는 PATH, 충돌한 머지가 진행 중인 저장소
    make_conflict_branches
    g merge other
    run_path=$case_dir/git_only_bin
    mkdir -p -- "$run_path"
    ln -s -- "$GIT_BIN" "$run_path/git"
    if PATH=$run_path command -v jq > /dev/null || PATH=$run_path command -v yq > /dev/null; then
        reason='jq or yq is still found'
        return 1
    fi
    # WHEN 실행하면
    run
    # THEN PATH를 줄이지 않았을 때와 같은 출력이다
    expect_output "$(start_with false false merge true)"
}

test_unreadable_head_is_blocked() {
    # GIVEN 브랜치가 가리키는 커밋의 객체가 없는 저장소
    local head object
    new_repo_with_commit
    require_repo
    head=$(git -C "$repo" rev-parse HEAD)
    object=$repo/.git/objects/${head:0:2}/${head:2}
    chmod u+w -- "$object" 2> /dev/null
    rm -f -- "$object"
    # WHEN 실행하면
    run
    # THEN 커밋이 없는 저장소로 보지 않고, 읽지 못했다는 코드다
    expect_output "$BLOCKED_UNREADABLE"
}

test_corrupt_index_is_blocked() {
    # GIVEN 색인이 깨진 저장소
    new_repo_with_commit
    printf 'broken' > "$repo/.git/index"
    # WHEN 실행하면
    run
    # THEN 충돌을 읽지 못했으므로 읽지 못했다는 코드다
    expect_output "$BLOCKED_UNREADABLE"
}

# run_skill_line {스킬의 디렉토리} : 스킬의 줄을 ${CLAUDE_SKILL_DIR}을 바꿔 실행해 out과 status에 둔다.
run_skill_line() {
    local line=${SKILL_LINE//'${CLAUDE_SKILL_DIR}'/$1}
    require_repo
    out=$(cd -- "$repo" && "$BASH_BIN" -c "$line" 2> /dev/null)
    status=$?
}

test_skill_line_gives_json() {
    # GIVEN 스크립트가 든 스킬의 디렉토리와 커밋이 있는 저장소
    new_repo_with_commit
    mkdir -p -- "$case_dir/skill/scripts"
    cp -- "$SCRIPT" "$case_dir/skill/scripts/state.sh"
    # WHEN 스킬의 줄을 실행하면
    run_skill_line "$case_dir/skill"
    # THEN 스크립트의 출력이 그대로 나온다
    expect_output "$START_CLEAN"
}

test_skill_line_without_script_gives_fallback() {
    # GIVEN 스크립트가 없는 스킬의 디렉토리
    new_repo_with_commit
    mkdir -p -- "$case_dir/skill"
    # WHEN 스킬의 줄을 실행하면
    run_skill_line "$case_dir/skill"
    # THEN 종료 코드가 0이고 실패할 때의 값이 나온다
    expect_output "$FALLBACK"
}

test_skill_line_with_failing_script_gives_fallback() {
    # GIVEN 스크립트가 0이 아닌 코드로 끝나는 스킬의 디렉토리
    new_repo_with_commit
    mkdir -p -- "$case_dir/skill/scripts"
    printf 'exit 3\n' > "$case_dir/skill/scripts/state.sh"
    # WHEN 스킬의 줄을 실행하면
    run_skill_line "$case_dir/skill"
    # THEN 종료 코드가 0이고 실패할 때의 값이 나온다
    expect_output "$FALLBACK"
}

# ============================================================
# 실행
# ============================================================

failed=0
for test_name in $(compgen -A function test_); do
    reason=''
    if "$test_name"; then
        printf 'PASS %s\n' "$test_name"
    else
        printf 'FAIL %s: %s\n' "$test_name" "$reason"
        failed=1
    fi
done
exit "$failed"
