# ideas

macOS 데스크톱 앱. 공모전·해커톤·창업경진대회 공고문을 업로드하면 사용자의 맥북에 설치된 AI CLI들(Claude Code, Codex 등)을 병렬로 실행해 다양한 아이디어를 생성하고, 결과를 카드·키워드·마인드맵·위키로 정리해준다. API 키를 받지 않는 **로컬 CLI 오케스트레이터**다.

## 기능

- 공고문 업로드 (PDF / TXT / MD / RTF)
- 공고문 자동 필드 추출 (대회명·주최·주제·심사 기준·일정·제한 조건)
- AI CLI 자동 감지(`claude`, `codex`, `gemini`) + 커스텀 CLI 등록
- 역할 템플릿 10종 (심사위원·기술 창업가·대학생 실행·사회문제 해결·디자인씽킹·데이터/AI·저비용 MVP·파격·운영자·반대자)
- 병렬 실행, 타임아웃, 취소, 진행 상태 모니터
- 강건한 JSON 결과 파싱: strict → code fence → first `{…}` → CLI envelope unwrap → heuristic fallback
- 아이디어 카드 / 점수 / 즐겨찾기 / 검색 / 조합
- 키워드 추출 + 방사형 마인드맵
- **Karpathy LLM Wiki 패턴**: 프로젝트마다 `raw/` + `wiki/` 폴더가 디스크에 생기고, CLI가 직접 마크다운 위키를 생성·갱신
- 최종 기획 초안 생성, Markdown / CSV 내보내기

## 디렉터리 구조

런타임 데이터는 `~/Library/Application Support/ideas/` 아래에 저장된다.

```
~/Library/Application Support/ideas/
├── settings.json
├── cli_tools.json
└── projects/
    └── <uuid>/
        ├── project.json
        ├── announcement_*.pdf            ← 원본 업로드본 (legacy 경로)
        ├── raw/                           ← 위키용 원본 자료
        │   ├── announcement.md
        │   ├── announcement_*.pdf
        │   ├── references/
        │   └── notes/
        └── wiki/                          ← CLI가 채우는 마크다운 위키
            ├── index.md
            ├── ideas/
            ├── keywords/
            ├── criteria/
            ├── comparisons/
            ├── strategy/
            └── notes/
```

위키 실행 시 CLI는 프로젝트 디렉터리를 `cwd`로 받기 때문에, Claude Code와 Codex의 파일 편집 도구가 위키 폴더를 직접 갱신한다.

## 요구사항

