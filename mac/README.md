# Mac 홈 폴더를 NAS에 백업하기

홈 폴더나 선택한 폴더의 내용을 NAS에 복사합니다. 한 번 등록하면 다음부터는 자동으로 연결하고, 이번에 연결한 공유만 작업이 끝날 때 해제합니다.

**Mac에서 지운 파일은 다음 동기화 때 NAS의 `files` 폴더에서도 지웁니다.** 이 폴더에만 따로 넣은 파일도 삭제 대상입니다. 실수로 지웠다면 동기화 전에 [NAS에서 먼저 꺼내세요](#백업에서-파일-꺼내기).

## 1. 준비하기

- NAS에서 이 Mac에 **NFSv4 읽기·쓰기**를 허용하고 공유 경로를 확인하세요. Finder에서 쓰는 `smb://` 주소와 다릅니다. 공유 폴더 아래에 백업용 폴더를 미리 만들 필요는 없습니다.
- GitHub 상단의 저장소 이름을 누르고 파일 목록 위의 **Code → Download ZIP**을 눌러 압축을 푸세요. ⌘Space로 터미널을 찾아 열고 `cd`와 공백 하나를 입력한 뒤, Finder에서 압축을 푼 폴더 안의 **mac** 폴더를 끌어 놓고 Return을 누르세요. 새 터미널을 열 때도 이렇게 이동합니다.
- [Homebrew](https://brew.sh/ko/)로 최신 [rsync](https://formulae.brew.sh/formula/rsync)를 설치하세요. Homebrew를 처음 설치했다면 설치 마지막에 나오는 **Next steps**를 따라 한 뒤 `brew --version`으로 확인하세요. Mac 기본 rsync에는 필요한 옵션이 빠져 있습니다.

```bash
brew install rsync
```

<details>
<summary>선택 사항 · NAS에 연결할 때 관리자 암호 대신 Touch ID 쓰기</summary>

macOS 14 이상에서 시스템 설정 → Touch ID 및 암호로 들어가 지문을 등록하세요. 이 설정은 이 Mac에서 실행하는 다른 `sudo` 명령에도 적용됩니다.

1. 터미널에서 `sudo cp -n /etc/pam.d/sudo_local.template /etc/pam.d/sudo_local`을 실행하세요. 기존 파일은 덮어쓰지 않습니다.
2. `sudo nano /etc/pam.d/sudo_local`로 열고 `#auth`로 시작해 `pam_tid.so`로 끝나는 줄에서 맨 앞의 `#`만 지우세요. 해당 줄이 없으면 다른 줄을 바꾸지 말고 종료하세요.
3. Ctrl+O, Return, Ctrl+X 순으로 저장하고 닫은 뒤 `sudo -k && sudo -v`로 지문 인증을 확인하세요. 되돌리려면 같은 줄 앞에 `#`을 다시 붙이세요.

</details>

## 2. 백업할 곳 등록하기

아래에서 `nas.example:/backup`은 NAS가 알려 준 **서버 주소와 NFS 공유 경로**로, `my-mac`은 **새 폴더 이름**으로 바꾸세요. 작은따옴표는 남겨 두세요.

기본 원본은 홈 폴더입니다. **문서 폴더만 백업**하려면 아래 명령 끝에 공백과 `"$HOME/Documents"`를 덧붙이세요.

```bash
bash backup-to-nfs.sh setup 'nas.example:/backup' 'my-mac'
```

- 공유 폴더에 `my-mac/files`를 만들고 원본 경로를 기억합니다. 아직 파일은 복사하지 않습니다. 처음 등록할 때는 비어 있어도 기존 폴더 이름을 쓸 수 없습니다.
- 연결할 때 Mac 관리자 암호를 물으면 입력하고 Return을 누르세요. 입력한 글자는 보이지 않습니다. 스크립트 앞에 `sudo`를 붙이지 마세요.
- 원본을 바꾸려면 새 백업 폴더 이름으로 다시 등록하세요. 기존 백업 폴더는 그대로 두고 다음부터는 새 폴더에만 백업합니다. 개인 제외 목록은 그대로 씁니다.

### 복사 범위 확인하기

- 홈 전체를 등록하면 맨 위의 `Library`와 `Applications`는 빠집니다. 다른 원본에서는 두 폴더도 복사합니다. 빼려면 개인 제외 목록에서 `#/Library/`와 `#/Applications/` 앞의 `#`을 지우세요.
- 심볼릭 링크와 원본 안에 따로 연결한 볼륨은 건너뜁니다. 앱 설정·권한·확장 속성까지 복원하려면 시스템 백업도 준비하세요.
- **숨김 파일과 개인 키도 복사될 수 있습니다.** NAS 접근 권한을 확인하고 클라우드에만 있는 자료는 먼저 내려받으세요.

휴지통과 개발 도구 캐시 등은 [기본 제외 목록](mac-excludes.txt)에 들어 있습니다. 처음 등록할 때 만든 개인 사본을 열어 더 뺄 항목을 한 줄씩 추가하세요.

```bash
open -e "$HOME/.simple-backup/excludes.txt"
```

홈 전체가 원본이라면 `/.ssh/`로 개인 키 폴더를 뺄 수 있습니다. [특정 프로젝트의 빌드 결과만 제외](rsync.md#특정-프로젝트의-빌드-결과만-빼기)할 수도 있습니다. 나중에 제외한 파일의 기존 사본은 NAS에 남습니다.

## 3. 변경 목록을 보고 동기화하기

```bash
bash backup-to-nfs.sh preview
```

홈 전체를 등록했다면 `~/Documents/메모.txt`는 `my-mac/files/Documents/메모.txt`에, 문서 폴더만 등록했다면 `my-mac/files/메모.txt`에 복사됩니다.

- `>f`로 시작하는 줄은 전송할 파일입니다. NAS 쪽이 더 최신이어도 원본으로 덮어씁니다. 크기와 수정 시각이 같으면 내용을 대조하지 않고 건너뜁니다.
- `*deleting`은 NAS의 `files`에서 지울 항목입니다. 목록이 길면 화면에 표시된 로그에서 검색하세요. 파일이 같은 이름의 폴더로 바뀌는 경우도 확인하세요.
- 같은 한글 이름이 전송과 삭제 목록에 함께 뜨거나 제외한 파일이 보이면 [파일명과 제외 규칙을 확인하세요](rsync.md#삭제-목록이-예상과-다를-때).

**삭제하거나 덮어쓴 파일의 이전 버전은 남지 않습니다.** 필요하다면 NAS 스냅샷에 동기화 전 상태가 저장됐는지 확인하세요.

대상 경로와 변경 목록이 맞을 때만 아래 명령을 실행하세요. 실행할 때 다시 비교하므로 원본이나 제외 목록을 바꿨다면 미리보기부터 다시 하세요.

```bash
bash backup-to-nfs.sh sync
```

`동기화를 마쳤습니다.`가 나오면 다시 `preview`를 실행하세요. 바뀌지 않은 파일이 계속 전송되면 NAS의 파일명과 수정 시각을 확인하세요. 첫 백업이라면 파일 하나를 꺼내 보세요.

다음부터는 `mac` 폴더에서 `preview`로 확인한 뒤 `sync`를 실행하면 됩니다.

## 백업에서 파일 꺼내기

**이미 삭제나 덮어쓰기를 동기화했다면** NAS에서 변경 전 스냅샷을 열고 필요한 파일을 꺼내세요. 해당 파일이 남아 있는 스냅샷이 없으면 이 스크립트로 이전 버전을 복구할 수 없습니다.

**현재 사본을 꺼내려면** 아래 명령으로 NAS를 여세요. Mac에서 방금 지운 파일도 아직 동기화하지 않았다면 여기서 찾을 수 있습니다.

```bash
bash backup-to-nfs.sh mount && open "$HOME/.simple-backup/nfs"
```

홈 전체를 백업했다면 Finder에서 `my-mac/files/Documents/메모.txt`를 찾아 **Mac의 다른 위치에 복사해 열어 보세요.** Mac을 재설치해 등록 정보가 없다면 NAS의 파일 관리자에서 같은 경로를 찾아 복사하세요.

사용 중인 파일과 창을 닫고 연결을 해제하세요. 직접 연결해 둔 공유는 동기화가 끝나도 유지됩니다.

```bash
bash backup-to-nfs.sh umount
```

## 필요할 때만

[백업이 느리거나 중간에 끊길 때 rsync 로그 읽는 법](rsync.md)

<details>
<summary>첫 전송이 느려서 압축 파일 하나로 옮기려면</summary>

등록 후 아래 명령을 실행하면 같은 제외 목록으로 Mac에 `.tgz` 파일을 만듭니다. 로컬에 대상 자료의 사본과 압축본을 함께 둘 여유 공간이 필요합니다.

```bash
bash backup-to-nfs.sh archive
```

화면에 나온 압축본을 NAS의 `files` **밖에** 옮기고, NAS에서 압축을 풀 위치로 비어 있는 `my-mac/files`를 지정하세요. 압축 파일 이름으로 하위 폴더가 한 겹 더 생기지 않게 하세요. `preview`에서 한글 파일명과 경로가 맞는지 확인한 뒤 `sync`로 이후 변경분을 반영하세요. 압축본에도 개인 자료가 들어 있습니다.

</details>

<details>
<summary>나중에 제외한 파일도 files에서 빼려면</summary>

`sync`에 `--delete-excluded`를 붙이면 **모든 제외 규칙에 해당하는 기존 사본을 지웁니다.** 먼저 아래 명령으로 삭제 목록을 확인하세요. 기존 NAS 스냅샷에는 사본이 남을 수 있습니다.

```bash
bash backup-to-nfs.sh preview --delete-excluded
```

삭제 목록을 검토한 뒤 아래 명령을 실행하세요. 확인 질문에 `Y`를 입력하면 반영하고 Enter만 누르면 취소합니다.

```bash
bash backup-to-nfs.sh sync --delete-excluded
```

</details>

<details>
<summary>연결이나 전송이 끊겼을 때</summary>

- **연결 실패** — 네트워크나 VPN, 공유 경로, 이 Mac의 NFS 권한을 확인하세요. 연결은 되는데 쓰기만 막히면 NAS의 사용자 매핑과 공유 폴더 권한도 확인하세요.
- **일부 파일 누락** — rsync 코드 23은 일부 전송 실패, 24는 작업 중 원본 파일이 사라졌다는 뜻입니다. 해당 앱을 닫고 Mac의 시스템 설정 → 개인정보 보호 및 보안 → 파일 및 폴더에서 터미널 권한을 확인하세요.
- **전송 중단** — 연결을 복구하고 `preview`부터 다시 실행하세요. 이미 반영한 변경은 그대로 남습니다. [재시도와 미완성 파일 처리](rsync.md#큰-파일을-옮기다-끊겼을-때)
- **강제 종료 뒤 실행 불가** — 백업이 더 이상 실행 중이지 않은데도 작업 중이라고 나오면 `rmdir "$HOME/.simple-backup/running"`으로 남은 빈 폴더를 지우세요.
- **자동 해제 실패** — 사용 중인 창을 닫고 `bash backup-to-nfs.sh umount`를 실행하세요. 긴 작업 뒤에는 관리자 암호를 다시 입력해야 할 수 있습니다.
- **로그** — Finder에서 ⇧⌘G를 누르고 `~/.simple-backup/logs`를 입력하세요. 로그와 설정에는 실제 주소와 경로가 들어 있으니 그대로 공유하지 마세요.

</details>

<details>
<summary>NAS 파일의 소유자나 그룹이 nobody로 보일 때</summary>

먼저 NAS가 이 Mac의 접속을 어떤 계정으로 처리하는지 확인하세요. 여러 사용자를 한 계정으로 처리한다면 Mac과 이름이 다를 수 있습니다. 쓰기 권한은 NAS에서 설정합니다.

Mac이 `user@도메인` 형태의 이름을 해석하지 못할 때만 NFSv4 도메인을 설정하세요. **이 Mac의 다른 NFSv4 공유에도 영향을 줍니다.**

1. NAS에서 NFSv4 도메인을 확인하세요. 접속 주소와 다를 수 있습니다. Mac에서 `man 5 nfs.conf`를 열어 `nfs.client.default_nfs4domain` 항목을 찾고 `q`로 닫으세요. 도메인이나 설정 항목을 확인할 수 없다면 변경하지 마세요.
2. `sudo nano /etc/nfs.conf`로 열어 기존 값을 기록하세요. [예제](nfs.conf.example)의 `id.example`을 확인한 도메인으로 바꿔 해당 줄만 수정하거나 추가하세요. Ctrl+O, Return, Ctrl+X 순으로 저장하고 닫습니다.
3. 사용 중인 파일을 닫고 공유를 다시 연결해 같은 파일의 소유자와 그룹을 확인하세요. 되돌리려면 원래 값을 복원하세요. 추가한 줄을 지워도 [다음 재시동까지 값이 남을 수 있습니다](https://keith.github.io/xcode-man-pages/nfs.conf.5.html).

</details>

<details>
<summary>NAS 읽기·쓰기 속도를 측정하려면</summary>

```bash
brew install fio
bash backup-to-nfs.sh benchmark
```

등록한 전용 폴더 안에서 임시 파일로 순차·임의 읽기와 쓰기를 측정한 뒤 지웁니다. 캐시의 영향이 있어 실제 백업 속도와 다를 수 있습니다.

</details>
