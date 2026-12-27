#!/bin/bash
# 등록한 공유에서만 실행합니다. 같은 이름의 기존 파일이나 미러 내용은 건드리지 않습니다.
set -euo pipefail
command -v fio >/dev/null || { echo '속도 측정에는 fio가 필요합니다. brew install fio' >&2; exit 1; }
scratch=$(mktemp -d ./.fio.XXXXXXXX)
trap 'rm -f "$scratch/test"; rmdir "$scratch"' EXIT
fio_args=(--filename="$scratch/test" --size=16M --ioengine=posixaio --numjobs=1 --group_reporting)
fio "${fio_args[@]}" --name=seqwrite --rw=write --bs=1M --iodepth=1 --end_fsync=1
fio "${fio_args[@]}" --name=seqread --rw=read --bs=1M --iodepth=1
for mode in randread randwrite; do
    fio "${fio_args[@]}" --name="$mode" --rw="$mode" --bs=4k --iodepth=16 --time_based --runtime=6
done
