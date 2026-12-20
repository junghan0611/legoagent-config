# Flutter BLE 리모컨

[루트 README](../README.md)가 최신 버전의 사용·빌드·설치 안내다. 이 문서는 앱과 허브 사이의 개발 계약을 정리한다. 안전 규칙은 [INVARIANTS.md](../INVARIANTS.md)를 따른다.

## 역할과 기동

- **Pybricks Code**: 앱이 사용할 [`main.py`](../pybricks/main.py)를 slot 0에 저장한다. 웹에서 Run한 뒤 Stop·Disconnect하고 허브를 정상 종료한다. `pybricksdev run ble`은 RAM 디버깅 경로다.
- **Flutter 앱**: 저장된 프로그램을 시작하고 줄 명령만 전송한다. 업로드·펌웨어 설치·컴파일을 하지 않는다. 중계 서버나 WebView를 사용하지 않는다.
- **사용자 액션**: Scan과 Hub 선택이 연결을 시작한다. MTU 협상, characteristic 탐색과 notify 구독이 끝나면 slot 0 START를 연결당 한 번 보낸다. 쓰기 성공과 현재 연결의 `rdy`가 모두 필요하다. ATT 응답이나 펌웨어 running 비트만으로 조작을 열지 않는다.
- **수동 확인**: 시작 실패나 이미 실행 중인 프로그램은 Hub OK로 확인하거나 재연결한다. Hub OK와 배터리는 수동이며 폴링하지 않는다. 준비 여부와 관계없이 연결이 살아 있으면 정지를 시도한다.

Pybricks 허브는 GATT 연결을 한 번에 하나만 받는다. 노트북의 Pybricks Code·`pybricksdev`·웹 브리지 또는 다른 앱을 연결한 채로 리모컨을 시험하지 않는다.

## 프로토콜

| 항목 | 값 |
| --- | --- |
| Pybricks service | `c5f50001-8280-46da-89f4-6d8051e4aeef` |
| Command/event characteristic | `c5f50002-8280-46da-89f4-6d8051e4aeef` |
| Slot 0 시작 | `[0x01, 0x00]` |
| 줄 명령 | `[0x06, ...utf8.encode('$line\n')]` |
| 허브 이벤트 | `0x00` 상태, `0x01` stdout |

모든 쓰기는 `withoutResponse: false`로 전송한다. 기본 MTU 23이면 한 패킷의 페이로드가 20바이트이므로 전체 정지는 `drv stp`와 `aux stp`를 각각 별도 줄로 보낸다. 글자 명령은 개행·opcode를 포함해 협상 MTU에 맞는지 검사한다. 두 번째 옥타브의 높은 음은 기존 허브의 `snd beep <Hz> <ms>`를 써서 허브 프로그램 교체 없이 확장했다.

[Pybricks BLE 기술 정보](https://github.com/pybricks/technical-info) · [Pybricks API](https://docs.pybricks.com/en/latest/)

## 검증

다음 명령은 저장소 루트에서 실행한다.

```bash
nix develop .#flutter --command bash -c 'cd flutter && flutter analyze && flutter test'
nix develop .#flutter --command bash flutter/tool/build-apk.sh
nix develop --command python -m unittest discover -s pybricks -p test_main.py
```

위젯·단위 테스트는 앱의 배치, 명령, 준비 상태를 확인한다. 실제 GATT 연결이나 모터 정지를 검증하는 것은 아니다. 실물에서는 바퀴를 띄우고 새 연결, 손 뗌, 전체 STOP과 수동 Hub OK 복구를 확인한다.
