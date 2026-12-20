#!/bin/bash
# overwrite.sh : 플러그인이 관리하는 규칙 하나를 프로젝트의 .claude/rules/ 아래에 들인다.
#
# 목적
#   원본 {플러그인의 루트}/rule/{경로}를 {프로젝트의 루트}/.claude/rules/{플러그인}/{경로}로 복사한다.
#   복사하면서 프런트매터의 source 아래에 어디서 왔는지의 표식 네 줄 (plugin, path, version, sha256)을 넣는다.
#   들인 파일에서 표식을 지우면 원본과 바이트가 같다.
#   --compare와 --diff는 쓰지 않고, 들인 규칙에서 표식을 뺀 글을 원본과 견준다. 차이 스킬이 이 두 방식으로만 이 스크립트를 실행한다.
#
# 역할
#   이 스크립트만으로 규칙 하나를 들이는 일이 완결된다. 인자와 자리의 검사, 해시와 버전의 계산, 쓰기를 모두 여기서 한다.
#   스킬 /h2:rule_overwrite는 인자를 넘기고 출력을 사용자에게 전할 뿐이다.
#   스킬이 이미 가린 인자도 여기서 다시 가린다. 모델이 검사를 건너뛰어도 정해진 자리 밖에는 쓰지 않게 하려는 것이다.
#
# 인자
#   bash overwrite.sh [--write | --compare | --diff] {플러그인의 루트} {프로젝트의 루트} {플러그인} {경로}
#   플래그는 맨 앞에 하나만 받는다. 없으면 검사와 계산만 하고 아무것도 쓰지 않는다.
#   --write         : 쓴다.
#   --compare       : 들인 규칙에서 표식을 뺀 글을 원본과 견준 결과를 찍고 아무것도 쓰지 않는다.
#   --diff          : 표식을 뺀 들인 글과 원본의 차이를 diff -u의 꼴로 찍고 아무것도 쓰지 않는다.
#   --compare와 --diff는 플래그 없는 방식과 같은 인자, 원본, 들이는 자리의 검사를 거친다.
#   플러그인의 루트 : 원본이 든 플러그인의 디렉토리. /로 시작한다.
#   프로젝트의 루트 : 규칙을 들일 프로젝트의 디렉토리. /로 시작하고 홈 디렉토리가 아니다.
#   플러그인        : 플러그인의 이름. 들이는 자리의 디렉토리 이름이 된다. 예 : h2
#   경로            : rule/ 아래의 경로. 예 : markdown.md, sub/readme.md
#
# 출력
#   플래그가 없거나 --write면 성공한 때 표준 출력에 여섯 줄을 적는다.
#     result: created | overwritten       (--write가 있을 때. 새로 썼다 | 덮어썼다)
#     result: check-create | check-overwrite  (--write가 없을 때. 들이는 자리에 파일이 없다 | 있다)
#     target: .claude/rules/{플러그인}/{경로}
#     version: {플러그인의 버전 또는 unknown}
#     sha256: {원본의 SHA-256}
#     paths: yes | no                     (프런트매터의 paths에 항목이 있다 | 그 밖)
#     lines: {원본의 줄 수}
#   --compare면 성공한 때 표준 출력에 "{이름}: {값}"의 줄을 이 차례로 적는다.
#     result: missing                 (들인 규칙이 없다)
#             unchanged               (표식을 뺀 글이 지금 원본과 같다. 표식이 없는 파일이 같을 때도 여기다)
#             plugin-modified         (표식을 뺀 글의 해시가 표식의 해시와 같고, 지금 원본의 해시가 다르다)
#             project-modified        (지금 원본의 해시가 표식의 해시와 같고, 표식을 뺀 글의 해시가 다르다)
#             both-modified           (세 해시가 서로 다르다)
#             differs-without-stamp   (표식이 없고 원본과 다르다. 고친 쪽은 가리지 않는다)
#     target: .claude/rules/{플러그인}/{경로}
#     version: {플러그인의 버전 또는 unknown}
#     sha256: {지금 원본의 SHA-256}
#     recorded-version: {표식의 버전 또는 none}
#     recorded-sha256: {표식의 해시 또는 none}
#     target-sha256: {표식을 뺀 들인 글의 해시 또는 none}
#     source-hidden-chars: {원본에 든 눈에 보이지 않는 글자의 수}
#     target-hidden-chars: {표식을 뺀 들인 글에 든 눈에 보이지 않는 글자의 수 또는 none}
#     none은 들인 규칙이 없거나 (missing) 들인 규칙에 표식이 없을 때 그 값이 없다는 뜻이다.
#   --diff면 성공한 때 표준 출력에 차이만 적는다. 같으면 아무것도 적지 않는다.
#     차이는 표식을 뺀 들인 글에서 원본으로 가는 것이다. 들인 규칙이 없으면 빈 글에서 원본으로 간다.
#     머리 두 줄은 "--- .claude/rules/{플러그인}/{경로}"와 "+++ {플러그인}:rule/{경로}"이다.
#     어느 줄도 코드 블록을 닫지 못하게 바꾸고, 제어 문자는 \x1b처럼 보이는 글자로 바꾼다.
#     MAX_DIFF_LINES 줄과 줄마다 MAX_DIFF_LINE_CHARS 글자까지만 찍고, 잘랐으면 마지막 줄에 "truncated: …"를 적는다.
#   들인 규칙에서 읽어 출력에 옮기는 것은 꼴을 가린 버전과 해시뿐이다 (--diff는 표식을 뺀 글을 위의 처리를 거쳐 옮긴다).
#   들인 규칙의 표식이 형식에 맞지 않거나 표식의 plugin, path가 인자와 다르면 견주지 않고 실패한다. 표식의 글은 오류 글에도 옮기지 않는다.
#   실패하면 표준 출력에는 적지 않고, 까닭을 표준 오류에 "error: "로 시작하는 줄로 적는다.
#   바깥 명령의 오류 글은 절대 경로를 실어 버린다. 쓰기가 권한으로 막혔으면 메시지 끝에 (Operation not permitted)나 (Permission denied)를 붙인다.
#
# 종료 코드
#   0 : 성공했다. --compare는 견준 결과가 무엇이든 0이다.
#   1 : 검사에서 거부했거나 견줄 수 없었다. 들이는 파일을 쓰지 않았다.
#   2 : 인자의 수나 꼴이 틀렸거나, 플래그를 둘 이상 주었다. 아무것도 쓰지 않았다.
#   3 : 쓰는 도중에 실패했다. 임시 파일은 지웠고 들이는 파일은 바뀌지 않았다. 만든 디렉토리는 남을 수 있다.
#
# 바깥 명령은 awk, shasum이나 sha256sum, mktemp, mkdir, chmod, mv, rm, wc, head, cp, diff만 쓴다. diff는 --diff에서만 쓴다.
# bash 3.2에서 돈다.

