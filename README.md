# legoagent-config

레고 탈을 쓴 에이전트. 스마트폰이나 태블릿에서 LEGO SPIKE Prime을 직접 조종한다. **놀이에는 노트북·서버·Wi-Fi가 필요 없다.**

```text
Android Flutter 리모컨  ↔  Bluetooth LE  ↔  SPIKE Prime / Pybricks
```

## 리모컨 — 1.1.5+7

- **운전**: 가로 화면 고정. 오른쪽 끝에 앞뒤 주행과 좌우 제자리 회전, 왼쪽에 가운데 모터, 위에 전체 정지. 차체의 새 앞에 맞춰 앞뒤만 반전한다. 좌우 회전과 가운데 모터 방향은 바꾸지 않는다. 주행·가운데 모터 방향 버튼을 누르는 동안 해당 버튼 색이 진해진다.
- **피아노**: 넓은 가로 창에서는 두 옥타브(C4–C6, 흰건반 15개·검은건반 10개), 좁은 창에서는 한 옥타브. 기존 허브 프로그램으로 연주한다.
- **글자·조명**: 허브 5×5 LED에 글자를 표시하거나 조명을 바꾼다. 글자는 영어·숫자·일반 ASCII 기호, 최대 16자(BLE 패킷에 따라 더 짧음)다.
- **설정**: 기본 라이트 모드. 다크 모드 전환, 수동 Hub OK·배터리 확인, 앱 버전과 KST 빌드 시각을 볼 수 있다. 자동 상태 조회는 하지 않는다.

### 연결해서 쓰기

1. 허브를 켜고 앱에서 **Scan → Hub 선택**. 첫 실행에 Bluetooth 권한을 허용한다. Pybricks Code나 다른 기기가 허브에 연결돼 있으면 먼저 연결을 끊는다.
2. 앱은 연결당 한 번 저장된 **slot 0** 프로그램을 시작한다. 허브의 준비 응답을 받은 뒤 조작 화면이 열린다. 이미 실행 중이거나 준비 확인에 실패하면 화면의 **Hub OK**로 통신을 확인하거나 연결을 끊고 다시 선택한다. 배터리 버튼은 조작을 여는 데 필요 없다.
3. 처음에는 바퀴를 띄우고 방향 버튼을 짧게 누른 뒤 손을 떼면 멈추는지 확인한다. 위쪽 **STOP**은 준비 대기·실패 중에도 BLE 명령 경로가 열려 있으면 정지를 시도한다. BLE가 끊겨 명령이 닿지 않으면 허브에서 직접 정지한다.

| 포트 | 현재 장치 |
| --- | --- |
| A | 가운데 모터 |
| B / F | 왼쪽 / 오른쪽 주행 모터 |
| C / E | 컬러 / 거리 센서(선택) |

### 처음 한 번: 허브에 프로그램 저장

[Pybricks Code](https://code.pybricks.com/)에서 SPIKE Prime에 연결하고, **slot 0**을 선택해 [`pybricks/main.py`](pybricks/main.py)를 **Run**한다. `rdy`가 나오면 **Stop → Disconnect → 허브 정상 종료** 후 다시 켠다. 웹앱 Run은 [선택한 슬롯에 프로그램을 저장](https://pybricks.com/learn/getting-started/pybricks-environment/)한다. `pybricksdev run ble`은 노트북 디버깅용 RAM 실행이며 이 절차를 대신하지 않는다. 이미 같은 허브 프로그램을 쓰고 있다면 **이번 앱 업데이트로 다시 올릴 필요는 없다.**

## NixOS에서 빌드·설치

`flake.lock`으로 nixpkgs **26.11**을 고정했다. `.#flutter` 셸의 기준은 **Flutter 3.50.1 / Dart 3.14 / JDK 17 / Android SDK 36 / NDK 28.2**, Android 프로젝트의 고정값은 **Gradle 9.5 / AGP 9.3.1 / Kotlin 2.4.20**이다. 앱은 **Android API 24 이상**을 대상으로 빌드하며 뮤패드 K8(1920×1200, Android 15/API 35)에 설치하고 가로 실행을 확인했다. 최신 자동 시작·모터 동작은 실제 허브로 별도 확인한다.

저장소 루트에서 빌드하고, 태블릿 잠금을 해제해 USB 디버깅을 허용한 뒤 설치한다. `<serial>`은 `adb devices -l`에 나온 값이다.

```bash
nix develop .#flutter --command bash flutter/tool/build-apk.sh
adb devices -l
adb -s <serial> install -r flutter/build/app/outputs/flutter-apk/app-debug.apk
```

빌드 스크립트는 `flutter/pubspec.yaml`의 버전과 실제 KST 빌드 시각을 설정 화면에 넣는다. 이 APK는 **로컬 디버그 서명**이므로 같은 패키지의 기존 설치와 서명 키가 다르면 덮어쓸 수 없다. USB ADB가 안 잡히면 무선 디버깅이나 APK 수동 전송을 사용할 수 있다.

## 개발

- [`flutter/`](flutter/) — 리모컨 앱. [BLE 개발 메모](flutter/README.md), [안전·프로토콜 규칙](INVARIANTS.md).
- [`pybricks/`](pybricks/) — 허브의 모터·소리·LED 코드. 기본 `nix develop` 셸은 Python과 `pybricksdev`를 제공하며 `.venv-<Python 버전>/`을 사용한다.
- [`android/`](android/) — 초기 노트북 FastAPI/브라우저 실험. 현재 리모컨에는 필요 없다.
- [`esp32/`](esp32/), [`worlds/`](worlds/) — 감각 확장과 놀이 세계의 초안. 카메라·호출·자율주행은 이번 리모컨의 기능이 아니다.

버전별 변경은 [CHANGELOG](CHANGELOG.md), 다음에 확인할 일은 [NEXT](NEXT.md)에 남긴다.
