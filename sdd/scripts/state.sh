#!/bin/bash
# state.sh : 이슈 문서의 상태를 읽어 sdd의 스킬이 지금 실행할 수 있는지를 JSON 객체 하나로 낸다.
#
# 목적
#   스킬이 저장소를 읽어 실행 여부를 가리던 일 (저장소의 확인, 이슈를 가리는 것, 프런트매터와 이터레이션의 기록을 읽는 것)을
#   한곳에서 한다. 스킬은 이 스크립트의 출력에서 verdict와 코드를 읽고, 코드마다의 대응은 SKILL.md가 정한다.
#
# 역할
#   스킬의 기초 작업이다. 이 스크립트는 사실과 판정만 내고, 무엇을 할지는 스킬을 부른 Claude가 SKILL.md를 따라 정한다.
#   글을 읽고 뜻을 헤아려야 가릴 수 있는 것 (직접 커밋하지 못하게 한 브랜치, 비밀 값, 개요가 서로 어긋나는 것)은 가리지 않고,
#   그 판단에 쓸 사실 (지금 브랜치의 이름 등)만 낸다.
#   읽기만 한다. 파일, 브랜치, 커밋, 스테이징, 인덱스를 바꾸지 않고, 원격을 받아 오지 않는다.
#   원격에 물어보는 명령 (git ls-remote 등)도 실행하지 않는다. 원격의 것은 로컬에 있는 원격을 따르는 참조 (refs/remotes/)만 읽는다.
#   프로젝트의 지침 (CLAUDE.md, .claude/rules/의 글)은 읽지 않는다. 규칙은 설치되어 있는지만 본다.
#   임시 파일을 만들지 않는다. yq와 jq에는 파이프로 넘기고, here-string (<<<)과 yq의 --front-matter (임시 파일을 쓴다)를 쓰지 않는다.
#   프로세스 치환 (< <(…))은 /dev/fd를 쓴다. /dev/fd가 없는 시스템에서는 bash가 임시 디렉토리에 이름 붙은 파이프를 만들 수 있다.
#
# 인자
#   bash state.sh {스킬} {이슈}
#   bash state.sh issue [{이슈}]
#   bash state.sh todo
#   스킬 : 스킬의 이름. design, execute, iterate, issue, todo 가운데 하나다. 이슈 스킬 (issue)만 둘째 인자를 빼도 된다.
#          TODO 스킬 (todo)은 둘째 인자를 받지 않는다. 붙이면 인자가 틀린 것 (종료 코드 2)이다.
#   이슈 : 이슈를 가리키는 글. 번호 (7, #7), 이슈 디렉토리의 이름 (7-add_login), 경로 (doc/issue/7-add_login).
#          이 글은 경로로 열거나 명령에 넣지 않고, 이름과 견주는 데만 쓴다. design, execute, iterate는 doc/issue에서 읽은
#          이슈 디렉토리의 이름과 견준다. issue는 먼저 로컬의 이슈 브랜치 (issue/{번호}-{이름}/base)의 {번호}-{이름}과 견주고,
#          맞는 브랜치가 없을 때만 지금 브랜치에 커밋된 doc/issue의 디렉토리의 이름과 견준다.
#          issue에 넘기는 것은 이을 이슈를 가리키는 글뿐이다. 둘째 인자가 없으면 새 이슈를 시작할 수 있는지를 낸다.
#   실행된 디렉토리의 저장소를 읽는다. 저장소의 루트에서 실행해야 한다.
#
# 출력
#   표준 출력에 JSON 객체 하나를 한 줄로 낸다. 값은 정해진 코드 (영어 소문자와 _), 수, 저장소에서 읽은 이름과 경로뿐이다.
#   경로는 저장소의 루트에서 시작하는 상대 경로다. 꼴이 맞지 않는 이름 (아래의 "이름의 꼴")은 옮기지 않고 그 수만 notices에 낸다.
#   모든 스킬에 공통인 필드
#     verdict       : start (처음부터 시작할 수 있다) | resume (끊긴 일을 이을 수 있다) | blocked (지금은 실행할 수 없다)
#     reason        : blocked일 때, 까닭의 코드
#     next          : start나 resume일 때, 정상 절차에서 할 단계의 코드
#     issue         : 가린 이슈 디렉토리의 이름. 가리지 못했으면 없다
#     notices       : 멈추지 않지만 끝의 알림에 적을 것. {"code": 코드, 대상 (branch, file, count)}의 목록
#     changed_files : 부른 때부터 바뀌어 있던 파일 (git status에 나오는 것)의 경로의 목록
#     branch        : 지금 브랜치의 이름
#     file          : blocked일 때, 그 까닭이 된 파일의 경로
#     read_branch   : file을 지금 브랜치가 아닌 브랜치에서 읽었으면 그 브랜치
#     missing_rules : reason이 rules_missing일 때, 설치되지 않은 규칙 (sdd/issue.md 꼴)
#     missing_roles : reason이 role_files_missing일 때, 읽을 수 없는 역할의 지침 (roles/common.md 꼴)
#   설계 스킬 (design)이 더하는 필드
#     issue_branch      : 이터레이션 브랜치를 가른 이슈 브랜치
#     iteration         : 시작하거나 잇는 이터레이션의 회차
#     debate            : resume일 때, 설계 토론의 상태 (draft, round_1, round_2, round_3)
#     overview          : 커밋된 개요의 status (open, done)
#     parcels           : 끝나지 않은 parcel의 목록. {"file", "status" (todo, doing, stopped), "branch" (값을 parcel 브랜치에서 읽었으면)}
#     draft_files       : 이슈의 설계 문서 (PRD.md, iteration.md, decision/*.md, plan/*.md)에 있는 커밋하지 않은 변경
#     other_issue_files : 이슈 디렉토리 아래의 그 밖의 커밋하지 않은 변경
#   실행 스킬 (execute)이 더하는 필드. overview와 parcels는 설계 스킬과 같다
#     call_branch      : 부른 때의 브랜치 (parcel 브랜치를 가르고 머지하는 브랜치). 지을 수 없으면 없다
#     on_parcel_branch : 지금 브랜치가 이 이슈의 parcel 브랜치인지 (true, false)
#     current_parcel   : on_parcel_branch가 true일 때, 그 parcel의 파일
#     runnable         : 실행할 parcel의 파일을 실행할 차례로 둔 목록. 끊긴 parcel이 먼저이고, 그다음은 waits가 모두 끝난 todo다
#     interrupted      : 끊긴 parcel의 목록. {"file", "status" (parcel 브랜치의 값 todo, doing, done), "branch"}
#     waiting          : 기다리는 중인 parcel의 목록. {"file", "waits" (아직 끝나지 않은 기다리는 parcel의 번호)}
#     stopped          : 멈춘 parcel의 목록. {"file", "branch", "previous" (앞 이터레이션에서 멈췄으면 true)}
#   이터레이션 스킬 (iterate)이 더하는 필드. overview, issue_branch, parcels는 설계 스킬과 같다
#     iteration        : 진행 중인 이터레이션이나 다음 이터레이션의 회차
#     iteration_branch : 진행 중인 이터레이션의 브랜치. 이터레이션 사이면 없다
#     design_done      : 진행 중인 이터레이션의 설계가 끝났는지 (true, false)
#     runnable, interrupted, waiting, stopped : 기록의 마지막 항목이 execution일 때, 실행 스킬과 같다
#   이슈 스킬 (issue)이 더하는 필드. 둘째 인자가 없을 때 (start)
#     next_number        : 다음 번호. 작업 트리의 이슈의 색인, 기본 시작점의 이슈의 색인, 로컬과 원격의 이슈 브랜치에 있는 번호 가운데
#                          가장 큰 수에 1을 더한 수. 색인이 둘 다 없으면 색인 대신 지금 브랜치와 기본 시작점에 커밋된 doc/issue 아래의
#                          디렉토리를 센다. 하나도 없으면 1이다
#     start_point        : 기본 시작점의 참조 (refs/remotes/{원격}/{브랜치}, 원격이 없으면 refs/heads/{지금 브랜치}). 정하지 못했으면 없다
#     start_point_reason : start_point가 없을 때, 정하지 못한 까닭의 코드
#     default_remote     : 기본 브랜치를 읽는 원격. origin이 있으면 origin, 없고 원격이 하나뿐이면 그것. 정하지 못했으면 없다
#     remotes            : 원격의 이름의 목록 (받아 올 원격)
#     interrupted_starts : 끊긴 시작 (로컬의 이슈 브랜치 가운데 개요가 커밋되지 않았거나 status: draft로 커밋된 것)의 목록.
#                          {"issue" (이슈 디렉토리의 이름), "branch" (이슈 브랜치), "draft" (작업 트리에 개요가 있는지 true, false),
#                           "draft_committed" (그 이슈 브랜치에 개요가 draft로 커밋되어 있는지 true, false)}
#     next_number_dirs   : 작업 트리의 doc/issue 아래에서 이름이 {next_number}-로 시작하는 디렉토리의 이름. 심볼릭 링크는 넣지 않는다
#     next_number_symlinks : 작업 트리의 doc/issue 아래에서 이름이 {next_number}-로 시작하는 심볼릭 링크의 이름. 따라가지 않는다
#   interrupted_starts의 draft는 작업 트리의 이슈 디렉토리와 개요가 심볼릭 링크가 아니고 개요가 보통 파일일 때만 true다
#   이슈 스킬 (issue)이 더하는 필드. 둘째 인자가 있을 때
#     issue_branch   : 맞는 이슈 브랜치
#     draft          : resume일 때, 작업 트리에 그 이슈의 개요가 있는지 (true, false)
#     draft_committed : resume일 때, 그 이슈 브랜치에 개요가 draft로 커밋되어 있는지 (true, false)
#     issue_branches : reason이 issue_branch_ambiguous일 때, 맞는 이슈 브랜치의 목록
#   TODO 스킬 (todo)이 더하는 필드. verdict는 start와 blocked뿐이다
#     todo_names    : start일 때, doc/todo 바로 아래에서 쓰인 이름 (디렉토리, 파일, 심볼릭 링크) 가운데 이름이 영어 소문자, 숫자, _만으로
#                     된 것. 바이트 순서다. .으로 시작하는 이름과 목차 README.md는 넣지 않는다. doc이나 doc/todo가 없으면 빈 목록이다
#     branch_reason : start이고 branch가 없을 때, 그 까닭. no_branch (어느 브랜치에도 있지 않다), branch_name_unsafe (이름의 꼴이
#                     맞지 않거나 상한보다 길다. 이름은 내지 않는다)
#   TODO 스킬은 doc/issue, 이슈 브랜치, 프런트매터, 이터레이션의 기록을 읽지 않고, 진행 중인 git의 작업과 yq, jq로 막지 않는다
#   TODO 스킬은 doc/todo를 읽기 전에 GLOBIGNORE를 지우고 shopt (nullglob, dotglob, nocaseglob, failglob, nocasematch)를 끈다.
#   그래서 실행 환경 (BASH_ENV 등)이 정한 그 설정은 todo_names를 바꾸지 않는다
#   코드
#     next    : design  - write_draft (초안부터 쓴다), continue_debate (커밋된 초안에서 토론을 잇는다)
#               execute - run_parcel (실행할 parcel을 차례대로 실행한다), resume_parcel (끊긴 parcel부터 잇는다)
#               iterate - judge_next_iteration (다음 이터레이션이 필요한지 판단한다), call_design (설계 스킬을 부른다),
#                         call_execute (실행 스킬을 부른다), classify_stopped (멈춘 parcel을 가른다),
#                         finish_iteration (이터레이션을 마무리한다), merge_iteration (이터레이션 브랜치를 머지한다)
#               issue   - start_issue (새 이슈를 시작한다), resume_start (끊긴 시작을 잇는다)
#               todo    - write_todo (TODO를 쓴다)
#     reason  : 공통 - git_missing, not_git_repository, not_repository_root, repository_unreadable, document_path_symlink,
#                      issue_directory_missing, issue_argument_invalid, issue_not_found, issue_ambiguous, issue_symlink,
#                      operation_in_progress, yq_missing, yq_not_go, jq_missing, no_branch, branch_name_unsafe,
#                      front_matter_unreadable, status_missing, status_invalid, document_missing,
#                      iteration_record_missing, iteration_record_invalid
#               design - rules_missing, role_files_missing, overview_missing, overview_draft, not_iteration_branch,
#                        issue_branch_record_in_progress, iteration_branch_merged, not_next_iteration,
#                        iteration_record_mismatch, iteration_commits_without_record, design_finished, iteration_finished,
#                        parcel_status_on_iteration_branch
#               execute - rules_missing, role_files_missing, overview_missing, overview_draft, parcel_branch_parent_missing,
#                         plan_empty, parcel_status_on_iteration_branch, parcel_number_duplicate, parcel_waits_invalid,
#                         parcel_waits_cycle, call_branch_not_base, no_parcel_to_run, parcel_stopped
#               iterate - overview_missing, overview_draft, issue_branch_record_in_progress, iteration_branch_merged,
#                         not_next_iteration, call_branch_not_base, issue_finished, iterations_stalled,
#                         iteration_record_mismatch, iteration_commits_without_record, parcel_status_on_iteration_branch,
#                         parcel_number_duplicate, parcel_waits_invalid, parcel_waits_cycle, earlier_parcel_stopped,
#                         only_unrunnable_parcels
#               issue - rules_missing, issue_started, nothing_to_resume, issue_branch_ambiguous,
#                       next_number_too_large (둘째 인자가 없고, 센 번호 가운데 가장 큰 수가 999999999라 다음 번호가 열 자리다).
#                       읽는 git의 명령 (git remote, git for-each-ref, git ls-tree)이나 이슈의 색인을 읽는 명령
#                       (head, git cat-file blob)이 실패하면 repository_unreadable이다. 상한에서 읽기를 멈춘 것은 실패가 아니다.
#                       공통 가운데 issue_directory_missing과 issue_not_found는 내지 않는다. document_path_symlink는
#                       doc/issue/README.md도 가린다. issue_ambiguous와 issue_symlink는 둘째 인자가 있을 때만 낸다.
#                       no_branch는 reason으로 내지 않는다. 개요가 draft로 커밋된 이슈 브랜치는 overview_draft로 막지 않고
#                       끊긴 시작으로 낸다
#               todo - git_missing, not_git_repository, not_repository_root, repository_unreadable, document_path_symlink,
#                      rules_missing (h2/markdown.md, h2/readme.md 가운데 없는 것이 missing_rules에 있다)뿐이다.
#                      document_path_symlink는 doc/issue 대신 doc, doc/README.md, doc/todo, doc/todo/README.md를 가린다.
#                      repository_unreadable은 git status가 실패했을 때와, 디렉토리 doc/todo의 목록을 읽을 수 없을 때 낸다
#     start_point_reason : issue - default_remote_unknown, default_branch_unknown, no_branch, current_branch_in_issue,
#                                  current_branch_unborn
#     notices : unsafe_names_skipped (count. todo에서 doc/todo의 이름을 센 것은 field가 todo_names),
#               long_names_skipped (count. todo에서는 위와 같다), list_truncated (field, count. waits면 file도),
#               iteration_branch_left (branch), parcel_branch_left (file, branch), parcel_waits_discarded (file)
#   하나하나의 뜻은 설명서 sdd/README.md의 "상태 스크립트" 절에 있다.
#
# 종료 코드
#   0 : 판정을 냈다. 진행할 수 없는 상황도 verdict가 blocked인 출력으로 내고 0으로 끝난다.
#   2 : 인자의 수나 스킬의 이름이 틀렸다. 표준 출력에는 아무것도 내지 않고, 표준 오류에 "error: "로 시작하는 한 줄을 낸다.
#   3 : 스크립트가 스스로 실패했다. 표준 출력에는 아무것도 내지 않고, 표준 오류에 "error: "로 시작하는 한 줄을 낸다.
#
# 이름의 꼴
#   이슈 디렉토리 : 숫자로 시작하고 영어 소문자, 숫자, _, -만 쓴다.
#   parcel 파일   : {번호}-{이름}.md이고 번호는 아홉 자리 이하, 이름은 영어 소문자, 숫자, _만 쓴다.
#   브랜치        : 영어 글자, 숫자, /, _, -, .만 쓰고 -로 시작하지 않는다. 원격의 이름도 같다.
#   이슈 브랜치   : (issue) issue/{번호}-{이름}/base이고 번호는 0으로 시작하지 않는 아홉 자리 이하의 수, 이름은 영어 소문자, 숫자, _만 쓴다.
#                   번호를 세는 이슈 디렉토리와 이슈의 색인의 링크의 대상 ({번호}-{이름}, 그 뒤의 / 또는 /README.md)도 같은 꼴이다.
#                   번호가 열 자리 이상인 것은 꼴이 맞지 않는 이름으로 센다. 이슈 브랜치의 꼴이 아닌 issue/ 아래의 브랜치는
#                   이슈 브랜치가 아니므로 세지 않는다.
#   TODO의 이름  : (todo) doc/todo 바로 아래의 이름. 영어 소문자, 숫자, _만 쓴다. .으로 시작하는 이름과 README.md는 세지 않는다.
#   그 밖의 파일  : /로 가른 조각마다 영어 글자, 숫자, _, -, .만 쓰고 -나 .로 시작하지 않는다.
#   꼴이 맞지 않는 이름은 unsafe_names_skipped로 센다.
#
# 출력의 상한
#   이름 하나 (이슈 디렉토리, parcel 파일, 브랜치, TODO의 이름)는 NAME_MAX 바이트, 경로 하나는 PATH_MAX 바이트까지만 낸다.
#   넘는 이름은 옮기지 않고 long_names_skipped로 센다. 지금 브랜치의 이름이 넘으면 branch_name_unsafe다 (todo에서는 branch_reason).
#   목록 (changed_files, draft_files, other_issue_files, parcels, runnable, interrupted, waiting, stopped, notices,
#   remotes, interrupted_starts, next_number_dirs, next_number_symlinks, issue_branches, todo_names)은
#   LIST_MAX 항목까지만 내고, 남은 수를 list_truncated (field, count)로 낸다.
#
# 프런트매터를 읽는 방법
#   문서는 git의 커밋에서 읽는다 (git ls-tree로 보통 파일인지 본 뒤 git cat-file blob). 문서를 읽을 때는 작업 트리의 파일과
#   로컬 설정의 변환 (textconv, 필터), 페이저를 거치지 않는다. 다른 브랜치의 문서도 파일을 쓰지 않고 파이프로 넘긴다.
#   다만 바뀐 파일을 읽는 git status는 저장소에 설정된 필터 (clean 필터 등)를 실행할 수 있다.
#   첫 줄이 ---이고 닫는 --- 줄까지가 FRONT_MATTER_MAX 바이트 안이며, & (앵커)와 * (별칭)이 든 줄이 없는 것만 읽는다.
#   주석과 따옴표 안의 &와 *도 읽지 않는 까닭이 된다. awk로 두 --- 줄 사이만 꺼내 Go로 쓴 yq로 JSON으로 바꾸고,
#   jq로 값을 검사한다. 본문은 yq에 넘기지 않는다.
#   yq와 jq의 식은 이 파일에 적힌 고정된 글이다. 읽은 값은 식에 끼워 넣지 않는다.
#   waits의 항목이 정수인지는 꺼낸 YAML을 yq에 한 번 더 넘겨 태그 (!!int)로 본다. jq가 수를 글로 바꾸는 방법에 기대지 않는다.
#   본문은 이터레이션 스킬이 이터레이션이 나아갔는지를 가릴 때만 읽는다. 머지 커밋과 그 첫째 부모의 개요에서
#   Action 절의 체크된 항목의 수를 세어 견주고, 수만 쓴다. 개요는 BODY_MAX 바이트까지만 읽는다.
#   이슈 스킬은 이슈의 색인 (doc/issue/README.md)의 본문을 읽는다. 작업 트리의 색인과 기본 시작점에 커밋된 색인에서
#   링크의 대상만 꺼내, 이슈 디렉토리의 꼴인 것의 번호만 쓴다. 색인도 BODY_MAX 바이트까지만 읽는다.
#   링크는 awk가 줄을 한 번씩만 훑어 찾고, bash에는 가장 큰 번호와 번호가 열 자리 이상인 링크의 수만 넘긴다.
#   커밋된 doc/issue 아래의 디렉토리는 git ls-tree -d의 항목 가운데 모드가 040000인 것만 센다 (서브모듈의 항목은 160000이다).
#
# 바깥 명령은 git, yq, jq, awk, head, find만 쓴다.
# bash 3.2에서 돈다.

