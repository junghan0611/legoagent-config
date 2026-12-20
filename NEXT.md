# NEXT — legoagent-config

닫힌 작업은 [CHANGELOG](CHANGELOG.md), 설치 절차는 [README](README.md)에 있다.

# RAIL — 현재 좌표

- [ ] **K8 조작 실물 확인** ← CURRENT: 1.1.5+7 설치·가로 실행 확인, 좌우 회전과 눌림 색상 실물 확인 대기

현재 좌표: 1.1.3+5에서 앞뒤 정상·좌 입력 이상이 실물에서 보고되어 앱의 좌우 제자리 회전 매핑만 정정했다.

# NOW

- Current: K8(Android 15, 1920×1200)에 1.1.5+7(17:24:03 KST) USB 설치·가로 실행 확인. `flutter/build/app/outputs/flutter-apk/app-debug.apk`, Flutter 분석·19건·서명 확인.
- Next: 바퀴를 띄우고 ←/→ 제자리 회전, 누르는 동안 색상 변경, 손 뗌 정지와 원래 색 복귀를 짧게 확인한다. ↑/↓와 A 모터 방향은 기존 그대로다. 허브 프로그램은 수정·재업로드하지 않았다.
- Guardrails: 앱 업로드·자동 폴링·연결만으로 구동 금지. BLE 끊김이나 강제 종료 때 앱 정지가 전달된다고 가정하지 않는다. C/E는 센서다.
- Build note: 현재 26.11 구성에서 빌드는 통과했다. 외부 Kotlin 플러그인의 향후 호환성 경고는 다음 Flutter 업그레이드 때 확인한다.

# LEDGER — 보류된 방향

BLE SPIKE는 몸, ESP32/M5GO는 감각·표정·눈으로 분리한다. 카메라·음성·센서 기반 귀가와 자율주행은 구현하지 않았다. 새 기능 전 [INVARIANTS.md](INVARIANTS.md)를 읽고 앱의 이전 변경 이력을 보존한다.
