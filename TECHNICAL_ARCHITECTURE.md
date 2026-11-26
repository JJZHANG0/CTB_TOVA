# TOVA 技术架构
Workspace 协调三个标签、用户偏好、前台生命周期及语音命令。Onboarding 按步骤说明并请求权限。用户可跳过各项授权。佩戴检查目前由用户确认。

Perception 使用 ARSession 后置镜头。每两秒至多处理一帧，后台串行队列运行 Vision 人体矩形检测和整图分类，主线程发布最新结果和采样预览。SceneEvidence 要求连续画面支持场景判定。CenterDepth 读取中央九点和置信度，DepthEstimate 剔除异常样本。方向以竖直佩戴的镜头为基准。中央测距对应表面，不能归属于某个检测对象。

Voice 通过设备端中文识别交给 Command 解析。SpeechOutput 使用单个待播位置限制排队，允许优先级更高的提示打断。进入后台后关闭音频输入与空间采集。用户可调播报速度和音量。摄像头图像和音频仅在内存中处理。UserDefaults 保存设置和最多三百条本地描述，可关闭保存并逐条删除。

## 云端扩展
Metal 直接呈现 ARSession 当前像素缓冲。Vision/Core ML 在独立串行队列使用官方 Ultralytics YOLOv8n（COCO，模型元数据声明 AGPL-3.0；商业分发须核实适用许可）。模型来源为 https://github.com/ultralytics/yolo-ios-app/releases/tag/v8.3.0 。本地检测框中心关联可信深度，重叠框的距离变化作为相对接近线索。未验证绝对运动速度和安全通路。云端语义方向和本地测距各自保存。关键帧授权默认关闭；帧间亮度差异哈希和本地描述共同控制上行。服务配置见 backend/README.md。用户提问优先使用新鲜画面，过期或明显转向的结果被丢弃。
