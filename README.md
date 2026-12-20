<p align="center">
  <img src="Documentation/Brand/cover.svg" width="100%" alt="TOVA，语音优先的空间助手">
</p>

<p align="center">
  <a href="DEVELOPMENT_LOG.md"><img src="Documentation/Brand/version.svg" alt="版本 0.1.0，Build 15"></a>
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

首次打开新版时，选择语音唤醒或点按提问、描述等级和防误触时间。需要语音时允许麦克风和语音识别，需要感知时再授权相机和可选定位。横屏和竖屏均可使用，首页提供 VoiceOver 可操作的语音按钮。

1. **叫它一声。** 在前台语音待命时说「托瓦」或「嘿，偷王」。识别到单独叫名后，TOVA 会停下播报、取消等待中的回答，用本机录音回应「诶，我在」。
2. **接着提问。** 应声后有 12 秒说出指令，例如「帮我找杯子」。也可以一口气说「托瓦，我前面有什么？」。答复播完后，25 秒内可以继续追问。
3. **决定听多少。** 说「开启空间感知」获取当前概述和后续变化。说「安静一点」暂停自动描述，仍可提问。说「关闭摄像头」结束感知，保留语音待命。近距离风险提醒有独立开关。

锁屏或切到后台会停止感知和聆听。回到前台后，语音待命按设置恢复。环境噪声、外放回声和多人说话都可能导致漏听。

### 自动选择测距方式

在「设置 → 空间感知」查看设备型号和后置测距方式。TOVA 在本机读取机型标识，并通过 ARKit 检查后置场景深度能力。机型名称仅用于显示。即使新机型只显示硬件编号，测距仍按系统报告的能力选择，无需联网或手动切换。

- 支持后置场景深度时，优先使用同一帧的 LiDAR 深度和置信度，将物体、标牌和店招投到二维地图。有效样本不足或读数分散时，单个目标回到视觉估算。门框测距和接近提醒仍要求有效的深度数据。
- iPhone 13 mini、iPhone 15 Plus 等设备沿用视觉方案，用相机位姿、地面和立面估算位置，或通过不同角度观察同一店招定位。前置人脸识别相机不参与后置测距。无法估计距离时只显示方向。

### 本次路线与标牌

- 在「空间」页开启感知，白底二维地图显示本次路线。点「附近」以自己为中心，用加减号缩放。点「全程」查看走过的路和地标。点定位精度查看当前经纬度。
- 蓝色箭头表示后置镜头朝向，蓝线记录已走路线。黄色圆点表示行人，绿色路牌和橙色店铺可点按重听。点「图例」或「设置 → 空间感知 → 地图标识速查」查看[完整图例](Documentation/TOVA-地图图例.png)与各类物品标识。另有[附近和全程示例](Documentation/TOVA-附近与全程示例.png)，使用模拟数据。
- 地图用自行车图标表示「非机动车」（自行车、摩托车、电瓶车），用汽车图标表示「机动车」（汽车、卡车、公交车等，不区分燃油和电动）。这是地图显示分组，物品搜索和语音描述保留具体名称。日常物品新增「电脑」，对应本机识别的笔记本电脑。电瓶车依赖现有模型识别为自行车或摩托车。
- 灰色线条表示相机观察到的立面，灰色虚线方块是疑似柱体，窄墙也可能被标记。标牌缺少可靠深度时，靠立面或多角度观察估算位置。支持深度的设备可用深度估算物体位置，其他设备在识别到地面和物体底部时可估算部分目标的位置。无法估计距离时，用虚线指示当时看到的方向。地图不提供建筑完整轮廓或安全通行判断，信号灯图标不代表灯色。
- 地图最多保留 96 段立面和 24 个即时目标。新一帧识别结果替换上一帧，超过 1.5 秒即清空即时目标。地图不保存照片、视频或三维网格。
- 本机识别常见中英文标牌、通知和店名，语音播报开启时会自动朗读。点图钉或展开列表重读具体内容，也可以说「托瓦，重读路牌」。播报标牌独立于环境变化描述，受语音播报总开关控制。风险提醒和主动提问优先。
- GPS 信号较差或未授权定位时仍能使用相对轨迹。转动和移动由相机位姿辅助估计，室内磁场、遮挡和光线均可能影响结果。仅在本次感知内保留约 2048 个采样点（长路线会抽稀）和最近 256 个图钉。暂停、结束、退到后台或摄像头中断会销毁地图，恢复感知从空白开始。地图不写入日常描述记录。
- 在「设置 → 感知防误触」选择关闭、1 分钟或 2 分钟。应用内锁定期间保持前台感知，长按解锁按钮两秒或在语音待命时说「托瓦，解除防误触」。解除后重新计时。

