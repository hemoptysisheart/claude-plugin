#!/bin/bash
# overwrite.sh : 플러그인이 관리하는 지침의 원문 하나를 프로젝트의 디렉토리의 CLAUDE.md에 구역으로 반영한다.
#
# 목적
#   원문 {플러그인의 루트}/instruction/{경로}/CLAUDE.md를 대상 {프로젝트의 루트}/{경로}/CLAUDE.md 안의 구역에 반영한다.
#   구역은 한 줄짜리 HTML 주석 표식 둘 (여는 표식과 닫는 표식)로 감싼 부분이다.
#     <!-- h2:instruction begin plugin="{플러그인}" path="{경로}" version="{버전}" sha256="{원문의 SHA-256}" -->
#     (빈 줄)
#     {원문}
#     (빈 줄)
#     <!-- h2:instruction end plugin="{플러그인}" path="{경로}" -->
#   구역 밖의 바이트는 읽은 그대로 두고, 구역만 더하거나 바꾼다.
#   할 일은 세 해시 (지금 원문, 여는 표식에 적힌 것, 지금 구역의 글)를 견주어 정한다.
#
# 역할
#   이 스크립트만으로 원문 하나를 반영하는 일이 완결된다. 인자와 자리의 검사, 표식의 파싱, 해시의 판정, 쓰기를 모두 여기서 한다.
#   스킬 /h2:instruction_overwrite는 인자를 넘기고 출력을 사용자에게 전할 뿐이다.
#   스킬이 이미 가린 인자도 여기서 다시 가린다. 모델이 검사를 건너뛰어도 정해진 자리 밖에는 쓰지 않게 하려는 것이다.
#
# 인자
#   bash overwrite.sh [--write | --replace-modified | --diff | --compare] {플러그인의 루트} {프로젝트의 루트} {플러그인} {경로}
#   플래그는 맨 앞에 하나만 받는다. 둘 이상이면 거부한다. 없으면 검사와 계산만 하고 아무것도 쓰지 않는다.
#   플래그가 없으면 대상을 쓸 수 없고 결과가 unchanged가 아닐 때 멈춘다 (반영을 승낙한 뒤에야 거부되지 않게 미리 알린다).
#     --write            : 결과가 created, added, updated면 쓴다. modified면 쓰지 않는다.
#     --replace-modified : --write가 쓰는 경우에 더해, modified일 때도 구역을 원문으로 바꾼다.
#     --diff             : 구역의 글과 원문의 차이를 diff -u의 꼴로 찍고 아무것도 쓰지 않는다.
#     --compare          : 플래그가 없을 때와 같은 검사를 거쳐 같은 줄을 내고, 구역의 글의 숨은 글자의 수를 더 낸다.
#                          대상을 쓸 수 있는지는 보지 않고 아무것도 쓰지 않는다. /h2:instruction_diff가 견주려고 부른다.
#   플러그인의 루트 : 원문이 든 플러그인의 디렉토리. /로 시작한다.
#   프로젝트의 루트 : 지침을 반영할 프로젝트의 디렉토리. /로 시작하고, 홈 디렉토리도 그 조상도 아니다.
#   플러그인        : 플러그인의 이름. 예 : h2
#   경로            : instruction/ 아래의 디렉토리 경로이자 프로젝트의 루트 아래의 디렉토리 경로. 예 : doc/adr
#
# 출력
#   플래그가 없거나 --write, --replace-modified, --compare면 성공한 때 표준 출력에 "{이름}: {값}"의 줄을 이 차례로 적는다.
#     result: created | added | updated | replaced        (쓴 때)
#             unchanged | modified                        (쓰지 않은 때)
#             check-created | check-added | check-updated (플래그 없이나 --compare로 돌려 쓰지 않은 때)
#     target: {경로}/CLAUDE.md                            (프로젝트의 루트에서 본 대상)
#     directory: existing | created                       (대상의 디렉토리가 있었다 | 새로 만들었거나 만들 것이다)
#     version: {플러그인의 버전 또는 unknown}
#     sha256: {원문의 SHA-256}
#     recorded-version: {표식의 버전 또는 none}
#     recorded-sha256: {표식의 해시 또는 none}
#     region-sha256: {지금 구역의 글의 해시 또는 none}
#     source-changed: yes | no | none                     (원문의 해시가 표식의 해시와 다르다 | 같다 | 구역이 없다)
#     lines: {원문의 줄 수}
#     hidden-chars: {원문에 든 눈에 보이지 않는 글자의 수}
#     comment-lines: {원문에서 <!--가 든 줄의 수}
#     import-lines: {원문에서 줄의 처음이나 공백 뒤에 @가 있는 줄의 수}
#     other-regions: {대상에 있는 이 플러그인의 구역 가운데 경로가 다른 것의 수}
#     target-chars: {쓴 뒤의 대상의 글자 수. 쓰지 않았으면 썼을 때의 글자 수}
#     region-hidden-chars: {지금 구역의 글에 든 눈에 보이지 않는 글자의 수 또는 none} (--compare일 때만. hidden-chars와 같은 범위로 센다)
#   --compare의 줄은 같은 입력에서 플래그가 없을 때의 줄과 마지막 줄 말고 모두 같다. 대상이 읽기 전용이어도 같은 줄을 낸다.
#   --diff면 성공한 때 표준 출력에 차이만 적는다. 같으면 아무것도 적지 않는다.
#     머리 두 줄은 "--- {경로}/CLAUDE.md"와 "+++ {플러그인}:instruction/{경로}/CLAUDE.md"이다.
#     어느 줄도 코드 블록을 닫지 못하게 바꾸고, 제어 문자는 \x1b처럼 보이는 글자로 바꾼다.
#     MAX_DIFF_LINES 줄과 줄마다 MAX_DIFF_LINE_CHARS 글자까지만 찍고, 잘랐으면 마지막 줄에 "truncated: …"를 적는다.
#   대상에서 읽어 출력에 옮기는 것은 꼴을 가린 버전과 해시뿐이다 (--diff는 구역의 글을 위의 처리를 거쳐 옮긴다).
#   깨진 표식의 글은 오류 글에도 옮기지 않고 줄 번호만 적는다.
#   실패하면 표준 출력에는 적지 않고, 까닭을 표준 오류에 "error: instruction_overwrite: "로 시작하는 줄로 적는다.
#   바깥 명령의 오류 글은 절대 경로를 실어 버린다. 쓰기가 권한으로 막혔으면 메시지 끝에 (Operation not permitted)나 (Permission denied)를 붙인다.
#
# 종료 코드
#   0 : 성공했다. unchanged와 modified도 0이다.
#   1 : 검사에서 거부했거나 멈췄다. 대상을 쓰지 않았다.
#   2 : 인자의 수나 꼴이 틀렸다. 아무것도 쓰지 않았다.
#   3 : 쓰는 도중에 실패했다. 임시 파일은 지웠고 대상은 바뀌지 않았다. 만든 디렉토리는 남을 수 있다.
#
# 바깥 명령은 awk, shasum이나 sha256sum, mktemp, mkdir, chmod, mv, rm, wc, head, cp, diff만 쓴다.
# bash 3.2에서 돈다.

set -u
# 글자의 범위 ([a-z] 등)가 ASCII 밖의 글자를 받지 않게 하고, awk와 wc가 바이트 단위로 세게 한다.
export LC_ALL=C
# cd가 CDPATH를 따라 다른 디렉토리로 가거나 경로를 찍지 않게 한다.
unset CDPATH

# 바깥 명령과 셸의 오류 글은 받은 루트의 절대 경로 (홈 등 개발 환경의 정보)를 싣는다.
# 그래서 표준 오류를 버리고, 스크립트의 메시지만 표준 오류였던 fd 3으로 낸다.
# 이 줄 뒤로는 스크립트 자신의 오류 (set -u가 잡은 변수 등)도 보이지 않는다. 고칠 때는 이 줄을 잠시 빼고 돌린다.
exec 3>&2 2> /dev/null