set -u
# 글자의 범위 ([a-z] 등)가 ASCII 밖의 글자를 받지 않게 하고, awk와 wc가 바이트 단위로 세게 한다.
export LC_ALL=C

# 바깥 명령과 셸의 오류 글은 받은 루트의 절대 경로 (홈 등 개발 환경의 정보)를 싣는다.
# 그래서 표준 오류를 버리고, 스크립트의 메시지만 표준 오류였던 fd 3으로 낸다.
# 이 줄 뒤로는 스크립트 자신의 오류 (set -u가 잡은 변수 등)도 보이지 않는다. 고칠 때는 이 줄을 잠시 빼고 돌린다.
exec 3>&2 2> /dev/null

# 글자의 검사에 쓰는 정규식. 모두 ^와 $로 값 전체를 묶는다.
# =~의 오른쪽에서는 따옴표 없이 풀어야 정규식으로 읽힌다.
# 플러그인 : 영어 소문자나 숫자로 시작하고 영어 소문자, 숫자, _, -만 쓴다.
readonly RE_PLUGIN='^[a-z0-9][a-z0-9_-]*$'
# 경로 : /로 가른 조각이 하나 이상. 조각은 영어 소문자, 숫자, _로 시작하고 영어 소문자, 숫자, _, -, .만 쓴다.
# 마지막 조각은 .md로 끝난다. 조각이 .로 시작할 수 없으므로 . 과 .. 조각, 빈 조각, /로 시작하는 경로는 맞지 않는다.
readonly RE_RULE_PATH='^([a-z0-9_][a-z0-9_.-]*/)*[a-z0-9_][a-z0-9_.-]*\.md$'
# 절대 경로 : /로 시작한다.
readonly RE_ABSOLUTE='^/.*$'
# 버전 : 영문자, 숫자, ., _, +, -만 쓴다. 길이 (64자 이하)는 따로 본다.
readonly RE_VERSION='^[A-Za-z0-9._+-]+$'
# SHA-256 : 16진수 64자.
readonly RE_SHA256='^[0-9a-f]{64}$'

# --compare와 --diff가 읽는 들인 규칙의 크기의 상한 (바이트). 넘으면 그 너머를 읽지 않고 멈춘다.
#   지침의 스크립트 (instruction_overwrite)가 대상에 거는 상한과 같다. 규칙으로 쓰는 파일은 이보다 훨씬 작다.
readonly MAX_TARGET_BYTES=1048576
# --diff가 찍는 줄 수의 상한 (머리 두 줄 포함). 잘라도 마지막 줄의 알림으로 드러난다.
readonly MAX_DIFF_LINES=300
# --diff가 찍는 줄 하나의 글자 수의 상한 (UTF-8의 글자로 센다).
readonly MAX_DIFF_LINE_CHARS=400
# --diff가 찍는 줄 하나의 바이트 수의 상한. 이어지는 바이트 (0x80 ~ 0xbf)만 늘어선 틀린 UTF-8의 줄은 이것으로 자른다.
readonly MAX_DIFF_LINE_BYTES=$((MAX_DIFF_LINE_CHARS * 4))
# 세 상한은 지침의 스크립트의 --diff와 같은 값이다. 두 차이 스킬이 같은 차이를 같은 길이로 보이게 한다.

# 끝날 때 지울 것. 비어 있으면 지울 것이 없다.
work_dir=''
temp_file=''

