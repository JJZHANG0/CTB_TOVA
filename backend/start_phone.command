#!/bin/zsh
# Start a private, single-device development service for this login session.
set -eu
umask 077
cd "${0:A:h}"
interface="${1:-en0}"
port=8766
label=com.tova.spatial.local
ip=$(ipconfig getifaddr "$interface") || { echo "请先连接 Wi-Fi。"; exit 1; }
[[ -x .venv/bin/python && -s .env ]] || { echo "请先安装依赖并配置 backend/.env。"; exit 1; }
runtime="$HOME/Library/Application Support/TOVA/SpatialService"
if [[ ! -d "$runtime" ]]; then
    folder=$(.venv/bin/python prepare_phone_pairing.py "$ip" --port "$port")
    mkdir -p "${runtime:h}"
    mv "$folder" "$runtime"
fi
[[ -O "$runtime" && ! -L "$runtime" && -s "$runtime/server.key" && -s "$runtime/pairing.json" ]] || exit 1
chmod 700 "$runtime"
.venv/bin/python - "$runtime" <<'PY'
import json, pathlib, sys, subprocess
from dotenv import dotenv_values
root = pathlib.Path(sys.argv[1])
pair = json.loads((root/'pairing.json').read_text())
host = subprocess.check_output(['scutil','--get','LocalHostName'], text=True).strip()
if pair['url'] != f'https://{host}.local:8766' or pair['token'] != dotenv_values('.env').get('TOVA_CLIENT_TOKEN'):
    sys.exit('主机名或设备令牌已改变，请重新配对。')
PY
openssl x509 -in "$runtime/server.pem" -checkend 0 -noout >/dev/null || { echo "证书已过期，请重新配对。"; exit 1; }
if launchctl list "$label" >/dev/null 2>&1; then
    launchctl remove "$label"
    sleep 2
fi
# The host service must be able to launch without access to the Downloads folder.
if [[ ! -x "$runtime/venv/bin/python" ]]; then
    .venv/bin/python -m venv --without-pip "$runtime/venv"
fi
packages=$(.venv/bin/python -c 'import sysconfig; print(sysconfig.get_path("purelib"))')
target=$("$runtime/venv/bin/python" -c 'import sysconfig; print(sysconfig.get_path("purelib"))')
ditto "$packages" "$target"
install -m 600 app.py serve_phone.py .env "$runtime/"
touch "$runtime/backend.log"
chmod 600 "$runtime/backend.log"
cd "$runtime"
launchctl submit -l "$label" -o "$runtime/backend.log" -e "$runtime/backend.log" -- \
  "$runtime/venv/bin/python" "$runtime/serve_phone.py" --interface "$interface" --port "$port"
"$runtime/venv/bin/python" - "$ip" <<'PY'
import sys,json,ssl,time,httpx,pathlib
pair=json.loads(pathlib.Path('pairing.json').read_text())
ctx=ssl.create_default_context(cafile='server.pem')
for i in range(18):
    try:
        with httpx.Client(verify=ctx,trust_env=False,timeout=3) as client:
            url=pair['url']+'/api/v1/status'
            assert client.get(url).status_code==401
            r=client.get(url,headers={'Authorization':'Bearer '+pair['token']})
            r.raise_for_status()
            assert r.json()['vision_configured']
            print('局域网 HTTPS 已启动，设备鉴权和视觉服务配置检查通过。')
            break
    except httpx.TransportError:
        time.sleep(1)
else:
    sys.exit('无法连接本机 HTTPS 服务，请检查网络、证书和后台日志。')
PY