### 试试这些问题

- **「我想找个东西。」** 等 TOVA 问你要找什么，再说「我的手机」。转动镜头后，可以接着问「现在在哪边？」。
- **「我该往左走还是往右走？」** 如果还没说目的地，TOVA 会先问你想去哪儿。回答「卫生间」后，它会查找与卫生间对应的指示牌和箭头。
- **「到门口大概要走多少步？」** 在支持场景深度和门面分类的设备上，镜头需要同时看到门框两侧。测得水平直线距离后，TOVA 按每步 65 厘米估算，也可在设置里自定步长。步数不包含转弯和绕障。
- **「再说一遍。」** 普通答复可以重播。门口距离和行人信号会重新检查，避免照读过时的信息。

[查看横屏界面](Documentation/TOVA-Landscape-12.png) · [查看竖屏界面](Documentation/TOVA-Portrait-13.png) · [阅读语音指令解析代码](Sources/Command.swift)

### 英文唤醒

开启「语音待命」后，单独说 **TOVA**（/ˈtoʊvə/，TOH-vuh），第一音节重读，第二音节轻读。短暂停顿，听到「诶，我在」再提问。中文仍可说「托瓦，前面有什么」。

英文叫名使用现有麦克风的短音频缓冲，在本机比较目标读音和近音的频谱变化。不会保存叫名录音，也不会用口音判断说话人的身份。Towa 和逐字母拼读不能仅凭转写文字唤醒。音量、说话速度、背景声和麦克风位置都会影响匹配，普通话唤醒仍可能把近音转写为「托瓦」。不能保证完全排除近音或识别所有正确读音。

## 本机与在线功能

**本机处理**涵盖中英文唤醒、物体检测、可用深度测量和常用语句播放。App 内置 YOLOv8n Core ML 模型与 [275 条录音](Sources/Prompts/PromptCatalog.json)。网络中断时，仍可根据本机观测回答一部分环境问题。

**在线服务**提供更详细的画面理解、标牌复核、开放式聊天及可选的语音识别和朗读。在「设置 → 空间服务与隐私」中可以分别开关。关闭在线空间理解后，出行标识提醒仅报告本机识别到的类别。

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

在 Mac 上从仓库根目录运行以下两组测试，无需在线服务。第一组检查语音指令和空间证据，第二组检查画面选择、过期结果、打断与连续追问。

```sh
out="$(mktemp -d)"
swiftc Sources/Command.swift Sources/SceneEvidence.swift Sources/DepthEstimate.swift \
  Tests/main.swift -o "$out/commands" && "$out/commands"
swiftc Sources/SpatialBackend.swift Sources/FrameFingerprint.swift \
  Tests/SpatialQueries/QueryChecks.swift -o "$out/queries" && "$out/queries"
```

<details>
<summary><strong>运行模拟器和后端测试</strong></summary>

启动一台 iPhone 模拟器，运行 `xcrun simctl list devices booted`，将下面的 `DEVICE` 替换为它的 UDID。

```sh
DEVICE="模拟器的 UDID"
sh Tests/EnglishWake/run.sh
sh Tests/VoicePlayback/run.sh "$DEVICE"
sh Tests/AttentionDetector/run.sh "$DEVICE"
sh Tests/DoorDistance/run.sh "$DEVICE"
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