# 글자의 검사에 쓰는 정규식. 모두 ^와 $로 값 전체를 묶는다.
# =~의 오른쪽에서는 따옴표 없이 풀어야 정규식으로 읽힌다.
# 표식을 파싱하는 awk도 ENVIRON으로 같은 정규식을 받아 쓴다. 그래서 내보낸다.
# 플러그인 : 영어 소문자나 숫자로 시작하고 영어 소문자, 숫자, _, -만 쓴다.
export RE_PLUGIN='^[a-z0-9][a-z0-9_-]*$'
# 경로 : /로 가른 조각이 하나 이상. 조각은 영문자, 숫자, _로 시작하고 영문자, 숫자, _, -, .만 쓴다.
# 조각이 .로 시작할 수 없으므로 빈 경로, . 과 .. 조각, .claude 같은 조각, 빈 조각, /로 시작하는 경로는 맞지 않는다.
export RE_INSTRUCTION_PATH='^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$'
# 버전 : 영문자, 숫자, ., _, +, -만 쓴다. 길이 (64자 이하)와 --는 따로 본다.
export RE_VERSION='^[A-Za-z0-9._+-]+$'
# 16진수 소문자. 표식의 sha256은 이것에 맞고 64자여야 한다. awk에서도 쓰므로 횟수 ({64})를 쓰지 않는다.
export RE_HEX='^[0-9a-f]+$'
readonly RE_PLUGIN RE_INSTRUCTION_PATH RE_VERSION RE_HEX
# 절대 경로 : /로 시작한다.
readonly RE_ABSOLUTE='^/.*$'
# SHA-256 : 16진수 64자. 스크립트가 계산한 해시를 가린다.
readonly RE_SHA256='^[0-9a-f]{64}$'

# 대상과 원문의 크기의 상한 (바이트). 넘으면 그 너머를 읽지 않고 멈춘다.
#   하위 디렉토리의 CLAUDE.md는 40,000자를 넘으면 앞부분만 실린다. 한국어 (3바이트) 40,000자가 약 120KB다.
#   그 여덟 배쯤으로 정상인 대상은 걸리지 않게 하고, 그보다 큰 파일은 지침으로 쓰는 파일이 아니라고 본다.
#   원문에도 같은 상한을 건다. 큰 원문을 반영하면 다음부터 대상이 상한을 넘어 갱신도 --diff도 못 하게 된다.
readonly MAX_TARGET_BYTES=1048576
# --diff가 찍는 줄 수의 상한 (머리 두 줄 포함). 잘라도 마지막 줄의 알림으로 드러난다.
readonly MAX_DIFF_LINES=300
# --diff가 찍는 줄 하나의 글자 수의 상한 (UTF-8의 글자로 센다). 한 문단을 한 줄로 쓴 지침도 대개 이 안에 든다.
#   두 상한으로 차이의 출력은 많아야 120,000자쯤이다. 구역이 아주 커도 차이가 컨텍스트를 채우지 못하게 한다.
readonly MAX_DIFF_LINE_CHARS=400
# --diff가 찍는 줄 하나의 바이트 수의 상한. UTF-8의 글자는 많아야 4바이트라, 맞는 UTF-8이면 글자 수의 상한이 먼저 걸린다.
#   이어지는 바이트 (0x80 ~ 0xbf)는 글자로 세지 않으므로, 그것만 늘어선 틀린 UTF-8의 줄은 이 상한으로 자른다.
readonly MAX_DIFF_LINE_BYTES=$((MAX_DIFF_LINE_CHARS * 4))

# 표식인지 가리는 검사. 원문의 검사, 대상의 파싱, 임시 파일의 확인이 모두 이 함수 하나를 쓴다.
#   따로 두면 원문의 줄이 대상에서 표식으로 읽히는 틈이 생길 수 있다.
#   marker_kind(줄)의 값
#     ""       : <!-- h2:instruction으로 시작하지 않는다. 보통의 글이다 (앞에 공백이 있는 줄도 여기다).
#     "begin"  : 여는 표식. M_PLUGIN, M_PATH, M_VERSION, M_SHA에 값을 담는다.
#     "end"    : 닫는 표식. M_PLUGIN, M_PATH에 값을 담는다.
#     "broken" : <!-- h2:instruction으로 시작하는데 표식의 꼴과 줄 전체가 글자 그대로 같지 않다.
#   값은 구분하는 글 (" path=" 등)로 잘라 낸 뒤 정규식과 길이로 가린다. 값이 받는 글자에는 따옴표와 공백이 없으므로,
#   가림을 지난 줄은 표식의 꼴과 글자 그대로 같다 (값의 차례, 공백 하나, 줄 끝까지). 값에 --가 있으면 깨진 표식이다.
#   이 글은 awk의 프로그램이라 작은따옴표를 쓰지 않는다.
readonly AWK_MARKER='
function marker_cut(sep,    n) {
    n = index(M_REST, sep)
    if (n == 0) return 0
    M_CUT = substr(M_REST, 1, n - 1)
    M_REST = substr(M_REST, n + length(sep))
    return 1
}
function marker_value_ok(value, re) {
    return value ~ re && index(value, "--") == 0
}
function marker_kind(line,    head) {
    M_PLUGIN = ""; M_PATH = ""; M_VERSION = ""; M_SHA = ""
    if (substr(line, 1, 19) != "<!-- h2:instruction") return ""
    head = "<!-- h2:instruction begin plugin=\""
    if (substr(line, 1, length(head)) == head) {
        M_REST = substr(line, length(head) + 1)
        if (!marker_cut("\" path=\"")) return "broken"
        M_PLUGIN = M_CUT
        if (!marker_cut("\" version=\"")) return "broken"
        M_PATH = M_CUT
        if (!marker_cut("\" sha256=\"")) return "broken"
        M_VERSION = M_CUT
        if (!marker_cut("\" -->")) return "broken"
        M_SHA = M_CUT
        if (M_REST != "") return "broken"
        if (!marker_value_ok(M_PLUGIN, ENVIRON["RE_PLUGIN"])) return "broken"
        if (!marker_value_ok(M_PATH, ENVIRON["RE_INSTRUCTION_PATH"])) return "broken"
        if (!marker_value_ok(M_VERSION, ENVIRON["RE_VERSION"]) || length(M_VERSION) > 64) return "broken"
        if (!(M_SHA ~ ENVIRON["RE_HEX"]) || length(M_SHA) != 64) return "broken"
        return "begin"
    }
    head = "<!-- h2:instruction end plugin=\""
    if (substr(line, 1, length(head)) == head) {
        M_REST = substr(line, length(head) + 1)
        if (!marker_cut("\" path=\"")) return "broken"
        M_PLUGIN = M_CUT
        if (!marker_cut("\" -->")) return "broken"
        M_PATH = M_CUT
        if (M_REST != "") return "broken"
        if (!marker_value_ok(M_PLUGIN, ENVIRON["RE_PLUGIN"])) return "broken"
        if (!marker_value_ok(M_PATH, ENVIRON["RE_INSTRUCTION_PATH"])) return "broken"
        return "end"
    }
    return "broken"
}
'

# 눈에 보이지 않는 글자를 세는 awk의 함수. 원문의 hidden-chars와 구역의 글의 region-hidden-chars가 모두 이 함수 하나를 쓴다.
#   따로 두면 두 수가 다른 범위로 세어져, 견주는 두 글의 수를 나란히 놓을 수 없다.
#   hidden_count(줄)은 줄에 든 숨은 글자의 수를 돌려준다. UTF-8의 바이트로 찾는다 (LC_ALL=C).
#     폭이 없는 글자 : U+200B ~ U+200D, U+2060 ~ U+2064, U+FEFF, U+180E
#     글의 방향을 바꾸는 글자 : U+200E, U+200F, U+061C, U+202A ~ U+202E, U+2066 ~ U+2069
#     태그 글자 : U+E0000 ~ U+E007F
#     변형 선택자 : U+FE00 ~ U+FE0F, U+E0100 ~ U+E01EF (글자 뒤에 붙여 바이트를 숨기는 수법이 알려져 있다)
#     빈칸으로 보이는 채움 글자 : U+3164, U+115F, U+1160, U+FFA0
#     그 밖 : U+00AD (소프트 하이픈), U+034F, U+2028, U+2029, C1 제어 문자 U+0080 ~ U+009F
#     이모지를 잇는 U+200D나 U+FE0F도 걸리지만 거부하지 않고 수만 알리므로 해가 없다.
#     목록은 완전하지 않다. 여기에 없는 보이지 않는 글자는 세지 못한다.
#   rule_overwrite의 스크립트의 hidden_chars_of도 같은 범위로 센다. 한쪽을 고치면 다른 쪽도 고친다.
#   이 글은 awk의 프로그램이라 작은따옴표를 쓰지 않는다.
readonly AWK_HIDDEN='
function hidden_count(line,    n) {
    n = 0
    n += gsub(/\342\200[\213-\217]/, "", line)
    n += gsub(/\342\200[\252-\256]/, "", line)
    n += gsub(/\342\201[\240-\244]/, "", line)
    n += gsub(/\342\201[\246-\251]/, "", line)
    n += gsub(/\357\273\277/, "", line)
    n += gsub(/\341\240\216/, "", line)
    n += gsub(/\330\234/, "", line)
    n += gsub(/\363\240[\200\201][\200-\277]/, "", line)
    n += gsub(/\357\270[\200-\217]/, "", line)
    n += gsub(/\363\240[\204-\207][\200-\277]/, "", line)
    n += gsub(/\343\205\244/, "", line)
    n += gsub(/\341\205[\237\240]/, "", line)
    n += gsub(/\357\276\240/, "", line)
    n += gsub(/\302\255/, "", line)
    n += gsub(/\315\217/, "", line)
    n += gsub(/\342\200[\250\251]/, "", line)
    n += gsub(/\302[\200-\237]/, "", line)
    return n
}
'

