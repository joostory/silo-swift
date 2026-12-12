# silo-swift

**Swift + AppKit**으로 만드는 macOS 네이티브 파일 탐색기 `silo`입니다.

- 공통 기능 명세: [SPEC.md](./SPEC.md)
- 비교 구현체: `../silo-gpui` (Rust + GPUI)

## 기술 스택 방향

- **언어/UI:** Swift, AppKit (`NSSplitViewController`, `NSOutlineView`, `NSTableView`)
- **OS 연동:** `FileManager`, `NSWorkspace`, `QLPreviewPanel`(Quick Look), `DispatchSource` / FSEvents
- **빌드:** Swift Package Manager (`Package.swift`) 또는 `.app` 번들 스크립트

## CLI 연결 예정

빌드 후 CLI 래퍼를 `~/.local/bin/silo-swift`에 두고, 기본 `silo` 명령으로 심볼릭 링크를 겁니다.

```bash
ln -sf ~/.local/bin/silo-swift ~/.local/bin/silo
silo .
```
