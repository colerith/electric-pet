import io
import json
import wave
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
import os

failures = []
requests = []
class Api(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            protocol = self.path.split('/')[1]
            payload = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            if protocol in ('fish','minimax'):
                assert self.headers['Authorization'] == 'Bearer test-key'
                assert payload['text'] == '测试语音'
                buffer = io.BytesIO()
                with wave.open(buffer,'wb') as wav:
                    wav.setparams((1,2,24000,0,'NONE','not compressed'))
                    wav.writeframes(b'\x00' * 2400)
                audio = buffer.getvalue()
                if protocol == 'fish':
                    assert self.headers['model'] == 'voice-model'
                    assert payload['reference_id'] == 'voice-id' and payload['format'] == 'wav'
                    self.respond(200,audio,'audio/wav')
                else:
                    assert payload['voice_setting']['voice_id'] == 'voice-id'
                    assert payload['output_format'] == 'hex'
                    self.respond(200,json.dumps({'data':{'audio':audio.hex()},'base_resp':{'status_code':0}}).encode())
                requests.append((protocol,['voice']))
                return
            if protocol == 'claude':
                assert self.path == '/claude/messages' and self.headers['x-api-key'] == 'test-key'
                assert self.headers['anthropic-version'] == '2026-10-21'
                assert payload['system'] == 'Stay in character.'
                messages = [m['content'] for m in payload['messages']]
            elif protocol == 'gemini':
                assert self.path == '/gemini/models/fixture:generateContent' and self.headers['x-goog-api-key'] == 'test-key'
                assert payload['systemInstruction']['parts'][0]['text'] == 'Stay in character.'
                messages = [m['parts'][0]['text'] for m in payload['contents']]
            else:
                assert self.path == '/openai/chat/completions' and self.headers['Authorization'] == 'Bearer test-key'
                assert payload['messages'][0] == {'role':'system','content':'Stay in character.'}
                messages = [m['content'] for m in payload['messages'][1:]]
            requests.append((protocol, messages))
            text = 'pong'
            if messages[-1].startswith('写 2 条不同'): text = json.dumps(['电波到了','桌边见'],ensure_ascii=False)
            status = 200
            if messages[-1] == '第一轮': text = '第一轮回复'
            if messages[-1] == '第二轮':
                assert messages == ['第一轮','第一轮回复','第二轮']
                text = '记得第一轮'
            if messages[-1] == '重试检查':
                assert messages.count('重试检查') == 1
                status = 429 if sum(m[-1] == '重试检查' for _,m in requests) == 1 else 200
                text = '重试成功'
            if protocol == 'claude':
                reply = {'content':[{'type':'text','text':text}]}
            elif protocol == 'gemini':
                reply = {'candidates':[{'content':{'parts':[{'text':text}]}}]}
            else:
                reply = {'choices':[{'message':{'content':text}}]}
        except Exception as error:
            failures.append(repr(error))
            status, reply = 500, {}
        self.respond(status,json.dumps(reply).encode())

    def respond(self,status,data,content_type='application/json'):
        self.send_response(status)
        self.send_header('Content-Type',content_type)
        self.send_header('Content-Length',str(len(data)))
        self.end_headers()
        self.wfile.write(data)

with ThreadingHTTPServer(('127.0.0.1',0), Api) as server:
    Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, ELECTRIC_PET_TEST_ENDPOINT=f'http://127.0.0.1:{server.server_port}')
    exe = Path(sys.argv[1]).resolve()
    result = subprocess.run([str(exe),'--integration-test'],env=env,timeout=40)
    if result.returncode:
        log = Path(os.environ['TEMP'])/'ElectricPet-test-error.txt'
        if log.exists():
            print(log.read_text(encoding='utf8'))
        raise SystemExit(result.returncode)
    assert not failures, failures
    assert len(requests) == 14, requests
    server.shutdown()
    print('Six profiles, settings connection test, two-turn context, retry, idle generation, and both TTS adapters passed.')