# 끝날 때 지울 것. 비어 있으면 지울 것이 없다.
work_dir=''
temp_file=''

# cleanup : 사본을 둔 임시 디렉토리와, 이름을 바꾸기 전의 임시 파일을 지운다.
# 성공한 길에서는 이름을 바꾼 뒤 temp_file을 비우므로 대상은 지우지 않는다.
cleanup() {
    if [ -n "$temp_file" ]; then
        rm -f -- "$temp_file"
    fi
    if [ -n "$work_dir" ]; then
        rm -rf -- "$work_dir"
    fi
}
trap cleanup EXIT
# 시그널로 끝날 때도 EXIT 트랩이 돌게 exit로 바꾼다.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# fail {종료 코드} {메시지} : 까닭을 표준 오류에 적고 끝낸다. EXIT 트랩이 임시 파일을 지운다.
#   rule_overwrite의 스크립트와 이름이 같아서, 메시지마다 스킬의 이름을 넣어 가린다.
fail() {
    printf 'error: instruction_overwrite: %s\n' "$2" >&3
    exit "$1"
}

# denied_note : 마지막 쓰기 명령의 오류 글 ($command_error)에 권한의 까닭이 있으면 그 낱말만 " (…)"로 찍는다.
#   오류 글 자체는 절대 경로를 실어 옮기지 않는다. 스킬은 이 낱말로 쓰기가 막힌 것을 알아본다.
denied_note() {
    local text=''
    if [ -f "$command_error" ]; then
        text=$(< "$command_error")
    fi
    if [[ $text == *'Operation not permitted'* ]]; then
        printf ' (Operation not permitted)'
    elif [[ $text == *'Permission denied'* ]]; then
        printf ' (Permission denied)'
    fi
}

# has_symlink {기준 디렉토리} {상대 경로}
#   상대 경로의 조각을 앞에서부터 하나씩 기준 디렉토리에 이어 가며 심볼릭 링크인 조각을 찾는다.
#   있으면 0, 없으면 1을 돌려준다. 아직 없는 조각은 링크가 아니다.
#   [ -f ]와 [ -d ]는 링크를 따라가므로 조각마다 [ -L ]로 따로 본다.
has_symlink() {
    local current=$1
    local rest=$2
    local piece
    while [ -n "$rest" ]; do
        piece=${rest%%/*}
        if [ "$piece" = "$rest" ]; then
            rest=''
        else
            rest=${rest#*/}
        fi
        current=$current/$piece
        if [ -L "$current" ]; then
            return 0
        fi
    done
    return 1
}

# has_non_directory {기준 디렉토리} {상대 경로}
#   상대 경로의 마지막 조각을 뺀 조각 가운데 이미 있는데 디렉토리가 아닌 것이 있으면 0, 없으면 1을 돌려준다.
#   has_symlink로 링크가 없는 것을 본 뒤에 부른다. 그래서 [ -d ]가 따라갈 링크가 없다.
has_non_directory() {
    local current=$1
    local rest=$2
    local piece
    while [[ $rest == */* ]]; do
        piece=${rest%%/*}
        rest=${rest#*/}
        current=$current/$piece
        if [ -e "$current" ] && ! [ -d "$current" ]; then
            return 0
        fi
    done
    return 1
}

# spelling_of {기준 디렉토리} {상대 경로}
#   상대 경로의 조각마다, 부모 디렉토리의 목록에 그 조각과 글자 그대로 (대소문자까지) 같은 이름이 있는지 본다.
#   대소문자를 가리지 않는 파일 시스템에서는 [ -e ]가 철자만 다른 이름도 찾으므로, 목록 (글로브)에서 이름을 글자로 견준다.
#   0 : 모든 조각이 그 철자로 있다.
#   1 : 어느 조각이 없다.
#   2 : 어느 조각이 철자만 다른 이름으로 있다.
#   조각은 .로 시작하지 않으므로 글로브 *가 숨은 이름을 빼도 놓치지 않는다.
#   맞는 이름이 없으면 글로브는 패턴 글자 그대로 남는데, 조각에는 *가 들 수 없어 같아지지 않는다.
spelling_of() {
    local current=$1
    local rest=$2
    local piece entry found
    while [ -n "$rest" ]; do
        piece=${rest%%/*}
        if [ "$piece" = "$rest" ]; then
            rest=''
        else
            rest=${rest#*/}
        fi
        found=no
        for entry in "$current"/*; do
            if [ "${entry##*/}" = "$piece" ]; then
                found=yes
                break
            fi
        done
        if [ "$found" = no ]; then
            if [ -e "$current/$piece" ] || [ -L "$current/$piece" ]; then
                return 2
            fi
            return 1
        fi
        current=$current/$piece
    done
    return 0
}

# is_home_or_ancestor {디렉토리}
#   디렉토리가 홈 디렉토리이거나 홈 디렉토리의 조상이면 0을 돌려준다.
#   글자의 앞부분으로 견주지 않는다. 홈과 그 조상을 하나씩 거슬러 오르며 -ef (같은 디렉토리인가)로 본다.
#   받은 HOME의 글자를 거슬러 오르는 것과, 링크를 푼 실제 경로 ($home_real)를 거슬러 오르는 것을 모두 본다.
#   HOME의 조상에 링크가 있으면 글자의 부모와 실제의 부모가 다르기 때문이다.
is_home_or_ancestor() {
    local dir=$1
    local candidate parent
    for candidate in "$home" "$home_real"; do
        if [ -z "$candidate" ]; then
            continue
        fi
        while :; do
            if [ "$candidate" -ef "$dir" ]; then
                return 0
            fi
            parent=${candidate%/*}
            if [ -z "$parent" ]; then
                parent=/
            fi
            if [ "$parent" = "$candidate" ]; then
                break
            fi
            candidate=$parent
        done
    done
    return 1
}

# is_same_as_home {디렉토리} : 디렉토리가 홈 디렉토리 (받은 HOME이나 링크를 푼 것)와 같은 디렉토리면 0.
is_same_as_home() {
    [ "$1" -ef "$home" ] || { [ -n "$home_real" ] && [ "$1" -ef "$home_real" ]; }
}

# check_target : 대상의 자리의 검사. 디렉토리를 만든 뒤에 다시 부른다.
#   경로의 첫 조각부터 대상까지 이미 있는 조각 가운데 심볼릭 링크가 없고,
#   대상의 앞의 조각이 이미 있으면 디렉토리이고, 대상이 이미 있으면 보통 파일이어야 한다.
#   대상의 디렉토리가 이미 있으면 홈 디렉토리가 아니고, CLAUDE.md와 대소문자만 다른 이름의 파일이 없어야 한다.
check_target() {
    local entry
    if has_symlink "$project_root" "$target_rel"; then
        fail 1 "target path has a symbolic link: $target_rel"
    fi
    if has_non_directory "$project_root" "$target_rel"; then
        fail 1 "target path has a piece that is not a directory: $target_rel"
    fi
    if [ -e "$target_file" ] && ! [ -f "$target_file" ]; then
        fail 1 "target exists but is not a regular file: $target_rel"
    fi
    if [ -d "$target_dir" ]; then
        if is_same_as_home "$target_dir"; then
            fail 1 "target directory is the home directory: $instruction_path"
        fi
        # 대소문자를 가리지 않는 글로브로 CLAUDE.md의 다른 철자를 찾는다. 맞는 것이 없으면 패턴 글자 그대로 남아 [ -e ]에 걸리지 않는다.
        for entry in "$target_dir"/[cC][lL][aA][uU][dD][eE].[mM][dD]; do
            if [ "${entry##*/}" != CLAUDE.md ] && { [ -e "$entry" ] || [ -L "$entry" ]; }; then
                fail 1 "target directory has a file whose name differs from CLAUDE.md only in letter case: $instruction_path"
            fi
        done
    fi
}

# sha256_of {파일} : 파일의 SHA-256을 찍는다. 실패하면 0이 아닌 값을 돌려준다.
#   파일을 표준 입력으로 넘겨 출력의 첫 칸만 쓴다. shasum -a 256과 sha256sum은 같은 값을 낸다.
sha256_of() {
    local line
    line=$("${hash_command[@]}" < "$1") || return 1
    printf '%s' "${line%% *}"
}

# size_of {파일} : 파일의 바이트 수를 찍는다.
size_of() {
    local size
    size=$(wc -c < "$1") || return 1
    printf '%s' "$((size))"
}