# cleanup : 원본의 사본을 둔 임시 디렉토리와, 이름을 바꾸기 전의 임시 파일을 지운다.
# 성공한 길에서는 이름을 바꾼 뒤 temp_file을 비우므로 들인 파일은 지우지 않는다.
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
fail() {
    printf 'error: %s\n' "$2" >&3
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

# check_target : 들이는 자리의 검사 (7단계). 디렉토리를 만든 뒤 (10단계)에 다시 부른다.
#   .claude부터 들이는 파일까지 이미 있는 조각 가운데 심볼릭 링크가 없고,
#   파일의 앞의 조각이 이미 있으면 디렉토리이고, 들이는 파일이 이미 있으면 보통 파일이어야 한다.
check_target() {
    if has_symlink "$project_root" "$target_rel"; then
        fail 1 "target path has a symbolic link: $target_rel"
    fi
    if has_non_directory "$project_root" "$target_rel"; then
        fail 1 "target path has a piece that is not a directory: $target_rel"
    fi
    if [ -e "$target_file" ] && ! [ -f "$target_file" ]; then
        fail 1 "target exists but is not a regular file: $target_rel"
    fi
}

# ---- --compare와 --diff가 쓰는 함수 ----

# sha256_file {파일} : 파일의 SHA-256을 찍는다. 8단계와 같은 명령을 쓴다.
sha256_file() {
    local line
    if command -v shasum > /dev/null 2>&1; then
        line=$(shasum -a 256 < "$1") || return 1
    elif command -v sha256sum > /dev/null 2>&1; then
        line=$(sha256sum < "$1") || return 1
    else
        return 1
    fi
    printf '%s' "${line%% *}"
}

# hidden_chars_of {파일} : 눈에 보이지 않는 글자의 수를 찍는다. UTF-8의 바이트로 찾는다 (LC_ALL=C).
#   세는 범위는 지침의 스크립트 (instruction_overwrite)의 hidden-chars와 같다. 한쪽을 고치면 다른 쪽도 고친다.
#     폭이 없는 글자 : U+200B ~ U+200D, U+2060 ~ U+2064, U+FEFF, U+180E
#     글의 방향을 바꾸는 글자 : U+200E, U+200F, U+061C, U+202A ~ U+202E, U+2066 ~ U+2069
#     태그 글자 : U+E0000 ~ U+E007F
#     변형 선택자 : U+FE00 ~ U+FE0F, U+E0100 ~ U+E01EF
#     빈칸으로 보이는 채움 글자 : U+3164, U+115F, U+1160, U+FFA0
#     그 밖 : U+00AD (소프트 하이픈), U+034F, U+2028, U+2029, C1 제어 문자 U+0080 ~ U+009F
#   목록은 완전하지 않다. 여기에 없는 보이지 않는 글자는 세지 못한다.
#   세는 순서도 지침의 스크립트와 같다. 그 스크립트는 제어 문자를 지운 줄을 버리고 line = $0으로 되돌린 뒤 세므로,
#   두 스크립트 모두 제어 문자를 지우지 않은 원래의 줄에서 센다.
hidden_chars_of() {
    awk '
        {
            line = $0
            hidden += gsub(/\342\200[\213-\217]/, "", line)
            hidden += gsub(/\342\200[\252-\256]/, "", line)
            hidden += gsub(/\342\201[\240-\244]/, "", line)
            hidden += gsub(/\342\201[\246-\251]/, "", line)
            hidden += gsub(/\357\273\277/, "", line)
            hidden += gsub(/\341\240\216/, "", line)
            hidden += gsub(/\330\234/, "", line)
            hidden += gsub(/\363\240[\200\201][\200-\277]/, "", line)
            hidden += gsub(/\357\270[\200-\217]/, "", line)
            hidden += gsub(/\363\240[\204-\207][\200-\277]/, "", line)
            hidden += gsub(/\343\205\244/, "", line)
            hidden += gsub(/\341\205[\237\240]/, "", line)
            hidden += gsub(/\357\276\240/, "", line)
            hidden += gsub(/\302\255/, "", line)
            hidden += gsub(/\315\217/, "", line)
            hidden += gsub(/\342\200[\250\251]/, "", line)
            hidden += gsub(/\302[\200-\237]/, "", line)
        }
        END { print hidden + 0 }
    ' < "$1"
}

# read_stamp {파일} : 들인 규칙의 프런트매터에서 표식을 찾아 한 줄로 판정을 찍는다.
#   none      : 프런트매터가 없거나 (첫 줄이 ---가 아니거나 닫는 --- 줄이 없다), 프런트매터에 source가 키인 줄이 없다.
#   malformed : 프런트매터에 source가 키인 줄이 있는데 표식의 형식이 아니다.
#   stamp {source 줄의 번호} {닫는 줄의 번호} {plugin} {path} {version} {sha256}
#             : 표식이다. 값은 따옴표 안의 글이고, 글자의 범위만 가렸다. 정규식과 인자와의 견줌은 부른 쪽이 한다.
#   표식의 형식은 이 스크립트가 쓰는 것과 글자까지 같다 : 줄의 맨 앞의 "source:" 한 줄과,
#   그 아래 네 줄 '    plugin: "…"', '    path: "…"', '    version: "…"', '    sha256: "…"'이 이 차례로 온다.
#   다음은 형식에 맞지 않는다 (넉넉하게 읽어 빼면 source에 딸려 더한 줄까지 빠져 다른 글이 같다고 나온다).
#     - source가 키인 줄이 둘 이상이다. source가 키인 줄은 6단계와 같다 (source:, source :, "source":, 'source':).
#     - source가 키인 줄이 "source:"와 글자까지 같지 않다.
#     - 네 줄의 차례, 들여쓰기, 따옴표가 다르거나, 값에 받지 않는 글자가 있거나, 네 줄이 프런트매터 안에 다 있지 않다.
#     - 네 줄 아래에서 빈 줄과 주석 줄 (줄의 맨 앞이 #)을 건너뛴 첫 줄이 맨 위 단계의 키로 시작하지 않는다.
#       맨 위 단계의 키는 줄의 맨 앞의 이름 (영문자나 _로 시작하고 영문자, 숫자, _, ., -로 이어진다) 뒤에 :가 오고,
#       그 뒤가 공백, 탭, 줄의 끝인 것이다. 따옴표로 묶은 키처럼 가리기 어려운 줄은 키가 아닌 것으로 읽는다.
#       공백이나 탭으로 시작하는 줄은 source에 딸린 줄이고, -로 시작하는 줄은 들여 쓰지 않은 목록의 항목이며,
#       "a/**",나 c:/x/**,나 ] 같은 줄은 줄의 맨 앞에서 이어지는 여러 줄의 값이다. 뒤의 둘은 표식이 앞의 키 (paths: 등)와
#       그 값의 사이나 가운데로 옮겨진 것이다. 그대로 빼면 값이 다시 이어져 원본과 같다고 나온다.
#       주석 줄에서 멈추면 표식과 딸린 줄 사이에 주석이 있는 파일이 검사를 지나 원본과 같다고 나온다.
#       그런 줄이 없으면 (표식이 프런트매터의 끝에 있다) 표식으로 읽는다. 닫는 --- 줄은 프런트매터 안의 줄로 세지 않는다.
#   줄의 맨 앞이 아닌 source (다른 키에 딸린 것)와 본문의 같은 글은 표식이 아니다. 들인 글에 그대로 남는다.
read_stamp() {
    awk -v quote="'" '
        function is_source_key(line,    rest) {
            if (substr(line, 1, 6) == "source") {
                rest = substr(line, 7)
            } else if (substr(line, 1, 8) == "\"source\"" || substr(line, 1, 8) == quote "source" quote) {
                rest = substr(line, 9)
            } else {
                return 0
            }
            sub(/^[ \t]*/, "", rest)
            return substr(rest, 1, 1) == ":"
        }
        # value_of(줄, 키) : 줄이 "    {키}: \"{값}\""이면 값을, 아니면 빈 글을 돌려준다.
        function value_of(line, key,    head, value) {
            head = "    " key ": \""
            if (substr(line, 1, length(head)) != head) return ""
            if (length(line) <= length(head) || substr(line, length(line), 1) != "\"") return ""
            value = substr(line, length(head) + 1, length(line) - length(head) - 1)
            if (value !~ /^[A-Za-z0-9._+\/-]+$/) return ""
            return value
        }
        NR == 1 {
            if ($0 == "---") { inside = 1; next }
            exit
        }
        inside && $0 == "---" { close_line = NR; inside = 0; exit }
        inside {
            lines[NR] = $0
            if (is_source_key($0)) {
                keys++
                if (source_line == 0) source_line = NR
            }
        }
        END {
            if (close_line == 0 || keys == 0) { print "none"; exit }
            s = source_line
            if (keys > 1 || lines[s] != "source:" || s + 4 >= close_line) { print "malformed"; exit }
            plugin = value_of(lines[s + 1], "plugin")
            path = value_of(lines[s + 2], "path")
            version = value_of(lines[s + 3], "version")
            sha = value_of(lines[s + 4], "sha256")
            if (plugin == "" || path == "" || version == "" || sha == "") { print "malformed"; exit }
            for (i = s + 5; i < close_line; i++) {
                if (lines[i] == "" || lines[i] ~ /^#/) continue
                if (lines[i] !~ /^[A-Za-z_][A-Za-z0-9_.-]*:([ \t]|$)/) { print "malformed"; exit }
                break
            }
            print "stamp", s, close_line, plugin, path, version, sha
        }
    ' < "$1"
}

# remove_lines {파일} {첫 줄} {끝 줄} {줄바꿈의 수} {쓸 파일} : 첫 줄부터 끝 줄까지를 뺀 글을 쓴다.
#   첫 줄이 0이면 아무 줄도 빼지 않는다. 원래 있던 줄바꿈만 다시 붙여 끝의 줄바꿈 유무를 살린다.
remove_lines() {
    awk -v first="$2" -v last="$3" -v newline_count="$4" '
        first > 0 && NR >= first && NR <= last { next }
        {
            printf "%s", $0
            if (NR <= newline_count) printf "\n"
        }
    ' < "$1" > "$5"
}

# print_diff {diff -u의 출력 파일} : 지침의 스크립트 (instruction_overwrite)의 --diff와 같은 처리를 거쳐 찍는다.
#   한쪽을 고치면 다른 쪽도 고친다. 머리 두 줄은 환경 변수 DIFF_OLD_LABEL, DIFF_NEW_LABEL로 바꾼다. 날짜와 임시 파일의 이름이 함께 빠진다.
#   줄마다 다음을 한다.
#   - 줄바꿈과 탭 밖의 제어 문자를 \x1b처럼 보이는 글자로 바꾼다.
#   - 줄의 글자를 MAX_DIFF_LINE_CHARS까지만 남긴다. UTF-8의 이어지는 바이트 (0x80 ~ 0xbf)는 앞 글자에 붙여 세지 않는다.
#     읽은 바이트가 MAX_DIFF_LINE_BYTES를 넘어도 거기서 자른다.
#   - 앞의 공백과 탭을 뺀 첫 세 글자가 ``` 이나 ~~~ 이면 그 첫 글자를 \x60이나 \x7e로 바꾼다.
#     코드 블록을 닫는 줄은 들여 쓴 펜스 글자로 시작하는 줄이다. 바뀌지 않은 줄 앞의 공백 하나가 그 들여쓰기가 된다.
#   - 줄 수를 MAX_DIFF_LINES까지만 찍고, 잘랐으면 마지막 줄에 truncated: 로 시작하는 알림을 적는다.
print_diff() {
    awk -v max_lines="$MAX_DIFF_LINES" -v max_chars="$MAX_DIFF_LINE_CHARS" -v max_bytes="$MAX_DIFF_LINE_BYTES" '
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
    ' < "$1"
}

# ---- 인자 ----
# mode : check (플래그 없음), write, compare, diff.
# --compare와 --diff는 다른 플래그와 함께 받지 않는다. 쓰지 않는 방식에 쓰는 플래그가 섞일 길을 막는다.
# 새 플래그가 끼지 않은 인자의 오류 글은 이 두 플래그를 더하기 전과 같게 둔다.

write=no
mode=check
if [ "$#" -gt 0 ]; then
    case $1 in
        --write) write=yes; mode=write; shift ;;
        --compare) mode=compare; shift ;;
        --diff) mode=diff; shift ;;
    esac
