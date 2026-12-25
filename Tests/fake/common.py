"""흉내 프로그램들이 함께 쓰는 것. 기록과 저장은 $FAKE_DIR에 한다."""
import json, os, sys, threading, time
DIR = os.environ.get('FAKE_DIR', '.')
lock = threading.Lock()

def log(who, **k):
    with lock, open(f'{DIR}/{who}.log', 'a') as f: f.write(json.dumps(k, ensure_ascii=False) + '\n')
def flag(name): return os.path.exists(f'{DIR}/{name}')          # 파일이 있으면 그 고장을 흉내 낸다
def load(name):
    try: return json.load(open(f'{DIR}/{name}.json'))
    except FileNotFoundError: return {}
def save(name, o):
    with lock:
        with open(f'{DIR}/{name}.tmp', 'w') as f: json.dump(o, f, ensure_ascii=False)
        os.replace(f'{DIR}/{name}.tmp', f'{DIR}/{name}.json')

def reply(text, past):
    """질문에 맞는 답. past는 이 대화의 지난 질문들."""
    if text == '기억?': return next((p[3:] for p in reversed(past) if p.startswith('기억 ')), '없음')
    if text == '특수': return '줄 안의 \u2028 문자와 \u0085 문자, 그리고 끝'
    if text.startswith('길게 '): return '\n\n'.join(f'## 제목 {i}\n\n**굵게** 쓴 글과 `코드`, [링크](https://example.com/{i})가 있는 문단입니다. 한국어 문장이 이어집니다.\n\n- 항목 하나\n- 항목 둘\n\n| 가 | 나 |\n|---|---|\n| {i} | {i * 2} |' for i in range(int(text[3:])))
    return '답: ' + text

class Rpc:
    """줄 단위 JSON-RPC"""
    def __init__(self): self.out, self.n, self.waiting = threading.Lock(), 1000, {}
    def send(self, **m):
        with self.out: sys.stdout.write(json.dumps(dict(m, jsonrpc='2.0'), ensure_ascii=False) + '\n'); sys.stdout.flush()
    def ask(self, method, params):
        with self.out: self.n += 1; i = self.n
        e = self.waiting[i] = [threading.Event(), None]
        self.send(id=i, method=method, params=params); e[0].wait(); return e[1]
    def serve(self, handle):
        for line in sys.stdin:
            m = json.loads(line)
            if 'method' in m: handle(m['method'], m.get('id'), m.get('params') or {})
            elif m.get('id') in self.waiting: e = self.waiting.pop(m['id']); e[1] = m.get('result'); e[0].set()
        if flag('deaf'): time.sleep(60)          # 입력이 닫혀도 끝나지 않는다