# line_stats {파일} : "{줄바꿈의 수} {줄의 수}"를 찍는다.
#   줄바꿈으로 끝나지 않는 마지막 줄은 wc -l이 세지 않고 awk의 NR은 센다. 그 차이로 끝의 줄바꿈 유무를 안다.
line_stats() {
    local newlines lines
    newlines=$(wc -l < "$1") || return 1
    lines=$(awk 'END { print NR }' < "$1") || return 1
    printf '%s %s' "$((newlines))" "$((lines))"
}

# parse_markers {파일} {목록 파일} : 파일의 줄마다 marker_kind로 가려, 표식과 깨진 표식의 줄을 목록에 적는다.
#   한 줄에 "{줄 번호} {종류} {플러그인} {경로} {버전} {해시}"이고 값이 없으면 비운다.
#   값은 marker_kind가 꼴을 가린 것이라 공백이 들지 않는다. 깨진 표식은 줄 번호와 종류만 적는다.
parse_markers() {
    awk "$AWK_MARKER"'
        {
            kind = marker_kind($0)
            if (kind == "begin") print NR, kind, M_PLUGIN, M_PATH, M_VERSION, M_SHA
            else if (kind == "end") print NR, kind, M_PLUGIN, M_PATH
            else if (kind == "broken") print NR, kind
        }
    ' < "$1" > "$2"
}

# scan_markers {표식의 목록 파일}
#   parse_markers가 적은 목록을 읽어 이 짝 (플러그인과 경로)의 구역을 찾는다. 짝은 글자의 같음 (=)으로 견준다.
#   0을 돌려주면 다음 값을 정한다.
#     scan_begin, scan_end : 이 짝의 여는 표식과 닫는 표식의 줄 번호. 구역이 없으면 둘 다 0.
#     scan_version, scan_sha : 여는 표식의 버전과 해시. 구역이 없으면 none.
#     scan_others : 이 플러그인의 여는 표식 가운데 경로가 다른 것의 수.
#   멈출 까닭이 있으면 scan_reason에 적고 1을 돌려준다. 깨진 표식의 글은 옮기지 않고 줄 번호만 적는다.
scan_markers() {
    local number kind marker_plugin marker_path marker_version marker_sha
    local begin_count=0 end_count=0 broken_line=0
    local numbers=''
    local enclosing unbalanced
    scan_begin=0
    scan_end=0
    scan_version=none
    scan_sha=none
    scan_others=0
    scan_reason=''
    while read -r number kind marker_plugin marker_path marker_version marker_sha; do
        numbers="$numbers $number"
        case $kind in
            broken)
                if [ "$broken_line" -eq 0 ]; then
                    broken_line=$number
                fi
                ;;
            begin)
                if [ "$marker_plugin" = "$plugin" ] && [ "$marker_path" = "$instruction_path" ]; then
                    begin_count=$((begin_count + 1))
                    scan_begin=$number
                    scan_version=$marker_version
                    scan_sha=$marker_sha
                elif [ "$marker_plugin" = "$plugin" ]; then
                    scan_others=$((scan_others + 1))
                fi
                ;;
            end)
                if [ "$marker_plugin" = "$plugin" ] && [ "$marker_path" = "$instruction_path" ]; then
                    end_count=$((end_count + 1))
                    scan_end=$number
                fi
                ;;
        esac
    done < "$1"

    if [ "$broken_line" -ne 0 ]; then
        scan_reason="target has a broken marker (a line starting with \"<!-- h2:instruction\" that is not exactly a marker) at line $broken_line"
        return 1
    fi
    if [ "$begin_count" -gt 1 ] || [ "$end_count" -gt 1 ]; then
        scan_reason='target has more than one begin or end marker for this instruction'
        return 1
    fi
    if [ "$begin_count" -eq 1 ] && [ "$end_count" -eq 0 ]; then
        scan_reason="target has a begin marker for this instruction at line $scan_begin without its end marker"
        return 1
    fi
    if [ "$begin_count" -eq 0 ] && [ "$end_count" -eq 1 ]; then
        scan_reason="target has an end marker for this instruction at line $scan_end without its begin marker"
        return 1
    fi
    if [ "$begin_count" -eq 1 ] && [ "$scan_end" -lt "$scan_begin" ]; then
        scan_reason='target has the end marker for this instruction before its begin marker'
        return 1
    fi
    for number in $numbers; do
        if [ "$number" -gt "$scan_begin" ] && [ "$number" -lt "$scan_end" ]; then
            scan_reason="target has another marker at line $number between the markers of this instruction"
            return 1
        fi
    done
    # 다른 짝의 표식도 짝이 맞아야 한다. 어긋난 구역이 있는 대상은 어디까지가 누구의 글인지 알 수 없으므로 쓰지 않는다.
    #   목록을 awk로 한 번 훑어, 짝마다 여는 표식과 닫는 표식이 하나씩이고 여는 표식이 먼저인지 본다.
    #   어긋난 표식의 줄 번호 하나만 알린다. 표식의 글은 오류 글에 옮기지 않는다.
    #   이 짝의 것과 이 구역 사이의 표식은 위에서 이미 보았으므로, 여기서 걸리는 것은 이 구역 밖에 있는 다른 짝의 표식이다.
    unbalanced=$(awk '
        $2 == "begin" { key = $3 SUBSEP $4; if (key in opened) { if (!bad) bad = $1 + 0 } else opened[key] = $1 + 0 }
        $2 == "end" { key = $3 SUBSEP $4; if (!(key in opened) || (key in closed)) { if (!bad) bad = $1 + 0 } else closed[key] = $1 + 0 }
        END {
            if (!bad) for (key in opened) if (!(key in closed) && (!bad || opened[key] < bad)) bad = opened[key]
            if (bad) print bad
        }
    ' < "$1") || { scan_reason='cannot read the list of markers'; return 1; }
    if [ -n "$unbalanced" ]; then
        scan_reason="target has an unmatched or repeated marker of another instruction at line $unbalanced"
        return 1
    fi
    # 이 구역이 다른 짝의 여는 표식과 닫는 표식 사이에 있으면 멈춘다. 이 구역을 바꾸면 그 구역의 글이 바뀐다.
    #   목록을 awk로 한 번 훑는다. 이 구역 앞의 여는 표식은 짝마다 가장 앞의 줄을, 뒤의 닫는 표식은 짝마다 가장 앞의 줄을 적고,
    #   둘 다 있는 짝 가운데 여는 표식이 가장 앞인 것을 알린다. 짝은 awk의 배열의 열쇠 (글자의 같음)로 견주고 정규식에 넣지 않는다.
    #   이 짝의 표식은 하나씩뿐이고 바로 scan_begin과 scan_end에 있으므로, 그 앞과 뒤의 표식은 모두 다른 짝의 것이다.
    #   이 구역 사이에는 다른 표식이 없음을 위에서 보았다.
    if [ "$scan_begin" -ne 0 ]; then
        enclosing=$(awk -v first="$scan_begin" -v last="$scan_end" '
            $2 == "begin" && $1 + 0 < first + 0 { key = $3 SUBSEP $4; if (!(key in opened)) opened[key] = $1 + 0 }
            $2 == "end" && $1 + 0 > last + 0 { key = $3 SUBSEP $4; if (!(key in closed)) closed[key] = $1 + 0 }
            END {
                best = 0
                for (key in opened) {
                    if ((key in closed) && (best == 0 || opened[key] < best)) { best = opened[key]; best_end = closed[key] }
                }
                if (best != 0) print best, best_end
            }
        ' < "$1") || { scan_reason='cannot read the list of markers'; return 1; }
        if [ -n "$enclosing" ]; then
            scan_reason="the markers of this instruction are inside another region (begin at line ${enclosing% *}, end at line ${enclosing#* })"
            return 1
        fi
    fi
    return 0
}

# region_text_of {파일} {여는 줄} {닫는 줄} {출력 파일}
#   여는 표식의 다음 줄부터 닫는 표식의 앞 줄까지에서 맨 앞과 맨 뒤의 빈 줄을 (있으면) 하나씩 뺀 것을 구역의 글로 적는다.
#   줄마다 줄바꿈을 붙인다. 닫는 표식의 앞 줄은 언제나 줄바꿈으로 끝나므로 읽은 바이트와 같다.
region_text_of() {
    awk -v first="$2" -v last="$3" '
        NR > first && NR < last { text[NR] = $0 }
        END {
            from = first + 1
            to = last - 1
            if (from <= to && text[from] == "") from++
            if (from <= to && text[to] == "") to--
            for (i = from; i <= to; i++) printf "%s\n", text[i]
        }
    ' < "$1" > "$4"
}

# outside_of {파일} {여는 줄} {닫는 줄} {줄바꿈의 수} {출력 파일}
#   여는 표식부터 닫는 표식까지의 줄을 뺀 나머지를 읽은 바이트 그대로 적는다.
#   파일에 있던 줄바꿈만 다시 붙여, 마지막 줄의 줄바꿈 유무를 살린다.
outside_of() {
    awk -v first="$2" -v last="$3" -v newline_count="$4" '
        NR >= first && NR <= last { next }
        {
            printf "%s", $0
            if (NR <= newline_count) printf "\n"
        }
    ' < "$1" > "$5"
}

# ---- 인자 ----

mode=check
if [ "$#" -gt 0 ]; then
    case $1 in
        --write) mode=write; shift ;;
        --replace-modified) mode=replace-modified; shift ;;
        --diff) mode=diff; shift ;;
        --compare) mode=compare; shift ;;
    esac
