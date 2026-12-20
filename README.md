<p align="center">
  <img src="Documentation/Brand/cover.svg" width="100%" alt="TOVA，语音优先的空间助手">
</p>

<p align="center">
  <a href="DEVELOPMENT_LOG.md"><img src="Documentation/Brand/version.svg" alt="版本 0.1.0，Build 21"></a>
  <img src="Documentation/Brand/ios.svg" alt="iOS 17 及以上">
  <img src="Documentation/Brand/swiftui.svg" alt="SwiftUI">
  <img src="Documentation/Brand/coreml.svg" alt="Core ML">
  <img src="Documentation/Brand/arkit.svg" alt="ARKit">
  <a href="backend/README.md"><img src="Documentation/Brand/fastapi.svg" alt="FastAPI 服务"></a>
</p>

# TOVA · 视障人士的语音空间助手

把 iPhone 佩戴在胸前，后置镜头朝外。TOVA 用普通话回答「我前面有什么」「手机在哪边」「离门口还有几步」，也会在识别到站牌、行人灯或持续接近的障碍物时主动提醒。听到一半想追问，直接叫它的名字。

**[开始使用](#开始使用)　·　[运行项目](#运行项目)　·　[测试与验证](#测试与验证)　·　[技术架构](TECHNICAL_ARCHITECTURE.md)　·　[空间服务](backend/README.md)**

## 一块站牌，两个方向

> 左侧有公交站牌。28 路开往湖滨站，箭头指向右侧。牌上写的下一站是公园站。

这段回答来自[合成站牌样例](Tests/AttentionDetector/Fixtures/bus.png)的[实测记录](Documentation/Attention-14.json)。**左侧**说的是站牌在镜头里的位置，**右侧**说的是牌上箭头的指向。只有看清线路和箭头的对应关系，TOVA 才会把它们一起读出来。相同画面再次出现时，会跳过重复播报。

> [!WARNING]
> TOVA 是辅助感知原型。镜头有盲区，识别和播报可能出错或延迟。灯色和倒计时只代表拍摄瞬间，不能据此决定过街或加速。请继续使用日常出行辅助工具，在有人陪同的受控环境中测试。

## 开始使用

首次打开 App 时可设置步长或跳过，进入首页后再按系统提示允许麦克风和语音识别。需要查看环境时再授权相机。横屏和竖屏均可使用，首页提供 VoiceOver 可操作的语音按钮。

1. **叫它一声。** 在前台语音待命时说「托瓦」或「嘿，偷王」。识别到单独叫名后，TOVA 会停下播报、取消等待中的回答，用本机录音回应「诶，我在」。
2. **接着提问。** 应声后有 12 秒说出指令，例如「帮我找杯子」。也可以一口气说「托瓦，我前面有什么？」。答复播完后，25 秒内可以继续追问。
3. **决定听多少。** 说「开启空间感知」获取当前概述和后续变化。说「安静一点」暂停自动描述，仍可提问。说「关闭摄像头」结束感知，保留语音待命。近距离风险提醒有独立开关。
4. **佩戴时防误触。** 语音待命就绪后，按住「空间感知」下方的「锁屏防误触」卡片任意位置 3 秒。手指按下就会短震，第 1、2 秒各短震一次，满 3 秒时长震并播报「已开启锁屏防误触」。提前松手或滑动会取消。锁定后，原页面调暗并保留滚动位置，相机和识别结果继续更新，应用内触控暂停。说「托瓦，解锁」恢复触控。使用旁白时，选中卡片后轻点两下开始 3 秒倒计时，再次轻点两下可取消。

防误触只在 TOVA 前台生效，系统手势仍然可用。若语音无响应，回到手机主屏幕再打开应用即可解除锁定。关闭语音待命或语音输入持续不可用时，应用也会恢复触控。iPhone 系统锁屏或切到后台会停止感知和聆听，回到前台后语音待命按设置恢复，空间感知需要重新开启。环境噪声、外放回声和多人说话都可能导致漏听。

### 试试这些问题

- **「我想找个东西。」** 等 TOVA 问你要找什么，再说「我的手机」。转动镜头后，可以接着问「现在在哪边？」。
- **「我该往左走还是往右走？」** 如果还没说目的地，TOVA 会先问你想去哪儿。回答「卫生间」后，它会查找与卫生间对应的指示牌和箭头。
- **「到门口大概要走多少步？」** 在支持场景深度和门面分类的设备上，镜头需要同时看到门框两侧。测得水平直线距离后，TOVA 会用你确认的步长估算步数。跳过设置时暂按每步 65 厘米估算。步数不包含转弯和绕障。
- **「再说一遍。」** 普通答复可以重播。门口距离和行人信号会重新检查，避免照读过时的信息。

### 深度与记录

说「托瓦，打开深度相机」或在「深度」页点按开启。支持场景深度的设备会显示从近到远的伪彩图，红色较近，蓝紫色较远，黑色表示没有可靠读数。说「托瓦，读出中心距离」能听到准星附近表面的估计距离。图上只显示 0.2 到 5 米范围内的可信样本。玻璃、反光、遮挡和跟踪中断都可能影响测量。

「托瓦，关闭深度相机」会关闭深度画面。单独测距时，离开深度页会停止采集。如果空间感知已开启，两个页面共用相机，退出深度页后继续原来的感知任务。

记录默认显示最近有记录的一天。选择「按年」查看月份，再选一个月查看有记录的日期。点按日期可以跳转，点按「全部类型」可以筛选寻物、交通标识、车辆、人物、动物、物品和环境。延续原有的本机保存上限，最多保留最近 300 条。关闭「保存本地描述记录」会停止新增，已有记录仍可查看和删除。

[空间首页](Documentation/Build18/Space.png) · [防误触](Documentation/Build18/Guard.png) · [锁定时开启感知](Documentation/Build18/LiveGuard.png) · [横屏感知](Documentation/Build16/Landscape.png) · [深度测距](Documentation/Build16/Depth.png) · [感知记录](Documentation/Build16/Records.png) · [设置](Documentation/Build16/Settings.png)

界面截图来自模拟器，使用模拟语音状态、合成画面、测试深度数据与示例记录。真实设备的测距和提醒选项取决于硬件能力。

### 设置自己的步长

首次设置或「设置 → 步数估算」可选填年龄段、性别和身高，查看 2.6 米对应的示例步数。只填性别不会生成建议。选择「直接填写」可以输入 25 至 130 厘米的单步长度，或选择「测量 10 步」，用自然走 10 步的总距离除以 10。请在熟悉、平坦、无障碍的地点请人协助测量，每次落脚都算一步。确认后仅在本机保存步长，原始回答不落盘。恢复默认会清除自定值。旧版已设步长保留。

建议值参考 [Yishun Study 表 3 和表 4](https://doi.org/10.2147/CIA.S270407)。填写身高时使用对应组的步长与身高之比，未填写时使用该年龄段的平均单步长度。未选性别时取两组结果的算术平均，未选年龄时仅用身高和总体比例，最后四舍五入到厘米。这是基于人群均值的粗估，未针对视障者、使用助行工具的步态或个人行走环境验证。样本年龄以外请使用实测步长。镜头中心的深度值不参与步数计算。

## 本机与在线功能

**本机处理**涵盖普通话唤醒、物体检测、可用深度测量和常用语句播放。App 内置 YOLOv8n Core ML 模型与 [282 条录音](Sources/Prompts/PromptCatalog.json)。网络中断时，仍可根据本机观测回答一部分环境问题。

**在线服务**在首次成功连接后默认开启，包含在线空间理解、聊天、语音指令识别和朗读。可在「设置 → 空间服务与隐私」分别调整，重新连接会保留已有选择。关闭在线空间理解后，出行标识提醒仅报告本机识别到的类别。

**隐私与安全**可从空间首页或「设置 → 隐私政策」查看。说「托瓦，听听隐私政策」即可收听本地录制的摘要。政策正文和录音均可离线使用。

- 唤醒词在本机识别。启用在线语音识别后，只有进入唤醒或手动提问窗口才建立语音流。
- 开启在线空间理解后，分析请求会发送所选画面和相关问题。开启自动描述时，系统还会按环境变化选取关键帧。
- 手机可关闭「保存本地描述记录」。后端默认仅在会话中保存有限的语义摘要与问答，不保存原始图像和音频。详见[服务协议与数据保留](backend/README.md#协议和数据保留)。

## 运行项目

### iPhone 客户端

准备带 iOS 26 或更新 SDK 的 Xcode，以及运行 iOS 17 或更高版本、支持本机普通话识别的 iPhone。模型和录音已包含在仓库中，首次构建无需下载模型或配置在线服务。

```sh
git clone https://github.com/JJZHANG0/CTB_TOVA.git
cd CTB_TOVA
open TOVA.xcodeproj
```

选择 **TOVA** 方案和目标 iPhone。在 **Signing & Capabilities** 中选择自己的开发团队，按需修改 Bundle Identifier，然后按 **⌘R** 运行。也可以在本机创建 `Config/Signing.local.xcconfig`，覆盖 `DEVELOPMENT_TEAM` 和 `PRODUCT_BUNDLE_IDENTIFIER`。该文件已从版本控制中排除。

### 可选的空间服务

从仓库根目录运行以下命令，创建独立的 Python 环境。

```sh
cd backend
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
cp -n .env.example .env
```

在本机的 `backend/.env` 填入模型服务密钥和独立的设备令牌。按[服务配置指南](backend/README.md)启动后端，选择受信任的 HTTPS 连接或局域网 Debug 配对。手机只需要服务地址和设备令牌，模型密钥留在服务端。

## 测试与验证

在 Mac 上从仓库根目录运行以下三组测试，无需在线服务。第一组检查语音指令和空间证据，第二组检查画面选择、过期结果、打断与连续追问，第三组检查旧记录兼容性与日期分类。

```sh
out="$(mktemp -d)"
swiftc Sources/Command.swift Sources/SceneEvidence.swift Sources/DepthEstimate.swift \
  Tests/main.swift -o "$out/commands" && "$out/commands"
swiftc Sources/SpatialBackend.swift Sources/FrameFingerprint.swift \
  Tests/SpatialQueries/QueryChecks.swift -o "$out/queries" && "$out/queries"
swiftc Sources/RecordArchive.swift Tests/RecordArchive/main.swift -o "$out/records" && "$out/records"
```

<details>
<summary><strong>运行模拟器和后端测试</strong></summary>

启动一台 iPhone 模拟器，运行 `xcrun simctl list devices booted`，将下面的 `DEVICE` 替换为它的 UDID。

```sh
DEVICE="模拟器的 UDID"
sh Tests/VoicePlayback/run.sh "$DEVICE"
sh Tests/AttentionDetector/run.sh "$DEVICE"
sh Tests/DoorDistance/run.sh "$DEVICE"
sh Tests/DepthMap/run.sh "$DEVICE"
sh Tests/PerceptionQueries/run.sh "$DEVICE"
```

后端测试使用内存数据库和模拟响应。完成上面的 Python 环境安装后，从仓库根目录执行。

```sh
(cd backend && .venv/bin/python -m unittest discover -v)
```

</details>

**真机验证范围**　[Build 15 唤醒记录](Documentation/Wake-15.json)覆盖播报中叫名、连续叫名和带「嘿」的唤醒。三组预录输入都完成了打断、应声和追问。音频直接送入真机识别器，不能据此估算佩戴时的唤醒率。外放经手机麦克风收音仍有漏接，详见[开发日志](DEVELOPMENT_LOG.md)。

更多记录包括[首句响应耗时](Documentation/Latency-13.json)、[行人灯与站牌识别](Documentation/Attention-14.json)和[静态桌面重复播报测试](Documentation/StaticDesk-2026-12-15.json)。

## 项目文档

- [产品规格](PRODUCT_SPEC.md)记录目标用户、使用场景和研究方向。[设计规范](DESIGN_SYSTEM.md)说明配色、字号和无障碍交互。
- [技术架构](TECHNICAL_ARCHITECTURE.md)说明相机采集、空间测量、语音打断和在线问答如何配合。
- [开发日志](DEVELOPMENT_LOG.md)按版本记录已验证的行为、测试方法和已知限制。
