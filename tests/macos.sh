#!/bin/bash
# 임시 홈과 공유 폴더를 사용합니다. 마운트만 흉내 내고 rsync와 tar는 실제로 실행합니다.
set -euo pipefail
unset CDPATH
script=$(cd -P "$(dirname "$0")/../mac" && pwd)/backup-to-nfs.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/simple-backup.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
trap 'echo "백업 시험 실패 (줄 $LINENO)" >&2' ERR
cd -P "$tmp"
export HOME="$PWD/시험 홈" PATH="$PWD/bin:$PATH"
export share="$PWD/share" mock_remote='nas.example:/backup'
state="$HOME/.simple-backup"
export point="$state/nfs" mock_table="$PWD/table"
mkdir bin "$share" "$HOME" "$HOME/Library" "$HOME/빈 폴더" restored unpacked
: > "$mock_table"

# 공유 폴더를 옮겨 연결과 해제를 재현합니다. 실제 sudo에는 인자를 넘기지 않습니다.
cat > bin/mock <<'MOCK'
#!/bin/bash
set -eu
case ${0##*/} in
    mount) cat "$mock_table" ;;
    sudo)
        [[ $1 != -n ]] || shift
        case $1 in
            /sbin/mount)
                [[ ${6-} == "$mock_remote" && ${7-} == "$point" ]]
                rmdir "$point"
                mv "$share" "$point"
                printf '%s on %s (nfs, nodev)\n' "$mock_remote" "$point" > "$mock_table" ;;
            /sbin/umount)
                [[ $2 == "$point" && ! -e $share ]]
                mv "$point" "$share"
                mkdir "$point"
                : > "$mock_table" ;;
            *) exit 2 ;;
        esac ;;
    stat) /usr/bin/stat -c '%i:%W' -- "$3" ;;
    uuidgen) cat /proc/sys/kernel/random/uuid ;;
    caffeinate) exit 0 ;;
esac
MOCK
chmod +x bin/mock
for tool in mount sudo; do ln -s mock "bin/$tool"; done
if [[ $(uname) == Linux ]]; then
    for tool in stat uuidgen caffeinate; do ln -s mock "bin/$tool"; done
fi
[[ $(command -v sudo) == "$PWD/bin/sudo" && $(command -v mount) == "$PWD/bin/mount" ]]

run() {
    local expected=$1 code=0
    shift
    echo "시험  $* (예상 종료 코드 $expected)"
    output=$(/bin/bash "$script" "$@" 2>&1) || code=$?
    if [[ $code != "$expected" || -d $state/running ]]; then
        echo "$output" >&2
        exit 1
    fi
}

name='맥 백업'
slot="$share/$name"
files="$slot/files"
file='여행 기록.txt'
accent=$'cafe\xcc\x81.txt'  # 분해형 유니코드로 쓴 café
echo '수정 전 문서' > "$HOME/$file"
echo 커피 > "$HOME/$accent"
echo 삭제 > "$HOME/remove.txt"
echo 보존 > "$HOME/keep.txt"
echo '폴더로 바뀌기 전' > "$HOME/change"
mkdir "$HOME/Applications"
echo 제외 > "$HOME/Library/settings"
echo 제외 > "$HOME/Applications/tool"
ln -s Library "$HOME/link"
run 0 setup "$mock_remote" "$name"
[[ -s $state/config && -s $slot/.simple-backup-id && -d $files ]]
cmp "$state/excludes.txt" "${script%/*}/mac-excludes.txt"
cp "$state/config" saved-config
run 0 setup "$mock_remote" "$name"
cmp saved-config "$state/config"
mkdir "$share/existing"
run 1 setup "$mock_remote" existing
[[ -z $(ls -A "$share/existing") ]]
run 0 preview
[[ $output == *remove.txt* && -z $(ls -A "$files") ]]
run 0 sync
cmp "$HOME/$file" "$files/$file"
cmp "$HOME/$accent" "$files/$accent"
[[ -d $files/빈\ 폴더 && ! -e $files/Library && ! -e $files/Applications && ! -e $files/.simple-backup ]]
[[ ! -L $files/link && ! -e $files/link ]]

[[ ! -e $slot/previous ]]

# 미리보기는 삭제하지 않습니다. 새로 제외한 항목은 명시적으로 요청해야 지웁니다.
echo 짧게 > "$HOME/$file"
touch -t 200101011200 "$HOME/$file"
rm "$HOME/remove.txt"
echo /keep.txt >> "$state/excludes.txt"
run 0 preview
grep -Eq '\*deleting +remove\.txt' <<< "$output"
[[ -f $files/remove.txt && $(cat "$files/$file") == '수정 전 문서' ]]
# 지운 파일은 동기화 전에 꺼내고, 파일이 폴더로 바뀌는 경우도 확인합니다.
cp "$files/remove.txt" restored/
rm "$HOME/change"
mkdir "$HOME/change"
echo 새파일 > "$HOME/change/item"
run 0 sync
[[ ! -e $files/remove.txt && -f $files/keep.txt && ! -e $slot/previous ]]
[[ $(cat restored/remove.txt) == 삭제 ]]
cmp "$HOME/$file" "$files/$file"
cmp "$HOME/change/item" "$files/change/item"
run 0 preview
[[ $output != *'*deleting '* && $output != *'>f'* ]]
run 0 sync
# 과거에 만든 보관 폴더는 동기화 대상 밖에 있습니다.
mkdir "$slot/previous"
echo 기존자료 > "$slot/previous/old.txt"
run 0 preview --delete-excluded
grep -Eq '\*deleting +keep\.txt' <<< "$output"
[[ -f $files/keep.txt ]]
run 2 sync --delete-excluded </dev/null
[[ -f $files/keep.txt ]]
run 0 sync --delete-excluded <<< Y
[[ ! -e $files/keep.txt && -f $HOME/keep.txt ]]
[[ $(ls -A "$slot/previous") == old.txt ]]
[[ $(cat "$slot/previous/old.txt") == 기존자료 ]]