fi
# 사용법의 글. --compare가 끼지 않은 인자의 오류 글은 --compare를 더하기 전과 같게 둔다.
usage='usage: overwrite.sh [--write | --replace-modified | --diff] PLUGIN_ROOT PROJECT_ROOT PLUGIN PATH'
if [ "$mode" = compare ] || { [ "$#" -gt 0 ] && [ "$1" = --compare ]; }; then
    usage='usage: overwrite.sh [--write | --replace-modified | --diff | --compare] PLUGIN_ROOT PROJECT_ROOT PLUGIN PATH'
fi
# 플래그는 하나만 받는다. 둘째 플래그가 오면 인자의 수가 맞아도 거부한다.
#   그래서 --compare는 쓰는 플래그 (--write, --replace-modified)와 함께 받지 않는다.
if [ "$#" -gt 0 ]; then
    case $1 in
        --write | --replace-modified | --diff | --compare)
            fail 2 "$usage (give at most one flag)"
            ;;
    esac
fi
if [ "$#" -ne 4 ]; then
    fail 2 "$usage"
fi
plugin_root=$1
project_root=$2
plugin=$3
instruction_path=$4

# ---- 1. 플러그인과 경로의 꼴 ----
# 받지 않는 값은 표준 오류에 옮기지 않는다. 줄바꿈이나 지시처럼 읽히는 글이 들어 있을 수 있다.
# 표식의 값에는 --가 들 수 없다. 꼴로는 막히지 않으므로 (a--b가 꼴에 맞는다) 따로 거부한다.

if ! [[ $plugin =~ $RE_PLUGIN ]]; then
    fail 2 'invalid plugin name: start with a lowercase letter or digit, then use only lowercase letters, digits, "_" and "-"'
fi
if [[ $plugin == *--* ]]; then
    fail 2 'invalid plugin name: "--" cannot be used because it cannot appear in a marker'
fi
if ! [[ $instruction_path =~ $RE_INSTRUCTION_PATH ]]; then
    fail 2 'invalid instruction path: one or more segments separated by "/", each starting with a letter, digit or "_" and using only letters, digits, "_", "-" and "."'
fi
if [[ $instruction_path == *--* ]]; then
    fail 2 'invalid instruction path: "--" cannot be used because it cannot appear in a marker'
fi

# ---- 2. 플러그인의 루트 ----

if ! [[ $plugin_root =~ $RE_ABSOLUTE ]] || ! [ -d "$plugin_root" ]; then
    fail 1 'plugin root is not an absolute path to a directory'
fi
# h2의 원문은 이 스크립트가 든 h2에서만 읽는다. 스크립트는 {h2의 루트}/skills/instruction_overwrite/scripts/에 있다.
if [ "$plugin" = h2 ]; then
    if [[ ${BASH_SOURCE[0]} == */* ]]; then
        script_dir=${BASH_SOURCE[0]%/*}
    else
        script_dir=.
    fi
    if ! [ "$plugin_root" -ef "$script_dir/../../.." ]; then
        fail 1 'plugin root for "h2" is not the h2 plugin that contains this script'
    fi
fi

# ---- 3. 프로젝트의 루트 ----
# 루트가 홈이나 홈의 조상이면 경로가 홈까지 내려가 대상이 홈의 CLAUDE.md (모든 세션에 실리는 지침)가 될 수 있다.
# 루트의 마지막 조각이 .claude면 대상이 .claude 아래 (세션마다 실리는 자리)에 생길 수 있다.

if ! [[ $project_root =~ $RE_ABSOLUTE ]] || ! [ -d "$project_root" ]; then
    fail 1 'project root is not an absolute path to a directory'
fi
home=${HOME:-}
if [ -z "$home" ]; then
    fail 1 'HOME is empty; cannot tell whether the project root is the home directory or its ancestor'
fi
# 끝의 /를 떼어 거슬러 오르기 쉽게 한다. / 하나뿐이면 그대로 둔다.
while [[ $home == */ && $home != / ]]; do
    home=${home%/}
done
# 링크를 푼 홈의 실제 경로. 홈이 없으면 비워 두고 받은 글자만 본다.
home_real=$(cd -P -- "$home" && pwd -P) || home_real=''
if is_home_or_ancestor "$project_root"; then
    fail 1 'project root is the home directory or its ancestor'
fi
project_real=$(cd -P -- "$project_root" && pwd -P) || fail 1 'cannot resolve the project root'
root_name=$project_root
while [[ $root_name == */ && $root_name != / ]]; do
    root_name=${root_name%/}
done
root_name=${root_name##*/}
# 대소문자만 다른 이름 (.CLAUDE 등)도 거부한다. 대소문자를 가리지 않는 파일 시스템에서는 같은 디렉토리다.
# 바깥 명령 없이 글자마다 대소문자를 함께 받는 패턴으로 견준다.
case $root_name in
    .[cC][lL][aA][uU][dD][eE]) fail 1 'project root is a ".claude" directory (in any letter case)' ;;
esac
case ${project_real##*/} in
    .[cC][lL][aA][uU][dD][eE]) fail 1 'project root is a ".claude" directory (in any letter case)' ;;
esac

# ---- 4. 원문의 자리 ----
# 원문이 없으면 여기서 멈추지 않고, 대상에 그 짝의 구역이 남았는지 본 뒤 (6단계) 멈춘다.
# 철자는 instruction과 CLAUDE.md까지 모든 조각을 본다. 대소문자를 가리지 않는 파일 시스템에서도 정해진 자리의 파일만 원문으로 읽는다.

source_rel=instruction/$instruction_path/CLAUDE.md
source_file=$plugin_root/$source_rel
if has_symlink "$plugin_root" "$source_rel"; then
    fail 1 "source path has a symbolic link: $source_rel"
fi
spelling_of "$plugin_root" "$source_rel"
case $? in
    0) source_found=yes ;;
    1) source_found=no ;;
    *) fail 1 "path is not spelled the same as in the plugin (letter case must match): $source_rel" ;;
esac
if [ "$source_found" = yes ] && ! [ -f "$source_file" ]; then
    fail 1 "source instruction is not a regular file: $source_rel"
fi

# ---- 5. 대상의 자리 ----

