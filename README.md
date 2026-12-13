# silo-swift

**Swift + AppKit**으로 만드는 macOS 네이티브 파일 탐색기 `silo`입니다.

- 공통 기능 명세: [SPEC.md](./SPEC.md)

![](./silo-swift.png)

## 기술 스택

- **언어/UI:** Swift 6, AppKit (`NSSplitViewController`, `NSOutlineView`, `NSTableView`, `NSPathControl`)
- **OS 연동:** `FileManager`, `NSWorkspace`, `NSPasteboard`, CoreServices `FSEvents`
- **빌드:** Swift Package Manager (`Package.swift`) + `.app` 번들 스크립트 (`scripts/build-app.sh`)

## 실행 및 테스트

```bash
# 단위 테스트 실행
swift test

# 디버그 빌드 및 실행 (현재 디렉토리 열기)
swift run silo-swift .

# 특정 경로 열기
swift run silo-swift ~/Downloads
```

## .app 번들 빌드 및 CLI 설치

```bash
# dist/Silo.app 생성
./scripts/build-app.sh

# ~/Applications/Silo.app 및 ~/.local/bin/silo-swift 설치
./scripts/install.sh

# 기본 silo 명령으로 연결
ln -sf ~/.local/bin/silo-swift ~/.local/bin/silo
silo .
```

## 주요 단축키

| 단축키 | 동작 |
| --- | --- |
| `Tab` | 좌측 폴더 트리 ↔ 우측 파일 리스트 포커스 전환 |
| `↑` / `↓` | 항목 이동 |
| `←` / `→` | 트리에서 폴더 접기/펼치기 |
| `Enter` / `Cmd + O` / 더블클릭 | 폴더 진입 또는 기본 앱으로 열기 |
| `Space` | Quick Look 미리보기 |
| `Cmd + I` | 파일/폴더 정보 보기 (Get Info) |
| `F2` | 이름 변경 (인라인 편집) |
| `Cmd + N` | 새 창 열기 (현재 폴더 기준) |
| `Cmd + W` | 현재 창 닫기 |
| `Cmd + Shift + N` | 새 폴더 만들기 |
| `Cmd + C` / `Cmd + X` / `Cmd + V` | 복사 / 잘라내기 / 붙여넣기 |
| `Cmd + Option + C` | 선택한 항목 전체 경로 복사 |
| `Cmd + Backspace` | 휴지통으로 이동 |
| `Cmd + Shift + .` | 숨김 파일 표시 토글 |
| `Cmd + ↑` | 상위 폴더로 이동 |
| `Cmd + [` / `Cmd + ]` | 방문 기록 뒤로 / 앞으로 |
| `Cmd + L` | 경로 직접 입력 |
| `Cmd + D` | 현재 폴더 즐겨찾기 추가 / 제거 |
| `Cmd + F` | 현재 폴더 내 빠른 필터 |
| `Cmd + R` | 새로고침 |

## 제거 방법 (Uninstall)

```bash
# 1. 앱 번들 및 CLI 삭제
rm -rf ~/Applications/Silo.app
rm -f ~/.local/bin/silo-swift
rm -f ~/.local/bin/silo   # 다른 구현체로 연결해 둔 경우 생략

# 2. 저장된 앱 설정(창 크기·즐겨찾기 등) 삭제
defaults delete net.joostory.silo-swift 2>/dev/null || true
```

> `defaults`는 macOS의 `UserDefaults`(`~/Library/Preferences/net.joostory.silo-swift.plist`)와 메모리 캐시(`cfprefsd`)를 함께 관리하는 명령어입니다. 현재 저장된 설정은 `defaults read net.joostory.silo-swift`로 확인할 수 있습니다.
