# 萌呀启蒙 · 全端原生应用

iPhone/iPad/Mac使用SwiftUI，iOS画板使用PencilKit，Mac画板使用AppKit；Android手机/平板使用Kotlin、Jetpack Compose和Canvas。各平台共用离线课程、题库和插画，运行时不依赖 WebView 或 JavaScript。免费，无账号、广告、打赏或内购，学习可离线使用。

## 内容与页面

- 手机底部依次为「学习」「画板」「游戏」。在学习首页点数字、拼音、字母卡片进入目录，点卡片下方的课次直接学习。目录顶部可切换学科，点返回或底部「学习」回到首页。
- 宽屏学习地图侧栏提供首页、三科、画板和游戏入口。首页展示三科学习进度、续学推荐、精选游戏和画板。成就和家长说明可从工具栏打开。
- 数字课与数字儿歌从 1 数到 10，最后通过空篮子认识 0。计数只累计首次点击的物体，重复点击不多算。
- 拼音按2024新版人教一年级上册14课/三单元顺序，包含47个声韵母、16个整体认读音节、四声、口型、例字、拼读与拼写规则。点读是合成的例字读音参考，请结合老师/家长示范声母轻短音。
- A–Z大小写、四个分组、26个单词；字母名和单词分别用英语点读。
- 88个记忆小剧场使用SVG 生成的三张离线图片，有限播放并可重播；减少动态时使用静态图。数字与大小写课内可临摹，不自动评判字形或累计游戏奖励。
- 60个小游戏，三科各20，学科/目标/关键词组合筛选。四种通用玩法和原版翻牌、气球、火车、胡萝卜比较、点心装填、听鼓等专用交互；翻牌和气球各三关，描画为自由练习，其余每局五关。错答可重试，答对锁定，通关只领奖一次。
- 自由画板提供12色/自选色、画笔/荧光笔/橡皮、粗细、网格、撤销/重做/清空、37个数字/大小写底稿及前后切换。底稿与墨迹独立，换底稿清墨可撤销；导出带底稿、不带网格或辅助线。

## 工程

| 平台 | 说明 | 最低系统 |
| --- | --- | --- |
| iPhone / iPad | [ios/README.md](ios/README.md) | iOS 17 |
| Mac | [macos/README.md](macos/README.md) | macOS 14 |
| Android 手机 / 平板 | [android/README.md](android/README.md) | Android 8.0 / API 26 |
| 统一课程/题库/插画 | [shared/README.md](shared/README.md) | JSON schema 1 |

在Xcode打开`native/ios/KidSprout.xcodeproj`；iPhone/iPad选择**KidSprout + 模拟器**，Mac选择**KidSproutMac + My Mac**。`Package.swift`是没有应用入口的共享核心库，不能用KidSproutCore scheme运行客户端。

## 后台验证与内容更新

```sh
npm ci
npm run native:content
npm run native:content -- --check
npm test
swift test --package-path native/ios
# macOS 后台画板模型与 PNG 测试
npm run native:test:mac-drawing
```

课程、题组与 PNG 从 [content](../content/) 导出到 [shared](shared/README.md)，各端打包同一份离线资源。每款游戏包含 8 套固定种子生成的题组，每局随机选一套。

上述命令验证离线内容及 Apple 模型。各端构建与 Android 单测、lint 的命令见对应平台文档。Mac UI 测试会使用鼠标和键盘并抢焦点，应放在专用机器或 CI。发布素材的后台截图采集另见 [专用截图记录](app-store/screenshots/README.md)。

## 数据与分发

学习记录及画作在当前设备保存，兼容已有数字学习进度与画稿。Apple保留1000×700稿纸和2000×1400导出；Android旧正方形画稿保留原比例，选择新底稿后使用1000×700新稿，撤销可恢复旧稿。撤销栈不跨进程重启保存。各端存档相互独立，不跨设备同步。

移动端卸载/清除应用数据会移除本地记录。Mac 移除 `.app` 后数据仍保留。点读音色和离线可用性取决于系统语音。iPhone 和 iPad 静音时仍可按媒体音量播放点读、儿歌和小鼓，关闭应用内声音后可用图文和游戏提示。导出画作会打开系统分享或保存界面。

家长可以通过「家长区」和「关于作者」提交[意见反馈](../README.md#意见反馈)。草稿与重试信息仅存于当前反馈窗口的内存中。

启动统计在主进程成功启动后默认异步发送，异常日志在家长允许后才发送。各端以 `kid-sprout` 为应用标识，首次运行时创建独立的随机安装编号，仅发送预设字段。Apple 使用 MetricKit 接收系统提供的崩溃诊断，Android 使用系统退出记录或未捕获异常处理器。详见[上报约定](../README.md#启动统计与异常日志)。

包含此功能的新包尚未提审。发布前请更新商店隐私披露，并将[隐私政策](app-store/privacy.zh-Hans.md)和[支持页](app-store/support.zh-Hans.md)发布到可访问的地址；原站点已下线。

### 历史提交记录（截至 2026-11-20）

本地测试包在Git忽略的`native/artifacts/`，旧测试包不等同于商店交付物。Apple 两端主应用已按用户要求由 `com.feiwenchao.mengya` 改为 `com.feiwenchao.kid-sprout`，当前版本 `1.0.0`（build `2`）。新标识已在 Apple Developer 注册，iOS 与 Mac 签名归档均完成并通过实际包信息与 codesign 校验；对应构建已上传并在 App Store Connect 处理完成。iOS 审核提交 `a198cc45-3460-4ce3-adb9-f9ab97e63323`、macOS 审核提交 `d20238f9-2c11-4871-9bde-bf90db8d18fc` 在 2026-11-19 提交后均显示“等待审核”。2026-11-20 Mac 因需要补充资料被拒，iOS 仍等待审核；版本采用手动发布，尚未上线。iOS 自动签名，Mac Release 自动签名、Debug 保持本地 ad hoc；Android 交付物仍为 debug 签名。

旧 [App Store Connect 记录 `6836726939`“萌呀启蒙旧标识存档”](https://appstoreconnect.apple.com/apps/6836726939/distribution) 曾以 `com.feiwenchao.mengya` 的 `1.0.0 (1)` 完成两端上传和提审；为迁移标识已执行撤回，旧两端均显示“被开发者拒绝”，原提交已撤回。该记录的“正在等待审核”截图是迁移前的历史凭据。[新统一记录 `6836774748`](https://appstoreconnect.apple.com/apps/6836774748/distribution) 已关联 iOS/macOS build `2`，两端均已提交审核；2026-11-20 Mac 被拒、待补充资料，iOS 等待审核。新记录已配置免费价格、包含中国大陆、手动发布、隐私政策和“不收集数据”的 App 隐私答复。

隐私/支持页已公开发布；新记录的 App Privacy 已按用户确认发布“不收集数据”。旧 App ICP 栏为空且自动校验未阻断原提交，不代表备案豁免或已批准中国大陆上线。现有商店截图来自旧标识 `1.0.0 (1)`，本次只改应用标识、构建号，界面未变，可复用素材但不冒称新包截图。当前迁移及审核提交证据见 [Apple 发布记录](app-store/README.md)，Mac 本次要求与录屏路线见 [Mac 审核补充材料](app-store/review-response-2026-11-20.md)，验证范围见 [验证记录](VALIDATION.md)。