target_rel=$instruction_path/CLAUDE.md
target_file=$project_root/$target_rel
target_dir=${target_file%/*}
check_target
if [ -e "$target_file" ]; then
    target_exists=yes
else
    target_exists=no
fi
if [ -d "$target_dir" ]; then
    directory=existing
else
    directory=created
fi

# ---- 6. 대상의 사본과 표식 ----
# 대상은 여기서 한 번만 읽는다. 이 뒤의 검사, 계산은 모두 사본으로 한다.
# 보통 파일인지는 5단계에서 읽기 전에 보았다. 상한보다 한 바이트 더 읽어 넘었는지를 알고, 그 너머는 읽지 않는다.

work_dir=$(mktemp -d) || fail 1 'cannot create a temporary directory'
target_copy=$work_dir/target
if [ "$target_exists" = yes ]; then
    head -c "$((MAX_TARGET_BYTES + 1))" < "$target_file" > "$target_copy" || fail 1 "cannot read the target: $target_rel"
    target_size=$(size_of "$target_copy") || fail 1 'cannot measure the target'
    if [ "$target_size" -gt "$MAX_TARGET_BYTES" ]; then
        fail 1 "target is larger than $MAX_TARGET_BYTES bytes: $target_rel"
    fi
    # NUL 바이트는 awk보다 먼저 본다. NUL 뒤의 글자를 잃는 awk가 있다.
    # bash의 read -d ''는 NUL을 만나면 0으로, NUL 없이 파일 끝에 닿으면 0이 아닌 값으로 끝난다.
    if IFS= read -r -d '' _ < "$target_copy"; then
        fail 1 "target has NUL bytes: $target_rel"
    fi
    if awk 'index($0, "\r") > 0 { found = 1; exit } END { exit !found }' < "$target_copy"; then
        fail 1 "target has CR characters; convert its line endings to LF and keep them LF in git (for example, \"eol=lf\" in .gitattributes): $target_rel"
    fi
else
    : > "$target_copy" || fail 1 'cannot create a temporary file'
    target_size=0
fi
target_stats=$(line_stats "$target_copy") || fail 1 'cannot measure the target'
target_newlines=${target_stats%% *}
target_lines=${target_stats#* }

parse_markers "$target_copy" "$work_dir/target_markers" || fail 1 "cannot read the markers of the target: $target_rel"
if ! scan_markers "$work_dir/target_markers"; then
    fail 1 "$scan_reason: $target_rel"
fi
region_begin=$scan_begin
region_end=$scan_end
recorded_version=$scan_version
recorded_sha=$scan_sha
other_regions=$scan_others

if [ "$source_found" = no ]; then
    if [ "$region_begin" -ne 0 ]; then
        fail 1 "source instruction is not found: $source_rel; the target still has a region from it: $target_rel"
    fi
    fail 1 "source instruction is not found: $source_rel"
fi

# ---- 7. 원문의 사본과 검사 ----
# 원문은 여기서 한 번만 읽는다. 이 뒤의 검사, 계산, 쓰기는 모두 사본으로 한다.

source_copy=$work_dir/source
# 대상처럼 상한보다 한 바이트 더 읽어 넘었는지를 알고, 그 너머는 읽지 않는다.
head -c "$((MAX_TARGET_BYTES + 1))" < "$source_file" > "$source_copy" || fail 1 "cannot read the source instruction: $source_rel"
source_size=$(size_of "$source_copy") || fail 1 'cannot measure the source instruction'
if [ "$source_size" -gt "$MAX_TARGET_BYTES" ]; then
    fail 1 "source instruction is larger than $MAX_TARGET_BYTES bytes: $source_rel"
fi
if [ "$source_size" -eq 0 ]; then
    fail 1 "source instruction is empty: $source_rel"
fi
if IFS= read -r -d '' _ < "$source_copy"; then
    fail 1 "source instruction has NUL bytes: $source_rel"
fi
first_bytes=$(head -c 3 < "$source_copy")
if [ "$first_bytes" = $'\xef\xbb\xbf' ]; then
    fail 1 "source instruction starts with a BOM; remove it: $source_rel"
fi
source_stats=$(line_stats "$source_copy") || fail 1 'cannot measure the source instruction'
if [ "${source_stats%% *}" -ne "${source_stats#* }" ]; then
    fail 1 "source instruction does not end with a newline: $source_rel"
fi
source_lines=${source_stats#* }

# 원문의 줄을 한 번 훑어 다음을 센다. 결과는 한 줄 "{표식의 줄} {CR의 줄} {제어 문자의 줄} {숨은 글자} {주석의 줄} {가져오기의 줄}"이다.
#   표식의 줄 : marker_kind가 빈 값이 아닌 줄 (표식이거나 깨진 표식). 하나라도 있으면 구역의 끝을 가릴 수 없다.
#   제어 문자 : 줄바꿈과 탭 밖의 C0 제어 문자 (0x01 ~ 0x1f)와 DEL (0x7f). CR은 줄 끝을 고치라고 알리려 따로도 센다.
#   숨은 글자 : 눈에 보이지 않는 글자의 수. 세는 범위는 AWK_HIDDEN의 주석에 있다.
#   주석의 줄 : <!--가 든 줄.
#   가져오기의 줄 : 줄의 처음이나 공백 (스페이스, 탭) 뒤에 @가 있는 줄. 코드 블록을 가리지 않고 넓게 센다.
source_counts=$(awk "$AWK_MARKER$AWK_HIDDEN"'
    {
        if (marker_kind($0) != "") markers++
        if (index($0, "\r") > 0) crs++
        line = $0
        if (gsub(/[\001-\010\013-\037\177]/, "", line) > 0) controls++
        hidden += hidden_count($0)
        if (index($0, "<!--") > 0) comments++
        if ($0 ~ /(^|[ \t])@/) imports++
    }
    END { print markers + 0, crs + 0, controls + 0, hidden + 0, comments + 0, imports + 0 }
' < "$source_copy") || fail 1 "cannot read the source instruction: $source_rel"
read -r count_markers count_crs count_controls hidden_chars comment_lines import_lines <<< "$source_counts"
if [ "$count_markers" -ne 0 ]; then
    fail 1 "source instruction has a line starting with \"<!-- h2:instruction\": $source_rel"
fi
if [ "$count_crs" -ne 0 ]; then
    fail 1 "source instruction has CR characters; convert its line endings to LF: $source_rel"
fi
if [ "$count_controls" -ne 0 ]; then
    fail 1 "source instruction has control characters other than newline and tab: $source_rel"
fi

# ---- 8. 해시와 버전 ----

if command -v shasum > /dev/null 2>&1; then
    hash_command=(shasum -a 256)
elif command -v sha256sum > /dev/null 2>&1; then
    hash_command=(sha256sum)
else
    fail 1 'neither shasum nor sha256sum is available'
fi
digest=$(sha256_of "$source_copy") || fail 1 'cannot compute the SHA-256 of the source instruction'
if ! [[ $digest =~ $RE_SHA256 ]]; then
    fail 1 'cannot compute the SHA-256 of the source instruction'
fi

# 버전 : rule_overwrite의 스크립트와 같은 방법으로 매니페스트의 최상위 version만 읽는다.
# 매니페스트를 한 글자씩 읽으며 문자열의 안팎, 중괄호의 깊이, 대괄호의 깊이를 센다.
# 중괄호의 깊이가 1이고 대괄호의 밖에 있는 문자열 "version"의 바로 뒤가 :이고 그 뒤가 문자열이면 그 문자열을 찍는다.
# 문자열 안의 \는 다음 글자와 함께 건너뛴다.
# state : 0 = 기다리는 것이 없다, 1 = 최상위의 키 "version"을 읽었다, 2 = 그 뒤의 :를 읽었다.
# 파일이 없거나, 키가 없거나, 값이 받지 않는 글자를 쓰거나 64자를 넘거나 --가 들면 버전은 unknown이다.
manifest=$plugin_root/.claude-plugin/plugin.json
version=''
if [ -f "$manifest" ]; then
    version=$(awk '
        { text = text $0 "\n" }
        END {
            depth = 0; bracket = 0; in_string = 0; state = 0
            n = length(text)
            for (i = 1; i <= n; i++) {
                c = substr(text, i, 1)
                if (in_string) {
                    if (c == "\\") {
                        value = value c substr(text, i + 1, 1)
                        i++
                    } else if (c == "\"") {
                        in_string = 0
                        if (state == 2) { print value; exit }
                        state = (depth == 1 && bracket == 0 && value == "version") ? 1 : 0
                    } else {
                        value = value c
                    }
                    continue
                }
                if (c == " " || c == "\t" || c == "\n" || c == "\r") continue
                if (c == "\"") {
                    in_string = 1
                    value = ""
                    if (state == 1) state = 0
                    continue
                }
                if (state == 2) exit
                if (c == ":" && state == 1) { state = 2; continue }
                state = 0
                if (c == "{") depth++
                else if (c == "}") depth--
                else if (c == "[") bracket++
                else if (c == "]") bracket--
            }
        }
    ' < "$manifest") || version=''
fi
if ! [[ $version =~ $RE_VERSION ]] || [ "${#version}" -gt 64 ] || [[ $version == *--* ]]; then
    version=unknown
fi

# ---- 9. 판정 ----
# 구역의 글은 region_text_of가 정한 것이다. 구역이 없으면 빈 글로 둔다 (--diff가 빈 글과 원문을 견준다).

region_text=$work_dir/region_text
if [ "$region_begin" -ne 0 ]; then
    region_text_of "$target_copy" "$region_begin" "$region_end" "$region_text" || fail 1 'cannot read the region of the target'
    region_sha=$(sha256_of "$region_text") || fail 1 'cannot compute the SHA-256 of the region'
    if [ "$digest" = "$recorded_sha" ]; then
        source_changed=no
    else
        source_changed=yes
    fi
    if [ "$region_sha" = "$digest" ]; then
        verdict=unchanged
    elif [ "$region_sha" = "$recorded_sha" ]; then
        verdict=updated
    else
        verdict=modified
    fi
else
    : > "$region_text" || fail 1 'cannot create a temporary file'
    region_sha=none
    source_changed=none
    if [ "$target_exists" = yes ]; then
        verdict=added
    else
        verdict=created
    fi
fi

# --compare가 더 내는 구역의 글의 숨은 글자의 수. 원문의 hidden-chars와 같은 함수 (AWK_HIDDEN)로 센다.
#   구역이 없으면 셀 글이 없으므로 none이다. 구역 밖의 글은 세지 않는다.
region_hidden_chars=none
if [ "$mode" = compare ] && [ "$region_begin" -ne 0 ]; then
    region_hidden_chars=$(awk "$AWK_HIDDEN"'
        { hidden += hidden_count($0) }
        END { print hidden + 0 }
    ' < "$region_text") || fail 1 'cannot read the region of the target'
fi

# 쓸 수 없는 대상 : 이 스크립트를 돌리는 사용자가 쓸 수 없는 대상은 고치지 말라는 뜻으로 보고 쓰지 않고 멈춘다.
#   쓸 것이 있는 판정 (added, updated, modified)이면 플래그가 없어도 멈춘다. 사용자가 반영을 승낙한 뒤에야 거부되지 않게 한다.
#   unchanged는 쓸 것이 없으므로 그대로 알리고, --diff와 --compare는 쓰지 않으므로 멈추지 않는다. created는 대상이 없어 해당하지 않는다.
if [ "$mode" != diff ] && [ "$mode" != compare ] && [ "$target_exists" = yes ] && [ "$verdict" != unchanged ] && ! [ -w "$target_file" ]; then
    fail 1 "target is not writable; a read-only target is left as it is (make it writable to apply): $target_rel"
fi

# ---- 10. --diff ----
# 작업 디렉토리 안에서 상대 이름으로 diff를 돌려 머리 줄에 절대 경로가 들 틈을 없애고,
# 머리 두 줄은 스크립트가 정한 글 (프로젝트와 플러그인에서 본 상대 경로)로 바꾼다. 날짜도 함께 빠진다.
# 그 뒤 줄마다 다음을 한다.
#   - 줄바꿈과 탭 밖의 제어 문자를 \x1b처럼 보이는 글자로 바꾼다. 원문은 제어 문자를 거부하지만 구역에는 있을 수 있다.
#   - 줄의 글자를 MAX_DIFF_LINE_CHARS까지만 남긴다. UTF-8의 이어지는 바이트 (0x80 ~ 0xbf)는 앞 글자에 붙여 세지 않는다.
#     읽은 바이트가 MAX_DIFF_LINE_BYTES를 넘어도 거기서 자른다.
#   - 앞의 공백과 탭을 뺀 첫 세 글자가 ``` 이나 ~~~ 이면 그 첫 글자를 \x60이나 \x7e로 바꾼다.
#     코드 블록을 닫는 줄은 들여 쓴 펜스 글자로 시작하는 줄이다. 바뀌지 않은 줄 앞의 공백 하나가 그 들여쓰기가 된다.
#   - 줄 수를 MAX_DIFF_LINES까지만 찍고, 잘랐으면 마지막 줄에 truncated: 로 시작하는 알림을 적는다.

if [ "$mode" = diff ]; then
    diff_raw=$work_dir/diff
    (cd -- "$work_dir" && diff -u -- region_text source) > "$diff_raw"
    if [ "$?" -gt 1 ]; then
        fail 1 'diff failed'
    fi
    # 두 머리 줄의 값은 꼴을 가린 플러그인과 경로로 만든다. awk -v는 \를 풀어서 ENVIRON으로 넘긴다.
    DIFF_OLD_LABEL=$target_rel DIFF_NEW_LABEL=$plugin:$source_rel awk \
        -v max_lines="$MAX_DIFF_LINES" -v max_chars="$MAX_DIFF_LINE_CHARS" -v max_bytes="$MAX_DIFF_LINE_BYTES" '
        BEGIN {
            for (i = 1; i < 32; i++) {
                if (i != 9) escape[sprintf("%c", i)] = sprintf("\\x%02x", i)
            }
            escape[sprintf("%c", 127)] = "\\x7f"
        }
        {
            total++
            if (shown >= max_lines) next
            if (NR == 1) line = "--- " ENVIRON["DIFF_OLD_LABEL"]
            else if (NR == 2) line = "+++ " ENVIRON["DIFF_NEW_LABEL"]
            else line = $0
            out = ""
            chars = 0
            cut = 0
            n = length(line)
            for (i = 1; i <= n; i++) {
                if (i > max_bytes) {
                    cut = 1
                    break
                }
                c = substr(line, i, 1)
                if (c ~ /[\200-\277]/) {
                    out = out c
                    continue
                }
                if (chars >= max_chars) {
                    cut = 1
                    break
                }
                chars++
                if (c in escape) out = out escape[c]
                else out = out c
            }
            if (cut) cut_lines++
            rest = out
            sub(/^[ \t]*/, "", rest)
            fence = substr(rest, 1, 3)
            if (fence == "```" || fence == "~~~") {
                at = length(out) - length(rest) + 1
                out = substr(out, 1, at - 1) (fence == "```" ? "\\x60" : "\\x7e") substr(out, at + 1)
            }
            print out
            shown++
        }
        END {
            if (total > shown || cut_lines > 0) {
                printf "truncated: showed %d of %d lines; %d lines were cut at %d characters or %d bytes\n", shown, total, cut_lines + 0, max_chars, max_bytes
            }
        }
    ' < "$diff_raw" || fail 1 'cannot print the diff'
    exit 0
