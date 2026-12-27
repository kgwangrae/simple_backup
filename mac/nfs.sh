# backup-to-nfs.sh에서 불러옵니다. 연결과 해제에만 관리자 권한이 필요합니다.
# 미리 연결해 둔 공유는 자동으로 해제하지 않습니다.

mount_state() {
    local line table
    table=$(mount) || return 2
    while IFS= read -r line; do
        case "$line" in
            "$remote on $mnt (nfs,"*|"$remote on $mnt (nfs)") return 0 ;;
            *" on $mnt ("*) return 2 ;;
        esac
    done <<< "$table"
    return 1
}

connect_nfs() {
    if mount_state; then
        echo "기존 NFS 연결을 사용합니다.  $mnt"
        return
    else
        [[ $? == 1 ]] || fail "다른 장치가 연결되어 있거나 연결 상태를 확인할 수 없습니다.  $mnt"
    fi
    [[ ! -L $mnt ]] || fail "연결할 위치가 심볼릭 링크입니다.  $mnt"
    mkdir -p "$mnt"
    local contents
    contents=$(ls -A "$mnt")
    [[ -z $contents ]] || fail "마운트할 위치에 다른 파일이 있습니다.  $mnt"

    # nfc는 NAS에 보낼 때 한글 등을 조합합니다. 쓰기 중 응답이 늦어도 임의로 포기하지 않습니다.
    echo "NFS 공유에 연결합니다.  $remote"
    sudo /sbin/mount -t nfs -o vers=4,tcp,intr,nfc,resvport,timeo=600,retrans=5 "$remote" "$mnt" ||
        fail '연결하지 못했습니다. 네트워크나 VPN, NAS의 NFS 권한과 공유 경로를 확인하세요.'
    owned=1
    mount_state || fail '예정한 NFS 공유와 실제 연결이 다릅니다. mount 명령으로 확인하세요.'
}

disconnect_nfs() {
    # 작업 중 다른 장치가 연결됐을 때나 다른 프로그램이 사용하는 중에는 강제로 해제하지 않습니다.
    mount_state || return 1
    if [[ $action == umount ]]; then
        sudo /sbin/umount "$mnt"
    else
        # 긴 백업이 끝난 뒤 암호 입력을 기다리며 멈추지 않게 합니다.
        sudo -n /sbin/umount "$mnt"
    fi
}

check_target() {
    mount_state || fail '등록한 NFS 연결을 확인할 수 없어 중단합니다.'
    [[ ! -L $slot && -d $slot && ! -L $data && -d $data && ! -L $marker && -f $marker ]] ||
        fail '등록한 전용 폴더나 확인 파일이 없습니다. NAS의 경로와 권한을 확인하세요.'
    [[ $(cat "$marker") == "$identity" ]] || fail 'NAS의 확인 파일이 등록 정보와 다릅니다. 대상이 맞는지 확인하세요.'
}

register_target() {
    # 기존 자료가 들어 있는 폴더를 미러링 대상으로 인수하지 않습니다.
    mkdir "$slot" || fail '새 전용 폴더를 만들 수 없습니다. 쓰기 권한을 확인하거나 다른 이름을 지정하세요.'
    mkdir "$data"
    printf '%s\n' "$identity" > "$marker"
    check_target
}
