# TOVA 单设备开发后端
从本目录执行。已验证 macOS Python 3.9.6。
```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
cp -n .env.example .env
.venv/bin/uvicorn app:app --host 127.0.0.1 --port 8765 --no-access-log
```
为 TOVA_CLIENT_TOKEN 生成独立随机设备令牌。iPhone 设置里只填写这个令牌和后端地址。ARK_API_KEY、VLM_ENDPOINT_ID、LLM_ENDPOINT_ID 使用本人方舟控制台中已开通的多模态及语言模型。ASR_API_KEY、ASR_RESOURCE_ID 对应个人 Plan 流式 ASR；TTS_API_KEY 和 TTS_RESOURCE_ID 对应普通语音合成服务。当前两种语音服务 URL 属于不同产品路径。不要将供应商密钥放进 iOS 设置。更改 .env 后重启服务。
模拟器可使用 http://127.0.0.1:8765；真机需可达的 HTTPS 服务、受信任证书及可升级 WebSocket 的反向代理。生产部署需增加逐用户鉴权、跨会话配额、请求体入口上限、并发管理及运维监控。开发服务默认仅监听回环。

## 协议
所有 HTTP 和 WebSocket 请求均携带设备 Bearer 令牌。POST /api/v1/sessions 返回 id。frames 与 query 接受 frame（UUID）、captured（Unix 秒）、jpeg（base64）、local（本地摘要）和可选 question。读取或删除 memory，结束时 DELETE 会话。POST /api/v1/tts 接收 text，可选 pcm=true；PCM 响应是逐行 base64 单声道 24 kHz int16。voice WebSocket 接收单声道 16 kHz int16 二进制音频，返回 text 和 final。服务代理编解码火山二进制协议，启用句末判断。客户端仅在已选择云语音且唤醒后的命令窗口上传。
SQLite 保存临时语义摘要和独立本地证据，最多 64 条，读取最近 24 条，推理使用最近 6 条。会话空闲 10 分钟过期；清理任务间隔 30 秒。默认不落盘图片音频。每会话最多 120 次方舟推理，含并行分支；memory 返回上游调用次数与已返回的 token 数。缺少凭据返回错误。单元测试通过依赖替换注入测试摘要，运行服务没有 mock 模式。

## 复验
```sh
.venv/bin/python -m unittest -v test_api
```
官方接口依据：
- https://api.volcengine.com/api-docs/view?action=ChatCompletions&serviceCode=ark&version=2024-01-01
- https://docs.volcengine.com/docs/ark/agent-plan-personal-voice-model?lang=zh
- https://docs.volcengine.com/docs/doubao-voice/http-chunked-sse-unidirectional-streaming-v3?lang=zh
