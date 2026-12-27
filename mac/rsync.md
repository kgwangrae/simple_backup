# NAS 백업이 느리거나 중간에 끊길 때

## 파일 몇 개만 고쳤는데도 오래 걸릴 때

[미리보기](README.md#3-변경-목록을-보고-동기화하기) 끝에서 **비교할 항목 수**와 **복사할 파일의 크기 합계**를 함께 보세요.

| 미리보기 결과 | 먼저 해 볼 일 |
| --- | --- |
| `Number of files`는 많은데 `Total transferred file size`는 작음 | 빌드 결과나 캐시처럼 다시 만들 수 있는 폴더부터 제외하세요. |
| 첫 백업의 `Total transferred file size`가 큼 | [압축 파일 하나로 옮긴 뒤](README.md#필요할-때만) 다음부터 변경분만 동기화하세요. |

VPN을 거치면 파일마다 크기와 수정 시각을 확인하는 데 시간이 걸립니다. `Library`는 앱 설정만 추려도 작은 파일이 많아 홈 백업에서 뺐습니다. 필요한 설정은 따로 보관하세요.

NAS를 폴더로 연결하면 rsync는 Mac 안에서만 데이터를 주고받습니다. `-z`를 붙여도 Mac과 NAS 사이의 통신은 압축되지 않습니다.

### 특정 프로젝트의 빌드 결과만 빼기

홈 폴더에서 `~/Projects/demo/build`만 빼려면 [개인 제외 목록](README.md#복사-범위-확인하기)에 아래 한 줄을 추가하세요.

```text
/Projects/demo/build/
```

원본이 `~/Projects`라면 `/demo/build/`로 줄이세요. `build/`만 쓰면 다른 프로젝트의 빌드 결과도 빠집니다. `*.lock`도 주의하세요. 패키지 버전을 기록한 `uv.lock`까지 빠집니다.

양쪽에 같은 파일은 변경 목록에 나오지 않으니 **새 파일로 확인하세요.** 예를 들어 두 프로젝트에 각각 `build/result.txt`를 만들고 `demo`에 `uv.lock`도 추가하면, `preview`에는 세 파일 중 두 개만 나옵니다.

```text
>f+++++++++ Projects/demo/uv.lock
>f+++++++++ Projects/other/build/result.txt
```

기본 동기화는 제외한 파일의 기존 사본을 남깁니다. `--delete-excluded`를 붙이면 **제외 목록 전체에 해당하는 사본을 지웁니다.**

## 큰 파일을 옮기다 끊겼을 때

네트워크 오류가 나면 최대 10회 재시도합니다. 그래도 실패하면 연결을 복구하고 [미리보기부터 다시 시작하세요](README.md#3-변경-목록을-보고-동기화하기).

다시 실행한 `sync`의 로그에서 두 값을 찾으세요. 아래는 Linux 임시 폴더에서 rsync 3.5.0으로 8.39 MB 파일 전송을 중단했다가 재개한 예입니다.

```text
Literal data: 6.29M bytes
Matched data: 2.10M bytes
```

`Literal data`는 새로 보낸 양이고 `Matched data`는 기존 사본이나 미완성 파일에서 재사용한 양입니다. NAS에서 읽고 쓰는 전체 통신량은 이 두 값으로 알 수 없습니다.

<details>
<summary>중단된 파일을 어떻게 이어서 옮기나요?</summary>

- `--partial-dir=.rsync-partial`로 미완성 파일을 기존 사본과 분리합니다. 로컬 경로끼리 복사할 때는 기본적으로 파일 전체를 다시 보내므로 `--no-whole-file`을 함께 써서 일치하는 부분을 재사용합니다. 비교를 위해 NAS를 다시 읽는 시간도 듭니다.
- `--append-verify`는 뒤에 내용이 계속 붙는 파일에 적합합니다. 10바이트 문서를 4바이트로 줄여 시험했더니 더 긴 기존 사본이 그대로 남았습니다. 이 스크립트는 짧아진 문서도 교체합니다.
- `--timeout=300`은 rsync가 데이터를 주고받지 못한 시간에 적용됩니다. macOS가 NFS 응답을 기다리면 5분이 지나도 재시도가 시작되지 않을 수 있습니다. 매번 원본과 공유 경로, 등록 때 만든 확인 파일을 다시 대조합니다.

</details>

## 삭제 목록이 예상과 다를 때

**같은 한글 이름이 전송과 삭제 목록에 함께 뜨면 동기화를 멈추세요.** 같은 글자도 저장 방식이 다를 수 있습니다. NFS의 `nfc`와 rsync의 `--iconv=utf-8-mac,utf-8`은 파일명에 적용되지만 [제외 규칙의 글자는 그대로입니다](https://download.samba.org/pub/rsync/rsync.1#opt--iconv). 제외할 파일은 양쪽 표기를 한 줄씩 넣고 두 목록에서 모두 빠졌는지 확인하세요.

**원본을 읽지 못했다면** 권한과 누락된 파일을 확인하세요. `--delete-after`로 전송이 끝난 뒤 삭제할 항목을 계산하고, 읽기 오류가 나도 삭제를 강행하는 `--ignore-errors`는 쓰지 않습니다. 이미 교체한 파일은 [동기화 전 NAS 스냅샷에서 복구하세요](README.md#백업에서-파일-꺼내기).

[rsync 옵션](backup-to-nfs.sh) · [NFS 연결 설정](nfs.sh) · [rsync 설명서](https://download.samba.org/pub/rsync/rsync.1) · [macOS mount_nfs 설명서](https://keith.github.io/xcode-man-pages/mount_nfs.8.html)
