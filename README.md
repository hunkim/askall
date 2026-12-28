<img src="Design/icon.png" width="104" alt="Ask All 아이콘: 질문 하나가 네 갈래로 흐릅니다">

# Ask All

질문 하나를 **SolarWorks, Hermes, Daum AI, Freebuff**에 한꺼번에 보내고, 답 네 개를 나란히 보는 Mac 앱입니다. 복사해서 붙여 넣는 일은 이제 그만하셔요!

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="public/app-dark.webp">
  <img src="public/app-light.webp" alt="질문 하나에 네 프로그램이 나란히 답한 Ask All 화면">
</picture>

**[Mac용 내려받기](https://github.com/hunkim/askall/releases/latest/download/AskAll.dmg)** (무료, macOS 14 이상, Apple 칩) · [홈페이지](https://askall-tau.vercel.app/)

> **In English:** Ask All is a free, open-source macOS app that sends one question to four AI assistants (SolarWorks, Hermes, Daum AI and Freebuff) and shows their answers side by side. The app and its documentation are in Korean.

## 시작하기

(1) `AskAll.dmg`를 내려받아 열고, Ask All을 응용 프로그램 폴더로 끌어 놓습니다.

(2) 쓰고 싶은 프로그램을 준비합니다. 네 개가 다 있어야 하는 것은 아닙니다. 앱이 켜질 때 무엇이 없는지 확인해서 그 칸에 설치 순서를 보여 드리고, 설치하고 돌아오시면 저절로 알아봅니다. 나머지 칸은 그대로 답합니다.

| 칸 | 준비할 것 |
|---|---|
| SolarWorks | [SolarWorks 앱](https://release.solarwork.dev/#download)을 응용 프로그램 폴더에 설치합니다. |
| Hermes | [Hermes 앱](https://hermesagent.com/desktop)을 응용 프로그램 폴더에 설치하고, 한 번 열어 쓸 모델을 고릅니다. 터미널이 편하시면 `curl -fsSL https://hermesagent.com/install.sh \| bash`로 설치하셔도 됩니다. 예전에 설치한 Hermes가 답하지 않으면 [ACP 설치 안내](https://hermesagent.com/docs/user-guide/features/acp)를 따라 해 보셔요. |
| Daum AI | 없습니다. 인터넷만 되면 바로 답합니다. |
| Freebuff | 터미널에서 `npm install -g freebuff`를 실행합니다. ([공식 안내](https://freebuff.com/docs/install)) npm이 없으면 [Node.js](https://nodejs.org/ko/download)를 먼저 설치합니다. |

(3) 로그인이 필요한 칸에는 로그인 단추가 나옵니다. 브라우저나 그 칸 안에서 직접 로그인하시면 됩니다.

## 쓰기

맨 아래 입력창은 **모두에게**, 칸마다 있는 입력창은 **그 칸에만** 묻습니다. 다음 질문은 같은 대화에 이어지고, 답하는 중에 보낸 질문은 앞의 답이 끝나면 차례로 나갑니다.

다른 이야기를 시작할 때는 **새 대화**를 누르셔요. 맨 아래 입력창 옆의 단추는 네 칸을 모두, 칸마다 오른쪽 위에 있는 단추는 그 칸만 새로 시작합니다.

### 파일 첨부

입력창의 **클립 단추**를 누르거나, 파일을 창에 **끌어 놓거나**, 복사한 파일과 화면 사진을 **⌘V**로 붙이시면 됩니다. 맨 아래 입력창에 붙이면 모두에게, 칸의 입력창에 붙이면 그 칸에만 갑니다. 한 번에 10개까지, 하나에 500MB까지입니다.

| 칸 | 받는 파일 |
|---|---|
| SolarWorks, Hermes, Freebuff | 종류를 가리지 않고 건넵니다. 읽을 수 있는지는 프로그램과 모델에 달려 있습니다. |
| Daum AI | PDF, 워드, 파워포인트, 엑셀, CSV, 한글 문서와 그림. 5개까지, 모두 합쳐 100MB 미만입니다. 받지 않는 파일은 빼고 묻고, 무엇을 뺐는지 알려 드립니다. |

원본은 그대로 둡니다. 칸마다 사본을 하나씩 주기 때문에, 프로그램이 파일을 고쳐도 원본과 다른 칸의 파일은 바뀌지 않습니다. 아이폰 사진(HEIC)은 JPEG로 바꿔 보냅니다. 둥둥이의 입력창에는 파일을 붙일 수 없습니다.

| 키 | 하는 일 |
|---|---|
| Enter | 보내기 |
| Shift+Enter, Option+Enter | 줄바꿈 |
| ⌘N | 모두 새 대화 |
| ⌘. | 모두 중지 |
| ⌘L | 맨 아래 입력창으로 |
| ⌘⇧D | 둥둥이 부르기, 숨기기 |

- 이름표에는 `Hermes: Solar Mini 4.5`처럼 지금 쓰는 모델이 나옵니다. 모델은 각 프로그램에서 고른 것을 그대로 씁니다. (Daum AI는 모델 이름을 알려 주지 않습니다.)
- 답에 파일이 나오면 바로 아래에 여는 버튼이 붙습니다. 문서, 그림, 음성은 바로 열리고, 실행될 수 있는 파일은 Finder에서 보여 주기만 합니다.
- 만든 파일은 `~/Library/Application Support/AskAll/work` 아래의 프로그램별 폴더에 있습니다. 붙이신 파일의 사본도 그 안의 `attachments` 폴더에 남으니, 필요 없으면 지우셔도 됩니다.
- Hermes가 질문 하나에 도구를 100번 쓰면 멈추고 지금까지 한 일을 정리해 드립니다. 같은 일을 끝없이 되풀이할 때가 있어서입니다. 더 하게 하시려면 ‘이어서 하기’를 누르셔요.

## 둥둥이

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="public/buddy-dark.webp">
  <img src="public/buddy-light.webp" alt="다른 창 위에 떠 있는 둥둥이와 그 옆의 입력창">
</picture>

화면 위를 떠다니는 작은 친구입니다. 마우스를 올리면 입력창이 나오고, 물어보시면 창이 열리면서 네 곳이 한꺼번에 답합니다. 창을 보고 있지 않을 때 답이 끝나거나 승인을 기다리면 표시를 달아 알려 드립니다.

- 둥둥이에게 물으시면 언제나 새 대화로 시작합니다. 앞 대화에 이어서 물으시려면 창의 입력창을 쓰셔요.
- 누르면 창이 열리고, 끌면 자리를 옮깁니다. 영상이나 발표로 화면이 꽉 차면 알아서 비켜 줍니다.
- X를 누르면 몇 시간 재우거나 숨길 수 있습니다. ⌘⇧D로 다시 부르셔요.
- 둥둥이가 있으면 창을 닫아도 앱은 남아 있습니다. 완전히 끝내려면 ⌘Q를 누르셔요.

## 업데이트

새 버전이 나오면 알아서 받아 두고 오른쪽 위에 **파란 단추**로 알려 드립니다. 누르시면 달라진 점이 나오고, ‘지금 업데이트’를 누르시면 어디까지 했는지 한 단계씩 보이면서 바뀐 뒤 앱이 다시 열립니다. 그냥 두시면 **앱을 끌 때** 바꿉니다. 받은 파일은 같은 개발자가 서명했고 Apple의 공증을 받았는지 앱이 먼저 확인합니다.

원하지 않으시면 메뉴 막대의 Ask All에서 ‘자동 업데이트’를 끄시면 됩니다. 1.0.0에는 이 기능이 없으니, 한 번만 직접 내려받아 바꿔 주셔요.

## 꼭 알아 두셔요

SolarWorks, Hermes, Freebuff는 글만 쓰는 것이 아니라 **여러분의 Mac에서 명령을 실행하고 파일을 고칩니다.**

- **SolarWorks와 Hermes**는 위험할 수 있는 일을 하기 전에 화면에서 승인을 묻습니다. 무엇을 실행하는지 읽어 보고 허용해 주셔요. ‘묻지 않기’를 고르면 그 명령만이 아니라 같은 종류의 명령을 모두 허용합니다.
- **Freebuff는 승인을 묻지 않습니다.** 그래서 처음 한 번은 이 사실을 알리고, 직접 켜야 움직입니다. 또 [freebuff 약관](https://freebuff.com/terms-of-service)은 허락 없이 다른 프로그램을 거쳐 쓰는 것을 제한합니다. **이 앱에서 쓰면 freebuff 계정이 막힐 수도 있으니**, 걱정되시면 이 칸은 켜지 마셔요.
- **macOS 권한은 함께 씁니다.** 폴더, 캘린더, 화면 기록 같은 권한을 Ask All에 허용하면 세 프로그램이 모두 쓸 수 있습니다. 필요할 때만 허용하고, 시스템 설정의 ‘개인정보 보호 및 보안’에서 언제든 끌 수 있습니다.
- **앱을 끝내면** 앱이 켠 프로그램도 끝납니다. 창만 닫았을 때는 받던 답을 마저 받고 나서 끄고, 다시 물으면 이어집니다. 다만 Hermes가 브라우저나 컴퓨터를 다루려고 켠 보조 프로그램과 백그라운드 명령은 터미널에서 쓸 때처럼 남습니다.

이 앱은 각 서비스의 공식 앱이 아닙니다. 이름과 상표는 각 회사의 것입니다.

## 개인정보

- 이 앱에는 서버가 없고, 아무것도 모으지 않습니다. 질문은 여러분의 Mac에서 각 서비스로 바로 가고, 그다음은 각 서비스의 약관과 개인정보 처리방침을 따릅니다.
- 새 버전이 나왔는지는 앱을 켤 때와 여섯 시간마다 GitHub에 물어봅니다. 질문이나 사용 기록은 보내지 않고, ‘자동 업데이트’를 끄면 묻지 않습니다.
- 앱은 질문과 답을 따로 기록하지 않습니다. 대화는 각 프로그램이 평소처럼 저장합니다. 앱은 켜짐, 꺼짐, 오류만 이 Mac의 시스템 로그에 남깁니다.
- Daum 로그인 정보는 브라우저처럼 여러분의 사용자 폴더에 저장됩니다. 여러분의 계정으로 실행되는 다른 프로그램도 읽을 수 있는 곳이니, 로그인하지 않고 쓰셔도 됩니다.
- `~/.upstage/credentials`에 Upstage API 키가 있으면 SolarWorks를 켤 때 읽어서 SolarWorks에만 넘깁니다. 앱이 따로 저장하지 않습니다.

## 내려받은 파일 확인하기

릴리스 페이지에 적힌 SHA-256 값과 같은지, Apple의 공증을 받은 파일인지 볼 수 있습니다.

```bash
shasum -a 256 ~/Downloads/AskAll.dmg
```

```bash
spctl -a -vv -t open --context context:primary-signature ~/Downloads/AskAll.dmg
```

`accepted`, `source=Notarized Developer ID`가 나오고, 서명한 팀이 `9S7XU72M4Z`면 맞습니다.

## 고치고 싶으시면

만드는 법, 프로그램마다 연결하는 방식, 시험은 [DEVELOP.md](DEVELOP.md)에 있습니다. 불편한 점이나 아이디어는 [Issues](https://github.com/hunkim/askall/issues)에 남겨 주셔요. 잘 고민해서 반영해 보겠습니다. 많이 사용해주셔요! 🙏

## 라이선스

[MIT](LICENSE). 앱에 든 터미널 화면은 [xterm.js](https://xtermjs.org)이고, 사용 조건은 [Resources/xterm-LICENSE.txt](Resources/xterm-LICENSE.txt)에 있습니다.