fi
readonly USAGE_ALL='usage: overwrite.sh [--write | --compare | --diff] PLUGIN_ROOT PROJECT_ROOT PLUGIN PATH'
if [ "$#" -gt 0 ]; then
    case $1 in
        --compare | --diff)
            fail 2 "$USAGE_ALL (give at most one flag)"
            ;;
        --write)
            if [ "$mode" = compare ] || [ "$mode" = diff ]; then
                fail 2 "$USAGE_ALL (give at most one flag)"
            fi
            ;;
    esac
fi
if [ "$#" -ne 4 ]; then
    if [ "$mode" = compare ] || [ "$mode" = diff ]; then
        fail 2 "$USAGE_ALL"
    fi
    fail 2 'usage: overwrite.sh [--write] PLUGIN_ROOT PROJECT_ROOT PLUGIN PATH'
fi
plugin_root=$1
project_root=$2
plugin=$3
rule_path=$4

# ---- 1. 플러그인과 경로의 꼴 ----
# 받지 않는 값은 표준 오류에 옮기지 않는다. 줄바꿈이나 지시처럼 읽히는 글이 들어 있을 수 있다.

if ! [[ $plugin =~ $RE_PLUGIN ]]; then
    fail 2 'invalid plugin name: start with a lowercase letter or digit, then use only lowercase letters, digits, "_" and "-"'