# 속도 값은 환경마다 다릅니다. 네 가지 측정을 끝내고 임시 파일을 지웠는지만 봅니다.
if [[ $OSTYPE == darwin* ]]; then
    run 0 benchmark
    [[ $output == *seqwrite* && $output == *seqread* && $output == *randwrite* && $output == *randread* ]]
    [[ -z $(find "$slot" -maxdepth 1 -name '.fio.*' -print) ]]
fi
run 0 archive
tar -xzf "$state"/initial-*.tgz -C unpacked
cmp "$HOME/$file" "unpacked/$file"
[[ ! -e unpacked/.simple-backup && ! -e unpacked/Library && ! -e unpacked/keep.txt ]]

# 초기 압축본으로 시작해도 같은 내용을 다시 보내거나 지우지 않아야 합니다.
mv "$files" first-backup
mv unpacked "$files"
run 0 preview
[[ $output != *'*deleting '* && $output != *'>f'* ]]

# 기존 연결 재사용, 잘못된 공유와 표식 거부, 읽기 실패 후 종료 코드 보존.
echo 남겨둠 > "$files/only.txt"
run 0 mount
run 0 preview
[[ -s $mock_table && ! -e $share ]]
cp "$point/$name/files/$file" restored/
cmp "$HOME/$file" "restored/$file"
cp "$mock_table" saved-table
printf 'other.example:/backup on %s (nfs)\n' "$point" > "$mock_table"
run 1 sync
[[ -s $mock_table && -f $point/$name/files/only.txt ]]
mv saved-table "$mock_table"
run 0 umount
mv "$slot/.simple-backup-id" saved-id
echo wrong > "$slot/.simple-backup-id"
run 1 sync
[[ -f $files/only.txt ]]
mv saved-id "$slot/.simple-backup-id"
cp "$state/excludes.txt" saved-rules
echo '!' >> "$state/excludes.txt"
run 1 sync
[[ -f $files/only.txt ]]
mv saved-rules "$state/excludes.txt"
echo 읽기불가 > "$HOME/blocked.txt"
chmod 000 "$HOME/blocked.txt"
run 23 sync
[[ ! -s $mock_table && -f $files/only.txt && ! -e $files/blocked.txt ]]

# 설정 폴더나 Finder가 만든 파일만 남은 홈으로 미러링하면 안 됩니다.
mkdir held
mv "$HOME"/* held/
run 1 sync
touch "$HOME/.DS_Store"
run 1 sync
cmp "held/$file" "$files/$file"

# 홈이 아닌 원본에서는 예시 줄의 #을 지웠을 때만 최상위 두 폴더를 뺍니다.
docs="$HOME/Documents"
mkdir -p "$docs/Library" "$docs/Applications" "$docs/sub/Library"
echo 문서 > "$docs/메모.txt"
echo 설정 > "$docs/Library/settings"
echo 앱 > "$docs/Applications/tool"
echo 유지 > "$docs/sub/Library/nested"
run 0 setup "$mock_remote" documents "$docs"
run 0 sync
cmp "$docs/Library/settings" "$share/documents/files/Library/settings"
cmp "$docs/Applications/tool" "$share/documents/files/Applications/tool"
sed -e 's|^#/Library/$|/Library/|' -e 's|^#/Applications/$|/Applications/|' "$state/excludes.txt" > updated
mv updated "$state/excludes.txt"
run 0 setup "$mock_remote" filtered "$docs"
run 0 sync
[[ ! -e $share/filtered/files/Library && ! -e $share/filtered/files/Applications ]]
cmp "$docs/sub/Library/nested" "$share/filtered/files/sub/Library/nested"
cmp "$docs/메모.txt" "$share/filtered/files/메모.txt"

# 홈을 원본으로 둔 예시에서 한 프로젝트의 빌드 결과만 제외합니다.
mkdir -p "$HOME/Projects/"{demo,other}/build
echo 제외 > "$HOME/Projects/demo/build/result.txt"
echo 유지 > "$HOME/Projects/other/build/result.txt"
echo 버전 > "$HOME/Projects/demo/uv.lock"
run 0 setup "$mock_remote" projects
run 0 preview
[[ $output == *Projects/demo/build/result.txt* ]]
sed -n 's|^#\(/Projects/demo/build/\)$|\1|p' "${script%/*}/mac-excludes.txt" >> "$state/excludes.txt"
run 0 preview
[[ $output != *Projects/demo/build/* && $output == *Projects/other/build/result.txt* && $output == *Projects/demo/uv.lock* ]]
run 0 sync
files="$share/projects/files"
[[ ! -e $files/Projects/demo/build ]]
cmp "$HOME/Projects/other/build/result.txt" "$files/Projects/other/build/result.txt"
cmp "$HOME/Projects/demo/uv.lock" "$files/Projects/demo/uv.lock"