- macOS 14 (Sonoma) 이상
- Swift 5.9+ / Xcode 15+
- 최소 한 개 이상의 AI CLI가 PATH에 있어야 함:
  - [Claude Code](https://claude.com/product/claude-code)
  - [OpenAI Codex CLI](https://developers.openai.com/codex/cli)
  - 또는 사용자가 등록한 커스텀 CLI

## 빌드 & 실행

```bash
swift build -c release
./.build/release/ideas
```

또는 Xcode로 열어서 실행:

```bash
open Package.swift
```

## CLI 등록

앱 첫 실행 시 `claude`, `codex`, `gemini`가 PATH에 있으면 자동 등록된다. 메뉴 `ideas > Settings…` 또는 `⇧⌘,`로 설정 창을 열어 다음을 확인:

- 실행 경로 (예: `/opt/homebrew/bin/claude`)
- 인자 (Claude Code 기본: `-p --output-format json`, Codex 기본: `exec --json --sandbox read-only -`)
- 입력 방식 (`stdin` 또는 `argument`)

커스텀 CLI는 인자에 `{PROMPT}` placeholder를 넣으면 그 자리에 프롬프트가 치환된다. `{PROMPT}`를 쓰지 않고 `inputMode = stdin`을 고르면 stdin으로 전달된다.

## 사용 흐름

1. `⌘N`으로 새 프로젝트 생성
2. **공고문** 탭에서 PDF/TXT/MD 업로드 → 필드가 자동 추출됨
3. **실행** 탭에서 CLI × 역할 조합을 정하고 ▶︎ 실행
4. **아이디어** 탭에서 결과 카드 검토, 즐겨찾기, 점수 조정, 두 개 이상 선택 후 "선택 조합"
5. **마인드맵** 탭에서 키워드/아이디어 구조 확인
6. **위키** 탭에서 `위키 부트스트랩` → `아이디어 페이지 확장` → `심사 기준 매핑` → `최종 전략 문서` 순서로 위키 성장
7. **최종 초안**에서 즐겨찾기 아이디어로 기획안 초안 생성
8. **내보내기**에서 Markdown 또는 CSV로 저장

## 아키텍처

```
App
├── Models
│   ├── Project, Announcement, Idea, IdeaScore
│   ├── CLITool, Role, Run, RunPlanItem
│   └── Wiki (WikiSection, WikiPage, WikiSnapshot, WikiTaskKind, WikiTaskRequest, WikiRun)
├── Services
│   ├── ProjectStore           — JSON-on-disk
│   ├── CLIRegistry            — detect/load/save CLIs
│   ├── DocumentParser         — PDF/TXT/MD/RTF
│   ├── AnnouncementExtractor  — heuristic field extraction
│   ├── PromptBuilder          — idea / combine / final-draft prompts
│   ├── ResultParser           — multi-stage JSON fallback
│   ├── KeywordExtractor       — NaturalLanguage-backed
│   ├── MindmapBuilder         — radial layout source
│   ├── ExportService          — Markdown / CSV
│   ├── CLIExecutor            — Process + Pipe + timeout + cancellation
│   ├── CLIOrchestrator        — parallel TaskGroup runner
│   ├── WikiManager            — raw/ + wiki/ layout, snapshot, change detection
│   ├── WikiPromptBuilder      — Karpathy-style wiki update prompts
│   └── WikiOrchestrator       — runs file-writing CLI tasks
├── Views (SwiftUI)
│   ├── RootView, HomeView
│   ├── ProjectDashboardView + sidebar tabs
│   ├── AnnouncementView, RunPlanView, IdeasView, MindmapView
│   ├── WikiView, FinalDraftView, ExportView
│   └── CLISettingsSheet / SettingsView
└── ViewModels
    └── ProjectDashboardModel  — owns Project, plan, orchestrators, wiki snapshot
```

### 하니스(harness) 엔지니어링 원칙 적용

- 모든 CLI 실행은 분리된 `Process` + `Pipe` 쌍으로 격리.
- stdout/stderr는 별도 `Task.detached`로 동시에 drain (파이프 백프레셔 데드락 방지).
- 하드 타임아웃 + 우아한 SIGTERM → SIGKILL 폴백.
- `withTaskCancellationHandler`로 취소 시 자식 프로세스 즉시 terminate.
- 파싱은 5단계 폴백(strict → fence → first object → envelope unwrap → heuristic)으로 모델 변동성 흡수.
- 어댑터 패턴(`ClaudeAdapter`, `CodexAdapter`, `GeminiAdapter`, `CustomCLIAdapter`)으로 CLI별 인자/입출력 차이 흡수.
- 위키 작업은 작업 디렉터리를 프로젝트 폴더로 지정해 CLI의 파일 도구가 위키만 변경하게 제한.

## 테스트

테스트 소스는 `Tests/ideasTests/`에 있다.

- `ResultParserTests` — JSON / code-fence / envelope / fallback 4가지 시나리오
- `AnnouncementExtractorTests` — 한국어 공고문 필드 추출
- `WikiManagerTests` — 위키 레이아웃 생성 및 인덱싱

`swift test`는 SwiftPM이 `executableTarget`의 XCTest 자동 디스커버리를 못 하는 알려진 이슈로 "no tests found"를 출력한다. 테스트를 실행하려면 Xcode에서 `Package.swift`를 열고 `⌘U`를 누르거나, 별도 라이브러리 타깃으로 분리하면 된다. 빌드 자체는 `swift build --target ideasTests`로 검증된다.

## 보안 메모

- 앱은 API 키를 직접 저장하지 않는다. 각 CLI는 사용자가 자체적으로 로그인/결제 관리.
- 위키 CLI 실행은 프로젝트 0
!폴더로 `cwd`가 고정되므로, 일반 사용 시 CLI의 파일 도구가 시스템 다른 곳을 건드리지 않는다.
- Codex는 기본값으로 `--sandbox read-only`로 등록되지만, 위키 모드에서 파일을 쓰려면 사용자가 의도적으로 sandbox 설정을 변경해야 한다 (설정 창에서 인자 수정).