fi
if ! [[ $rule_path =~ $RE_RULE_PATH ]]; then
    fail 2 'invalid rule path: segments separated by "/", each starting with a lowercase letter, digit or "_" and using only lowercase letters, digits, "_", "-" and "."; the last one ends with ".md"'
fi

# ---- 2. 플러그인의 루트 ----

if ! [[ $plugin_root =~ $RE_ABSOLUTE ]] || ! [ -d "$plugin_root" ]; then
    fail 1 'plugin root is not an absolute path to a directory'
fi
# h2의 규칙은 이 스크립트가 든 h2에서만 들인다. 스크립트는 {h2의 루트}/skills/rule_overwrite/scripts/에 있다.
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
# 홈이면 들이는 자리가 사용자 수준의 규칙 (~/.claude/rules/)이 된다.
# 글자로 견주면 끝에 /가 붙은 경로나 홈을 가리키는 링크가 통과하므로 -ef로 본다.

if ! [[ $project_root =~ $RE_ABSOLUTE ]] || ! [ -d "$project_root" ]; then
    fail 1 'project root is not an absolute path to a directory'
fi
home=${HOME:-}
if [ -z "$home" ]; then
    fail 1 'HOME is empty; cannot tell whether the project root is the home directory'
fi
if [ "$project_root" -ef "$home" ]; then
    fail 1 'project root is the home directory'
fi

# ---- 4. 원본 ----

source_rel=rule/$rule_path
source_file=$plugin_root/$source_rel
if has_symlink "$plugin_root" "$source_rel"; then
    fail 1 "source path has a symbolic link: $source_rel"
fi
if ! [ -f "$source_file" ]; then
    fail 1 "source rule is not found or not a regular file: $source_rel"
fi

# ---- 5. 원본의 사본 ----
# 원본은 여기서 한 번만 읽는다. 이 뒤의 검사, 계산, 쓰기는 모두 사본으로 한다.
# 해시를 계산한 뒤 원본이 바뀌어도 표식의 sha256은 들인 본문의 것이다.

work_dir=$(mktemp -d) || fail 1 'cannot create a temporary directory'
copy=$work_dir/source
cp -- "$source_file" "$copy" || fail 1 "cannot read the source rule: $source_rel"

# NUL 바이트는 awk보다 먼저 본다. NUL 뒤의 글자를 잃는 awk가 있어, 그 뒤의 CR도 awk로는 보지 못한다.
# bash의 read -d ''는 NUL을 만나면 0으로, NUL 없이 파일 끝에 닿으면 0이 아닌 값으로 끝난다. 바깥 명령을 쓰지 않는다.
if IFS= read -r -d '' _ < "$copy"; then
    fail 1 "source rule has NUL bytes: $source_rel"
fi

# CR이 든 줄이 하나라도 있으면 awk가 0으로 끝난다.
if awk 'index($0, "\r") > 0 { found = 1; exit } END { exit !found }' < "$copy"; then
    fail 1 "source rule has CR characters; convert its line endings to LF: $source_rel"
fi
first_bytes=$(head -c 3 < "$copy")
if [ "$first_bytes" = $'\xef\xbb\xbf' ]; then
    fail 1 "source rule starts with a BOM; remove it: $source_rel"
fi

# 사본의 크기, 줄바꿈의 수, 줄의 수.
# 줄바꿈으로 끝나지 않는 마지막 줄은 wc -l이 세지 않고 awk의 NR은 센다. 그 차이로 끝의 줄바꿈을 살려 쓴다.
source_size=$(wc -c < "$copy") || fail 1 'cannot measure the source rule'
source_size=$((source_size))
newline_count=$(wc -l < "$copy") || fail 1 'cannot measure the source rule'
newline_count=$((newline_count))
line_count=$(awk 'END { print NR }' < "$copy") || fail 1 'cannot measure the source rule'
line_count=$((line_count))