set -u
# 글자의 범위 ([a-z] 등)가 ASCII 밖의 글자를 받지 않게 하고, awk가 바이트 단위로 세게 한다.
export LC_ALL=C

# 바깥 명령의 오류 글은 저장소의 절대 경로를 싣는다. 그래서 표준 오류를 버리고, 스크립트의 메시지만 표준 오류였던 fd 3으로 낸다.
# 이 줄 뒤로는 스크립트 자신의 오류 (set -u가 잡은 변수 등)도 보이지 않는다. 고칠 때는 이 줄을 잠시 빼고 돌린다.
exec 3>&2 2> /dev/null

# git이 저장소를 바꾸지 않게 한다. 선택적인 잠금 (인덱스의 갱신)을 하지 않고, 프롬프트를 띄우지 않는다.
export GIT_OPTIONAL_LOCKS=0
export GIT_TERMINAL_PROMPT=0
# git이 네트워크로 나가지 않게 한다. 부분 클론의 지연 페치를 끄고, 모든 전송을 거부한다 (빈 목록은 허락하는 전송이 없다는 뜻이다).
export GIT_NO_LAZY_FETCH=1
export GIT_ALLOW_PROTOCOL=''

# 프런트매터 (여는 --- 줄부터 닫는 --- 줄까지)의 크기의 상한 (바이트). 넘으면 읽을 수 없는 것으로 낸다.
# 이터레이션의 기록은 항목 하나가 70바이트 안팎이라 이 값은 이터레이션 200개쯤이다.
readonly FRONT_MATTER_MAX=16384
# 출력의 상한. 이름 하나, 경로 하나 (바이트), 목록 하나의 항목 수.
# 이름이 NAME_MAX 안이면 이슈 디렉토리와 parcel 파일로 만든 경로 (doc/issue/{이슈}/plan/{parcel})도 PATH_MAX 안이다.
readonly NAME_MAX=200
readonly PATH_MAX=512
readonly LIST_MAX=100
# 이터레이션이 나아갔는지를 가릴 때 개요의 본문에서 읽는 크기의 상한 (바이트).
readonly BODY_MAX=1048576
# 이름이 한 줄에 하나씩인 git의 출력 (원격, 참조)을 끝까지 읽었다는 표지. 원격과 참조의 이름에는 공백이 들 수 없어 이름과 섞이지 않는다.
readonly READ_OK='#ok end'
# 이슈의 색인을 끝까지 읽었다는 표지. 색인의 마지막 줄이 이것일 때만 awk가 수를 찍는다.
readonly INDEX_END='#index read end'
# 스크립트가 이슈 브랜치로 읽는 가장 큰 번호 (아홉 자리). 다음 번호가 이것을 넘으면 스크립트가 다시 읽지 못할 번호라 내지 않는다.
readonly ISSUE_NUMBER_MAX=999999999

# 글자의 검사에 쓰는 정규식. 모두 ^와 $로 값 전체를 묶는다.
# =~의 오른쪽에서는 따옴표 없이 풀어야 정규식으로 읽힌다.
readonly RE_SKILL='^(design|execute|iterate|issue|todo)$'
# 이슈를 가리키는 글 : 영어 글자, 숫자, _, ., /, #, -만. -로 시작하는 것, /로 시작하는 것, ..가 든 것은 따로 거부한다.
readonly RE_ISSUE_TEXT='^[A-Za-z0-9_./#-]+$'
readonly RE_ISSUE_NAME='^[0-9][a-z0-9_-]*$'
readonly RE_DIGITS='^[0-9]+$'
readonly RE_BRANCH='^[A-Za-z0-9/_.-]+$'
readonly RE_SEGMENT='^[A-Za-z0-9_][A-Za-z0-9_.-]*$'
# parcel 파일의 번호는 아홉 자리 이하만 받는다. bash의 정수 계산이 넘쳐 다른 번호로 읽히지 않게 하려는 것이다.
readonly RE_PARCEL_FILE='^[0-9]{1,9}-[a-z0-9_]+\.md$'
readonly RE_PARCEL_STEM='^[0-9]{1,9}-[a-z0-9_]+$'
# 번호가 열 자리 이상인 parcel 파일. 꼴이 맞지 않는 이름으로 센다.
readonly RE_PARCEL_LONG_NUMBER='^[0-9]{10,}-[a-z0-9_]+\.md$'
# waits의 태그를 읽는 yq의 식. waits의 태그와, waits가 목록이면 항목마다의 태그를 공백으로 잇는다.
readonly WAITS_TAGS='[.waits | tag] + [.waits | select(tag == "!!seq") | .[] | tag] | join(" ")'
readonly RE_WAITS_TAGS='^!!seq( !!int)*$'
# read_waits가 낸 글 : ok 뒤에 0보다 큰 아홉 자리 이하의 수가 공백으로 이어진다.
readonly RE_WAITS='^ok( [1-9][0-9]{0,8})*$'
# 이터레이션 브랜치 : {앞부분}/{회차}/base. 회차는 0으로 시작하지 않는 아홉 자리 이하의 수다.
readonly RE_ITERATION_BRANCH='^(.+)/([1-9][0-9]{0,8})/base$'
# 같은 앞부분 아래의 브랜치 : {회차}/{나머지}. 나머지는 base이거나 parcel 파일의 이름에서 .md를 뺀 것이다.
readonly RE_ROUND_BRANCH='^([1-9][0-9]{0,8})/(.+)$'
readonly RE_OBJECT_ID='^[0-9a-f]{40}([0-9a-f]{24})?$'
readonly RE_CODE='^[a-z_]+$'
# JSON의 문자열로 낼 수 있는 글. 따옴표, \, 제어 문자가 없어서 그대로 감싸도 된다.
readonly RE_JSON_SAFE='^[A-Za-z0-9/_.-]*$'
# 이슈 스킬이 읽는 이슈 브랜치 : issue/{번호}-{이름}/base. 번호는 0으로 시작하지 않는 아홉 자리 이하의 수, 이름은 영어 소문자, 숫자, _다.
readonly RE_ISSUE_BRANCH='^issue/([1-9][0-9]{0,8})-([a-z0-9_]+)/base$'
# 번호가 열 자리 이상인 것. 이슈 브랜치, 이슈 디렉토리, 색인의 링크 모두 꼴이 맞지 않는 이름으로 센다.
readonly RE_ISSUE_BRANCH_LONG_NUMBER='^issue/[1-9][0-9]{9,}-[a-z0-9_]+/base$'
# 이슈 스킬이 번호를 세는 이슈 디렉토리의 이름 : {번호}-{이름}. 이슈 브랜치의 {번호}-{이름}과 같은 꼴이다.
readonly RE_ISSUE_DIR='^([1-9][0-9]{0,8})-[a-z0-9_]+$'
readonly RE_ISSUE_DIR_LONG_NUMBER='^[1-9][0-9]{9,}-[a-z0-9_]+$'
# 이슈의 색인 (doc/issue/README.md)의 링크의 대상 가운데 이슈 디렉토리를 가리키는 것의 꼴은 index_link_summary의 awk 식에 있다.
# 이슈의 브랜치로 보이는 브랜치 : issue/{번호}-{이름}/으로 시작한다. 이슈 브랜치, 이터레이션 브랜치, parcel 브랜치가 여기에 든다.
readonly RE_IN_ISSUE_BRANCH='^issue/[1-9][0-9]*-[a-z0-9_]+/'

# 설계 스킬이 읽는 설치된 규칙 (.claude/rules/ 아래)과 역할의 지침 (스킬의 디렉토리 아래).
readonly DESIGN_RULES='sdd/issue.md sdd/issue_readme.md sdd/issue_prd.md sdd/issue_decision.md sdd/issue_plan.md h2/markdown.md h2/readme.md'
readonly DESIGN_ROLES='roles/common.md roles/verifier.md roles/opponent.md roles/first_reader.md'
# 실행 스킬이 읽는 설치된 규칙과 역할의 지침. 이터레이션 스킬은 둘 다 읽지 않는다.
readonly EXECUTE_RULES='sdd/issue.md sdd/issue_plan.md h2/markdown.md h2/readme.md'
readonly EXECUTE_ROLES='roles/common.md roles/executor.md roles/reviewer.md'
# 이슈 스킬이 읽는 설치된 규칙. 설계 스킬과 같은 일곱이고, 역할의 지침은 없다.
readonly ISSUE_RULES=$DESIGN_RULES
# TODO 스킬이 읽는 설치된 규칙. h2의 문서 형식 규칙 둘이고, 역할의 지침은 없다.
readonly TODO_RULES='h2/markdown.md h2/readme.md'
# TODO 스킬이 doc/todo 바로 아래에서 쓰인 이름으로 내는 이름 : 영어 소문자, 숫자, _만.
readonly RE_TODO_NAME='^[a-z0-9_]+$'

# ============================================================
# 출력
# ============================================================

verdict=''
# 맨 위 필드. 이름과 JSON 값을 같은 차례로 담는다. verdict와 notices는 emit이 앞과 끝에 둔다.
field_names=()
field_values=()
# notices의 객체 (JSON).
notices=()
# 꼴이 맞지 않아 옮기지 않은 이름의 수.
unsafe_count=0
# 상한을 넘어 옮기지 않은 이름의 수.
long_count=0
# quote가 만든 JSON 문자열.
quoted=''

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

# quote {글} : 글을 JSON 문자열로 감싸 quoted에 둔다. 낼 수 없는 글이면 스크립트의 잘못이므로 실패한다.
quote() {
    if ! [[ $1 =~ $RE_JSON_SAFE ]] || [ "${#1}" -gt "$PATH_MAX" ]; then
        internal_error
    fi
    quoted="\"$1\""
}

# put {이름} {JSON 값} : 맨 위 필드를 더한다. 같은 이름이 있으면 값을 바꾼다.
put() {
    local i=0
    while [ "$i" -lt "${#field_names[@]}" ]; do
        if [ "${field_names[i]}" = "$1" ]; then
            field_values[i]=$2
            return 0
        fi
        i=$((i + 1))
    done
    field_names+=("$1")
    field_values+=("$2")
}

# put_string {이름} {글}
put_string() {
    quote "$2"
    put "$1" "$quoted"
}

# put_list {이름} {글...} : 문자열의 목록을 더한다. LIST_MAX 항목을 넘으면 앞의 것만 내고 남은 수를 알린다.
put_list() {
    local name=$1
    local list='' item count=0
    shift
    for item in "$@"; do
        count=$((count + 1))
        if [ "$count" -gt "$LIST_MAX" ]; then
            continue
        fi
        quote "$item"
        list+=${list:+,}$quoted
    done
    put "$name" "[$list]"
    truncated "$name" "$count"
}

# truncated {필드} {항목 수} : 항목 수가 LIST_MAX를 넘으면 남은 수를 notices에 낸다.
truncated() {
    if [ "$2" -gt "$LIST_MAX" ]; then
        quote "$1"
        notices+=("{\"code\":\"list_truncated\",\"field\":$quoted,\"count\":$(($2 - LIST_MAX))}")
    fi
}

# notice {코드} [{대상의 이름} {글}]... : notices에 객체 하나를 더한다.
notice() {
    local object
    quote "$1"
    object="\"code\":$quoted"
    shift
    while [ "$#" -ge 2 ]; do
        quote "$2"
        object+=",\"$1\":$quoted"
        shift 2
    done
    notices+=("{$object}")
}

