#!/bin/bash
# state.sh : 커밋 스킬 (/h2:commit)이 커밋할 수 있는 저장소인지와, 커밋하기 전에 알아야 하는 저장소의 상태를 JSON 객체 하나로 낸다.
#
# 역할
#   일을 끝내는 스크립트가 아니라, 스킬의 판단에 쓸 값을 내는 스크립트다. 커밋하지 않고, 무엇을 할지는 스킬을 부른
#   Claude가 SKILL.md를 따라 정한다. 지금 브랜치의 이름, 바뀐 파일, 바뀐 줄 수, 최근 커밋은 내지 않는다.
#   그것은 스킬이 git 명령의 출력으로 따로 받는다.
#   읽기만 한다. 파일, 브랜치, 커밋, 스테이징, 색인을 바꾸지 않고, 임시 파일을 만들지 않으며, 네트워크로 나가는 명령을 쓰지 않는다.
#   git은 색인을 다시 쓰려고 잠금을 잡지 않게 (GIT_OPTIONAL_LOCKS=0, --no-optional-locks, core.fsmonitor=false) 실행한다.
#   부분 클론에서 없는 객체를 원격에서 받아 오지 (지연 페치) 않게, GIT_NO_LAZY_FETCH=1과 빈 GIT_ALLOW_PROTOCOL로 실행한다.
#   빈 GIT_ALLOW_PROTOCOL은 git이 모든 전송 (file 포함)을 거부하게 하고, 저장소의 설정 (protocol.*.allow)보다 앞선다.
#   GIT_NO_LAZY_FETCH를 모르는 옛 git에서도 전송이 거부되어 받아 오지 못한다. 받아 오지 못한 읽기는 repository_unreadable이 된다.
#   파일의 이름, 브랜치의 이름, 커밋의 제목은 출력에 옮기지 않는다. 출력은 정해진 코드와 true, false뿐이다.
#   프로세스 치환 (< <(…))은 /dev/fd를 쓴다. /dev/fd가 없는 시스템에서는 bash가 임시 디렉토리에 이름 붙은 파이프를 만들 수 있다.
#
# 실행
#   bash state.sh
#   인자를 받지 않는다. 저장소의 어느 디렉토리에서 실행해도 된다 (하위 디렉토리에서도 저장소 전체를 본다).
#   스킬은 스킬을 부를 때 실행되는 명령으로 실행한다 : bash "${CLAUDE_SKILL_DIR}/scripts/state.sh" || echo none
#
# 출력 (한 줄)
#   {"verdict":"start","no_branch":false,"no_commit":false,"operation":"none","conflict":false}
#   {"verdict":"blocked","reason":"not_git_repository"}
#
#   verdict   : start (커밋하는 절차를 시작할 수 있다), blocked (커밋할 수 없다).
#   reason    : blocked일 때만. 그 까닭의 코드.
#               git_missing           - git을 찾을 수 없다.
#               not_git_repository    - git 저장소의 작업 트리 안이 아니다 (.git의 안, 베어 저장소 포함).
#               repository_unreadable - 저장소 안인데 아래 넷의 값을 읽는 git 명령이 실패했다. 실패한 때는 다음과 같다.
#                                       저장소의 루트를 읽지 못했다, HEAD가 가리키는 참조를 읽지 못했다,
#                                       브랜치에서 떨어졌는데 HEAD의 커밋을 읽지 못했다,
#                                       브랜치가 있는데 그것이 가리키는 커밋을 읽지 못했다 (객체가 없다 등),
#                                       진행 중인 작업의 표지의 경로를 읽지 못했다, 색인을 읽지 못했다.
#   아래 넷은 start일 때만 있고, 늘 넷이 모두 있다.
#   no_branch : 어느 브랜치에도 있지 않으면 (detached HEAD) true, 아니면 false.
#   no_commit : HEAD가 가리키는 브랜치가 아직 없으면 true, 아니면 false. 커밋이 하나도 없는 저장소가 그렇고,
#               커밋이 있는 저장소의 고아 브랜치 (git switch --orphan으로 만들고 아직 커밋하지 않은 브랜치)에서도 true다.
#   operation : 진행 중인 git 작업의 코드. 둘 이상이면 앞의 것을 낸다.
#               rebase      - 리베이스 (rebase-merge, 또는 am이 아닌 rebase-apply).
#               am          - git am (rebase-apply/applying이 있는 rebase-apply).
#               merge       - 머지 (MERGE_HEAD).
#               cherry_pick - 체리픽 (CHERRY_PICK_HEAD).
#               revert      - 리버트 (REVERT_HEAD).
#               none        - 없다.
#               표지는 작업 트리마다의 git 디렉토리에서 찾으므로, 연결된 작업 트리 (git worktree)에서는 그 작업 트리의 작업을 본다.
#   conflict  : 색인에 충돌한 채로 남은 파일 (git status --short의 UU, AA, DU 등)이 있으면 true, 아니면 false.
#
# 종료 코드
#   0 : 판정을 냈다. 커밋할 수 없는 상황 (blocked)도 판정이라서 0이다.
#   2 : 인자를 붙여 실행했다. 표준 출력에는 아무것도 내지 않고, 표준 오류에 error: 로 시작하는 한 줄을 낸다.
#   3 : 스크립트가 스스로 실패했다. 표준 출력과 표준 오류는 2와 같다.
#
# 바깥 명령은 git만 쓴다. jq와 yq를 쓰지 않는다. 파일의 이름을 글롭으로 펼치지 않아서 GLOBIGNORE와 shopt의 영향을 받지 않는다.
# bash 3.2에서 돈다.

