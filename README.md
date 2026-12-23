# 萌呀启蒙

一款免费的亲子启蒙应用，支持 iPhone、iPad、Mac 和 Android 手机及平板，建议家长陪伴使用。无账号、广告或内购，学习记录保存在当前设备，不跨端同步。

## 主要功能

- **数字乐园**：从 1 数到 10，再认识 0，练习数数、数量对应和数字临摹。
- **拼音天地**：按 2024 新版人教版一年级上册 14 课顺序学习声母、韵母、整体认读音节和四声。
- **字母森林**：认识 A–Z 大小写、字母读音与基础单词。
- **游戏与画板**：三科各 20 个小游戏，配合记忆小剧场、课程临摹、自由绘画和图片保存。

拼音点读为合成语音的例字读音参考，不等同于标准拼音音素录音；音色与可用性取决于设备语音。课程与练习为自主制作的辅助内容，不使用教材原图。

## 原生客户端

| 平台 | 最低系统 | 开发入口 |
| --- | --- | --- |
| [iPhone / iPad](native/ios/README.md) | iOS 17 | Xcode 打开 `native/ios/KidSprout.xcodeproj`，选择 `KidSprout` |
| [Mac](native/macos/README.md) | macOS 14 | 同一工程选择 `KidSproutMac` |
| [Android 手机 / 平板](native/android/README.md) | Android 8.0 | Android Studio 打开 `native/android` |

各端直接打包 [native/shared](native/shared/README.md) 中的离线资源，不需要启动服务。详见[原生客户端文档](native/README.md)和[验证记录](native/VALIDATION.md)。

## 维护离线内容

[content](content/) 存放课程数据、题库生成规则、临摹路径和插画源文件。普通应用构建直接使用已提交的 JSON 和 PNG。修改内容时，在仓库根目录使用 Node.js 22 运行：

```sh
npm ci
npm run native:content           # 更新离线资源
npm run native:content -- --check # 核对生成结果
npm test                         # 验证课程、题库和插画
```

提交内容变更时，请同时提交源文件和对应的生成结果。

## 启动统计与异常日志

启动统计在主进程成功启动后默认异步发送，不增加首次启动弹窗。应用首次运行时生成并持久化本安装独有的随机 UUID。启动失败不会阻塞应用进入首页，事件重试复用原事件编号。

异常日志单独征得家长允许。只有本地存在未过期的待发日志时，应用才会在启动时询问。允许后补报最多 5 条，拒绝会清除当前待发日志并进入 30 天冷却期。家长也可以在「家长区 → 帮助改进萌呀」随时主动允许或拒绝，拒绝期间新产生的日志不会自动发送。

各端统一使用 `app_id: kid-sprout`，向 `https://api.feiwenchao.com` 发送 JSON。

- `POST /api/telemetry/v1/report`：每次成功启动最多一个事件，失败重试复用原事件编号，退出后不补发。
- `POST /api/telemetry/v1/crash`：仅在家长允许后发送预设错误类别和必要的诊断字段。离线最多保留 20 条，7 天过期，每次启动最多补发 5 条。

不上传学习记录、画作或原始异常文本。详见[隐私政策](native/app-store/privacy.zh-Hans.md)与[支持说明](native/app-store/support.zh-Hans.md)。

## 意见反馈

家长可以在「家长区」或「关于作者」选择「意见反馈」，提交最多 2000 字的描述或 1–3 张截图，联系邮箱选填。提交成功后可复制回执编号。反馈和关联截图保留 90 天，截图发布后任何持有链接的人都能查看，请先遮住个人信息。

反馈独立于启动统计和异常日志。每条反馈使用独立的随机 `request_id`。有截图时，先用 `POST /api/telemetry/v1/oss_token` 申请签名表单，直传已压缩并移除定位等元数据的 JPEG，再用 `POST /api/telemetry/v1/feedback/submit` 提交反馈和上传编号。纯文字直接提交。结果未确认时，在当前表单重试会原样重发提交请求。