# emit : 모은 필드를 JSON 객체 하나로 표준 출력에 낸다.
emit() {
    local body i=0 list='' item
    quote "$verdict"
    body="\"verdict\":$quoted"
    # reason과 next를 verdict 바로 뒤에 두고, 나머지는 더한 차례로 둔다.
    while [ "$i" -lt "${#field_names[@]}" ]; do
        case ${field_names[i]} in
            reason | next) body+=",\"${field_names[i]}\":${field_values[i]}" ;;
        esac
        i=$((i + 1))
    done
    i=0
    while [ "$i" -lt "${#field_names[@]}" ]; do
        case ${field_names[i]} in
            reason | next) ;;
            *) body+=",\"${field_names[i]}\":${field_values[i]}" ;;
        esac
        i=$((i + 1))
    done
    if [ "$unsafe_count" -gt 0 ]; then
        notices+=("{\"code\":\"unsafe_names_skipped\",\"count\":$unsafe_count}")
    fi
    if [ "$long_count" -gt 0 ]; then
        notices+=("{\"code\":\"long_names_skipped\",\"count\":$long_count}")
    fi
    # notices도 LIST_MAX 항목까지만 낸다. 넘으면 마지막에 남은 수를 하나 더한다.
    local count=0
    for item in ${notices[@]+"${notices[@]}"}; do
        count=$((count + 1))
        if [ "$count" -gt "$LIST_MAX" ]; then
            continue
        fi
        list+=${list:+,}$item
    done
    if [ "$count" -gt "$LIST_MAX" ]; then
        list+=",{\"code\":\"list_truncated\",\"field\":\"notices\",\"count\":$((count - LIST_MAX))}"
    fi
    body+=",\"notices\":[$list]"
    printf '{%s}\n' "$body"
}

# blocked {코드} : verdict를 blocked로 내고 끝낸다. 진행할 수 없는 것도 판정이므로 0으로 끝난다.
blocked() {
    [[ $1 =~ $RE_CODE ]] || internal_error
    verdict=blocked
    put_string reason "$1"
    emit
    exit 0
}

# blocked_at {코드} {파일} [{읽은 브랜치}] : 까닭이 된 파일 (그리고 그 파일을 읽은 브랜치)과 함께 blocked를 낸다.
blocked_at() {
    put_string file "$2"
    if [ "$#" -ge 3 ] && [ -n "$3" ]; then
        put_string read_branch "$3"
    fi
    blocked "$1"
}

# ============================================================
# 이름과 목록
# ============================================================

# is_safe_path {경로} : 경로의 조각이 모두 꼴에 맞는다 (위의 "이름의 꼴"의 그 밖의 파일).
is_safe_path() {
    local rest=$1 piece
    [ -n "$rest" ] || return 1
    while :; do
        piece=${rest%%/*}
        [[ $piece =~ $RE_SEGMENT ]] || return 1
        if [ "$piece" = "$rest" ]; then
            return 0
        fi
        rest=${rest#*/}
    done
}

# count_skipped {이름} {상한} : 꼴이 맞지 않는 이름이 상한을 넘는지에 따라 long_count나 unsafe_count를 센다.
#   꼴과 길이를 함께 넘으면 long_count로 센다. 길이를 먼저 보아야, 긴 이름의 글을 정규식에 넣지 않고 셀 수 있다.
count_skipped() {
    if [ "${#1}" -gt "$2" ]; then
        long_count=$((long_count + 1))
    else
        unsafe_count=$((unsafe_count + 1))
    fi
}

# sorted : 배열 sort_items를 바이트 순서로 정렬한다. 항목이 적어 삽입 정렬로 한다.
sort_items=()
sorted() {
    local i j item
    i=1
    while [ "$i" -lt "${#sort_items[@]}" ]; do
        item=${sort_items[i]}
        j=$((i - 1))
        while [ "$j" -ge 0 ] && [[ ${sort_items[j]} > $item ]]; do
            sort_items[j + 1]=${sort_items[j]}
            j=$((j - 1))
        done
        sort_items[j + 1]=$item
        i=$((i + 1))
    done
}

# ============================================================
# git
# ============================================================

# g {인자...} : 저장소를 바꾸지 않게 git을 실행한다. 페이저와 fsmonitor를 쓰지 않는다.
g() {
    git --no-pager --no-optional-locks -c core.fsmonitor=false -c core.quotePath=false "$@"
}

# has_branch {브랜치} : 로컬 브랜치가 있고 커밋을 가리킨다.
has_branch() {
    g rev-parse --verify --quiet "refs/heads/$1^{commit}" > /dev/null
}

# ============================================================
# 프런트매터
# ============================================================

# front_json : read_front_matter가 읽은 프런트매터 (JSON). front_block : 두 --- 줄 사이의 YAML 그대로.
front_json=''
front_block=''

# read_front_matter {참조} {경로} : 그 커밋의 파일에서 프런트매터를 읽어 front_json에 둔다.
#   돌려주는 값 : 0 읽었다, 1 파일이 없다, 2 읽을 수 없다 (보통 파일이 아니다, 프런트매터가 없거나 닫히지 않았다,
#   상한을 넘었다, 앵커나 별칭이 있다, YAML로 읽히지 않는다).
read_front_matter() {
    local ref=$1 path=$2 entry='' meta mode rest type oid block
    front_json=''
    front_block=''
    IFS= read -r -d '' entry < <(g ls-tree -z "$ref" -- "$path")
    if [ -z "$entry" ]; then
        return 1
    fi
    # ls-tree의 한 항목 : {모드} {종류} {오브젝트}\t{경로}
    meta=${entry%%$'\t'*}
    mode=${meta%% *}
    rest=${meta#* }
    type=${rest%% *}
    oid=${rest#* }
    # 심볼릭 링크 (120000)와 서브모듈 (160000)은 따라가지 않는다.
    case $mode in
        100644 | 100755) ;;
        *) return 2 ;;
    esac
    if [ "$type" != blob ] || ! [[ $oid =~ $RE_OBJECT_ID ]]; then
        return 2
    fi
    # 첫 줄이 ---이고 닫는 --- 줄이 상한 안에 있으면 두 --- 줄 사이만 찍는다.
    # CR이 든 줄, 앵커 (&)와 별칭 (*)이 든 줄이 있으면 읽지 않는다. 별칭은 YAML을 읽을 때 값을 부풀릴 수 있다.
    block=$(g cat-file blob "$oid" | head -c $((FRONT_MATTER_MAX + 1)) | awk -v max="$FRONT_MATTER_MAX" '
        NR == 1 {
            if ($0 != "---") exit 1
            size = 4
            next
        }
        {
            size += length($0) + 1
            if (size > max) exit 1
            if (index($0, "\r") > 0 || index($0, "&") > 0 || index($0, "*") > 0) exit 1
            if ($0 == "---") { closed = 1; exit 0 }
            print
        }
        END { if (!closed) exit 1 }
    ') || return 2
    # --front-matter는 표준 입력을 받아도 임시 파일을 쓰므로 쓰지 않는다. 꺼낸 YAML만 넘긴다.
    # 프런트매터가 비었으면 (두 --- 줄이 붙어 있으면) 값이 없는 것 (null)이다.
    if [ -z "$block" ]; then
        front_json=null
        return 0
    fi
    front_block=$block
    front_json=$(printf '%s\n' "$block" | yq -p=yaml -o=json -I=0 '.') || return 2
    if [ -z "$front_json" ]; then
        return 2
    fi
    return 0
}

# status_value : read_status가 읽은 status의 값. 받는 값일 때만 든다.
status_value=''

# read_status {참조} {경로} {받는 값 (공백으로 가른)} : 문서의 status를 읽어 status_value에 둔다.
#   돌려주는 값 : 0 받는 값이다, 1 파일이 없다, 2 읽을 수 없다, 3 status가 없다, 4 받는 값이 아니다 (문자열이 아닌 것 포함).
read_status() {
    local result
    status_value=''
    read_front_matter "$1" "$2"
    result=$?
    if [ "$result" -ne 0 ]; then
        return "$result"
    fi
    # 받는 값은 --arg로 넘긴다. 읽은 값이 받는 값이 아니면 그 글 대신 #invalid를 낸다.
    result=$(printf '%s\n' "$front_json" | jq -r --arg allowed "$3" '
        if type != "object" or (has("status") | not) then "#missing"
        elif (.status | type) == "string" and (.status as $s | $allowed | split(" ") | any(. == $s)) then .status
        else "#invalid"
        end
    ') || return 2
    case $result in
        '#missing') return 3 ;;
        '#invalid') return 4 ;;
    esac
    # jq가 받는 값만 내므로 여기의 값은 받는 값 가운데 하나다. 그래도 꼴을 한 번 더 본다.
    [[ $result =~ $RE_CODE ]] || return 4
    status_value=$result
    return 0
}

# require_status {참조} {경로} {받는 값} {파일이 없을 때의 코드} {읽은 브랜치 (지금 브랜치면 빈 글)}
#   read_status가 실패하면 그 까닭으로 blocked를 낸다.
require_status() {
    read_status "$1" "$2" "$3"
    case $? in
        0) return 0 ;;
        1) blocked_at "$4" "$2" "$5" ;;
        2) blocked_at front_matter_unreadable "$2" "$5" ;;
        3) blocked_at status_missing "$2" "$5" ;;
        *) blocked_at status_invalid "$2" "$5" ;;
    esac
}

# record_items : read_record가 읽은 기록. 항목마다 "{number}:{status}:{debate}"를 ,로 이은 글이다. 빈 목록이면 빈 글이다.
record_items=''

# read_record {참조} {경로} : 이터레이션의 기록을 읽어 record_items에 둔다.
#   돌려주는 값 : 0 읽었다, 1 파일이 없다, 2 읽을 수 없다, 4 규칙에 맞지 않는다.
#   규칙 : iterations가 목록이고, 항목마다 number가 1부터 차례로 이어지는 정수이고, status와 debate가 규칙의 값이다.
#   status가 design이면 debate는 done이 아니고, execution이나 done이면 debate는 done이다. 마지막이 아닌 항목은 done이다.
read_record() {
    local result
    record_items=''
    read_front_matter "$1" "$2"
    result=$?
    if [ "$result" -ne 0 ]; then
        return "$result"
    fi
    result=$(printf '%s\n' "$front_json" | jq -r '
        def item_ok($i; $last):
            type == "object"
            and (.number | type) == "number" and (.number | tostring) == (($i + 1) | tostring)
            and (.status | type) == "string" and (.debate | type) == "string"
            and (
                (.status == "design" and (.debate as $d | ["draft", "round_1", "round_2", "round_3"] | any(. == $d)))
                or ((.status == "execution" or .status == "done") and .debate == "done")
            )
            and ($last or .status == "done");
        if type != "object" or (has("iterations") | not) or (.iterations | type) != "array" then "#invalid"
        else
            .iterations as $items
            | ($items | length) as $n
            | if [range(0; $n)] | all(. as $i | $items[$i] | item_ok($i; $i == $n - 1))
              then "ok " + ([$items[] | "\(.number):\(.status):\(.debate)"] | join(","))
              else "#invalid"
              end
        end
    ') || return 2
    if [[ $result != 'ok '* ]]; then
        return 4
    fi
    record_items=${result#ok }
    # jq가 받는 값만 내므로 여기의 글은 수, 코드, :, ,뿐이다. 그래도 꼴을 한 번 더 본다.
    [[ $record_items =~ ^[a-z0-9_:,]*$ ]] || return 4
    return 0
}

# require_record {참조} {경로} {읽은 브랜치 (지금 브랜치면 빈 글)} : read_record가 실패하면 그 까닭으로 blocked를 낸다.
require_record() {
    read_record "$1" "$2"
    case $? in
        0) return 0 ;;
        1) blocked_at iteration_record_missing "$2" "$3" ;;
        2) blocked_at front_matter_unreadable "$2" "$3" ;;
        *) blocked_at iteration_record_invalid "$2" "$3" ;;
    esac
}

# ============================================================
# 인자
# ============================================================

# 이슈 스킬만 둘째 인자 없이 부를 수 있다. TODO 스킬은 둘째 인자를 받지 않는다. 그 밖의 인자의 수는 틀린 것이다.
if [ "$#" -eq 1 ] && { [ "$1" = issue ] || [ "$1" = todo ]; }; then
    skill=$1
    issue_text=''
    has_issue_text=no
elif [ "$#" -ge 2 ] && [ "$1" = todo ]; then
    usage 'usage: state.sh todo'
elif [ "$#" -eq 2 ]; then
    skill=$1
    issue_text=$2
    has_issue_text=yes
else
    usage 'usage: state.sh SKILL ISSUE'
fi
# 받지 않는 값은 표준 오류에 옮기지 않는다.
if ! [[ $skill =~ $RE_SKILL ]]; then
    usage 'unknown skill: use design, execute, iterate, issue or todo'
fi

# ============================================================
# 공통 1. 저장소
# ============================================================

if ! command -v git > /dev/null; then
    blocked git_missing
fi
inside=$(g rev-parse --is-inside-work-tree) || blocked not_git_repository
if [ "$inside" != true ]; then
    blocked not_git_repository
fi
repo_prefix=$(g rev-parse --show-prefix) || blocked not_git_repository
if [ -n "$repo_prefix" ]; then
    blocked not_repository_root
fi

# 문서의 경로가 심볼릭 링크면 저장소 밖을 읽게 된다.
# TODO 스킬은 doc/issue를 읽지 않으므로 그것 대신 TODO의 경로 넷을 가린다. doc이나 doc/todo가 없는 것은 첫 TODO를 쓰는 저장소라 막지 않는다.
if [ "$skill" = todo ]; then
    if [ -L doc ] || [ -L doc/README.md ] || [ -L doc/todo ] || [ -L doc/todo/README.md ]; then
        blocked document_path_symlink
    fi
elif [ -L doc ] || [ -L doc/issue ]; then
    blocked document_path_symlink
fi
# 이슈 스킬은 이슈의 색인도 읽으므로 그것도 가린다. doc/issue가 없는 것은 첫 이슈를 시작하는 저장소라 막지 않는다.
if [ "$skill" = todo ]; then
    :
elif [ "$skill" = issue ]; then
    if [ -L doc/issue/README.md ]; then
        blocked document_path_symlink
    fi
elif ! [ -d doc/issue ]; then
    blocked issue_directory_missing
fi

# ============================================================
# 공통 2. 부른 때부터 바뀌어 있던 파일
# ============================================================
# git status의 -z 출력을 NUL로 끊어 읽는다. 이름에 줄바꿈이 있어도 한 항목이다.
# 항목은 "XY 경로"이고, 이름을 바꾼 항목 (R, C)은 다음 항목이 옛 경로다.
# 명령이 성공하면 끝에 표지 #ok를 더해, 표지가 없으면 읽지 못한 것으로 본다. 항목은 4글자 이상이라 표지와 섞이지 않는다.

changed_files=()
status_ok=no
skip_next=no
while IFS= read -r -d '' entry; do
    if [ "$skip_next" = yes ]; then
        skip_next=no
        continue
    fi
    if [ "$entry" = '#ok' ]; then
        status_ok=yes
        continue
    fi
    xy=${entry:0:2}
    path=${entry:3}
    case $xy in
        R* | C* | ?R | ?C) skip_next=yes ;;
    esac
    if [ "${#path}" -le "$PATH_MAX" ] && is_safe_path "$path"; then
        changed_files+=("$path")
    else
        count_skipped "$path" "$PATH_MAX"
    fi
done < <(g status --porcelain=v1 -z --untracked-files=all && printf '#ok\0')
if [ "$status_ok" != yes ]; then
    blocked repository_unreadable
fi
sort_items=(${changed_files[@]+"${changed_files[@]}"})
sorted
changed_files=(${sort_items[@]+"${sort_items[@]}"})

# ============================================================
# 공통 3. 이슈
# ============================================================
# doc/issue 아래의 디렉토리 가운데 이름이 꼴에 맞는 것만 이슈로 읽는다.
# 이슈를 가리키는 글은 꼴을 본 뒤 앞의 #, ./, doc/issue/와 끝의 /를 떼고, 수만 남으면 번호로, 아니면 이름으로 견준다.
# 이슈 스킬은 여기서 글의 꼴만 본다. 글은 먼저 로컬의 이슈 브랜치와 견주므로, 견주는 것은 이슈 스킬의 판정 (run_issue)이 한다.
# TODO 스킬은 이슈를 읽지 않는다.