set -u
# 글자의 범위와 견주기가 실행 환경의 로케일을 타지 않게 한다.
export LC_ALL=C
# cd가 CDPATH를 따라 다른 디렉토리로 가지 않게 한다.
unset CDPATH

# 바깥 명령의 오류 글은 저장소의 절대 경로를 싣는다. 그래서 표준 오류를 버리고, 스크립트의 메시지만 표준 오류였던 fd 3으로 낸다.
# 이 줄 뒤로는 스크립트 자신의 오류 (set -u가 잡은 변수 등)도 보이지 않는다. 고칠 때는 이 줄을 잠시 빼고 돌린다.
exec 3>&2 2> /dev/null

# git이 저장소를 바꾸지 않게 한다. 선택적인 잠금 (색인의 갱신)을 하지 않고, 프롬프트를 띄우지 않는다.
export GIT_OPTIONAL_LOCKS=0
export GIT_TERMINAL_PROMPT=0
# git이 네트워크로 나가지 않게 한다. 부분 클론의 지연 페치를 끄고, 모든 전송을 거부한다 (빈 목록은 허락하는 전송이 없다는 뜻이다).
export GIT_NO_LAZY_FETCH=1
export GIT_ALLOW_PROTOCOL=''

# usage {메시지} : 인자가 틀렸다. 표준 출력에 아무것도 내지 않고 끝낸다.
usage() {
    printf 'error: %s\n' "$1" >&3
    exit 2
}

# internal_error : 스크립트가 스스로 실패했다. 표준 출력에 아무것도 내지 않고 끝낸다.
internal_error() {
    printf 'error: %s\n' 'internal failure' >&3
    exit 3
}

# blocked {코드} : blocked를 내고 끝낸다.
blocked() {
    printf '{"verdict":"blocked","reason":"%s"}\n' "$1" || internal_error
    exit 0
}

# g {인자...} : 저장소를 바꾸지 않게 git을 실행한다.
g() {
    git --no-pager --no-optional-locks -c core.fsmonitor=false "$@"
}

# git_path_exists {git 디렉토리 안의 이름} : 작업 트리마다의 git 디렉토리에 그 이름의 파일이나 디렉토리가 있으면 0을 돌려준다.
# 경로를 읽지 못하면 repository_unreadable로 끝낸다. git은 경로를 지금 디렉토리 (저장소의 루트)에서 시작하는 경로나 절대 경로로 낸다.
git_path_exists() {
    local path
    path=$(g rev-parse --git-path "$1") || blocked repository_unreadable
    [ -n "$path" ] || blocked repository_unreadable
    [ -e "$path" ]
}

