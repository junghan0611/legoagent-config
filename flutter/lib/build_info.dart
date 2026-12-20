/// 빌드 스크립트가 실제 빌드 시 주입하는 값. 지정하지 않은 개발 빌드도 명확히 표시한다.
const _version = String.fromEnvironment('APP_VERSION');
const _buildTime = String.fromEnvironment('BUILD_TIME');
const appVersion = _version == '' ? '개발 빌드' : _version;
const buildTime = _buildTime == '' ? '빌드 시각 미기록' : _buildTime;

/// 새 릴리스는 위에 추가하고 이전 항목은 보존한다.
const changelog = <({String date, String version, String changes})>[
  (date: '2026-12-20', version: '1.1.5+7', changes: '방향 버튼을 누르는 동안 눌림 색상 표시'),
  (date: '2026-12-20', version: '1.1.4+6', changes: '좌우 제자리 회전 방향 정정'),
  (
    date: '2026-12-20',
    version: '1.1.3+5',
    changes: 'Hub 선택 후 자동 시작, 기본 라이트, 오른쪽 끝 주행·화살표 반전, 넓은 가로 두 옥타브',
  ),
  (date: '2026-12-20', version: '1.1.2+4', changes: '가로 고정, 오른쪽 주행 패드'),
  (date: '2026-11-08', version: '1.1.1+3', changes: '실제 포트 정정, 피아노 검은건반 추가'),
  (
    date: '2026-11-08',
    version: '1.1.0+2',
    changes: '5탭 한판, 피아노, 글자, A 모터, 설정/변경 이력',
  ),
  (date: '2026-11-03', version: '기존 리모컨', changes: '운전, 승강기, A 모터 조작'),
];