# ---- 6. 프런트매터 ----
# awk가 한 줄로 판정을 낸다.
#   none            : 프런트매터가 없다 (빈 파일 포함).
#   bad-opening     : 첫 줄이 ---로 시작하는데 ---와 같지 않다.
#   indented        : 프런트매터에서 빈 줄도 주석 (#으로 시작하는 줄)도 아닌 첫 줄이 공백이나 탭으로 시작한다.
#                     빈 줄은 글자가 없는 줄이다. 공백만 있는 줄과 들여 쓴 주석은 공백으로 시작하므로 거부된다 (안전한 쪽).
#                     최상위 키를 들여 쓰면 source가 키인 줄을 줄의 첫머리로 알아볼 수 없다.
#   unclosed        : 닫는 --- 줄이 없다.
#   empty           : --- 두 줄 사이에 줄이 없다.
#   has-source      : 프런트매터 안에 source가 키인 줄이 있다.
#   {닫는 줄의 번호} {yes|no} : 프런트매터가 있고 받는다. 둘째 값은 paths에 항목이 있는지다.
# source가 키인 줄 : source:, source :, "source":, 'source':처럼 줄의 맨 앞의 source 다음에 (공백 뒤) :가 온다.
# paths에 항목이 있다 : paths:로 시작하는 줄이 있고, 그 아래에 (앞의 공백 뒤) -로 시작하는 줄이 있다.
#   빈 줄과 들여 쓴 줄은 paths의 아래로 보고, 맨 앞이 공백도 -도 아닌 줄 (다음 키)에서 paths가 끝난다.
#   글자로만 보는 것이라, 알아보지 못하는 꼴 (예 : paths: ["a"])은 no로 넓게 알린다.
frontmatter=$(awk -v quote="'" '
    function is_source_key(line,    rest) {
        if (substr(line, 1, 6) == "source") {
            rest = substr(line, 7)
        } else if (substr(line, 1, 8) == "\"source\"" || substr(line, 1, 8) == quote "source" quote) {
            rest = substr(line, 9)
        } else {
            return 0
        }
        sub(/^[ \t]*/, "", rest)
        return substr(rest, 1, 1) == ":"
    }
    NR == 1 {
        if ($0 == "---") { inside = 1; next }
        if (substr($0, 1, 3) == "---") { verdict = "bad-opening"; exit }
        verdict = "none"
        exit
    }
    inside && !seen_line && $0 != "---" && $0 != "" && substr($0, 1, 1) != "#" {
        seen_line = 1
        if ($0 ~ /^[ \t]/) { verdict = "indented"; exit }
    }
    inside && $0 == "---" { close_line = NR; inside = 0; exit }
    inside {
        if (is_source_key($0)) has_source = 1
        if (in_paths) {
            if ($0 ~ /^[ \t]*-/) has_paths_item = 1
            else if ($0 !~ /^[ \t]/ && $0 != "") in_paths = 0
        }
        if (substr($0, 1, 6) == "paths:") in_paths = 1
    }
    END {
        if (verdict != "") { print verdict; exit }
        if (NR == 0) { print "none"; exit }
        if (inside) { print "unclosed"; exit }
        if (close_line == 2) { print "empty"; exit }
        if (has_source) { print "has-source"; exit }
        print close_line, (has_paths_item ? "yes" : "no")
    }
' < "$copy") || fail 1 "cannot read the frontmatter of the source rule: $source_rel"

case "$frontmatter" in
    none)
        close_line=0
        paths=no
        ;;
    bad-opening)
        fail 1 "frontmatter opening line must be exactly \"---\" with nothing after it: $source_rel"
        ;;
    indented)
        fail 1 "first key line of the frontmatter starts with a space or tab; do not indent top-level keys: $source_rel"
        ;;
    unclosed)
        fail 1 "frontmatter is not closed with a \"---\" line: $source_rel"
        ;;
    empty)
        fail 1 "frontmatter is empty: $source_rel"
        ;;
    has-source)
        fail 1 "frontmatter already has a \"source\" key: $source_rel"
        ;;
    *)
        close_line=${frontmatter%% *}
        paths=${frontmatter#* }
        ;;
esac

# ---- 7. 들이는 자리 ----

target_rel=.claude/rules/$plugin/$rule_path
target_file=$project_root/$target_rel
check_target
if [ -e "$target_file" ]; then
    target_exists=yes
else
    target_exists=no
fi

# ---- 8. 원본의 SHA-256 ----
# 사본을 표준 입력으로 넘겨 출력의 첫 칸만 쓴다. shasum -a 256과 sha256sum은 같은 값을 낸다.

if command -v shasum > /dev/null 2>&1; then
    digest=$(shasum -a 256 < "$copy") || fail 1 'shasum failed'
elif command -v sha256sum > /dev/null 2>&1; then
    digest=$(sha256sum < "$copy") || fail 1 'sha256sum failed'
else
    fail 1 'neither shasum nor sha256sum is available'
fi
digest=${digest%% *}
if ! [[ $digest =~ $RE_SHA256 ]]; then
    fail 1 'cannot compute the SHA-256 of the source rule'
fi

# ---- 9. 버전 ----
# 매니페스트를 한 글자씩 읽으며 문자열의 안팎, 중괄호의 깊이, 대괄호의 깊이를 센다.
# 중괄호의 깊이가 1이고 대괄호의 밖에 있는 문자열 "version"의 바로 뒤가 :이고 그 뒤가 문자열이면 그 문자열을 찍는다.
# author나 dependencies 안의 version은 깊이가 2 이상이라 읽지 않는다. 매니페스트의 name은 읽지 않는다.
# 문자열 안의 \는 다음 글자와 함께 건너뛴다 (\"는 문자열을 닫지 않고, "a\\"의 끝 "는 닫는다).
# state : 0 = 기다리는 것이 없다, 1 = 최상위의 키 "version"을 읽었다, 2 = 그 뒤의 :를 읽었다.
# 값이 문자열이 아니면 아무것도 찍지 않고 끝난다.
# 파일이 없거나, 키가 없거나, 값이 받지 않는 글자를 쓰거나 64자를 넘으면 버전은 unknown이다.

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
if ! [[ $version =~ $RE_VERSION ]] || [ "${#version}" -gt 64 ]; then
    version=unknown
fi

# ---- 견주기 (--compare, --diff) ----
# 위의 1 ~ 9단계 (인자, 원본, 들이는 자리의 검사와 계산)를 플래그 없는 방식과 똑같이 거친 뒤에 한다. 아무것도 쓰지 않는다.
# 들인 규칙은 여기서 한 번만 읽어 사본을 만들고, 이 뒤의 검사, 해시, 차이는 모두 사본으로 한다.
# 들인 규칙이 보통 파일이고 자리에 심볼릭 링크가 없는지는 7단계 (check_target)에서 읽기 전에 보았다.

if [ "$mode" = compare ] || [ "$mode" = diff ]; then
    target_copy=$work_dir/target
    # 표식을 뺀 들인 글. 들인 규칙이 없으면 빈 글이다 (--diff가 빈 글과 원본을 견준다).
    stripped=$work_dir/stripped
    recorded_version=none
    recorded_sha=none
    target_digest=none
    target_hidden=none
    if [ "$target_exists" = yes ]; then
        # 상한보다 한 바이트 더 읽어 넘었는지를 알고, 그 너머는 읽지 않는다.
        # 읽지 못한 것을 "들인 규칙이 없다"로 내지 않는다.
        head -c "$((MAX_TARGET_BYTES + 1))" < "$target_file" > "$target_copy" || fail 1 "cannot read the target: $target_rel"
        target_size=$(wc -c < "$target_copy") || fail 1 'cannot measure the target'
        target_size=$((target_size))
        if [ "$target_size" -gt "$MAX_TARGET_BYTES" ]; then
            fail 1 "target is larger than $MAX_TARGET_BYTES bytes: $target_rel"
        fi
        # NUL과 CR은 지침의 스크립트처럼 거부한다. NUL 뒤의 글자를 잃는 awk가 있고, CR을 그대로 두면 차이에 보이지 않게 남는다.
        if IFS= read -r -d '' _ < "$target_copy"; then
            fail 1 "target has NUL bytes: $target_rel"
        fi
        if awk 'index($0, "\r") > 0 { found = 1; exit } END { exit !found }' < "$target_copy"; then
            fail 1 "target has CR characters; convert its line endings to LF: $target_rel"
        fi
        target_newlines=$(wc -l < "$target_copy") || fail 1 'cannot measure the target'
        target_newlines=$((target_newlines))

        stamp=$(read_stamp "$target_copy") || fail 1 "cannot read the frontmatter of the target: $target_rel"
        case "$stamp" in
            none)
                remove_lines "$target_copy" 0 0 "$target_newlines" "$stripped" || fail 1 "cannot read the target: $target_rel"
                ;;
            'stamp '*)
                read -r _ stamp_line stamp_close stamp_plugin stamp_path stamp_version stamp_sha <<< "$stamp"
                if ! [[ $stamp_version =~ $RE_VERSION ]] || [ "${#stamp_version}" -gt 64 ] || ! [[ $stamp_sha =~ $RE_SHA256 ]]; then
                    fail 1 "the \"source\" stamp in the frontmatter of the target is malformed: $target_rel"
                fi
                if [ "$stamp_plugin" != "$plugin" ] || [ "$stamp_path" != "$rule_path" ]; then
                    fail 1 "the \"source\" stamp in the frontmatter of the target names another plugin or path: $target_rel"
                fi
                # 원본에 프런트매터가 없고 (6단계의 close_line이 0) 들인 규칙의 프런트매터가 표식뿐이면,
                # 이 스크립트가 표식을 넣으려고 만든 프런트매터이므로 --- 두 줄까지 뺀다.
                # 원본에 프런트매터가 있으면 표식의 다섯 줄만 뺀다. 그래야 원본의 프런트매터가 본문으로 밀려난 파일이 같다고 나오지 않는다.
                if [ "$close_line" -eq 0 ] && [ "$stamp_line" -eq 2 ] && [ "$stamp_close" -eq 7 ]; then
                    remove_lines "$target_copy" 1 7 "$target_newlines" "$stripped" || fail 1 "cannot read the target: $target_rel"
                else
                    remove_lines "$target_copy" "$stamp_line" "$((stamp_line + 4))" "$target_newlines" "$stripped" || fail 1 "cannot read the target: $target_rel"
                fi
                recorded_version=$stamp_version
                recorded_sha=$stamp_sha
                ;;
            *)
                fail 1 "the \"source\" key in the frontmatter of the target is not the stamp written by rule_overwrite: $target_rel"
                ;;
        esac
        target_digest=$(sha256_file "$stripped") || fail 1 'cannot compute the SHA-256 of the target'
        if ! [[ $target_digest =~ $RE_SHA256 ]]; then
            fail 1 'cannot compute the SHA-256 of the target'
        fi
    else
        : > "$stripped" || fail 1 'cannot create a temporary file'
    fi

    if [ "$mode" = diff ]; then
        # 작업 디렉토리 안에서 상대 이름으로 diff를 돌려 머리 줄에 절대 경로가 들 틈을 없앤다.
        # cd가 CDPATH를 따라 다른 디렉토리로 가거나 경로를 찍지 않게 서브셸에서 CDPATH를 지운다.
        diff_raw=$work_dir/diff
        # cd가 실패하면 2로 끝내 아래에서 멈춘다. && 만 쓰면 cd의 실패가 1 (차이가 있다)이 되어 빈 차이를 찍고 0으로 끝난다.
        (unset CDPATH; cd -- "$work_dir" || exit 2; diff -u -- stripped source) > "$diff_raw"
        if [ "$?" -gt 1 ]; then
            fail 1 'diff failed'
        fi
        # 두 머리 줄의 값은 꼴을 가린 플러그인과 경로로 만든다. awk -v는 \를 풀어서 환경 변수로 넘긴다.
        DIFF_OLD_LABEL=$target_rel DIFF_NEW_LABEL=$plugin:$source_rel print_diff "$diff_raw" || fail 1 'cannot print the diff'
        exit 0
    fi

    source_hidden=$(hidden_chars_of "$copy") || fail 1 "cannot read the source rule: $source_rel"
    if [ "$target_exists" = yes ]; then
        target_hidden=$(hidden_chars_of "$stripped") || fail 1 "cannot read the target: $target_rel"
    fi

    # 견준 결과. 같은지는 표식을 뺀 글과 지금 원본의 해시로 가린다.
    if [ "$target_exists" = no ]; then
        result=missing
    elif [ "$target_digest" = "$digest" ]; then
        result=unchanged
    elif [ "$recorded_sha" = none ]; then
        result=differs-without-stamp
    elif [ "$target_digest" = "$recorded_sha" ]; then
        result=plugin-modified
    elif [ "$digest" = "$recorded_sha" ]; then
        result=project-modified
    else
        result=both-modified
    fi

    printf 'result: %s\n' "$result"
    printf 'target: %s\n' "$target_rel"
    printf 'version: %s\n' "$version"
    printf 'sha256: %s\n' "$digest"
    printf 'recorded-version: %s\n' "$recorded_version"
    printf 'recorded-sha256: %s\n' "$recorded_sha"
    printf 'target-sha256: %s\n' "$target_digest"
    printf 'source-hidden-chars: %s\n' "$source_hidden"
    printf 'target-hidden-chars: %s\n' "$target_hidden"
    exit 0
