# TOVA 空间服务

启用在线空间理解后，iPhone 将选中的 JPEG 画面、同一帧的本机观测和用户问题发给后端。后端使用 FastAPI 提供视觉问答、文字聊天和可选的在线语音服务。唤醒识别和固定提示音在手机上完成。

## 启动

在火山方舟控制台开通支持图片理解的模型并创建 API Key。默认使用 `doubao-seed-2-0-lite-260428`，这是支持多模态理解的 LTS 型号。已有自定义视觉模型或推理接入点的部署可将其 ID 写入 `VLM_ENDPOINT_ID`，这些配置沿用 Chat API。[方舟模型列表](https://docs.volcengine.com/docs/ark/model-list?lang=zh)

从 backend 目录执行以下命令。

```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
cp -n .env.example .env
```

在本机编辑 `.env`，填写 `ARK_API_KEY`。保留已有的 `TOVA_CLIENT_TOKEN`，首次部署可以用 `python3 -c 'import secrets; print(secrets.token_urlsafe(32))'` 生成独立的设备令牌。iPhone 设置只需后端地址和设备令牌。保存配置后启动或重启后端。

```sh
.venv/bin/uvicorn app:app --host 127.0.0.1 --port 8765 --no-access-log
```

`http://127.0.0.1:8765` 仅供本机调试。通过 App 的「设置 → 空间服务与隐私」导入文件时，模拟器和真机都需要可达且证书受信任的 HTTPS 地址。局域网 Debug 配对见下文。使用流式语音识别时，反向代理还需支持 WebSocket。此后端面向单设备开发。

模型问答与流式朗读默认通过 HTTPS 直连服务商，保持证书校验，避免 Mac 切换 Wi-Fi 和手机热点时继承不可用的系统代理。若部署环境要求使用代理，请在后端的 `.env` 中设置 `TOVA_USE_SYSTEM_PROXY=1`，然后重启后端。此项不会修改系统网络设置。

### 已配对的 Mac 开发机

后端使用项目的 `.venv` 和 `.env`。在已配对的 Mac 上双击 `start_phone.command` 即可启动或更新当前登录会话的 HTTPS 服务。默认绑定 en0 的局域网 IPv4 和 8766 端口。切换接口可从此目录运行 `./start_phone.command en1`。Mac 需要保持唤醒，iPhone 需要允许 TOVA 使用本地网络，且两台设备在可互访的网络上。USB 安装不等于网络互通。

脚本把运行副本、配置副本、专用证书及配对文件放在当前用户的 `~/Library/Application Support/TOVA/SpatialService/` 下，目录权限为 0700。不要分发该目录或 `.env`。服务不会设置开机自启。停止服务可运行 `launchctl remove com.tova.spatial.local`。首次使用时，按下文的 Debug 配对步骤向手机导入该目录的 `pairing.json`，无需再次启动临时服务。证书有效期 30 天。证书过期、主机名或设备令牌改变时，先停止服务，把该目录移到仅自己可访问的备份位置，再运行脚本并导入新配对文件。

更换模型密钥时只在 Mac 上修改 `.env` 的 `ARK_API_KEY`，保留 `TOVA_CLIENT_TOKEN`，再运行 `start_phone.command` 更新运行副本。新密钥验证成功后到服务商控制台撤销旧密钥。手机不需要接触模型密钥。

在「设置 → 空间服务与隐私」点「检查连接」，仅请求状态接口。首次成功连接会为尚未设置的在线功能打开开关，重连保留已关闭的选项。开启「在线空间理解」后，相机关键画面会经 Mac 发往模型服务。语音流和云端朗读各需额外配置，未开通时请关闭对应开关。在线聊天可使用本机朗读。

### 同一局域网的 Debug 真机配对

Mac 与 iPhone 接入同一 Wi-Fi。已用 `start_phone.command` 启动服务时，直接跳到下面的文件导入步骤。若要改用临时目录部署，在 Mac 的 backend 目录执行以下命令。把 `en0` 替换为实际连接 Wi-Fi 的接口。工作目录和 Python 环境放在本机临时目录，方便后台服务读取 iCloud 工程的运行副本。

```sh
lan_ip="$(ipconfig getifaddr en0)"
runtime_dir="$(mktemp -d /private/tmp/tova-runtime-XXXXXX)"
python3 -m venv "$runtime_dir"
"$runtime_dir/bin/pip" install -r requirements.txt
pair_dir="$("$runtime_dir/bin/python" prepare_phone_pairing.py "$lan_ip")"
install -m 600 app.py "$pair_dir/app.py"
install -m 600 serve_phone.py "$pair_dir/serve_phone.py"
install -m 600 .env "$pair_dir/.env"
install -m 600 /dev/null "$pair_dir/backend.log"
label="com.tova.phone-demo.${pair_dir##*/}"
launchctl submit -l "$label" -o "$pair_dir/backend.log" -e "$pair_dir/backend.log" -- \
  "$runtime_dir/bin/python" "$pair_dir/serve_phone.py" --interface en0 --port 8766
```

**导入配对文件**　通过已配对的 Xcode 开发连接，将服务目录中的 `pairing.json`（临时部署时为 `$pair_dir/pairing.json`）复制为 Debug App 数据容器中的 `Library/Caches/TOVAPairing.json`，再启动 App。手机读取后会移除这份临时文件，使用候选证书请求认证状态接口。只有证书、设备令牌和视觉配置检查成功后，才会保存新证书与地址并把令牌写入 Keychain。失败时保留原连接，排除问题后需重新导入文件。连接结果写入 `Library/Caches/TOVAConnectionCheck.txt`。检查不会调用模型或上传画面。配对 JSON 包含设备令牌、局域网服务地址和公钥证书。私钥及方舟密钥留在 Mac。配对目录权限为 0700，配对文件为 0600，专用证书有效期 30 天。Mac 需保持唤醒并连接该局域网。

配对采用 Mac 的 Bonjour 主机名（例如 `TOVA-Mac.local`）。开发服务每五秒检查指定网卡，跟随 DHCP 地址变化重新监听。两台设备需位于能相互访问、可解析 Bonjour 名称的同一局域网。此前使用数字 IP 配对的设备需重新导入一次主机名配对。

在同一终端执行 `launchctl remove "$label"` 即可停止服务。需要恢复时重新执行上面的 `launchctl submit` 命令，可继续使用原来的配对。后端代码或配置改变时，先更新目录内的 `app.py` 或 `.env`，再重启服务。证书过期、Mac 本地主机名改变或临时目录被清理后，重新生成并导入配对文件。

## 验证视觉问答

对于具有系统信任 HTTPS 证书的服务，在「设置 → 空间服务与隐私」点「连接并启用在线服务」，选取含 `url` 和 `token` 两个字符串字段的 JSON 文件。验证通过后确认「在线空间理解」已开启。`token` 使用 TOVA 设备令牌。开发局域网自签名服务采用上面的 Xcode 配对流程。启动空间感知。将镜头对准桌面，问“帮我找杯子”。转动镜头，再问“它现在在哪边？”。一次提问发起一次视觉推理，豆包同时收到新画面和同一会话的近期语义记录。回答应以当前镜头的新证据为准。

认证后的 `GET /api/v1/status` 返回 `service` 和 `vision_configured`。后者表示后端读取到了方舟密钥，有效性和模型权限由实际图片请求验证。配置缺失返回 503；上游拒绝授权、模型参数错误或返回无效结果时返回 502；上游限流或会话用量达到上限时返回 429；模型超时返回 504。若方舟返回 `ModelNotOpen`，请在当前密钥所属账户开通所选视觉模型服务后重试。

## 协议和数据保留

- 所有请求使用设备 Bearer 令牌。`POST /api/v1/sessions` 返回会话 id；`DELETE /api/v1/sessions/{id}` 结束会话。空闲 10 分钟后过期，后台每 30 秒清理一次。
- `POST /api/v1/sessions/{id}/frames` 和 `/query` 接受 `frame`（UUID）、`captured`（Unix 秒）、`jpeg`（Base64）、`local`（可选的本地观测）、`question`（可选的用户问题）和 `target`（可选的当前寻找目标）。启用持续描述并指定目标后，模型在新画面中寻找目标、描述方位和参照物。模型结果含 `summary`、`sufficient`、`confidence` 和 `objects`。自动描述还返回 `announce`；重复画面或没有值得播报的变化时为 false。默认模型接收 `input_image` 中的 JPEG data URL 和 `input_text` 中的问题与观测。请求使用 `store=false` 关闭可检索的响应存储，并关闭深度思考。[Responses API](https://docs.volcengine.com/docs/ark/create-model-responses-api?lang=zh) · [Chat API](https://docs.volcengine.com/docs/ark/chat-api?lang=zh)
- SQLite 保存语义摘要、每帧本地证据以及最近四轮问答。画面摘要最多保留 64 条，回答时读取最多三条较早的画面摘要和四轮问答。后端默认不保存原始图像或音频。
- 自动播报优先报告通道、障碍位置、定位参照和指定目标的变化。距离数字由服务根据当帧手机传入的具名目标测距生成，镜头中央读数不能移用到路沿、门口宽度或路口对侧。
- 用户问“该往左还是往右”而尚未说明目的地时，服务直接追问。在同一会话中，App 确认答复后会保留用户的目的地，直到更换、取消、清除记录或会话结束。问路可沿用 `target` 或显式传入 `destination`。当前画面读到匹配目的地、箭头归属明确的指示牌，才会播报箭头方向。只看清牌子的位置时说明位置和读不清的部分。常见中英文标识包括卫生间、电梯和吸烟区。
- 日常聊天使用已认证的 `POST /api/v1/chat`。请求示例为 `{"question":"给刚才的小猫再想个昵称？","history":[{"role":"user","content":"这只小猫叫团团。"},{"role":"assistant","content":"团团这个名字真贴切。"}]}`，回复为 `{"answer":"也可以叫它小团子。"}`。客户端按需传入近期对话。本机服务不保存聊天历史、也不读取视觉会话。上游仅接收文本，最近历史限 16 条及 6000 字。需要查看眼前环境时，托瓦会提示使用空间感知。
- 行人灯的颜色和倒计时仅描述拍摄时的画面。这类答复增加 `time_sensitive: true`。客户端结合该帧采集时间控制迟到、排队与重播。系统要求视觉模型确认行人图标和朝向，倒计时另外要求属于同一灯头且数字清晰。服务不会根据旧秒数推算实时状态，同一相位的数字自然递减也不会触发连续报时。
- `GET /api/v1/sessions/{id}/memory` 返回最近 24 条画面摘要、上游调用次数和返回的 token 数。`DELETE /api/v1/sessions/{id}/memory` 清除画面摘要和问答上下文。每会话上限为 120 次方舟请求。
- 可选云语音使用独立服务。设置 `ASR_API_KEY`、`ASR_RESOURCE_ID` 可启用流式识别。`/api/v1/sessions/{id}/voice` WebSocket 接收单声道 16 kHz int16 音频，返回 `text` 和 `final`。设置 `TTS_API_KEY`、`TTS_RESOURCE_ID` 可启用云朗读。`POST /api/v1/tts` 接收 `text` 和可选的 `pcm`，PCM 响应为逐行 Base64 编码的单声道 24 kHz int16 数据。[流式识别](https://docs.volcengine.com/docs/ark/agent-plan-personal-voice-model?lang=zh) · [语音合成](https://docs.volcengine.com/docs/doubao-voice/http-chunked-sse-unidirectional-streaming-v3?lang=zh)

### 主动出行提醒

在 `POST /api/v1/sessions/{id}/frames` 中附带 `attention`，值为 `signal` 或 `transit`。专项识别使用当前图像，忽略历史观测、本机文字、用户问题和寻找目标。客户端只播报同类、`sufficient` 和 `announce` 均为真、置信度至少 0.7、未标为重复的结果。行人灯结果还要带有 `time_sensitive: true`。

返回的 `summary` 根据验证后的结构化观测生成。行人灯要求看清行人图标及适用横道，倒计时必须归属于同一灯头。线路、方向、箭头和下一站按标牌上的对应关系组合。会话内记录这次看到的信号阶段或线路事实，排除旧帧、重复画面和单纯的倒计时变化。清除会话记忆时也清除提醒记录。

## 豆包语音播报

固定提示的文案和录音指纹位于 `Sources/Prompts/PromptCatalog.json`。启动引导、唤醒回应、模式切换、摄像头状态和近距离风险提醒直接播放随 App 安装的 MP3。用户启用动态语音后，新的回答由后端按需合成，iPhone 收到第一个可播放的 PCM 分块就开始播放。环境问题有近期本机观测时，App 可在视觉或朗读服务中断后，用包内录音播报识别到的物体、方向和已有距离。

开发时，在目录中新增或修改文案，然后从 backend 目录执行以下命令。工具通过与线上语音相同的豆包接口和音色合成，核对文案、音色、模型资源和音频文件的指纹，仅生成新增或改变的录音。重新构建 App 即可分发新的录音。

```sh
.venv/bin/python generate_prompts.py
```

默认使用[少年梓辛 2.0](https://docs.volcengine.com/docs/doubao-voice/tone-list-3?lang=zh)（`zh_male_shaonianzixin_uranus_bigtts`）。实时 PCM 和离线 MP3 通过同一函数读取音色。如需切换，可在服务端设置 `TTS_SPEAKER`，重新生成内置录音、构建 App，并用相同配置重启手机连接的服务。[试听示例](../Documentation/Voice/Zixin.mp3) · [语音合成接口](https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-text-to-speech-http?lang=zh)

## 自动测试

```sh
.venv/bin/python -m unittest discover -v
```

测试使用内存数据库并替换方舟 HTTP 响应，覆盖请求内容、跨轮指代、会话隔离和错误状态。局域网服务测试模拟变更地址、断网和重连，检查监听是否始终绑定到选定网卡的私网地址。在线模型质量和真机延迟需要另外验证。
