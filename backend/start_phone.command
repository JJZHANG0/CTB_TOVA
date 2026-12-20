#!/bin/zsh
# Start a private, single-device development service for this login session.
set -eu
umask 077
cd "${0:A:h}"
interface="${1:-en0}"
port=8766
label=com.tova.spatial.local
[[ -x .venv/bin/python && -s .env ]] || { echo "请先安装依赖并配置 backend/.env。"; exit 1; }
# Check the same interface policy and copied configuration before replacing a running service.
ip=$(.venv/bin/python - "$interface" <<'PY'
import sys
from dotenv import dotenv_values
from serve_phone import lan_address
address = lan_address(sys.argv[1])
if not address:
    sys.exit('所选网卡没有可用的私网 IPv4 地址，请检查 Wi-Fi 和网卡名称。')
config = dotenv_values('.env')
token = (config.get('TOVA_CLIENT_TOKEN') or '').strip()
if not 1 <= len(token) <= 4096 or not all(33 <= ord(c) <= 126 for c in token):
    sys.exit('请在 backend/.env 中配置有效的设备令牌。')
if not (config.get('ARK_API_KEY') or '').strip():
    sys.exit('请先在 backend/.env 中配置视觉服务密钥。')
print(address)
PY
)
runtime="$HOME/Library/Application Support/TOVA/SpatialService"
if [[ ! -d "$runtime" ]]; then
    folder=$(env -u TOVA_CLIENT_TOKEN .venv/bin/python prepare_phone_pairing.py "$ip" --port "$port")
    mkdir -p "${runtime:h}"
    mv "$folder" "$runtime"
fi
[[ -O "$runtime" && ! -L "$runtime" && -s "$runtime/server.key" && -s "$runtime/pairing.json" ]] || exit 1
chmod 700 "$runtime"
.venv/bin/python - "$runtime" <<'PY'
import base64, json, pathlib, ssl, sys, subprocess
from dotenv import dotenv_values
root = pathlib.Path(sys.argv[1])
pair = json.loads((root/'pairing.json').read_text())
host = subprocess.check_output(['scutil','--get','LocalHostName'], text=True).strip()
if pair['url'] != f'https://{host}.local:8766' or pair['token'] != dotenv_values('.env')['TOVA_CLIENT_TOKEN'].strip():
    sys.exit('主机名或设备令牌已改变，请重新配对。')
der = ssl.PEM_cert_to_DER_cert((root/'server.pem').read_text())
if pair.get('certificate') != base64.b64encode(der).decode('ascii'):
    sys.exit('配对文件与服务证书不一致，请重新配对。')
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
"$runtime/venv/bin/python" - <<'PY'
import sys,json,ssl,time,httpx,pathlib
pair=json.loads(pathlib.Path('pairing.json').read_text())
ctx=ssl.create_default_context(cafile='server.pem')
for i in range(18):
    try:
        with httpx.Client(verify=ctx,trust_env=False,timeout=3) as client:
            url=pair['url']+'/api/v1/status'
            if client.get(url).status_code != 401:
                sys.exit('空间服务未通过设备鉴权检查，请核对本机服务配置。')
            r=client.get(url,headers={'Authorization':'Bearer '+pair['token']})
            if r.status_code != 200:
                sys.exit('设备令牌验证失败，请核对本机配对配置。')
            status = r.json()
            if status.get('service') != 'tova' or status.get('vision_configured') is not True:
                sys.exit('空间服务未返回有效的视觉配置状态。')
            print('局域网 HTTPS 已启动，设备鉴权和视觉服务配置检查通过。')
            break
    except httpx.TransportError:
        time.sleep(1)
else:
    sys.exit('无法连接本机 HTTPS 服务，请检查网络、证书和后台日志。')
PY
