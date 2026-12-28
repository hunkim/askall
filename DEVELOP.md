# 만들고 고치기

## 만들기

Xcode 명령어 도구만 있으면 된다. 내려받는 부품은 없다.

    ./build.sh                # build/Ask All.app
    ./build.sh dmg            # 설치 파일 dist/AskAll.dmg 까지
    open "build/Ask All.app"
    open -n "build/Ask All.app" --args --ask "질문"   # 질문을 입력창에 넣어 둔 채로 열기 (보내는 것은 사람이 한다)

- Apple 칩 Mac, macOS 14 이상(SolarWorks가 Apple 칩 전용이라 앱도 그렇게 만든다). 시험은 macOS 26에서 했다.
- 그냥 만든 앱은 만든 Mac에서만 바로 열린다. 다른 Mac에 나눠 주려면 아래 [배포](#배포)를 본다.

## 소스

| 파일 | 하는 일 |
|---|---|
| `App.swift`, `Views.swift`, `Theme.swift`, `Markdown.swift` | 창, 칸, 승인 카드, 색, 답변 그리기 |
| `Install.swift` | 프로그램이 없는 칸에 나오는 설치 순서 |
| `Engines.swift`, `SolarServer.swift`, `Helper.swift`, `Models.swift` | SolarWorks와 Hermes 연결 |
| `Daum.swift`, `Resources/daum.js` | Daum AI 페이지 |
| `Freebuff.swift`, `FreebuffChat.swift`, `PTY.swift`, `Resources/terminal.html` | freebuff 터미널과 저장된 대화 읽기 |
| `Buddy.swift`, `BuddyFace.swift` | 화면 위를 떠다니는 둥둥이와 그 옆의 입력창 |
| `Updater.swift`, `Update.swift` | 새 버전을 받아 확인하고 바꾸기, 그 과정을 보이는 화면 |
| `Attach.swift` | 질문에 붙인 파일: 사본 만들기, 입력창의 첨부 단추와 붙여넣기와 끌어 놓기 |
| `Files.swift`, `System.swift` | 답변에 나온 파일 열기, 셸 환경과 설정과 로그 |

네 칸은 글꼴, 색, 말풍선, 제목, 목록, 표가 같다. 창이 넓으면 네 칸이 나란히, 좁으면 두 칸씩 두 줄로 놓이고, 칸 사이를 끌면 너비가 바뀐다.

## 프로그램마다 연결하는 방식

**SolarWorks** — 데스크톱 앱과 같은 도구(브라우저, 터미널, 컴퓨터 제어, 문서 만들기, 하위 에이전트, 예약, 메모리, 한글 파일, 문서 인식 등)를 쓴다. 앱에 든 `solar acp`가 로그인과 로컬 서버를 맡고, 대화는 그 서버의 HTTP API로 한다(`SolarServer.swift`). 위험하지 않은 작업은 SolarWorks가 스스로 허용하고(Auto), 나머지는 화면에서 승인을 묻는다. 데스크톱 앱에서 마지막으로 고른 모델과 최근 대화의 추론 강도로 새 대화를 시작한다(`Models.swift`, 읽기만 한다). 로그인하지 않아도 `~/.upstage/credentials`의 `UPSTAGE_API_KEY`로 답하지만 웹 검색은 빠진다. 키는 실행할 때 읽기만 하고 저장하지 않는다. 내 Chrome 조작(`chrome`)은 확장 프로그램 연결이 필요해서 쓸 수 없다.

**Hermes** — `hermes acp`에 연결한다. `~/.hermes/config.yaml`의 모델·도구·승인 설정을 그대로 따른다. 터미널의 Hermes와 같은 도구를 쓰려면 한 번 실행한다: `hermes config set platform_toolsets.acp '["hermes-cli"]'`. 예약 전용 도구는 외부 연결에서 꺼지므로 Hermes가 `hermes cron` 명령으로 대신한다. Hermes가 백그라운드로 돌린 명령과, 브라우저나 컴퓨터를 다루려고 켠 보조 프로그램은 앱을 닫아도 계속 돈다(터미널의 Hermes와 같다). 앞에서 돌던 명령은 닫을 때 함께 끝난다. 데스크톱 앱이나 텔레그램에서는 설정의 `max_turns`(처음 값 90)에 이르면 멈추고 한 일을 정리하는데, ACP에는 그 한도가 걸리지 않는다. 그래서 앱이 끝난 도구를 세어 100번이면 멈추고, 같은 대화에서 정리해 달라고 한 번 묻는다(`AgentEngine.countTools`). Hermes가 ACP에도 한도를 걸면 지워도 된다.

**Daum AI** — 진짜 페이지를 웹뷰로 열고, 페이지의 입력창에 질문을 넣고 전송 버튼을 누른다(`Daum.swift`). 글꼴, 크기, 색, 간격은 다른 칸에 맞춰 바꿔 보이고 기능은 건드리지 않는다(`daum.js`). 페이지의 윗줄과 입력창은 숨긴다. 지난 대화, 설정, 로그인이 있는 메뉴는 이름표 옆 단추로 열고, 입력창은 로그인하라는 카드가 뜨거나 보내지 못했을 때만 보인다. 로그인하지 않으면 대화 횟수가 제한된다. 로그인이나 "추가 확인"은 사용자가 칸 안에서 직접 하고, 끝나면 앱이 기다리던 질문을 다시 보낸다. **앱이 대신 누르지 않는다.** 화면 요소의 이름(`moai-composer`, `aio-chat-…`, `aurora-ui`)으로 알아보므로 Daum이 페이지를 바꾸면 고쳐야 한다.

**Freebuff** — 외부 연결용 통로가 없어서, 진짜 freebuff를 칸 뒤의 작은 터미널([xterm.js](https://xtermjs.org), MIT)에서 그대로 실행하고, 입력을 받을 수 있는 화면일 때만 질문을 대신 쳐 넣는다(`Freebuff.swift`). 질문과 답은 freebuff가 저장하는 대화(`~/.config/manicode/projects/Freebuff/chats`)를 읽어 다른 칸과 같은 모양으로 보인다(`FreebuffChat.swift`, 읽기만 한다). 답은 한 글자씩이 아니라 한 단계가 끝날 때마다 나온다.

- 이름표 옆의 단추를 누르면 진짜 freebuff 화면이 앞으로 나온다. 모델 선택처럼 사람이 골라야 하는 화면이 뜨거나 저장된 대화를 읽지 못하면 저절로 나온다.
- freebuff는 광고로 운영되므로 광고를 숨기지 않는다. 화면에 뜬 글을 그대로 카드로 보이고, 누르면 freebuff의 그 자리를 누른다. 광고주의 작업을 내 폴더에서 돌리겠다는 제안(`SPONSORED`)은 대신 누르지 않고 freebuff 화면을 꺼내 거기서 정하게 한다.
- freebuff는 **명령을 실행하기 전에 승인을 묻지 않고**, [약관](https://freebuff.com/terms-of-service)은 허락 없이 다른 프로그램을 거쳐 쓰는 것을 제한한다. 그래서 처음 한 번은 이 사실을 알리고 사용자가 직접 켠다.
- freebuff는 `!`로 시작하는 글을 셸 명령으로, `/`로 시작하거나 `exit` 같은 한 단어를 자기 명령으로 실행한다. 그런 질문은 앞에 `질문: `을 붙여 보낸다.
- 터미널이 초점을 잃었다고 들으면 Enter를 무시하므로 초점 알림(`ESC[I`, `ESC[O`)은 보내지 않는다.
- 세션은 한 곳에서만 쓸 수 있다. 다른 창이나 앱에서 쓰고 있으면 가져올지 칸에서 묻고, 저절로 가져오지 않는다.
- 오래 쉬거나 다른 곳의 freebuff를 끄면 세션이 반납된다. 그 뒤에 물으면 freebuff가 `This session was released`를 띄우고 기다리므로, 앱에서 보낸 질문이면 Enter를 한 번 눌러 새 세션으로 보낸다(`renew`). 그래도 안 되면 freebuff 화면을 꺼낸다.
- 화면 문구(`Enter a coding task`, `Add to the current task`)로 상태를 알아보므로 freebuff가 문구를 바꾸면 고쳐야 한다. 대화를 저장하는 모양이 바뀌면 답 대신 freebuff 화면이 나온다.

## 창을 닫았을 때

둥둥이가 있으면(잠시 재웠을 때도) 창을 닫아도 앱이 남는다. 받던 답은 마저 받고, 하는 일이 없어지면 켜 둔 프로그램을 끈다(`AskModel.rest`). freebuff는 켜 두기만 해도 세션 시간이 줄고, Hermes는 메모리를 많이 쓰기 때문이다. 대화는 프로그램마다 저장되어 있어서 창을 다시 열고 물으면 이어진다(`wake`). freebuff를 끄는 일은 따로 돌려서, 그사이 창을 다시 열거나 앱을 끝내도 세션을 반납할 때까지 기다린다(`Freebuff.shut`).

둥둥이를 숨겼으면 창을 닫을 때 앱도 끝난다. 창은 두고 둥둥이만 숨길 때는 끝나지 않는다. macOS는 둘을 구별해 주지 않으므로 `AppDelegate.closed`에서 정한다.

## 새 버전이 나왔을 때

저절로 찾은 새 버전은 조용히 받아 두고 오른쪽 위에 단추로만 알린다. 하던 일을 막는 화면은 사용자가 누를 때만 연다(`UpdateCapsule`, `UpdateCard`). ‘지금 업데이트’를 누르면 창을 그대로 둔 채 앱을 끄는 순서를 밟는다: 켠 프로그램을 닫고, 통째로 바꾸고, 다시 연다. 바뀐 앱은 설정의 `updated`를 읽어 끝났다고 알리거나, 바꾸지 못했으면 이유를 알린다. 누르지 않고 앱을 끄면 끌 때 바꾸고, 다음에 켤 때 작게만 알린다.

## 고칠 때 지킬 것

답변과 웹 페이지는 남이 쓴 글이다. 그 글이 사람 대신 무언가를 하게 두지 않는다.

- **승인은 사람이 한다.** 승인 카드는 명령과 함께 온 값을 모두 보이고, 보이지 않는 글자는 드러내고, 한 번에 하나씩 묻는다. 막 뜬 카드의 단추는 두 번 누르기에 딸려 눌리지 않게 잠시 기다린다.
- **붙인 파일은 사본만 준다.** 붙일 때 한 번 베끼고, 보낼 때 칸마다 그 작업 폴더의 `attachments/`에 하나씩 준다. SolarWorks에는 `file_refs`, Hermes에는 질문 끝에 적은 경로와 `image` 블록, Freebuff에는 질문 끝에 적은 상대 경로(그림이면 freebuff가 알아보고 모델에 보인다), Daum에는 페이지의 파일 단추로 건넨다. Daum은 다 올린 뒤에야 질문을 보내므로 그동안 기다린다.
- **사람이 보지 않은 글은 보내지 않는다.** 답변이 권하는 질문과 `--ask`는 입력창에 넣기만 한다.
- **freebuff에 넣는 글은 `asQuestion`을 거친다.** 보이지 않는 글자 뒤에 숨은 `!`도 명령이 되지 않는지 모든 글자로 시험한다.
- **파일은 종류를 보고 연다.** 실행될 수 있는 파일은 Finder에서 보여 주기만 하고, 파일에 따로 적힌 여는 앱은 따르지 않는다.
- **링크는 실제 주소를 감추지 못한다.** 글자와 주소가 다르면 주소를 함께 보이고, Daum 페이지가 스스로 누른 링크는 열지 않는다. Daum이 아닌 사이트가 칸에 뜨면 주소를 보인다.
- **광고, 로그인, 확인 절차는 대신 누르지 않는다.**
- **설치는 대신 하지 않는다.** 공식 페이지를 열거나 명령을 복사해 줄 뿐, 실행은 사람이 한다. 명령은 줄이지 않고 다 보인다.
- **새 버전은 앱이 직접 확인하고 설치한다.** GitHub이 알려 준 버전과 주소는 찾는 데만 쓴다. 설치하는 것은 지금 앱과 같은 팀이 Developer ID로 서명했고, 식별자가 같고, Apple의 공증을 받았고, 더 새로운 것뿐이다. 받아 둔 사이에 바뀌었을 수 있으므로 바꾸기 직전에 한 번 더 본다.

앱이 받은 macOS 권한은 앱이 켠 프로그램도 함께 쓴다. `AskAll.entitlements`에는 세 프로그램이 실제로 쓰는 두 가지(다른 앱 다루기, 캘린더와 미리 알림)만 둔다.

`NSApplication.terminate`와 `NSAlert.runModal`은 `Task`나 메인 큐 안에서 바로 부르지 않는다. 그 일이 끝날 때까지 메인 큐가 멈춰서, 끄는 중이면 앱이 영영 끝나지 않는다. `RunLoop.main.perform`으로 부른다. 앱을 끝낼 때는 `Quit.now`를 쓴다.

## 시험

    ./Tests/run.sh                  # 전부, 1분 남짓
    ./Tests/run.sh hermes daum      # 일부만
    SIGN_ID="Developer ID Application: 이름 (팀)" ./Tests/update.sh      # 자동 업데이트: 고쳤거나 서명한 사람이 다른 설치 파일을 거절하는지, 알림과 화면이 맞게 나오는지

진짜 프로그램 대신 흉내 프로그램(`Tests/fake`)을 쓰므로 로그인도 인터넷도 필요 없고, 앱과 진짜 프로그램은 건드리지 않는다.

진짜 프로그램으로도 시험할 수 있다. 내 계정으로 실제 질문을 보내고 대화 기록에 남는다:

    swiftc -O -D STRESS -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -o /tmp/stress Sources/*.swift Tests/*.swift
    export STRESS_RESOURCES=$PWD/Resources STRESS_DIR=/tmp/stress-work STRESS_ONLY=none
    /tmp/stress --files hermes "무슨 내용이야?" 보고서.pdf   # 파일을 붙여 묻기 (또는 solar)
    /tmp/stress --talk hermes       # 이어 묻기, 중지, 끊긴 뒤 잇기, 새 대화 (또는 solar)
    /tmp/stress --quit hermes       # 긴 명령을 실행하는 중에 닫기 (또는 solar)
    /tmp/stress --freebuff          # 앱에 보이는 대화를 시간과 함께 적는다. 다른 곳에서 쓰는 중이면 그만둔다
    STRESS_ONLY=solar /tmp/stress Tests/questions.json out.jsonl 0 1      # 질문 100개

승인 요청은 모두 거절한다(`STRESS_ALLOW=1`이면 허용). Hermes 무료 모델은 분당 요청 제한이 있으니 `STRESS_PACE=6`(모델 호출 한 번에 6초꼴로 쉼)으로 천천히 보낸다. Daum에는 여러 번 돌리지 않는다. 짧은 시간에 많이 물으면 그 네트워크가 막힌다.

## 문제가 생기면

질문과 답은 기록하지 않고, 켜짐·꺼짐과 오류만 시스템 로그에 남긴다.

    log show --last 1h --info --predicate 'subsystem == "com.hunkim.askall"'

## 디자인

아이콘은 질문 하나가 네 갈래로 흐르는 모양이고, 네 갈래의 색을 화면의 이름표에 쓴다. 색은 `Sources/Theme.swift`, 아이콘은 코드로 그린다:

    swift Design/icon.swift      # Design/AppIcon.icns, icon.png

## 배포

**앱** — Apple 개발자 인증서로 서명하고 공증을 받아야 다른 Mac에서 열린다. 공증 로그인은 한 번만 저장해 둔다(`xcrun notarytool store-credentials 프로필`).

    # Info.plist의 CFBundleShortVersionString과 CFBundleVersion을 올리고 커밋한 뒤에
    SIGN_ID="Developer ID Application: 이름 (팀)" NOTARY=프로필 ./build.sh dmg
    shasum -a 256 dist/AskAll.dmg
    gh release create v1.2.3 dist/AskAll.dmg

이미 설치된 앱도 이 릴리스를 보고 스스로 바뀐다. 그래서 지킬 것이 있다.

- 태그는 `v`에 `Info.plist`의 버전을 붙인 것과 같아야 한다. 숫자와 점만 쓴다.
- 파일 이름은 늘 `AskAll.dmg`로 둔다. 홈페이지와 README도 `releases/latest/download/AskAll.dmg`로 가장 새 버전을 가리킨다.
- 같은 팀의 인증서로 서명하고 공증을 받는다. 팀이나 식별자가 바뀌면 설치된 앱이 받아들이지 않아서 모두 직접 내려받아야 한다.
- 릴리스에 적은 글이 앱의 ‘달라진 점’에 그대로 나온다. 앱에서 볼 일이 없는 설치 방법과 SHA-256은 `<!-- 앱에는 여기까지 -->` 줄 아래에 적는다(`Updater.digest`).
- 초안(draft)과 시험판(pre-release)은 설치된 앱에 보이지 않는다. 먼저 받아 보고 싶을 때 쓴다.

**홈페이지** — `public/index.html` 한 장이다. Vercel에서 이 저장소를 가져오면 `vercel.json`대로 `public` 폴더가 그대로 올라간다. 만드는 과정은 없다.
