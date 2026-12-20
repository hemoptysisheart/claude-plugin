#!/bin/bash
# diff.sh : 프로젝트의 CLAUDE.md에 반영된 지침의 구역 하나를 플러그인의 원문과 쓰지 않고 견준다.
#
# 목적
#   스킬 /h2:instruction_diff가 실행하는 하나뿐인 스크립트다.
#   스킬이 쌍인 스킬 /h2:instruction_overwrite의 스크립트를 직접 실행하지 않게 해서,
#   이 스킬이 실행하는 명령에 쓰는 방식이 들어갈 길을 코드로 막는다.
#
# 역할
#   쌍인 스킬의 스크립트 (이 파일에서 ../../instruction_overwrite/scripts/overwrite.sh)를 쓰지 않는 두 방식 가운데 하나로 실행할 뿐이다.
#   견주는 일, 인자와 경로의 검사는 다시 하지 않고 쌍인 스킬의 스크립트에 맡긴다.
#   이 파일이 가리는 것은 방식을 받는 첫 인자와, 쌍인 스킬의 스크립트가 있고 읽을 수 있는지뿐이다.
#   쌍인 스킬의 스크립트에 넘기는 플래그는 이 파일에 글자 그대로 적힌 둘뿐이다. 받은 값을 플래그로 넘기지 않는다.
#
# 인자
#   bash diff.sh {compare | diff} {플러그인의 루트} {프로젝트의 루트} {플러그인} {경로}
#   compare : 쌍인 스킬의 스크립트를 견준 결과를 내는 방식 (--compare)으로 실행한다.
#   diff    : 쌍인 스킬의 스크립트를 차이를 찍는 방식 (--diff)으로 실행한다.
#   뒤의 네 값은 쌍인 스킬의 스크립트에 그 플래그 뒤로 그대로 넘긴다. 뜻과 형식은 그 스크립트의 머리 주석의 인자에 있다.
#   네 값의 수나 형식이 틀렸으면 쌍인 스킬의 스크립트가 거부한다. 그 스크립트는 플래그를 맨 앞에 하나만 받으므로,
#   네 값 가운데 어디에 다른 플래그가 있어도 쓰는 방식으로 실행되지 않는다.
#
# 출력
#   첫 인자가 compare나 diff면 쌍인 스킬의 스크립트의 표준 출력, 표준 오류를 그대로 낸다.
#   무엇이 나오는지는 그 스크립트의 머리 주석의 출력 (--compare와 --diff의 것)에 있다.
#   네 값의 수가 틀리거나 네 값에 플래그가 섞이면 쌍인 스킬의 스크립트의 사용법 글이 표준 오류로 그대로 나온다.
#   그 글에는 쌍인 스킬의 스크립트가 받는 쓰는 플래그의 이름이 들어 있을 수 있다. 이 파일은 그 글을 거르지 않는다.
#   첫 인자가 그 둘이 아니거나 쌍인 스킬의 스크립트가 없거나 읽을 수 없으면 표준 출력에는 적지 않고,
#   까닭을 표준 오류에 "error: "로 시작하는 한 줄로 적는다. 받은 값과 절대 경로는 옮기지 않는다.
#
# 종료 코드
#   첫 인자가 compare나 diff이고 쌍인 스킬의 스크립트를 읽을 수 있으면, 그 스크립트의 종료 코드를 그대로 낸다.
#   1 : 쌍인 스킬의 스크립트가 없거나 읽을 수 없다. 아무것도 실행하지 않았다.
#   2 : 첫 인자가 compare나 diff가 아니다. 아무것도 실행하지 않았다.
#
# 바깥 명령은 bash만 쓴다. bash 3.2에서 돈다.

set -u

# fail {종료 코드} {메시지} : 까닭을 표준 오류에 적고 끝낸다.
fail() {
    printf 'error: %s\n' "$2" >&2
    exit "$1"
}

# 첫 인자를 쌍인 스킬의 스크립트의 플래그로 바꾼다. 받은 글이 아니라 여기 적힌 글만 플래그가 된다.
mode=''
if [ "$#" -gt 0 ]; then
    mode=$1
    shift
fi
case $mode in
    compare) flag=--compare ;;
    diff) flag=--diff ;;
    *) fail 2 'usage: diff.sh {compare | diff} PLUGIN_ROOT PROJECT_ROOT PLUGIN PATH' ;;
esac

# 쌍인 스킬의 스크립트는 이 파일의 자리에서 찾는다. 두 스킬은 같은 플러그인의 skills/ 아래에 나란히 있다.
# 쌍인 스킬의 스크립트는 플러그인이 h2일 때 자기 자리에서 h2의 루트를 가리므로, 이 경로로 실행해도 같은 h2를 가리킨다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    script_dir=${BASH_SOURCE[0]%/*}
else
    script_dir=.
fi
paired=$script_dir/../../instruction_overwrite/scripts/overwrite.sh
if [ ! -f "$paired" ]; then
    fail 1 'the script of /h2:instruction_overwrite is not found next to this skill'
fi
# 읽을 수 없으면 아래의 bash가 절대 경로를 실은 오류 글을 낸다. 그래서 먼저 가려 경로 없이 끝낸다.
if [ ! -r "$paired" ]; then
    fail 1 'the script of /h2:instruction_overwrite is not readable'
fi

# 쌍인 스킬의 스크립트로 바뀐다. 그 표준 출력, 표준 오류, 종료 코드가 그대로 이 스크립트의 것이 된다.
exec bash "$paired" "$flag" "$@"