# issue_key_of_text : 이슈를 가리키는 글 (issue_text)의 꼴을 보고, 견줄 글을 key에 둔다. 꼴이 아니면 blocked다.
issue_key_of_text() {
    if ! [[ $issue_text =~ $RE_ISSUE_TEXT ]] || [[ $issue_text == -* || $issue_text == /* || $issue_text == *..* ]]; then
        blocked issue_argument_invalid
    fi
    key=${issue_text#'#'}
    key=${key#./}
    key=${key#doc/issue/}
    key=${key%/}
}

# check_issue_symlink : 이슈 디렉토리 (issue_dir)와 그 아래의 모든 것에 심볼릭 링크가 없어야 한다. 작업 트리를 본다.
#   디렉토리가 작업 트리에 없으면 볼 것이 없다.
check_issue_symlink() {
    local links
    if [ -L "$issue_dir" ]; then
        blocked issue_symlink
    fi
    if ! [ -e "$issue_dir" ]; then
        return 0
    fi
    links=$(find "$issue_dir" -type l -print) || blocked repository_unreadable
    if [ -n "$links" ]; then
        blocked issue_symlink
    fi
}

issue=''
issue_dir=''
key=''
if [ "$skill" = todo ]; then
    put_list changed_files ${changed_files[@]+"${changed_files[@]}"}
elif [ "$skill" = issue ]; then
    if [ "$has_issue_text" = yes ]; then
        issue_key_of_text
    fi
    put_list changed_files ${changed_files[@]+"${changed_files[@]}"}
else
    issue_names=()
    for entry in doc/issue/*; do
        if ! [ -d "$entry" ]; then
            continue
        fi
        name=${entry#doc/issue/}
        if [ "${#name}" -le "$NAME_MAX" ] && [[ $name =~ $RE_ISSUE_NAME ]]; then
            issue_names+=("$name")
        else
            count_skipped "$name" "$NAME_MAX"
        fi
    done

    issue_key_of_text
    matches=()
    for name in ${issue_names[@]+"${issue_names[@]}"}; do
        if [[ $key =~ $RE_DIGITS ]]; then
            if [ "${name%%-*}" = "$key" ]; then
                matches+=("$name")
            fi
        elif [ "$name" = "$key" ]; then
            matches+=("$name")
        fi
    done
    if [ "${#matches[@]}" -eq 0 ]; then
        blocked issue_not_found
    fi
    if [ "${#matches[@]}" -gt 1 ]; then
        blocked issue_ambiguous
    fi
    issue=${matches[0]}
    issue_dir=doc/issue/$issue
    put_string issue "$issue"
    put_list changed_files ${changed_files[@]+"${changed_files[@]}"}
    check_issue_symlink
fi

# ============================================================
# 공통 4. 진행 중인 git의 작업
# ============================================================
# TODO 스킬은 막지 않는다. 진행 중인 작업이 있으면 스킬이 커밋하지 못한 것으로 알린다.

if [ "$skill" != todo ]; then
    for marker in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
        marker_path=$(g rev-parse --git-path "$marker") || blocked repository_unreadable
        if [ -e "$marker_path" ]; then
            blocked operation_in_progress
        fi
    done
fi

# ============================================================
# 공통 5. 도구
# ============================================================
# Go로 쓴 yq는 버전에 저장소의 주소 (mikefarah/yq)와 v4를 낸다. Python으로 쓴 yq는 "yq 3.x"처럼 낸다.
# TODO 스킬은 프런트매터를 읽지 않고 yq와 jq를 쓰지 않으므로 보지 않는다.

if [ "$skill" != todo ]; then
    if ! command -v yq > /dev/null; then
        blocked yq_missing
    fi
    yq_version=$(yq --version < /dev/null) || blocked yq_not_go
    if [[ $yq_version != *'mikefarah/yq'* || $yq_version != *' version v4.'* ]]; then
        blocked yq_not_go
    fi
    if ! command -v jq > /dev/null; then
        blocked jq_missing
    fi
fi

# ============================================================
# 스킬마다 1. 설치된 규칙과 역할의 지침
# ============================================================
# 설계 스킬과 실행 스킬은 설치된 규칙과 그 스킬의 역할의 지침을 읽는다. 이터레이션 스킬은 둘 다 읽지 않는다.

case $skill in
    design)
        skill_rules=$DESIGN_RULES
        skill_roles=$DESIGN_ROLES
        ;;
    execute)
        skill_rules=$EXECUTE_RULES
        skill_roles=$EXECUTE_ROLES
        ;;
    issue)
        skill_rules=$ISSUE_RULES
        skill_roles=''
        ;;
    todo)
        skill_rules=$TODO_RULES
        skill_roles=''
        ;;
    *)
        skill_rules=''
        skill_roles=''
        ;;
esac

missing=()
for rule in $skill_rules; do
    if ! [ -f ".claude/rules/$rule" ] || ! [ -r ".claude/rules/$rule" ]; then
        missing+=("$rule")
    fi
done
if [ "${#missing[@]}" -gt 0 ]; then
    put_list missing_rules "${missing[@]}"
    blocked rules_missing
fi

# 역할의 지침은 이 스크립트가 든 플러그인의 skills/{스킬}/에 있다. 스크립트는 {플러그인의 루트}/scripts/에 있다.
if [[ ${BASH_SOURCE[0]} == */* ]]; then
    script_dir=${BASH_SOURCE[0]%/*}
else
    script_dir=.
fi
missing=()
for role in $skill_roles; do
    if ! [ -f "$script_dir/../skills/$skill/$role" ] || ! [ -r "$script_dir/../skills/$skill/$role" ]; then
        missing+=("$role")
    fi
done
if [ "${#missing[@]}" -gt 0 ]; then
    put_list missing_roles "${missing[@]}"
    blocked role_files_missing
fi

# ============================================================
# 공통 6. 지금 브랜치
# ============================================================
# 설계 스킬은 어느 브랜치에도 있지 않으면 바로 blocked다.
# 실행 스킬과 이터레이션 스킬은 브랜치가 없어도 실행할 것이 있는지를 함께 내려고 branch를 빈 글로 두고 이어 간다.
# 이슈 스킬도 이어 간다. 원격이 없을 때만 지금 브랜치가 시작점이 되고, 그때 브랜치가 없으면 시작점의 까닭 (no_branch)으로 낸다.
# TODO 스킬은 브랜치가 없어도, 이름의 꼴이 맞지 않아도 막지 않는다. branch를 내지 않고 그 까닭을 branch_reason에 낸다.

branch=''
if head_ref=$(g symbolic-ref --quiet HEAD) && [[ $head_ref == refs/heads/* ]]; then
    branch=${head_ref#refs/heads/}
    if [ "${#branch}" -gt "$NAME_MAX" ] || ! [[ $branch =~ $RE_BRANCH ]] || [[ $branch == -* ]]; then
        if [ "$skill" != todo ]; then
            blocked branch_name_unsafe
        fi
        branch=''
        put_string branch_reason branch_name_unsafe
    else
        put_string branch "$branch"
    fi
elif [ "$skill" = design ]; then
    blocked no_branch
elif [ "$skill" = todo ]; then
    put_string branch_reason no_branch
fi

record_path=$issue_dir/iteration.md
plan_dir=$issue_dir/plan

# ============================================================
# 함수 1. 기록, 개요, 브랜치
# ============================================================

# read_head_record_and_overview : 지금 브랜치의 커밋 (HEAD)에서 이터레이션의 기록과 개요를 읽는다.
#   기록을 먼저 본다. 기록이 없는 것이 이 기록을 쓰기 전에 시작한 이슈의 표시라서, 그런 이슈는 iteration_record_missing으로 가려진다.
#   결과 : head_record (기록), overview (개요의 값. 출력에도 둔다)
read_head_record_and_overview() {
    require_record HEAD "$record_path" ''
    head_record=$record_items
    require_status HEAD "$issue_dir/README.md" 'draft open done' overview_missing ''
    if [ "$status_value" = draft ]; then
        blocked_at overview_draft "$issue_dir/README.md"
    fi
    overview=$status_value
    put_string overview "$overview"
}

# done_count_of {기록} {읽은 브랜치} : 이슈 브랜치의 기록의 항목 수를 done_count에 둔다. 진행 중인 항목이 있으면 blocked다.
done_count_of() {
    local commas
    done_count=0
    if [ -z "$1" ]; then
        return 0
    fi
    case ",$1," in
        *:design:* | *:execution:*)
            blocked_at issue_branch_record_in_progress "$record_path" "$2"
            ;;
    esac
    # 항목 수는 ,의 수에 1을 더한 것이다.
    commas=${1//[^,]/}
    done_count=$((${#commas} + 1))
}

# round_item_of {이터레이션 브랜치의 기록} {이슈 브랜치의 기록} {회차} {읽은 브랜치} : 그 회차의 항목을 round_item에 둔다. 없으면 빈 글이다.
#   이터레이션 브랜치의 기록은 이슈 브랜치의 기록과 같거나, 거기에 그 회차의 항목 하나를 더한 것이어야 한다.
#   두 기록은 읽을 때 차례와 값을 검사했으므로, 항목이 하나 더 있으면 그 회차는 다음 회차다.
round_item_of() {
    local tail_item
    round_item=''
    if [ "$1" = "$2" ]; then
        return 0
    fi
    if [ -z "$2" ]; then
        tail_item=$1
    elif [[ $1 == "$2",* ]]; then
        tail_item=${1#"$2",}
    else
        blocked_at iteration_record_mismatch "$record_path" "$4"
    fi
    if [[ $tail_item == *,* ]] || [[ $tail_item != "$3":* ]]; then
        blocked_at iteration_record_mismatch "$record_path" "$4"
    fi
    round_item=$tail_item
}

# commits_only_on {이슈 브랜치} {이터레이션 브랜치} {읽은 브랜치} : 이터레이션 브랜치에만 있는 커밋이 있으면 blocked다.
#   기록에 그 회차의 항목이 없을 때 부른다. 설계의 첫 커밋 전에 끊겼거나 처음 시작하는 것이라, 그런 커밋이 없어야 한다.
commits_only_on() {
    local ahead
    ahead=$(g rev-list --count "refs/heads/$1..refs/heads/$2") || blocked repository_unreadable
    if ! [[ $ahead =~ $RE_DIGITS ]]; then
        blocked repository_unreadable
    fi
    if [ "$ahead" -gt 0 ]; then
        blocked_at iteration_commits_without_record "$record_path" "$3"
    fi
}

# only_record_changed {이슈 브랜치} {이터레이션 브랜치} : 이터레이션 브랜치에만 있는 커밋들이 바꾼 파일이 이 이슈의 이터레이션의 기록뿐이다.
#   이터레이션 스킬이 설계 스킬을 부르기 전에 하는 첫 커밋 (기록의 항목과 요약)만 있고 초안을 커밋하지 않은 것을 가린다.
#   커밋마다 diff-tree로 부모와 견주어, 기록 밖의 경로에 바뀐 것이 있으면 아니다. 머지 커밋은 부모마다 견준다 (-m).
#   첫 커밋은 빈 트리와 견준다 (--root). 기록의 경로는 이슈 디렉토리의 이름 (꼴을 확인한 것)으로 지은 것이다.
#   아무 파일도 바꾸지 않은 빈 커밋은 기록 밖에 바뀐 것이 없으므로 기록만 바꾼 것으로 본다.
#   커밋이 하나도 없으면 아니다. git의 명령이 실패하면 blocked다.
only_record_changed() {
    local commit count=0 result
    while IFS= read -r commit; do
        [[ $commit =~ $RE_OBJECT_ID ]] || blocked repository_unreadable
        count=$((count + 1))
        # 커밋 하나를 받은 diff-tree는 --quiet여도 바뀐 것이 있으면 커밋의 이름을 찍어서, 표준 출력을 버린다.
        g diff-tree --quiet --no-commit-id -r -m --root --no-renames "$commit" -- . ":(exclude,literal)$record_path" > /dev/null
        result=$?
        if [ "$result" -eq 1 ]; then
            return 1
        fi
        if [ "$result" -ne 0 ]; then
            blocked repository_unreadable
        fi
    done < <(g rev-list "refs/heads/$1..refs/heads/$2" || printf '%s\n' 'rev-list-failed')
    [ "$count" -gt 0 ]
}

# collect_round_branches {앞부분} : {앞부분}/ 아래의 브랜치 가운데 {회차}/{나머지}인 것의 나머지 부분을 round_branches에 둔다.
#   {앞부분}/{회차}/base는 이터레이션 브랜치, {앞부분}/{회차}/{parcel}은 parcel 브랜치다.
#   이름이 꼴에 맞지 않는 브랜치는 옮기지 않고 센다. 한 번의 실행에서 한 번만 부른다.
round_branches=()
collect_round_branches() {
    local ref name rest
    round_branches=()
    while IFS= read -r ref; do
        name=${ref#refs/heads/}
        if [ "${#name}" -gt "$NAME_MAX" ] || ! [[ $name =~ $RE_BRANCH ]] || [[ $name == -* ]]; then
            count_skipped "$name" "$NAME_MAX"
            continue
        fi
        rest=${name#"$1"/}
        if [[ $rest =~ $RE_ROUND_BRANCH ]]; then
            round_branches+=("$rest")
        fi
    done < <(g for-each-ref --format='%(refname)' "refs/heads/$1")
}

# notice_left_iteration_branches {앞부분} {끝난 회차의 수} : 끝난 회차의 이터레이션 브랜치가 남아 있으면 알린다.
notice_left_iteration_branches() {
    local rest
    for rest in ${round_branches[@]+"${round_branches[@]}"}; do
        [[ $rest =~ $RE_ROUND_BRANCH ]] || continue
        if [ "${BASH_REMATCH[2]}" = base ] && [ "${BASH_REMATCH[1]}" -le "$2" ]; then
            notice iteration_branch_left branch "$1/$rest"
        fi
    done
}

# is_parcel_of {참조} {parcel 파일의 이름에서 .md를 뺀 것} : 그 커밋의 실행 계획에 그 parcel 파일이 있다.
is_parcel_of() {
    [[ $2 =~ $RE_PARCEL_STEM ]] || return 1
    g rev-parse --verify --quiet "$1:$plan_dir/$2.md" > /dev/null
}

# ============================================================
# 함수 2. parcel
# ============================================================
# parcel의 값은 parcel 브랜치를 가르는 브랜치 (아래에서 "가르는 브랜치". 설계 스킬은 지금 브랜치, 실행 스킬은 부른 때의 브랜치,
# 이터레이션 스킬은 이터레이션 브랜치)에서 읽는다. 거기서 todo이고 그 parcel의 브랜치가 있으면 parcel 브랜치의 값이 맞다.
#   같은 회차의 parcel 브랜치 : 그 값을 읽는다. todo, doing, done이면 끊긴 parcel, stopped면 멈춘 parcel이다.
#   앞 회차의 parcel 브랜치 : stopped만 읽는다. 회차가 큰 것부터 보고 처음 나온 stopped를 읽는다.
# 가르는 브랜치에 doing이나 stopped가 커밋되어 있으면 blocked다. 두 값은 parcel 브랜치에만 커밋된다.
# done이나 discarded인 parcel의 브랜치가 남아 있으면 알린다.
# waits는 가르는 브랜치에서 todo인 parcel의 것만 읽는다. parcel 브랜치에서는 읽지 않는다.

# 아래 배열은 parcel마다 하나씩, 번호의 차례로 든다.
pf_base=()      # parcel 파일의 이름
pf_number=()    # 번호
pf_call=()      # 가르는 브랜치의 값
pf_value=()     # 맞는 값 (parcel 브랜치의 값을 반영한 것)
pf_branch=()    # 맞는 값을 parcel 브랜치에서 읽었으면 그 브랜치
pf_kind=()      # interrupted (끊긴 parcel), stopped (이번 이터레이션에서 멈춘 parcel), stopped_prev (앞 이터레이션에서 멈춘 parcel), 빈 글
pf_waits=()     # 가르는 브랜치의 값이 todo일 때 waits를 읽은 것. "ok {번호}..."이거나 #invalid

# waits_value : read_waits가 읽은 것.
waits_value=''

# read_waits : 방금 read_status로 읽은 프런트매터 (front_block, front_json)에서 waits를 읽어 waits_value에 둔다.
#   waits가 목록이고 항목이 모두 0보다 큰 YAML의 정수 (아홉 자리 이하)이면 "ok {번호}..."이고, 그 밖에는 #invalid다.
#   정수인지는 yq가 내는 YAML의 태그 (!!int)로 본다. 문자열로 적은 수 (!!str)와 소수 (1.0, 1e0, 1.5e1은 !!float)는 정수가 아니다.
#   정수의 값 (16진수 0x10은 16)은 jq가 읽은 수의 글로 보고, 0보다 크고 아홉 자리 이하인 것만 받는다.
read_waits() {
    local result tags
    waits_value='#invalid'
    tags=$(printf '%s\n' "$front_block" | yq -p=yaml -o=json -r -I=0 "$WAITS_TAGS") || return 0
    [[ $tags =~ $RE_WAITS_TAGS ]] || return 0
    result=$(printf '%s\n' "$front_json" | jq -r '
        if type != "object" or (has("waits") | not) or (.waits | type) != "array" then "#invalid"
        elif .waits | all(type == "number" and (tostring | test("^[1-9][0-9]{0,8}$")))
        then "ok" + (.waits | map(" " + tostring) | join(""))
        else "#invalid"
        end
    ') || result='#invalid'
    [[ $result =~ $RE_WAITS ]] || result='#invalid'
    waits_value=$result
}

# parcel_branch_list {parcel 파일의 이름에서 .md를 뺀 것} {같은 회차의 앞부분} {회차} : 그 parcel의 브랜치를 한 줄에 하나씩 찍는다.
#   회차가 빈 글이면 {같은 회차의 앞부분}/{parcel}만 본다.
#   회차가 있으면 {같은 회차의 앞부분}은 {앞부분}/{회차}이고, round_branches에서 {앞부분}/{아무 회차}/{parcel}을 회차가 큰 것부터 찍는다.
parcel_branch_list() {
    local rest prefix
    if [ -z "$3" ]; then
        if has_branch "$2/$1"; then
            printf '%s\n' "$2/$1"
        fi
        return 0
    fi
    prefix=${2%/*}
    sort_items=()
    for rest in ${round_branches[@]+"${round_branches[@]}"}; do
        [[ $rest =~ $RE_ROUND_BRANCH ]] || continue
        if [ "${BASH_REMATCH[2]}" = "$1" ]; then
            sort_items+=("$(printf '%010d' "${BASH_REMATCH[1]}")")
        fi
    done
    sorted
    local i=$((${#sort_items[@]} - 1))
    while [ "$i" -ge 0 ]; do
        printf '%s\n' "$prefix/$((10#${sort_items[i]}))/$1"
        i=$((i - 1))
    done
}

# scan_parcels {참조} {읽은 브랜치} {같은 회차의 앞부분} {회차} {waits를 읽는지 (yes, no)}
#   가르는 브랜치 ({참조})의 parcel을 읽어 pf_ 배열에 둔다.
#   {같은 회차의 앞부분}이 빈 글이면 parcel 브랜치를 찾지 않는다. {읽은 브랜치}는 blocked일 때 read_branch로 낸다.
#   waits를 읽지 않으면 pf_waits는 빈 글이다. 설계 스킬과, 마지막 항목이 execution이 아닐 때의 이터레이션 스킬이 그렇다.
scan_parcels() {
    local ref=$1 label=$2 same=$3 scan_round=$4 with_waits=$5
    local entry meta path rest type base number item stem parcel_path call value value_branch kind waits branches
    local parcel_branch parcel_round prefix
    local files=()
    pf_base=()
    pf_number=()
    pf_call=()
    pf_value=()
    pf_branch=()
    pf_kind=()
    pf_waits=()
    while IFS= read -r -d '' entry; do
        meta=${entry%%$'\t'*}
        path=${entry#*$'\t'}
        rest=${meta#* }
        type=${rest%% *}
        base=${path#"$plan_dir"/}
        if [ "$base" = README.md ] || [ "$type" != blob ]; then
            continue
        fi
        if [ "${#base}" -gt "$NAME_MAX" ]; then
            long_count=$((long_count + 1))
        elif [[ $base =~ $RE_PARCEL_FILE ]]; then
            files+=("$base")
        elif [[ $base =~ $RE_PARCEL_LONG_NUMBER ]] || ! is_safe_path "$base"; then
            unsafe_count=$((unsafe_count + 1))
        fi
    done < <(g ls-tree -z "$ref" -- "$plan_dir/")

    # 번호의 차례로 정렬한다. 번호를 열 자리로 채운 글을 앞에 붙여 바이트 순서로 정렬하고 뗀다.
    sort_items=()
    for base in ${files[@]+"${files[@]}"}; do
        number=${base%%-*}
        number=$((10#$number))
        sort_items+=("$(printf '%010d' "$number") $base")
    done
    sorted
    files=()
    for item in ${sort_items[@]+"${sort_items[@]}"}; do
        files+=("${item#* }")
    done

    if [ -n "$scan_round" ]; then
        prefix=${same%/*}
    fi
    for base in ${files[@]+"${files[@]}"}; do
        parcel_path=$plan_dir/$base
        stem=${base%.md}
        number=${base%%-*}
        require_status "$ref" "$parcel_path" 'todo doing stopped done discarded' document_missing "$label"
        call=$status_value
        value=$call
        value_branch=''
        kind=''
        waits=''
        branches=''
        if [ -n "$same" ]; then
            branches=$(parcel_branch_list "$stem" "$same" "$scan_round")
        fi
        case $call in
            doing | stopped)
                blocked_at parcel_status_on_iteration_branch "$parcel_path" "$label"
                ;;
            done | discarded)
                for parcel_branch in $branches; do
                    notice parcel_branch_left file "$parcel_path" branch "$parcel_branch"
                done
                ;;
            todo)
                if [ "$with_waits" = yes ]; then
                    read_waits
                    waits=$waits_value
                fi
                for parcel_branch in $branches; do
                    if [ -n "$scan_round" ]; then
                        rest=${parcel_branch#"$prefix"/}
                        parcel_round=${rest%%/*}
                        if [ "$parcel_round" -gt "$scan_round" ]; then
                            continue
                        fi
                    else
                        parcel_round=''
                    fi
                    require_status "refs/heads/$parcel_branch" "$parcel_path" 'todo doing stopped done discarded' document_missing "$parcel_branch"
                    if [ "$parcel_round" = "$scan_round" ]; then
                        value=$status_value
                        value_branch=$parcel_branch
                        case $value in
                            todo | doing | done) kind=interrupted ;;
                            stopped) kind=stopped ;;
                        esac
                        break
                    fi
                    if [ "$status_value" = stopped ]; then
                        value=stopped
                        value_branch=$parcel_branch
                        kind=stopped_prev
                        break
                    fi
                done
                ;;
        esac
        pf_base+=("$base")
        pf_number+=("$((10#$number))")
        pf_call+=("$call")
        pf_value+=("$value")
        pf_branch+=("$value_branch")
        pf_kind+=("$kind")
        pf_waits+=("$waits")
    done
}

# put_objects {필드} {JSON 객체...} : 객체의 목록을 더한다. LIST_MAX 항목을 넘으면 앞의 것만 내고 남은 수를 알린다.
put_objects() {
    local name=$1 list='' item count=0
    shift
    for item in "$@"; do
        count=$((count + 1))
        if [ "$count" -le "$LIST_MAX" ]; then
            list+=${list:+,}$item
        fi
    done
    put "$name" "[$list]"
    truncated "$name" "$count"
}

# parcel_object {번호의 차례} {키...} : parcel 하나의 JSON 객체를 object에 둔다. 키는 file, status, branch, previous다.
#   status는 맞는 값이고, branch는 맞는 값을 parcel 브랜치에서 읽었을 때만 든다.
object=''
parcel_object() {
    local i=$1 key
    shift
    object=''
    for key in "$@"; do
        case $key in
            file)
                quote "$plan_dir/${pf_base[i]}"
                object+=${object:+,}"\"file\":$quoted"
                ;;
            status)
                quote "${pf_value[i]}"
                object+=${object:+,}"\"status\":$quoted"
                ;;
            branch)
                if [ -n "${pf_branch[i]}" ]; then
                    quote "${pf_branch[i]}"
                    object+=${object:+,}"\"branch\":$quoted"
                fi
                ;;
            previous)
                if [ "${pf_kind[i]}" = stopped_prev ]; then
                    object+=${object:+,}'"previous":true'
                else
                    object+=${object:+,}'"previous":false'
                fi
                ;;
        esac
    done
    object="{$object}"
}

# put_unfinished_parcels : 맞는 값이 끝나지 않은 것 (todo, doing, stopped)인 parcel을 parcels에 둔다.
put_unfinished_parcels() {
    local i=0 objects=()
    while [ "$i" -lt "${#pf_base[@]}" ]; do
        case ${pf_value[i]} in
            todo | doing | stopped)
                parcel_object "$i" file status branch
                objects+=("$object")
                ;;
        esac
        i=$((i + 1))
    done
    put_objects parcels ${objects[@]+"${objects[@]}"}
}

# index_of_number {번호} : 그 번호의 parcel의 차례를 found_index에 둔다. 없으면 -1이다.
#   number_index는 번호를 첨자로 차례를 담은 성긴 배열이다. 번호는 아홉 자리 이하라 첨자로 쓸 수 있다. order_parcels가 채운다.
found_index=-1
number_index=()
index_of_number() {
    found_index=${number_index[$1]-'-1'}
}

# order_parcels {읽은 브랜치} : waits를 검사하고 실행할 parcel의 차례를 가린다. scan_parcels 뒤에 부른다.
#   끝나지 않은 parcel은 가르는 브랜치의 값이 todo이고 맞는 값이 discarded가 아닌 것이다. 그 waits만 검사한다.
#   waits의 parcel이 끝났는지는 가르는 브랜치의 값이 done인지로 가린다. parcel 브랜치에만 있는 done은 끝난 것으로 치지 않는다.
#   결과 : runnable_count, interrupted_count, waiting_count, stopped_count, stopped_prev_count, open_count, dead_count,
#          first_runnable_kind, 그리고 출력의 runnable, interrupted, waiting, stopped와 notices의 parcel_waits_discarded
order_parcels() {
    local label=$1 n=${#pf_base[@]} i j w list seen indexes changed pending pending_count cur visited
    local open=() dead=() resolved=() wait_index=()
    local run_first=() run_next=() interrupted_objects=() waiting_objects=() stopped_objects=()

    # 1. 번호가 겹치는 parcel 파일이 있으면 waits의 번호가 어느 parcel인지 가릴 수 없다.
    number_index=()
    i=0
    while [ "$i" -lt "$n" ]; do
        if [ -n "${number_index[${pf_number[i]}]-}" ]; then
            blocked_at parcel_number_duplicate "$plan_dir/${pf_base[i]}" "$label"
        fi
        number_index[${pf_number[i]}]=$i
        i=$((i + 1))
    done

    # 2. 끝나지 않은 parcel과 그 waits의 검사. 검사를 통과한 번호는 parcel의 차례로 바꿔 둔다.
    open_count=0
    i=0
    while [ "$i" -lt "$n" ]; do
        open[i]=0
        dead[i]=0
        wait_index[i]=''
        if [ "${pf_call[i]}" = todo ] && [ "${pf_value[i]}" != discarded ]; then
            open[i]=1
            open_count=$((open_count + 1))
        fi
        i=$((i + 1))
    done
    i=0
    while [ "$i" -lt "$n" ]; do
        if [ "${open[i]}" = 1 ]; then
            if [[ ${pf_waits[i]} != ok* ]]; then
                blocked_at parcel_waits_invalid "$plan_dir/${pf_base[i]}" "$label"
            fi
            list=${pf_waits[i]#ok}
            seen=' '
            indexes=''
            for w in $list; do
                if [[ $seen == *" $w "* ]]; then
                    blocked_at parcel_waits_invalid "$plan_dir/${pf_base[i]}" "$label"
                fi
                seen+="$w "
                index_of_number "$w"
                if [ "$found_index" -lt 0 ] || [ "$found_index" -eq "$i" ]; then
                    blocked_at parcel_waits_invalid "$plan_dir/${pf_base[i]}" "$label"
                fi
                indexes+=" $found_index"
            done
            wait_index[i]=$indexes
        fi
        i=$((i + 1))
    done

    # 3. waits를 따라가면 discarded인 parcel에 이르는 parcel (실행할 수 없는 parcel). 바뀌는 것이 없을 때까지 되풀이한다.
    changed=1
    while [ "$changed" = 1 ]; do
        changed=0
        i=0
        while [ "$i" -lt "$n" ]; do
            if [ "${open[i]}" = 1 ] && [ "${dead[i]}" = 0 ]; then
                for j in ${wait_index[i]}; do
                    if [ "${pf_value[j]}" = discarded ] || { [ "${open[j]}" = 1 ] && [ "${dead[j]}" = 1 ]; }; then
                        dead[i]=1
                        changed=1
                        break
                    fi
                done
            fi
            i=$((i + 1))
        done
    done

    # 4. 끝나지 않은 parcel끼리 서로를 기다리는지. 기다리는 끝나지 않은 parcel이 모두 풀린 parcel을 풀린 것으로 하고,
    #    더 풀리지 않을 때 남은 것이 있으면 그 가운데 사이클 위의 parcel 하나를 찾아 blocked를 낸다.
    i=0
    while [ "$i" -lt "$n" ]; do
        if [ "${open[i]}" = 1 ]; then
            resolved[i]=0
        else
            resolved[i]=1
        fi
        i=$((i + 1))
    done
    changed=1
    while [ "$changed" = 1 ]; do
        changed=0
        i=0
        while [ "$i" -lt "$n" ]; do
            if [ "${resolved[i]}" = 0 ]; then
                pending=0
                for j in ${wait_index[i]}; do
                    if [ "${resolved[j]}" = 0 ]; then
                        pending=1
                        break
                    fi
                done
                if [ "$pending" = 0 ]; then
                    resolved[i]=1
                    changed=1
                fi
            fi
            i=$((i + 1))
        done
    done
    i=0
    while [ "$i" -lt "$n" ]; do
        if [ "${resolved[i]}" = 0 ]; then
            # 풀리지 않은 parcel은 풀리지 않은 parcel을 하나 이상 기다린다. 그것을 따라가다 다시 만난 parcel이 사이클 위에 있다.
            cur=$i
            visited=' '
            while [[ $visited != *" $cur "* ]]; do
                visited+="$cur "
                for j in ${wait_index[cur]}; do
                    if [ "${resolved[j]}" = 0 ]; then
                        cur=$j
                        break
                    fi
                done
            done
            blocked_at parcel_waits_cycle "$plan_dir/${pf_base[cur]}" "$label"
        fi
        i=$((i + 1))
    done

    # 5. 차례를 가린다 : 끊긴 parcel, 기다리는 parcel이 모두 끝난 parcel의 차례다. 둘 다 번호의 차례다.
    runnable_count=0
    interrupted_count=0
    waiting_count=0
    stopped_count=0
    stopped_prev_count=0
    dead_count=0
    first_runnable_kind=''
    i=0
    while [ "$i" -lt "$n" ]; do
        if [ "${open[i]}" = 1 ]; then
            case ${pf_kind[i]} in
                interrupted)
                    run_first+=("$i")
                    parcel_object "$i" file status branch
                    interrupted_objects+=("$object")
                    ;;
                stopped | stopped_prev)
                    parcel_object "$i" file branch previous
                    stopped_objects+=("$object")
                    if [ "${pf_kind[i]}" = stopped_prev ]; then
                        stopped_prev_count=$((stopped_prev_count + 1))
                    fi
                    ;;
                *)
                    if [ "${dead[i]}" = 1 ]; then
                        notice parcel_waits_discarded file "$plan_dir/${pf_base[i]}"
                        dead_count=$((dead_count + 1))
                    else
                        # 아직 끝나지 않은 기다리는 parcel의 번호. 목록처럼 LIST_MAX 항목까지만 낸다.
                        pending=''
                        pending_count=0
                        for j in ${wait_index[i]}; do
                            if [ "${pf_call[j]}" != done ]; then
                                pending_count=$((pending_count + 1))
                                if [ "$pending_count" -le "$LIST_MAX" ]; then
                                    pending+=${pending:+,}${pf_number[j]}
                                fi
                            fi
                        done
                        if [ "$pending_count" -eq 0 ]; then
                            run_next+=("$i")
                        else
                            parcel_object "$i" file
                            waiting_objects+=("${object%\}},\"waits\":[$pending]}")
                            if [ "$pending_count" -gt "$LIST_MAX" ]; then
                                quote "$plan_dir/${pf_base[i]}"
                                notices+=("{\"code\":\"list_truncated\",\"field\":\"waits\",\"file\":$quoted,\"count\":$((pending_count - LIST_MAX))}")
                            fi
                        fi
                    fi
                    ;;
            esac
        fi
        i=$((i + 1))
    done
    interrupted_count=${#run_first[@]}
    waiting_count=${#waiting_objects[@]}
    stopped_count=${#stopped_objects[@]}

    local runnable=()
    for i in ${run_first[@]+"${run_first[@]}"} ${run_next[@]+"${run_next[@]}"}; do
        runnable+=("$plan_dir/${pf_base[i]}")
    done
    runnable_count=${#runnable[@]}
    if [ "$interrupted_count" -gt 0 ]; then
        first_runnable_kind=interrupted
    elif [ "$runnable_count" -gt 0 ]; then
        first_runnable_kind=ready
    fi
    put_list runnable ${runnable[@]+"${runnable[@]}"}
    put_objects interrupted ${interrupted_objects[@]+"${interrupted_objects[@]}"}
    put_objects waiting ${waiting_objects[@]+"${waiting_objects[@]}"}
    put_objects stopped ${stopped_objects[@]+"${stopped_objects[@]}"}
}

# ============================================================
# 함수 3. 이터레이션이 나아갔는지
# ============================================================

# checked_actions {참조} : 그 커밋의 개요에서 Action 절 (제목에 Action이 든 ## 절)의 체크된 항목의 수를 찍는다.
#   개요를 읽을 수 없으면 0이다. 본문을 읽는 것은 이 함수뿐이고, 수만 낸다.
checked_actions() {
    local entry='' meta mode rest type oid
    IFS= read -r -d '' entry < <(g ls-tree -z "$1" -- "$issue_dir/README.md")
    meta=${entry%%$'\t'*}
    mode=${meta%% *}
    rest=${meta#* }
    type=${rest%% *}
    oid=${rest#* }
    case $mode in
        100644 | 100755) ;;
        *)
            printf '0\n'
            return 0
            ;;
    esac
    if [ "$type" != blob ] || ! [[ $oid =~ $RE_OBJECT_ID ]]; then
        printf '0\n'
        return 0
    fi
    g cat-file blob "$oid" | head -c "$BODY_MAX" | awk '
        /^## / { inside = ($0 ~ /Action/); next }
        inside && /^[ \t]*[-*+][ \t]+\[[xX]\]/ { n++ }
        END { print n + 0 }
    '
}

# merge_progressed {머지 커밋} : 그 머지 커밋이 끝난 parcel이나 새로 체크된 Action을 더했다.
#   끝난 parcel은 머지 커밋에서 done이고 첫째 부모에서 done이 아닌 parcel이다. 읽을 수 없는 parcel은 끝난 것으로 치지 않는다.
merge_progressed() {
    local merge=$1 entry meta path rest type base before after
    while IFS= read -r -d '' entry; do
        meta=${entry%%$'\t'*}
        path=${entry#*$'\t'}
        rest=${meta#* }
        type=${rest%% *}
        base=${path#"$plan_dir"/}
        if [ "$type" != blob ] || [ "${#base}" -gt "$NAME_MAX" ] || ! [[ $base =~ $RE_PARCEL_FILE ]]; then
            continue
        fi
        if read_status "$merge" "$path" 'todo doing stopped done discarded' && [ "$status_value" = done ]; then
            if ! read_status "$merge^1" "$path" 'todo doing stopped done discarded' || [ "$status_value" != done ]; then
                return 0
            fi
        fi
    done < <(g ls-tree -z "$merge" -- "$plan_dir/")
    before=$(checked_actions "$merge^1")
    after=$(checked_actions "$merge")
    [[ $before =~ $RE_DIGITS && $after =~ $RE_DIGITS ]] || return 1
    [ "$after" -gt "$before" ]
}

# iterations_stalled {이슈 브랜치} : 마지막으로 머지한 이터레이션 둘이 모두 나아가지 못했다.
#   이터레이션을 머지한 커밋은 이슈 브랜치의 첫째 부모를 따라가며 이터레이션의 기록을 바꾼 머지 커밋으로 찾는다.
#   rev-list에 기록의 경로를 주어 기록을 바꾼 머지 커밋만 걷는다. --show-pulls는 첫째 부모와만 다르고 둘째 부모 (이터레이션 브랜치)와
#   같은 머지 커밋을 빼지 않게 한다. 걸러 낸 머지 커밋도 diff-tree로 한 번 더 보고, 둘을 찾으면 멈춘다.
#   머지한 이터레이션이 둘보다 적거나, 마지막 머지 커밋 뒤에 이슈 브랜치에 다른 커밋이 있으면 나아가지 못한 것으로 보지 않는다.
iterations_stalled() {
    local merge count=0 latest='' head result
    while IFS= read -r merge; do
        [[ $merge =~ $RE_OBJECT_ID ]] || return 1
        g diff-tree --quiet "$merge^1" "$merge" -- "$record_path"
        result=$?
        if [ "$result" -eq 0 ]; then
            continue
        fi
        if [ "$result" -ne 1 ]; then
            return 1
        fi
        if merge_progressed "$merge"; then
            return 1
        fi
        count=$((count + 1))
        if [ -z "$latest" ]; then
            latest=$merge
        fi
        if [ "$count" -ge 2 ]; then
            break
        fi
    done < <(g rev-list --first-parent --merges --show-pulls "refs/heads/$1" -- "$record_path")
    if [ "$count" -lt 2 ]; then
        return 1
    fi
    head=$(g rev-parse --verify --quiet "refs/heads/$1^{commit}") || return 1
    [ "$head" = "$latest" ]
}

# finish {verdict} {next} : start나 resume을 내고 끝낸다.
finish() {
    verdict=$1
    put_string next "$2"
    emit
    exit 0
}

# ============================================================
# 설계 스킬
# ============================================================

run_design() {
    # 설계 2. 지금 브랜치의 기록과 개요. 값은 지금 브랜치의 커밋 (HEAD)에서 읽는다. 커밋하지 않은 글은 보지 않는다.
    read_head_record_and_overview
    local branch_record=$head_record

    # 설계 3. 이터레이션 브랜치와 이슈 브랜치
    # 지금 브랜치가 {앞부분}/{회차}/base이고 이슈 브랜치 {앞부분}/base가 로컬에 있어야 한다.
    # 다음 회차는 이슈 브랜치의 기록에서 센다. 이슈 브랜치의 기록에는 done인 항목만 있어야 한다.
    if ! [[ $branch =~ $RE_ITERATION_BRANCH ]]; then
        blocked not_iteration_branch
    fi
    local branch_prefix=${BASH_REMATCH[1]}
    local round=${BASH_REMATCH[2]}
    local issue_branch=$branch_prefix/base
    if ! has_branch "$issue_branch"; then
        blocked not_iteration_branch
    fi
    put_string issue_branch "$issue_branch"

    require_record "refs/heads/$issue_branch" "$record_path" "$issue_branch"
    local issue_record=$record_items
    done_count_of "$issue_record" "$issue_branch"
    if [ "$round" -le "$done_count" ]; then
        blocked iteration_branch_merged
    fi
    if [ "$round" -ne "$((done_count + 1))" ]; then
        blocked not_next_iteration
    fi
    put iteration "$round"
    round_item_of "$branch_record" "$issue_record" "$round" ''

    # 설계 4. 같은 앞부분 아래의 브랜치. 이슈 브랜치의 기록에 done으로 있는 회차의 이터레이션 브랜치가 남아 있으면 알린다.
    collect_round_branches "$branch_prefix"
    notice_left_iteration_branches "$branch_prefix" "$done_count"

    # 설계 5. 실행 여부
    local next item_rest item_status
    if [ -z "$round_item" ]; then
        commits_only_on "$issue_branch" "$branch" ''
        verdict=start
        next=write_draft
    else
        item_rest=${round_item#*:}
        item_status=${item_rest%%:*}
        case $item_status in
            design)
                # 항목이 draft이고 이터레이션 브랜치에만 있는 커밋이 기록만 바꿨으면, 이터레이션 스킬이 첫 커밋 (기록의 항목과 요약)만
                # 하고 설계 스킬을 부른 것이다. 초안이 아직 없으므로 초안부터 쓴다. verdict는 커밋된 항목을 잇는 것이라 resume이다.
                verdict=resume
                next=continue_debate
                if [ "${item_rest#*:}" = draft ] && only_record_changed "$issue_branch" "$branch"; then
                    next=write_draft
                fi
                put_string debate "${item_rest#*:}"
                ;;
            execution)
                blocked_at design_finished "$record_path"
                ;;
            *)
                blocked_at iteration_finished "$record_path"
                ;;
        esac
    fi

    # 설계 6. 실행 계획의 색인과 parcel. 가르는 브랜치는 지금 브랜치 (이터레이션 브랜치)다.
    require_status HEAD "$plan_dir/README.md" 'empty written' document_missing ''
    scan_parcels HEAD '' "$branch_prefix/$round" "$round" no
    put_unfinished_parcels

    # 설계 7. 이슈 디렉토리의 커밋하지 않은 변경
    # 이어 쓸 수 있는 설계 문서는 PRD.md, iteration.md, decision/와 plan/ 바로 아래의 *.md다. 그 밖은 알리기만 한다.
    local draft_files=() other_issue_files=() path rest
    for path in ${changed_files[@]+"${changed_files[@]}"}; do
        if [[ $path != "$issue_dir"/* ]]; then
            continue
        fi
        rest=${path#"$issue_dir"/}
        if [ "$rest" = PRD.md ] || [ "$rest" = iteration.md ] || [[ $rest =~ ^(decision|plan)/[^/]+\.md$ ]]; then
            draft_files+=("$path")
        else
            other_issue_files+=("$path")
        fi
    done
    put_list draft_files ${draft_files[@]+"${draft_files[@]}"}
    put_list other_issue_files ${other_issue_files[@]+"${other_issue_files[@]}"}

    finish "$verdict" "$next"
}

# ============================================================
# 실행 스킬
# ============================================================
# 실행 스킬은 이터레이션의 기록에서 진행을 읽지 않는다. 기록은 이 기록을 쓰기 전에 시작한 이슈를 가리려고 읽기만 한다.
# 부른 때의 브랜치 : 지금 브랜치가 /base로 끝나면 그 브랜치다. 지금 브랜치가 이 이슈의 parcel 브랜치 ({앞부분}/{parcel})이면
# 그것을 가른 {앞부분}/base다. 그 밖에는 parcel 브랜치의 이름을 지을 수 없어, 지금 커밋의 parcel만 읽고 실행할 것이 있는지를 낸다.

run_execute() {
    read_head_record_and_overview

    local call_branch='' on_parcel_branch=false last parent
    if [ -n "$branch" ]; then
        if [[ $branch == */base ]]; then
            call_branch=$branch
        elif [[ $branch == */* ]]; then
            last=${branch##*/}
            parent=${branch%/*}
            if is_parcel_of HEAD "$last"; then
                if ! has_branch "$parent/base"; then
                    blocked parcel_branch_parent_missing
                fi
                call_branch=$parent/base
                on_parcel_branch=true
                put_string current_parcel "$plan_dir/$last.md"
            fi
        fi
    fi

    local ref=HEAD label='' same='' scan_round=''
    if [ -n "$call_branch" ]; then
        ref=refs/heads/$call_branch
        if [ "$call_branch" != "$branch" ]; then
            label=$call_branch
        fi
        same=${call_branch%/base}
        if [[ $call_branch =~ $RE_ITERATION_BRANCH ]]; then
            scan_round=${BASH_REMATCH[2]}
            collect_round_branches "${BASH_REMATCH[1]}"
        fi
        put_string call_branch "$call_branch"
    fi
    put on_parcel_branch "$on_parcel_branch"

    require_status "$ref" "$plan_dir/README.md" 'empty written' document_missing "$label"
    if [ "$status_value" = empty ]; then
        blocked_at plan_empty "$plan_dir/README.md" "$label"
    fi
    scan_parcels "$ref" "$label" "$same" "$scan_round" yes
    put_unfinished_parcels
    order_parcels "$label"

    if [ -z "$call_branch" ]; then
        if [ "$runnable_count" -eq 0 ]; then
            blocked no_parcel_to_run
        fi
        if [ -z "$branch" ]; then
            blocked no_branch
        fi
        blocked call_branch_not_base
    fi
    if [ "$stopped_count" -gt 0 ]; then
        blocked parcel_stopped
    fi
    if [ "$runnable_count" -eq 0 ]; then
        blocked no_parcel_to_run
    fi
    if [ "$first_runnable_kind" = interrupted ]; then
        finish resume resume_parcel
    fi
    finish start run_parcel
}

# ============================================================
# 이터레이션 스킬
# ============================================================
# 이슈 브랜치 (부른 때의 브랜치)와 이터레이션 브랜치는 이름으로 찾고, 진행은 기록에서 읽는다.
#   지금 브랜치가 {앞부분}/{회차}/base이고 {앞부분}/base가 있으면 지금 브랜치가 이터레이션 브랜치이고 {앞부분}/base가 이슈 브랜치다.
#   지금 브랜치가 {앞부분}/{회차}/{parcel}이고 {앞부분}/{회차}/base와 {앞부분}/base가 있으면, 끊긴 parcel의 브랜치에서 부른 것이다.
#   그 밖에 지금 브랜치가 /base로 끝나면 그것이 이슈 브랜치다. 그렇지 않으면 이터레이션 사이로 보고, 지금 커밋의 기록만 읽는다.
# 다음 회차는 이슈 브랜치의 기록에서 세고, 다음 회차의 이터레이션 브랜치가 있으면 진행 중인 이터레이션의 값은 그 브랜치에서 읽는다.

run_iterate() {
    read_head_record_and_overview

    local issue_branch='' current_round='' prefix parent parent_prefix parent_round
    if [[ $branch =~ $RE_ITERATION_BRANCH ]] && has_branch "${BASH_REMATCH[1]}/base"; then
        issue_branch=${BASH_REMATCH[1]}/base
        current_round=${BASH_REMATCH[2]}
    elif [[ $branch == */*/* ]]; then
        parent=${branch%/*}
        # is_parcel_of가 BASH_REMATCH를 바꾸므로 회차와 앞부분을 먼저 옮겨 둔다.
        if [[ $parent/base =~ $RE_ITERATION_BRANCH ]]; then
            parent_prefix=${BASH_REMATCH[1]}
            parent_round=${BASH_REMATCH[2]}
            if has_branch "$parent/base" && has_branch "$parent_prefix/base" && is_parcel_of HEAD "${branch##*/}"; then
                issue_branch=$parent_prefix/base
                current_round=$parent_round
            fi
        fi
    fi
    if [ -z "$issue_branch" ] && [[ $branch == */base ]]; then
        issue_branch=$branch
    fi

    # 이슈 브랜치가 없다 : 이터레이션 사이로 보고 지금 커밋의 기록과 개요만 읽는다.
    if [ -z "$issue_branch" ]; then
        done_count_of "$head_record" ''
        put iteration "$((done_count + 1))"
        if [ "$overview" = done ]; then
            blocked_at issue_finished "$issue_dir/README.md"
        fi
        if [ -z "$branch" ]; then
            blocked no_branch
        fi
        blocked call_branch_not_base
    fi

    prefix=${issue_branch%/base}
    put_string issue_branch "$issue_branch"
    local issue_label=''
    if [ "$issue_branch" != "$branch" ]; then
        issue_label=$issue_branch
    fi
    require_record "refs/heads/$issue_branch" "$record_path" "$issue_label"
    local issue_record=$record_items
    done_count_of "$issue_record" "$issue_label"
    local next_round=$((done_count + 1))
    collect_round_branches "$prefix"
    notice_left_iteration_branches "$prefix" "$done_count"
    if [ -n "$current_round" ]; then
        if [ "$current_round" -le "$done_count" ]; then
            blocked iteration_branch_merged
        fi
        if [ "$current_round" -ne "$next_round" ]; then
            blocked not_next_iteration
        fi
    fi
    put iteration "$next_round"

    local iteration_branch=$prefix/$next_round/base
    if ! has_branch "$iteration_branch"; then
        # 이터레이션 사이다. 개요는 이슈 브랜치에서 읽는다.
        if [ -n "$issue_label" ]; then
            require_status "refs/heads/$issue_branch" "$issue_dir/README.md" 'draft open done' overview_missing "$issue_label"
            if [ "$status_value" = draft ]; then
                blocked_at overview_draft "$issue_dir/README.md" "$issue_label"
            fi
            put_string overview "$status_value"
            overview=$status_value
        fi
        if [ "$overview" = done ]; then
            blocked_at issue_finished "$issue_dir/README.md" "$issue_label"
        fi
        if iterations_stalled "$issue_branch"; then
            blocked iterations_stalled
        fi
        finish start judge_next_iteration
    fi

    # 진행 중인 이터레이션이 있다.
    put_string iteration_branch "$iteration_branch"
    local iteration_label=''
    if [ "$iteration_branch" != "$branch" ]; then
        iteration_label=$iteration_branch
    fi
    require_record "refs/heads/$iteration_branch" "$record_path" "$iteration_label"
    round_item_of "$record_items" "$issue_record" "$next_round" "$iteration_label"

    # parcel의 값은 이터레이션 브랜치에서 읽는다. waits는 기록의 마지막 항목이 execution일 때만 읽고 검사한다.
    local item_rest='' item_status='' with_waits=no
    if [ -n "$round_item" ]; then
        item_rest=${round_item#*:}
        item_status=${item_rest%%:*}
    fi
    if [ "$item_status" = execution ]; then
        with_waits=yes
    fi
    require_status "refs/heads/$iteration_branch" "$plan_dir/README.md" 'empty written' document_missing "$iteration_label"
    scan_parcels "refs/heads/$iteration_branch" "$iteration_label" "$prefix/$next_round" "$next_round" "$with_waits"
    put_unfinished_parcels

    if [ -z "$round_item" ]; then
        commits_only_on "$issue_branch" "$iteration_branch" "$iteration_label"
        put design_done false
        finish resume call_design
    fi
    case $item_status in
        design)
            put design_done false
            finish resume call_design
            ;;
        done)
            put design_done true
            finish resume merge_iteration
            ;;
    esac

    # 실행하는 중이다.
    put design_done true
    order_parcels "$iteration_label"
    if [ "$stopped_prev_count" -gt 0 ]; then
        blocked earlier_parcel_stopped
    fi
    if [ "$stopped_count" -gt 0 ]; then
        finish resume classify_stopped
    fi
    if [ "$runnable_count" -gt 0 ]; then
        finish resume call_execute
    fi
    if [ "$dead_count" -gt 0 ] || [ "$waiting_count" -gt 0 ]; then
        blocked only_unrunnable_parcels
    fi
    finish resume finish_iteration
}

