#requires -Version 5.1
# 두 경로만 주면 복사할 목록을 보여 줍니다. 실제로 복사하려면 끝에 -Copy를 붙이세요.
# .\backup.ps1 'D:\내 사진' 'E:\사진 백업'

[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)] [string] $Source,
    [Parameter(Mandatory, Position = 1)] [string] $Destination,
    [switch] $Copy,
    [switch] $AllowOverwrite
)

$ErrorActionPreference = 'Stop'
# Robocopy는 정상적으로 파일을 복사한 경우에도 1을 반환합니다. 아래에서 직접 판정합니다.
$PSNativeCommandUseErrorActionPreference = $false

if ($env:OS -ne 'Windows_NT') {
    throw 'Windows에서 PowerShell을 열고 실행하세요.'
}

function Get-BackupFolder([string] $Path, [switch] $AllowNew) {
    # -LiteralPath는 [여행] 같은 폴더 이름을 검색 패턴으로 해석하지 않습니다.
    $folder = $null
    $leaf = $null
    try {
        $folder = Get-Item -LiteralPath $Path -Force
    } catch [System.Management.Automation.ItemNotFoundException] {
        if (-not $AllowNew) { throw "원본 폴더를 열 수 없습니다. 경로를 확인하세요. ($Path)" }
        # 새 백업 폴더는 마지막 한 단계만 허용합니다. 상대 경로는 현재 PowerShell 위치에서 풉니다.
        $provider = $drive = $null
        $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref] $provider, [ref] $drive)
        if ($provider.Name -ne 'FileSystem') { throw "백업할 드라이브의 폴더를 지정하세요. ($Path)" }
        $target = [IO.DirectoryInfo]::new($fullPath)
        $folder = $target.Parent
        $leaf = $target.Name
        if (!$leaf -or $leaf.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $leaf -match '[. ]$') {
            throw "백업 폴더 이름을 확인하세요. ($Path)"
        }
    }
    if ($folder -isnot [IO.DirectoryInfo] -or -not $folder.Exists) {
        throw "폴더를 열 수 없습니다. 드라이브 연결과 원본 및 백업 상위 폴더를 확인하세요. ($Path)"
    }

    # /XJ는 복사 중 만나는 정션을 제외합니다. 시작 경로 자체가 링크를 거치는 경우도 확인합니다.
    for ($dir = $folder; $null -ne $dir; $dir = $dir.Parent) {
        if ($dir.LinkType -in 'Junction', 'SymbolicLink') {
            throw "링크를 거치지 않는 실제 폴더 경로를 지정하세요. ($($dir.FullName))"
        }
    }

    if ($leaf) { return [IO.Path]::Combine($folder.FullName, $leaf) }
    # 끝의 \가 공백 경로를 감싼 따옴표와 겹치지 않게 합니다. D:\는 그대로 둡니다.
    if ($null -eq $folder.Parent) { return $folder.FullName }
    return $folder.FullName.TrimEnd('\')
}

$src = Get-BackupFolder $Source
$dst = Get-BackupFolder $Destination -AllowNew