fi

# ---- 11. 새 대상 ----
# 쓰든 쓰지 않든 쓸 글을 작업 디렉토리에 만든다. target-chars를 세고, 쓸 때는 이것을 임시 파일에 옮긴다.
#   created : 구역 하나뿐인 파일.
#   added   : 읽은 사본 그대로 뒤에, (줄바꿈으로 끝나지 않았으면 줄바꿈을 더하고) 빈 줄 하나와 구역을 더한다.
#   그 밖   : 구역의 줄 (여는 표식부터 닫는 표식까지)을 새 구역으로 바꾸고 나머지 줄은 읽은 그대로 둔다.
# 표식의 값은 모두 위에서 꼴을 가린 것이라 따옴표 안에서 달리 읽힐 글자가 없다.

begin_marker="<!-- h2:instruction begin plugin=\"$plugin\" path=\"$instruction_path\" version=\"$version\" sha256=\"$digest\" -->"
end_marker="<!-- h2:instruction end plugin=\"$plugin\" path=\"$instruction_path\" -->"
region_file=$work_dir/region
{
    printf '%s\n\n' "$begin_marker"
    awk '{ print }' < "$source_copy"
    printf '\n%s\n' "$end_marker"
} > "$region_file" || fail 1 'cannot build the region'
# 표식 두 줄 (각 줄바꿈 포함)과 빈 줄 둘을 더한 크기가 아니면 원문이 바이트 그대로 옮겨지지 않은 것이다.
region_size=$(size_of "$region_file") || fail 1 'cannot measure the region'
if [ "$region_size" -ne $((source_size + ${#begin_marker} + ${#end_marker} + 4)) ]; then
    fail 1 "cannot copy the source instruction byte for byte: $source_rel"
fi

new_file=$work_dir/new
separator=0
case $verdict in
    created)
        cp -- "$region_file" "$new_file" || fail 1 'cannot build the new target'
        ;;
    added)
        # 줄바꿈으로 끝나지 않은 대상에는 줄바꿈을 먼저 더하고, 빈 줄 하나를 둔다.
        if [ "$target_lines" -gt "$target_newlines" ]; then
            separator=2
        else
            separator=1
        fi
        REGION_FILE=$region_file awk -v newline_count="$target_newlines" -v separator="$separator" '
            {
                printf "%s", $0
                if (NR <= newline_count) printf "\n"
            }
            END {
                for (i = 0; i < separator; i++) printf "\n"
                while ((getline line < ENVIRON["REGION_FILE"]) > 0) printf "%s\n", line
            }
        ' < "$target_copy" > "$new_file" || fail 1 'cannot build the new target'
        ;;
    *)
        REGION_FILE=$region_file awk -v first="$region_begin" -v last="$region_end" -v newline_count="$target_newlines" '
            NR == first {
                while ((getline line < ENVIRON["REGION_FILE"]) > 0) printf "%s\n", line
            }
            NR >= first && NR <= last { next }
            {
                printf "%s", $0
                if (NR <= newline_count) printf "\n"
            }
        ' < "$target_copy" > "$new_file" || fail 1 'cannot build the new target'
        ;;
esac

# 글자 수 : 바이트 수에서 UTF-8의 이어지는 바이트 (0x80 ~ 0xbf)의 수를 뺀다. 주석을 지우기 전의 글로 센다.
new_size=$(size_of "$new_file") || fail 1 'cannot measure the new target'
continuation_bytes=$(awk '{ n += gsub(/[\200-\277]/, "") } END { print n + 0 }' < "$new_file") || fail 1 'cannot measure the new target'
target_chars=$((new_size - continuation_bytes))

# ---- 12. 쓰기 ----

write_now=no
case $verdict in
    created | added | updated)
        if [ "$mode" = write ] || [ "$mode" = replace-modified ]; then
            write_now=yes
        fi
        ;;
    modified)
        if [ "$mode" = replace-modified ]; then
            write_now=yes
        fi
        ;;