# ============================================================
# 이슈 스킬
# ============================================================
# 이슈 스킬은 이슈 브랜치 (issue/{번호}-{이름}/base)와 커밋된 개요로 끊긴 시작을 가리고, 다음 번호와 기본 시작점을 낸다.
# 프로젝트의 지침은 읽지 않는다. 지침이 브랜치의 이름, 번호를 매기는 방법, 시작점을 다르게 정한 경우는 스킬이 다룬다.
# 원격에 물어보지 않는다 (git fetch, git ls-remote를 실행하지 않는다). 원격의 것은 로컬에 있는 원격을 따르는 참조만 읽는다.
#
# 둘째 인자가 없으면 새 이슈를 시작할 수 있는지를 낸다. 공통의 확인을 지나면 다음 번호가 열 자리가 될 때 (next_number_too_large)와
# 읽는 git의 명령이 실패할 때 (repository_unreadable)만 blocked이고, 그 밖에는 start다.
#   interrupted_starts : 끊긴 시작 (로컬의 이슈 브랜치 가운데 그 브랜치에 개요가 커밋되지 않았거나 draft로 커밋된 것)
#   next_number        : 작업 트리의 색인, 기본 시작점의 색인, 로컬과 원격의 이슈 브랜치에 있는 번호 가운데 가장 큰 수에 1을 더한 수.
#                        색인이 둘 다 없으면 색인 대신 지금 브랜치 (HEAD)와 기본 시작점에 커밋된 doc/issue 아래의 디렉토리를 센다.
#   start_point        : 기본 시작점의 참조. 정하지 못했으면 없고, 그 까닭을 start_point_reason에 낸다.
#   default_remote     : 기본 브랜치를 읽는 원격. origin이 있으면 origin, 없고 원격이 하나뿐이면 그것이다.
#   remotes            : 원격의 이름의 목록. 받아 올 원격이다.
#   next_number_dirs   : 작업 트리의 doc/issue 아래에서 이름이 {다음 번호}-로 시작하는 디렉토리의 이름.
# 둘째 인자가 있으면 그 이슈의 시작을 이을 수 있는지를 낸다.
#   글을 먼저 로컬의 이슈 브랜치의 {번호}-{이름}과 견주고, 맞는 브랜치가 없을 때만 지금 브랜치에 커밋된 doc/issue의 디렉토리와 견준다.
#   맞는 이슈 브랜치에 개요가 draft로 커밋되어 있으면 다른 스킬처럼 overview_draft로 막지 않고 resume이다 (draft_committed가 true).
#   이슈 스킬은 초안을 커밋하면서 쓰기 때문이다. 개요가 open, done이거나 status를 읽을 수 없으면 issue_started다.

