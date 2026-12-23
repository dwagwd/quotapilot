# Coderation

[English](README.md) · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · **한국어** · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation: 한도에 닿기 전에 Codex와 Claude Code의 남은 사용량을 확인하세요."></p>

> **0.11.0 이전 버전(QuotaPilot)을 사용 중이신가요?** 지금 업데이트해 주세요. 2026년 12월 23일에 이 저장소의 이름이 바뀌어 이전 버전에는 업데이트가 표시되지 않습니다. 앱에 업데이트가 보이지 않으면 [최신 버전을 다운로드](https://github.com/dwagwd/coderation/releases/latest)하세요. macOS에서는 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`를 실행하세요. 그런 다음 앱을 종료하고 다시 여세요. 소스에서 빌드했다면 새 소스를 받아 다시 빌드하세요.

[![Version](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**Codex와 Claude Code의 남은 사용량, 리셋 시각, 다음에 쓸 agent를 한눈에.** 무료 오픈 소스: macOS 메뉴 막대 카드, Windows 트레이 앱, 그리고 macOS·Linux·Windows에서 쓰는 `quotapilot` 명령. 계정 불필요, 텔레메트리 없음.

- **모든 한도를 한눈에.** Codex와 Claude Code의 5시간·주간 한도를 남은 비율과 리셋 카운트다운으로 보여 줍니다. Antigravity, Grok Build Teams, Gemini CLI, Grok Build TUI도 추가할 수 있습니다.
- **속도 예측과 알림.** 시간당 소모 속도, 리셋 시점의 예상 잔량, 다 쓰기 전 알림, 그리고 한도가 리셋되는 순간의 알림.
- **모델별 예산.** 공유 Codex 한도를 모델마다 얼마나 썼는지, 앞으로 몇 턴 정도 남았는지 보여 줍니다(0.10.0 신기능).
- **여유 있는 agent로 전환.** 라우터가 한도가 남은 agent를 알려 줍니다(`quotapilot route review`).
- **작은 동반자 Pilot.** 한도에 따라 기분이 바뀌는 종이비행기. 한도가 리셋되면 공유 카드도 만들어 줍니다.
- **기본은 프라이버시.** 사용량은 로컬에서만 읽고, 로그인 정보는 읽지도 보내지도 않습니다. 선택 사항인 익명 공유는 보내기 전에 내용을 먼저 보여 줍니다.

<img src="assets/screenshot-card.png" width="380" alt="Coderation">

## 빠른 시작

macOS와 Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows(PowerShell, 관리자 권한 불필요):

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

그다음 `quotapilot status`를 실행하세요. macOS에서는 `quotapilot open --link`로 메뉴 막대 앱을 시작하고, Windows에서는 설치 후 트레이 앱이 시작됩니다. 앱 화면은 한국어를 지원합니다.

전체 문서(Homebrew 설치, 기능 목록, 제거 방법)는 [영어 README](README.md)에 있습니다.

[웹사이트](https://aiquotawatch.pages.dev/ko/) · [개인정보](PRIVACY.md) · [MIT 라이선스](LICENSE)

비공식 커뮤니티 프로젝트이며 OpenAI, Anthropic, Google, xAI와 제휴하거나 승인받지 않았습니다.