fi

# ---- 10. 디렉토리 만들기, 11. 쓰기 ----
# --write가 없으면 하지 않는다.

if [ "$write" = yes ]; then
    # 쓰는 명령의 오류 글은 여기에 받아 두고, 경로를 빼고 까닭의 낱말만 메시지에 옮긴다 (denied_note).
    command_error=$work_dir/command_error
    target_dir=${target_file%/*}
    mkdir -p -- "$target_dir" 2> "$command_error" || fail 3 "cannot create the target directory: ${target_rel%/*}$(denied_note)"
    # 검사와 쓰기 사이에 자리가 바뀔 수 있어, 디렉토리를 만든 뒤에 다시 본다.
    check_target
    if [ -e "$target_file" ]; then
        result=overwritten
    else
        result=created
    fi

    # 표식. 값은 모두 위에서 글자를 가린 것이라 큰따옴표 안에서 달리 읽힐 글자가 없다.
    printf -v stamp 'source:\n    plugin: "%s"\n    path: "%s"\n    version: "%s"\n    sha256: "%s"\n' \
        "$plugin" "$rule_path" "$version" "$digest"
    # 프런트매터가 있으면 닫는 --- 줄의 바로 앞에 표식을 끼우고, 없으면 맨 앞에 표식만 든 프런트매터를 둔다.
    if [ "$close_line" -eq 0 ]; then
        insert=---$'\n'$stamp---$'\n'
    else
        insert=$stamp
    fi

    # 이름을 짐작할 수 없는 임시 파일을 같은 디렉토리에 만든다. .md로 끝나지 않아 이름을 바꾸기 전에 규칙으로 읽히지 않는다.
    temp_file=$(mktemp -- "$target_dir/.rule_overwrite.XXXXXX" 2> "$command_error") || fail 3 "cannot create a temporary file in: ${target_rel%/*}$(denied_note)"

    # 사본의 줄을 그대로 옮기며 표식을 끼운다. 원본에 있던 줄바꿈만 다시 붙여 끝의 줄바꿈 유무를 살린다.
    # 표식은 환경 변수로 넘긴다. awk -v는 \를 풀고 줄바꿈을 받지 않는다.
    RULE_OVERWRITE_INSERT=$insert awk -v close_line="$close_line" -v newline_count="$newline_count" '
        BEGIN {
            insert = ENVIRON["RULE_OVERWRITE_INSERT"]
            if (close_line == 0) printf "%s", insert
        }
        NR == close_line { printf "%s", insert }
        {
            printf "%s", $0
            if (NR <= newline_count) printf "\n"
        }
    ' 2> "$command_error" < "$copy" > "$temp_file" || fail 3 "cannot write a temporary file in: ${target_rel%/*}$(denied_note)"

    # 쓴 크기가 사본과 표식의 크기의 합이 아니면 본문이 원본과 다르게 옮겨진 것이다.
    # NUL은 5단계에서 거부했다. 이것은 다른 까닭으로 바이트를 잃을 때의 안전망이다.
    written_size=$(wc -c < "$temp_file") || fail 3 'cannot measure the temporary file'
    written_size=$((written_size))
    if [ "$written_size" -ne $((source_size + ${#insert})) ]; then
        fail 3 "cannot copy the source rule byte for byte: $source_rel"
    fi

    chmod -- 644 "$temp_file" 2> "$command_error" || fail 3 "cannot set the permission of the temporary file$(denied_note)"
    mv -f -- "$temp_file" "$target_file" 2> "$command_error" || fail 3 "cannot move the temporary file into place: $target_rel$(denied_note)"
    temp_file=''
else
    if [ "$target_exists" = yes ]; then
        result=check-overwrite
    else
        result=check-create
    fi
fi

# ---- 12. 출력 ----

printf 'result: %s\n' "$result"
printf 'target: %s\n' "$target_rel"
printf 'version: %s\n' "$version"
printf 'sha256: %s\n' "$digest"
printf 'paths: %s\n' "$paths"
printf 'lines: %s\n' "$line_count"
