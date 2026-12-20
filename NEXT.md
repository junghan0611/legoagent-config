# NEXT — legoagent-config

닫힌 작업은 [CHANGELOG](CHANGELOG.md), 설치 절차는 [README](README.md)에 있다.

# RAIL — 현재 좌표

- [ ] **K8 새 리모컨 실물 확인** ← CURRENT: 1.1.3+5 설치·가로 실행 확인, 실제 허브 조작은 미확인

현재 좌표: 26.11 빌드와 K8 설치를 끝냈다. 실제 놀이는 허브를 연결해 확인한다.

# NOW

- Current: K8(Android 15, 1920×1200)에 1.1.3+5(15:56:29 KST) USB 설치. `SCREEN_ORIENTATION_LANDSCAPE` 확인.
- Next: 바퀴를 띄우고 Scan → Hub 선택 → 자동으로 조작 화면이 열리는지 확인한다. 손 뗌·전체 STOP, 이미 실행 중일 때 수동 Hub OK 복구, 윗 옥타브를 확인한다. 허브 프로그램을 다시 올릴 필요는 없다.
- Guardrails: 앱 업로드·자동 폴링·연결만으로 구동 금지. BLE 끊김이나 강제 종료 때 앱 정지가 전달된다고 가정하지 않는다. C/E는 센서다.
- Build note: 현재 26.11 구성에서 빌드는 통과했다. 외부 Kotlin 플러그인의 향후 호환성 경고는 다음 Flutter 업그레이드 때 확인한다.

# LEDGER — 보류된 방향

BLE SPIKE는 몸, ESP32/M5GO는 감각·표정·눈으로 분리한다. 카메라·음성·센서 기반 귀가와 자율주행은 구현하지 않았다. 새 기능 전 [INVARIANTS.md](INVARIANTS.md)를 읽고 앱의 이전 변경 이력을 보존한다.