# 아래 배열은 로컬의 이슈 브랜치마다 하나씩, 참조의 이름의 차례로 든다.
ib_branch=()    # 브랜치의 이름 issue/{번호}-{이름}/base
ib_dir=()       # 이슈 디렉토리의 이름 {번호}-{이름}
ib_number=()    # 번호

# 지금까지 본 가장 큰 번호.
max_number=0

# consider_number {번호} : 가장 큰 번호를 고친다. 번호는 아홉 자리 이하의 수다.
consider_number() {
    if [ "$1" -gt "$max_number" ]; then
        max_number=$1
    fi
}

# collect_issue_branches : 로컬의 이슈 브랜치를 ib_ 배열에 두고, 그 번호를 센다.
#   issue/ 아래에서 꼴이 맞지 않는 이름과 번호가 열 자리 이상인 이슈 브랜치는 센다. 이슈 브랜치의 꼴이 아닌 브랜치
#   (이터레이션 브랜치, parcel 브랜치 등)는 이슈 브랜치가 아니므로 세지도 옮기지도 않는다.
#   명령이 성공하면 끝에 표지 줄 (READ_OK)을 더해, 표지가 없으면 읽지 못한 것으로 blocked를 낸다.
collect_issue_branches() {
    local ref name ok=no
    while IFS= read -r ref; do
        if [ "$ref" = "$READ_OK" ]; then
            ok=yes
            continue
        fi
        name=${ref#refs/heads/}
        if [ "${#name}" -gt "$NAME_MAX" ] || ! [[ $name =~ $RE_BRANCH ]] || [[ $name == -* ]]; then
            count_skipped "$name" "$NAME_MAX"
            continue
        fi
        if [[ $name =~ $RE_ISSUE_BRANCH ]]; then
            ib_branch+=("$name")
            ib_dir+=("${BASH_REMATCH[1]}-${BASH_REMATCH[2]}")
            ib_number+=("${BASH_REMATCH[1]}")
        elif [[ $name =~ $RE_ISSUE_BRANCH_LONG_NUMBER ]]; then
            unsafe_count=$((unsafe_count + 1))
        fi
    done < <(g for-each-ref --format='%(refname)' refs/heads/issue/ && printf '%s\n' "$READ_OK")
    if [ "$ok" != yes ]; then
        blocked repository_unreadable
    fi
}

# overview_committed {참조} {이슈 디렉토리의 이름} : 그 커밋에 그 이슈의 개요가 있다.
#   git ls-tree는 경로가 없으면 성공하고 아무것도 내지 않으므로, "없다"와 명령의 실패를 가를 수 있다. 실패하면 blocked다.
overview_committed() {
    local entry found=no ok=no
    while IFS= read -r -d '' entry; do
        if [ "$entry" = '#ok' ]; then
            ok=yes
            continue
        fi
        found=yes
    done < <(g ls-tree -z "$1" -- "doc/issue/$2/README.md" && printf '#ok\0')
    if [ "$ok" != yes ]; then
        blocked repository_unreadable
    fi
    [ "$found" = yes ]
}

# overview_draft_committed {참조} {이슈 디렉토리의 이름} : 그 커밋에 그 이슈의 개요가 status: draft로 있다.
#   status를 읽을 수 없는 개요 (프런트매터를 쓰기 전에 시작한 이슈 등)는 draft로 커밋된 것이 아니다.
overview_draft_committed() {
    read_status "$1" "doc/issue/$2/README.md" 'draft open done' && [ "$status_value" = draft ]
}

# has_worktree_overview {이슈 디렉토리의 이름} : 작업 트리에 그 이슈의 개요가 보통 파일로 있다 (커밋했는지와 상관없다).
#   이슈 디렉토리나 개요가 심볼릭 링크면 따라가지 않고 없는 것으로 본다.
has_worktree_overview() {
    ! [ -L "doc/issue/$1" ] && ! [ -L "doc/issue/$1/README.md" ] && [ -f "doc/issue/$1/README.md" ]
}

# regular_blob {참조} {경로} : 그 커밋의 그 경로가 보통 파일이면 그 오브젝트를 blob_oid에 두고 0을 돌려준다.
#   심볼릭 링크와 서브모듈은 따라가지 않는다.
#   git ls-tree가 실패하면 없는 것으로 읽지 않고 blocked다.
blob_oid=''
regular_blob() {
    local entry='' item meta mode rest type oid ok=no
    blob_oid=''
    while IFS= read -r -d '' item; do
        if [ "$item" = '#ok' ]; then
            ok=yes
        elif [ -z "$entry" ]; then
            entry=$item
        fi
    done < <(g ls-tree -z "$1" -- "$2" && printf '#ok\0')
    if [ "$ok" != yes ]; then
        blocked repository_unreadable
    fi
    if [ -z "$entry" ]; then
        return 1
    fi
    meta=${entry%%$'\t'*}
    mode=${meta%% *}
    rest=${meta#* }
    type=${rest%% *}
    oid=${rest#* }
    case $mode in
        100644 | 100755) ;;
        *) return 1 ;;
    esac
    if [ "$type" != blob ] || ! [[ $oid =~ $RE_OBJECT_ID ]]; then
        return 1
    fi
    blob_oid=$oid
    return 0
}

# index_link_summary : 표준 입력의 이슈의 색인 (Markdown)에서 이슈 디렉토리를 가리키는 링크를 찾아,
#   "{가장 큰 번호} {번호가 열 자리 이상인 링크의 수}"를 한 줄로 찍는다. 그런 링크가 없으면 가장 큰 번호는 0이다.
#   링크의 대상은 ](와 그 뒤의 첫 ) 사이다. 줄을 ](로 한 번 갈라 (split) 조각마다 첫 )까지를 보므로, 줄이 길고 링크가 많아도
#   글을 한 번씩만 훑는다. 대상이 이슈 디렉토리의 꼴 ({번호}-{이름}, 그 뒤의 / 또는 /README.md, 앞의 ./)인 것만 센다.
#   awk의 정규식에는 횟수 ({0,8})를 쓰지 않고, 번호의 자리 수는 length로 본다. 번호는 링크의 대상에서만 읽고 링크 텍스트는 읽지 않는다.
#   찍는 것이 수 둘뿐이라, 색인이 커도 bash로 넘기는 것이 늘지 않는다.
#   읽는 쪽은 명령이 성공했을 때만 마지막 줄로 표지 (INDEX_END)를 넣는다. 마지막 줄이 표지가 아니면 아무것도 찍지 않아,
#   읽는 명령의 실패가 "링크가 없다" (0 0)로 읽히지 않는다.
index_link_summary() {
    awk -v marker="$INDEX_END" '
        { last = $0 }
        {
            n = split($0, parts, /\]\(/)
            for (k = 2; k <= n; k++) {
                j = index(parts[k], ")")
                if (j == 0) continue
                t = substr(parts[k], 1, j - 1)
                if (t !~ /^(\.\/)?[1-9][0-9]*-[a-z0-9_]+(\/|\/README\.md)?$/) continue
                sub(/^\.\//, "", t)
                number = substr(t, 1, index(t, "-") - 1)
                if (length(number) > 9) { long++; continue }
                if (number + 0 > max) max = number + 0
            }
        }
        END { if (last == marker) printf "%d %d\n", max, long }
    '
}

# worktree_index_text : 작업 트리의 이슈의 색인을 BODY_MAX 바이트까지 찍고, 읽기가 성공했으면 표지 줄을 붙인다.
#   표지 앞의 줄바꿈은 상한에서 잘린 마지막 줄과 표지가 한 줄로 붙지 않게 한다.
worktree_index_text() {
    head -c "$BODY_MAX" doc/issue/README.md && printf '\n%s\n' "$INDEX_END"
}

# blob_index_text {오브젝트} : 커밋된 이슈의 색인을 BODY_MAX 바이트까지 찍고, 읽기가 성공했으면 표지 줄을 붙인다.
#   head가 상한에서 멈추면 git cat-file은 SIGPIPE로 끝난다 (종료 코드 141). 그것은 실패로 치지 않는다.
blob_index_text() {
    local statuses
    g cat-file blob "$1" | head -c "$BODY_MAX"
    statuses=("${PIPESTATUS[@]}")
    if [ "${statuses[1]}" -eq 0 ] && { [ "${statuses[0]}" -eq 0 ] || [ "${statuses[0]}" -eq 141 ]; }; then
        printf '\n%s\n' "$INDEX_END"
    fi
}

# count_index_summary {index_link_summary가 찍은 줄} : 그 줄의 가장 큰 번호를 세고, 번호가 열 자리 이상인 링크를 꼴이 맞지 않는 이름으로 센다.
#   줄이 그 꼴이 아니면 (색인을 읽는 명령이 실패해 표지가 없었거나, awk가 실패했다) 저장소를 읽지 못한 것이다.
count_index_summary() {
    if ! [[ $1 =~ ^([0-9]{1,9})\ ([0-9]{1,9})$ ]]; then
        blocked repository_unreadable
    fi
    consider_number "$((10#${BASH_REMATCH[1]}))"
    unsafe_count=$((unsafe_count + 10#${BASH_REMATCH[2]}))
}

# committed_dirs : read_committed_dirs가 읽은 디렉토리의 이름 (doc/issue/ 뒤). 이름의 꼴은 보지 않았다.
committed_dirs=()

# read_committed_dirs {참조} : 그 커밋의 doc/issue 바로 아래의 디렉토리 (모드 040000)의 이름을 committed_dirs에 둔다.
#   git ls-tree -d는 서브모듈의 항목 (gitlink, 모드 160000)도 내므로 모드를 본다. 명령이 실패하면 blocked다.
read_committed_dirs() {
    local entry meta path ok=no
    committed_dirs=()
    while IFS= read -r -d '' entry; do
        if [ "$entry" = '#ok' ]; then
            ok=yes
            continue
        fi
        meta=${entry%%$'\t'*}
        path=${entry#*$'\t'}
        if [ "${meta%% *}" = 040000 ]; then
            committed_dirs+=("${path#doc/issue/}")
        fi
    done < <(g ls-tree -d -z "$1" -- doc/issue/ && printf '#ok\0')
    if [ "$ok" != yes ]; then
        blocked repository_unreadable
    fi
}

# count_committed_dirs {참조} : 그 커밋의 doc/issue 아래의 디렉토리의 번호를 센다.
count_committed_dirs() {
    local name
    read_committed_dirs "$1"
    for name in ${committed_dirs[@]+"${committed_dirs[@]}"}; do
        if [ "${#name}" -gt "$NAME_MAX" ]; then
            long_count=$((long_count + 1))
        elif [[ $name =~ $RE_ISSUE_DIR ]]; then
            consider_number "${BASH_REMATCH[1]}"
        elif [[ $name =~ $RE_ISSUE_DIR_LONG_NUMBER ]]; then
            unsafe_count=$((unsafe_count + 1))
        fi
    done
}

# has_head_commit : 지금 브랜치에 커밋이 있다. 커밋이 하나도 없는 저장소에서는 HEAD를 읽지 않는다.
has_head_commit() {
    g rev-parse --verify --quiet 'HEAD^{commit}' > /dev/null
}

# resume_issue : 둘째 인자로 가리킨 이슈의 시작을 이을 수 있는지를 낸다.
resume_issue() {
    local i matched=() name dirs=() overview_path
    collect_issue_branches
    i=0
    while [ "$i" -lt "${#ib_branch[@]}" ]; do
        if [[ $key =~ $RE_DIGITS ]]; then
            if [ "${ib_number[i]}" = "$key" ]; then
                matched+=("$i")
            fi
        elif [ "${ib_dir[i]}" = "$key" ]; then
            matched+=("$i")
        fi
        i=$((i + 1))
    done

    # 맞는 이슈 브랜치가 여럿이다. issue_ambiguous (맞는 이슈 디렉토리가 여럿이다)와 뜻이 달라 다른 코드를 낸다.
    if [ "${#matched[@]}" -gt 1 ]; then
        local branches=()
        for i in "${matched[@]}"; do
            branches+=("${ib_branch[i]}")
        done
        put_list issue_branches "${branches[@]}"
        blocked issue_branch_ambiguous
    fi

    # 맞는 이슈 브랜치가 하나다. 그 브랜치에 개요가 커밋되지 않았거나 draft로 커밋되어 있으면 끊긴 시작이다.
    # 그 밖의 개요가 커밋되어 있으면 이미 시작된 이슈다.
    if [ "${#matched[@]}" -eq 1 ]; then
        i=${matched[0]}
        issue=${ib_dir[i]}
        issue_dir=doc/issue/$issue
        overview_path=$issue_dir/README.md
        put_string issue "$issue"
        put_string issue_branch "${ib_branch[i]}"
        check_issue_symlink
        local draft_committed=false
        if overview_committed "refs/heads/${ib_branch[i]}" "$issue"; then
            # 이슈 스킬은 초안을 커밋하면서 쓰므로, draft로 커밋된 개요는 그 스킬이 잇는 끊긴 시작이다.
            # 다른 스킬은 지금처럼 overview_draft로 막힌다 (read_head_record_and_overview, run_iterate).
            # status를 읽지 못하는 개요 (프런트매터를 쓰기 전에 시작한 이슈 등)도 커밋되어 있으므로 이미 시작된 이슈다.
            if ! overview_draft_committed "refs/heads/${ib_branch[i]}" "$issue"; then
                blocked_at issue_started "$overview_path" "${ib_branch[i]}"
            fi
            draft_committed=true
        fi
        # draft는 작업 트리만 말한다. 다른 브랜치에서 부르면 초안이 커밋되어 있어도 false일 수 있다.
        if has_worktree_overview "$issue"; then
            put draft true
        else
            put draft false
        fi
        put draft_committed "$draft_committed"
        finish resume resume_start
    fi

    # 맞는 이슈 브랜치가 없다. 지금 브랜치에 커밋된 이슈 디렉토리와 견준다. 서브모듈의 항목은 디렉토리가 아니다.
    if has_head_commit; then
        read_committed_dirs HEAD
        for name in ${committed_dirs[@]+"${committed_dirs[@]}"}; do
            if [ "${#name}" -le "$NAME_MAX" ] && [[ $name =~ $RE_ISSUE_NAME ]]; then
                if [[ $key =~ $RE_DIGITS ]]; then
                    if [ "${name%%-*}" = "$key" ]; then
                        dirs+=("$name")
                    fi
                elif [ "$name" = "$key" ]; then
                    dirs+=("$name")
                fi
            else
                count_skipped "$name" "$NAME_MAX"
            fi
        done
    fi
    if [ "${#dirs[@]}" -gt 1 ]; then
        blocked issue_ambiguous
    fi
    if [ "${#dirs[@]}" -eq 1 ]; then
        issue=${dirs[0]}
        issue_dir=doc/issue/$issue
        put_string issue "$issue"
        check_issue_symlink
        if overview_committed HEAD "$issue"; then
            blocked_at issue_started "$issue_dir/README.md"
        fi
    fi
    blocked nothing_to_resume
}

# start_issue_facts : 새 이슈를 시작할 때 쓸 사실을 낸다.
start_issue_facts() {
    local remote safe_remotes=() remote_count=0 has_origin=no default_remote='' start_point='' start_reason=''
    local ref rest head_ref i objects=() worktree_index=no start_index=no entry name next_dirs=()

    # 1. 원격. 꼴이 맞지 않는 이름은 옮기지 않고 센다. 기본 브랜치를 읽는 원격을 고를 때는 모든 원격을 센다.
    local ok=no
    while IFS= read -r remote; do
        if [ "$remote" = "$READ_OK" ]; then
            ok=yes
            continue
        fi
        [ -n "$remote" ] || continue
        remote_count=$((remote_count + 1))
        if [ "${#remote}" -gt "$NAME_MAX" ] || ! [[ $remote =~ $RE_BRANCH ]] || [[ $remote == -* ]]; then
            count_skipped "$remote" "$NAME_MAX"
            continue
        fi
        safe_remotes+=("$remote")
        if [ "$remote" = origin ]; then
            has_origin=yes
        fi
    done < <(g remote && printf '%s\n' "$READ_OK")
    # git remote가 실패한 것을 원격이 없는 것으로 읽지 않는다.
    if [ "$ok" != yes ]; then
        blocked repository_unreadable
    fi
    sort_items=(${safe_remotes[@]+"${safe_remotes[@]}"})
    sorted
    safe_remotes=(${sort_items[@]+"${sort_items[@]}"})

    # 2. 원격을 따르는 참조에 있는 이슈 브랜치의 번호. 원격마다 refs/remotes/{원격}/issue/ 아래만 읽는다.
    for remote in ${safe_remotes[@]+"${safe_remotes[@]}"}; do
        ok=no
        while IFS= read -r ref; do
            if [ "$ref" = "$READ_OK" ]; then
                ok=yes
                continue
            fi
            rest=${ref#refs/remotes/"$remote"/}
            if [[ $rest =~ $RE_ISSUE_BRANCH ]]; then
                consider_number "${BASH_REMATCH[1]}"
            elif [[ $rest =~ $RE_ISSUE_BRANCH_LONG_NUMBER ]]; then
                unsafe_count=$((unsafe_count + 1))
            fi
        done < <(g for-each-ref --format='%(refname)' "refs/remotes/$remote/issue/" && printf '%s\n' "$READ_OK")
        if [ "$ok" != yes ]; then
            blocked repository_unreadable
        fi
    done

    # 3. 로컬의 이슈 브랜치의 번호와 끊긴 시작. 원격을 따르는 참조에만 있는 이슈 브랜치는 끊긴 시작이 아니다.
    #    끊긴 시작은 개요가 커밋되지 않았거나 draft로 커밋된 이슈 브랜치다. 그 밖의 개요가 커밋된 것은 이미 시작된 이슈다.
    local draft_committed
    collect_issue_branches
    i=0
    while [ "$i" -lt "${#ib_branch[@]}" ]; do
        consider_number "${ib_number[i]}"
        draft_committed=''
        if ! overview_committed "refs/heads/${ib_branch[i]}" "${ib_dir[i]}"; then
            draft_committed=false
        elif overview_draft_committed "refs/heads/${ib_branch[i]}" "${ib_dir[i]}"; then
            draft_committed=true
        fi
        if [ -n "$draft_committed" ]; then
            quote "${ib_dir[i]}"
            object="{\"issue\":$quoted"
            quote "${ib_branch[i]}"
            object+=",\"branch\":$quoted"
            if has_worktree_overview "${ib_dir[i]}"; then
                object+=',"draft":true'
            else
                object+=',"draft":false'
            fi
            object+=",\"draft_committed\":$draft_committed}"
            objects+=("$object")
        fi
        i=$((i + 1))
    done

    # 4. 기본 시작점. 원격이 있으면 원격의 기본 브랜치 (refs/remotes/{원격}/HEAD가 가리키는 참조)이고, 없으면 지금 브랜치다.
    if [ "$remote_count" -gt 0 ]; then
        if [ "$has_origin" = yes ]; then
            default_remote=origin
        elif [ "$remote_count" -eq 1 ] && [ "${#safe_remotes[@]}" -eq 1 ]; then
            default_remote=${safe_remotes[0]}
        fi
        if [ -z "$default_remote" ]; then
            start_reason=default_remote_unknown
        elif head_ref=$(g symbolic-ref --quiet "refs/remotes/$default_remote/HEAD") \
            && [[ $head_ref == refs/remotes/"$default_remote"/* ]] \
            && [ "${#head_ref}" -le "$NAME_MAX" ] && [[ $head_ref =~ $RE_BRANCH ]] \
            && g rev-parse --verify --quiet "$head_ref^{commit}" > /dev/null; then
            start_point=$head_ref
        else
            start_reason=default_branch_unknown
        fi
    elif [ -z "$branch" ]; then
        start_reason=no_branch
    elif [[ $branch =~ $RE_IN_ISSUE_BRANCH ]]; then
        start_reason=current_branch_in_issue
    elif ! has_branch "$branch"; then
        # 커밋이 하나도 없는 브랜치다. 그 브랜치에서 이슈 브랜치를 가를 수 없다.
        start_reason=current_branch_unborn
    else
        start_point=refs/heads/$branch
    fi

    # 5. 이슈의 색인의 번호. 작업 트리의 색인은 보통 파일일 때만 읽는다 (심볼릭 링크는 공통 1에서 막았다).
    if [ -f doc/issue/README.md ]; then
        worktree_index=yes
        count_index_summary "$(worktree_index_text | index_link_summary)"
    fi
    if [ -n "$start_point" ] && regular_blob "$start_point" doc/issue/README.md; then
        start_index=yes
        count_index_summary "$(blob_index_text "$blob_oid" | index_link_summary)"
    fi
    # 색인이 둘 다 없으면 색인 대신 커밋된 디렉토리를 센다. 커밋되지 않은 디렉토리는 세지 않는다.
    if [ "$worktree_index" = no ] && [ "$start_index" = no ]; then
        if has_head_commit; then
            count_committed_dirs HEAD
        fi
        if [ -n "$start_point" ]; then
            count_committed_dirs "$start_point"
        fi
    fi
    # 다음 번호가 열 자리가 되면 스크립트가 그 이슈 브랜치를 다시 읽지 못한다. 번호를 내지 않고 막는다.
    if [ "$max_number" -ge "$ISSUE_NUMBER_MAX" ]; then
        blocked next_number_too_large
    fi
    local next_number=$((max_number + 1))

    # 6. 작업 트리에서 이름이 다음 번호로 시작하는 디렉토리. 심볼릭 링크는 따라가지 않고 next_number_symlinks에 따로 낸다.
    local next_links=()
    for entry in doc/issue/"$next_number"-*; do
        if [ -L "$entry" ]; then
            :
        elif ! [ -d "$entry" ]; then
            continue
        fi
        name=${entry#doc/issue/}
        if ! [ "${#name}" -le "$NAME_MAX" ] || ! [[ $name =~ $RE_ISSUE_NAME ]]; then
            count_skipped "$name" "$NAME_MAX"
        elif [ -L "$entry" ]; then
            next_links+=("$name")
        else
            next_dirs+=("$name")
        fi
    done

    put next_number "$next_number"
    if [ -n "$start_point" ]; then
        put_string start_point "$start_point"
    else
        put_string start_point_reason "$start_reason"
    fi
    if [ -n "$default_remote" ]; then
        put_string default_remote "$default_remote"
    fi
    put_list remotes ${safe_remotes[@]+"${safe_remotes[@]}"}
    put_objects interrupted_starts ${objects[@]+"${objects[@]}"}
    put_list next_number_dirs ${next_dirs[@]+"${next_dirs[@]}"}
    put_list next_number_symlinks ${next_links[@]+"${next_links[@]}"}
    finish start start_issue
}

run_issue() {
    if [ "$has_issue_text" = yes ]; then
        resume_issue
    fi
    start_issue_facts
}

# ============================================================
# TODO 스킬
# ============================================================
# doc/todo 바로 아래에서 쓰인 이름을 낸다. ls와 같이 .으로 시작하는 이름은 보지 않고, 목차 README.md는 이름으로 세지 않는다.
# 디렉토리, 파일, 심볼릭 링크를 가리지 않고 이름만 읽는다. 링크를 따라가지 않고, TODO 문서의 글은 읽지 않는다.
# 꼴이 맞지 않거나 상한보다 긴 이름은 바뀐 파일의 수와 섞이지 않게 field가 todo_names인 notices로 따로 센다.

run_todo() {
    local names=() entry name unsafe=0 long=0 extra=0
    # 실행 환경이 정한 글롭과 견주기의 설정 (물려받거나 BASH_ENV가 정한 GLOBIGNORE와 shopt)이 쓰인 이름을 바꾸지 않게,
    # 이 판정에서는 bash의 기본값으로 둔다. 다른 스킬 이름의 판정에는 손대지 않는다.
    unset GLOBIGNORE
    shopt -u nullglob dotglob nocaseglob failglob nocasematch
    if [ -d doc/todo ]; then
        # 목록을 읽을 수 없는 디렉토리를 "이름이 없다"로 읽지 않는다.
        if ! [ -r doc/todo ] || ! [ -x doc/todo ]; then
            blocked repository_unreadable
        fi
        # 글롭은 LC_ALL=C에서 바이트 순서로 펼쳐지고, 그것이 출력의 차례다. 그래서 정렬하지 않고
        # 앞의 LIST_MAX개만 담고, 나머지는 수만 센다. 이름이 아주 많아도 배열과 정렬이 커지지 않는다.
        for entry in doc/todo/*; do
            # 맞는 것이 없으면 bash는 패턴을 그대로 남긴다. 있는 것만 본다.
            if ! [ -e "$entry" ] && ! [ -L "$entry" ]; then
                continue
            fi
            name=${entry#doc/todo/}
            if [ "$name" = README.md ]; then
                continue
            fi
            if [ "${#name}" -gt "$NAME_MAX" ]; then
                long=$((long + 1))
            elif ! [[ $name =~ $RE_TODO_NAME ]]; then
                unsafe=$((unsafe + 1))
            elif [ "${#names[@]}" -lt "$LIST_MAX" ]; then
                names+=("$name")
            else
                extra=$((extra + 1))
            fi
        done
    fi
    put_list todo_names ${names[@]+"${names[@]}"}
    truncated todo_names $((${#names[@]} + extra))
    if [ "$unsafe" -gt 0 ]; then
        notices+=("{\"code\":\"unsafe_names_skipped\",\"field\":\"todo_names\",\"count\":$unsafe}")
    fi
    if [ "$long" -gt 0 ]; then
        notices+=("{\"code\":\"long_names_skipped\",\"field\":\"todo_names\",\"count\":$long}")
    fi
    finish start write_todo
}

# ============================================================
# 스킬마다 2. 판정
# ============================================================

case $skill in
    design) run_design ;;
    execute) run_execute ;;
    iterate) run_iterate ;;
    issue) run_issue ;;
    todo) run_todo ;;
esac
internal_error
