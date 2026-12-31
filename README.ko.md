# 말메모

[English](README.md) | **한국어**

말하면 글 파일로 저장되는 Mac용 음성 메모 앱입니다. **녹음은 인터넷으로 보내지 않습니다.**

![단축키를 누르고 말한 뒤 다시 누르면 글로 저장되는 순서](docs/steps.png)

한국어, 영어, 일본어, 중국어를 포함한 14개 언어를 지원합니다.

## 설치

**터미널** 앱에 아래 한 줄을 붙여 넣고 Enter를 누르세요.

```sh
curl -LsSf https://raw.githubusercontent.com/DongHyeon0729/voice-inbox/main/install.sh | sh
```

| 항목 | 조건 |
| --- | --- |
| Mac | Apple Silicon(M1 이후), macOS 15 이상 |
| 빈 공간 | 약 4GB |
| 내려받는 용량 | 처음 한 번 약 2.6GB |

내려받다가 끊기면 같은 줄을 다시 실행하세요. 이어서 받습니다.

업데이트할 때는 말메모를 종료하고 같은 줄을 실행합니다. 마이크 사용을 다시 물을 수 있습니다.

## 사용

1. **Control + Option + R**을 누르고 말합니다. 처음에는 마이크 사용을 허용합니다.
2. 같은 키를 다시 누릅니다.
3. 잠시 후 메뉴 막대의 아이콘을 누르고 **최근 메모 보기**를 선택합니다. 글 파일은 홈 폴더의 `inbox`에 있습니다.

글로 바뀌는 동안 다음 녹음을 시작해도 됩니다.

## 설정

메뉴 막대의 파형 아이콘을 누르세요.

| 메뉴 | 기능 |
| --- | --- |
| 최근 메모 보기 | 방금 저장한 파일 찾기 |
| 저장 폴더 변경 | 다음 녹음부터 다른 폴더에 저장(iCloud 같은 동기화 폴더를 선택하면 글이 업로드됨) |
| SRT 자막도 저장 | 시간이 표시된 자막 파일을 함께 저장 |
| 말하는 언어 | 말할 언어 선택(처음에는 Mac의 언어). **자동 감지**는 아주 짧은 메모를 다른 언어로 잘못 적을 수 있습니다. |
| 로그인 시 자동 실행 | Mac을 켜면 바로 사용 |

<details>
<summary>문제 해결</summary>

| 증상 | 해결 방법 |
| --- | --- |
| 아이콘이 보이지 않습니다. | Spotlight에서 **말메모**를 다시 엽니다. |
| 녹음이 시작되지 않습니다. | 메뉴의 **마이크 권한 설정 열기**에서 말메모를 허용합니다. |
| 저장에 실패했습니다. | 저장 폴더를 바꾸고 **저장에 실패한 녹음 모두 현재 폴더에 저장**을 선택합니다. |
| 음성을 인식하지 못했습니다. | **보관한 녹음 폴더 열기**에서 녹음 파일을 확인합니다. 직접 삭제할 때까지 남습니다. |

</details>

<details>
<summary>삭제</summary>

1. 메뉴에서 **말메모 종료**를 선택합니다.
2. 응용 프로그램 폴더의 **말메모**를 휴지통으로 옮깁니다.
3. Finder에서 **이동 > 폴더로 이동**을 선택하고 `~/Library/Application Support/VoiceInbox`를 입력해 이 폴더도 휴지통으로 옮깁니다. 저장하지 못한 녹음이 `Pending` 폴더에 남아 있으면 먼저 옮겨 두세요.

저장한 메모는 그대로 남습니다.

</details>

<details>
<summary>개발</summary>

Xcode 명령어 라인 도구가 필요합니다.

```sh
./build.sh                                # .build/VoiceInbox.tar.gz를 만듭니다.
./install.sh .build/VoiceInbox.tar.gz     # 만든 앱을 설치합니다.
./Setup/check.sh                          # 합성한 한국어, 영어, 일본어 음성으로 변환을 시험합니다.
```

[Silero VAD](https://huggingface.co/mlx-community/silero-vad)가 말소리를 찾고, [Cohere Transcribe 2](https://huggingface.co/mlx-community/cohere-transcribe-2.0-8bit)가 글로 바꿉니다.

</details>

## 라이선스

[MIT](LICENSE). 설치할 때 내려받는 모델과 프로그램에는 각각의 라이선스가 적용됩니다.