# '사진'과 '사진 모음'은 허용하되, 원본 안에 백업을 만들거나 그 반대로 복사하지 않습니다.
$from = $src.TrimEnd('\') + '\'
$to = $dst.TrimEnd('\') + '\'
if ($from.StartsWith($to, [StringComparison]::OrdinalIgnoreCase) -or
    $to.StartsWith($from, [StringComparison]::OrdinalIgnoreCase)) {
    throw '원본과 백업 폴더가 같거나 한쪽이 다른 쪽 안에 있습니다. 서로 분리된 폴더를 지정하세요.'
}

# 일반 권한에서도 중단한 복사를 이어 갈 수 있습니다. 관리자 권한이면 접근 거부 시 백업 모드도 시도합니다.
$user = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
$mode = if ($user.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { '/ZB' } else { '/Z' }

$logDir = Join-Path $env:LOCALAPPDATA 'SimpleBackup\Logs'
$options = @(
    # 빈 폴더까지 복사하고 백업에만 남은 파일은 지우지 않습니다. 파일과 폴더의 속성·시각을 유지합니다.
    '/E', $mode, '/COPY:DAT', '/DCOPY:DAT'
    # 여러 파일을 동시에 복사하고, 한 파일의 오류로 오래 기다리지 않도록 재시도는 한 번만 합니다.
    '/MT:16', '/R:1', '/W:1'
    # 장치마다 시각 정밀도가 달라 2초 정도의 차이는 허용합니다. 그사이 고친 파일은 크기가 달라도 건너뛸 수 있습니다.
    '/FFT', '/XO', '/XC'
    # 정션·시스템 폴더·휴지통·로그 폴더를 뺍니다. 작은따옴표로 감싸야 $가 그대로 전달됩니다.
    '/XJ', '/XD', 'System Volume Information', '$RECYCLE.BIN', $logDir
    # 어떤 파일인지 찾기 쉽도록 수정 시각과 전체 경로를 표시하고, 진행률은 생략합니다.
    '/TS', '/FP', '/NP'
)

Write-Host "원본    $src"
Write-Host "백업    $dst"
# Robocopy는 /L로 미리 볼 때는 폴더를 만들지 않고 실제 복사할 때 만듭니다.
if (-not [IO.Directory]::Exists($dst)) {
    Write-Host '새 백업 폴더입니다. 실제 복사를 시작하면 자동으로 만듭니다.'
} elseif ($Copy -and -not $AllowOverwrite) {
    # Robocopy는 덮어쓴 파일의 이전 버전을 남기지 않습니다. 복사 로그를 만들기 전에 확인합니다.
    $answer = Read-Host '위 백업 폴더의 기존 파일을 더 최신인 원본으로 덮어쓸 수 있습니다. 계속하려면 Y를 입력하세요'
    if ($answer -ne 'Y') {
        Write-Host '복사를 취소했습니다.'
        exit 2
    }
}
if ($Copy) {
    # 실제 백업은 건너뛴 파일(/V)까지 기록하고 실행별로 로그를 보관합니다.
    [void] [System.IO.Directory]::CreateDirectory($logDir)
    $logFile = Join-Path $logDir "backup-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').log"
    $options += '/V'
    Write-Host "복사 중입니다. 로그 위치  $logFile"
} else {
    # /L은 목록만 만듭니다. 미리보기 결과는 화면에 표시한 뒤 지웁니다.
    $options += '/L'
    Write-Host '미리보기 목록을 만드는 중입니다. 실제 복사할 때는 원본이 더 최신이면 덮어쓰고, 백업에만 있는 파일은 남깁니다.'
    $logFile = [IO.Path]::GetTempFileName()
}

# Robocopy가 콘솔에 바로 쓰면 영문 Windows에서 한글이 ?로 바뀔 수 있습니다.
# 미리보기도 유니코드 로그로 받아 PowerShell에서 한 줄씩 출력합니다.
try {
    $notice = & "$env:SystemRoot\System32\robocopy.exe" $src $dst @options "/UNILOG:$logFile"
    $code = $LASTEXITCODE
    if (-not $Copy) { Get-Content -LiteralPath $logFile -Encoding Unicode }
} finally {
    if (-not $Copy) { [IO.File]::Delete($logFile) }
}
if ($code -lt 0 -or $code -ge 8) {
    $notice
    if ($Copy) { throw "백업을 마치지 못했습니다. 오류를 확인한 뒤 다시 실행하세요. (코드 $code) $logFile" }
    throw "미리보기를 마치지 못했습니다. 위의 오류를 확인하세요. (코드 $code)"
}
if ($code -band 4) {
    Write-Warning "원본과 백업에 서로 맞지 않는 항목이 있습니다. 같은 경로에 파일과 폴더가 겹치는지 확인하세요. (코드 $code)"
} elseif (-not $Copy) {
    Write-Host '복사하지 않았습니다. 드라이브 이름과 목록을 확인한 뒤 같은 명령 끝에 -Copy를 붙이세요.'
} elseif ($code -band 1) {
    Write-Host "파일을 복사했습니다. (코드 $code) $logFile"
} else {
    Write-Host "이번에 복사한 파일은 없습니다. (코드 $code) $logFile"
}
exit 0