if [ "$#" -ne 0 ]; then
    usage 'no arguments are accepted'
fi

# ============================================================
# 1. 저장소
# ============================================================

if ! command -v git > /dev/null; then
    blocked git_missing
fi
inside=$(g rev-parse --is-inside-work-tree) || blocked not_git_repository
if [ "$inside" != true ]; then
    blocked not_git_repository
fi

# 저장소의 루트로 옮겨 간다. 하위 디렉토리에서 실행해도 색인 전체와 표지를 같은 기준으로 읽게 하려는 것이다.
# --show-cdup은 ../ 를 이은 글이고, 루트에서는 빈 글이다. 물리적인 경로로 올라간다 (git도 그렇게 센다).
cdup=$(g rev-parse --show-cdup) || blocked repository_unreadable
if [ -n "$cdup" ]; then
    cd -P -- "$cdup" || blocked repository_unreadable
fi

# ============================================================
# 2. 브랜치
# ============================================================
# git symbolic-ref --quiet HEAD는 브랜치에 있으면 0, 떨어져 있으면 1, 그 밖의 실패는 다른 코드로 끝난다.
# 브랜치의 이름 (head_ref)은 3에서 참조를 읽는 데만 쓰고 출력에 옮기지 않는다.

head_ref=$(g symbolic-ref --quiet HEAD)
case $? in
    0) no_branch=false ;;
    1)
        no_branch=true
        head_ref=''
        ;;
    *) blocked repository_unreadable ;;
esac

# ============================================================
# 3. 커밋
# ============================================================
# HEAD가 커밋을 가리키면 커밋이 있다. 가리키지 못할 때 커밋이 없는 저장소로 보는 것은, HEAD가 브랜치를 가리키고
# 그 브랜치의 참조가 아직 없을 때뿐이다. 참조는 있는데 커밋을 읽지 못하면 (객체가 없다 등) 읽지 못한 것이다.

if g rev-parse --verify --quiet 'HEAD^{commit}' > /dev/null; then
    no_commit=false
elif [ "$no_branch" = true ]; then
    blocked repository_unreadable
elif g rev-parse --verify --quiet "$head_ref" > /dev/null; then
    blocked repository_unreadable
else
    no_commit=true
fi

# ============================================================
# 4. 진행 중인 git의 작업
# ============================================================
# git status가 진행 중이라고 알리는 작업의 표지를 차례로 본다. 리베이스가 안에서 머지와 체리픽을 쓰므로 리베이스를 먼저 본다.

if git_path_exists rebase-merge; then
    operation=rebase
elif git_path_exists rebase-apply; then
    if git_path_exists rebase-apply/applying; then
        operation=am
    else
        operation=rebase
    fi
elif git_path_exists MERGE_HEAD; then
    operation=merge
elif git_path_exists CHERRY_PICK_HEAD; then
    operation=cherry_pick
elif git_path_exists REVERT_HEAD; then
    operation=revert
else
    operation=none
fi

# ============================================================
# 5. 충돌한 파일
# ============================================================
# 색인의 충돌한 항목 (stage가 1 ~ 3인 것)을 NUL로 끊어 읽는다. 이름에 줄바꿈이 있어도 한 항목이고, 이름은 세기만 한다.
# 명령이 성공하면 끝에 표지 #ok를 더해, 표지가 없으면 읽지 못한 것으로 본다. 항목은 "모드 객체 stage<탭>경로"라서 표지와 섞이지 않는다.
# 저장소의 루트에서 실행하므로 경로를 거르지 않고 색인 전체를 읽는다.

conflict=false
index_ok=no
while IFS= read -r -d '' entry; do
    if [ "$entry" = '#ok' ]; then
        index_ok=yes
    else
        conflict=true
    fi
done < <(g ls-files --unmerged -z && printf '#ok\0')
if [ "$index_ok" != yes ]; then
    blocked repository_unreadable
fi

# ============================================================
# 출력
# ============================================================

printf '{"verdict":"start","no_branch":%s,"no_commit":%s,"operation":"%s","conflict":%s}\n' \
    "$no_branch" "$no_commit" "$operation" "$conflict" || internal_error
exit 0