esac

if [ "$write_now" = yes ]; then
    # 쓰는 명령의 오류 글은 여기에 받아 두고, 경로를 빼고 까닭의 낱말만 메시지에 옮긴다 (denied_note).
    command_error=$work_dir/command_error
    if [ "$directory" = created ]; then
        mkdir -p -- "$target_dir" 2> "$command_error" || fail 3 "cannot create the target directory: $instruction_path$(denied_note)"
    fi
    # 검사와 쓰기 사이에 자리가 바뀔 수 있어, 디렉토리를 만든 뒤에 다시 본다.
    check_target

    # 이름을 짐작할 수 없는 임시 파일을 대상과 같은 디렉토리에 만든다. 이름 바꾸기가 같은 파일 시스템 안에서 일어나게 한다.
    # 이름이 CLAUDE.md가 아니라 이름을 바꾸기 전에 지침으로 읽히지 않는다.
    temp_file=$(mktemp -- "$target_dir/.instruction_overwrite.XXXXXX" 2> "$command_error") || fail 3 "cannot create a temporary file in: $instruction_path$(denied_note)"

    # 권한 : 새로 쓰는 대상은 644. 이미 있던 대상은 권한 비트를 옮기되 setuid, setgid, sticky는 옮기지 않는다.
    # 쓰는 바깥 명령에 stat이 없어, 권한은 cp -p로 대상에서 임시 파일로 옮긴다 (내용은 바로 아래에서 덮어쓴다).
    # 한계 : cp -p는 권한 비트만 옮기지 않는다. macOS에서는 ACL, 파일 플래그, 확장 속성도 따라오고,
    #   소유자와 그룹은 바꿀 권한이 있을 때 따라온다. 대상이 이미 가졌던 것이라 그대로 둔다.
    # 대상은 check_target에서 쓸 수 있는 것을 보았으므로 임시 파일에도 쓸 수 있다.
    if [ "$target_exists" = yes ]; then
        cp -p -- "$target_file" "$temp_file" 2> "$command_error" || fail 3 "cannot copy the permission of the target$(denied_note)"
    fi
    cp -- "$new_file" "$temp_file" 2> "$command_error" || fail 3 "cannot write a temporary file in: $instruction_path$(denied_note)"
    if [ "$target_exists" = yes ]; then
        chmod -- a-st "$temp_file" 2> "$command_error" || fail 3 "cannot set the permission of the temporary file$(denied_note)"
    else
        chmod -- 644 "$temp_file" 2> "$command_error" || fail 3 "cannot set the permission of the temporary file$(denied_note)"
    fi

    # 확인 1 : 임시 파일이 맞게 쓰였다. 임시 파일을 같은 판정 (marker_kind)으로 다시 파싱해 이 짝의 구역을 찾는다.
    #   구역의 글이 원문과 바이트가 같고, 구역을 뺀 나머지가 읽은 사본에서 구역을 뺀 나머지와 바이트가 같아야 한다.
    #   구역을 더한 때는 임시 파일이 읽은 사본으로 시작해야 한다.
    written=$work_dir/written
    cp -- "$temp_file" "$written" || fail 3 'cannot read the temporary file'
    parse_markers "$written" "$work_dir/written_markers" || fail 3 'cannot read the markers of the temporary file'
    if ! scan_markers "$work_dir/written_markers" || [ "$scan_begin" -eq 0 ]; then
        fail 3 "the temporary file does not have exactly one region for this instruction: $target_rel"
    fi
    region_text_of "$written" "$scan_begin" "$scan_end" "$work_dir/written_region" || fail 3 'cannot read the region of the temporary file'
    written_region_sha=$(sha256_of "$work_dir/written_region") || fail 3 'cannot compute the SHA-256 of the temporary file'
    if [ "$written_region_sha" != "$digest" ]; then
        fail 3 "the region in the temporary file is not the same as the source instruction: $target_rel"
    fi
    written_size=$(size_of "$written") || fail 3 'cannot measure the temporary file'
    written_stats=$(line_stats "$written") || fail 3 'cannot measure the temporary file'
    outside_of "$written" "$scan_begin" "$scan_end" "${written_stats%% *}" "$work_dir/written_outside" || fail 3 'cannot read the temporary file'
    written_outside_size=$(size_of "$work_dir/written_outside") || fail 3 'cannot measure the temporary file'
    case $verdict in
        created)
            if [ "$written_size" -ne "$region_size" ] || [ "$written_outside_size" -ne 0 ]; then
                fail 3 "the temporary file has bytes outside the region: $target_rel"
            fi
            ;;
        added)
            # 빈 대상에 더한 때는 견줄 앞부분이 없다. head -c 0을 받지 않는 head가 있어 그때는 크기만 본다.
            # 앞부분은 파일로 받아 head의 실패를 놓치지 않는다 (파이프의 종료 코드는 마지막 명령의 것이다).
            head_matches=yes
            if [ "$target_size" -gt 0 ]; then
                head -c "$target_size" < "$written" > "$work_dir/written_head" || fail 3 'cannot read the temporary file'
                copy_sha=$(sha256_of "$target_copy") || fail 3 'cannot compute the SHA-256 of the target'
                head_sha=$(sha256_of "$work_dir/written_head") || fail 3 'cannot compute the SHA-256 of the temporary file'
                if [ "$head_sha" != "$copy_sha" ]; then
                    head_matches=no
                fi
            fi
            if [ "$head_matches" = no ] || [ "$written_size" -ne $((target_size + separator + region_size)) ]; then
                fail 3 "the temporary file does not start with the target as it was read: $target_rel"
            fi
            ;;
        *)
            outside_of "$target_copy" "$region_begin" "$region_end" "$target_newlines" "$work_dir/read_outside" || fail 3 'cannot read the target'
            read_outside_sha=$(sha256_of "$work_dir/read_outside") || fail 3 'cannot compute the SHA-256 of the target'
            written_outside_sha=$(sha256_of "$work_dir/written_outside") || fail 3 'cannot compute the SHA-256 of the temporary file'
            if [ "$read_outside_sha" != "$written_outside_sha" ] || [ "$written_size" -ne $((written_outside_size + region_size)) ]; then
                fail 3 "the bytes outside the region in the temporary file are not the same as in the target: $target_rel"
            fi
            ;;
    esac

    # 확인 2 : 그 사이에 대상이 바뀌지 않았다. 지금의 대상이 읽은 사본과 바이트가 같고, 없었으면 지금도 없다.
    #   이 확인과 이름 바꾸기 사이의 틈은 좁힐 뿐 없애지 못한다.
    if [ "$target_exists" = yes ]; then
        if [ -L "$target_file" ] || ! [ -f "$target_file" ]; then
            fail 3 "the target changed while writing: $target_rel"
        fi
        now_sha=$(sha256_of "$target_file") || fail 3 "the target changed while writing: $target_rel"
        copy_sha=$(sha256_of "$target_copy") || fail 3 'cannot compute the SHA-256 of the target'
        if [ "$now_sha" != "$copy_sha" ]; then
            fail 3 "the target changed while writing: $target_rel"
        fi
    elif [ -e "$target_file" ] || [ -L "$target_file" ]; then
        fail 3 "the target appeared while writing: $target_rel"
    fi

    mv -f -- "$temp_file" "$target_file" 2> "$command_error" || fail 3 "cannot move the temporary file into place: $target_rel$(denied_note)"
    temp_file=''
    if [ "$verdict" = modified ]; then
        result=replaced
    else
        result=$verdict
    fi
else
    case $verdict in
        created | added | updated)
            if [ "$mode" = check ] || [ "$mode" = compare ]; then
                result=check-$verdict
            else
                result=$verdict
            fi
            ;;
        *)
            result=$verdict
            ;;
    esac
fi

# ---- 13. 출력 ----

printf 'result: %s\n' "$result"
printf 'target: %s\n' "$target_rel"
printf 'directory: %s\n' "$directory"
printf 'version: %s\n' "$version"
printf 'sha256: %s\n' "$digest"
printf 'recorded-version: %s\n' "$recorded_version"
printf 'recorded-sha256: %s\n' "$recorded_sha"
printf 'region-sha256: %s\n' "$region_sha"
printf 'source-changed: %s\n' "$source_changed"
printf 'lines: %s\n' "$source_lines"
printf 'hidden-chars: %s\n' "$hidden_chars"
printf 'comment-lines: %s\n' "$comment_lines"
printf 'import-lines: %s\n' "$import_lines"
printf 'other-regions: %s\n' "$other_regions"
printf 'target-chars: %s\n' "$target_chars"
if [ "$mode" = compare ]; then
    printf 'region-hidden-chars: %s\n' "$region_hidden_chars"
fi
