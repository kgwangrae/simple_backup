#!/bin/bash
# Mac의 홈 또는 지정한 폴더를 등록된 NFS 공유에 미러링합니다. 사용 순서는 README를 참고하세요.
set -euo pipefail
umask 077
unset CDPATH
here=$(cd -P -- "$(dirname "$0")" && pwd)
# shellcheck source=nfs.sh
source "$here/nfs.sh"
state="$HOME/.simple-backup"
config="$state/config"
filters="$state/excludes.txt"
mnt="$state/nfs"
action=${1:-preview}
owned=0
stage=''

fail() { printf '중단  %s\n' "$1" >&2; exit 1; }
usage() {
    echo "처음     bash backup-to-nfs.sh setup '서버:/공유경로' '새 폴더명' [원본]"
    echo '이후     bash backup-to-nfs.sh preview | sync [--delete-excluded]'
    echo '기타     bash backup-to-nfs.sh archive | mount | umount | benchmark'
    exit 2
}

case "$action" in
    setup) [[ $# == 3 || $# == 4 ]] || usage ;;
    preview|sync) [[ $# -le 1 || ( $# == 2 && $2 == --delete-excluded ) ]] || usage ;;
    archive|mount|umount|benchmark) [[ $# == 1 ]] || usage ;;
    *) usage ;;
esac
[[ $EUID != 0 ]] || fail 'sudo를 빼고 본인 계정으로 실행하세요.'
[[ ! -L $state ]] || fail "설정 폴더가 링크입니다.  $state"
mkdir -p "$state/logs"
mkdir "$state/running" 2>/dev/null ||
    fail "다른 작업이 실행 중인지 확인하세요. 강제 종료했다면 README의 복구 안내를 확인하세요.  $state/running"

finish() {
    local result=$?
    trap - EXIT INT TERM HUP
    set +e
    if [[ $owned == 1 ]]; then
        if disconnect_nfs; then
            echo '이번에 연결한 NFS 공유를 해제했습니다.'
        else
            echo '자동 해제를 마치지 못했습니다. 사용 중인 창을 닫고 bash backup-to-nfs.sh umount 를 실행하세요.' >&2
        fi
    fi
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
    rmdir "$state/running"
    printf '%s  종료 코드 %s · %s초\n' "$(date '+%F %T')" "$result" "$SECONDS"
    exit "$result"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
log="$state/logs/$(date +%Y%m%d-%H%M%S)-$action-$$.log"
: > "$log"
exec > >(tee -a "$log") 2>&1
echo "작업  $action    로그  $log"

# 설정은 명령으로 실행하지 않고 한 줄씩 읽습니다. 같은 경로에 다른 폴더가 생기면 중단합니다.
source_id() { stat -f '%i:%B' "$1"; }  # 폴더 번호와 생성 시각
if [[ -f $config ]]; then
    {
        IFS= read -r remote && IFS= read -r name && IFS= read -r src &&
        IFS= read -r original && IFS= read -r identity
    } < "$config" || fail '설정을 읽지 못했습니다. 등록 정보를 확인하세요.'
elif [[ $action != setup ]]; then
    fail '먼저 setup으로 NAS를 등록하세요.'
fi
reuse=0
if [[ $action == setup ]]; then
    input=${4-"$HOME"}
    [[ -d $input ]] || fail "원본 폴더가 없습니다.  $input"
    folder=$(cd -P -- "$input" && pwd)
    [[ $folder -ef $input ]] || fail '원본 경로를 확인하세요.'
    address=${2%/}
    if [[ $address == *: ]]; then address=$2; fi
    if [[ ${remote-} == "$address" && ${name-} == "$3" && ${src-} == "$folder" ]]; then
        reuse=1
    else
        remote=$address
        name=$3
        src=$folder
        original=$(source_id "$src")
        identity=$(uuidgen)
    fi
fi
[[ $remote =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*:/ && $remote != *$'\n'* ]] || fail 'NAS 주소를 서버:/공유경로 형식으로 입력하세요.'
[[ -n $name && $name != .* && $name != */* && $name != *$'\n'* ]] || fail '전용 폴더 이름 하나를 지정하세요. 점으로 시작하거나 /를 넣을 수 없습니다.'
[[ $src == /* && $src != / && $src != *$'\n'* && $src != "$state" && $src != "$state/"* && $HOME != "$src/"* ]] ||
    fail '원본은 홈 폴더나 별도 자료 폴더로 지정하세요.'
[[ -n $identity && -n $original ]] || fail '등록 정보가 비어 있습니다.'
slot="$mnt/$name"
marker="$slot/.simple-backup-id"
data="$slot/files"

# macOS 내장 openrsync에는 전체 진행률과 중단 파일 처리에 필요한 옵션이 없습니다.
choose_rsync() {
    local candidate version
    for candidate in "$(command -v rsync || true)" /opt/homebrew/bin/rsync /usr/local/bin/rsync; do
        [[ -x $candidate ]] || continue
        version=$("$candidate" --version) || continue
        if [[ $version =~ ^rsync[[:space:]]+version[[:space:]]+([0-9]+)\.([0-9]+) ]] &&
           (( BASH_REMATCH[1] > 3 || (BASH_REMATCH[1] == 3 && BASH_REMATCH[2] >= 1) )); then
            rsync_bin=$candidate
            return
        fi
    done
    fail 'rsync 3.1 이상이 필요합니다. brew install rsync 를 실행하세요.'
}

check_source() {
    [[ -d $src && ! -L $src && $(source_id "$src") == "$original" ]] ||
        fail '원본 폴더가 없거나 등록 당시와 다릅니다. 연결과 원본 위치를 확인하세요.'
    local entries
    entries=$(find "$src" -mindepth 1 -maxdepth 1 ! -name .simple-backup ! -name .DS_Store \
        ! -name .Trash ! -name .localized -print) || fail '원본을 읽을 수 없습니다.'
    [[ -n $entries ]] || fail '원본이 비었습니다. NAS 자료를 지우지 않고 중단합니다.'
    # 단독 ! 는 앞서 적용한 설정·작업 폴더 제외 규칙까지 취소합니다.
    [[ -f $filters && -r $filters ]] || fail "제외 목록을 읽을 수 없습니다.  $filters"
    awk '/^![[:space:]]*$/ { exit 1 }' "$filters" || fail "제외 목록에서 ! 한 글자만 있는 줄을 지우세요.  $filters"
}

case "$action" in
    mount) connect_nfs; check_target; owned=0; echo "연결 위치  $mnt"; exit ;;
    umount) disconnect_nfs || fail '등록한 공유의 연결 여부와 사용 중인 창을 확인하세요.'; echo '연결을 해제했습니다.'; exit ;;
    benchmark) connect_nfs; check_target; (cd "$slot" && bash "$here/benchmark-fio-nfs.sh"); exit ;;
esac

choose_rsync
if [[ $action == setup ]]; then
    [[ -e $filters ]] || cp "$here/mac-excludes.txt" "$filters"
    check_source
    connect_nfs
    if [[ $reuse == 1 ]]; then
        check_target
    else
        register_target
        printf '%s\n' "$remote" "$name" "$src" "$original" "$identity" > "$config.new"
        mv "$config.new" "$config"
    fi
    echo "등록했습니다.  $src → ${remote%/}/$name/files"
    echo "제외 목록을 확인한 뒤 bash backup-to-nfs.sh preview 를 실행하세요.  $filters"
    exit
fi

check_source
caffeinate -i -w "$$" >/dev/null 2>&1 &
# 초기 압축과 다음 미러에 같은 파일을 넣습니다. 권한·소유자 변경이나 링크 추적은 하지 않습니다.
options=(-rtx8 --itemize-changes --stats --human-readable --timeout=300
         --exclude=/.simple-backup/ --exclude=.rsync-partial/)
if [[ $src -ef $HOME ]]; then
    options+=(--exclude=/Library/ --exclude=/Applications/)
    echo '홈 최상위 Library와 Applications는 제외합니다.'
fi
options+=(--exclude-from="$filters")
echo "원본  $src    제외 목록  $filters"

if [[ $action == archive ]]; then
    stage=$(mktemp -d "$state/pack.XXXXXXXX")
    mkdir "$stage/files"
    "$rsync_bin" "${options[@]}" "$src/" "$stage/files/"
    archive="$state/initial-$(date +%Y%m%d-%H%M%S)-$$.tgz"
    COPYFILE_DISABLE=1 tar -czf "$stage/initial.tgz" -C "$stage/files" .
    mv "$stage/initial.tgz" "$archive"
    echo "Mac에 압축본을 만들었습니다.  $archive"
    echo "NAS의 비어 있는 $name/files 안에 푼 뒤 preview로 비교하세요."
    exit
fi

# NFS도 rsync에는 로컬 경로입니다. 일부만 전송된 파일은 따로 두고 다음 전송 때 재사용합니다.
# 전송 중 원본을 읽지 못한 경우에 대비해 파일 목록 전체를 확인한 뒤 삭제합니다.
options+=(--delete-after --no-whole-file --partial-dir=.rsync-partial --info=progress2)
# Mac의 분해형 파일명을 NAS의 UTF-8 이름과 비교합니다. 로컬 압축에는 적용하지 않습니다.
if [[ $OSTYPE == darwin* ]]; then options+=("--iconv=utf-8-mac,utf-8"); fi
if [[ ${2-} == --delete-excluded ]]; then
    options+=(--delete-excluded)
    echo '주의  제외한 파일도 files에서 빠집니다. 이전 사본은 NAS의 previous에 남습니다.'
fi
if [[ $action == preview ]]; then
    options+=(--dry-run)
    echo '미리보기입니다. *deleting은 다음 동기화 때 files에서 지울 항목입니다.'
else
    echo '원본에서 지운 파일은 files에서도 지웁니다. 삭제·교체 전 파일은 previous에 보관합니다.'
fi
echo "대상  ${remote%/}/$name/files"
if [[ $action == sync && ${2-} == --delete-excluded ]]; then
    printf '모든 제외 규칙을 기존 사본에도 적용할까요? 계속하려면 Y를 입력하세요. '
    if ! IFS= read -r answer || [[ $answer != [Yy] ]]; then
        echo '동기화를 취소했습니다.'
        exit 2
    fi
fi
connect_nfs
attempt=1
while :; do
    check_source
    check_target
    # 재시도 중 같은 파일을 다시 교체해도 처음 사본이 남도록 매번 새 위치를 씁니다.
    transfer=("${options[@]}")
    if [[ $action == sync ]]; then
        [[ ! -L $slot/previous ]] || fail '이전 사본을 보관할 previous가 링크입니다. NAS 폴더를 확인하세요.'
        mkdir -p "$slot/previous" || fail 'previous 폴더를 만들 수 없습니다. NAS 쓰기 권한을 확인하세요.'
        saved=$(mktemp -d "$slot/previous/$(date +%Y%m%d-%H%M%S)-XXXXXXXX") ||
            fail '이전 사본을 보관할 수 없습니다. NAS 권한과 여유 공간을 확인하세요.'
        transfer+=(--backup-dir="$saved")
    fi
    echo "$(date '+%F %T')  전송 시도 $attempt"
    code=0
    (cd -P "$data" && "$rsync_bin" "${transfer[@]}" "$src/" ./) || code=$?
    if [[ $action == sync ]]; then
        # 비어 있을 때만 지웁니다. 실패한 전송에서도 이미 옮긴 파일이 있을 수 있습니다.
        rmdir "$saved" 2>/dev/null || echo "이전 사본 위치  $name/previous/${saved##*/}"
    fi
    if [[ $code == 0 ]]; then
        if [[ $action == preview ]]; then
            echo "미리보기를 마쳤습니다. 삭제 목록 확인 후 bash backup-to-nfs.sh sync${2:+ $2} 를 실행하세요."
        else
            echo '동기화를 마쳤습니다.'
        fi
        break
    fi

    # 연결 오류는 간격을 늘려 재시도하되, 권한과 용량 문제는 오래 반복하지 않습니다.
    case "$code" in
        10|12|30|35) limit=10 ;;
        11|23|24) limit=1 ;;
        *) limit=0 ;;
    esac
    if (( attempt > limit )); then
        echo "작업을 마치지 못했습니다. 연결, 읽기·쓰기 권한과 남은 공간을 확인하세요. (rsync $code)" >&2
        exit "$code"
    fi
    echo "rsync $code · $((attempt * 5))초 뒤 원본과 NAS를 다시 확인합니다."
    sleep "$((attempt * 5))"
    attempt=$((attempt + 1))
done
